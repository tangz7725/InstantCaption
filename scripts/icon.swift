import AppKit

// Render a local app icon at Retina and non-Retina sizes.
for base in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = base * scale
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: rep)
    else { exit(1) }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let shape = NSBezierPath(
      roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 194, yRadius: 194)
    NSGradient(
      starting: NSColor(srgbRed: 0.06, green: 0.15, blue: 0.28, alpha: 1),
      ending: NSColor(srgbRed: 0.11, green: 0.33, blue: 0.52, alpha: 1))!.draw(in: shape, angle: 70)
    let mint = NSColor(srgbRed: 0.32, green: 0.95, blue: 0.8, alpha: 1)
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
      color.setFill()
      NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 30, yRadius: 30)
        .fill()
    }
    for (i, h) in [96.0, 184, 290, 164, 226, 116, 70].enumerated() {
      bar(242 + CGFloat(80 * i), 614 - h / 2, 60, h, mint)
    }
    bar(242, 361, 540, 58, .white)
    bar(242, 259, 354, 58, .white)
    bar(632, 259, 150, 58, mint)
    ctx.flushGraphics()
    let name = ".build/App.iconset/icon_\(base)x\(base)\(scale==2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
  }
}
func big(_ value: Int) -> Data {
  var size = UInt32(value).bigEndian
  return withUnsafeBytes(of: &size) { Data($0) }
}
var body = Data()
for (type, name) in [
  ("icp4", "16x16"), ("icp5", "32x32"), ("ic11", "16x16@2x"), ("ic12", "32x32@2x"),
  ("ic07", "128x128"), ("ic13", "128x128@2x"), ("ic08", "256x256"), ("ic14", "256x256@2x"),
  ("ic09", "512x512"), ("ic10", "512x512@2x"),
] {
  let bytes = try Data(contentsOf: URL(fileURLWithPath: ".build/App.iconset/icon_\(name).png"))
  body += Data(type.utf8) + big(bytes.count + 8) + bytes
}
try (Data("icns".utf8) + big(body.count + 8) + body).write(
  to: URL(fileURLWithPath: ".build/App.icns"))
