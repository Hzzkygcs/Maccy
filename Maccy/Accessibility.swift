import AppKit

struct Accessibility {
  static var allowed: Bool { AXIsProcessTrustedWithOptions(nil) }

  static let settingsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
  )!

  // Adds Maccy to the Accessibility list and opens System Settings so the user can allow it.
  static func requestAccess() {
    // Value of `kAXTrustedCheckOptionPrompt`, which is not concurrency-safe to reference.
    let prompt = "AXTrustedCheckOptionPrompt"
    _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    NSWorkspace.shared.open(settingsURL)
  }

  static func check() {
    guard !allowed else {
      return
    }
  }
}
