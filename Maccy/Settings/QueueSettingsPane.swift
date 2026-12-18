import Defaults
import KeyboardShortcuts
import Settings
import SwiftUI

struct FeedbackSoundPicker: View {
  let label: LocalizedStringKey
  @Binding var selection: FeedbackSound

  var body: some View {
    Picker(selection: $selection) {
      ForEach(FeedbackSound.allCases) { sound in
        Text(sound.title).tag(sound)
      }
    } label: {
      Text(label, tableName: "QueueSettings")
    }
    .labelsHidden()
    .accessibilityLabel(Text(label, tableName: "QueueSettings"))
    .frame(width: 180, alignment: .leading)
    .onChange(of: selection) { _, sound in
      sound.play()
    }
  }
}

// Shows whether Queue Mode has everything it needs to work.
struct QueueRequirementsView: View {
  @State private var accessibilityAllowed = Accessibility.allowed
  @State private var hasShortcut = KeyboardShortcuts.getShortcut(for: .toggleQueue) != nil
  @State private var lastChecked: Date?

  // Posted by KeyboardShortcuts, which keeps the name internal.
  private static let shortcutDidChange = Notification.Name("KeyboardShortcuts_shortcutByNameDidChange")

  private var isReady: Bool { accessibilityAllowed && hasShortcut }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      requirement(
        isMet: accessibilityAllowed,
        title: "AccessibilityAllowed",
        missingTitle: "AccessibilityMissing"
      )
      requirement(
        isMet: hasShortcut,
        title: "ShortcutSet",
        missingTitle: "ShortcutMissing"
      )

      Text(isReady ? "RequirementsReady" : "AccessibilityNotice", tableName: "QueueSettings")
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.secondary)
        .controlSize(.small)
        .frame(maxWidth: 340, alignment: .leading)

      HStack {
        Button {
          check()
        } label: {
          Text("CheckRequirements", tableName: "QueueSettings")
        }

        if !accessibilityAllowed {
          Button {
            Accessibility.requestAccess()
          } label: {
            Text("OpenAccessibilitySettings", tableName: "QueueSettings")
          }
        }

        if lastChecked != nil {
          Text(isReady ? "CheckPassed" : "CheckFailed", tableName: "QueueSettings")
            .foregroundStyle(isReady ? .green : .orange)
            .controlSize(.small)
        }
      }
    }
    .onAppear { refresh() }
    // Pick up changes made in System Settings.
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: Self.shortcutDidChange)) { _ in
      refresh()
    }
  }

  private func requirement(isMet: Bool, title: LocalizedStringKey, missingTitle: LocalizedStringKey) -> some View {
    Label {
      Text(isMet ? title : missingTitle, tableName: "QueueSettings")
    } icon: {
      Image(systemName: isMet ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        .foregroundStyle(isMet ? .green : .orange)
    }
    .accessibilityElement(children: .combine)
  }

  private func check() {
    refresh()
    lastChecked = Date()
  }

  private func refresh() {
    accessibilityAllowed = Accessibility.allowed
    hasShortcut = KeyboardShortcuts.getShortcut(for: .toggleQueue) != nil
  }
}

struct QueueSettingsPane: View {
  private static let timeoutRange = 5...600

  @Default(.queueEndCondition) private var endCondition
  @Default(.queueTimeout) private var timeout
  @Default(.queueStartSound) private var startSound
  @Default(.queueEndSound) private var endSound
  @Default(.queuePasteSound) private var pasteSound

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(
        bottomDivider: true,
        label: { Text("Requirements", tableName: "QueueSettings") }
      ) {
        QueueRequirementsView()
      }

      Settings.Section(label: { Text("Toggle", tableName: "QueueSettings") }) {
        KeyboardShortcuts.Recorder(for: .toggleQueue)
          .help(Text("ToggleTooltip", tableName: "QueueSettings"))
          .accessibilityLabel(Text("Toggle", tableName: "QueueSettings"))
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Ends", tableName: "QueueSettings") }
      ) {
        Picker("", selection: $endCondition) {
          ForEach(QueueEndCondition.allCases) { condition in
            Text(condition.title).tag(condition)
          }
        }
        .labelsHidden()
        .accessibilityLabel(Text("Ends", tableName: "QueueSettings"))
        .frame(width: 220, alignment: .leading)

        if endCondition.usesTimeout {
          HStack {
            TextField("", value: $timeout, format: .number)
              .frame(width: 60)
              .accessibilityLabel(Text("Seconds", tableName: "QueueSettings"))
            Stepper("", value: $timeout, in: Self.timeoutRange)
              .labelsHidden()
            Text("Seconds", tableName: "QueueSettings")
          }
          .onChange(of: timeout) { _, value in
            timeout = min(max(value, Self.timeoutRange.lowerBound), Self.timeoutRange.upperBound)
          }
        }
      }

      Settings.Section(label: { Text("StartSound", tableName: "QueueSettings") }) {
        FeedbackSoundPicker(label: "StartSound", selection: $startSound)
      }
      Settings.Section(label: { Text("EndSound", tableName: "QueueSettings") }) {
        FeedbackSoundPicker(label: "EndSound", selection: $endSound)
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("PasteSound", tableName: "QueueSettings") }
      ) {
        FeedbackSoundPicker(label: "PasteSound", selection: $pasteSound)
      }

      Settings.Section(title: "") {
        Defaults.Toggle(key: .queueRequeueOnUndo) {
          Text("RequeueOnUndo", tableName: "QueueSettings")
        }
        .help(Text("RequeueOnUndoTooltip", tableName: "QueueSettings"))
        Defaults.Toggle(key: .queueShowHUD) {
          Text("ShowHUD", tableName: "QueueSettings")
        }
        Defaults.Toggle(key: .queueShowMenuBarIndicator) {
          Text("ShowMenuBarIndicator", tableName: "QueueSettings")
        }
      }
    }
  }
}

#Preview {
  QueueSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
