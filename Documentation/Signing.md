# 开发签名与文件访问

DiskScope 的应用目标共用 Config/Signing.xcconfig。Debug、Release 和 Archive 都使用自动签名、Apple Development 和 local.diskscope.DiskScope。Config/LocalTeam.xcconfig 固定本机团队，不含证书、账户密码或私钥。构建失去匹配身份会停止。单元测试和 UI 测试运行器使用同一身份，只有 Bundle ID 不同。基准程序为临时签名。

## 首次配置或更换开发机

1. 在 Xcode 的 Settings → Apple Accounts 中登录，选择团队。通过 Manage Certificates → ＋ → Apple Development 创建或选择有效的开发身份。已有可用身份无需重复创建。
2. 用 `security find-identity -v -p codesigning` 检查有效身份。若只有匹配项而无有效项，先检查系统时间和 WWDR G3 签发链。参考 [Apple 的中间证书说明](https://developer.apple.com/help/account/certificates/wwdr-intermediate-certificates/)。不要将证书设为始终信任。
3. 从根目录运行 `python3 Scripts/signing.py`。有多个团队时使用 `python3 Scripts/signing.py --team TEAMID` 明确选择。Xcode 工程与脚本会读取同一份本地配置。
4. 执行 `./compile.sh debug` 和 `./compile.sh release`。用 `Scripts/identity.sh .build/Xcode/Build/Products/Debug/DiskScope.app .build/Xcode/Build/Products/Release/DiskScope.app` 交叉校验。每次签名的代码哈希可以变化，应比较指定要求。参考 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)。

## 使用与授权

启动时只读取应用自己的索引并显示上次结果（Cached），不访问被扫描的位置。只有点击扫描、拖入目录或选择“验证并扫描”后才访问该位置。外接卷由用户请求列出。应用退出即停止监听。重新扫描是再次尝试被拒目录的明确操作。

从早期临时签名切换到 Apple Development 后，首次访问系统可能再次询问。系统决定是否显示授权提示。请只授予实际需要的访问权限。可在 DiskScope 设置中使用“完全磁盘访问权限设置…”打开系统设置，然后自行决定是否授予。检查普通文件夹不要求预先开启完全磁盘访问权限。

验证权限时，仅在独立临时目录中创建测试文件。首轮主动选择该目录。之后两轮使用同一 Bundle ID、团队和应用路径，改变构建号，重新编译、启动，在首页选择“验证并扫描”，观察有无重复询问和是否确实显示测试文件。不要重置 TCC。若只检查普通临时目录，不能由此推断其他受保护目录或完全磁盘访问权限状态。

## 安装与分发

`./compile.sh release && Scripts/install.sh` 把应用装到 `Dist/DiskScope.app`。要放进“应用程序”文件夹，从 `Dist/DiskScope.dmg` 拖入即可，新位置首次扫描受保护目录时系统可能再次询问。

| 签名方式 | 用途 | 本项目状态 |
| --- | --- | --- |
| Apple Development | 在自己的 Mac 上运行 | 使用中 |
| Developer ID 加公证 | 分发给其他人，通过 Gatekeeper | 没有证书，未完成 |

`spctl -a` 对当前构建返回 rejected，原因是没有公证。本机编译的应用可直接打开；从网络下载到其他 Mac 会被拦截。

更换名称不同的证书后，签名要求会改变，macOS 可能重新询问权限。
