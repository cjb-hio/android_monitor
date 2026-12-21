# android_monitor

安卓调试助手。通过内置 ADB 管理 USB 与远程 Android 设备，使用 scrcpy 独立窗口投屏。

## 开发和构建

需要安装 Flutter Desktop 及目标平台的构建工具。支持 macOS（Apple Silicon、Intel，最低 12.0）、Windows x64 和 Linux x64。

```sh
flutter pub get
flutter run -d macos
flutter build macos --release
```

Windows 和 Linux 在对应系统上运行 `flutter run -d windows` 或 `flutter run -d linux`，发布包使用 `flutter build windows` 或 `flutter build linux` 构建。macOS Release 默认生成当前主机架构的应用。

首次构建会下载并校验 scrcpy 5.1 官方对应平台发行包（包含 ADB 37.0.4），随后将工具及许可证装入发布目录。下载缓存保存在 `.dart_tool/android-tools`，使用系统 `tar` 解包。需要代理时，在构建进程的环境中配置 `HTTPS_PROXY` 和 `HTTP_PROXY`，例如 `http://127.0.0.1:7897`。

## 使用

- USB 设备开启 USB 调试并授权后，自动出现在设备列表中。设备状态随 ADB 列表刷新，已消失的设备条目自动移除。
- 远程设备使用已有的 ADB IP 或 `IP:端口` 地址添加，省略端口时默认使用 `5555`。
- 选择已连接设备后点击「投屏」，打开该设备的 scrcpy 独立窗口。可逐个启动不同设备的投屏。
- 打开「应用管理」标签页，按包名和应用类型查看应用，选择 APK 安装，或对已有应用执行启动、停止、卸载和清除数据。任务状态按设备显示。
- 打开「日志」标签页并开始采集，按应用和关键字筛选实时日志。按 Ctrl+F（macOS 也支持 Command+F）可在当前日志中查找和定位普通文本，日志自动换行。支持直接选择复制或三击选中整条日志，复制内容按字段加入空格、记录末尾换行。每台设备独立缓存最多 20,000 条记录，并按文本总量淘汰过旧日志，支持清空本地缓存和导出 `.log` 文件。
- 打开「文件管理」标签页，浏览设备目录，上传或下载单个文件，新建目录、重命名及删除普通文件或空目录。传输支持进度展示和取消，任务状态按设备显示。
- 打开「自定义命令」标签页执行 ADB 命令，或从顶部「ADB 命令」进入独立工作台。支持全局命令、显式设备选择、常用模板、实时输出、发送输入、取消及文本结果导出。
- 命令模板列表底部支持导入和导出全部模板，单个模板的操作菜单支持独立导出。模板文件为 JSON 格式，导入时合并模板、跳过重复内容，并保留 ID 冲突的两个版本。
- Windows USB 驱动及 Linux USB 设备权限由系统提供，必要时按系统要求配置。

[业务计划](docs/adb-business-plan.md) · [内置工具来源和许可证](tool/licenses/README.md)
