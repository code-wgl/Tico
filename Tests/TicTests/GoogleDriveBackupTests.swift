import Foundation
import Testing
@testable import Tic

@Suite("Google Drive folder backup")
struct GoogleDriveBackupTests {
    private let preferences = BackupPreferences(clipboardNoteID: nil, clipboardCaptureEnabled: false)

    @Test("saved snapshots coexist and restore copies without changing existing notes")
    func distinctSnapshotsRestore() async throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GoogleDriveBackupStore(folder: root)
        let source = try AppDatabase.makeInMemory()
        let original = try await source.insertNewNote(Note(title: "Synthetic note", markdown: "# First"))
        let time = Date(timeIntervalSince1970: 1_750_000_000)
        let first = try store.save(database: source, preferences: preferences, now: time)
        try await source.updateNoteMarkdown(id: original.id, markdown: "# Second", title: "Second")
        let second = try store.save(database: source, preferences: preferences, now: time)

        #expect(first != second)
        #expect(first.deletingLastPathComponent() == second.deletingLastPathComponent())
        let files = try FileManager.default.contentsOfDirectory(atPath: store.backupDirectory().path)
        #expect(Set(files) == Set([first.lastPathComponent, second.lastPathComponent]))

        let target = try AppDatabase.makeInMemory()
        _ = try await target.insertNewNote(Note(title: "Existing"))
        #expect(try store.restore(from: first, into: target) == 1)
        #expect(try store.restore(from: second, into: target) == 1)
        let notes = try await target.allNotes()
        #expect(Set(notes.map(\.title)) == Set(["Existing", "Synthetic note", "Second"]))
        #expect(notes.allSatisfy { $0.id != original.id })
    }

    @Test("an unavailable mount is never recreated")
    func unavailableRoot() throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("Unavailable Drive", isDirectory: true)
        let store = GoogleDriveBackupStore(folder: missing)
        let source = try AppDatabase.makeInMemory()
        #expect(throws: GoogleDriveBackupStore.Failure.unavailableFolder) {
            try store.save(database: source, preferences: preferences)
        }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tico-drive-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
