import AppKit
import CoreGraphics
import Foundation

// Original Melatonin icon: pearl-and-amber capsule over a luminous indigo gradient.
// Draw each native iconset resolution directly; do not reuse any third-party art.
guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift scripts/icon.swift <output-directory>")
}
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let variants = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r:CGFloat, _ g:CGFloat, _ b:CGFloat, _ a:CGFloat = 1) -> CGColor {
    CGColor(red:r, green:g, blue:b, alpha:a)
}
func gradient(_ colors:[CGColor], _ locations:[CGFloat]) -> CGGradient {
    CGGradient(colorsSpace:space, colors:colors as CFArray, locations:locations)!
}

for (size, scale) in variants {
    let n = size * scale
    let ctx = CGContext(data:nil, width:n, height:n, bitsPerComponent:8,
                        bytesPerRow:0, space:space,
                        bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.clear(CGRect(x:0,y:0,width:CGFloat(n),height:CGFloat(n)))
    ctx.scaleBy(x:CGFloat(n)/1024, y:CGFloat(n)/1024)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    let square = CGRect(x:75, y:75, width:874, height:874)
    let squarePath = CGPath(roundedRect:square, cornerWidth:200, cornerHeight:200, transform:nil)
    ctx.addPath(squarePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([
        color(0.055,0.080,0.245), color(0.145,0.175,0.570), color(0.330,0.125,0.610)
    ], [0,0.52,1]), start:CGPoint(x:120,y:110), end:CGPoint(x:905,y:925), options:[])
    // Broad, soft light fields add depth without imitating another app's
    // emblem, or introducing texture that becomes noise at small sizes.
    ctx.drawRadialGradient(gradient([
        color(0.120,0.680,0.980,0.70), color(0.110,0.410,0.990,0.34), color(0.110,0.340,0.950,0)
    ], [0,0.42,1]), startCenter:CGPoint(x:170,y:880), startRadius:0,
       endCenter:CGPoint(x:170,y:880), endRadius:665, options:[])
    ctx.drawRadialGradient(gradient([
        color(0.900,0.235,0.720,0.63), color(0.690,0.170,0.830,0.34), color(0.580,0.130,0.820,0)
    ], [0,0.48,1]), startCenter:CGPoint(x:890,y:170), startRadius:0,
       endCenter:CGPoint(x:890,y:170), endRadius:660, options:[])
    ctx.drawRadialGradient(gradient([
        color(0.740,0.630,1,0.26), color(0.630,0.450,0.970,0)
    ], [0,1]), startCenter:CGPoint(x:855,y:895), startRadius:0,
       endCenter:CGPoint(x:855,y:895), endRadius:455, options:[])
    ctx.setStrokeColor(color(0.86,0.88,1,0.28))
    ctx.setLineWidth(4)
    ctx.addPath(CGPath(roundedRect:square.insetBy(dx:3,dy:3),cornerWidth:197,cornerHeight:197,transform:nil))
    ctx.strokePath()

    // A distinct, glossy, diagonally oriented capsule: pearl + warm amber.
    ctx.saveGState()
    ctx.translateBy(x:512, y:512)
    ctx.rotate(by:CGFloat.pi * 33/180)
    let capsule = CGRect(x:-315, y:-145, width:630, height:290)
    let capsulePath = CGPath(roundedRect:capsule, cornerWidth:145, cornerHeight:145, transform:nil)
    // Vector shadow in design coordinates, so even 16 px assets use the
    // same proportional shadow instead of a device-space blur.
    for spread in stride(from:28, through:0, by:-2) {
        let s=CGFloat(spread)
        let shadow=capsule.offsetBy(dx:0,dy:-25).insetBy(dx:-s,dy:-s)
        ctx.setFillColor(color(0.02,0.015,0.07,0.035 + (28-s)/28*0.045))
        ctx.addPath(CGPath(roundedRect:shadow,cornerWidth:145+s,cornerHeight:145+s,transform:nil))
        ctx.fillPath()
    }

    ctx.saveGState()
    ctx.addPath(capsulePath)
    ctx.clip()
    let bottom = CGPoint(x:0,y:-145), top = CGPoint(x:0,y:145)
    ctx.drawLinearGradient(gradient([
        color(0.62,0.57,0.65), color(0.95,0.92,0.91), color(1,0.995,0.955)
    ], [0,0.40,1]), start:bottom,end:top,options:[])
    ctx.saveGState()
    ctx.clip(to:CGRect(x:0,y:-146,width:316,height:292))
    ctx.drawLinearGradient(gradient([
        color(0.72,0.35,0.045), color(0.98,0.62,0.17), color(1,0.84,0.42)
    ], [0,0.42,1]), start:bottom,end:top,options:[])
    ctx.restoreGState()
    // A fine overlap seam, kept readable without the scored-tablet motif.
    ctx.setFillColor(color(0.33,0.18,0.16,0.46))
    ctx.fill(CGRect(x:-3,y:-145,width:6,height:290))
    ctx.setFillColor(color(1,0.95,0.75,0.62))
    ctx.fill(CGRect(x:3,y:-145,width:3,height:290))
    ctx.restoreGState()
    ctx.setStrokeColor(color(1,0.95,0.82,0.56))
    ctx.setLineWidth(4)
    ctx.addPath(CGPath(roundedRect:capsule.insetBy(dx:3,dy:3),cornerWidth:142,cornerHeight:142,transform:nil))
    ctx.strokePath()
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage:ctx.makeImage()!)
    guard rep.pixelsWide == n, rep.pixelsHigh == n, rep.hasAlpha,
          let png = rep.representation(using:.png,properties:[:]) else {
        fatalError("Invalid icon representation at \(n) px")
    }
    let suffix = scale == 2 ? "@2x" : ""
    try png.write(to:root.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
}
