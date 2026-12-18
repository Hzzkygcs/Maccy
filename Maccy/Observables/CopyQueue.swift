import AppKit
import Defaults
import Logging
import Observation
import Sauce

// A snapshot of a copy. It must not reference the stored `HistoryItem`
// which can be deleted while the snapshot is still queued.
struct QueuedItem: Identifiable, Equatable {
  struct Content: Equatable {
    let type: String
    let value: Data?
  }

  let id = UUID()
  let title: String
  let application: String?
  let contents: [Content]

  init(_ item: HistoryItem) {
    title = item.title
    application = item.application
    contents = item.contents.map { Content(type: $0.type, value: $0.value) }
  }
}

// First-in, first-out queue of live copies. Every ⌘V pastes the front item
// and loads the next one onto the clipboard.
@Observable
@MainActor
final class CopyQueue {
  static let shared = CopyQueue()

  enum EndReason {
    case hotkey
    case emptied
    case emptyTimeout
    case idleTimeout
    case replaced
  }

  // What the paste that is currently in progress reads from the clipboard.
  private enum PendingPaste {
    case front(QueuedItem.ID)
    case other
  }

  private(set) var isActive = false
  private(set) var items: [QueuedItem] = []
  private(set) var hasHadItems = false

  // Replaces the timeout from preferences in tests.
  @ObservationIgnored var timeoutOverride: TimeInterval?

  @ObservationIgnored private(set) var emptyTimer: Timer?
  @ObservationIgnored private(set) var idleTimer: Timer?
  @ObservationIgnored private var keyMonitor: Any?
  @ObservationIgnored private var pendingPaste: PendingPaste?
  @ObservationIgnored private var copyKeyDown = false
  @ObservationIgnored private var writtenChangeCount: Int?
  @ObservationIgnored private var scheduledTasks: [Task<Void, Never>] = []
  // Items taken by pastes that ⌘Z can put back, most recent last.
  @ObservationIgnored private(set) var pastedItems: [QueuedItem] = []
  // Items put back by ⌘Z that ⌘⇧Z can take again, most recent last.
  @ObservationIgnored private(set) var undoneItems: [QueuedItem] = []

  private static let undoHistoryLimit = 50

  private let logger = Logger(label: "org.p0deje.Maccy")

  private var endCondition: QueueEndCondition { Defaults[.queueEndCondition] }
  private var requeueOnUndo: Bool { Defaults[.queueRequeueOnUndo] }
  private var timeout: TimeInterval { timeoutOverride ?? TimeInterval(Defaults[.queueTimeout]) }

  func toggle() {
    if isActive {
      deactivate(reason: .hotkey)
    } else {
      activate()
    }
  }

  func activate() {
    guard !isActive else { return }

    Accessibility.check()
    // Record copies made before the mode was turned on, so they are not queued.
    Clipboard.shared.checkForChangesInPasteboard()
    History.shared.interruptPasteStack()

    isActive = true
    installKeyMonitor()
    rescheduleTimers()

    logger.info("Queue Mode is on")
    Defaults[.queueStartSound].play()
    showHUD(NSLocalizedString("queue_on", tableName: "Queue", comment: ""))
  }

  func deactivate(reason: EndReason) {
    guard isActive else { return }

    isActive = false
    removeKeyMonitor()
    invalidateTimers()
    scheduledTasks.forEach { $0.cancel() }
    scheduledTasks = []
    items = []
    hasHadItems = false
    pendingPaste = nil
    copyKeyDown = false
    writtenChangeCount = nil
    clearUndoHistory()

    logger.info("Queue Mode is off: \(reason)")
    Defaults[.queueEndSound].play()
    showHUD(offMessage(reason))
  }

  func enqueueIfActive(_ item: HistoryItem) {
    enqueueIfActive(QueuedItem(item))
  }

  func enqueueIfActive(_ item: QueuedItem) {
    guard isActive else { return }

    items.append(item)
    hasHadItems = true
    writeFront()
    updateEmptyTimer()
    showCount()
  }

  func handlePasteKeyDown() {
    guard isActive else { return }

    // Pick up a copy that polling has not seen yet.
    Clipboard.shared.checkForChangesInPasteboard()

    guard let front = items.first else {
      pendingPaste = nil
      return
    }

    // The clipboard may hold something else, e.g. a password from an ignored app
    // or an item selected in the popup. Such paste must not consume the queue.
    let holdsFront = NSPasteboard.general.changeCount == writtenChangeCount
    pendingPaste = holdsFront ? .front(front.id) : .other
  }

  func handlePasteKeyUp() {
    guard isActive, let pending = pendingPaste else { return }
    pendingPaste = nil

    // Writing the next item below would overwrite a copy that is not recorded yet.
    Clipboard.shared.checkForChangesInPasteboard()

    guard case .front(let id) = pending, items.first?.id == id else {
      writeFront()
      return
    }

    let pasted = items.removeFirst()
    recordPaste(pasted)
    Defaults[.queuePasteSound].play()

    if items.isEmpty && hasHadItems && endCondition == .whenEmpty {
      deactivate(reason: .emptied)
      return
    }

    writeFront()
    restartIdleTimer()
    updateEmptyTimer()
    showCount()
  }

  // ⌘Z in the target application most likely reverts the last paste,
  // so put the item it took back to the front of the queue.
  func handleUndoKeyDown() {
    guard isActive, requeueOnUndo, let item = pastedItems.popLast() else { return }

    // Writing the front item below would overwrite a copy that is not recorded yet.
    Clipboard.shared.checkForChangesInPasteboard()

    items.insert(item, at: 0)
    undoneItems.append(item)
    writeFront()
    updateEmptyTimer()
    showCount()
  }

