import AppKit
import Observation
/// Runs one analysis at a time, only after the user starts it, and keeps its result until another folder is scanned.
@MainActor @Observable final class AnalysisCenter{
    enum Job:Sendable{case applications,leftovers,duplicates,dependencies}
    var running:Job?
    var paused=false
    var progress=""
    var failure:String?
    var applications:AppResults?
    var leftovers:[LeftoverRow]?
    var duplicates:DuplicateResults?
    var graph:DependencyGraph?
    /// The scan each result belongs to.
    var versions=[Job:UUID]()
    var duplicateMinimumKB=1000
    var duplicateTypes=""
    struct Results:Sendable{var applications:AppResults?,leftovers:[LeftoverRow]?,duplicates:DuplicateResults?,graph:DependencyGraph?,versions=[Job:UUID]()}
    /// Everything found so far, to keep it with a scan that leaves the screen.
    var results:Results{
        get{Results(applications:applications,leftovers:leftovers,duplicates:duplicates,graph:graph,versions:versions)}
        set{applications=newValue.applications;leftovers=newValue.leftovers;duplicates=newValue.duplicates;graph=newValue.graph;versions=newValue.versions}
    }
    @ObservationIgnored var token=Control()
    @ObservationIgnored var run=0
    func clear(){stop();applications=nil;leftovers=nil;duplicates=nil;graph=nil;versions=[:];failure=nil}
    func stop(){token.cancel();run+=1;running=nil;paused=false;progress=""}
    func pause(){guard running != nil else{return};paused.toggle();token.pause(paused)}
    fileprivate func begin(_ job:Job)->(Control,Int){
        stop();token=Control();running=job;failure=nil
        return (token,run)
    }
    fileprivate func report(_ text:String,_ k:Int){if k==run{progress=text}}
    fileprivate func end(_ job:Job,_ k:Int,_ version:UUID,_ apply:@MainActor @Sendable (AnalysisCenter)->Void){
        guard k==run else{return}
        apply(self);versions[job]=version;running=nil;paused=false;progress=""
    }
    fileprivate func fail(_ error:any Error,_ k:Int){
        guard k==run else{return}
        running=nil;paused=false;progress=""
        if case ScanFailure.cancelled=error{return}
        failure=error.localizedDescription
    }
}
extension Workspace{
    /// Results need a finished scan. Cached data may be out of date and is not analyzed.
    var canAnalyze:Bool{loaded && busy != .scan && (verification == .verified || verification == .incomplete)}
    func outdated(_ job:AnalysisCenter.Job)->Bool{analysis.versions[job].map{$0 != tree.version} ?? false}
    nonisolated private static func installed(_ control:Control,isolated:Bool)throws->InstalledApps{
        // Tests must not depend on the apps of this Mac.
        if isolated{return InstalledApps()}
        return InstalledApps(entries:try InstalledApps.discover(control:control),registered:{NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) != nil})
    }
    func analyzeApplications(leftovers:Bool){
        guard canAnalyze else{return}
        let t=tree,(token,k)=analysis.begin(leftovers ? .leftovers:.applications),center=analysis,isolated=testing
        Task.detached(priority:.userInitiated){
            do{
                let installed=try Self.installed(token,isolated:isolated)
                let found=try ApplicationAnalyzer(control:token).analyze(t,installed:installed)
                let apps=AppResults(t,found)
                let rows=leftovers ? try OrphanAnalyzer(control:token).analyze(t,found,installed:installed).map{LeftoverRow(t,$0)}:nil
                await center.end(leftovers ? .leftovers:.applications,k,t.version){
                    $0.applications=apps;$0.versions[.applications]=t.version
                    if let rows{$0.leftovers=rows}
                }
            }catch{await center.fail(error,k)}
        }
    }
    func analyzeDuplicates(under folder:Int=0){
        guard canAnalyze,tree.nodes.indices.contains(folder) else{return}
        let t=tree,(token,k)=analysis.begin(.duplicates),center=analysis
        let types=Set(analysis.duplicateTypes.lowercased().split{!$0.isLetter && !$0.isNumber}.map(String.init))
        let engine=DuplicateAnalyzer(minimum:max(1,Int64(analysis.duplicateMinimumKB)*1000),extensions:types,control:token)
        Task.detached(priority:.utility){
            do{
                let found=try engine.find(t,under:folder){n in Task{@MainActor in center.report(n.formatted(),k)}}
                let result=DuplicateResults(t,found,folder:t.path(folder))
                await center.end(.duplicates,k,t.version){$0.duplicates=result}
            }catch{await center.fail(error,k)}
        }
    }
    func analyzeDependencies(){
        guard canAnalyze else{return}
        let t=tree,(token,k)=analysis.begin(.dependencies),center=analysis
        Task.detached(priority:.utility){
            do{
                let graph=try DependencyAnalyzer(control:token).index(t){n,all in Task{@MainActor in center.report(n.formatted()+" / "+all.formatted(),k)}}
                await center.end(.dependencies,k,t.version){$0.graph=graph}
            }catch{await center.fail(error,k)}
        }
    }
    /// Selects a result row in the current tree. A path that no longer exists is reported, never guessed.
    func choose(path:String){
        guard let id=tree.lookup(path),id>0 else{revealError(L("This item is no longer in the scan. Refresh the analysis.","此项目已不在扫描结果中，请刷新分析。")+"\n"+path);return}
        select([id])
    }
    func locate(path:String){
        guard let id=tree.lookup(path) else{choose(path:path);return}
        show(id)
    }
    func findDuplicates(){
        guard selectionAllowed else{return}
        let folder=tree.nodes[focus].info.folder ? focus:max(0,tree.nodes[focus].parent)
        switchPanel(.duplicates);analyzeDuplicates(under:folder)
    }
    func openDependencies(){
        inspector=true;inspectorSection = .dependencies;inspectorRequest+=1
        if analysis.graph==nil && analysis.running==nil{analyzeDependencies()}
    }
    func explain(){inspector=true;inspectorSection = .explanation;inspectorRequest+=1}
}
