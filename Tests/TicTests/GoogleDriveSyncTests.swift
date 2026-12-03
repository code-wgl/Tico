import Foundation
import Testing
@testable import Tic

@Suite("Google Drive folder sync")
struct GoogleDriveSyncTests {
    private let fm = FileManager.default

    private func newFolder() throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test("two devices preserve concurrent edits and receive deletions through a shared folder")
    func twoDevices() async throws {
        let folder = try newFolder()
        defer { try? fm.removeItem(at: folder) }
        let a = try AppDatabase.makeInMemory()
        let b = try AppDatabase.makeInMemory()
        let note = Note(title: "Synthetic project")
        try await a.insert(note)
        try await a.insert(TaskItem(noteId: note.id, text: "Synthetic task"))
        try await a.syncCaptureLocalChanges()
        #expect(try await GoogleDriveSyncExchange.exchange(database: a, folder: folder).isEmpty)

        try await b.syncCaptureLocalChanges()
        let original = try await GoogleDriveSyncExchange.exchange(database: b, folder: folder)
        try await b.syncApplyRemote(operations: original)
        #expect(try await b.tasks(noteId: note.id).first?.text == "Synthetic task")

        try await a.updateNoteTitle(id: note.id, title: "Device A")
        try await b.updateNoteTitle(id: note.id, title: "Device B")
        try await a.syncCaptureLocalChanges()
        try await b.syncCaptureLocalChanges()
        _ = try await GoogleDriveSyncExchange.exchange(database: a, folder: folder)
        let incomingA = try await GoogleDriveSyncExchange.exchange(database: b, folder: folder)
        do {
            try await b.syncApplyRemote(operations: incomingA)
            Issue.record("Expected a conflict before resolving concurrent edits")
        } catch SyncError.conflict {}
        #expect(try await b.note(id: note.id)?.title == "Device B")

        let incomingB = try await GoogleDriveSyncExchange.exchange(database: a, folder: folder)
        let conflict = try #require(try await a.syncConflicts(operations: incomingB).first)
        let selectedLocal = conflict.branches.first { $0.isLocal }
        let local = try #require(selectedLocal)
        let copies = try await a.syncResolveConflict(noteID: note.id, selectedVersion: local.operationID,
                                                     operations: incomingB)
        let conflictCopy = try #require(copies.first)
        _ = try await GoogleDriveSyncExchange.exchange(database: a, folder: folder)
        let resolution = try await GoogleDriveSyncExchange.exchange(database: b, folder: folder)
        try await b.syncApplyRemote(operations: resolution)
        #expect(try await b.note(id: note.id)?.title == "Device A")
        #expect(try await b.note(id: conflictCopy)?.title.contains("Device B") == true)

        try await a.deleteNote(id: note.id)
        try await a.syncCaptureLocalChanges()
        _ = try await GoogleDriveSyncExchange.exchange(database: a, folder: folder)
        let deletion = try await GoogleDriveSyncExchange.exchange(database: b, folder: folder)
        try await b.syncApplyRemote(operations: deletion)
        #expect(try await b.note(id: note.id) == nil)
        #expect(try await b.note(id: conflictCopy) != nil)
        #expect(try await GoogleDriveSyncExchange.exchange(database: b, folder: folder).isEmpty)
    }

    @Test("an unavailable folder is never recreated and local revisions stay pending")
    func unavailableFolder() async throws {
        let parent = try newFolder()
        defer { try? fm.removeItem(at: parent) }
        let missing = parent.appendingPathComponent("Missing Drive", isDirectory: true)
        let db = try AppDatabase.makeInMemory()
        try await db.insert(Note(title: "Synthetic project"))
        try await db.syncCaptureLocalChanges()
        await #expect(throws: (any Error).self) {
            _ = try await GoogleDriveSyncExchange.exchange(database: db, folder: missing)
        }
        #expect(!fm.fileExists(atPath: missing.path))
        #expect(try await db.syncPendingOperations().count == 1)
    }

    @Test("an altered revision halts sync without replacing the remote or local data")
    func alteredRevision() async throws {
        let folder = try newFolder()
        defer { try? fm.removeItem(at: folder) }
        let db = try AppDatabase.makeInMemory()
        let note = Note(title: "Synthetic project")
        try await db.insert(note)
        try await db.syncCaptureLocalChanges()
        _ = try await GoogleDriveSyncExchange.exchange(database: db, folder: folder)
        let operations = try await db.syncOperationIDs()
        let revisionID = try #require(operations.first)
        let file = folder.appendingPathComponent("Revisions/sync-op-\(revisionID.uuidString).json")
        let changed = Data("bad revision".utf8)
        try changed.write(to: file)
        await #expect(throws: SyncError.invalid) {
            _ = try await GoogleDriveSyncExchange.exchange(database: db, folder: folder)
        }
        #expect(try Data(contentsOf: file) == changed)
        #expect(try await db.note(id: note.id)?.title == "Synthetic project")
    }
}
