import AppKit
import CoreGraphics
import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
let variants=[(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]
for (size,scale) in variants {
    let n=size*scale
    let ctx=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
    let rect=CGRect(x:75,y:75,width:874,height:874)
    let path=CGPath(roundedRect:rect,cornerWidth:200,cornerHeight:200,transform:nil)
    ctx.addPath(path);ctx.clip()
    let colors=[CGColor(red:0.065,green:0.13,blue:0.27,alpha:1),CGColor(red:0.25,green:0.32,blue:0.60,alpha:1)] as CFArray
    let g=CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:colors,locations:[0,1])!
    ctx.drawLinearGradient(g,start:CGPoint(x:75,y:75),end:CGPoint(x:949,y:949),options:[])
    // Original crescent and horizon motif.
    ctx.saveGState()
    let moon=CGMutablePath();moon.addEllipse(in:CGRect(x:278,y:390,width:440,height:440));moon.addEllipse(in:CGRect(x:448,y:510,width:390,height:390))
    ctx.addPath(moon);ctx.clip(using:.evenOdd);ctx.setFillColor(CGColor(red:0.91,green:0.95,blue:1,alpha:1));ctx.fill(CGRect(x:278,y:390,width:440,height:440));ctx.restoreGState()
    ctx.setStrokeColor(CGColor(red:0.67,green:0.83,blue:1,alpha:1));ctx.setLineWidth(32);ctx.setLineCap(.round)
    let drive=CGPath(roundedRect:CGRect(x:250,y:218,width:524,height:120),cornerWidth:52,cornerHeight:52,transform:nil);ctx.addPath(drive);ctx.strokePath()
    ctx.setFillColor(CGColor(red:0.43,green:0.87,blue:0.66,alpha:1));ctx.fillEllipse(in:CGRect(x:672,y:260,width:30,height:30))
    let rep=NSBitmapImageRep(cgImage:ctx.makeImage()!)
    let suffix=scale==2 ? "@2x":""
    try rep.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
}
