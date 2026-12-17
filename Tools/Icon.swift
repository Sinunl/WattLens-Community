import AppKit
import Foundation

// Draw the icon at each target resolution in a 1024-unit coordinate space.
func paint() {
    let base = NSBezierPath(roundedRect: NSRect(x: 100,y: 100,width: 824,height: 824), xRadius: 184,yRadius: 184)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.33)
    shadow.shadowBlurRadius = 32
    shadow.shadowOffset = NSSize(width: 0,height: -19)
    shadow.set()
    NSColor.black.setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    let back = NSGradient(colors: [
        NSColor(srgbRed: 0.075,green: 0.28,blue: 0.255,alpha: 1),
        NSColor(srgbRed: 0.042,green: 0.14,blue: 0.19,alpha: 1),
        NSColor(srgbRed: 0.015,green: 0.08,blue: 0.13,alpha: 1)])!
    back.draw(in: base,angle: -68)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    base.lineWidth = 5
    base.stroke()
    let circle = NSBezierPath(ovalIn: NSRect(x: 256,y:256,width:512,height:512))
    circle.lineWidth = 63
    NSColor(srgbRed: 0.19,green: 0.4,blue: 0.4,alpha: 0.62).setStroke()
    circle.stroke()
    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x:512,y:512),radius:256,startAngle:91,endAngle:37,clockwise:false)
    arc.lineWidth = 63
    arc.lineCapStyle = .round
    NSColor(srgbRed: 0.21,green: 0.92,blue: 0.68,alpha: 1).setStroke()
    arc.stroke()
    let bolt = NSBezierPath()
    bolt.move(to: NSPoint(x:555,y:677))
    for (x,y) in [(405,493),(495,493),(468,347),(623,531),(531,531)] {
        bolt.line(to:NSPoint(x:x,y:y))
    }
    bolt.close()
    bolt.lineJoinStyle = .round
    bolt.lineWidth = 24
    NSColor.white.set()
    bolt.fill()
    bolt.stroke()
}
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
for n in [16,32,128,256,512] {
    for scale in 1...2 {
        let pixels = n * scale
        let frame = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep:frame)!
        NSGraphicsContext.current = context
        let f = CGFloat(pixels)/1024
        context.cgContext.scaleBy(x:f,y:f)
        paint()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(n)x\(n)" + (scale == 1 ? "" : "@2x") + ".png"
        try frame.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
