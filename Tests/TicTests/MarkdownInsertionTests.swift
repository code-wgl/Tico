import AppKit
import SwiftUI
import Testing
@testable import Tic

@MainActor
@Suite("Markdown task insertion")
struct MarkdownInsertionTests {
    @MainActor
    private final class Probe: NSObject {
        var text = "便签📝"
        var onEdit: (() -> Void)?
        var observed = false

        @objc func storageChanged(_ notification: Notification) {
            guard let storage = notification.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters), !observed else { return }
            observed = true
            onEdit?()
        }
    }

    @Test("A SwiftUI refresh during TextKit editing keeps the task and caret",
          arguments: [false, true])
    func reentrantRefresh(externalChange: Bool) throws {
        _ = NSApplication.shared
        let probe = Probe()
        let editor = MarkdownNoteEditor(
            text: Binding(get: { probe.text }, set: { probe.text = $0 }), textColor: .black
        )
        let coordinator = editor.makeCoordinator()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        let view = MarkdownEditingTextView(frame: scroll.bounds)
        _ = view.layoutManager
        scroll.documentView = view
        view.setMarkdownSource(probe.text, images: [:])
        view.setSelectedRange(NSRange(location: probe.text.utf16.count, length: 0))
        view.delegate = coordinator
        let storage = try #require(view.textStorage)
        let center = NotificationCenter.default
        center.addObserver(probe, selector: #selector(Probe.storageChanged(_:)),
                           name: NSTextStorage.didProcessEditingNotification, object: storage)
        defer {
            center.removeObserver(probe)
            probe.onEdit = nil
        }
        probe.onEdit = {
            #expect(view.isInsertingText)
            if externalChange { probe.text = "新内容\n" + probe.text }
            editor.updateEditor(scroll, coordinator: coordinator)
            #expect(view.string == "便签📝\n- [ ] ")
        }
        view.insertMarkdownTask()
        #expect(probe.observed)
        #expect(!view.isInsertingText)
        let expected = (externalChange ? "新内容\n" : "") + "便签📝\n- [ ] "
        #expect(probe.text == expected)
        #expect(view.markdownSource() == expected)
        #expect(view.selectedRange() == NSRange(location: expected.utf16.count, length: 0))
        #expect(coordinator.pendingExternal == nil)
        probe.text = "下一次刷新"
        editor.updateEditor(scroll, coordinator: coordinator)
        #expect(view.string == probe.text)
    }

    @Test("A task request leaves active IME composition untouched")
    func markedText() {
        _ = NSApplication.shared
        let view = MarkdownEditingTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        _ = view.layoutManager
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        view.insertMarkdownTask()
        #expect(view.hasMarkedText())
        #expect(view.string == "nihao")
    }
}
