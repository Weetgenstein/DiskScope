import AppKit
import SwiftUI
/// Draws Treemap and Sunburst. Layout runs off the main thread and only visible shapes are drawn.
@MainActor final class MapCanvas:NSView{
    enum Style{case treemap,sunburst}
    struct Key:Equatable{var revision:Int,folder:Int,listing:Listing,size:CGSize,style:Style}
    weak var model:Workspace?
    var style=Style.treemap
    private(set) var shapes=[MapShape]()
    private var key:Key?
    private var work:Task<Void,Never>?
    private var hovered:Int?{didSet{if hovered != oldValue{needsDisplay=true;announce()}}}
    private var selection=Set<Int>()
    private var units=ByteUnits()
    private var tracking:NSTrackingArea?
    var onHover:(String?)->Void={_ in}
    var onZoom:(CGFloat,NSPoint)->Void={_,_ in}
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override init(frame:NSRect){
        super.init(frame:frame);wantsLayer=true;layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityRole(.group);setAccessibilityIdentifier("mapCanvas")
    }
    required init?(coder:NSCoder){return nil}
    // MARK: Content
    func render(_ m:Workspace,style:Style){
        model=m;self.style=style;units=m.units;selection=Set(m.selected)
        setAccessibilityLabel(style == .treemap ? L("Treemap","矩形树图"):L("Sunburst","旭日图"))
        guard m.loaded,m.tree.nodes.indices.contains(m.canvas),bounds.width>20,bounds.height>20 else{return}
        let next=Key(revision:m.revision,folder:m.canvas,listing:m.listing,size:bounds.size,style:style)
        guard next != key else{needsDisplay=true;return}
        let fade=key.map{$0.folder != next.folder || $0.style != next.style} ?? false
        key=next;work?.cancel()
        let source=MapSource(tree:m.tree,metric:m.listing.metric,hidden:m.listing.hidden),area=bounds
        work=Task{[weak self] in
            let result=await Task.detached(priority:.userInitiated){
                style == .treemap ? TreemapLayout.shapes(source,folder:next.folder,area:area):SunburstLayout.shapes(source,folder:next.folder)
            }.value
            guard let self,!Task.isCancelled,self.key==next else{return}
            self.install(result,fade:fade)
        }
    }
    private func install(_ new:[MapShape],fade:Bool){
        if fade && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion{
            let change=CATransition();change.type = .fade;change.duration=0.22;layer?.add(change,forKey:"content")
        }
        hovered=nil;shapes=new;needsDisplay=true;describe()
    }
    private func current(_ shape:MapShape)->Item?{
        guard let model,model.revision==key?.revision,let id=shape.id,model.tree.nodes.indices.contains(id) else{return nil}
        return model.tree.nodes[id]
    }
    private func title(_ shape:MapShape)->String{
        shape.id==nil ? "\(shape.combined) "+L("small items","个小项目"):current(shape)?.name.replacingOccurrences(of:"\n",with:"↵") ?? ""
    }
    private func share(_ shape:MapShape)->String{
        guard let model,let key,model.tree.nodes.indices.contains(key.folder) else{return ""}
        let total=model.listing.metric.value(model.tree.nodes[key.folder])
        guard total>0 else{return ""}
        let part=Double(shape.bytes)/Double(total)*100
        return part>=0.1 ? String(format:"%.1f%%",min(100,part)):"<0.1%"
    }
    private func summary(_ shape:MapShape)->String{[title(shape),units.string(shape.bytes,precise:true),share(shape)].filter{!$0.isEmpty}.joined(separator:" · ")}
    private func announce(){
        guard let hovered,shapes.indices.contains(hovered) else{toolTip=nil;onHover(nil);return}
        let shape=shapes[hovered]
        var lines=[summary(shape)]
        if let model,let item=current(shape),let id=shape.id{
            lines.append(model.tree.path(id))
            lines.append(L("Modified","修改时间")+" · "+item.modifiedDate.formatted())
            if let status=item.status{lines.append(status)}
        }
        toolTip=lines.joined(separator:"\n");onHover(summary(shape))
    }
    // MARK: Geometry
    private var centre:CGPoint{CGPoint(x:bounds.midX,y:bounds.midY)}
    private var hole:CGFloat{max(34,min(bounds.width,bounds.height)*0.11)}
    private var thickness:CGFloat{max(8,(min(bounds.width,bounds.height)/2-14-hole)/5)}
    private func shape(at p:CGPoint)->Int?{
        if style == .treemap{return shapes.lastIndex{$0.rect.contains(p)}}
        let dx=Double(p.x-centre.x),dy=Double(p.y-centre.y),radius=(dx*dx+dy*dy).squareRoot()
        guard radius>=Double(hole) else{return nil}
        var angle=atan2(dx,-dy);if angle<0{angle+=2 * .pi}
        return SunburstLayout.hit(shapes,angle:angle,ring:Int((radius-Double(hole))/Double(thickness)))
    }
    private func inHole(_ p:CGPoint)->Bool{style == .sunburst && hypot(p.x-centre.x,p.y-centre.y)<hole}
    private func path(_ shape:MapShape)->NSBezierPath{
        switch shape.form{
        case .rect(let r):return NSBezierPath(rect:r.insetBy(dx:min(0.5,r.width/4),dy:min(0.5,r.height/4)))
        case .arc(let a,let b,let ring):
            let inner=hole+CGFloat(ring)*thickness,outer=inner+thickness
            let p=NSBezierPath()
            // Flipped coordinates: 0 degrees points right and angles grow clockwise on screen.
            let from=CGFloat(a*180 / .pi-90),to=CGFloat(b*180 / .pi-90)
            if b-a>=2 * .pi-0.0001{
                p.appendOval(in:CGRect(x:centre.x-outer,y:centre.y-outer,width:outer*2,height:outer*2))
                p.appendOval(in:CGRect(x:centre.x-inner,y:centre.y-inner,width:inner*2,height:inner*2));p.windingRule = .evenOdd
            }else{
                p.appendArc(withCenter:centre,radius:outer,startAngle:from,endAngle:to,clockwise:false)
                p.appendArc(withCenter:centre,radius:inner,startAngle:to,endAngle:from,clockwise:true);p.close()
            }
            return p
        }
    }
    // MARK: Drawing
    override func draw(_ dirty:NSRect){
        NSColor.textBackgroundColor.setFill();dirty.fill()
        let contrast=NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        for (i,shape) in shapes.enumerated(){
            if style == .treemap && !shape.rect.intersects(dirty){continue}
            let outline=path(shape),chosen=shape.id.map(selection.contains) ?? false
            let base=shape.id==nil ? NSColor.systemGray:FileCell.tint(shape.bytes)
            let strength=shape.container ? 0.14:max(0.24,0.52-CGFloat(shape.depth)*0.07)
            NSColor.textBackgroundColor.setFill();outline.fill()
            base.withAlphaComponent(i==hovered ? min(1,strength+0.18):strength).setFill();outline.fill()
            (contrast ? NSColor.labelColor:NSColor.separatorColor).setStroke();outline.lineWidth=contrast ? 1:0.5;outline.stroke()
            if chosen{NSColor.controlAccentColor.setStroke();outline.lineWidth=3;outline.stroke()}
            if style == .treemap{label(shape)}
        }
        // Labels come last so a neighbouring ring never covers them.
        if style == .sunburst{for shape in shapes{arcLabel(shape)};drawCentre()}
        if shapes.isEmpty,key != nil{
            let text=NSAttributedString(string:L("No visible items","没有可见项目"),attributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.secondaryLabelColor])
            if style == .treemap{text.draw(at:CGPoint(x:centre.x-text.size().width/2,y:centre.y))}
        }
    }
    private static let paragraph:NSParagraphStyle={let p=NSMutableParagraphStyle();p.lineBreakMode = .byTruncatingMiddle;return p}()
    private func label(_ shape:MapShape){
        let r=shape.rect
        guard r.width>=46,r.height>=17 else{return}
        let strong:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.labelColor,.paragraphStyle:Self.paragraph]
        let quiet:[NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:10.5,weight:.regular),.foregroundColor:NSColor.secondaryLabelColor,.paragraphStyle:Self.paragraph]
        let box=r.insetBy(dx:5,dy:2),size=units.string(shape.bytes)
        if shape.container{
            let amount=NSAttributedString(string:size,attributes:quiet),w=min(amount.size().width,box.width*0.45)
            (title(shape) as NSString).draw(with:CGRect(x:box.minX,y:box.minY,width:max(0,box.width-w-6),height:15),options:.usesLineFragmentOrigin,attributes:strong)
            if box.width>90{amount.draw(with:CGRect(x:box.maxX-w,y:box.minY,width:w,height:15),options:.usesLineFragmentOrigin)}
        }else{
            (title(shape) as NSString).draw(with:CGRect(x:box.minX,y:box.minY,width:box.width,height:15),options:.usesLineFragmentOrigin,attributes:strong)
            if r.height>=33{((r.width>=110 ? size+" · "+share(shape):size) as NSString).draw(with:CGRect(x:box.minX,y:box.minY+15,width:box.width,height:14),options:.usesLineFragmentOrigin,attributes:quiet)}
        }
    }
    private func arcLabel(_ shape:MapShape){
        guard case .arc(let a,let b,let ring)=shape.form else{return}
        let middle=(a+b)/2,radius=Double(hole+(CGFloat(ring)+0.5)*thickness),chord=(b-a)*radius
        guard chord>=18,thickness>=18 else{return}
        // Room along a horizontal line through the middle of the segment, less a margin for the curvature.
        let room=min(Double(thickness)/max(0.01,abs(sin(middle))),chord/max(0.01,abs(cos(middle))))*0.84
        let p=CGPoint(x:centre.x+CGFloat(sin(middle)*radius),y:centre.y-CGFloat(cos(middle)*radius)),w=min(CGFloat(room)-4,130)
        let style=NSMutableParagraphStyle();style.alignment = .center;style.lineBreakMode = .byTruncatingMiddle
        // Labels stay horizontal. They are drawn only where the ring leaves enough room.
        guard w>=34 else{return}
        (title(shape) as NSString).draw(with:CGRect(x:p.x-w/2,y:p.y-7,width:w,height:14),options:.usesLineFragmentOrigin,attributes:[.font:NSFont.systemFont(ofSize:10.5),.foregroundColor:NSColor.labelColor,.paragraphStyle:style])
    }
    private func drawCentre(){
        guard let model,let key,model.revision==key.revision,model.tree.nodes.indices.contains(key.folder) else{return}
        let node=model.tree.nodes[key.folder],style=NSMutableParagraphStyle();style.alignment = .center;style.lineBreakMode = .byTruncatingMiddle
        let w=hole*1.6
        (node.name as NSString).draw(with:CGRect(x:centre.x-w/2,y:centre.y-16,width:w,height:16),options:.usesLineFragmentOrigin,attributes:[.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:NSColor.labelColor,.paragraphStyle:style])
        (units.string(model.listing.metric.value(node)) as NSString).draw(with:CGRect(x:centre.x-w/2,y:centre.y+1,width:w,height:15),options:.usesLineFragmentOrigin,attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular),.foregroundColor:NSColor.secondaryLabelColor,.paragraphStyle:style])
        if key.folder>0{NSImage(systemSymbolName:"arrow.up",accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:10,weight:.medium).applying(.init(paletteColors:[.secondaryLabelColor])))?.draw(in:CGRect(x:centre.x-5,y:centre.y+18,width:10,height:10))}
    }
    // MARK: Input
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self);addTrackingArea(area);tracking=area
    }
    override func mouseMoved(with event:NSEvent){hovered=shape(at:convert(event.locationInWindow,from:nil))}
    override func mouseExited(with event:NSEvent){hovered=nil}
    override func mouseDown(with event:NSEvent){
        window?.makeFirstResponder(self)
        let p=convert(event.locationInWindow,from:nil)
        if inHole(p){model?.leaveCanvas();return}
        guard let i=shape(at:p) else{return}
        pick(i,extend:event.modifierFlags.contains(.command))
    }
    /// A click opens a folder and highlights a file. Command-click only highlights, and adds to the selection.
    func pick(_ i:Int,extend:Bool=false){
        guard let model,shapes.indices.contains(i),current(shapes[i]) != nil,let id=shapes[i].id else{return}
        if extend{
            var ids=model.selected.filter{$0 != model.canvas}
            if let k=ids.firstIndex(of:id){ids.remove(at:k)}else{ids.append(id)}
            model.select(ids.isEmpty ? [model.canvas]:ids)
        }else if model.tree.nodes[id].info.folder{model.enter(id)}
        else{model.select([id])}
    }
    override func menu(for event:NSEvent)->NSMenu?{
        guard let model,let i=shape(at:convert(event.locationInWindow,from:nil)),current(shapes[i]) != nil,let id=shapes[i].id else{return nil}
        if !model.selected.contains(id){model.select([id])}
        return model.fileMenu()
    }
    override func magnify(with event:NSEvent){onZoom(1+event.magnification,convert(event.locationInWindow,from:nil))}
    override func keyDown(with event:NSEvent){
        guard let model else{super.keyDown(with:event);return}
        switch event.keyCode{
        case 123:model.leaveCanvas()
        case 124,36,76:
            if model.selected.count==1,model.focus != model.canvas{model.tree.nodes[model.focus].info.folder ? model.enter(model.focus):(event.keyCode==124 ? ():model.open(model.focus))}
        case 125:step(1)
        case 126:step(-1)
        case 49:model.preview()
        case 53:model.canvas>0 ? model.leaveCanvas():model.escape()
        default:super.keyDown(with:event)
        }
    }
    private func step(_ direction:Int){
        guard let model else{return}
        let list=shapes.filter{$0.depth==0}.compactMap(\.id)
        guard !list.isEmpty else{return}
        let at=list.firstIndex(of:model.focus)
        model.select([list[at.map{min(list.count-1,max(0,$0+direction))} ?? 0]])
    }
    // MARK: Accessibility
    private func describe(){
        // The largest direct items cover nearly all of the area. Column View lists every item.
        setAccessibilityChildren(shapes.enumerated().filter{$0.element.depth==0}.prefix(60).map{i,shape in
            let e=MapElement();e.canvas=self;e.index=i
            e.setAccessibilityRole(.button);e.setAccessibilityLabel(summary(shape))
            e.setAccessibilityFrameInParentSpace(path(shape).bounds)
            return e
        })
        for child in accessibilityChildren() ?? []{(child as? MapElement)?.setAccessibilityParent(self)}
    }
}
final class MapElement:NSAccessibilityElement{
    nonisolated(unsafe) weak var canvas:MapCanvas?
    nonisolated(unsafe) var index=0
    override func accessibilityPerformPress()->Bool{
        let (target,i)=(canvas,index)
        return MainActor.assumeIsolated{target?.pick(i);return target != nil}
    }
}
/// Scrolls an enlarged treemap. Zooming lays out again at the larger size, so small items become readable.
@MainActor final class MapScroll:NSScrollView{
    let canvas=MapCanvas(frame:.zero)
    var zoom:CGFloat=1
    var refresh:()->Void={}
    override init(frame:NSRect){
        super.init(frame:frame)
        hasVerticalScroller=true;hasHorizontalScroller=true;autohidesScrollers=true;drawsBackground=true;backgroundColor = .textBackgroundColor
        documentView=canvas
    }
    required init?(coder:NSCoder){return nil}
    override func layout(){super.layout();fit()}
    func fit(){
        let view=contentView.bounds.size,size=CGSize(width:max(1,(view.width*zoom).rounded()),height:max(1,(view.height*zoom).rounded()))
        if canvas.frame.size != size{canvas.setFrameSize(size);refresh()}
    }
    func set(_ value:CGFloat,around point:NSPoint?=nil){
        let old=canvas.frame.size,next=min(8,max(1,value))
        guard next != zoom,old.width>0 else{return}
        let view=contentView.bounds,p=point ?? CGPoint(x:view.midX,y:view.midY)
        zoom=next;fit()
        let scale=canvas.frame.width/old.width
        contentView.scroll(to:contentView.constrainBoundsRect(CGRect(x:p.x*scale-(p.x-view.minX),y:p.y*scale-(p.y-view.minY),width:view.width,height:view.height)).origin)
        reflectScrolledClipView(contentView)
    }
}
struct MapView:NSViewRepresentable{
    var model:Workspace
    var style:MapCanvas.Style
    @Binding var zoom:Double
    @Binding var hover:String?
    func makeNSView(context:Context)->MapScroll{
        let view=MapScroll(frame:.zero);view.canvas.setAccessibilityElement(true);return view
    }
    func updateNSView(_ view:MapScroll,context:Context){
        let m=model,s=style
        // Reading these values registers them for updates.
        _=(m.revision,m.canvas,m.selected,m.listing,m.units)
        view.refresh={[weak view] in view?.canvas.render(m,style:s)}
        view.canvas.onHover={text in DispatchQueue.main.async{hover=text}}
        view.canvas.onZoom={factor,p in
            guard s == .treemap else{return}
            view.set(view.zoom*factor,around:p);let value=Double(view.zoom);DispatchQueue.main.async{zoom=value}
        }
        view.set(s == .treemap ? CGFloat(zoom):1);view.fit();view.canvas.render(m,style:s)
    }
}
struct MapPanel:View{
    @Bindable var model:Workspace
    var style:MapCanvas.Style
    @State private var zoom=1.0
    @State private var hover:String?
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                Button{model.leaveCanvas()}label:{Label(L("Go up","返回上一级"),systemImage:"arrow.up")}.disabled(model.canvas==0).accessibilityIdentifier("mapUp")
                Text(hover ?? L("Click a folder to open it, or a file to select it","点击文件夹进入，点击文件选中")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).monospacedDigit()
                Spacer(minLength:6)
                if style == .treemap{
                    Button{zoom=max(1,zoom/1.5)}label:{Image(systemName:"minus.magnifyingglass")}.disabled(zoom<=1).help(L("Zoom out","缩小")).accessibilityLabel(L("Zoom out","缩小"))
                    Text("\(Int((zoom*100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                    Button{zoom=min(8,zoom*1.5)}label:{Image(systemName:"plus.magnifyingglass")}.disabled(zoom>=8).help(L("Zoom in","放大")).accessibilityLabel(L("Zoom in","放大")).accessibilityIdentifier("zoomIn")
                }
            }.buttonStyle(.borderless).font(.callout).controlSize(.small).padding(.horizontal,12).frame(height:29)
            Divider()
            MapView(model:model,style:style,zoom:$zoom,hover:$hover)
        }.onChange(of:model.canvas){zoom=1}
    }
}
