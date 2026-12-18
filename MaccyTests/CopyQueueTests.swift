import AppKit
import Testing
import Defaults
@testable import Maccy

extension SharedStateTests {
  @MainActor
  final class CopyQueueTests {
    let queue = CopyQueue.shared
    let history = History.shared
    let clipboard = Clipboard.shared
    let pasteboard = NSPasteboard.general

    let savedEndCondition = Defaults[.queueEndCondition]
    let savedStartSound = Defaults[.queueStartSound]
    let savedEndSound = Defaults[.queueEndSound]
    let savedShowHUD = Defaults[.queueShowHUD]
    let savedRequeueOnUndo = Defaults[.queueRequeueOnUndo]

    init() {
      queue.deactivate(reason: .hotkey)
      queue.timeoutOverride = nil
      history.clearAll()
      clipboard.clearHooks()
      Defaults[.queueEndCondition] = .manual
      Defaults[.queueStartSound] = .none
      Defaults[.queueEndSound] = .none
      Defaults[.queueShowHUD] = false
      Defaults[.queueRequeueOnUndo] = true
    }

    deinit {
      Defaults[.queueEndCondition] = savedEndCondition
      Defaults[.queueStartSound] = savedStartSound
      Defaults[.queueEndSound] = savedEndSound
      Defaults[.queueShowHUD] = savedShowHUD
      Defaults[.queueRequeueOnUndo] = savedRequeueOnUndo
    }

    @Test("Mixed copies and pastes keep the order")
    func mixedCopiesAndPastes() {
      queue.activate()
      copy("A")
      copy("B")
      #expect(paste() == "A")
      copy("C")
      #expect(paste() == "B")
      #expect(paste() == "C")
      #expect(queue.items.isEmpty)
      #expect(queue.isActive)
    }

    @Test("Same content is queued twice")
    func duplicates() {
      queue.activate()
      copy("A")
      copy("A")
      #expect(queue.items.count == 2)
    }

    @Test("Paste with an empty queue does nothing")
    func pasteEmpty() {
      Defaults[.queueEndCondition] = .whenEmpty
      queue.activate()
      paste()
      #expect(queue.isActive)
    }

    @Test("Paste of foreign clipboard content does not consume the queue")
    func foreignContent() {
      queue.activate()
      copy("A")
      pasteboard.clearContents()
      pasteboard.setString("secret", forType: .string)
      pasteboard.setString("", forType: .concealed)

      #expect(paste() == "secret")
      #expect(queue.items.count == 1)
      #expect(pasteboard.string(forType: .string) == "A")
    }

    @Test("Ends when the last item is pasted")
    func whenEmpty() {
      Defaults[.queueEndCondition] = .whenEmpty
      queue.activate()
      #expect(queue.isActive)
      copy("A")
      paste()
      #expect(!queue.isActive)
      #expect(pasteboard.string(forType: .string) == "A")
    }

    @Test("Ends after being empty for a while")
    func emptyFor() async throws {
      Defaults[.queueEndCondition] = .emptyFor
      queue.timeoutOverride = 0.2
      queue.activate()
      #expect(queue.emptyTimer != nil)
      copy("A")
      #expect(queue.emptyTimer == nil)
      try await Task.sleep(for: .milliseconds(400))
      #expect(queue.isActive)
      paste()
      #expect(queue.emptyTimer != nil)
      try await Task.sleep(for: .milliseconds(400))
      #expect(!queue.isActive)
    }

    @Test("Idle timer restarts on paste but not on copy")
    func idleFor() async throws {
      Defaults[.queueEndCondition] = .idleFor
      queue.timeoutOverride = 0.5
      queue.activate()
      let initial = try #require(queue.idleTimer)
      copy("A")
      copy("B")
      #expect(queue.idleTimer === initial)
      paste()
      #expect(queue.idleTimer !== initial)
      try await Task.sleep(for: .milliseconds(900))
      #expect(!queue.isActive)
    }

