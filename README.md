# AppMask v1.1.0 (RootHide)

适用于 **iOS 15–17+ / Dopamine-roothide** 的分应用机型与网络伪装工具：
- **`AppMaskTweak` (`AppMask.dylib`)**：仅对配置中启用的目标 App 生效，C 层与 Objective-C 层联动伪装，自动跳过所有 `com.apple.*` 系统进程及管理 App 自身。
- **`AppMaskApp` (`AppMaskApp.app`)**：桌面独立管理 App，支持查看当前设备真实参数、搜索/筛选已安装 App、一键套用预设（含“仅改机型/不改系统防闪退”和“完整机型+系统”两类预设）、切换蜂窝/Wi-Fi 伪装并终止目标 App 进程。

## v1.1.0 针对 RootHide 实机落地的改进
1. **补齐实机必需的 Entitlements**：新增 `com.apple.private.coreservices.canmaplsdatabase`、`com.apple.private.mobileinstall.allowedSPI`（确保 iOS 17 下完整读取已安装 App 列表）、`com.apple.multitasking.termination`（确保一键结束目标 App 进程生效）及 `com.apple.security.exception.files.absolute-path.read-write`。
2. **修正 `control` 依赖字段**：改为 `Depends: firmware (>= 15.0)`，避免部分 RootHide / ElleKit 环境下因 `mobilesubstrate` 依赖名不一致导致 Sileo 报错。
3. **预设目录权限与真实参数展示**：`postinst` 自动确保隐根目录 `Preferences` 归属 `mobile:mobile`，App 首页顶部直接展示当前真实 `hw.machine`、`iOS` 版本与当前网络状态。

## 打包为 `.deb`

### 方式 A：GitHub Actions 云端编译（免本地环境）
1. 在 GitHub 新建一个仓库（建议 Private），将解压后的全部文件上传到仓库根目录（包含 `.github/workflows/build.yml`）。
2. 进入仓库 **Actions** → **Build AppMask (RootHide)** → 点击 **Run workflow**。
3. 构建完成后在 **Artifacts** 下载 `AppMask-RootHide-deb` 解压即得 `.deb`。

### 方式 B：本地 RootHide Theos 编译
```bash
make clean package FINALPACKAGE=1
```
产物位于 `packages/com.custom.appmask_1.1.0_iphoneos-arm64e.deb`。
