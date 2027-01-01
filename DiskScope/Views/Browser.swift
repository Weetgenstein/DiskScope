import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Browser: NSViewRepresentable {
    var model:Workspace
    var flat:Bool=false
    func makeNSView(context:Context)->ColumnStrip{ColumnStrip(frame:.zero)}
    func updateNSView(_ strip:ColumnStrip,context:Context){
        strip.render(model,flat:flat)
    }
}
@MainActor final class ColumnStrip:NSScrollView{
    let canvas=FlippedCanvas()
    var columns=[FileColumn]()
    /// Closed columns keep their row views, so the next folder opens faster.
    private var spare=[FileColumn]()
    var request=0
    var flat=false
    override init(frame:NSRect){
        super.init(frame:frame)
        hasHorizontalScroller=true;autohidesScrollers=true
        drawsBackground=true;backgroundColor = .textBackgroundColor
        documentView=canvas
    }
    required init?(coder:NSCoder){return nil}
    override func layout(){super.layout();arrange()}
    func arrange(){
        let height=contentSize.height,width=contentSize.width
        var x:CGFloat=0
        for (idx,c) in columns.enumerated(){
            let w=flat ? max(260,width):c.preferredWidth
            c.frame=NSRect(x:x,y:0,width:w,height:height)
            c.grip.isHidden=flat
            c.table.setAccessibilityLabel((flat ? L("Results","结果"):L("Column","栏"))+" \(idx+1)")
            x+=w
        }
        let frame=NSRect(x:0,y:0,width:max(width,x),height:height)
        if canvas.frame != frame{canvas.frame=frame}
    }
    func render(_ m:Workspace,flat:Bool){
        let dirs=flat ? [-1]:m.directions
        let before=columns.count
        let revision=m.revision,listing=m.listing,units=m.units,active=m.selected,focusRequest=m.focusRequest
        let results=flat ? m.resultIDs:[]
        self.flat=flat
        while columns.count>dirs.count{
            let col=columns.removeLast();col.close();if spare.count<8{spare.append(col)}else{col.removeFromSuperview()}
        }
        for (j,id) in dirs.enumerated() {
            if columns.count<=j {
                let column=spare.popLast() ?? FileColumn(frame:.zero)
                column.strip=self
                column.preferredWidth=max(264,UserDefaults.standard.double(forKey:"columnWidth\(j)"))
                if column.preferredWidth==264{column.preferredWidth=312}
                if column.superview==nil{canvas.addSubview(column)}
                column.isHidden=false;columns.append(column)
            }
            let column=columns[j]
            column.tagIndex=j
            var marked=active
            if !flat && j+1<dirs.count {marked=[dirs[j+1]]}
            else if !flat && active.first==id {marked=[]}
            column.configure(m,id,revision,listing,units,marked,results)
        }
        arrange()
        if columns.count>before,let last=columns.last{
            canvas.scrollToVisible(last.frame)
        }
        if request != focusRequest{
            request=focusRequest
            focusColumn(flat ? 0 : m.activeColumn,selectFirst:false)
        }
    }
    func focusColumn(_ index:Int,selectFirst:Bool){
        guard columns.indices.contains(index) else{return}
        let col=columns[index]
        window?.makeFirstResponder(col.table)
        canvas.scrollToVisible(col.frame)
        if selectFirst && col.table.selectedRow<0 && !col.ids.isEmpty{col.table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)}
        if col.table.selectedRow>=0{col.table.scrollRowToVisible(col.table.selectedRow)}
    }
}
final class FlippedCanvas:NSView{override var isFlipped:Bool{true}}
final class ResizeGrip:NSView{
    weak var column:FileColumn?
    var initial:CGFloat=0,lastWidth:CGFloat=0
    override func resetCursorRects(){addCursorRect(bounds,cursor:.resizeLeftRight)}
    override func mouseDown(with event:NSEvent){
        initial=event.locationInWindow.x;lastWidth=column?.preferredWidth ?? 312
    }
    override func mouseDragged(with event:NSEvent){
        guard let column else{return}
        column.preferredWidth=max(236,min(860,lastWidth+event.locationInWindow.x-initial))
        column.strip?.arrange()
    }
    override func mouseUp(with event:NSEvent){
        if let column{UserDefaults.standard.set(column.preferredWidth,forKey:"columnWidth\(column.tagIndex)")}
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.separatorColor.setFill()
        NSRect(x:bounds.midX,y:0,width:1,height:bounds.height).fill()
    }
}
@MainActor final class FileTable:NSTableView{
    weak var owner:FileColumn?
    override func menu(for event:NSEvent)->NSMenu?{
        let row=row(at:convert(event.locationInWindow,from:nil))
        guard row>=0,let owner,owner.current else{return nil}
        if !selectedRowIndexes.contains(row){selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)}
        return owner.model?.fileMenu()
    }
    override func keyDown(with event:NSEvent){
        guard let c=owner,c.current,let m=c.model else{super.keyDown(with:event);return}
        switch event.keyCode {
        case 123:
            if c.parentID<0{m.show(m.focus)}
            else if c.tagIndex>0{m.select([c.parentID]);c.strip?.focusColumn(c.tagIndex-1,selectFirst:false)}
            else{m.up()}
        case 124:
            if c.parentID<0 {m.show(m.focus)}
            else if selectedRow>=0,c.ids.indices.contains(selectedRow) {
                let i=c.ids[selectedRow]
                if c.tree.nodes[i].info.folder {m.select([i]);c.strip?.focusColumn(c.tagIndex+1,selectFirst:true)}
            }
        case 36,76:c.activate()
        case 49:m.preview()
        case 53:m.escape()
        case 51 where event.modifierFlags.contains(.command):m.trash()
        default:super.keyDown(with:event)
        }
    }
}
@MainActor final class FileColumn:NSView,NSTableViewDelegate,NSTableViewDataSource {
    weak var strip:ColumnStrip?
    weak var model:Workspace?
    let table=FileTable()
    let scroll=NSScrollView()
    let grip=ResizeGrip()
    let caption=NSTextField(labelWithString:"")
    let subtitle=NSTextField(labelWithString:"")
    let empty=NSTextField(labelWithString:"")
    var tree=Tree(root:"")
    var ids=[Int]()
    var preferredWidth:CGFloat=312
    var parentID = -2,tagIndex=0,revision = -1
    var listing=Listing(), units=ByteUnits()
    var marked=[Int]()
    var muted=false
    var current:Bool{model?.revision==revision}
    var work:Task<Void,Never>?
    var sequence=0
    var package=false
    override var isFlipped:Bool{true}
    override init(frame:NSRect){
        super.init(frame:frame)
        table.owner=self;table.headerView=nil;table.usesAlternatingRowBackgroundColors=false
        table.rowHeight=24;table.intercellSpacing=NSSize(width:0,height:1)
        table.allowsMultipleSelection=true;table.allowsEmptySelection=true;table.allowsTypeSelect=true
        table.style = .plain;table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let field=NSTableColumn(identifier:.init("file"))
        field.resizingMask = .autoresizingMask
        table.addTableColumn(field)
        table.delegate=self;table.dataSource=self
        table.target=self;table.doubleAction=#selector(activate);table.action=#selector(clicked)
        scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true;scroll.documentView=table
        scroll.drawsBackground=false
        caption.font = .systemFont(ofSize:12,weight:.semibold);caption.lineBreakMode = .byTruncatingMiddle
        subtitle.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular);subtitle.textColor = .secondaryLabelColor;subtitle.alignment = .right
        empty.textColor = .secondaryLabelColor;empty.alignment = .center;empty.font = .systemFont(ofSize:12)
        grip.column=self
        for v in [scroll,caption,subtitle,grip,empty]{addSubview(v)}
    }
    required init?(coder:NSCoder){return nil}
    override func layout(){
        super.layout()
        let w=bounds.width,h=bounds.height
        caption.frame=NSRect(x:10,y:7,width:max(10,w-123),height:19)
        subtitle.frame=NSRect(x:w-115,y:8,width:103,height:17)
        scroll.frame=NSRect(x:0,y:32,width:max(0,w-3),height:max(0,h-32))
        if let c=table.tableColumns.first{c.width=max(0,scroll.contentSize.width)}
        grip.frame=NSRect(x:w-7,y:0,width:7,height:h)
        empty.frame=NSRect(x:12,y:50,width:max(10,w-24),height:20)
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.controlBackgroundColor.setFill();NSRect(x:0,y:0,width:bounds.width,height:31).fill()
        NSColor.separatorColor.setFill();NSRect(x:0,y:31,width:bounds.width,height:1).fill()
    }
    func configure(_ m:Workspace,_ id:Int,_ rev:Int,_ spec:Listing,_ format:ByteUnits,_ selected:[Int],_ results:[Int]){
        let changed=rev != revision || parentID != id || spec != listing
        let moved=parentID != id
        let repaint=units != format
        let reselect=selected != marked
        marked=selected;model=m;tree=m.tree;parentID=id;revision=rev;listing=spec;units=format
        if id>=0 {
            let a=tree.nodes[id]
            caption.stringValue=id==0 && tree.root=="/" ? "Macintosh HD":a.name
            caption.toolTip=tree.path(id)
            subtitle.stringValue=(a.partial ? "≥ ":"")+format.string(spec.metric.value(a))
            package=tree.trail(id).contains{tree.nodes[$0].ext=="app"}
        }else{
            caption.stringValue=m.query.isEmpty ? m.panel.title:L("Search results","搜索结果")
            subtitle.stringValue=m.filtering ? "…":"\(results.count)"
            package=false
        }
        if changed || (id<0 && ids != results) {
            sequence+=1;work?.cancel()
            let t=tree,seq=sequence
            if moved{scroll.contentView.scroll(to:.zero)}
            if id<0 {install(results);return}
            var j=t.nodes[id].first,count=0
            while j>=0 && count<=1200 {j=t.nodes[j].next;count+=1}
            if count<=1200 {install(spec.children(id,t))}
            else{
                install([]);empty.stringValue=L("Sorting…","排序中…")
                work=Task.detached(priority:.userInitiated){[weak self] in
                    let rows=spec.children(id,t)
                    if !Task.isCancelled {await self?.installIfNeeded(rows,seq)}
                }
            }
        }else if repaint {install(ids)}
        else if reselect {synchronize()}
    }
    /// Hides the column and lets go of the scan result, which can be large.
    func close(){
        sequence+=1;work?.cancel();isHidden=true;muted=true
        ids=[];marked=[];tree=Tree(root:"");parentID = -2;revision = -1;table.reloadData();muted=false
    }
    func installIfNeeded(_ rows:[Int],_ seq:Int){if sequence==seq{install(rows)}}
    func install(_ rows:[Int]){
        muted=true
        ids=rows
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        if parentID<0{empty.stringValue=L("No matching items","没有匹配的项目")}
        else{empty.stringValue=tree.nodes[parentID].status ?? L("No visible items","没有可见项目")}
        muted=false;synchronize()
    }
    func synchronize(){
        muted=true;defer{muted=false}
        let set=Set(marked)
        var rows=IndexSet()
        if !set.isEmpty{
            for (j,i) in ids.enumerated() where set.contains(i){rows.insert(j);if rows.count==set.count{break}}
        }
        if rows != table.selectedRowIndexes{
            table.selectRowIndexes(rows,byExtendingSelection:false)
            if let row=rows.first {table.scrollRowToVisible(row)}
        }
    }
    @objc func clicked(){
        if table.clickedRow>=0 && table.selectedRowIndexes.count==1 {selectionChange()}
    }
    @objc func activate(){
        guard current,let model,ids.indices.contains(table.selectedRow) else{return}
        let i=ids[table.selectedRow]
        if parentID<0 {model.show(i)}
        else if tree.nodes[i].info.folder{model.select([i]);strip?.focusColumn(tagIndex+1,selectFirst:true)}
        else{model.open(i)}
    }
    func numberOfRows(in tableView:NSTableView)->Int{ids.count}
    func tableView(_ tableView:NSTableView,typeSelectStringFor tableColumn:NSTableColumn?,row:Int)->String?{
        ids.indices.contains(row) ? tree.nodes[ids[row]].name:nil
    }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView?{
        guard ids.indices.contains(row) else{return nil}
        let cell=tableView.makeView(withIdentifier:.init("row"),owner:self) as? FileCell ?? FileCell(frame:.zero)
        let id=ids[row]
        cell.load(tree,id,units,listing.metric,package:package,showPath:parentID<0)
        return cell
    }
    func tableViewSelectionDidChange(_ notification:Notification){selectionChange()}
    func selectionChange(){
        guard current,!muted,let model else{return}
        let next=table.selectedRowIndexes.compactMap{ids.indices.contains($0) ? ids[$0]:nil}
        if !next.isEmpty {model.select(next);model.activeColumn=tagIndex}
    }
}
/// One row, drawn by a single view. Separate views for the icon, texts and marks made opening a folder several times slower.
@MainActor final class FileCell:NSTableCellView {
    private var icon:NSImage?,title="",detail="",amount="",symbol:String?
    private var warning=false,folder=false,showPath=false,weakTitle=false
    private var tint=NSColor.secondaryLabelColor
    private static let icons=NSCache<NSString,NSImage>()
    private static var symbols=[String:NSImage]()
    /// App icons are read from the app itself, which is allowed only after the user has started a scan.
    static var exactIcons=true
    override init(frame:NSRect){
        super.init(frame:frame);identifier = .init("row");wantsLayer=true;layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true);setAccessibilityRole(.staticText)
    }
    required init?(coder:NSCoder){return nil}
    override var isFlipped:Bool{true}
    override var backgroundStyle:NSView.BackgroundStyle{didSet{if backgroundStyle != oldValue{needsDisplay=true}}}
    override func setFrameSize(_ size:NSSize){if size != frame.size{needsDisplay=true};super.setFrameSize(size)}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}
    private static let middle:NSParagraphStyle={let s=NSMutableParagraphStyle();s.lineBreakMode = .byTruncatingMiddle;return s}()
    private static let right:NSParagraphStyle={let s=NSMutableParagraphStyle();s.alignment = .right;s.lineBreakMode = .byClipping;return s}()
    private static let titleFont=NSFont.systemFont(ofSize:13),detailFont=NSFont.systemFont(ofSize:11),amountFont=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)
    private func text(_ value:String,_ rect:NSRect,_ font:NSFont,_ color:NSColor,_ style:NSParagraphStyle){
        guard rect.width>4,!value.isEmpty else{return}
        (value as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],attributes:[.font:font,.foregroundColor:color,.paragraphStyle:style])
    }
    private func mark(_ name:String,_ box:NSRect,_ color:NSColor){
        let key=name+color.description+effectiveAppearance.name.rawValue
        let image=Self.symbols[key] ?? NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(.init(paletteColors:[color]))
        guard let image,image.size.width>0,image.size.height>0 else{return}
        Self.symbols[key]=image
        let scale=min(1,box.width/image.size.width,box.height/image.size.height),w=image.size.width*scale,h=image.size.height*scale
        image.draw(in:NSRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    override func draw(_ dirtyRect:NSRect){
        let w=bounds.width,h=bounds.height,active=backgroundStyle == .emphasized
        let strong=NSColor.alternateSelectedControlTextColor
        icon?.draw(in:NSRect(x:8,y:(h-16)/2,width:16,height:16),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        let width=max(10,w-154),nameWidth=showPath ? width*0.45:width
        text(title,NSRect(x:32,y:(h-17)/2,width:nameWidth-4,height:17),Self.titleFont,active ? strong:weakTitle ? .secondaryLabelColor:.labelColor,Self.middle)
        if showPath{text(detail,NSRect(x:38+nameWidth,y:(h-14)/2,width:width-nameWidth-12,height:15),Self.detailFont,active ? strong:.secondaryLabelColor,Self.middle)}
        if let symbol{mark(symbol,NSRect(x:w-122,y:(h-13)/2,width:14,height:13),warning ? .systemOrange:.secondaryLabelColor)}
        text(amount,NSRect(x:w-109,y:(h-15)/2,width:86,height:16),Self.amountFont,active ? strong:tint,Self.right)
        if folder{mark("chevron.right",NSRect(x:w-16,y:(h-10)/2,width:10,height:10),active ? strong:.tertiaryLabelColor)}
    }
    /// The same size colours are used in every view.
    static func tint(_ n:Int64)->NSColor{n>=1_000_000_000 ? .systemPurple:n>=1_000_000 ? .systemIndigo:n>=1000 ? .systemGreen:.systemTeal}
    static func fileIcon(_ a:Item,_ path:String)->NSImage{
        let exact=exactIcons && a.ext=="app" && !a.placeholder && !a.partial && a.info.error==0
        let key=(exact ? path : a.info.folder ? "dir:" : "file:"+a.ext) as NSString
        if let icon=icons.object(forKey:key){return icon}
        let result=exact ? NSWorkspace.shared.icon(forFile:path):NSWorkspace.shared.icon(for:a.info.folder ? .folder:UTType(filenameExtension:a.ext) ?? .data)
        icons.countLimit=500;icons.setObject(result,forKey:key)
        return result
    }
    func load(_ t:Tree,_ id:Int,_ units:ByteUnits,_ metric:Metric,package:Bool,showPath:Bool){
        let a=t.nodes[id],n=metric.value(a),p=t.path(id),status=a.status
        title=a.name.replacingOccurrences(of:"\n",with:"↵")
        self.showPath=showPath;detail=showPath ? (p as NSString).deletingLastPathComponent:""
        weakTitle=package;folder=a.info.folder;warning=a.partial
        amount=a.info.error != 0 || a.excluded ? "—":a.pending ? "…":(a.partial ? "≥":metric == .reclaimable ? "≤":"")+units.string(n)
        tint=Self.tint(n);icon=Self.fileIcon(a,p)
        symbol=a.info.error != 0 || a.partial ? "exclamationmark.triangle":a.info.link ? "arrow.turn.up.right":a.placeholder ? "icloud":a.info.regular && a.info.links>1 ? "link":nil
        toolTip=[p,status].compactMap{$0}.joined(separator:"\n")
        setAccessibilityLabel([a.name,amount,status].compactMap{$0}.joined(separator:", "))
        needsDisplay=true
    }
}