    @Test("Writing the front item does not change history")
    func historyIsUnchanged() {
      clipboard.onNewCopy { self.history.add($0) }
      let item = historyItem("A")
      history.add(item)
      history.add(historyItem("B"))
      let order = history.items.map(\.item.title)

      queue.activate()
      queue.enqueueIfActive(item)
      clipboard.checkForChangesInPasteboard()

      #expect(pasteboard.types?.contains(.fromMaccyQueue) == true)
      #expect(history.items.map(\.item.title) == order)
      #expect(item.numberOfCopies == 1)
    }

    @Test("Turning on stops the Paste Stack")
    func stopsPasteStack() {
      history.pasteStack = PasteStack(items: [], modifierFlags: [])
      queue.activate()
      #expect(history.pasteStack == nil)
    }

    @Test("Starting a Paste Stack turns the queue off")
    func pasteStackTurnsQueueOff() {
      queue.activate()
      var selection = Selection<HistoryItemDecorator>()
      history.startPasteStack(selection: &selection, flags: [])
      #expect(!queue.isActive)
    }

    @Test("Snapshots survive deletion of the original item")
    func snapshots() {
      let decorator = history.add(historyItem("A"))
      queue.activate()
      queue.enqueueIfActive(decorator.item)
      history.delete(decorator)
      #expect(paste() == "A")
    }

    @Test("Undo puts pasted items back in order")
    func undo() {
      queue.activate()
      copy("A")
      copy("B")
      copy("C")
      #expect(paste() == "A")
      #expect(paste() == "B")
      queue.handleUndoKeyDown()
      #expect(queue.items.map(\.title) == ["B", "C"])
      #expect(pasteboard.string(forType: .string) == "B")
      queue.handleUndoKeyDown()
      #expect(queue.items.map(\.title) == ["A", "B", "C"])
      #expect(pasteboard.string(forType: .string) == "A")
      queue.handleUndoKeyDown()
      #expect(queue.items.count == 3)
      #expect(paste() == "A")
    }

    @Test("Redo takes the item put back by undo again")
    func redo() {
      queue.activate()
      copy("A")
      copy("B")
      paste()
      queue.handleUndoKeyDown()
      queue.handleRedoKeyDown()
      #expect(queue.items.map(\.title) == ["B"])
      #expect(pasteboard.string(forType: .string) == "B")
      queue.handleRedoKeyDown()
      #expect(queue.items.map(\.title) == ["B"])
      queue.handleUndoKeyDown()
      #expect(queue.items.map(\.title) == ["A", "B"])
    }

    @Test("Undo after other edits does nothing")
    func undoAfterEdits() {
      queue.activate()
      copy("A")
      paste()
      queue.clearUndoHistory()
      queue.handleUndoKeyDown()
      #expect(queue.items.isEmpty)
    }

    @Test("Undo does nothing when turned off")
    func undoDisabled() {
      Defaults[.queueRequeueOnUndo] = false
      queue.activate()
      copy("A")
      paste()
      queue.handleUndoKeyDown()
      #expect(queue.items.isEmpty)
    }

    @Test("Undo of a foreign paste does not change the queue")
    func undoForeign() {
      queue.activate()
      copy("A")
      pasteboard.clearContents()
      pasteboard.setString("secret", forType: .string)
      paste()
      queue.handleUndoKeyDown()
      #expect(queue.items.map(\.title) == ["A"])
    }

    @Test("All sounds resolve", arguments: FeedbackSound.allCases)
    func sounds(sound: FeedbackSound) {
      #expect((sound.sound == nil) == (sound == .none))
    }

    private func copy(_ value: String) {
      queue.enqueueIfActive(historyItem(value))
    }

    // Returns what the target application would have pasted.
    @discardableResult
    private func paste() -> String? {
      queue.handlePasteKeyDown()
      let pasted = pasteboard.string(forType: .string)
      queue.handlePasteKeyUp()
      return pasted
    }

    private func historyItem(_ value: String) -> HistoryItem {
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [
        HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: value.data(using: .utf8))
      ]
      item.title = value
      return item
    }
  }
}
