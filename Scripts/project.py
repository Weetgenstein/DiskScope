"""Regenerate the native project after moving source groups. No build-time dependencies."""
from pathlib import Path
from json import dumps
from hashlib import sha256
from os import chdir
chdir(Path(__file__).resolve().parents[1])
project=Path("DiskScope.xcodeproj")
schemes=project/"xcshareddata/xcschemes"
schemes.mkdir(parents=True,exist_ok=True)
objects={}
def ident(s):return sha256(s.encode()).hexdigest()[:24].upper()
def obj(key,isa,**values):
    k=ident(key)
    assert k not in objects
    objects[k]=dict(isa=isa,**values)
    return k

signing=obj("signing","PBXFileReference",lastKnownFileType="text.xcconfig",path="Config/Signing.xcconfig",sourceTree="<group>")
def config(name,base):
    items=[]
    for mode in ["Debug","Release"]:
        settings=base.copy()
        if name=="project":
            settings.update(SWIFT_OPTIMIZATION_LEVEL="-Onone" if mode=="Debug" else "-O",
               SWIFT_COMPILATION_MODE="incremental" if mode=="Debug" else "wholemodule",
               SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG" if mode=="Debug" else "",
               ENABLE_TESTABILITY="YES" if mode=="Debug" else "NO",GCC_OPTIMIZATION_LEVEL="0" if mode=="Debug" else "3",
               DEBUG_INFORMATION_FORMAT="dwarf" if mode=="Debug" else "dwarf-with-dsym")
        items.append(obj(name+mode,"XCBuildConfiguration",name=mode,buildSettings=settings,**({"baseConfigurationReference":signing} if name in ("DiskScope","DiskScopeTests","DiskScopeUITests") else {})))
    return obj(name+"List","XCConfigurationList",buildConfigurations=items,defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
app="DiskScope"
unit=app+"Tests"
ui=app+"UITests"
bench=app+"Bench"
targets={app:("application","app","wrapper.application"),unit:("bundle.unit-test","xctest","wrapper.cfbundle"),ui:("bundle.ui-testing","xctest","wrapper.cfbundle"),bench:("tool","","compiled.mach-o.executable")}
common="Core Scanner Index Analysis Dependencies Intelligence FileOperations Visualization".split()
extra="Views App Localization Resources".split()
folders=common+extra+[unit,ui,"Benchmarks"]
# Unit tests compile the window logic too, without the file holding the app's entry point.
entry=obj("entryException","PBXFileSystemSynchronizedBuildFileExceptionSet",membershipExceptions=["DiskScopeApp.swift"],target=ident(unit))
groups={i:obj("group"+i,"PBXFileSystemSynchronizedRootGroup",path=i,sourceTree="<group>",explicitFileTypes={},explicitFolders=[],**({"exceptions":[entry]} if i=="App" else {})) for i in folders}
main=obj("sources","PBXGroup",path="DiskScope",sourceTree="<group>",children=[groups[i] for i in common+extra])
products=[]
def product(t):return t+("."+targets[t][1] if targets[t][1] else "")
for target,(kind,extension,filetype) in targets.items():
    ref=obj("product"+target,"PBXFileReference",explicitFileType=filetype,includeInIndex=0,path=product(target),sourceTree="BUILT_PRODUCTS_DIR")
    products.append(ref)
    sourceGroups={app:common+extra,unit:common+["Views","App","Localization",unit],ui:[ui],bench:[i for i in common if i!="Visualization"]+["Benchmarks"]}[target]
    phases=[obj(target+"-"+p,"PBX"+p+"BuildPhase",buildActionMask=2147483647,files=[],runOnlyForDeploymentPostprocessing=0) for p in ["Sources","Frameworks","Resources"]]
    settings=dict(PRODUCT_NAME="$(TARGET_NAME)",PRODUCT_BUNDLE_IDENTIFIER="local.diskscope."+target,GENERATE_INFOPLIST_FILE="YES",
        CODE_SIGN_STYLE="Manual",CODE_SIGN_IDENTITY="-",ENABLE_HARDENED_RUNTIME="YES" if target==app else "NO",SKIP_INSTALL="YES" if target!=app else "NO")
    if target!=ui:
        settings["SWIFT_OBJC_BRIDGING_HEADER"]="DiskScope/Scanner/Bridge.h"
    deps=[]
    # Tests share the stable development identity, otherwise every rebuild asks for folder access again.
    if target!=bench:
        for key in ["CODE_SIGN_STYLE","CODE_SIGN_IDENTITY"]:del settings[key]
    if target==app:
        del settings["PRODUCT_BUNDLE_IDENTIFIER"]
        settings.update(INFOPLIST_FILE="Config/Info.plist",INFOPLIST_KEY_LSApplicationCategoryType="public.app-category.utilities",
            INFOPLIST_KEY_NSPrincipalClass="NSApplication",INFOPLIST_KEY_CFBundleDisplayName="DiskScope",
            INFOPLIST_KEY_NSHumanReadableCopyright="DiskScope",MARKETING_VERSION="1.0.1",CURRENT_PROJECT_VERSION="1",
            INFOPLIST_KEY_NSDesktopFolderUsageDescription="Read file metadata in folders you choose.",
            INFOPLIST_KEY_NSDocumentsFolderUsageDescription="Measure storage in Documents when selected.",
            INFOPLIST_KEY_NSDownloadsFolderUsageDescription="Measure storage in Downloads when selected.",
            INFOPLIST_KEY_NSNetworkVolumesUsageDescription="Inspect mounted volumes you select.",
            INFOPLIST_KEY_NSRemovableVolumesUsageDescription="Measure removable volumes you select.",
            ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/../Frameworks")
    if target==ui:
        settings["TEST_TARGET_NAME"]=app
        proxy=obj("proxy","PBXContainerItemProxy",containerPortal=ident("project"),proxyType=1,remoteGlobalIDString=ident(app),remoteInfo=app)
        deps.append(obj("dependency","PBXTargetDependency",target=ident(app),targetProxy=proxy))
    obj(target,"PBXNativeTarget",buildConfigurationList=config(target,settings),buildPhases=phases,buildRules=[],
        dependencies=deps,fileSystemSynchronizedGroups=[groups[i] for i in sourceGroups],name=target,productName=target,productReference=ref,productType="com.apple.product-type."+kind)
prod=obj("products","PBXGroup",name="Products",children=products,sourceTree="<group>")
root=obj("root","PBXGroup",children=[main,signing,groups[unit],groups[ui],groups["Benchmarks"],prod],sourceTree="<group>")
options=dict(MACOSX_DEPLOYMENT_TARGET="14.0",SDKROOT="macosx",SWIFT_VERSION="6.0",SWIFT_STRICT_CONCURRENCY="complete",
             GCC_C_LANGUAGE_STANDARD="gnu17",CLANG_ENABLE_MODULES="YES",CLANG_ENABLE_OBJC_ARC="YES",ENABLE_USER_SCRIPT_SANDBOXING="YES",
             SUPPORTED_PLATFORMS="macosx",LOCALIZATION_PREFERS_STRING_CATALOGS="YES",CLANG_WARN_DOCUMENTATION_COMMENTS="YES",
             GCC_WARN_UNINITIALIZED_AUTOS="YES_AGGRESSIVE",GCC_WARN_UNUSED_VARIABLE="YES",CLANG_WARN_UNREACHABLE_CODE="YES")
obj("project","PBXProject",attributes=dict(BuildIndependentTargetsInParallel="YES",LastSwiftUpdateCheck="2730",LastUpgradeCheck="2730",
    TargetAttributes={ident(app):dict(ProvisioningStyle="Automatic"),ident(ui):dict(TestTargetID=ident(app))}),buildConfigurationList=config("project",options),
    developmentRegion="en",hasScannedForEncodings=0,knownRegions=["en","zh-Hans","Base"],mainGroup=root,
    minimizedProjectReferenceProxies=1,preferredProjectObjectVersion=77,productRefGroup=prod,projectDirPath="",projectRoot="",targets=list(map(ident,targets)))
def emit(v,indent=""):
    if isinstance(v,dict):
        return "{\n"+"".join(indent+"\t"+k+" = "+emit(x,indent+"\t")+";\n" for k,x in v.items())+indent+"}"
    if isinstance(v,list):
        return "( "+", ".join(emit(x) for x in v)+" )"
    if isinstance(v,str) and v.isalnum():return v
    return dumps(v)
(project/"project.pbxproj").write_text("// !$*UTF8*$!\n"+emit(dict(archiveVersion=1,classes={},objectVersion=77,objects=objects,rootObject=ident("project")))+"\n")
def reference(t):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident(t)}" BuildableName="{product(t)}" BlueprintName="{t}" ReferencedContainer="container:DiskScope.xcodeproj"/>'
for t in targets:
    build=app if t==ui else t
    tests=[unit] if t in (app,unit) else ([ui] if t==ui else [])
    refs="".join('<TestableReference skipped="NO" parallelizable="NO">'+reference(x)+'</TestableReference>' for x in tests)
    runnable='<BuildableProductRunnable runnableDebuggingMode="0">'+reference(build)+'</BuildableProductRunnable>' if build!=unit else ""
    xml=f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2730" version="1.7">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
  <BuildActionEntries>
   <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference(build)}</BuildActionEntry>
  </BuildActionEntries>
 </BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
  <Testables>{refs}</Testables>
 </TestAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="NO">{runnable}</LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES">{runnable}</ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>'''
    (schemes/(t+".xcscheme")).write_text(xml+"\n")
