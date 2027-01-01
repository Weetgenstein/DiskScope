import SwiftUI
struct ApplicationsView:View{
    @Bindable var model:Workspace
    @State private var selection=Set<String>()
    struct Node:Identifiable{
        var app:AppRow
        var piece:PieceRow?
        var id:String{piece.map{"piece\n"+app.location+"\n"+$0.path} ?? "app\n"+app.location}
        var path:String?{piece?.path ?? (app.outside ? nil:app.location)}
    }
    private var rows:[Node]{(model.analysis.applications?.apps ?? []).filter{model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) || $0.bundleID.localizedCaseInsensitiveContains(model.query)}.map{Node(app:$0)}}
    private func paths(_ ids:Set<String>)->[String]{
        (model.analysis.applications?.apps ?? []).flatMap{app in
            ([Node(app:app)]+app.pieces.map{Node(app:app,piece:$0)}).filter{ids.contains($0.id)}.compactMap(\.path)
        }
    }
    private func size(_ node:Node,_ value:KeyPath<AppRow,Int64>,_ roles:[StorageRole])->String{
        if let piece=node.piece{return roles.contains(piece.shared ? .shared:piece.role) ? model.units.string(piece.bytes):""}
        let n=node.app[keyPath:value];return n>0 ? model.units.string(n):"—"
    }
    var body:some View{
        VStack(spacing:0){
            AnalysisBar(model:model,job:.applications,summary:model.analysis.applications.map{"\($0.apps.count) · "+model.units.string($0.total)+" "+L("without double counting","已排除重复计数")}){model.analyzeApplications(leftovers:false)}
            Divider()
            if model.analysis.applications != nil{table}
            else{AnalysisHint(model:model,text:L("Shows each app with its support files, caches, containers and shared data. Scan Macintosh HD or your home folder for complete results.","列出每个应用及其支持文件、缓存、容器和共享数据。扫描 Macintosh HD 或个人文件夹可获得完整结果。"))}
        }
    }
    private var table:some View{
        Table(of:Node.self,selection:$selection){
            TableColumn(L("Name","名称")){node in name(node)}.width(min:190,ideal:260)
            TableColumn(L("Version","版本")){node in Text(node.piece==nil ? node.app.version:node.piece?.confidence.title ?? "").foregroundStyle(.secondary)}.width(min:50,ideal:72)
            TableColumn(L("Total","总计")){node in Text((node.app.incomplete && node.piece==nil ? "≥":"")+model.units.string(node.piece?.bytes ?? node.app.total)).fontWeight(.medium).monospacedDigit().frame(maxWidth:.infinity,alignment:.trailing)}.width(min:64,ideal:84)
            TableColumn(L("Cleanable","可清理")){node in amount(node.piece==nil && node.app.cleanable>0 ? "≤"+model.units.string(node.app.cleanable):"")}.width(min:60,ideal:78)
            TableColumn(L("App size","本体")){node in amount(node.piece==nil && node.app.outside ? L("Not scanned","未扫描"):size(node,\.bundleBytes,[.bundle]))}.width(min:60,ideal:78)
            TableColumn(L("Support","支持数据")){node in amount(size(node,\.support,[.support,.resources,.logs,.preferences,.plugin,.launch]))}.width(min:60,ideal:78)
            TableColumn(L("Caches","缓存")){node in amount(size(node,\.cacheBytes,[.cache]))}.width(min:60,ideal:78)
            TableColumn(L("User data","用户数据")){node in amount(size(node,\.userBytes,[.user]))}.width(min:60,ideal:78)
            TableColumn(L("Runtime","运行环境")){node in amount(size(node,\.runtime,[.runtime,.virtualMachine,.update]))}.width(min:60,ideal:78)
            TableColumn(L("Shared","共享")){node in amount(size(node,\.sharedBytes,[.shared]))}.width(min:60,ideal:78)
        }rows:{
            ForEach(rows){node in
                DisclosureTableRow(node){ForEach(node.app.pieces){piece in TableRow(Node(app:node.app,piece:piece))}}
            }
        }
        .contextMenu(forSelectionType:String.self){ids in PathActions(model:model,paths:paths(ids))}primaryAction:{ids in if let p=paths(ids).first{model.locate(path:p)}}
        .onChange(of:selection){model.mirror(paths(selection))}
        .accessibilityIdentifier("applicationsTable")
    }
    private func amount(_ text:String)->some View{Text(text).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.trailing)}
    @ViewBuilder private func name(_ node:Node)->some View{
        if let piece=node.piece{
            VStack(alignment:.leading,spacing:1){
                HStack(spacing:5){
                    Text((piece.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(piece.shared ? StorageRole.shared.title:piece.role.title).font(.caption).foregroundStyle(.secondary)
                }
                Text(piece.evidence.first ?? "").font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }.help(([piece.path]+piece.evidence).joined(separator:"\n"))
        }else{
            HStack(spacing:7){
                Image(nsImage:NSWorkspace.shared.icon(forFile:node.app.location)).resizable().frame(width:18,height:18).accessibilityHidden(true)
                Text(node.app.name).lineLimit(1)
            }.help([node.app.bundleID,node.app.developer,node.app.location].filter{!$0.isEmpty}.joined(separator:"\n"))
        }
    }
}
extension AppRow{
    var bundleBytes:Int64{bytes(.bundle)}
    var cacheBytes:Int64{bytes(.cache)}
    var userBytes:Int64{bytes(.user)}
    var sharedBytes:Int64{bytes(.shared)}
}
