import AppKit

// Synthetic album asset. The two matching bands locate this tile without
// depending on album order, localized labels, or the user's photographs.
let width = 1550, height = 1550
let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,
    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
    bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)!
NSColor.white.setFill()
NSRect(x:0,y:0,width:1550,height:1550).fill()
NSColor.magenta.setFill()
for y in [0,1100] { NSRect(x:0,y:CGFloat(y),width:1550,height:450).fill() }
("We sat on the bank." as NSString).draw(at:NSPoint(x:110,y:720),
    withAttributes:[.font:NSFont.systemFont(ofSize:122),.foregroundColor:NSColor.black])
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
