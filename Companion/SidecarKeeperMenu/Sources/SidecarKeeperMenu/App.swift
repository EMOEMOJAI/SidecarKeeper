import AppKit
import OSLog
import ServiceManagement

private let logger = Logger(subsystem: "fr.farheinheigt.sidecarkeeper-menu", category: "status-item")

@main
@MainActor
final class SidecarKeeperMenu: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var refreshTimer: Timer?
    private var pendingActions: [KeeperAction] = []
    private var isReading = false
    private var currentStatus: KeeperStatus?
    private var lastConnectedDevice: String?
    private weak var iPadStatusMenuItem: NSMenuItem?
    private weak var reconnectStatusMenuItem: NSMenuItem?
    private weak var lastReconnectMenuItem: NSMenuItem?
    private var advancedSettingsWindowController: AdvancedSettingsWindowController?

    static func main() {
        let loginService = SMAppService.mainApp
        switch CommandLine.arguments.dropFirst().first {
        case "--register-login":
            do {
                if loginService.status != .enabled { try loginService.register() }
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            }
            reportLoginStatus()
            exit(loginService.status == .enabled ? 0 : 1)
        case "--unregister-login":
            do {
                if loginService.status == .enabled || loginService.status == .requiresApproval {
                    try loginService.unregister()
                }
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
            reportLoginStatus()
            return
        case "--login-status":
            reportLoginStatus()
            exit(loginService.status == .enabled ? 0 : 1)
        default:
            let app = NSApplication.shared
            let delegate = SidecarKeeperMenu()
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
    }

    private static func reportLoginStatus() {
        switch SMAppService.mainApp.status {
        case .enabled: print("Ouverture de session : activée")
        case .requiresApproval: print("Ouverture de session : autorisation requise dans Réglages Système")
        case .notRegistered: print("Ouverture de session : désactivée")
        case .notFound: print("Ouverture de session : app introuvable")
        @unknown default: print("Ouverture de session : état inconnu")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        item.button?.target = self
        item.button?.action = #selector(handleStatusItemClick(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        render(nil)
        advance()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        refreshTimer?.tolerance = 0.3
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else if event.type == .leftMouseUp {
            enqueue(.togglePause)
        }
    }

    private func showContextMenu() {
        let menu = NSMenu(title: "SidecarKeeper")

        let iPadItem = NSMenuItem(title: iPadStatusTitle, action: nil, keyEquivalent: "")
        iPadItem.isEnabled = false
        iPadStatusMenuItem = iPadItem
        menu.addItem(iPadItem)

        let reconnectItem = NSMenuItem(title: reconnectStatusTitle, action: nil, keyEquivalent: "")
        reconnectItem.isEnabled = false
        reconnectStatusMenuItem = reconnectItem
        menu.addItem(reconnectItem)

        let lastReconnectItem = NSMenuItem(title: lastReconnectTitle, action: nil, keyEquivalent: "")
        lastReconnectItem.isEnabled = false
        lastReconnectMenuItem = lastReconnectItem
        menu.addItem(lastReconnectItem)

        menu.addItem(.separator())
        if currentStatus?.pause == .active,
           currentStatus?.connectedDevice != nil || lastConnectedDevice != nil {
            menu.addItem(commandItem(
                "Déconnecter l’iPad",
                action: #selector(disconnectSidecar(_:)),
                symbolName: "eject.fill"
            ))
            menu.addItem(.separator())
        }
        if currentStatus?.pause == .paused {
            menu.addItem(commandItem(
                "Reprendre la reconnexion",
                action: #selector(resumeNow(_:)),
                symbolName: "play.fill"
            ))
            menu.addItem(.separator())
        }
        menu.addItem(commandItem("Pause jusqu’à reprise manuelle", action: #selector(pauseIndefinitely(_:))))
        menu.addItem(actionItem("Pause 15 min", duration: "15m"))
        menu.addItem(actionItem("Pause 30 min", duration: "30m"))
        menu.addItem(actionItem("Pause 1 h", duration: "1h"))
        menu.addItem(actionItem("Pause 2 h", duration: "2h"))
        menu.addItem(.separator())
        menu.addItem(commandItem("Réglages avancés…", action: #selector(showAdvancedSettings(_:))))
        let clickLocation = NSEvent.mouseLocation
        _ = menu.popUp(positioning: nil, at: clickLocation, in: nil)
        iPadStatusMenuItem = nil
        reconnectStatusMenuItem = nil
        lastReconnectMenuItem = nil
    }

    private var iPadStatusTitle: String {
        "iPad · " + (currentStatus?.iPadDescription ?? "état indisponible")
    }

    private var reconnectStatusTitle: String {
        let state = currentStatus?.pause == .paused ? "en pause" : "active"
        return "Reconnexion automatique · " + (currentStatus == nil ? "état indisponible" : state)
    }

    private var lastReconnectTitle: String {
        "Dernière reconnexion · " + (currentStatus?.lastReconnectDescription ?? "indisponible")
    }

    private func actionItem(_ title: String, duration: String) -> NSMenuItem {
        let item = commandItem(title, action: #selector(pauseForDuration(_:)))
        item.representedObject = duration
        return item
    }

    private func commandItem(_ title: String, action: Selector, symbolName: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let symbolName, let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            image.isTemplate = true
            item.image = image
        }
        return item
    }

    @objc private func pauseIndefinitely(_ sender: NSMenuItem) {
        enqueue(.pauseIndefinitely)
    }

    @objc private func resumeNow(_ sender: NSMenuItem) {
        enqueue(.resume)
    }

    @objc private func disconnectSidecar(_ sender: NSMenuItem) {
        enqueue(.disconnectSidecar(currentStatus?.connectedDevice ?? lastConnectedDevice))
    }

    @objc private func pauseForDuration(_ sender: NSMenuItem) {
        guard let duration = sender.representedObject as? String else { return }
        enqueue(.pauseFor(duration))
    }

    @objc private func showAdvancedSettings(_ sender: NSMenuItem) {
        do {
            let settings = try SidecarKeeperConfiguration.load()
            if let advancedSettingsWindowController {
                advancedSettingsWindowController.present(settings)
                return
            }

            let controller = AdvancedSettingsWindowController(settings: settings) { [weak self] in
                self?.advance()
            }
            advancedSettingsWindowController = controller
            controller.present(settings)
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Impossible de lire la configuration SidecarKeeper"
            alert.informativeText = "\(error.localizedDescription)\n\nVérifie le fichier avec la commande sidecar-keeper config."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    private func enqueue(_ action: KeeperAction) {
        pendingActions.append(action)
        advance()
    }

    private func advance() {
        guard !isReading else { return }
        isReading = true

        let nextAction = pendingActions.isEmpty ? nil : pendingActions.removeFirst()
        Task {
            let result = await Task.detached(priority: nextAction.map { _ in .userInitiated } ?? .utility) {
                SidecarKeeper.apply(nextAction)
            }.value

            currentStatus = result.status
            if let device = result.status?.connectedDevice {
                lastConnectedDevice = device
            } else if result.status?.pause == .active {
                lastConnectedDevice = nil
            }
            if result.succeeded, let nextAction {
                if case .disconnectSidecar = nextAction { lastConnectedDevice = nil }
            }
            render(result.status?.pause, failed: !result.succeeded)
            updateContextMenuStatus()
            if let errorMessage = result.errorMessage { presentActionError(errorMessage) }
            isReading = false
            if !pendingActions.isEmpty { advance() }
        }
    }

    private func updateContextMenuStatus() {
        iPadStatusMenuItem?.title = iPadStatusTitle
        reconnectStatusMenuItem?.title = reconnectStatusTitle
        lastReconnectMenuItem?.title = lastReconnectTitle
    }

    private func presentActionError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Impossible de déconnecter l’iPad"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func render(_ state: PauseState?, failed: Bool = false) {
        guard let button = statusItem?.button else { return }
        let label: String
        let imageStyle: String
        let tint: NSColor?

        switch state {
        case .active:
            label = "SidecarKeeper · Reconnexion automatique active"
            imageStyle = "normal"
            tint = nil
        case .paused:
            label = "SidecarKeeper · Reconnexion automatique en pause"
            imageStyle = "rouge"
            tint = .systemRed
        case nil:
            label = "SidecarKeeper · État de la reconnexion indisponible"
            imageStyle = "gris"
            tint = .systemGray
        }

        if button.accessibilityLabel() != label {
            let image = TabletIcon.image(tint: tint)
            button.image = image
            button.setAccessibilityLabel(label)
            logger.notice("Icône iPad : \(imageStyle, privacy: .public), modèle monochrome : \(image.isTemplate, privacy: .public)")
        }

        button.toolTip = failed ? label + " · Action impossible" : label
        if failed { logger.error("Échec d’une action SidecarKeeper") }
    }
}
