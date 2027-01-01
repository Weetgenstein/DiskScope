// Draws the application icon. Run: swift Scripts/icon.swift
import AppKit
let folder="DiskScope/Resources/Assets.xcassets/AppIcon.appiconset"
func draw(_ side:Int)->Data{
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
    let s=CGFloat(side)/1024,tile=CGRect(x:100*s,y:100*s,width:824*s,height:824*s)
    let base=NSBezierPath(roundedRect:tile,xRadius:185*s,yRadius:185*s)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.28);shadow.shadowBlurRadius=22*s;shadow.shadowOffset=CGSize(width:0,height:-10*s);shadow.set()
    NSColor(white:0.95,alpha:1).setFill();base.fill();NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:NSColor(white:1,alpha:1),ending:NSColor(white:0.88,alpha:1))!.draw(in:base,angle:-90)
    let c=CGPoint(x:512*s,y:512*s),purple=NSColor(red:0.55,green:0.36,blue:0.84,alpha:1),indigo=NSColor(red:0.36,green:0.38,blue:0.83,alpha:1),green=NSColor(red:0.27,green:0.67,blue:0.42,alpha:1)
    // Ring, start and end in degrees clockwise from the top: a disk drawn as the app's own chart.
    let parts:[(Int,Double,Double,NSColor)]=[(0,0,168,purple),(0,168,282,indigo),(0,282,360,green),(1,0,104,purple),(1,104,168,indigo),(1,168,236,indigo),(1,282,330,green)]
    for (ring,a,b,color) in parts{
        let inner=(130+CGFloat(ring)*112)*s,outer=inner+104*s,p=NSBezierPath()
        p.appendArc(withCenter:c,radius:outer,startAngle:90-CGFloat(a)-1.2,endAngle:90-CGFloat(b)+1.2,clockwise:true)
        p.appendArc(withCenter:c,radius:inner,startAngle:90-CGFloat(b)+1.8,endAngle:90-CGFloat(a)-1.8,clockwise:false);p.close()
        color.withAlphaComponent(ring==0 ? 1:0.62).setFill();p.fill()
    }
    NSColor(white:0.3,alpha:1).setFill();NSBezierPath(ovalIn:CGRect(x:c.x-46*s,y:c.y-46*s,width:92*s,height:92*s)).fill()
    NSGraphicsContext.restoreGraphicsState();return rep.representation(using:.png,properties:[:])!
}
var images=[[String:String]]()
for (points,scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]{
    let name="icon-\(points)@\(scale)x.png";try draw(points*scale).write(to:URL(fileURLWithPath:folder+"/"+name))
    images.append(["idiom":"mac","size":"\(points)x\(points)","scale":"\(scale)x","filename":name])
}
let info:[String:Any]=["author":"xcode","version":1]
try JSONSerialization.data(withJSONObject:["images":images,"info":info],options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:folder+"/Contents.json"))
try JSONSerialization.data(withJSONObject:["info":info],options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:"DiskScope/Resources/Assets.xcassets/Contents.json"))
