# ADB 调试助手业务计划

## 产品目标

提供跨平台 Flutter 桌面应用，通过内置 ADB 连接 Android 设备并执行常用调试操作。用户安装应用后无需另行安装 Android SDK 或配置 ADB 路径。当前项目已有 macOS、Windows 和 Linux 工程。

## 平台范围

| 平台 | 计划覆盖 | 验证重点 |
| --- | --- | --- |
| macOS | macOS 12.0 起，Apple Silicon 和 Intel | 先在现有 Mac 验证发布包能启动内置 ADB 并识别 USB 真机，再验证 Intel 构建。 |
| Windows | 先覆盖 x64 | 验证发布包携带所需的 ADB 文件，并验证需要厂商 USB 驱动的设备。 |
| Linux | 先覆盖 x64，优先验证 Ubuntu | 验证普通用户能通过内置 ADB 识别 USB 设备，并确认需要哪些 `udev` 规则。 |

各平台随安装包提供对应架构的 ADB 及其运行依赖，应用直接调用随包提供的可执行文件。选定分发产物前核对 ADB 及随包依赖的许可证和再分发条件。 [Android Platform-Tools](https://developer.android.com/tools/releases/platform-tools) · [Android SDK 许可协议](https://developer.android.com/studio/terms)

## 首版业务

- 通过 USB 发现设备，显示已连接、待授权和离线状态。
- 支持通过已有的 ADB TCP 地址连接 Android 设备。用户输入 IP 或 `IP:端口`，省略端口时默认使用 `5555`，由应用内置的 ADB 发起连接。目标设备需已提供可访问的 ADB 地址。
- 首版暂不实现无线配对或批量操作。

### 界面布局

- 左侧是设备列表，显示设备名称、连接方式和连接状态，一次只能选中一台设备。没有设备时显示 USB 连接提示，待授权时提示在手机上确认。
- 在设备列表标题旁提供「添加远程设备」。输入已有 ADB 地址后点击「连接」，连接成功后设备进入同一列表；连接失败时在输入处显示错误并保留地址供修改或重试。
- 记住最近成功连接的远程地址，供下次直接选择。应用启动后，由用户手动发起远程连接。远程设备行提供「断开连接」。
- 右侧是当前设备的工作区。顶部显示设备名称、连接状态和「投屏」按钮，下方显示型号、Android 版本和序列号。选中已连接设备后可投屏。
- 右侧工作区用标签页组织「概览」「应用」「日志」「文件」等功能。首版仅展示设备概览，有第二个功能页后再显示标签栏。设备级常用操作放在工作区顶部。
- 设备选择和标签选择独立。切换设备时保留当前标签并加载所选设备的内容。切换标签时保留当前选中的设备。

### scrcpy 投屏

- 从设备列表选中已连接的设备，在右侧点击「投屏」，打开 scrcpy 独立窗口。scrcpy 使用应用内置的 ADB，并按启动时选中的设备序列号指定目标。
- 支持逐台开启投屏，多个 scrcpy 独立窗口可以同时运行。切换选中设备只改变工作区和下一次操作的目标，已打开的窗口继续显示各自设备的画面。
- 同一台设备只开一个投屏窗口。窗口正在运行时再次点击「投屏」，提示「正在投屏」。
- 设备掉线时更新列表中的连接状态。如果该设备正在投屏，提示「投屏已结束」。退出应用时结束由它启动的投屏窗口。
- 官方提供 macOS Apple Silicon 和 Intel、Windows x64、Linux x64 的发行包。打包时按架构选取对应产物，并验证发布包在干净环境下的运行及 USB、远程 ADB 投屏。 [macOS](https://github.com/Genymobile/scrcpy/blob/master/doc/macos.md) · [Windows](https://github.com/Genymobile/scrcpy/blob/master/doc/windows.md) · [Linux](https://github.com/Genymobile/scrcpy/blob/master/doc/linux.md)

## 首版技术方案

### 技术框架与依赖

| 层次 | 首版选型 | 用途 |
| --- | --- | --- |
| 桌面界面 | Flutter Desktop、Dart、Material 3 | macOS、Windows 和 Linux 共用设备列表、右侧工作区和连接弹窗。 |
| 工作区标签 | Flutter `TabBar`、`TabBarView`、`DefaultTabController` | 切换右侧功能页。标签控制器管理当前标签，Riverpod 管理设备选择。 |
| 架构和状态 | MVVM、Riverpod（`flutter_riverpod`） | ViewModel 通过 Riverpod 提供设备列表、当前选中设备和各设备的投屏状态。界面订阅所需状态并调用 ViewModel 的操作。 |
| 本地偏好 | `shared_preferences` 的 `SharedPreferencesAsync` | 保存最近成功连接的远程地址。 |
| 进程和生命周期 | Dart `dart:io` 的 `Process.start`、Flutter `AppLifecycleListener` | 直接启动内置工具，读取输出并监听退出。应用正常退出时触发投屏进程清理。 |
| 原生构建 | macOS 使用 Xcode，Windows 和 Linux 使用现有 CMake 配置 | 将对应架构的工具和运行依赖装入发布包。 |

应用入口组装应用级的设备仓库与投屏管理器，通过 Riverpod 将服务注入 ViewModel。ADB 的连接与设备刷新由设备仓库管理，scrcpy 子进程由投屏管理器负责启动、跟踪和清理。页面销毁、切换设备或界面 Provider 自动释放时，服务层继续管理已有连接和投屏进程。应用退出时由服务层按下文约定清理投屏进程。

### ADB 和 scrcpy 打包

- 按平台和架构固定 ADB 37.0.4、scrcpy 5.1 及产物校验值。发布包包含可执行文件、运行依赖、许可证和与 scrcpy 客户端同版本的 `scrcpy-server`。固定版本、来源和校验值由 `tool/bundle_tools.dart` 管理，第三方声明和对应来源记录在 `tool/licenses`。正式对外分发前完成静态链接依赖及 Android SDK 再分发条件的核对。
- Windows 和 Linux 通过现有 CMake 安装规则将工具放入发布包。macOS 通过 Xcode 将可执行工具放入 `.app` 的 `Contents/Helpers` 并签名，服务端、图标和许可证放入 `Contents/Resources`。首版按照内部直接分发设计，关闭 App Sandbox 以支持本地 ADB 服务、USB 设备和外部投屏进程。因 Xcode 27 与当前 Flutter 的 `lipo` 多架构校验存在兼容问题，Release 按 Mac 主机原生 ARM64 或 x86_64 构建，发布包仍需分别在相关系统上验收。
- 应用从安装目录解析工具的绝对路径并直接启动进程。启动 scrcpy 时设置 `ADB` 和 `SCRCPY_SERVER_PATH`，指向同一套内置 ADB 和配套的服务端文件。 [scrcpy 运行参数](https://github.com/Genymobile/scrcpy/blob/master/app/scrcpy.1)

### 设备状态管理

- 设备仓库约每 2 秒执行一次 `adb devices -l`，上一次完成后再发起下一次。远程连接或断开后立即请求刷新，已有查询在执行时合并刷新请求。成功取得的列表按 ADB 序列号更新设备状态。查询失败时保留上次状态并标记状态暂不可用，防止误判设备掉线。
- 首版复用本机默认 ADB 服务，USB 和远程设备使用同一份列表。远程连接或断开都指定目标地址，设备列表确认连接成功后才开放投屏并保存最近地址。应用退出时不关闭 ADB 服务。
- ViewModel 按序列号维护单选状态。刷新设备列表时保留仍在列表中的选择。投屏发起时记录目标序列号，后续切换设备不会改变已发起任务的目标。 [ADB 设备列表接口](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/services.md)

### 投屏进程管理

- 按设备序列号登记应用启动的 scrcpy 进程。先登记「启动中」，再用 `--serial` 启动进程，阻止同一设备在启动或投屏期间开出第二个窗口。不同设备可以同时启动。 [scrcpy 设备选择](https://github.com/Genymobile/scrcpy/blob/master/doc/connection.md)
- 持续读取进程输出并监听退出。启动失败或窗口关闭后清除对应登记，允许重新投屏。确认设备掉线后，只结束该设备的投屏并提示用户。正常关窗清除投屏状态。
- 应用退出时停止接收新的投屏请求，等待已发起的启动操作完成或取消，关闭并等待本应用启动的 scrcpy 进程退出。超过等待时间时，只强制终止仍在运行的对应子进程。

## 第二版业务：应用管理

第二版在现有设备工作区新增「应用管理」标签页，支持查看已安装应用、安装 APK、启动应用、停止应用、卸载应用和清除应用数据。

### 界面与交互

- 左侧沿用设备列表，右侧顶部保留当前设备信息和「投屏」按钮，下方显示「概览」「应用管理」标签页。切换设备时保留当前标签，加载新选中设备的数据。
- 应用管理页面显示搜索框、应用类型筛选、刷新和「安装 APK」入口。默认显示用户应用，支持切换系统应用和全部应用，并按包名搜索。
- 应用列表展示包名、版本号与类型。每行提供「启动」「停止」及更多操作菜单，菜单内包含「卸载」「清除数据」。卸载和清除数据前弹窗确认，显示目标设备和应用包名。
- 点击「安装 APK」打开本机文件选择器，选择一个 `.apk` 文件，显示安装中、成功或具体失败原因。安装及卸载后刷新对应设备的应用列表。
- 各设备的任务独立管理。切换设备或标签页时，已经发起的应用操作继续执行，进度和结果归属发起时的设备。
- 第二版优先展示包名、版本和应用类型，并支持单 APK 安装。应用名称、图标及拆分 APK 安装留待后续完善。

### 技术方案

沿用 Flutter、Material 3、MVVM 和 Riverpod。右侧工作区启用首版预留的 `TabBar`、`TabBarView` 和 `DefaultTabController`。APK 文件选择新增跨平台 `file_selector` 依赖。 [file_selector](https://pub.dev/packages/file_selector)

| 模块 | 职责 |
| --- | --- |
| `AppManagementPage` | 展示和筛选应用列表，发起应用管理操作。 |
| `AppManagementViewModel` | 根据设备序列号维护应用列表及界面状态，通过 Riverpod 提供给界面。 |
| `AppRepository` | 查询应用列表、版本详情和应用类型，刷新对应设备的数据。 |
| `AppTaskManager` | 管理 APK 安装、启动、停止、卸载和清除数据任务，记录执行状态及结果。 |
| `AdbService` | 扩展现有内置 ADB 命令执行能力，提供应用管理所需的命令接口。 |

### ADB 命令与任务管理

所有命令使用内置 ADB，明确指定目标设备序列号。应用管理以设备当前 Android 用户为操作范围，任务发起时记录目标设备和用户 ID。

| 功能 | 命令 |
| --- | --- |
| 查询当前用户 | `adb -s <serial> shell am get-current-user` |
| 查看已安装应用 | `adb -s <serial> shell pm list packages --user <userId> --show-versioncode` |
| 区分应用类型 | `adb -s <serial> shell pm list packages -3 --user <userId>` 和 `adb -s <serial> shell pm list packages -s --user <userId>` |
| 查看版本详情 | `adb -s <serial> shell dumpsys package <package>` |
| 安装或覆盖安装 | `adb -s <serial> install -r --user <userId> <apkPath>` |
| 启动应用 | 先解析目标用户的 Launcher Activity，再执行 `adb -s <serial> shell am start --user <userId> -n <component>`。无可启动入口时提示用户。 |
| 停止应用 | `adb -s <serial> shell am force-stop --user <userId> <package>` |
| 卸载应用 | `adb -s <serial> shell pm uninstall --user <userId> <package>` |
| 清除应用数据 | `adb -s <serial> shell pm clear --user <userId> <package>` |

命令参考 [Android ADB 官方说明](https://developer.android.com/tools/adb)。

- 应用任务的生命周期由应用级服务层管理。Riverpod 页面状态随设备切换，已有任务保持原目标。
- 同一设备的应用修改操作串行执行，不同设备的任务可以并行。APK 安装设置独立于常规 ADB 查询的超时，持续读取进程输出并根据退出码及命令结果展示错误。
- 设备连接状态不可用时禁用新的应用操作，设备掉线后更新对应任务的执行结果。安装和卸载成功后自动刷新目标设备的应用列表。

### 第二版手动验收

- 查看已安装应用，验证包名搜索、用户应用与系统应用筛选、版本显示和手动刷新。
- 选择合法 APK 完成安装和覆盖安装，确认列表刷新。验证本机路径含空格、远程连接、大 APK 和安装失败提示。
- 启动有 Launcher Activity 的应用，验证无启动入口的提示。验证停止应用后目标用户的应用进程退出，应用仍可重新启动。验证卸载和清除数据的确认、成功、失败及取消行为。
- 同时连接两台设备，在其中一台安装 APK 后切换到另一台设备或「概览」标签页，确认原任务继续、结果归属正确。验证不同设备任务并行、同一设备任务串行，以及任务中断开设备的行为。

### 第二版实施验证

- 应用管理页面和服务层已实现，Flutter 静态分析通过，macOS Release 构建成功。设备上的功能操作由用户手动验收，Windows 和 Linux 应用构建仍需在对应平台验证。

## 后续候选功能

- 设备操作候选包括截图、录屏和文件传输。
- 调试与监控候选包括实时 `logcat`、日志筛选与导出，以及电量、CPU、内存和帧率监控。

## 手动验收

- 先在 macOS 验证签名发布包，再分别在 Windows 和 Linux 验收。每个平台使用 ADB 和 scrcpy 都未预装的环境安装发布包，验证内置工具能启动、USB 和远程设备都能投屏。另在 Android Studio 已启动 ADB 服务的环境验证共用服务的行为。
- 验证无设备、待授权、离线和多设备场景。确认命令作用于选中的设备，界面能显示成功结果或具体失败原因。
- 连接两台 USB 设备，分别选中并点击「投屏」。确认右侧工作区随单选设备切换，两个 scrcpy 独立窗口同时显示各自设备的画面，切换选中设备后两个窗口继续运行。
- 输入可访问的 ADB 地址，确认远程设备出现在列表中并可选中投屏。验证省略端口时使用 5555，指定端口时使用指定值。输入无效或不可达的地址，确认界面提示错误并允许修改重试。
- 同时连接一台 USB 设备和一台远程设备，分别开启投屏。断开其中一台，确认该设备的连接状态更新并提示投屏结束，另一台继续投屏。
- 连续点击同一设备的「投屏」，确认只打开一个窗口。手动关闭窗口后可重新投屏。退出应用时，确认由应用启动的所有投屏窗口都已关闭。

## 首次实施验证

- 本机 Apple Silicon 上静态分析无问题，macOS Release 构建、应用及内置工具本地签名校验通过。应用实际启动并识别 Android 11 模拟器，使用发布包内置的 ADB 读取了设备信息，内置 scrcpy 成功渲染了该模拟器的画面。
- 已验证 Windows x64 和 Linux x64 官方发行包的下载、校验、解包及依赖和许可证打包。仍需在对应系统完成应用构建及实际运行验收。
- 待使用实际 USB 与远程设备完成连接、授权、并行投屏、掉线和退出清理验收，同时验证 Intel Mac、macOS 12.0 和未安装 ADB 的干净环境。对外分发前还需完成正式签名、公证及第三方许可证核对。
