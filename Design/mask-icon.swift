import AppKit
let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
var rect = CGRect(x: 0, y: 0, width: src.size.width, height: src.size.height)
let cg = src.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
let crop = cg.cropping(to: CGRect(x: 130, y: 135, width: 1000, height: 1000))!
let size = 1024, box = CGRect(x: 100, y: 100, width: 824, height: 824)
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let path = NSBezierPath(roundedRect: box, xRadius: 185, yRadius: 185).cgPath
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor(calibratedRed: 0.8, green: 0.87, blue: 0.95, alpha: 1).cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(path); ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(crop, in: box)
let out = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
