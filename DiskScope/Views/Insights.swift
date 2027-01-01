import SwiftUI
/// Ownership, dependencies and the explanation for one selected item.
struct Insight:Sendable{
    var owners=[FileExplainer.Owner]()
    var report=DependencyReport()
    var explanation=Explanation()
    static func read(_ t:Tree,_ id:Int,apps:AppResults?,graph:DependencyGraph?,units:ByteUnits)->Insight{
        var value=Insight()
        value.owners=apps?.owners(t.path(id)) ?? []
        value.report=DependencyAnalyzer.inspect(t,id,graph:graph)
        value.explanation=FileExplainer.explain(t,id,owner:value.owners.first,dependencies:value.report,units:units)
        return value
    }
}
struct InsightSections:View{
    @Bindable var model:Workspace
    var insight:Insight?
    @State private var asking=false
    var body:some View{
        Group{
            Divider()
            heading(L("Application","所属应用")).id(InspectorSection.application)
            if let owner=insight?.owners.first{
                pair(L("App","应用"),owner.name);pair(L("Bundle ID","包标识"),owner.bundleID);pair(L("Confidence","置信程度"),owner.confidence.title)
                ForEach(owner.evidence,id:\.self){note($0)}
                if insight?.owners.count ?? 0>1{note(L("Also used by","同时被使用")+" · "+(insight?.owners.dropFirst().map(\.name).joined(separator:", ") ?? ""))}
            }else if let e=insight?.explanation,e.ownerConfidence != .unknown{
                pair(L("App","应用"),e.owner);pair(L("Confidence","置信程度"),e.ownerConfidence.title)
            }else{
                pair(L("App","应用"),L("Unknown","未知"))
                if model.analysis.applications==nil{Button(L("Analyze Applications","分析应用程序")){model.switchPanel(.applications);model.analyzeApplications(leftovers:false)}.disabled(!model.canAnalyze)}
            }
            Divider()
            heading(L("Dependencies","依赖关系")).id(InspectorSection.dependencies)
            dependencies
            Divider()
            heading(L("Explanation","用途解释")).id(InspectorSection.explanation)
            explanation
        }.sheet(isPresented:$asking){if let e=insight?.explanation{AISheet(model:model,id:model.focus,explanation:e)}}
    }
    @ViewBuilder private var dependencies:some View{
        if let r=insight?.report{
            if !r.architectures.isEmpty{pair(L("Architectures","架构"),r.architectures.joined(separator:", "))}
            ForEach(r.packages){pair($0.manager.rawValue,$0.name+" "+$0.version)}
            references(L("Uses","引用的组件"),r.uses.filter{$0.state != .missing},\.target)
            references(L("Missing references","失效引用"),r.broken,\.target,warning:true)
            references(L("Used by","使用者"),r.usedBy,\.source)
            if r.isEmpty && r.indexed{note(L("No dependencies found.","没有发现依赖关系。"))}
            if !r.indexed{
                if model.analysis.running == .dependencies{HStack{ProgressView().controlSize(.small);Text(L("Analyzing","正在分析")).foregroundStyle(.secondary)}.font(.callout)}
                else{Button(L("Analyze Dependencies","分析依赖关系")){model.analyzeDependencies()}.disabled(!model.canAnalyze)}
            }
            ForEach(r.limits,id:\.self){note($0)}
        }else{note(L("Unavailable","不可用"))}
    }
    @ViewBuilder private func references(_ title:String,_ items:[Reference],_ name:KeyPath<Reference,String>,warning:Bool=false)->some View{
        if !items.isEmpty{
            DisclosureGroup{
                ForEach(items.prefix(60)){r in
                    VStack(alignment:.leading,spacing:1){
                        Text(r[keyPath:name]).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                        Text(r.kind.title+" · "+r.state.title).foregroundStyle(warning ? Color.orange:Color.secondary)
                    }.font(.caption).frame(maxWidth:.infinity,alignment:.leading).help(r.note.isEmpty ? r[keyPath:name]:r.note)
                }
                if items.count>60{note("+\(items.count-60)")}
            }label:{HStack{Text(title);Spacer();Text("\(items.count)").monospacedDigit()}.font(.callout).foregroundStyle(warning ? Color.orange:Color.primary)}
        }
    }
    @ViewBuilder private var explanation:some View{
        if let e=insight?.explanation{
            Text(e.what).font(.callout.weight(.medium)).accessibilityIdentifier("explanation")
            Text(e.purpose).font(.callout).fixedSize(horizontal:false,vertical:true)
            if !e.size.isEmpty{field(L("Why this size","占用原因"),e.size)}
            field(L("Can be regenerated","可重新生成"),e.regenerableText)
            field(L("Effect of removal","删除影响"),e.impact)
            if !e.dependencies.isEmpty{field(L("Dependencies","依赖关系"),e.dependencies)}
            field(L("Suggestion","建议"),e.advice.title)
            if !e.evidence.isEmpty{
                Text(L("Evidence","判断依据")).font(.callout).foregroundStyle(.secondary)
                ForEach(e.evidence){f in
                    Label(f.text,systemImage:f.verified ? "checkmark.circle":"questionmark.circle").font(.caption).textSelection(.enabled).help(f.verified ? L("Verified fact","已核实的事实"):L("Inference","推测")).accessibilityLabel((f.verified ? L("Verified fact","已核实的事实"):L("Inference","推测"))+", "+f.text)
                }
            }
            ForEach(e.uncertainty,id:\.self){note($0)}
            if model.ai.kind != .off && model.selected.count<=1{Button(L("Ask AI…","询问 AI…")){asking=true}}
        }else if model.cachedOnly{note(L("Available after Verify and scan.","验证并扫描后可用。"))}
        else{HStack{ProgressView().controlSize(.small)}}
    }
    private func heading(_ text:String)->some View{Text(text).font(.system(.subheadline,weight:.semibold))}
    private func note(_ text:String)->some View{Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
    private func field(_ title:String,_ text:String)->some View{VStack(alignment:.leading,spacing:1){Text(title).foregroundStyle(.secondary);Text(text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}.font(.callout)}
    private func pair(_ title:String,_ value:String)->some View{
        HStack(alignment:.firstTextBaseline,spacing:8){Text(title).foregroundStyle(.secondary);Spacer(minLength:0);Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)}.font(.callout)
    }
}
/// Shows exactly what would be sent. Nothing is sent before the button is pressed, and the choice is not remembered.
struct AISheet:View{
    @Bindable var model:Workspace
    /// The item as it was when the sheet opened. A live update can renumber or replace the scan result meanwhile.
    private struct Subject{let tree:Tree,id:Int,explanation:Explanation}
    @State private var subject:Subject
    init(model:Workspace,id:Int,explanation:Explanation){self.model=model;_subject=State(initialValue:Subject(tree:model.tree,id:id,explanation:explanation))}
    private var explanation:Explanation{subject.explanation}
    @Environment(\.dismiss) private var dismiss
    @State private var sharing=AISharing()
    @State private var answer:AIAnswer?
    @State private var failure:String?
    @State private var task:Task<Void,Never>?
    private var request:AIRequest{AIRequest.build(subject.tree,subject.id,explanation,sharing,chinese:Locale(identifier:model.language == .system ? Locale.preferredLanguages.first ?? "en":model.language.rawValue).language.languageCode?.identifier=="zh")}
    var body:some View{
        let request=request
        return VStack(alignment:.leading,spacing:11){
            Label(L("Ask AI about this item","向 AI 询问此项目"),systemImage:"text.bubble").font(.title3.bold())
            Text(model.ai.kind.leavesMac ? L("The text below is sent to an external service over the internet. File contents are never included.","下方文字将通过网络发送给外部服务，绝不包含文件内容。"):L("The text below is processed on this Mac. File contents are never included.","下方文字在本机处理，绝不包含文件内容。")).foregroundStyle(model.ai.kind.leavesMac ? Color.orange:Color.secondary).fixedSize(horizontal:false,vertical:true)
            if let server=model.ai.destination{Text(L("Sent to","发送到")+" · "+server).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("aiDestination")}
            HStack(spacing:16){
                Toggle(L("Include name","包含名称"),isOn:$sharing.name);Toggle(L("Include app","包含所属应用"),isOn:$sharing.application);Toggle(L("Include path","包含路径"),isOn:$sharing.path)
            }.disabled(task != nil || answer != nil)
            ScrollView{
                VStack(alignment:.leading,spacing:8){
                    if let answer{
                        Text(answer.provider+" · "+L("Suggestion, not verified","仅供参考，未经核实")).font(.caption).foregroundStyle(.orange)
                        Text(answer.text).textSelection(.enabled)
                    }else{Text(request.message+"\n\n"+request.instructions).font(.system(.callout,design:.monospaced)).textSelection(.enabled)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(9)
            }.frame(height:230).background(Color(nsColor:.textBackgroundColor)).border(Color(nsColor:.separatorColor))
            if let failure{Label(failure,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.callout).fixedSize(horizontal:false,vertical:true)}
            HStack{
                Text(model.ai.kind.title).foregroundStyle(.secondary)
                Spacer()
                if task != nil{ProgressView().controlSize(.small)}
                Button(answer==nil ? L("Cancel","取消"):L("Done","完成")){task?.cancel();dismiss()}.keyboardShortcut(.cancelAction)
                if answer==nil{Button(L("Send","发送")){send(request)}.disabled(task != nil)}
            }
        }.padding(20).frame(width:560)
    }
    private func send(_ request:AIRequest){
        failure=nil
        let settings=model.ai
        task=Task{
            defer{task=nil}
            do{let value=try await settings.provider().answer(request);if !Task.isCancelled{answer=value}}
            catch{if !Task.isCancelled{failure=error.localizedDescription}}
        }
    }
}
struct AIPreferences:View{
    @Bindable var model:Workspace
    @State private var key=""
    @State private var saved=false
    @State private var failure:String?
    var body:some View{
        Form{
            Picker(L("AI explanations","AI 解释"),selection:$model.ai.kind){ForEach(AIKind.allCases){Text($0.title).tag($0)}}
            switch model.ai.kind{
            case .off:Text(L("Explanations use local rules only. Nothing is sent anywhere.","仅使用本地规则解释，不发送任何信息。")).foregroundStyle(.secondary)
            case .apple:Text(AppleProvider.problem() ?? L("The Apple model is ready and runs on this Mac.","Apple 模型已就绪，在本机运行。")).foregroundStyle(.secondary)
            case .local:
                TextField(L("Address","地址"),text:$model.ai.localAddress);TextField(L("Model","模型"),text:$model.ai.localModel)
                Text(L("Only addresses on this Mac are accepted, for example an Ollama or LM Studio server.","仅接受本机地址，例如 Ollama 或 LM Studio 服务。")).foregroundStyle(.secondary)
            case .external:
                TextField(L("Address","地址"),text:$model.ai.externalAddress,prompt:Text(verbatim:"https://"));TextField(L("Model","模型"),text:$model.ai.externalModel)
                SecureField(saved ? L("API key saved. Type to replace it.","API 密钥已保存，输入可替换。"):L("API key","API 密钥"),text:$key)
                HStack{
                    Button(L("Save Key","保存密钥")){store(key)}.disabled(key.isEmpty)
                    Button(L("Remove Key","移除密钥")){store("")}.disabled(!saved)
                }
                if let failure{Label(failure,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
                Text(L("The key is kept in your keychain. Every request shows its full text and is sent only after you confirm it.","密钥保存在钥匙串中。每次请求都会显示完整内容，经你确认后才发送。")).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).onChange(of:model.ai){model.ai.save()}.task(id:model.ai.kind){failure=nil;if model.ai.kind == .external{saved=KeyStore().exists}}
    }
    private func store(_ text:String){
        let keychain=KeyStore(),done=keychain.write(text)
        failure=done ? nil:text.isEmpty ? L("The key could not be removed and is still in your keychain.","无法移除密钥，它仍在钥匙串中。"):L("The key could not be saved.","无法保存密钥。")
        saved=keychain.exists
        if done{key=""}
    }
}
