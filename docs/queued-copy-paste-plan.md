# Implementation Plan: Queued Copy/Paste ("Queue Mode") and Copy Sound

## Summary

Add a **Queue Mode** that the user turns on and off with a global hotkey (default **⌥Q**). While it is on:

- every **⌘C** adds the copied item to the back of a first-in, first-out queue;
- every **⌘V** pastes the item at the front of the queue, then loads the next one onto the clipboard;
- copies and pastes can be mixed in any order until the chosen end rule fires.

Optional sounds and visual cues mark the mode turning on and off. A separate setting can also play a sound on **every successful copy**, whether or not Queue Mode is on.

### Relation to the existing Paste Stack

Maccy already has a **Paste Stack** (`Maccy/PasteStack.swift`, `History.startPasteStack` / `handlePasteStack`). You pick several history items in the popup, and each ⌘V pastes the next one. Queue Mode is a different feature: the queue is built from live copies, not chosen from history. It does reuse Paste Stack's way of spotting ⌘V across the system and loading the next item after each paste.

---

## 1. Behavior

| Event | While Queue Mode is on |
|---|---|
| Toggle hotkey (default ⌥Q) | Turns Queue Mode on or off. Plays the start/end sound and shows the visual cue if enabled. |
| ⌘C in any app | The copied item is added to the back of the queue. The clipboard is then reset to the item at the front of the queue. |
| ⌘V in any app | Pastes the front item. On key release, that item is removed and the next one is loaded onto the clipboard. |
| Copies and pastes mixed in any order | Supported. Only the end rule (or the hotkey) ends the mode. |

### End rules (`QueueEndCondition`)

The hotkey **always** ends the mode, whichever rule is selected.

| Rule | Ends when |
|---|---|
| `manual` | Only when the user presses the hotkey again. |
| `whenEmpty` | A paste removes the last item. It does **not** end at the start, when the queue is still empty (tracked with `hasHadItems`). |
| `emptyFor` | The queue has been empty for X seconds. The timer starts when the queue becomes empty, including right after the mode turns on. Adding an item cancels it. |
| `idleFor` | Nothing has been pasted for X seconds. The timer starts when the mode turns on and restarts after each paste. Copying does **not** restart it. |

### Copy sound

`copySound` (default: off) plays whenever Maccy records a new outside copy. It follows all existing ignore rules (ignored apps, pasteboard types, regexes, "ignore next copy").

---

## 2. New files

### `Maccy/Observables/CopyQueue.swift`

`@Observable @MainActor final class CopyQueue`, with a `static let shared` instance.

- **State:** `isActive`, `items: [QueuedItem]`, `hasHadItems`, `emptyTimer`, `idleTimer`, `keyMonitor`.
- **API:**
  - `toggle()`
  - `activate()`: calls `Accessibility.check()`, stops any running Paste Stack, installs the key monitor, starts timers, plays the start sound, updates the visual cue.
  - `deactivate(reason: EndReason)`: removes the monitor, cancels timers, clears the queue, plays the end sound, updates the visual cue.
  - `enqueueIfActive(_ item: HistoryItem)`: takes a snapshot of the item, adds it to the back, writes the front item to the clipboard, and reschedules timers.
  - `handlePasteKeyUp()`: removes the front item, writes the next item (if any), restarts the idle timer, and checks the end rules. It is a normal method so tests can call it directly.

### `QueuedItem`

A plain value type:

```swift
struct QueuedItem: Identifiable, Equatable {
  let id = UUID()
  let title: String
  let contents: [(type: String, data: Data?)]  // or a small Equatable struct
}
```

It is a **snapshot**, not a reference to the stored `HistoryItem` / `HistoryItemContent`. History-size trimming or "Clear history" may delete the original while it is still queued.

### `Maccy/QueueEndCondition.swift`

```swift
enum QueueEndCondition: String, CaseIterable, Identifiable, Defaults.Serializable {
  case manual, whenEmpty, emptyFor, idleFor
}
```

### `Maccy/FeedbackSound.swift`

```swift
enum FeedbackSound: String, CaseIterable, Identifiable, Defaults.Serializable {
  case none
  case knock, write                               // bundled (Maccy/Sounds/*.caf)
  case tink, pop, glass, ping, purr, morse,
       bottle, frog, submarine, hero, funk, basso // macOS system sounds via NSSound(named:)

  var sound: NSSound? { ... }   // .knock/.write reuse NSSound+Named.swift
  func play() { sound?.stop(); sound?.play() }   // stop first so quick repeats restart
}
```

No new audio files are needed, so there are no licensing concerns.

### `Maccy/Views/QueueHUD.swift`

A small floating panel (borderless, `.nonactivatingPanel`, ignores mouse events, `.statusBar` level) near the bottom centre of the screen that has the mouse.

- Text: "Queue on", "Queue · 3", "Queue off" / "Queue off — idle".
- Fades out after about 1.2 s and reappears on each change.
- Uses `VisualEffectView` for the background, like the popup.

