# SpotHere

**iOS 全局模拟定位工具 · 一次设定，全机跟随**

SpotHere 是一款面向 iPhone / iPad 的全局虚拟定位工具，通过 TrollStore 授予的系统级定位模拟权限，将指定位置提供给系统定位服务，使微信、地图及其他依赖系统定位的 App 统一显示该位置。支持从各地图 App 的分享面板一键跳转，无需复制链接，也无需手动选择坐标系。

*SpotHere is an iOS global location simulation tool for iOS 15.0–17.3.1, installable via TrollStore or TrollStore Lite in Dopamine rootless / Dopamine RootHide.*

---

## 下载安装

- **安装包**：[前往 Releases 下载最新 SpotHere-TrollStore.ipa](https://github.com/Ruizi8/SpotHere/releases/latest)
- **安装方式**：下载 `.ipa` 后，用 **TrollStore** 直接安装；iOS 17.0.1 – 17.3.1 设备可用 **Dopamine rootless（无根）/ Dopamine RootHide（隐根）/ Relaxin RootHide（隐根）** 越狱内的 **TrollStore Lite** 安装。核心能力来自安装时保留的定位模拟权限，与越狱采用「无根」还是「隐根」无关；不要用其他签名工具重签，否则定位模拟权限会失效
- **支持系统**：iOS / iPadOS **15.0 – 17.3.1**（TrollStore 覆盖 iOS 15.0 – 17.0；iOS 17.0.1 – 17.3.1 需配合上述越狱环境中的 TrollStore Lite）
- **支持架构**：`arm64`（兼容 A12 及以上的 arm64e 设备）
- **系统限制**：iOS 17.4 及以上系统改变了定位模拟机制，本工具不适用

---

## 功能亮点

| 功能 | 说明 |
|---|---|
| **整机级模拟** | 一次设定，微信发位置 / 共享位置、地图及所有依赖系统定位的 App 同步跟随 |
| **分享面板一键跳转** | 在高德 / 百度 / 微信 / Apple 地图分享面板选择「SpotHere 到此位置」，自动识别并直接跳转，无需复制链接 |
| **坐标系自动换算** | 自动识别各地图来源坐标系并完成纠偏，避免位置偏移 |
| **内置瓦片地图选点** | 打开即显示当前实际位置，可拖动、缩放、点选目标，画面简洁 |
| **状态一目了然** | 未模拟时蓝色按钮，模拟中红色按钮，当前状态一眼可辨 |
| **一键切换** | 未模拟时右侧「刷新当前位置」刷新实际 GPS；模拟中变为「关闭位置模拟」，点击结束模拟并回到实际位置 |
| **纯净无附加** | 无授权码、无广告、无第三方统计，不上传设备标识或个人隐私 |
| **17.0–17.3.1 专属适配** | 该区间电脑端定位注入已失效、本地隧道尚未引入，本机直通系统模拟权限是唯一可行的整机方案 |

---

## 实现原理（公开说明）

实现思路与完整源码均在本仓库公开，便于用户与安全研究者核验本工具的工作方式：

1. **系统级定位模拟，而非 Hook 第三方 App**
   SpotHere 使用 TrollStore 注入的 `com.apple.locationd.simulation` 权限，通过 iOS 系统自带的定位模拟机制向 `locationd` 提供模拟坐标。它**不修改系统分区、不注入微信或地图等任何第三方 App 进程、不安装越狱动态库**，因此对系统文件和其他 App 没有写入行为。

2. **主 App + 分享扩展的分工**
   - 主 App 负责地图选点、坐标换算、发起与停止模拟、显示当前状态。
   - 分享扩展（「SpotHere 到此位置」）读取用户主动分享的地图链接或位置卡片，解析出坐标后由扩展自身向系统提交模拟，再通过 App Group 与 Darwin 通知同步给主 App 界面显示；需要检索纯文字地址时才转交主 App 处理。
   - 两个组件都仅持有完成上述功能所必需的最少权限。

3. **坐标系纠偏**
   不同地图服务使用不同坐标体系（WGS-84 / GCJ-02 / BD-09）。SpotHere 在本地完成数学换算；除用户主动触发的地图检索与分享链接解析外，不会向外部服务器上传位置坐标。

4. **地图显示**
   内置轻量瓦片地图，仅在用户打开 App 或拖动、缩放地图时向公开地图瓦片服务请求地图图片；地图画面不依赖系统地图框架，也不上传用户位置。搜索联想与地址检索使用 iOS 系统 MapKit 服务（中文 POI 数据由苹果地图提供），不集成第三方地图 SDK。

5. **真实 / 模拟状态判断**
   使用 iOS 15+ 公开 API `CLLocation.sourceInformation.isSimulatedBySoftware` 判断系统当前定位来源，保证界面状态与实际生效状态一致；停止模拟后由系统重新提供真实 GPS。

---

## 源码说明

本仓库公开 SpotHere 的完整实现源码，包含定位桥接、内置瓦片地图、坐标系纠偏、分享扩展与云端编译配置，可用于自行编译、安全审阅或二次开发。

| 目录 / 文件 | 说明 |
|---|---|
| `Sources/VLLocationBridge.h/.m` | 运行时调用 `CLSimulationManager` 注入系统定位，并校验 `com.apple.locationd.simulation` 权限 |
| `Sources/VLTileMapView.h/.m` | 高德原生瓦片地图（拖动、捏合缩放、中心红钉） |
| `Sources/VLCoordinate.h/.m` | WGS-84 / GCJ-02 / BD-09 坐标互转 |
| `Sources/VLMapViewController.h/.m` | 主界面、搜索、真实位置刷新与模拟开关 |
| `Action/VLActionViewController.h/.m` | 分享扩展「SpotHere 到此位置」 |
| `Config/*.entitlements` | TrollStore 私有权限声明示例 |
| `.github/workflows/build-ipa.yml` | GitHub Actions 云端编译、ldid 签名与打包 IPA |

编译方式：安装 XcodeGen 与 ldid 后执行 `xcodegen generate` 与 `xcodebuild`，再用 `ldid -SConfig/SpotHere.entitlements` 注入权限；或直接使用仓库 Actions 的 `Build TrollStore IPA` 工作流一键出包。安装包需用 TrollStore / TrollStore Lite 安装以保留私有权限。

---

## 为什么 iOS 17.0 – 17.3.1 适合用 SpotHere

iOS 17.0 – 17.3.1 是一段特殊的系统空窗期：

- **旧方式已失效**：从 iOS 17.0 起，系统移除了旧版电脑端定位注入所依赖的服务，传统桌面虚拟定位工具在这一区间普遍无法使用；
- **新方式尚未提供**：17.4 才引入新的本机隧道机制，17.0 – 17.3.1 还不具备该能力；
- **本机直通是唯一可行路径**：这一区间要在手机上实现整机级模拟，只能依靠系统级定位模拟权限直接向 `locationd` 提供坐标。

SpotHere 正是面向这一机制设计：iOS 15.0 – 17.0 可直接用 TrollStore 安装，iOS 17.0.1 – 17.3.1 配合 Dopamine rootless（无根）/ Dopamine RootHide（隐根）或 Relaxin RootHide（隐根）越狱内的 TrollStore Lite 安装即可生效，**无需连接电脑、无需配对文件、无需挂载开发者镜像，也不注入微信或地图等第三方 App 进程**。

---

## 权限与隐私清单

**申请的系统权限**

| 权限 | 用途 |
|---|---|
| `com.apple.locationd.simulation`（Entitlement） | 系统级定位模拟能力，由 TrollStore / TrollStore Lite 注入，仅本 App 与其分享扩展持有 |
| `com.apple.locationd.effective_bundle`（Entitlement） | 使系统定位服务以本 App 作为定位模拟的生效来源 |
| `platform-application`（Entitlement） | 平台应用标识，配合上述系统级定位模拟权限 |
| `com.apple.private.security.container-required = false`（Entitlement） | 解除容器强制约束，配合主 App 与分享扩展之间的跨进程通信 |
| `com.apple.security.application-groups`（Entitlement） | 主 App 与分享扩展之间传递待处理的分享坐标 |
| 定位使用授权（When In Use） | 打开时显示当前实际位置、停止模拟后恢复真实位置 |
| 网络访问 | 加载地图瓦片、解析用户主动分享的地图短链与地址文字 |

> 主 App 与分享扩展持有完全相同的上述 5 项 entitlements；`Info.plist` 中可核对权限用途与 URL Scheme，entitlements 则保存在二进制签名信息中，可用签名查看工具逐项核对。

**明确不具备的行为**

- 无授权码 / 激活服务器，无账号体系，无联网校验，定位模拟核心功能不依赖服务器
- 无第三方 SDK、无广告组件、无统计埋点、无崩溃上报
- 不读取通讯录、短信、照片、通话记录、设备标识或账号信息
- 不后台常驻、不自启动、不修改系统文件
- 剪贴板内容仅在用户主动点击「从剪贴板」按钮时读取一次，不监听剪贴板变化

**联网范围**：仅以下公开地图服务与用户主动触发的请求，除此之外不与任何服务器通信：

| 用途 | 目标域名 | 触发时机 |
|---|---|---|
| 地图瓦片 | `wprd0*.is.autonavi.com`（高德） | 打开 App、拖动或缩放地图时 |
| 搜索联想 | iOS 系统 MapKit 服务（苹果地图）、`map.baidu.com`（百度热词联想） | 仅在搜索栏输入文字时，发送输入的关键词 |
| 地点 / 地址识别 | iOS 系统 MapKit 服务、`www.amap.com`（高德）、`map.baidu.com`（百度）、`photon.komoot.io`（Photon 公开地理编码） | 仅当用户点「识别」或粘贴分享链接时，发送输入的关键词或链接 |
| 分享短链解析 | 用户主动粘贴或分享的地图链接跳转目标 | 跟随重定向读取坐标参数 |

以上请求不携带设备标识、账号信息或通讯录等隐私数据；不支持、也不启用任何授权服务器、统计或崩溃上报服务。

---

## 如何自行核验安全性

任何用户或 AI 助手都可以直接审阅本仓库源码，或下载 Releases 中的 `.ipa` 做静态检查：

- 解压 `.ipa`，查看 `Payload/SpotHere.app/Info.plist` 与 `PlugIns/VLAction.appex/Info.plist`，可核对权限与 URL Scheme 声明
- 检查主程序与分享扩展签名信息中的 entitlements，仅包含上表列出的项目
- 检查动态库依赖：不依赖任何第三方 `.dylib` 或框架
- 检查二进制中的网络请求域名：除上表列出的公开地图服务与用户主动打开的分享链接外，无授权 / 上报 / 统计域名

---

## 使用方法

### 方式 1：分享面板一键跳转（推荐）

在高德 / 百度 / 微信 / Apple 地图中选好地点 → 点「分享」→ 选择「**SpotHere 到此位置**」。会自动识别位置、换算坐标并直接生效，无需复制链接，也无需切回主 App。

若分享页未出现该选项，可在分享面板底部点「编辑操作」启用。

### 方式 2：链接或地址识别

复制地图 App 的位置分享链接，或直接输入具体地址文字（如「福建省福州市鼓楼区三坊七巷」），粘贴到 SpotHere 顶部输入框后点「识别」，即可自动定位并生效。

### 方式 3：地图直接点选

打开 App 时地图自动居中到当前真实位置。点地图任意位置选定目标，确认后点「开始虚拟定位」。

### 刷新位置与关闭模拟

未开启模拟时，右侧「刷新当前位置」会重新获取并居中到当前实际 GPS 位置；开启模拟后，该按钮自动变为「关闭位置模拟」，点击结束模拟并回到实际位置。若系统定位服务尚未切回，可再点「刷新当前位置」重试。

---

## 免责声明

SpotHere 仅限个人设备测试、隐私保护与开发调试使用。请勿用于伪造考勤、欺诈或违反第三方服务条款的场景。系统级模拟定位会留下可被检测的系统标记，部分 App 可能据此识别；使用后果由使用者自行承担。本工具不索取 root 权限、不刷写系统分区，正常使用不会对设备硬件或系统稳定性造成损害；请仅从本仓库 Releases 获取安装包，避免使用第三方修改版；官方 Bundle ID 为 `com.ruizi8.spothere`，安装前可在 TrollStore 中核对。
