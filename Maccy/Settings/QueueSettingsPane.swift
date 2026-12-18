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

struct QueueSettingsPane: View {
  private static let timeoutRange = 5...600

  @Default(.queueEndCondition) private var endCondition
  @Default(.queueTimeout) private var timeout
  @Default(.queueStartSound) private var startSound
  @Default(.queueEndSound) private var endSound
  @Default(.queuePasteSound) private var pasteSound

  var body: some View {
    Settings.Container(contentWidth: 450) {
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
