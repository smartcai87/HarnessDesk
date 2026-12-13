import AppKit

// Draw at each pixel density so Finder and the Dock get native-size edges.
func draw(_ size: Int, at url: URL) throws {
    let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:image)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
    func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
    }
    let tile = rect(91,91,842,842,202)
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-12),blur:22,color:NSColor.black.withAlphaComponent(0.23).cgColor)
    NSColor.systemBlue.setFill()
    tile.fill()
    c.restoreGState()
    NSGradient(starting:NSColor(srgbRed:0.29,green:0.65,blue:1,alpha:1),
               ending:NSColor(srgbRed:0.12,green:0.2,blue:0.8,alpha:1))!.draw(in:tile,angle:-75)
    NSColor.white.withAlphaComponent(0.28).setStroke()
    tile.lineWidth = 5
    tile.stroke()
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-16),blur:22,color:NSColor.blue.withAlphaComponent(0.25).cgColor)
    NSColor.white.setFill()
    rect(194,253,636,516,99).fill()
    c.restoreGState()
    NSGradient(starting:NSColor(srgbRed:0.30,green:0.64,blue:1,alpha:1),
               ending:NSColor(srgbRed:0.12,green:0.31,blue:0.89,alpha:1))!.draw(in:rect(247,306,144,410,55),angle:-80)
    NSColor.white.withAlphaComponent(0.90).setFill()
    for y in [Double(583),465,347] { rect(278,y,82,82,24).fill() }
    NSGradient(starting:NSColor(srgbRed:0.81,green:0.88,blue:1,alpha:1),ending:.white)!.draw(in:rect(433,306,344,410,55),angle:-48)
    let ring = NSBezierPath(ovalIn:NSRect(x:619,y:585,width:246,height:246))
    NSColor.white.setFill()
    ring.fill()
    NSGradient(starting:NSColor(srgbRed:1,green:0.43,blue:0.33,alpha:1),
               ending:NSColor(srgbRed:0.94,green:0.09,blue:0.19,alpha:1))!
        .draw(in:NSBezierPath(ovalIn:NSRect(x:648,y:614,width:188,height:188)),angle:-80)
    NSGraphicsContext.restoreGraphicsState()
    try image.representation(using:.png,properties:[:])!.write(to:url)
}
let dir = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let stem = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x")
        try draw(size*scale,at:dir.appendingPathComponent(stem+".png"))
    }
}
