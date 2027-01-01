import SwiftUI
struct LeftoversView:View{
    @Bindable var model:Workspace
    @State private var selection=Set<String>()
    private var rows:[LeftoverRow]{(model.analysis.leftovers ?? []).filter{model.query.isEmpty || $0.path.localizedCaseInsensitiveContains(model.query) || $0.owner.localizedCaseInsensitiveContains(model.query)}}
    var body:some View{
        VStack(spacing:0){
            AnalysisBar(model:model,job:.leftovers,summary:model.analysis.leftovers.map{"\($0.count) "+L("possible leftovers","个疑似残留")}){model.analyzeApplications(leftovers:true)}
            Divider()
            if let all=model.analysis.leftovers{
                if all.isEmpty{AnalysisHint(model:model,text:L("No leftovers found in the scanned files.","在已扫描的文件中没有发现残留。"))}
                else{table;if let row=rows.first(where:{selection.contains($0.id)}){Divider();detail(row)}}
            }else{AnalysisHint(model:model,text:L("Looks for data without an installed app, broken links and launch items, and old installers. Results are suggestions. Nothing is removed automatically.","查找没有对应应用的数据、失效的链接和启动项，以及旧安装包。结果仅供参考，不会自动清理。"))}
        }
    }
    private var table:some View{
        Table(rows,selection:$selection){
            TableColumn(L("Name","名称")){row in Text(row.name).lineLimit(1).truncationMode(.middle).help(row.path)}.width(min:150,ideal:230)
            TableColumn(L("Kind","类型")){row in Text(row.reason).lineLimit(1)}.width(min:90,ideal:130)
            TableColumn(L("Possible app","可能所属软件")){row in Text(row.owner).lineLimit(1).truncationMode(.middle)}.width(min:80,ideal:130)
            TableColumn(L("Confidence","置信程度")){row in Text(row.confidence.title).foregroundStyle(.secondary)}.width(min:60,ideal:74)
            TableColumn(L("Can be regenerated","可重新生成")){row in Text(row.regenerable ? L("Usually","通常可以"):L("Not assured","无法保证")).foregroundStyle(.secondary)}.width(min:70,ideal:90)
            TableColumn(L("Modified","修改时间")){row in Text(row.modified.formatted(date:.numeric,time:.omitted)).monospacedDigit().foregroundStyle(.secondary)}.width(min:70,ideal:88)
            TableColumn(L("Allocated","分配容量")){row in Text(model.units.string(row.bytes)).monospacedDigit().frame(maxWidth:.infinity,alignment:.trailing)}.width(min:60,ideal:80)
        }
        .contextMenu(forSelectionType:String.self){ids in PathActions(model:model,paths:ids.sorted())}primaryAction:{ids in if let p=ids.first{model.locate(path:p)}}
        .onChange(of:selection){model.mirror(selection.sorted())}
        .accessibilityIdentifier("leftoversTable")
    }
    private func detail(_ row:LeftoverRow)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:6){
                Text(row.path).textSelection(.enabled)
                line(L("Evidence","判断依据"),row.evidence.joined(separator:"\n"))
                line(L("Effect of removal","删除影响"),row.impact)
                line(L("Suggestion","建议"),row.advice)
            }.font(.callout).frame(maxWidth:.infinity,alignment:.leading).padding(12)
        }.frame(height:150)
    }
    private func line(_ title:String,_ text:String)->some View{
        HStack(alignment:.firstTextBaseline,spacing:10){Text(title).foregroundStyle(.secondary).frame(width:110,alignment:.leading);Text(text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
    }
}
struct DuplicatesView:View{
    @Bindable var model:Workspace
    @State private var selection=Set<String>()
    @State private var limit=300
    private var folder:String{model.tree.path(model.directory)}
    private var rows:[DuplicateRow]{(model.analysis.duplicates?.rows ?? []).filter{model.query.isEmpty || $0.members.contains{$0.path.localizedCaseInsensitiveContains(model.query)}}}
    private var summary:String?{model.analysis.duplicates.map{r in
        var text="\(r.rows.count) "+L("groups","组")+" · \(r.verified) "+L("files compared","个文件已比较")
        if r.changed>0{text+=" · \(r.changed) "+L("changed or unreadable","个已变化或无法读取")}
        if r.skippedCloud>0{text+=" · \(r.skippedCloud) "+L("cloud files skipped","个云端文件已跳过")}
        return text
    }}
    var body:some View{
        @Bindable var center=model.analysis
        return VStack(spacing:0){
            AnalysisBar(model:model,job:.duplicates,summary:summary){model.analyzeDuplicates(under:model.directory)}
            HStack(spacing:10){
                Picker(L("Minimum","最小值"),selection:$center.duplicateMinimumKB){ForEach([1,100,1000,10000,100000,1000000],id:\.self){Text(model.units.string(Int64($0)*1000)).tag($0)}}.fixedSize()
                TextField(L("Types, such as jpg, zip","类型，例如 jpg, zip"),text:$center.duplicateTypes).frame(width:190)
                Text(L("Folder","文件夹")+" · "+folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(L("Select another folder in Columns to change the search location.","在多栏中选择其他文件夹可更改查找位置。"))
                Spacer()
            }.font(.callout).controlSize(.small).disabled(center.running != nil).padding(.horizontal,12).padding(.bottom,7)
            Divider()
            if let result=model.analysis.duplicates{
                if result.rows.isEmpty{AnalysisHint(model:model,text:L("No duplicates match these settings.","没有符合条件的重复文件。"))}else{list}
            }else{AnalysisHint(model:model,text:L("Compares file contents in the chosen folder. This reads the files and can take a while. Identical content does not mean a copy is unnecessary.","比较所选文件夹中的文件内容。此操作会读取文件，可能需要一些时间。内容相同不代表副本多余。"))}
        }
    }
    private var list:some View{
        List(selection:$selection){
            ForEach(rows.prefix(limit)){row in
                Section{
                    ForEach(row.members){m in
                        HStack(spacing:8){
                            Text(m.path).lineLimit(1).truncationMode(.middle).help(m.path)
                            Spacer(minLength:4)
                            if let context=m.context{Text(context).font(.caption).foregroundStyle(.orange).lineLimit(1)}
                            Text(m.relation.title).font(.caption).foregroundStyle(.secondary)
                        }.tag(m.path)
                    }
                    Label(row.warning,systemImage:row.caution ? "exclamationmark.triangle":"info.circle").font(.caption).foregroundStyle(row.caution ? Color.orange:Color.secondary).selectionDisabled()
                }header:{
                    HStack{
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(row.copies) × "+model.units.string(row.bytes)).monospacedDigit()
                    }.help(row.digest.map{"SHA-256 "+$0} ?? "")
                }
            }
            if rows.count>limit{Button(L("Show more","显示更多")+" · \(rows.count-limit)"){limit+=300}}
        }.listStyle(.inset)
        .contextMenu(forSelectionType:String.self){ids in PathActions(model:model,paths:ids.sorted())}primaryAction:{ids in if let p=ids.first{model.locate(path:p)}}
        .onChange(of:selection){model.mirror(selection.sorted())}
        .accessibilityIdentifier("duplicatesList")
    }
}
struct DependenciesView:View{
    enum Page:String,CaseIterable,Identifiable{
        case missing,shared,packages
        var id:String{rawValue}
        var title:String{
            switch self{
            case .missing:L("Missing references","失效引用")
            case .shared:L("Shared libraries","共享库")
            case .packages:L("Packages","软件包")
            }
        }
    }
    struct Row:Identifiable{var id:String,name:String,detail:String,state:String,path:String}
    @Bindable var model:Workspace
    @State private var page=Page.missing
    @State private var rows=[Row]()
    @State private var selection=Set<String>()
    nonisolated private static func rows(_ g:DependencyGraph,_ page:Page)->[Row]{
        switch page{
        case .missing:g.broken.map{Row(id:$0.id,name:$0.source,detail:$0.target,state:$0.kind.title,path:$0.source)}
        case .shared:g.shared.map{Row(id:$0.path,name:($0.path as NSString).lastPathComponent,detail:$0.path,state:"\($0.users) "+L("users","个使用者"),path:$0.path)}
        case .packages:g.packages.map{Row(id:$0.id,name:$0.name+" "+$0.version,detail:$0.requires.joined(separator:", "),state:$0.manager.rawValue,path:$0.metadata)}
        }
    }
    private func paths(_ ids:Set<String>)->[String]{rows.filter{ids.contains($0.id)}.map(\.path)}
    var body:some View{
        VStack(spacing:0){
            AnalysisBar(model:model,job:.dependencies,summary:model.analysis.graph.map{g in "\(g.binaries) "+L("programs and libraries","个程序和库")+" · \(g.packages.count) "+L("packages","个软件包")+(g.unreadable>0 ? " · \(g.unreadable) "+L("unreadable","个无法读取"):"")}){model.analyzeDependencies()}
            Divider()
            if let graph=model.analysis.graph{
                Picker("",selection:$page){ForEach(Page.allCases){Text($0.title).tag($0)}}.pickerStyle(.segmented).labelsHidden().frame(maxWidth:360).padding(8)
                Table(rows.filter{model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) || $0.detail.localizedCaseInsensitiveContains(model.query)},selection:$selection){
                    TableColumn(L("Name","名称")){row in Text(row.name).lineLimit(1).truncationMode(.middle).help(row.path)}.width(min:180,ideal:330)
                    TableColumn(page == .shared ? L("Location","位置"):L("Requires","需要")){row in Text(row.detail).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.detail)}.width(min:160,ideal:330)
                    TableColumn(L("Kind","类型")){row in Text(row.state).foregroundStyle(.secondary)}.width(min:80,ideal:110)
                }
                .contextMenu(forSelectionType:String.self){ids in PathActions(model:model,paths:paths(ids))}primaryAction:{ids in if let p=paths(ids).first{model.locate(path:p)}}
                .onChange(of:selection){model.mirror(paths(selection))}
                .task(id:page.rawValue+(model.analysis.versions[.dependencies]?.uuidString ?? "")){
                    let p=page;rows=await Task.detached{Self.rows(graph,p)}.value
                }
                .accessibilityIdentifier("dependenciesTable")
                Divider()
                Text(DependencyAnalyzer.limitation).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(8)
            }else{AnalysisHint(model:model,text:L("Reads program headers and package records to find what depends on what. No program is run.","读取程序文件头和软件包记录，分析相互依赖关系。不会运行任何程序。"))}
        }
    }
}