---

## 3. Changes to existing files

### `Maccy/Extensions/KeyboardShortcuts.Name+Shortcuts.swift`

```swift
static let toggleQueue = Self("toggleQueue", initial: Shortcut(.q, modifiers: [.option]))
```

### `Maccy/AppDelegate.swift`

- Register the hotkey: `KeyboardShortcuts.onKeyDown(for: .toggleQueue) { CopyQueue.shared.toggle() }`. Do **not** add it to `disableUnusedGlobalHotkeys`, since it must stay global.
- Extend the new-copy hook:

  ```swift
  Clipboard.shared.onNewCopy { item in
    History.shared.add(item)
    guard !item.fromMaccy else { return }
    CopyQueue.shared.enqueueIfActive(item)
    Defaults[.copySound].play()
  }
  ```

  This hook only runs for copies that pass the existing ignore filters, so the copy sound and the queue respect them automatically.
- **Menu bar indicator** (when `queueShowMenuBarIndicator` is on): while the queue is active, swap `statusItem.button?.image` to the SF Symbol `list.number`, and show the queue count in the button title. Restore the normal icon and title (respecting `showRecentCopyInMenuBar`) when it ends. Watch `CopyQueue.shared` with the same `withObservationTracking` pattern as `synchronizeMenuIconText()`. Update the accessibility label as well.

### `Maccy/Extensions/NSPasteboard.PasteboardType+Types.swift`

Add a marker type `.fromMaccyQueue` (e.g. `"org.p0deje.Maccy.queue"`).

### `Maccy/Clipboard.swift`

- Add `@MainActor func write(_ item: QueuedItem)`:
  - Same clipboard-writing logic as `copy()`, including the `writeObjects` handling for file URLs.
  - Tags the clipboard with `.fromMaccy` and `.fromMaccyQueue`.
  - Does **not** call `Notifier.notify` (the current `copy()` always plays `.knock`).
  - Sets `changeCount = pasteboard.changeCount` right after writing.
- In `checkForChangesInPasteboard()`: if the clipboard contains `.fromMaccyQueue`, update `changeCount` and return early. Otherwise every reset of the front item would go through `History.add`, move that item to the top of history and add to its copy count.
- Change the existing outside-copy handling so that, when Queue Mode is active, the copy goes to the queue instead of ending anything:

  ```swift
  // External copy occurred. Stop the current paste stack.
  AppState.shared.history.interruptPasteStack()
  ```

  Paste Stack and Queue Mode are never active together (see below), so this only needs to stay as is plus the early return above.
- `paste()`: tag synthetic events with `CGEventField.eventSourceUserData` set to a Maccy constant, so the queue's key monitor can ignore Maccy's own fake ⌘V.

### `Maccy/Observables/History.swift`

At the start of `startPasteStack(...)`, call `CopyQueue.shared.deactivate(reason: .replaced)` if Queue Mode is active. `CopyQueue.activate()` likewise calls `interruptPasteStack()`. Having both run at once would make them fight over the clipboard.

### `Maccy/Extensions/Defaults.Keys+Names.swift`

```swift
static let queueEndCondition = Key<QueueEndCondition>("queueEndCondition", default: .manual, suite: preferencesSuite)
static let queueTimeout = Key<Int>("queueTimeout", default: 30, suite: preferencesSuite) // seconds
static let queueStartSound = Key<FeedbackSound>("queueStartSound", default: .pop, suite: preferencesSuite)
static let queueEndSound = Key<FeedbackSound>("queueEndSound", default: .bottle, suite: preferencesSuite)
static let queuePasteSound = Key<FeedbackSound>("queuePasteSound", default: .none, suite: preferencesSuite)
static let queueShowHUD = Key<Bool>("queueShowHUD", default: true, suite: preferencesSuite)
static let queueShowMenuBarIndicator = Key<Bool>("queueShowMenuBarIndicator", default: true, suite: preferencesSuite)
static let copySound = Key<FeedbackSound>("copySound", default: .none, suite: preferencesSuite)
```

### `Maccy/Settings/GeneralSettingsPane.swift`

Add a **Queue** section after the existing shortcut recorders:

- `KeyboardShortcuts.Recorder(for: .toggleQueue)`.
- An "Ends" picker (`QueueEndCondition`). When `emptyFor` or `idleFor` is selected, show a seconds field with a `Stepper` (allowed range 5–600).
- Start, end and paste sound pickers. Each previews its sound in `onChange`.
- Toggles: "Show on-screen badge" (`queueShowHUD`) and "Show in menu bar" (`queueShowMenuBarIndicator`).

Add a **Copy sound** picker to the Behavior section, also previewing in `onChange`.

If the General pane gets too long, move all of this to a new "Queue" pane (`Settings.PaneIdentifier+Panes.swift` plus the pane list in `MaccyApp.swift`).

### Localization

