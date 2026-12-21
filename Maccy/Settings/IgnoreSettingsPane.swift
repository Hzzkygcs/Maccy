import SwiftUI
import Defaults

struct IgnoreSettingsPane: View {
  var body: some View {
    VStack(alignment: .leading) {
      TabView {
        IgnoreApplicationsSettingsView()
          .tabItem {
            Text("ApplicationsTab", tableName: "IgnoreSettings")
          }
        IgnorePasteboardTypesSettingsView()
          .tabItem {
            Text("PasteboardTypesTab", tableName: "IgnoreSettings")
          }
        IgnoreRegexpsSettingsView()
          .tabItem {
            Text("RegexpTab", tableName: "IgnoreSettings")
          }
      }

      // Default values are shown in languages that don't have a translation yet.
      Defaults.Toggle(key: .ignoreRemotePasswords) {
        Text(String(
          localized: "IgnoreRemotePasswords",
          defaultValue: "Ignore likely passwords from Universal Clipboard",
          table: "IgnoreSettings"
        ))
      }

      Text(String(
        localized: "IgnoreRemotePasswordsDescription",
        defaultValue: """
          Skips text copied on another Apple device that looks like a password: \
          8 or more characters, no spaces, mixed character types. \
          This is a guess: simple passwords are still saved, and some codes or file names may be skipped.
          """,
        table: "IgnoreSettings"
      ))
      .fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(.gray)
      .controlSize(.small)
    }
    .frame(maxWidth: 500, minHeight: 400)
    .padding()
  }
}

#Preview {
  IgnoreSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
