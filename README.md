# AppMaskJailed v1.1 (TrollFools 免越狱注入版)

无需越狱框架（无 Theos / Substrate / ElleKit / RootHide 依赖），使用原生 `clang` 编译的独立 `arm64` 动态库，可直接通过 **TrollFools** 原地注入目标 App（如 QQ），不开启多巴胺白名单即可独立运行。

## v1.1 更新内容
- **精简旗舰机型预设**：仅保留各领域顶级旗舰（iPhone 18 Pro Max 全球/国行版与美版、iPhone Duo、iPad Pro 13 英寸 M5 蜂窝版与 Wi-Fi 版），同时保留手动输入自定义 `hw.machine` / `hw.model`。
- **移除系统版本伪装**：取消所有系统/内核版本预设及对应 Hook，保持本机真实 iOS 版本，降低目标 App 闪退风险并进一步减少 Hook 攻击面。
- **网络与信号伪装**：保留原样 / 蜂窝（5G / 5GNSA / 4G / 3G）/ Wi-Fi 一键切换。

## 使用方法
1. 任意页面**三指双击屏幕**呼出「AppMask 伪装设置」。
2. 选择旗舰机型预设（或手动填写）与网络模式，点击「保存并退出应用」，重新点开 App 即可生效。
