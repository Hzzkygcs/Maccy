import AppKit
import SwiftUI

private struct QueueHUDView: View {
  let message: String

  var body: some View {
    Text(message)
      .font(.headline)
      .monospacedDigit()
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .background(VisualEffectView())
      .clipShape(.rect(cornerRadius: 10))
      .fixedSize()
  }
}

// A badge near the bottom of the screen which never takes focus or mouse events.
@MainActor
final class QueueHUD {
  static let shared = QueueHUD()

  private var panel: NSPanel?
  private var hideTask: Task<Void, Never>?

  func show(_ message: String) {
    let panel = panel ?? makePanel()
    self.panel = panel

    let view = NSHostingView(rootView: QueueHUDView(message: message))
    panel.contentView = view
    panel.setContentSize(view.fittingSize)

    let mouseLocation = NSEvent.mouseLocation
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main {
      let frame = screen.visibleFrame
      panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 80))
    }

    // Replace a fade-out which may still be running.
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      panel.animator().alphaValue = 1
    }
    panel.orderFrontRegardless()

    hideTask?.cancel()
    hideTask = Task {
      try? await Task.sleep(for: .milliseconds(1_200))
      guard !Task.isCancelled else { return }

      await NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.3
        panel.animator().alphaValue = 0
      }
      guard !Task.isCancelled else { return }

      panel.orderOut(nil)
    }
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.level = .statusBar
    panel.ignoresMouseEvents = true
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    return panel
  }
}
