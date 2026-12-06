import Foundation

enum PauseState: String, Sendable {
    case active
    case paused
}

struct KeeperStatus: Sendable {
    let pause: PauseState
    let iPadDescription: String
    let connectedDevice: String?
    let lastReconnectDescription: String
}

enum KeeperAction: Sendable {
    case togglePause
    case disconnectSidecar(String?)
    case pauseIndefinitely
    case resume
    case pauseFor(String)
}

struct KeeperActionResult: Sendable {
    let status: KeeperStatus?
    let succeeded: Bool
    let errorMessage: String?
}

enum SidecarKeeper {
    private static let executablePaths = [
        "/opt/homebrew/bin/sidecar-keeper",
        "/usr/local/bin/sidecar-keeper",
    ]

    static func status() -> KeeperStatus? {
        guard let output = run(["status"]) else { return nil }
        let lines = output.split(separator: "\n")

        guard let pauseLine = lines.first(where: { $0.hasPrefix("paused: ") }),
              let watcherLine = lines.first(where: { $0.hasPrefix("watcher: ") })
        else { return nil }
        let watcherDescription = String(watcherLine.dropFirst("watcher: ".count))
        let lastReconnect: String
        if let line = lines.first(where: { $0.hasPrefix("last reconnect: ") }) {
            let value = String(line.dropFirst("last reconnect: ".count))
            lastReconnect = value == "none recorded" ? "aucune enregistrée" : value
        } else {
            lastReconnect = "indisponible"
        }

        let pause: PauseState
        if pauseLine == "paused: no" {
            pause = .active
        } else if pauseLine == "paused: yes" || pauseLine.hasPrefix("paused: yes (") {
            pause = .paused
        } else {
            return nil
        }

        return KeeperStatus(
            pause: pause,
            iPadDescription: describeWatcher(watcherDescription),
            connectedDevice: connectedDevice(in: watcherDescription),
            lastReconnectDescription: lastReconnect
        )
    }

    static func apply(_ action: KeeperAction?) -> KeeperActionResult {
        guard let action else { return KeeperActionResult(status: status(), succeeded: true, errorMessage: nil) }

        switch action {
        case .togglePause:
            guard let current = status() else { return failed(nil) }
            let command = current.pause == .paused ? ["resume"] : ["pause"]
            guard run(command) != nil else { return failed(status()) }
        case .pauseIndefinitely:
            guard run(["pause"]) != nil else { return failed(status()) }
        case .resume:
            guard run(["resume"]) != nil else { return failed(status()) }
        case .pauseFor(let duration):
            guard run(["pause", "--for", duration]) != nil else { return failed(status()) }
        case .disconnectSidecar(let lastKnownDevice):
            return disconnectSidecar(lastKnownDevice: lastKnownDevice)
        }

        guard let updated = status() else { return failed(nil) }
        return KeeperActionResult(status: updated, succeeded: true, errorMessage: nil)
    }

    private static func disconnectSidecar(lastKnownDevice: String?) -> KeeperActionResult {
        guard let current = status() else {
            return failed(nil, "Impossible de lire l’état de SidecarKeeper. L’iPad n’a pas été déconnecté.")
        }
        guard let device = current.connectedDevice ?? lastKnownDevice else {
            return failed(current, "SidecarKeeper ne signale pas de session Sidecar active. Aucune action n’a été effectuée.")
        }

        let settings: AdvancedSettings
        do {
            settings = try SidecarKeeperConfiguration.load()
        } catch {
            return failed(current, "Impossible de lire la configuration SidecarKeeper : \(error.localizedDescription)")
        }
        guard let launcherPath = resolveLauncherPath(configuredPath: settings.launcher) else {
            return failed(current, "SidecarLauncher est introuvable ou n’est pas exécutable. L’iPad n’a pas été déconnecté.")
        }

        if current.pause == .active, run(["pause"]) == nil {
            return failed(status(), "SidecarKeeper n’a pas pu être mis en pause. L’iPad n’a pas été déconnecté.")
        }

        let timeout = TimeInterval(settings.timeout) ?? 30
        guard run(executablePath: launcherPath, arguments: ["disconnect", device], timeout: timeout) else {
            return failed(
                status(),
                "La reconnexion automatique est en pause, mais SidecarLauncher n’a pas pu déconnecter l’iPad. Vérifie la connexion Sidecar dans le Centre de contrôle."
            )
        }

        return KeeperActionResult(status: status(), succeeded: true, errorMessage: nil)
    }

