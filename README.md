# AppMaskJailed (TrollFools 免越狱注入版)

无需越狱框架（无 Theos / Substrate / ElleKit / RootHide 依赖），使用原生 `clang` 编译的独立 `arm64` 动态库，可直接通过 **TrollFools** 原地注入目标 App（如 QQ），不开启多巴胺白名单即可独立运行。

## 核心特性
- **全局手势呼出配置面板**：在目标 App 任意页面**三指双击**屏幕即可弹出原生设置页面，随时切换机型、系统与网络伪装，无需写死参数。
- **沙盒内独立持久化**：配置保存在目标 App 自身的 `Library/Application Support/AppMask/config.plist` 中，不访问隐根目录。
- **iOS 15–17+ 安全 Hook**：
  - C 层使用适配 iOS 17 的加固版 `fishhook`（自动跳过 dyld shared cache 与自身镜像，页对齐 `vm_protect` 保护），拦截 `sysctlbyname`、`sysctl`、`uname`、`SCNetworkReachabilityGetFlags`、`CNCopySupportedInterfaces`、`CNCopyCurrentNetworkInfo`、`nw_path_uses_interface_type`。
  - Objective-C 层使用原生 Runtime Swizzling 拦截 `UIDevice`、`NSProcessInfo`、`CTTelephonyNetworkInfo`。
- **防闪退预设**：内置「仅改机型（不改系统防闪退）」与「全套伪装」多组预设，并实时展示本机真实硬件与网络信息。

## 构建 `.dylib`

### 方式 A：GitHub Actions 云端编译（无需本地环境，约 15 秒完成）
1. 在 GitHub 新建仓库，上传除 `.github` 外的所有文件（`src/`、`build.sh`、`README.md`）。
2. 在网页端新建 `.github/workflows/build.yml` 并粘贴工作流内容，提交后自动构建。
3. 在 **Actions** → 本次运行记录底部的 **Artifacts** 下载 `AppMaskJailed-dylib`，解压即得 `AppMaskJailed.dylib`。

### 方式 B：本地 macOS 编译
```bash
chmod +x build.sh
./build.sh
```
产物位于 `build/AppMaskJailed.dylib`。

## 使用 TrollFools 注入
1. 将 `AppMaskJailed.dylib` 传到 iPhone。
2. 打开 **TrollFools**，选择目标 App（例如 QQ），点击 **注入（Inject）**，选中 `AppMaskJailed.dylib`。
3. 打开目标 App，在任意界面**三指双击屏幕**呼出配置面板。
4. 选择预设（QQ 推荐先选「仅改机型」预设）与网络模式（5G / 4G / Wi-Fi），点击「保存并退出应用」，再手动重新打开 App 即可生效。
