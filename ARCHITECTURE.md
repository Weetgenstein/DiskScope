# 架构

扫描、索引和分析不依赖界面，可以单独编译和测试。基准程序只使用这些模块。

| SPEC 模块 | 位置 | 职责 |
| --- | --- | --- |
| FileSystemEngine | `Scanner/Directory.c`、`Scanner/Scanner.swift` | 批量读取目录元数据，有界并发，取消与暂停 |
| StorageIndex | `Index/StorageIndex.swift`、`Index/Events.swift` | 当前索引（SQLite），FSEvents 监听 |
| StorageAnalyzer | `Core/Tree.swift` | 文件树、容量汇总、硬链接去重、选区合计 |
| ApplicationAnalyzer | `Analysis/Applications.swift`、`InstalledApps.swift` | 应用归属与证据 |
| OrphanAnalyzer | `Analysis/Leftovers.swift` | 卸载残留与失效引用 |
| DuplicateAnalyzer | `Analysis/Duplicates.swift` | 重复文件 |
| DependencyAnalyzer | `Dependencies/` | Mach-O、软链接、Homebrew、Conda、Python、Node |
| FileIntelligence | `Intelligence/` | 本地规则解释，可选 AI 接口 |
| Visualization | `Visualization/` | Squarified Treemap、Sunburst |
| FileOperations | `FileOperations/Trash.swift` | 移至废纸篓前的核对 |
| UserInterface | `App/`、`Views/` | 窗口状态与界面 |
| Tests | `DiskScopeTests/`、`DiskScopeUITests/`、`Benchmarks/` | 测试与基准 |

## 扫描

1. 合并线程独占文件树，把待读目录交给固定数量的读取线程（核心数的两倍）。完成的目录最多积压 256 个，超出后读取线程等待。
2. 每个目录用 `getattrlistbulk` 一次取得名称、类型、大小、日期、inode 和标志，不打开普通文件。文件系统不支持时改用 `readdir` 加 `fstatat`。
3. 打开目录时禁止跟随软链接，并核对 inode 与卷标识。不一致时重新取得身份，因此 firmlink（如 `/Users`）能正确进入，被替换的目录不会误读。
4. 不跨越其他挂载卷。`/System/Volumes/Data` 的内容已通过 firmlink 计入 `/`，不重复扫描。直接扫描它时，路径的两种名称由 `Core/DataVolume.swift` 统一换算。
5. 进程启动时关闭云端文件的自动下载，并跳过带占位标志的项目。

首次扫描期间界面只显示文件数和用时，完成后一次发布结果。中途停止时显示已读到的上层内容并标为不完整。已有结果重新扫描时，旧结果留在屏幕上，完成后整体替换。

## 文件树与容量

每个项目占 96 字节，放在一个连续数组里，用 32 位编号连接父节点、首个子节点和下一个兄弟。不保存完整路径。

- 逻辑容量：文件长度之和。
- 分配容量：文件系统实际分配的空间，是默认排序依据。
- 可释放容量：只给出区间上限。有其他硬链接、克隆或快照时不承诺精确值。

同一 inode 在一个子树中只计一次，多出的部分在共同祖先处扣除。

## 索引与更新

索引每个目录一行，保存其直接子项。更新只重写读过的目录。索引不含历史记录，可随时重建。

启动时只读取应用自己的索引并标为 Cached，不访问被扫描的位置。用户点击“验证并扫描”后才读取磁盘，并开始接收 FSEvents。收到变化只做记录并提示，用户点击“更新”后才读取有变化的目录，超过 2 万个目录或事件丢失时完整扫描。系统事件编号早于上次读取的变化不再提示。根目录身份不符时不采用新结果。

`App/Locations.swift` 在内存中保留本次打开期间完成的扫描，并继续记录它们的变化。点开位置时先查找包含它的结果。较大的扫描完成后，被它包含的结果会释放。

状态含义：Cached 为上次结果，Scanning 为扫描中，Verified 为已核对，Incomplete 为有未读部分，Permission Denied 为根目录被拒。

## 分析

所有分析由用户启动，在后台线程运行，可以暂停或停止。结果按路径保存。重新扫描后先按路径重新定位，找不到时提示，不会选中别的文件。

## 并发

使用 Swift 6 完整并发检查。界面状态在主线程，文件树是值类型，可安全交给后台任务。取消与暂停由 `Control` 统一处理。
