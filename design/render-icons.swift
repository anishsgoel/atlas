// Run from the project folder: swift design/render-icons.swift
import AppKit

let source = NSImage(contentsOfFile: "design/atlas-icon.svg")!
func render(_ path: String, _ pixels: Int, trimmed: Bool = false) {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  NSGraphicsContext.current?.imageInterpolation = .high
  // Inside the app the tile fills the image instead of having an icon's margin
  let margin = trimmed ? CGFloat(pixels) * 100 / 824 : 0
  source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels).insetBy(dx: -margin, dy: -margin))
  try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let icons = "macos/sol-macOS/Assets.xcassets/AppIcon.appiconset/"
for size in [16, 32, 128, 256, 512] {
  render(icons + "icon_\(size)@1x.png", size)
  render(icons + "icon_\(size)@2x.png", size * 2)
}
render("src/assets/logoMinimal.png", 560, trimmed: true)
render("src/assets/logoMinimalWhite.png", 602, trimmed: true)
render("src/assets/smallLogo.png", 128, trimmed: true)
