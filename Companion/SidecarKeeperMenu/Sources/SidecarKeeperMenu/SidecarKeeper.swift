import Foundation

enum PauseState: String, Sendable {
    case active
    case paused
}

struct KeeperStatus: Sendable {
    let pause: PauseState
    let iPadDescription: String
    let lastReconnectDescription: String
}

enum KeeperAction: Sendable {
    case togglePause
    case pauseIndefinitely
    case resume
    case pauseFor(String)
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
            iPadDescription: describeWatcher(String(watcherLine.dropFirst("watcher: ".count))),
            lastReconnectDescription: lastReconnect
        )
    }

    static func apply(_ action: KeeperAction?) -> (status: KeeperStatus?, succeeded: Bool) {
        guard let action else { return (status(), true) }

        switch action {
        case .togglePause:
            guard let current = status() else { return (nil, false) }
            let command = current.pause == .paused ? ["resume"] : ["pause"]
            guard run(command) != nil else { return (status(), false) }
        case .pauseIndefinitely:
            guard run(["pause"]) != nil else { return (status(), false) }
        case .resume:
            guard run(["resume"]) != nil else { return (status(), false) }
        case .pauseFor(let duration):
            guard run(["pause", "--for", duration]) != nil else { return (status(), false) }
        }

        guard let updated = status() else { return (nil, false) }
        return (updated, true)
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
}
