import Carbon
import Cocoa
import Foundation
import HotKey

final class HotKeyManager {
  let handledKeys: [UInt16] = [53, 123, 124, 126, 125, 36, 48]
  // j, k, n, p - used as vim/emacs-style up/down aliases when control is held
  let controlNavKeys: [UInt16] = [38, 40, 45, 35]
  let numberchars: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
  public var catchHorizontalArrowsPress = false
  public var catchVerticalArrowsPress = true
  public var catchEnterPress = true
  /// Set while the file browser is open.
  public var fileBrowserKeys: (left: Bool, right: Bool)?
  // s, c, z, y, r, n and ".", which the file browser uses with command.
  // Not delete: command-delete has to keep clearing the typed text.
  private let fileBrowserCommandKeys: [UInt16] = [1, 8, 6, 16, 15, 45, 47]
  private var shiftPressed = false
  private var controlPressed = false
  private var f18Down = false

  public let settingsHotKey = HotKey(key: .comma, modifiers: [.command])
  public var mainHotKey = HotKey(key: .space, modifiers: [.command])

  private var hotkeys: [HotKey] = []
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var capsLockMappingApplied = false

  static public let shared = HotKeyManager()

  private init() {
    settingsHotKey.keyUpHandler = {
      SolEmitter.sharedInstance.onShow(target: "SETTINGS")
    }
    mainHotKey.keyUpHandler = PanelManager.shared.toggle

    NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      // 36 enter
      // 123 arrow left
      // 124 arrow right
      // 125 arrow down
      // 126 arrow up
      if $0.keyCode == 53 && QuickLookController.shared.isVisible {
        QuickLookController.shared.close()
        return nil
      }

      if $0.keyCode == 123 || $0.keyCode == 124 {
        let isCaught =
          self.fileBrowserKeys == nil
          ? self.catchHorizontalArrowsPress : self.fileBrowserCatchesArrow($0)
        if !isCaught { return $0 }
      }

      if ($0.keyCode == 125 || $0.keyCode == 126)
        && !self
          .catchVerticalArrowsPress
      {
        return $0
      }

      // Let the input method commit active marked text before treating Enter
      // as an action on the selected result.
      if $0.keyCode == 36,
        let textInputClient = $0.window?.firstResponder as? NSTextInputClient,
        textInputClient.hasMarkedText()
      {
        return $0
      }

      if $0.keyCode == 36 && !self.catchEnterPress {
        return $0
      }

      let metaPressed = $0.modifierFlags.contains(.command)
      let shiftPressed = $0.modifierFlags.contains(.shift)
      let controlPressed = $0.modifierFlags.contains(.control)

      SolEmitter.sharedInstance.keyDown(
        key: $0.characters,
        keyCode: $0.keyCode,
        meta: metaPressed,
        shift: shiftPressed,
        control: controlPressed,
        alt: $0.modifierFlags.contains(.option)
      )

      // While typing a name these keep their usual text editing meaning
      if self.fileBrowserKeys?.right == true && metaPressed
        && self.fileBrowserCommandKeys.contains($0.keyCode)
      {
        return nil
      }

      if self.handledKeys.contains($0.keyCode) {
        return nil
      }

      // Prevent control+j/k/n/p from falling through to the focused text field,
      // where AppKit's default emacs-style bindings would move/insert instead
      // of changing the list selection (handled as up/down aliases in JS).
      if controlPressed && self.controlNavKeys.contains($0.keyCode) {
        return nil
      }

      if metaPressed && $0.characters != nil
        && self.numberchars
          .contains($0.characters!)
      {
        return nil
      }

      return $0
    }

    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) {
      if $0.modifierFlags.contains(.command) {
        SolEmitter.sharedInstance.keyDown(
          key: "command",
          keyCode: 55,
          meta: true,
          shift: self.shiftPressed,
          control: self.controlPressed
        )
      } else {
        SolEmitter.sharedInstance.keyUp(
          key: "command",
          keyCode: 55,
          meta: false,
          shift: self.shiftPressed,
          control: self.controlPressed
        )
      }

      if $0.modifierFlags.contains(.shift) {
        self.shiftPressed = true
        SolEmitter.sharedInstance.keyDown(
          key: "shift",
          keyCode: 60,
          meta: false,
          shift: self.shiftPressed,
          control: self.controlPressed
        )
      } else {
        self.shiftPressed = false
        SolEmitter.sharedInstance.keyUp(
          key: "shift",
          keyCode: 60,
          meta: false,
          shift: self.shiftPressed,
          control: self.controlPressed
        )
      }

      if $0.modifierFlags.contains(.control) {
        self.controlPressed = true
        SolEmitter.sharedInstance
          .keyDown(
            key: "control",
            keyCode: 59,
            meta: false,
            shift: self.shiftPressed,
            control: self.controlPressed
          )
      } else {
        self.controlPressed = false
        SolEmitter.sharedInstance
          .keyUp(
            key: "control",
            keyCode: 59,
            meta: false,
            shift: self.shiftPressed,
            control: self.controlPressed
          )
      }

      return $0
    }
  }

  /// Horizontal arrows only navigate when they'd do nothing useful in the text.
  private func fileBrowserCatchesArrow(_ event: NSEvent) -> Bool {
    guard let keys = fileBrowserKeys else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
    if modifiers == .option { return keys.right }
    guard modifiers.isEmpty, event.keyCode == 123 ? keys.left : keys.right else { return false }
    guard let editor = event.window?.firstResponder as? NSTextView else { return true }
    return editor.selectedRange() == NSRange(location: (editor.string as NSString).length, length: 0)
  }

  deinit {
    if capsLockMappingApplied {
      resetCapsLockMapping()
    }
    if let eventTap = eventTap {
      CFMachPortInvalidate(eventTap)
    }

    if let src = runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
    }
  }

  func updateHotkeys(hotkeyMap: [String: String]) {
    hotkeys.removeAll()

    for (key, value) in hotkeyMap {
      let components = value.split(separator: "+").map { String($0) }
      var modifiers: NSEvent.ModifierFlags = []
      var keyValue: Key?

      for component in components {
        switch component
          .lowercased()
          .trimmingCharacters(in: .whitespacesAndNewlines)
        {
        case "⌘":
          modifiers.insert(.command)
        case "cmd":
          modifiers.insert(.command)
        case "command":
          modifiers.insert(.command)
        case "⌃":
          modifiers.insert(.control)
        case "control":
          modifiers.insert(.control)
        case "⌥":
          modifiers.insert(.option)
        case "option":
          modifiers.insert(.option)
        case "⇧":
          modifiers.insert(.shift)
        case "shift":
          modifiers.insert(.shift)
        case "space":
          keyValue = .space
        case "up":
          keyValue = .upArrow
        case "down":
          keyValue = .downArrow
        case "left":
          keyValue = .leftArrow
        case "right":
          keyValue = .rightArrow
        case "return":
          keyValue = .return
        default:
          keyValue = Key(string: component)
        }
      }

      guard let finalKey = keyValue else { continue }
      let hotKey = HotKey(key: finalKey, modifiers: modifiers)

      hotKey.keyUpHandler = {
        SolEmitter.sharedInstance.onHotkey(id: key)
      }
      hotkeys.append(hotKey)
    }
  }

  private func resetCapsLockMapping() {
    executeHidutil(payload: ["UserKeyMapping": []])
  }

  private func setCapsLockMapping() {
    let mapping: [[String: Any]] = [
      [
        "HIDKeyboardModifierMappingSrc": 0x7_0000_0039,
        "HIDKeyboardModifierMappingDst": 0x7_0000_006D,
      ]
    ]
    executeHidutil(payload: ["UserKeyMapping": mapping])
    capsLockMappingApplied = true
  }

  private func executeHidutil(payload: [String: Any]) {
    guard
      let data = try? JSONSerialization.data(
        withJSONObject: payload,
        options: []
      ),
      let json = String(data: data, encoding: .utf8)
    else { return }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
    proc.arguments = ["property", "--set", json]
    do {
      try proc.run()
      proc.waitUntilExit()
    } catch { NSLog("hidutil failed: \(error)") }
  }

  func resetCapsLockMonitoring() {
    // Only touch hidutil if Sol itself applied the mapping. Otherwise this
    // would clobber a user's own hidutil configuration (e.g. custom
    // Vim/tmux bindings) every time this is called, even when the Hyper
    // Key setting was never turned on.
    if capsLockMappingApplied {
      resetCapsLockMapping()
      capsLockMappingApplied = false
    }
    if let eventTap = eventTap {
      CGEvent.tapEnable(tap: eventTap, enable: false)
      CFMachPortInvalidate(eventTap)
    }
  }

  func setupCapsLockMonitoring() {
    let mask =
      (1 << CGEventType.keyDown.rawValue)
      | (1 << CGEventType.keyUp.rawValue)
      | (1 << CGEventType.flagsChanged.rawValue)

    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: CGEventMask(mask),
        callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
          let manager = Unmanaged<HotKeyManager>.fromOpaque(refcon!).takeUnretainedValue()
          return manager.handleCapsLockEvent(proxy: proxy, type: type, event: event)
        },
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      )
    else {
      print("Failed to create event tap for caps lock monitoring")
      return
    }

    eventTap = tap

    runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    setCapsLockMapping()
  }

  private func handleCapsLockEvent(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent
  )
    -> Unmanaged<CGEvent>?
  {
    if type == .keyDown || type == .keyUp {
      let code = UInt8(event.getIntegerValueField(.keyboardEventKeycode))
      if code == UInt8(kVK_F18) {
        if type == .keyDown {
          f18Down = true
        } else {
          f18Down = false
        }
        return nil
      }
    }

    // Long press is ALWAYS hyperkey - apply hyperkey modifiers when F18 is held
    if f18Down {
      return handleHyperKeyModifiers(type: type, event: event)
    }

    return Unmanaged.passUnretained(event)
  }

  private func handleHyperKeyModifiers(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    // Only modify non-F18 key events
    let code = UInt8(event.getIntegerValueField(.keyboardEventKeycode))
    if code != UInt8(kVK_F18) {
      // Get the current flags from the event
      let currentFlags = event.flags

      // Create base hyper key modifiers (Command + Control + Option)
      var hyperFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

      // Add shift by default if includeShift flag is set
      //      if includeShift {
      hyperFlags.insert(.maskShift)
      //      }

      // if currentFlags.contains(.maskSecondaryFn) {
      //   hyperFlags.insert(.maskSecondaryFn)
      // }

      event.flags = hyperFlags
    }

    return Unmanaged.passUnretained(event)
  }

}
