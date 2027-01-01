# 编译与打包

需要完整 Xcode（实测 27.3）和一个 Apple Development 身份。首次配置见 [Documentation/Signing.md](Documentation/Signing.md)。不需要安装其他依赖。

```bash
./compile.sh release    # Release 编译并核验签名
./compile.sh debug      # Debug 编译并核验签名
./compile.sh tests      # 单元测试与集成测试
./compile.sh uibuild    # 只编译界面测试
./compile.sh ui         # 运行界面测试，占用屏幕，期间不要使用键盘鼠标
./compile.sh trash      # 把一个临时测试文件移入真实废纸篓
./compile.sh archive    # 生成 .xcarchive
```

## 安装与打包

```bash
./compile.sh release && Scripts/install.sh   # 安装到 Dist/DiskScope.app
Scripts/package.sh                           # 生成 Dist/DiskScope.dmg，仅供自己使用，签名含开发者身份
Scripts/release.sh                           # 生成供公开下载的 Dist/DiskScope-<版本>.dmg，不含开发者身份
```

`install.sh` 始终使用同一路径，并确认签名要求没有变化。运行前请先退出已打开的 DiskScope。

## 性能测量

```bash
Scripts/benchmark.sh 1400000          # 扫描与索引，数据在临时磁盘映像中，用后删除
APP=1 Scripts/benchmark.sh 1400000    # 另外测量真实窗口
Scripts/measure.sh 60000              # 小规模测量窗口启动、内存、目录切换
```

需要约 10 GB 可用空间。测量代码只在 Debug 条件下编译，不进入 Release。

## 修改工程

工程文件由 `python3 Scripts/project.py` 生成，改工程设置请改脚本。修改界面文案后运行 `python3 Scripts/catalog.py` 更新 String Catalog。图标由 `swift Scripts/icon.swift` 生成。
