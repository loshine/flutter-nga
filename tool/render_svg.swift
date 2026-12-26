// Rasterizes an SVG into a square PNG with AppKit (macOS only).
//
// Usage: swift tool/render_svg.swift <input.svg> <output.png> <size>
import AppKit

let args = CommandLine.arguments
guard args.count == 4, let size = Int(args[3]), size > 0 else {
  FileHandle.standardError.write("usage: render_svg.swift <input.svg> <output.png> <size>\n".data(using: .utf8)!)
  exit(64)
}
// 部分 macOS 版本（如 27.3）的 NSImage 无法加载含中文注释的 SVG，先去掉注释。
guard let svg = try? String(contentsOfFile: args[1], encoding: .utf8),
  let image = NSImage(
    data: Data(
      svg.replacingOccurrences(
        of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression
      ).utf8))
else {
  FileHandle.standardError.write("failed to load \(args[1])\n".data(using: .utf8)!)
  exit(1)
}
let rep = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!
  .write(to: URL(fileURLWithPath: args[2]))