    private static func resolveLauncherPath(configuredPath: String) -> String? {
        let manager = FileManager.default
        if !configuredPath.isEmpty {
            let path = (configuredPath as NSString).expandingTildeInPath
            return manager.isExecutableFile(atPath: path) ? path : nil
        }

        guard let keeperPath = executablePaths.first(where: manager.isExecutableFile(atPath:)) else {
            return nil
        }
        let resolvedKeeper = URL(fileURLWithPath: keeperPath).resolvingSymlinksInPath()
        let formulaRoot = resolvedKeeper.deletingLastPathComponent().deletingLastPathComponent()
        let libexec = formulaRoot.appendingPathComponent("libexec/SidecarLauncher").path
        if manager.isExecutableFile(atPath: libexec) { return libexec }

        let sibling = resolvedKeeper.deletingLastPathComponent()
            .appendingPathComponent("SidecarLauncher").path
        if manager.isExecutableFile(atPath: sibling) { return sibling }

        let fallback = manager.homeDirectoryForCurrentUser
            .appendingPathComponent("bin/SidecarLauncher").path
        return manager.isExecutableFile(atPath: fallback) ? fallback : nil
    }

    private static func failed(_ status: KeeperStatus?, _ message: String? = nil) -> KeeperActionResult {
        KeeperActionResult(status: status, succeeded: false, errorMessage: message)
    }

    private static func describeWatcher(_ rawDescription: String) -> String {
        let isStale = rawDescription.hasPrefix("stale; last observed ")
        var description = rawDescription
        if isStale {
            description = String(description.dropFirst("stale; last observed ".count))
        }

        if let observation = description.range(of: " (observed ") {
            description = String(description[..<observation.lowerBound])
        }
        if let retry = description.range(of: " (eligible ") {
            description = String(description[..<retry.lowerBound])
        }
        if let retry = description.range(of: " (eligible in ") {
            description = String(description[..<retry.lowerBound])
        }

        let summary: String
        if description.hasPrefix("connected to ") {
            summary = "connecté · " + String(description.dropFirst("connected to ".count))
        } else if description.contains("not reachable") {
            summary = "inaccessible"
        } else if description == "waiting for USB cable" {
            summary = "en attente du câble USB"
        } else if description == "screen off" {
            summary = "en attente · écran du Mac éteint"
        } else if description == "locked" {
            summary = "en attente · session du Mac verrouillée"
        } else if description == "lid closed" {
            summary = "en attente · capot du Mac fermé"
        } else if description == "paused" {
            summary = "connexion non observée pendant la pause"
        } else if description == "starting" {
            summary = "vérification en cours"
        } else if description.hasPrefix("settings file error") {
            summary = "configuration en erreur"
        } else if description == "unavailable (no readable status yet)" {
            summary = "état indisponible"
        } else {
            summary = description
        }

        return isStale ? "dernier état · " + summary : summary
    }

    private static func connectedDevice(in rawDescription: String) -> String? {
        var description = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.hasPrefix("stale; last observed ") {
            description.removeFirst("stale; last observed ".count)
            if let timestamp = description.range(of: " at ", options: .backwards) {
                description = String(description[..<timestamp.lowerBound])
            }
        } else if let observation = description.range(of: " (observed ") {
            description = String(description[..<observation.lowerBound])
        }

        guard description.hasPrefix("connected to ") else { return nil }
        let device = String(description.dropFirst("connected to ".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return device.isEmpty ? nil : device
    }

    private static func run(_ arguments: [String]) -> String? {
        guard let path = executablePaths.first(where: FileManager.default.isExecutableFile(atPath:))
        else { return nil }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }

        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8, execute: timeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()

        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func run(executablePath: String, arguments: [String], timeout: TimeInterval) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }

        let timeoutWork = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        process.waitUntilExit()
        timeoutWork.cancel()
        return process.terminationStatus == 0
    }
}