- Add keys to `Maccy/Settings/en.lproj/GeneralSettings.strings` (settings labels, end-rule names, sound names).
- Add keys to `Maccy/en.lproj/Localizable.strings` (HUD text, menu bar accessibility suffix).
- Other languages fall back to English until the `.bartycrouch.toml` translation tooling is run.

---

## 4. How ⌘C/⌘V are detected

### ⌘V

- A system-wide key monitor (`NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp])`), following the approach in `PasteStack.initializeIfNeeded()`:
  - matches `KeyChord.pasteKey.QWERTYKeyCode` with modifiers exactly `[.command]`;
  - ignores events whose `eventSourceUserData` carries Maccy's tag (Maccy's own `Clipboard.paste()`).
- It has to be **its own monitor** that `CopyQueue` installs in `activate()` and removes in `deactivate()`. Paste Stack's monitor is never removed.
- **On key down:** call `Clipboard.shared.checkForChangesInPasteboard()` right away to pick up any copy that polling hasn't seen yet (see the race condition below).
- **On key up:** call `handlePasteKeyUp()`. The target app has already read the clipboard by then (the same assumption Paste Stack makes).

### ⌘C

- **Not detected by key.** The queue uses Maccy's existing clipboard polling (`Clipboard.start()` → `checkForChangesInPasteboard`) through the new-copy hook, so copies made from menus or right-click menus also count.

### Race condition

Polling runs every 0.5 s by default (`clipboardCheckInterval`). If the user presses ⌘C and then ⌘V within half a second, the copy might not be in the queue yet.

1. Check the clipboard right away on ⌘V key down (above).
2. While the queue is active, also watch for ⌘C key up in the same monitor and schedule extra checks at about 50 ms and 200 ms, since apps write to the clipboard asynchronously.

### Permissions

Global key monitors need Accessibility permission. Call `Accessibility.check()` in `activate()`.

---

## 5. Edge cases

| Case | Behavior |
|---|---|
| ⌘V with an empty queue | Do nothing. The clipboard still holds whatever was last copied, so a normal paste happens. |
| Mode turns off | Leave the clipboard as it is; don't restore the old contents. |
| "Ignore copies" (⌥-click on the menu bar icon) while active | Copies are neither recorded nor queued (the hook doesn't run). |
| Same content copied twice | Queued twice. The queue keeps the user's actual sequence; history still removes duplicates as usual. |
| Original history item deleted while queued | Safe, because the queue holds snapshots. |
| Paste from the Maccy popup while active | Maccy's synthetic ⌘V is ignored by the queue monitor; the queue is not advanced. |
| Paste Stack started while active | Queue Mode turns off (reason `.replaced`). |
| Ending by end rule | Plays the end sound; the HUD says why ("Queue off — idle" / "— empty"). |
| Timers | `Timer` on the main run loop. Invalidate in `deactivate()` and whenever their condition stops applying. |

---

## 6. Tests — `MaccyTests/CopyQueueTests.swift`

- Queue order with copies and pastes mixed: copy A, copy B, paste → A, copy C, paste → B, paste → C.
- `whenEmpty`: does not end right after turning on; ends after the last item is pasted.
- `emptyFor` / `idleFor`: use a short timeout or an injectable clock/timer factory; check that the timer resets on enqueue (`emptyFor`) or paste (`idleFor`) and does **not** reset on copy for `idleFor`.
- Writing the front item (`.fromMaccyQueue`) doesn't change history order or `numberOfCopies`.
- Turning the queue on stops the Paste Stack, and starting a Paste Stack turns the queue off.
- Snapshots survive deletion of the original `HistoryItem`.
- `FeedbackSound.allCases` all resolve to a non-nil `NSSound` (except `.none`).

Real key events can't be unit tested, so `handlePasteKeyUp()` and the ⌘C-check scheduling are normal methods the tests call directly.

**Manual check before release:** TextEdit, Safari, VS Code, Terminal, and one Electron app (e.g. Slack). Also check with a non-QWERTY layout and with a "Dvorak – QWERTY ⌘" layout.

---

## 7. Order of work

1. **`FeedbackSound` and the copy sound setting.** Small, independent, and can ship as its own PR.
2. **`CopyQueue` core:** `QueuedItem`, `Clipboard.write`, the `.fromMaccyQueue` marker, the hotkey, the ⌘V/⌘C monitor, tagging Maccy's synthetic events, and the Paste Stack mutual exclusion.
3. **End rules and timers.**
4. **Visual feedback:** the menu bar indicator, then `QueueHUD`.
5. **Settings UI, localization and tests.**
6. *(Optional, later)* Show the current queue in the popup by reusing `PasteStackView` / `PasteStackPreviewView`.

## 8. Defaults chosen (adjust if needed)

- Queue order: first in, first out (oldest copy pasted first).
- End rule: `manual`; timeout 30 s for `emptyFor` / `idleFor`.
- Start sound `pop`, end sound `bottle`, paste sound off, copy sound off.
- On-screen badge and menu bar indicator both on.
- Turning the mode off leaves the clipboard as it is.
- Duplicates are queued, not removed.
