import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255, blue: CGFloat(hex & 255)/255, alpha: a)
}
func shape(_ rect: CGRect, _ r: CGFloat) -> CGPath { CGPath(roundedRect:rect, cornerWidth:r, cornerHeight:r, transform:nil) }
func paint(_ c: CGContext, _ rect: CGRect, _ r: CGFloat, _ color: CGColor) {
    c.setFillColor(color); c.addPath(shape(rect, r)); c.fillPath()
}
func wash(_ c: CGContext, _ path: CGPath, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
    c.saveGState(); c.addPath(path); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace:rgb, colors:colors as CFArray, locations:nil)!, start:a, end:b, options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.restoreGState()
}
func make(_ dim: Int, _ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data:nil,width:dim,height:dim,bitsPerComponent:8,bytesPerRow:0,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    let out = CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(out,c.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(out))
}
// Kota's own mark, separate from the provider trademarks: two heavier quota rails on a graphite tile.
make(1024,"Kota-master.png") { c in
    let box = CGRect(x:99,y:99,width:826,height:826)
    let tile = shape(box,185)
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-15),blur:33,color:ink(0x061024,0.5))
    c.setFillColor(ink(0x141f2b));c.addPath(tile);c.fillPath()
    c.restoreGState()
    wash(c,tile,[ink(0x354b5c),ink(0x192b3b),ink(0x0c1725)],CGPoint(x:200,y:922),CGPoint(x:690,y:135))
    c.saveGState(); c.addPath(tile); c.clip()
    let halo = CGGradient(colorsSpace:rgb,colors:[ink(0x598474,0.29),ink(0x598474,0)] as CFArray,locations:nil)!
    c.drawRadialGradient(halo,startCenter:CGPoint(x:270,y:870),startRadius:0,endCenter:CGPoint(x:270,y:870),endRadius:590,options:[])
    c.restoreGState()
    let rim = shape(box.insetBy(dx:4,dy:4),181)
    c.setStrokeColor(ink(0xc6e5ee,0.22));c.setLineWidth(5);c.addPath(rim);c.strokePath()
    let length: CGFloat = 446
    for (i, fraction) in [0.94,0.61].enumerated() {
        let x: CGFloat = 289, y: CGFloat = 566 - 155 * CGFloat(i)
        let track = CGRect(x:x,y:y,width:length,height:63)
        paint(c,track,31.5,ink(0xc5d7e4,0.18))
        let fill = CGRect(x:x,y:y,width:length*fraction,height:63)
        wash(c,shape(fill,31.5),[ink(0x9bedd9),ink(0x64bcb8)],CGPoint(x:x,y:y+45),CGPoint(x:fill.maxX,y:y))
    }
}
make(72,"KotaMeter.png") { c in
    c.scaleBy(x:4,y:4)
    for (i, fraction) in [0.93,0.61].enumerated() {
        let y = 10.7 - Double(i)*6.4
        paint(c,CGRect(x:1.25,y:y,width:15.5,height:3),1.5,ink(0x000000,0.29))
        paint(c,CGRect(x:1.25,y:y,width:15.5*fraction,height:3),1.5,ink(0x000000))
    }
}
