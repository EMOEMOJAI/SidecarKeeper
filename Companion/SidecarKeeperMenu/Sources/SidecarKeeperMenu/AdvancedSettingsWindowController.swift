import AppKit
import SwiftUI

@MainActor
final class AdvancedSettingsWindowController: NSWindowController {
    private var loadedSettings: AdvancedSettings
    private let model: AdvancedSettingsView.Model
    private let didApply: @MainActor () -> Void

    init(settings: AdvancedSettings, didApply: @escaping @MainActor () -> Void) {
        loadedSettings = settings
        model = AdvancedSettingsView.Model(settings: settings)
        self.didApply = didApply

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 590, height: 530),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Réglages SidecarKeeper"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 520, height: 500)
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        super.init(window: window)

        let hostingView = NSHostingView(rootView: AdvancedSettingsView(
            model: model,
            save: { [weak self] in self?.saveSettings() },
            close: { [weak self] in self?.window?.close() }
        ))
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) n’est pas pris en charge")
    }

    func present(_ settings: AdvancedSettings) {
        loadedSettings = settings
        model.draft = settings
        model.status = nil
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func saveSettings() {
        guard !model.isApplying else { return }
        let candidate = model.draft
        if candidate.wired && !loadedSettings.wired {
            let alert = NSAlert()
            alert.messageText = "Activer la connexion USB uniquement ?"
            alert.informativeText = "Ce mode expérimental attend un câble USB et ne reprend pas en Wi‑Fi si l’iPad est débranché."
            alert.addButton(withTitle: "Activer et redémarrer")
            alert.addButton(withTitle: "Annuler")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        model.isApplying = true
        model.status = "Validation et redémarrage du service…"
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                SidecarKeeperConfiguration.apply(candidate)
            }.value
            self?.finishApplying(result, settings: candidate)
        }
    }

    private func finishApplying(_ result: ConfigurationApplyResult, settings: AdvancedSettings) {
        model.isApplying = false
        switch result {
        case .applied:
            loadedSettings = settings
            model.status = "Réglages appliqués. Le service Homebrew a redémarré."
            didApply()
        case .validationFailed:
            model.status = "SidecarKeeper a refusé la configuration. Le fichier précédent a été restauré."
        case .restartFailed:
            loadedSettings = settings
            model.status = "Le fichier est enregistré, mais le service n’a pas redémarré. Lance brew services restart sidecarkeeper dans le Terminal."
        case .failed(let message):
            model.status = message
        }
    }
}
