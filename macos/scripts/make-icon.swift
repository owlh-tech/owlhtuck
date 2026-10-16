// Ritar appikonen (assets/AppIcon.png) från menyradens uggla: vit uggla på mörk ruta i macOS ikonrutnät.
// Kör: swiftc -O scripts/make-icon.swift -o /tmp/mkicon && /tmp/mkicon Sources/StashApp/Resources/MenuIcon@2x.png assets/AppIcon.png
import AppKit
import CoreImage
// Användning: mkicon <MenuIcon@2x.png> <ut.png>
let args = CommandLine.arguments
let src = CIImage(contentsOf: URL(fileURLWithPath: args[1]))!
let S = 1024.0, owl = 600.0
// Mjuk uppskalning, sedan tröskel på alfa med smal övergång: skarpa men jämna kanter.
let scale = owl / src.extent.width
let up = src.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale, "inputAspectRatio": 1])
    .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 7]).cropped(to: CGRect(x: 0, y: 0, width: owl, height: owl))
let ctx = CIContext()
let cg = ctx.createCGImage(up, from: CGRect(x: 0, y: 0, width: owl, height: owl))!
let w = Int(owl), h = Int(owl)
var px = [UInt8](repeating: 0, count: w * h * 4)
let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
for i in 0..<(w * h) {
    let a = Double(px[i * 4 + 3]) / 255
    let t = min(max((a - 0.42) / 0.16, 0), 1)
    let v = UInt8(t * t * (3 - 2 * t) * 255)
    px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = v    // vit, förmultiplicerad
}
let owlImg = c.makeImage()!

let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
let g = NSGraphicsContext.current!.cgContext
// macOS ikonrutnät: 824 px ruta med 100 px marginal, hörnradie ~185.
let box = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: box, cornerWidth: 185, cornerHeight: 185, transform: nil)
g.saveGState()
g.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
g.addPath(path); g.setFillColor(NSColor.black.cgColor); g.fillPath()
g.restoreGState()
g.saveGState()
g.addPath(path); g.clip()
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
    NSColor(red: 0.07, green: 0.20, blue: 0.33, alpha: 1).cgColor,
    NSColor(red: 0.03, green: 0.07, blue: 0.14, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
g.drawLinearGradient(grad, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
g.restoreGState()
g.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.4).cgColor)
g.draw(owlImg, in: CGRect(x: (S - owl) / 2, y: (S - owl) / 2 - 10, width: owl, height: owl))
NSGraphicsContext.current = nil
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