  // ⌘⇧Z pastes the item put back by ⌘Z again, so take it once more.
  func handleRedoKeyDown() {
    guard isActive, requeueOnUndo,
          let item = undoneItems.last, items.first?.id == item.id else { return }

    Clipboard.shared.checkForChangesInPasteboard()

    undoneItems.removeLast()
    items.removeFirst()
    pastedItems.append(item)

    if items.isEmpty && hasHadItems && endCondition == .whenEmpty {
      deactivate(reason: .emptied)
      return
    }

    writeFront()
    updateEmptyTimer()
    showCount()
  }

  // Any other key edits the document, so ⌘Z no longer reverts a paste.
  func clearUndoHistory() {
    pastedItems = []
    undoneItems = []
  }

  private func recordPaste(_ item: QueuedItem) {
    guard requeueOnUndo else { return }

    pastedItems.append(item)
    if pastedItems.count > Self.undoHistoryLimit {
      pastedItems.removeFirst()
    }
    // A new paste starts a new branch of the application's undo history.
    undoneItems = []
  }

  // Applications write to the clipboard asynchronously, so check a few times.
  func scheduleCopyChecks() {
    for delay in [50, 200] {
      schedule(after: .milliseconds(delay)) {
        Clipboard.shared.checkForChangesInPasteboard()
      }
    }
  }

  // Maccy pasted another item from the popup. Load the front item back once
  // the target application had a chance to read the clipboard.
  func handleMaccyPaste() {
    schedule(after: .milliseconds(300)) { [weak self] in
      Clipboard.shared.checkForChangesInPasteboard()
      self?.writeFront()
    }
  }

  func rescheduleTimers() {
    invalidateTimers()
    guard isActive else { return }

    restartIdleTimer()
    updateEmptyTimer()
  }

  private func writeFront() {
    guard isActive, let front = items.first else { return }

    Clipboard.shared.write(front)
    writtenChangeCount = Clipboard.shared.changeCount
  }

  private func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) {
    guard isActive else { return }

    scheduledTasks.append(Task {
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      action()
    })
  }

  private func installKeyMonitor() {
    keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
      self?.handle(event)
    }
  }

  private func removeKeyMonitor() {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
    }
    keyMonitor = nil
  }

  private func handle(_ event: NSEvent) {
    let isPasteKey = event.keyCode == keyCode(for: KeyChord.pasteKey)

    if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Clipboard.syntheticEventTag {
      if event.type == .keyUp && isPasteKey {
        handleMaccyPaste()
      }
      return
    }

    let isCopyKey = event.keyCode == keyCode(for: .c) || event.keyCode == keyCode(for: .x)
    let isUndoKey = event.keyCode == keyCode(for: .z)
    let modifierFlags = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .function, .numericPad])

    switch event.type {
    case .keyDown:
      if isUndoKey && modifierFlags == [.command, .shift] {
        if !event.isARepeat { handleRedoKeyDown() }
        return
      }

      guard modifierFlags == [.command] else {
        clearUndoHistory()
        return
      }
      guard !event.isARepeat else { return }

      if isPasteKey {
        handlePasteKeyDown()
      } else if isUndoKey {
        handleUndoKeyDown()
      } else if isCopyKey {
        copyKeyDown = true
        // Cut edits the document.
        if event.keyCode == keyCode(for: .x) { clearUndoHistory() }
      } else {
        clearUndoHistory()
      }
    case .keyUp:
      if isPasteKey {
        handlePasteKeyUp()
      } else if isCopyKey && copyKeyDown {
        copyKeyDown = false
        scheduleCopyChecks()
      }
    default:
      break
    }
  }

  // Layout-aware key code of a key pressed together with ⌘.
  private func keyCode(for key: Key) -> CGKeyCode {
    if KeyboardLayout.current.commandSwitchesToQWERTY {
      return key.QWERTYKeyCode
    }

    return Sauce.shared.keyCode(for: key)
  }

  private func restartIdleTimer() {
    idleTimer?.invalidate()
    idleTimer = nil

    if endCondition == .idleFor {
      idleTimer = timer(endingWith: .idleTimeout)
    }
  }

  private func updateEmptyTimer() {
    if endCondition == .emptyFor && items.isEmpty {
      emptyTimer = emptyTimer ?? timer(endingWith: .emptyTimeout)
    } else {
      emptyTimer?.invalidate()
      emptyTimer = nil
    }
  }

  private func invalidateTimers() {
    emptyTimer?.invalidate()
    emptyTimer = nil
    idleTimer?.invalidate()
    idleTimer = nil
  }

  private func timer(endingWith reason: EndReason) -> Timer {
    let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.deactivate(reason: reason)
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  private func offMessage(_ reason: EndReason) -> String {
    let key = switch reason {
    case .emptied, .emptyTimeout:
      "queue_off_empty"
    case .idleTimeout:
      "queue_off_idle"
    case .hotkey, .replaced:
      "queue_off"
    }

    return NSLocalizedString(key, tableName: "Queue", comment: "")
  }

  private func showCount() {
    showHUD(String(format: NSLocalizedString("queue_count", tableName: "Queue", comment: ""), items.count))
  }

  private func showHUD(_ message: String) {
    guard Defaults[.queueShowHUD] else { return }

    QueueHUD.shared.show(message)
  }
}
