import SwiftUI
/// Start, progress, pause and refresh controls shared by all analyses.
struct AnalysisBar:View{
    @Bindable var model:Workspace
    var job:AnalysisCenter.Job
    var summary:String?
    var start:()->Void
    private var center:AnalysisCenter{model.analysis}
    var body:some View{
        HStack(spacing:9){
            if center.running==job{
                if !center.paused{ProgressView().controlSize(.small)}
                Text(center.paused ? L("Paused","已暂停"):L("Analyzing","正在分析"))
                if !center.progress.isEmpty{Text(center.progress).foregroundStyle(.secondary).monospacedDigit()}
                Button(center.paused ? L("Resume","继续"):L("Pause","暂停")){center.pause()}
                Button(L("Stop","停止")){center.stop()}
            }else{
                Button(summary==nil ? L("Analyze","开始分析"):L("Refresh","刷新"),action:start).disabled(!model.canAnalyze).accessibilityIdentifier("analyze")
                if model.outdated(job){Label(L("Files changed since this analysis","分析后文件有变化"),systemImage:"clock.arrow.circlepath").foregroundStyle(.orange)}
            }
            if let failure=center.failure{Label(failure,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).lineLimit(1)}
            Spacer(minLength:4)
            if let summary,center.running != job{Text(summary).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)}
        }.font(.callout).controlSize(.small).padding(.horizontal,12).frame(height:32)
    }
}
struct AnalysisHint:View{
    @Bindable var model:Workspace
    var text:String
    var body:some View{
        VStack(spacing:8){
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !model.canAnalyze{Text(L("Available when the scan is finished.","扫描完成后可用。")).font(.callout).foregroundStyle(.tertiary)}
        }.frame(maxWidth:430).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.textBackgroundColor))
    }
}
/// Actions for rows that refer to a path in the scan.
struct PathActions:View{
    @Bindable var model:Workspace
    var paths:[String]
    private func select()->Bool{
        let ids=paths.compactMap{model.tree.lookup($0)}.filter{$0>0}
        guard ids.count==paths.count,!ids.isEmpty else{model.choose(path:paths.first ?? "");return false}
        model.select(ids);return true
    }
    var body:some View{
        if let first=paths.first{
            Button(L("Show in Columns","在多栏中显示")){model.locate(path:first)}
            Button(L("Reveal in Finder","在访达中显示")){if select(){model.reveal()}}
            Button(L("Copy Path","复制路径")){if select(){model.copyPaths()}}
            Button(L("Explain This File","解释此文件")){if select(){model.explain()}}
            Divider()
            Button(L("Move to Trash…","移至废纸篓…")){if select(){model.trash()}}
        }
    }
}
extension Workspace{
    /// Mirrors a table selection in the shared selection used by the Inspector and every view.
    func mirror(_ paths:[String]){
        let ids=paths.compactMap{tree.lookup($0)}.filter{$0>0}
        if !ids.isEmpty{select(ids)}
    }
}
