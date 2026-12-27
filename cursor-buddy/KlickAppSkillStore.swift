import Foundation

enum KlickAppSkillStore {
    static let directoryName = "AppSkills"
    static let maximumStoredCharacters = 4_000
    static let maximumPromptCharacters = 1_500

    static func directoryURL(codexHomeDirectory: URL) -> URL {
        codexHomeDirectory.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func skillKey(bundleIdentifier: String?, appName: String?) -> String {
        if let trimmedBundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedBundleID.isEmpty {
            return String(trimmedBundleID.lowercased().map { character in
                isAllowedBundleCharacter(character) ? character : "-"
            })
        }

        if let trimmedAppName = appName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedAppName.isEmpty {
            var slug = ""
            var previousWasDash = false
            for character in trimmedAppName.lowercased() {
                if character.isLetter || character.isNumber {
                    slug.append(character)
                    previousWasDash = false
                } else if !previousWasDash, !slug.isEmpty {
                    slug.append("-")
                    previousWasDash = true
                }
            }
            while slug.last == "-" {
                slug.removeLast()
            }
            if !slug.isEmpty {
                return "app-\(slug)"
            }
        }

        return "unknown-app"
    }

    static func skillText(
        codexHomeDirectory: URL,
        bundleIdentifier: String?,
        appName: String?
    ) -> String {
        let url = fileURL(
            codexHomeDirectory: codexHomeDirectory,
            bundleIdentifier: bundleIdentifier,
            appName: appName
        )
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        if trimmed.count <= maximumPromptCharacters {
            return trimmed
        }
        return String(trimmed.prefix(maximumPromptCharacters))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func save(
        codexHomeDirectory: URL,
        bundleIdentifier: String?,
        appName: String?,
        content: String
    ) throws -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try delete(
                codexHomeDirectory: codexHomeDirectory,
                bundleIdentifier: bundleIdentifier,
                appName: appName
            )
            return false
        }

        let bounded: String
        if trimmed.count > maximumStoredCharacters {
            bounded = String(trimmed.prefix(maximumStoredCharacters))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            bounded = trimmed
        }

        let directory = directoryURL(codexHomeDirectory: codexHomeDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(
            codexHomeDirectory: codexHomeDirectory,
            bundleIdentifier: bundleIdentifier,
            appName: appName
        )
        try bounded.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    @discardableResult
    static func delete(
        codexHomeDirectory: URL,
        bundleIdentifier: String?,
        appName: String?
    ) throws -> Bool {
        let url = fileURL(
            codexHomeDirectory: codexHomeDirectory,
            bundleIdentifier: bundleIdentifier,
            appName: appName
        )
        guard FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        try FileManager.default.removeItem(at: url)
        return true
    }

    private static func fileURL(
        codexHomeDirectory: URL,
        bundleIdentifier: String?,
        appName: String?
    ) -> URL {
        let key = skillKey(bundleIdentifier: bundleIdentifier, appName: appName)
        return directoryURL(codexHomeDirectory: codexHomeDirectory)
            .appendingPathComponent("\(key).md", isDirectory: false)
    }

    private static func isAllowedBundleCharacter(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (ascii >= 97 && ascii <= 122)
            || (ascii >= 48 && ascii <= 57)
            || ascii == 46
            || ascii == 45
    }
}
