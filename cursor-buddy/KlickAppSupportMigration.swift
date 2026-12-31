import Foundation

/// One-time, idempotent migration of the app-support layout to neutral names:
/// `OpenClicky` → `Klick`, `CodexHome` → `AgentHome`, `OpenClickyLearnedSkills` → `Skills`.
nonisolated enum KlickAppSupportMigration {
    static func migrateLegacyLayoutIfNeeded(fileManager: FileManager = .default) {
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let root = appSupport.appendingPathComponent("Klick", isDirectory: true)
        moveIfNeeded(from: appSupport.appendingPathComponent("OpenClicky", isDirectory: true), to: root, fileManager: fileManager)
        let agentHome = root.appendingPathComponent("AgentMode", isDirectory: true).appendingPathComponent("AgentHome", isDirectory: true)
        moveIfNeeded(
            from: root.appendingPathComponent("AgentMode", isDirectory: true).appendingPathComponent("CodexHome", isDirectory: true),
            to: agentHome,
            fileManager: fileManager
        )
        moveIfNeeded(
            from: agentHome.appendingPathComponent("OpenClickyLearnedSkills", isDirectory: true),
            to: agentHome.appendingPathComponent("Skills", isDirectory: true),
            fileManager: fileManager
        )
    }

    private static func moveIfNeeded(from oldURL: URL, to newURL: URL, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: oldURL.path),
              !fileManager.fileExists(atPath: newURL.path) else { return }
        do {
            try fileManager.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: oldURL, to: newURL)
            print("[Klick][Migrate] moved \(oldURL.path) → \(newURL.path)")
        } catch {
            print("[Klick][Migrate] move failed \(oldURL.path) → \(newURL.path): \(error)")
        }
    }
}
