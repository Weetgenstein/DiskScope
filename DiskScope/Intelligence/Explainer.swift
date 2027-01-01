import Foundation
import UniformTypeIdentifiers
/// Explains a file from local evidence only. The same input always gives the same answer and nothing leaves this Mac.
struct FileExplainer:Sendable{
    struct Owner:Sendable{var name:String;var bundleID:String;var confidence:Confidence;var evidence:[String];var shared:Bool}
    private struct Rule{
        var role:StorageRole?
        var what:String,purpose:String,impact:String
        var regenerable:Bool?
        var advice:Advice
    }
    private static func rule(_ role:StorageRole)->Rule{
        switch role{
        case .bundle:Rule(role:role,what:L("Part of an application","应用程序的组成部分"),purpose:L("Contains the program and the resources it needs.","包含程序本身及其所需资源。"),impact:L("The application stops working or loses its valid signature.","应用可能无法运行，或签名失效。"),regenerable:nil,advice:.keep)
        case .cache:Rule(role:role,what:L("Cache","缓存"),purpose:L("Keeps copies of data so an app does not have to load or compute them again.","保存数据副本，避免应用重复下载或计算。"),impact:L("The app may be slower at first and may download data again.","应用初次使用时可能变慢，并可能重新下载数据。"),regenerable:true,advice:.rebuildable)
        case .logs:Rule(role:role,what:L("Log","日志"),purpose:L("Records activity and errors for troubleshooting.","记录运行情况和错误，用于排查问题。"),impact:L("Past diagnostic information is lost. Apps normally create new logs.","过去的诊断信息会丢失，应用通常会建立新日志。"),regenerable:true,advice:.rebuildable)
        case .preferences:Rule(role:role,what:L("Preferences","偏好设置"),purpose:L("Stores settings of an app or macOS component.","保存应用或系统组件的设置。"),impact:L("Settings return to their defaults. Accounts or licenses may need to be set up again.","设置会恢复默认，可能需要重新登录或激活。"),regenerable:false,advice:.keep)
        case .user:Rule(role:role,what:L("User data","用户数据"),purpose:L("Holds profiles, databases or documents created while using an app.","保存使用应用时产生的个人资料、数据库或文档。"),impact:L("Personal data such as history, messages, saved games or accounts may be lost for good.","历史记录、消息、游戏存档或账户等个人数据可能永久丢失。"),regenerable:false,advice:.keep)
        case .virtualMachine:Rule(role:role,what:L("Virtual machine disk image","虚拟机磁盘镜像"),purpose:L("Acts as the whole disk of a virtual machine or sandboxed Linux environment.","充当虚拟机或隔离 Linux 环境的整块磁盘。"),impact:L("The environment and everything stored inside it is lost. The app may create a new one, without your data.","该环境及其中的全部内容会丢失。应用可能重新创建，但不含原有数据。"),regenerable:nil,advice:.review)
        case .runtime:Rule(role:role,what:L("Runtime or library","运行环境或运行库"),purpose:L("Provides code that programs load while running.","提供程序运行时加载的代码。"),impact:L("Programs that load it may fail to start.","加载它的程序可能无法启动。"),regenerable:nil,advice:.keep)
        case .shared:Rule(role:role,what:L("Shared component","共享组件"),purpose:L("Can be used by several apps from the same developer.","可供同一开发者的多个应用共用。"),impact:L("More than one app may be affected.","可能影响多个应用。"),regenerable:nil,advice:.keep)
        case .plugin:Rule(role:role,what:L("Plug-in or extension","插件或扩展"),purpose:L("Adds features to another program.","为其他程序增加功能。"),impact:L("The added feature disappears from the host program.","宿主程序将失去该功能。"),regenerable:nil,advice:.review)
        case .update:Rule(role:role,what:L("Installer or update package","安装包或更新包"),purpose:L("Used to install or update software. Usually not needed afterwards.","用于安装或更新软件，完成后通常不再需要。"),impact:L("Needs to be downloaded again for a new installation.","再次安装时需要重新下载。"),regenerable:true,advice:.review)
        case .launch:Rule(role:role,what:L("Launch item","启动项"),purpose:L("Tells macOS to start a program in the background.","让 macOS 在后台启动某个程序。"),impact:L("The background program no longer starts by itself.","对应的后台程序不再自动启动。"),regenerable:nil,advice:.review)
        case .resources:Rule(role:role,what:L("Downloaded resources","下载资源"),purpose:L("Content that an app downloaded, such as game files or models.","应用下载的内容，例如游戏文件或模型。"),impact:L("The app has to download the content again.","应用需要重新下载这些内容。"),regenerable:true,advice:.review)
        case .support:Rule(role:role,what:L("Application support data","应用支持数据"),purpose:L("Data an app keeps for its own use. It can mix settings, downloads and personal data.","应用自行保存的数据，可能混有设置、下载内容和个人数据。"),impact:L("Depends on the app. Personal data may be included.","取决于具体应用，可能包含个人数据。"),regenerable:nil,advice:.review)
        }
    }
    /// Title of a well-known development folder and whether tools can create it again.
    private static func developer(_ name:String)->(String,Bool)?{
        switch name.lowercased(){
        case "node_modules":(L("Node.js packages","Node.js 软件包"),true)
        case "deriveddata":(L("Xcode build products","Xcode 编译产物"),true)
        case ".git":(L("Git repository data","Git 仓库数据"),false)
        case "__pycache__":(L("Compiled Python files","Python 编译缓存"),true)
        case ".venv":(L("Python environment","Python 环境"),true)
        case "pods":(L("CocoaPods dependencies","CocoaPods 依赖"),true)
        default:nil
        }
    }
    private static func inferred(_ t:Tree,_ id:Int)->StorageRole?{
        for k in t.trail(id).reversed(){
            if t.nodes[k].name.lowercased().hasSuffix(".app"){return .bundle}
            if let role=ApplicationAnalyzer.libraryRole(t,k){
                let own=StorageRole.classify(t.nodes[id],default:role)
                return own
            }
            if t.nodes[k].info.folder,k != 0{
                let role=StorageRole.classify(t.nodes[k],default:.support)
                if [.cache,.logs,.virtualMachine].contains(role){return role}
            }
        }
        let own=StorageRole.classify(t.nodes[id],default:.support)
        return own == .support || own == .resources || own == .preferences ? nil:own
    }
    static func explain(_ t:Tree,_ id:Int,owner:Owner?=nil,role known:StorageRole?=nil,dependencies:DependencyReport?=nil,units:ByteUnits=ByteUnits())->Explanation{
        let node=t.nodes[id],path=t.path(id)
        var e=Explanation()
        func fact(_ text:String){e.evidence.append(Finding(text:text,verified:true))}
        func guess(_ text:String){e.evidence.append(Finding(text:text,verified:false))}
        if node.info.error != 0 || node.excluded{
            e.what=node.status ?? L("Unavailable","不可用")
            e.impact=L("Unknown because the item could not be read.","由于无法读取，影响未知。")
            e.advice = .keep
            e.uncertainty=[L("An unreadable item is never treated as safe to remove.","无法读取的项目不会被视为可以删除。")]
            return e
        }
        let system=TrashPlan.protected(path)
        var signature:FileSignature?
        if node.info.regular && !node.placeholder{signature=try? FileSignature.read(LocalReader(t,id))}
        var role=known ?? inferred(t,id)
        if signature?.virtualDisk==true{role = .virtualMachine}
        if node.placeholder{
            e.what=L("Cloud placeholder","云端占位文件");e.purpose=L("The content is stored by a cloud service and is not on this Mac.","内容保存在云服务中，不在本机。")
            e.impact=L("Removing it can also delete the cloud copy on all devices.","移除它可能同时删除所有设备上的云端副本。");e.advice = .keep;e.regenerable=false
            fact(L("Marked as not downloaded. DiskScope did not open or download it.","标记为未下载。DiskScope 没有打开或下载它。"))
        }else if node.info.link{
            e.what=L("Symbolic link","符号链接");e.purpose=L("Points to another location and uses almost no space.","指向另一个位置，几乎不占空间。")
            e.impact=L("Only the link is removed. Programs that use this path may fail.","只移除链接本身，使用此路径的程序可能出错。")
            if let to=OrphanAnalyzer.linkTarget(path){fact(L("Target","目标")+" · "+to)}
        }else if system{
            e.what=L("macOS system location","macOS 系统位置");e.purpose=L("Needed by macOS or required as a standard folder.","macOS 运行所需，或系统规定的标准文件夹。")
            e.impact=L("Removing it can damage macOS. DiskScope blocks this.","移除可能损坏系统，DiskScope 会阻止此操作。");e.advice = .keep;e.regenerable=false
            fact(L("Protected path","受保护路径")+" · "+path)
        }else if let found=node.info.folder ? developer(node.name):nil{
            e.what=found.0;e.purpose=L("Created by development tools for a project.","由开发工具为项目生成。")
            e.regenerable=found.1;e.advice=found.1 ? .review:.keep
            e.impact=found.1 ? L("The tools can create it again from the project, which may need downloads.","开发工具可根据项目重新生成，可能需要下载。"):L("The project history is lost.","项目历史会丢失。")
            guess(L("Folder name used by development tools","开发工具使用的文件夹名称")+" · "+node.name)
        }else if let role{
            let r=rule(role)
            e.what=r.what;e.purpose=r.purpose;e.impact=r.impact;e.regenerable=r.regenerable;e.advice=r.advice
            guess(L("Location or name matches","位置或名称符合")+" · "+role.title)
        }else{
            e.what=node.info.folder ? L("Folder","文件夹"):UTType(filenameExtension:node.ext)?.localizedDescription ?? signature?.title ?? L("File","文件")
            e.purpose=L("No local rule identifies a specific purpose.","没有本地规则能确定其具体用途。")
            e.impact=L("Unknown. The contents may be unique.","未知，内容可能是唯一的。")
            e.uncertainty.append(L("The purpose could not be determined.","无法确定用途。"))
        }
        if role == .cache,node.info.folder,e.regenerable==true,t.holdsPersonalData(id){
            e.regenerable=nil;e.advice = .review
            e.impact+=" "+L("May contain personal data, profiles, bookmarks, saved games, chat or trading settings. Loss may be permanent.","可能含个人资料、书签、游戏存档、聊天记录或交易设置，遗失后可能无法恢复。")
            guess(L("Profile or database detected","发现个人资料或数据库"))
        }
        if let title=signature?.title{
            fact(L("File header","文件头")+" · "+title)
            if role==nil && signature != .empty && !node.info.link && !node.placeholder && !system{e.what=title}
        }
        if !node.ext.isEmpty,let type=UTType(filenameExtension:node.ext),!type.isDynamic{fact(L("Type","类型")+" · "+type.identifier)}
        // Size explanation uses measured values only.
        if node.info.folder{
            let children=t.children(id).sorted{t.nodes[$0].allocated>t.nodes[$1].allocated}
            if let first=children.first,node.allocated>0{
                let part=Int((Double(t.nodes[first].allocated)/Double(node.allocated)*100).rounded())
                e.size=L("Largest item","最大项目")+" · \(t.nodes[first].name) · "+units.string(t.nodes[first].allocated)+" · \(part)%"
            }else{e.size=L("Uses almost no space.","几乎不占空间。")}
        }else if node.allocated<node.logical && node.logical>1_000_000{
            let compressed=node.info.flags & 0x20 != 0
            e.size=units.string(node.logical,precise:true)+" "+L("logical","逻辑")+" · "+units.string(node.allocated,precise:true)+" "+L("allocated","分配")+" · "+(compressed ? L("compressed by macOS","由 macOS 压缩"):node.placeholder ? L("not downloaded","未下载"):L("unwritten parts use no space","未写入部分不占空间"))
            fact(L("Logical and allocated sizes differ","逻辑容量与分配容量不同"))
        }else{e.size=units.string(node.allocated,precise:true)+" "+L("allocated","分配")}
        if node.info.regular && node.info.links>1{
            fact(L("Hard links","硬链接")+" · \(node.info.links)")
            e.impact+=" "+L("Other paths share this content, so removing one path frees no space.","其他路径共享此内容，只移除一个路径不会释放空间。")
        }
        if let owner{
            e.owner=owner.name;e.ownerConfidence=owner.confidence
            for text in owner.evidence{e.evidence.append(Finding(text:text,verified:owner.confidence == .confirmed))}
            if owner.shared{e.advice = .keep;e.impact+=" "+L("More than one app may be affected.","可能影响多个应用。")}
        }else if let app=path.split(separator:"/").first(where:{$0.hasSuffix(".app")}){
            e.owner=String(app.dropLast(4));e.ownerConfidence = .confirmed;fact(L("Stored inside","位于")+" · "+app)
        }else if let match=t.trail(id).reversed().lazy.compactMap({OrphanAnalyzer.knownOrphans[t.nodes[$0].name.lowercased()]}).first{
            e.owner=match;e.ownerConfidence = .possible
            guess(L("Known location pattern","已知目录模式")+" · "+match)
        }else{e.uncertainty.append(L("No owner was confirmed. Run the Applications analysis for more evidence.","未能确认归属，可运行“应用程序”分析获取更多依据。"))}
        if let dependencies{
            if !dependencies.usedBy.isEmpty{
                e.dependencies="\(Set(dependencies.usedBy.map(\.source)).count) "+L("known dependents","个已知依赖方")
                e.advice = .keep
                fact(L("Used by","使用者")+" · "+(dependencies.usedBy.first?.source ?? ""))
            }else if dependencies.indexed{
                e.dependencies=L("No dependents among the analyzed files.","已分析的文件中没有发现依赖方。")
                if signature == .machO{e.uncertainty.append(DependencyAnalyzer.limitation)}
            }else{e.dependencies=L("Dependents not analyzed yet.","尚未分析依赖方。")}
        }
        if node.partial{e.advice = .keep;e.uncertainty.append(L("Some contents could not be read, so this answer is incomplete.","部分内容无法读取，因此结论不完整。"))}
        return e
    }
}
