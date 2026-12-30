import Foundation
import Quartz

let appDelegate = NSApp.delegate as? AppDelegate

// The window server's own blur, which iTerm uses too. NSVisualEffectView can't be
// used here because its materials add a gray tint, so black would not stay black.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> UInt32
@_silgen_name("CGSSetWindowBackgroundBlurRadius")
@discardableResult
private func CGSSetWindowBackgroundBlurRadius(
  _ connection: UInt32, _ window: UInt32, _ radius: Int32
) -> Int32

/// Matches iTerm: pure black in dark mode, near white in light mode.
private enum Backdrop {
  static let opacity: CGFloat = 0.82
  static let blurRadius: Int32 = 24
  static let color = NSColor(name: nil) { appearance in
    let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    return NSColor(srgbRed: isDark ? 0 : 0.98, green: isDark ? 0 : 0.98,
      blue: isDark ? 0 : 0.98, alpha: opacity)
  }
}

final class Panel: NSPanel, NSWindowDelegate {
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    self.hasShadow = true
    self.level = .floating
    self.collectionBehavior.insert(.fullScreenAuxiliary)
    self.collectionBehavior.insert(.canJoinAllSpaces)
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.isMovableByWindowBackground = true
    self.isReleasedWhenClosed = false
    self.isOpaque = false
    self.delegate = self
    self.backgroundColor = Backdrop.color

    let content = NSView(frame: .zero)
    content.autoresizingMask = [.width, .height]
    content.wantsLayer = true
    self.contentView = content
    applyBlur()
  }

  private func applyBlur() {
    guard windowNumber > 0 else { return }
    CGSSetWindowBackgroundBlurRadius(
      CGSMainConnectionID(), UInt32(windowNumber), Backdrop.blurRadius)
  }

  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  func windowDidResignKey(_ notification: Notification) {
    DispatchQueue.main.async {
      // Clicking into the preview shouldn't dismiss the list behind it.
      if QuickLookController.shared.isKey { return }
      // macOS gives the keyboard to the app behind Atlas when a preview has
      // finished opening or closing. Take it back, unless the user clicked away.
      if self.isVisible, QuickLookController.shared.isSettling, NSEvent.pressedMouseButtons == 0 {
        self.makeKey()
        return
      }
      PanelManager.shared.hideWindow()
    }
  }

  override func setIsVisible(_ visible: Bool) {
    if !visible { QuickLookController.shared.close() }
    super.setIsVisible(visible)
    if visible { applyBlur() }
  }

  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
    return true
  }

  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
    QuickLookController.shared.begin(panel)
  }

  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
    QuickLookController.shared.end(panel)
    if isVisible { makeKey() }
  }
}
