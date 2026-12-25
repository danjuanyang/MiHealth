# MiHealth · iOS 原生精简版（ios-jscore-lite 分支）

登录小米账号 → 取数 → Swift 核心算法 → 展示结果。

- 协议层：`miprotocol.js`（直接打包 miband-pulse v0.2.7 的 `miclient`/`sync`/`parsers`，零改写），由系统 JavaScriptCore 执行，Swift 只提供 `MiHttpTransport` 契约；无 WebView / React / Capacitor。
- 核心算法：Swift 重写 5 个模块（基线/清洗、睡眠、恢复度、Banister 负荷、ACWR/目标负荷），与 `Tests/Fixtures/golden.json` 对拍。
- 构建：GitHub Actions `macos-26`（Xcode 26 / iOS 26 SDK）→ `xcodebuild test` + 未签名 `.ipa`；`IPHONEOS_DEPLOYMENT_TARGET = 17.0`，在 iOS 26 真机上系统控件自动呈现原生 Liquid Glass。
- 底部菜单：今日、趋势、活动、设置。

详见 `H:/Project/MiHealth/docs/计划书-原生iOS精简版.md`（本地工作区）。
