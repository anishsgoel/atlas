import Cocoa
import Quartz

/// Everything the file browser UI calls. Kept apart from SolNative.swift so
/// upstream changes stay easy to merge.
extension SolNative {
  private static let operationQueue = DispatchQueue(label: "sol.files.operations")

  /// `right` and `left` say whether those arrows navigate when the caret is at
  /// the end of the input. Otherwise they move the caret as usual.
  @objc func setFileBrowserKeys(_ active: Bool, left: Bool, right: Bool) {
    DispatchQueue.main.async {
      HotKeyManager.shared.fileBrowserKeys = active ? (left: left, right: right) : nil
    }
  }

  @objc func listFolder(
    _ path: String, showHidden: Bool,
    resolver resolve: @escaping RCTPromiseResolveBlock,
    rejecter reject: @escaping RCTPromiseRejectBlock
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        resolve(try FileOperations.list(path, showHidden: showHidden).map(\.dictionary))
      } catch {
        reject("files", error.localizedDescription, error)
      }
    }
  }

  @objc func searchFiles(
    _ text: String, options: NSDictionary,
    resolver resolve: @escaping RCTPromiseResolveBlock,
    rejecter _: @escaping RCTPromiseRejectBlock
  ) {
    let scope = options["scope"] as? String ?? "index"
    let filter = FileSearchFilter(
      foldersOnly: options["kind"] as? String == "folder",
      filesOnly: options["kind"] as? String == "file",
      extensions: options["extensions"] as? [String] ?? [])
    DispatchQueue.global(qos: .userInitiated).async {
      var entries: [FileEntry]
      if let spotlight = SpotlightSearch.Scope(rawValue: scope) {
        entries = SpotlightSearch.search(text, scope: spotlight).filter { entry in
          if filter.foldersOnly && !entry.isFolder { return false }
          if filter.filesOnly && entry.isFolder { return false }
          let ext = (entry.name as NSString).pathExtension.lowercased()
          return filter.extensions.isEmpty || filter.extensions.contains(ext)
        }
      } else {
        entries = FileSearchIndex.shared.search(text, filter: filter)
      }
      resolve(entries.map(\.dictionary))
    }
  }

  /// Details for paths that still exist.
  @objc func describeFiles(
    _ paths: [String],
    resolver resolve: @escaping RCTPromiseResolveBlock,
    rejecter _: @escaping RCTPromiseRejectBlock
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      resolve(paths.compactMap { FileEntry(url: URL(fileURLWithPath: $0))?.dictionary })
    }
  }

  /// Changes files on disk. Resolves with the resulting paths, or for "undo"
  /// with a description of what was undone.
  @objc func changeFiles(
    _ operation: String, paths: [String], argument: String,
    resolver resolve: @escaping RCTPromiseResolveBlock,
    rejecter reject: @escaping RCTPromiseRejectBlock
  ) {
    SolNative.operationQueue.async {
      let files = FileOperations.shared
      do {
        switch operation {
        case "move": resolve(try files.move(paths, to: argument))
        case "copy": resolve(try files.copy(paths, to: argument))
        case "rename": resolve(try files.rename(paths.first ?? "", to: argument))
        case "newFolder": resolve(try files.newFolder(named: argument, in: paths.first ?? ""))
        case "duplicate": resolve(try files.duplicate(paths))
        case "compress": resolve(try files.compress(paths))
        case "trash":
          try files.trash(paths)
          resolve([String]())
        case "undo": resolve(try files.undo())
        default: reject("files", "Unknown operation \(operation)", nil)
        }
      } catch {
        reject("files", error.localizedDescription, error)
      }
    }
  }

  @objc func appsForFile(
    _ path: String,
    resolver resolve: @escaping RCTPromiseResolveBlock,
    rejecter _: @escaping RCTPromiseRejectBlock
  ) {
    let url = URL(fileURLWithPath: path)
    let preferred = NSWorkspace.shared.urlForApplication(toOpen: url)
    var apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
    if let preferred {
      apps.removeAll { $0 == preferred }
      apps.insert(preferred, at: 0)
    }
    resolve(
      apps.map { app in
        [
          "path": app.path,
          "name": app.deletingPathExtension().lastPathComponent,
        ]
      })
  }

  /// Actions that hand files to macOS without changing them.
  @objc func performFileAction(_ action: String, paths: [String], argument: String) {
    DispatchQueue.main.async {
      let urls = paths.map { URL(fileURLWithPath: $0) }
      let workspace = NSWorkspace.shared
      switch action {
      case "open":
        urls.forEach { workspace.open($0) }
      case "openWith":
        workspace.open(
          urls, withApplicationAt: URL(fileURLWithPath: argument), configuration: NSWorkspace.OpenConfiguration())
      case "reveal":
        workspace.activateFileViewerSelecting(urls)
      case "copy":
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
      case "terminal":
        let ids = ["com.googlecode.iterm2", "com.apple.Terminal"]
        if let app = ids.lazy.compactMap({
          workspace.urlForApplication(withBundleIdentifier: $0)
        }).first {
          workspace.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
      case "info":
        for path in paths {
          let escaped = path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
          let error = AppleScriptHelper.runAppleScript(
            """
            tell application "Finder"
              open information window of ((POSIX file "\(escaped)") as alias)
              activate
            end tell
            """)
          if let error { NSLog("Get Info failed: %@", error) }
        }
      case "airdrop", "email":
        NSApp.activate(ignoringOtherApps: true)
        NSSharingService(named: action == "email" ? .composeEmail : .sendViaAirDrop)?
          .perform(withItems: urls)
      case "togglePreview":
        QuickLookController.shared.toggle(urls)
      case "updatePreview":
        QuickLookController.shared.update(urls)
      default:
        NSLog("Unknown file action %@", action)
      }
    }
  }
}

/// Quick Look panel that follows the selection while Sol keeps the keyboard.
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
  static let shared = QuickLookController()

  private var urls: [URL] = []
  private var lastToggle = Date.distantPast

  /// True while the preview's opening or closing animation may still be running.
  var isSettling: Bool { Date().timeIntervalSince(lastToggle) < 1.5 }

  var isVisible: Bool {
    QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
  }

  // The panel's own isKeyWindow can stay true after it has lost the keyboard
  var isKey: Bool { isVisible && NSApp.keyWindow === QLPreviewPanel.shared() }

  func toggle(_ urls: [URL]) {
    if isVisible {
      close()
    } else if !urls.isEmpty, let panel = QLPreviewPanel.shared() {
      self.urls = urls
      lastToggle = Date()
      panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
      panel.orderFront(nil)
      panel.reloadData()
    }
  }

  func update(_ urls: [URL]) {
    guard isVisible, self.urls != urls else { return }
    self.urls = urls
    urls.isEmpty ? close() : QLPreviewPanel.shared().reloadData()
  }

  func close() {
    guard isVisible else { return }
    lastToggle = Date()
    QLPreviewPanel.shared().orderOut(nil)
  }

  func begin(_ panel: QLPreviewPanel) {
    panel.dataSource = self
    panel.delegate = self
  }

  func end(_ panel: QLPreviewPanel) {
    panel.dataSource = nil
    panel.delegate = nil
  }

  func numberOfPreviewItems(in _: QLPreviewPanel!) -> Int { urls.count }

  func previewPanel(_: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    index < urls.count ? urls[index] as NSURL : nil
  }
}
