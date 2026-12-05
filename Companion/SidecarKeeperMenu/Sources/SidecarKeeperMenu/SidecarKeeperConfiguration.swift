import Foundation

struct AdvancedSettings: Equatable, Sendable {
    var device = ""
    var interval = "15"
    var settle = "8"
    var timeout = "30"
    var wired = false
    var usbMatch = "iPad"
    var launcher = ""
    var log = ""
}

enum ConfigurationApplyResult: Sendable {
    case applied
    case validationFailed
    case restartFailed
    case failed(String)
}

enum SidecarKeeperConfiguration {
    private static let managedKeys: Set<String> = [
        "device", "interval", "settle", "timeout", "wired", "usb-match", "launcher", "log",
    ]

    private static let executablePaths = [
        "/opt/homebrew/bin/sidecar-keeper",
        "/usr/local/bin/sidecar-keeper",
    ]

    private static let brewPaths = [
        "/opt/homebrew/bin/brew",
        "/usr/local/bin/brew",
    ]

    private static var configurationURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SidecarKeeper/config")
    }

    static func load() throws -> AdvancedSettings {
        let manager = FileManager.default
        let path = configurationURL.path

        if (try? manager.destinationOfSymbolicLink(atPath: path)) != nil {
            throw ConfigurationFileError.invalid(
                "Le fichier de configuration est un lien symbolique. Modifie-le avec SidecarKeeper ou dans le Terminal."
            )
        }
        guard manager.fileExists(atPath: path) else { return AdvancedSettings() }

        let data: Data
        do {
            data = try Data(contentsOf: configurationURL)
        } catch {
            throw ConfigurationFileError.invalid("Impossible de lire le fichier : \(error.localizedDescription)")
        }
        guard let contents = String(data: data, encoding: .utf8) else {
            throw ConfigurationFileError.invalid("Le fichier de configuration n’est pas encodé en UTF-8.")
        }

        var settings = AdvancedSettings()
        for (index, rawLine) in contents.components(separatedBy: .newlines).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let separator = line.firstIndex(of: "=") else {
                throw ConfigurationFileError.invalid("Ligne \(index + 1) : format attendu « nom = valeur ».")
            }

            let key = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let quote = value.first, (quote == "\"" || quote == "'"), value.last == quote {
                value = String(value.dropFirst().dropLast())
            }
            guard !value.isEmpty else {
                throw ConfigurationFileError.invalid("Ligne \(index + 1) : \(key) ne peut pas être vide.")
            }

            switch key {
            case "device":
                settings.device = value
            case "launcher":
                settings.launcher = value
            case "log":
                settings.log = value
            case "usb-match":
                settings.usbMatch = value
            case "interval", "settle", "timeout":
                let minimum = key == "settle" ? 0.0 : 1.0
                guard let number = Double(value), number.isFinite, number >= minimum, number <= 86_400 else {
                    throw ConfigurationFileError.invalid(
                        "Ligne \(index + 1) : \(key) doit être compris entre \(Int(minimum)) et 86400 secondes."
                    )
                }
                switch key {
                case "interval": settings.interval = value
                case "settle": settings.settle = value
                default: settings.timeout = value
                }
            case "wired":
                switch value.lowercased() {
                case "true", "yes", "on", "1": settings.wired = true
                case "false", "no", "off", "0": settings.wired = false
                default:
                    throw ConfigurationFileError.invalid("Ligne \(index + 1) : wired doit valoir true ou false.")
                }
            default:
                throw ConfigurationFileError.invalid("Ligne \(index + 1) : réglage inconnu « \(key) ».")
            }
        }
        return settings
    }

    static func apply(_ settings: AdvancedSettings) -> ConfigurationApplyResult {
        do {
            let normalized = try normalize(settings)
            let manager = FileManager.default
            let url = configurationURL
            let directory = url.deletingLastPathComponent()
            let directoryExisted = manager.fileExists(atPath: directory.path)
            let path = url.path

            if (try? manager.destinationOfSymbolicLink(atPath: path)) != nil {
                return .failed("Le fichier de configuration est un lien symbolique; il n’a pas été modifié.")
            }

            let originalData: Data?
            if manager.fileExists(atPath: path) {
                originalData = try Data(contentsOf: url)
            } else {
                originalData = nil
            }
            let attributes = try? manager.attributesOfItem(atPath: path)
            let originalPermissions = attributes?[.posixPermissions] as? NSNumber
            let existingText: String
            if let originalData {
                guard let decoded = String(data: originalData, encoding: .utf8) else {
                    return .failed("Le fichier de configuration n’est pas encodé en UTF-8.")
                }
                existingText = decoded
            } else {
                existingText = ""
            }

            let content = try serializedConfiguration(normalized, preserving: existingText)
            try manager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
            do {
                try Data(content.utf8).write(to: url, options: .atomic)
                try manager.setAttributes(
                    [.posixPermissions: originalPermissions ?? NSNumber(value: 0o600)],
                    ofItemAtPath: path
                )
            } catch {
                try? restore(originalData, permissions: originalPermissions, directoryExisted: directoryExisted)
                return .failed("Impossible d’enregistrer les réglages : \(error.localizedDescription)")
            }

            guard run(executablePaths: executablePaths, arguments: ["config"], timeout: 10) else {
                do {
                    try restore(originalData, permissions: originalPermissions, directoryExisted: directoryExisted)
                    return .validationFailed
                } catch {
                    return .failed("La configuration a échoué et sa restauration a échoué : \(error.localizedDescription)")
                }
            }

            guard run(
                executablePaths: brewPaths,
                arguments: ["services", "restart", "sidecarkeeper"],
                timeout: 60
            ) else {
                return .restartFailed
            }
            return .applied
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func normalize(_ settings: AdvancedSettings) throws -> AdvancedSettings {
        var normalized = settings
        normalized.device = try cleanText(settings.device, name: "iPad")
        normalized.launcher = try cleanText(settings.launcher, name: "lanceur SidecarLauncher")
        normalized.log = try cleanText(settings.log, name: "journal")
        normalized.usbMatch = try cleanText(settings.usbMatch, name: "nom USB")
        if normalized.usbMatch.isEmpty { normalized.usbMatch = "iPad" }
        if !normalized.launcher.isEmpty {
            let launcherPath = (normalized.launcher as NSString).expandingTildeInPath
            guard FileManager.default.isExecutableFile(atPath: launcherPath) else {
                throw ConfigurationFileError.invalid("Le chemin de SidecarLauncher ne pointe pas vers un fichier exécutable.")
            }
        }
        normalized.interval = try normalizedNumber(settings.interval, name: "intervalle", minimum: 1)
        normalized.settle = try normalizedNumber(settings.settle, name: "délai après réveil", minimum: 0)
        normalized.timeout = try normalizedNumber(settings.timeout, name: "délai maximal", minimum: 1)
        return normalized
    }

    private static func cleanText(_ text: String, name: String) throws -> String {
        guard !text.contains("\n"), !text.contains("\r") else {
            throw ConfigurationFileError.invalid("Le champ « \(name) » doit tenir sur une seule ligne.")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedNumber(_ text: String, name: String, minimum: Double) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultValue = name == "intervalle" ? "15" : name == "délai après réveil" ? "8" : "30"
        if value.isEmpty { return defaultValue }
        guard let number = Double(value), number.isFinite, number >= minimum, number <= 86_400 else {
            throw ConfigurationFileError.invalid("« \(name) » doit être compris entre \(Int(minimum)) et 86400 secondes.")
        }
        return value
    }

    private static func serializedConfiguration(
        _ settings: AdvancedSettings,
        preserving existingText: String
    ) throws -> String {
        var preservedLines = existingText.components(separatedBy: .newlines).filter { line in
            guard let key = activeKey(in: line) else { return true }
            return !managedKeys.contains(key)
        }
        while preservedLines.last?.isEmpty == true { preservedLines.removeLast() }

        var lines = ["# SidecarKeeper settings · gérés depuis SidecarKeeper Menu"]
        if !settings.device.isEmpty { lines.append("device = \(encode(settings.device))") }
        lines.append("interval = \(settings.interval)")
        lines.append("settle = \(settings.settle)")
        lines.append("timeout = \(settings.timeout)")
        lines.append("wired = \(settings.wired ? "true" : "false")")
        lines.append("usb-match = \(encode(settings.usbMatch))")
        if !settings.launcher.isEmpty { lines.append("launcher = \(encode(settings.launcher))") }
        if !settings.log.isEmpty { lines.append("log = \(encode(settings.log))") }

        if !preservedLines.isEmpty {
            lines.append("")
            lines.append(contentsOf: preservedLines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func activeKey(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let separator = trimmed.firstIndex(of: "=") else {
            return nil
        }
        return trimmed[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
    }

    private static func encode(_ text: String) -> String {
        guard text.count >= 2, let first = text.first, text.last == first, first == "\"" || first == "'" else {
            return text
        }
        let delimiter = first == "\"" ? "'" : "\""
        return "\(delimiter)\(text)\(delimiter)"
    }

    private static func restore(
        _ originalData: Data?,
        permissions: NSNumber?,
        directoryExisted: Bool
    ) throws {
        let manager = FileManager.default
        if let originalData {
            try originalData.write(to: configurationURL, options: .atomic)
            if let permissions {
                try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: configurationURL.path)
            }
        } else {
            try? manager.removeItem(at: configurationURL)
            if !directoryExisted {
                try? manager.removeItem(at: configurationURL.deletingLastPathComponent())
            }
        }
    }

    private static func run(executablePaths: [String], arguments: [String], timeout: TimeInterval) -> Bool {
        guard let path = executablePaths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            return false
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return false
        }

        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            return false
        }
        return process.terminationStatus == 0
    }
}

private enum ConfigurationFileError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        }
    }
}
