# MiHealth iOS 26 原生 App 实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 subagent-driven-development（推荐）或 executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 在 `V3` 分支从零构建纯 Swift 原生 iOS 26 App：小米账号登录、手环数据同步与本地 SQLite 存储、与 `miband-pulse` 口径一致的统计分析与报告、4 个 Liquid Glass Tab 及 HealthKit/后台同步/本地通知。

**架构：** 单 App target + 单测试 target（XcodeGen 生成工程）。`Core/` 为纯逻辑（Crypto、MiClient、Sync、Storage、Domain、Time、Weather、Analytics），`Services/` 封装 Keychain/同步管理/后台任务/通知/HealthKit，`Features/` 为 SwiftUI 界面。参考项目 TypeScript 纯函数通过 Node `tsx` 生成黄金向量 JSON，Swift 单测逐字段对拍，保证统计维度不变。

**技术栈：** Swift 5 语言模式（`SWIFT_VERSION=5.0`）、SwiftUI、Liquid Glass（iOS 26 API）、Swift Charts、GRDB.swift 7.x（唯一第三方 SPM 依赖）、XcodeGen、GitHub Actions `macos-latest` + Xcode 26、XCTest。

**规格：** `docs/superpowers/specs/2026-12-28-mihealth-ios26-design.md`

**参考项目：** `D:/Projects/MiHealth/miband-pulse`（只读；其 `packages/core/src` 是算法与协议的权威实现）

## 全局约束

- 最低部署版本 iOS 26.0；仅 iPhone（`TARGETED_DEVICE_FAMILY=1`）；界面仅简体中文。
- 仅在孤立分支 `V3` 工作；不 fetch / checkout / 读取 `main`、`ios-jscore-lite` 或任何其他分支内容。
- 不把 `.xcodeproj` 提交进仓库（由 `xcodegen generate` 生成）；不提交 `scripts/golden/node_modules`、`build/`、`DerivedData/`。
- 第三方依赖仅 GRDB.swift（`from: "7.0.0"`）。
- 统计口径以参考项目 TypeScript 为准：所有 `Math.round(x)` 用 Swift `jsRound(x) = (x + 0.5).rounded(.down)` 实现（JS 对半值向 +∞ 舍入）；不得自行“优化”公式、阈值或权重。
- 整数字段（时间戳 epoch 秒、分钟、次数、步数、bpm）用 `Int`；可能带小数的字段（均值、评分、HRV、TRIMP、速度等）用 `Double`。时间戳单位为 epoch 秒。
- 不记录、不打印、不通知 `serviceToken`/`passToken`/`ssecurity`/`userId`/`cUserId`/`deviceId` 等敏感信息。
- Keychain 存储使用 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。
- 每个任务结束时 commit；commit message 用 Conventional Commits 英文类型 + 中文摘要，末尾加 `Co-Authored-By: Claude Code <noreply@anthropic.com>`。

### 验证命令约定

- 生成黄金向量（本机有 Node 24 + 参考项目时）：
  `cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-<name>.ts`
- Mac 本地跑单测：
  `xcodegen generate && xcodebuild test -project MiHealth.xcodeproj -scheme MiHealth -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- CI：`.github/workflows/build-ipa.yml` 执行 `xcodegen generate` → `xcodebuild test` → 未签名 Release 构建 → 打包 IPA → upload-artifact。
- 无 Mac 时，任务里标注「本地可验证」的黄金生成脚本用 Node 运行；Swift 编译测试留给 CI（push 到 `V3` 后查看 Actions）。

---

## 审查重点（Review Focus）

1. **小米接口返回 HTTP 200 但 body 为空或非 JSON / 未加密错误 JSON**：应分别按「可重试网络错误」和 `MiAuthExpiredError`/API 错误处理，不能让 App 崩溃或卡在同步中。→ 见任务 8 的 `MiDataClientTests.test_emptyBody_retryable`、`test_plainJsonError_authExpired`。
2. **Keychain 写入失败或账号切换（userId 变化）**：先保存新凭据再清理旧数据，清理失败回滚凭据；不得把 A 账号 deviceId 持久化为 B 账号稳定 deviceId。→ 任务 13 `SyncManagerTests.test_switchAccount_order_and_rollback`。
3. **同步中途杀死 App（状态停留在 syncing）**：启动时 `recoverStaleSyncStatus` 恢复为 ok/idle，避免永久阻塞自动同步。→ 任务 8 `SyncPolicyTests.test_recover_stale_syncing`。
4. **60 天回填返回部分流失败（非 critical）或零记录**：非 critical 失败记录到 `failedStreams` 继续落库；全量零记录时探测所有区域；401 时用 passToken 刷新并只重试一次。→ 任务 8 `PullAutoRefreshTests`、任务 13 `SyncManagerTests.test_partial_stream_failure_keeps_going`。
5. **跨时区/夏令时与 15 分钟离腕保护、0 值/NaN 输入**：日期归属用 `tzOffsetMin` 优先、`TimeZone.current` 兜底；NaN/超范围值被过滤且不产生 NaN 输出；HealthKit/通知在无权限时静默降级。→ 任务 3、4、10–12 的边界向量与任务 13 `HealthKitServiceTests.test_unauthorized_is_noop`。

## 文件结构

| 路径 | 职责 |
|---|---|
| `project.yml` | XcodeGen 工程定义：app target `MiHealth`、测试 target `MiHealthTests`、GRDB SPM 依赖、entitlements、Info.plist 属性、scheme |
| `.gitignore` | 忽略 `.xcodeproj`、`build/`、`DerivedData/`、`scripts/golden/node_modules/`、`*.ipa`、`.DS_Store` |
| `.github/workflows/build-ipa.yml` | CI：xcodegen → 单测 → 未签名 Release 构建 → IPA 打包 → artifact |
| `MiHealth/App/MiHealthApp.swift` | `@main` 入口，注入 `AppContainer` |
| `MiHealth/App/AppContainer.swift` | 组装 DB、凭据、传输、SyncManager、各 Service 的 DI 容器 |
| `MiHealth/App/RootTabView.swift` | 4 Tab（今日/趋势/活动/设置）+ Liquid Glass TabView |
| `MiHealth/Core/Support/JsMath.swift` | `jsRound`、`clamp`、`round1`、`round2` 等 JS 语义数学工具 |
| `MiHealth/Core/Crypto/MiCrypto.swift` | SHA1/SHA256/MD5、Base64、SkippedRC4、`buildEncryptedRequest`、`decryptMiResponse`、`computeClientSign`、`generateDeviceId` |
| `MiHealth/Core/Time/TimeUtil.swift` | `formatDateInTz`、`formatDateWithTzOffset`、`floorToLocalHourSec`、`getLocalHourInTz`、`shiftIsoDate`、`buildDateList` 等 |
| `MiHealth/Core/Domain/DomainTypes.swift` | `HeartRateSample`、`SleepSession`、`WorkoutRecord`、`ParsedSyncBatch` 等领域类型 |
| `MiHealth/Core/Domain/Dedupe.swift` | 睡眠/运动重叠聚类与信号捐赠 |
| `MiHealth/Core/Weather/HeatStress.swift`、`CoarseLocation.swift`、`OpenMeteo.swift` | 热应激评估、粗粒度位置、Open-Meteo 天气补全 |
| `MiHealth/Core/MiClient/MiHttp.swift` | `MiHttpRequest/Response/Transport` 协议、`URLSessionHttpTransport`、`splitSetCookieHeaders` |
| `MiHealth/Core/MiClient/AuthConstants.swift`、`CookieJar.swift` | 常量、前缀剥离、`SimpleCookieJar` |
| `MiHealth/Core/MiClient/PassportAuth.swift` | `loginWithPassword`、`sendEmailOtp`、`verifyEmailOtp`、`exchangeAuthObject`、`followStsRedirects`、`refreshSession`、`discoverRegion`、`fetchMetaLoginData` |
| `MiHealth/Core/MiClient/MiParsers.swift`、`DeviceModels.swift` | 8 个 `parse*` 函数与可穿戴型号解析 |
| `MiHealth/Core/MiClient/MiDataClient.swift` | 加密请求、分页拉取、分块并发拉取、`get_source_list` |
| `MiHealth/Core/Sync/MiSyncEngine.swift`、`SyncPolicy.swift` | 14 路并发拉取与自动刷新/区域探测；退避与调度判定 |
| `MiHealth/Core/Storage/Schema.swift`、`HealthDatabase.swift`、`SqlCodec.swift`、`MetricStore.swift` | 建表 DDL、GRDB 封装、行编解码、upsert/查询/保留清理 |
| `MiHealth/Core/Analytics/*.swift` | 统计内核：Recovery、HealthMonitor、Strain、Sleep、Stress、TrainingLoad、Fitness、Energy、Travel、Comparison、DashboardHelpers、QueryPlanner、DailyOverview、Trends |
| `MiHealth/Services/CredentialStore.swift` | Keychain 读写 MiCredentials 与稳定 deviceId |
| `MiHealth/Services/NotificationService.swift` | 本地通知授权与异常/失败通知（去重） |
| `MiHealth/Services/HealthKitService.swift` | HealthKit 授权检测与批量写入 |
| `MiHealth/Services/BackgroundSync.swift` | BGAppRefreshTask 注册与调度 |
| `MiHealth/Services/SyncManager.swift` | 登录切换、同步阶段/状态/退避、事件发布 |
| `MiHealth/Services/ReportService.swift` | 日/周/区间报告模型与 PDF 渲染（`ImageRenderer`） |
| `MiHealth/Features/Today/*.swift` | 今日页与卡片 |
| `MiHealth/Features/Trends/*.swift` | 趋势页与图表 |
| `MiHealth/Features/Activity/*.swift` | 活动页与运动详情 |
| `MiHealth/Features/Settings/*.swift` | 设置页、小米登录页、个人资料、同步、集成、数据管理 |
| `MiHealth/Features/Report/*.swift` | 报告页与导出 |
| `MiHealth/Resources/Info.plist`、`MiHealth.entitlements`、`Assets.xcassets` | 配置与资源 |
| `scripts/golden/package.json`、`gen-*.ts`、`fixtures/*.json` | 黄金向量生成脚本与产物（fixtures 提交进仓库） |
| `Tests/MiHealthTests/*.swift` | 单元测试（含 `GoldenTestSupport.swift`） |

---

## 任务 1：仓库骨架、XcodeGen 工程与 CI

**文件：**
- 创建：`.gitignore`、`project.yml`、`MiHealth/Resources/Info.plist`、`MiHealth/Resources/MiHealth.entitlements`、`MiHealth/Resources/Assets.xcassets/Contents.json`、`MiHealth/Resources/Assets.xcassets/AccentColor.colorset/Contents.json`、`MiHealth/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`、`MiHealth/App/MiHealthApp.swift`、`MiHealth/App/RootTabView.swift`、`MiHealth/App/AppContainer.swift`、`Tests/MiHealthTests/SmokeTests.swift`、`.github/workflows/build-ipa.yml`

- [ ] **步骤 1：创建 `.gitignore`**

```gitignore
MiHealth.xcodeproj/
build/
DerivedData/
scripts/golden/node_modules/
*.ipa
.DS_Store
xcuserdata/
```

- [ ] **步骤 2：编写 `project.yml`**

要求：`name: MiHealth`；`options: { bundleIdPrefix: com.mihealth, deploymentTarget: { iOS: "26.0" }, xcodeVersion: "26.0" }`；`packages: { GRDB: { url: https://github.com/groue/GRDB.swift, from: 7.0.0 } }`；`settings.base`: `SWIFT_VERSION: "5.0"`, `TARGETED_DEVICE_FAMILY: "1"`, `IPHONEOS_DEPLOYMENT_TARGET: "26.0"`, `GENERATE_INFOPLIST_FILE: NO`, `INFOPLIST_FILE: MiHealth/Resources/Info.plist`, `CODE_SIGN_ENTITLEMENTS: MiHealth/Resources/MiHealth.entitlements`, `MARKETING_VERSION: 0.1.0`, `CURRENT_PROJECT_VERSION: 1`, `DEVELOPMENT_TEAM: ""`, `CODE_SIGN_STYLE: Automatic`；target `MiHealth`（type `application`, platform `iOS`, sources `[MiHealth]`, `dependencies: [{ package: GRDB }]`, `settings: { PRODUCT_BUNDLE_IDENTIFIER: com.mihealth.app }`）；target `MiHealthTests`（type `bundle.unit-test`, platform `iOS`, sources `[Tests/MiHealthTests]`, `dependencies: [{ target: MiHealth }]`, `settings: { PRODUCT_BUNDLE_IDENTIFIER: com.mihealth.app.tests, TEST_HOST: "$(BUILT_PRODUCTS_DIR)/MiHealth.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/MiHealth", BUNDLE_LOADER: "$(TEST_HOST)" }`）；`schemes: MiHealth` 的 `test.targets: [MiHealthTests]`。

- [ ] **步骤 3：创建资源与 Info.plist**

`Info.plist` 键：`CFBundleDisplayName` = `MiHealth`、`CFBundleShortVersionString` = `$(MARKETING_VERSION)`、`CFBundleVersion` = `$(CURRENT_PROJECT_VERSION)`、`UILaunchScreen` = `{}`、`UISupportedInterfaceOrientations` = `[UIInterfaceOrientationPortrait]`、`ITSAppUsesNonExemptEncryption` = `false`、`BGTaskSchedulerPermittedIdentifiers` = `[com.mihealth.app.sync]`、`UIBackgroundModes` = `[fetch, processing]`、`NSHealthShareUsageDescription` = `用于读取健康数据以展示与导出报告`、`NSHealthUpdateUsageDescription` = `用于将手环同步的睡眠、心率、步数等写入“健康”`。占位 `AppIcon.appiconset/Contents.json` 为 `{"images":[],"info":{"author":"xcode","version":1}}`。

`MiHealth.entitlements`：`com.apple.developer.healthkit = true`、`com.apple.developer.healthkit.access = []`。

- [ ] **步骤 4：创建 App 入口与 4 Tab 空壳**

`MiHealthApp.swift`：`@main struct MiHealthApp: App { var body: some Scene { WindowGroup { RootTabView() } } }`。
`AppContainer.swift`：先定义空 `final class AppContainer {}`（任务 14 扩展）。
`RootTabView.swift`：

```swift
struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("今日", systemImage: "heart.text.square") { Text("今日") }
            Tab("趋势", systemImage: "chart.xyaxis.line") { Text("趋势") }
            Tab("活动", systemImage: "figure.run") { Text("活动") }
            Tab("设置", systemImage: "gearshape") { Text("设置") }
        }
    }
}
```

- [ ] **步骤 5：编写冒烟测试 `Tests/MiHealthTests/SmokeTests.swift`**

```swift
import XCTest
@testable import MiHealth

final class SmokeTests: XCTestCase {
    func test_appBuilds() { XCTAssertTrue(true) }
}
```

- [ ] **步骤 6：编写 `.github/workflows/build-ipa.yml`**

触发：`push`（仅分支 `V3`）、`pull_request`（`branches: [V3]`）、`workflow_dispatch`。单个 job `ios`，`runs-on: macos-latest`，步骤：`actions/checkout@v4`；`brew install xcodegen`；`xcodegen generate`；`xcodebuild test -project MiHealth.xcodeproj -scheme MiHealth -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath build CODE_SIGNING_ALLOWED=NO`；未签名 Release 构建：
`xcodebuild -project MiHealth.xcodeproj -scheme MiHealth -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" AD_HOC_CODE_SIGNING_ALLOWED=NO build`；把 `build/Build/Products/Release-iphoneos/MiHealth.app` 放入 `Payload/` 并 `zip -r -y` 成 `artifacts/MiHealth-unsigned.ipa`；`actions/upload-artifact@v4` 上传 artifact `mihealth-ipa`。模拟器名用 `xcrun simctl list devices available | grep -m1 -oE 'iPhone [0-9][^ ]*'` 动态取得并传给 `-destination`。

- [ ] **步骤 7：验证**

运行：`git status --porcelain` 应仅列出上述新增文件（无 `MiHealth.xcodeproj`）。

- [ ] **步骤 8：Commit**

```bash
git add .gitignore project.yml MiHealth Tests .github
git commit -m "feat: iOS 26 工程骨架、4 Tab 空壳与 IPA 构建工作流"
```

---

## 任务 2：Crypto 内核与黄金向量

**文件：**
- 创建：`MiHealth/Core/Support/JsMath.swift`、`MiHealth/Core/Crypto/MiCrypto.swift`、`scripts/golden/package.json`、`scripts/golden/gen-crypto.ts`、`scripts/golden/fixtures/crypto.json`、`Tests/MiHealthTests/GoldenTestSupport.swift`、`Tests/MiHealthTests/CryptoGoldenTests.swift`

- [ ] **步骤 1：创建 `scripts/golden/package.json` 并安装**

```json
{ "name": "mihealth-golden", "private": true, "type": "module", "dependencies": { "tsx": "^4.20.0" } }
```

运行：`cd scripts/golden && npm install`（`node_modules` 已被 gitignore）。

- [ ] **步骤 2：编写 `scripts/golden/gen-crypto.ts` 并生成黄金向量**

读取 `process.env.MIHEALTH_REF`（默认 `../../../miband-pulse`），`await import('file:///' + ref + '/packages/core/src/index.ts')`。输出 `fixtures/crypto.json` 结构：

- `hashes`: `[{ input, sha1(hex), sha256(hex), md5(hex) }]`，input 为 `""`、`"abc"`、`"小米手环 MiHealth"`；
- `rc4`: `{ keyB64, inputB64, outputB64 }`，key 为固定 `signedNonce`，input 为 100 字节递增序列 `0..99`；
- `ssecurity`（固定 base64 字符串）、`nonce`（固定 base64 字符串）、`path = "/app/v1/data/get_fitness_data_by_time"`、`plaintext = "{\"key\":\"heart_rate\",\"start_time\":1700000000,\"end_time\":1700086400,\"reverse\":true}"`；
- `request`: `buildEncryptedRequest(path, ssecurity, plaintext, nonce)` 的 5 个字段；
- `decryptInput`: `bytesToBase64(rc4Transform(signedNonce, utf8ToBytes(decryptOutput)))`，`decryptOutput = "{\"code\":0,\"result\":{}}"`；
- `clientSign`: `computeClientSign("1700000000", ssecurity)`；
- `md5Admin`: `md5HexUpper("admin")`。

运行：`cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-crypto.ts`，预期生成 `fixtures/crypto.json`。

- [ ] **步骤 3：编写 `MiHealth/Core/Support/JsMath.swift`**

```swift
import Foundation

@inline(__always) func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
@inline(__always) func jsRoundInt(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
@inline(__always) func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T { max(lo, min(hi, x)) }
@inline(__always) func round1(_ x: Double) -> Double { jsRound(x * 10) / 10 }
@inline(__always) func round2(_ x: Double) -> Double { jsRound(x * 100) / 100 }
@inline(__always) func round4(_ x: Double) -> Double { jsRound(x * 10000) / 10000 }
```

- [ ] **步骤 4：编写 `MiHealth/Core/Crypto/MiCrypto.swift`**

```swift
import Foundation
import CryptoKit

struct EncryptedMiRequest: Equatable {
    let nonce: String
    let data: String
    let rc4Hash: String
    let signature: String
    let signedNonce: String
}

enum MiCrypto {
    static func sha1(_ data: Data) -> Data
    static func sha1(_ string: String) -> Data
    static func sha256(_ data: Data) -> Data
    static func sha256(_ string: String) -> Data
    static func md5(_ data: Data) -> Data
    static func md5HexUpper(_ string: String) -> String
    static func bytesToHex(_ data: Data) -> String
    static func base64(_ data: Data) -> String
    static func base64Decode(_ s: String) -> Data?
    static func generateNonce(nowSec: Int = Int(Date().timeIntervalSince1970)) -> String
    static func computeSignedNonce(ssecurityBase64: String, nonceBase64: String) -> String
    static func rc4Transform(signedNonceBase64: String, payload: Data) -> Data
    static func buildEncryptedRequest(path: String, ssecurity: String, plaintext: String, nonceOverride: String? = nil) -> EncryptedMiRequest
    static func decryptMiResponse(signedNonce: String, responseBase64: String) -> Data
    static func decryptMiResponseText(signedNonce: String, responseBase64: String) -> String
    static func computeClientSign(nonce: String, ssecurity: String) -> String
    static func generateDeviceId() -> String
    static func randomBytes(_ count: Int) -> Data
}
```

算法要点（与 `crypto.ts` 逐字节一致）：`SkippedRC4` 初始化 S 盒后先进 1024 字节密钥流；`generateNonce` = 8 随机字节 + 大端 UInt32(nowSec/60)，Base64；`computeSignedNonce` = Base64(SHA256(base64Decode(ssecurity) + base64Decode(nonce)))；`buildEncryptedRequest`: `preHashInput = "POST&\(path)&data=\(plaintext)&\(signedNonce)"`，`rc4Hash = base64(rc4(utf8(base64(sha1(preHashInput)))))`，`data = base64(rc4(utf8(plaintext)))`，`sigInput = "POST&\(path)&data=\(data)&rc4_hash__=\(rc4Hash)&\(signedNonce)"`，`signature = base64(sha1(sigInput))`；`decryptMiResponseText` UTF-8 解码（非法字节替换）；`md5HexUpper` 全大写；`generateDeviceId = "wb_" + hex(12 random bytes)`；SHA1/SHA256/MD5 可优先用 `CryptoKit.Insecure.SHA1/SHA256` 与 `Insecure.MD5`（与参考实现输出一致）。

- [ ] **步骤 5：编写 `Tests/MiHealthTests/GoldenTestSupport.swift`**

```swift
import Foundation
import XCTest

enum Golden {
    static func load(_ name: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("scripts/golden/fixtures/\(name).json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    static func str(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let v = (obj as? [String: Any])?[key] as? String else {
            XCTFail("missing string \(key)", file: file, line: line); return ""
        }
        return v
    }
    static func num(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard let v = (obj as? [String: Any])?[key] as? NSNumber else {
            XCTFail("missing number \(key)", file: file, line: line); return .nan
        }
        return v.doubleValue
    }
    static func assertClose(_ a: Double?, _ b: Double?, _ tol: Double = 1e-9, _ msg: String = "", file: StaticString = #filePath, line: UInt = #line) {
        switch (a, b) {
        case (nil, nil): return
        case let (x?, y?): XCTAssertEqual(x, y, accuracy: tol, msg, file: file, line: line)
        default: XCTFail("nil mismatch \(msg): \(String(describing: a)) vs \(String(describing: b))", file: file, line: line)
        }
    }
    static func array(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> [[String: Any]] {
        guard let v = (obj as? [String: Any])?[key] as? [[String: Any]] else {
            XCTFail("missing array \(key)", file: file, line: line); return []
        }
        return v
    }
}
```

- [ ] **步骤 6：编写 `Tests/MiHealthTests/CryptoGoldenTests.swift`**

```swift
import XCTest
@testable import MiHealth

final class CryptoGoldenTests: XCTestCase {
    func test_hashes() throws {
        let j = try Golden.load("crypto")
        for h in Golden.array(j, "hashes") {
            let input = Golden.str(h, "input")
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.sha1(input)), Golden.str(h, "sha1"))
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.sha256(input)), Golden.str(h, "sha256"))
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.md5(input)), Golden.str(h, "md5"))
        }
        XCTAssertEqual(MiCrypto.md5HexUpper("admin"), Golden.str(j, "md5Admin"))
    }
    func test_rc4() throws { ... keyB64/inputB64/outputB64 断言 ... }
    func test_request_and_decrypt() throws { ... buildEncryptedRequest 与 decryptMiResponseText、computeClientSign ... }
    func test_deviceId_format() { XCTAssertTrue(MiCrypto.generateDeviceId().hasPrefix("wb_")); XCTAssertEqual(MiCrypto.generateDeviceId().count, 27) }
}
```

（`test_rc4` 用 `MiCrypto.rc4Transform(signedNonceBase64: keyB64, payload: try XCTUnwrap(MiCrypto.base64Decode(inputB64)))` 输出 Base64 等于 `outputB64`。`test_request_and_decrypt` 用 `nonceOverride` 传入固定 `nonce`，断言 5 字段相等；`decryptMiResponseText(signedNonce: request["signedNonce"], responseBase64: decryptInput) == decryptOutput`；`computeClientSign("1700000000", ssecurity) == clientSign`。）

- [ ] **步骤 7：本地验证黄金文件**

运行：`node -e "const j=require('./scripts/golden/fixtures/crypto.json'); console.log(Object.keys(j).sort().join(','))"`，预期 `clientSign,decryptInput,decryptOutput,hashes,md5Admin,nonce,path,plaintext,rc4,request,ssecurity`。

- [ ] **步骤 8：Commit**

```bash
git add MiHealth/Core/Support MiHealth/Core/Crypto scripts/golden Tests/MiHealthTests
git commit -m "feat: 小米协议加密内核与黄金向量对拍"
```

---

## 任务 3：时间工具与领域类型

**文件：**
- 创建：`MiHealth/Core/Time/TimeUtil.swift`、`MiHealth/Core/Domain/DomainTypes.swift`、`MiHealth/Core/Domain/SyncTypes.swift`、`MiHealth/Core/Storage/ProfileTypes.swift`、`scripts/golden/gen-time.ts`、`Tests/MiHealthTests/TimeGoldenTests.swift`

- [ ] **步骤 1：编写 `MiHealth/Core/Time/TimeUtil.swift`**

全部为 `enum TimeUtil` 静态函数，与参考 `time/index.ts` 同语义：

```swift
static func isValidTzOffsetMin(_ v: Int?) -> Bool
static func formatDateInTz(_ epochSec: Int, timeZone: String) -> String      // YYYY-MM-DD
static func formatDateWithTzOffset(_ epochSec: Int, tzOffsetMin: Int?, fallbackTimeZone: String) -> String
static func floorToLocalHourSec(_ epochSec: Int, timeZone: String?) -> Int
static func floorToLocalHourWithOffset(_ epochSec: Int, tzOffsetMin: Int?, fallbackTimeZone: String?) -> Int
static func getLocalHourInTz(_ epochSec: Int, timeZone: String) -> Int
static func getLocalMinutesOfDay(_ epochSec: Int, timeZone: String) -> Int
static func getLocalMinutesWithOffset(_ epochSec: Int, tzOffsetMin: Int?, timeZone: String) -> Int
static func shiftIsoDate(_ isoDate: String, _ deltaDays: Int) -> String
static func buildDateList(endDate: String, count: Int) -> [String]
```

实现要求：使用 `TimeZone(identifier:)` 与 `Calendar(identifier: .gregorian)` 计算日期/小时/分钟；`shiftIsoDate` 必须纯日期算术（不受时区影响）；`formatDateInTz` 对无效时区回退 GMT。

- [ ] **步骤 2：编写 `MiHealth/Core/Domain/DomainTypes.swift`**

完整定义参考 `domain/types.ts` 的 Swift 值类型（`struct`，`Codable, Equatable, Hashable` 视需要）：

```swift
struct HeartRateSample: Codable, Equatable { var timestamp: Int; var bpm: Int; var source: String?; var tzOffsetMin: Int? }
struct RestingHrSample: Codable, Equatable { var timestamp: Int; var date: String; var bpm: Int; var tzOffsetMin: Int? }
struct SleepStage: Codable, Equatable { var startTime: Int; var endTime: Int; var stage: Int }
struct SleepSession: Codable, Equatable {
    var startTime: Int; var endTime: Int; var inBedStart: Int; var inBedEnd: Int
    var inBedStartTs: Int?; var inBedEndTs: Int?
    var durationMin: Int; var deepMin: Int; var lightMin: Int; var remMin: Int; var awakeMin: Int
    var efficiency: Int; var stages: [SleepStage]
    var avgHrvMs: Double?; var minHrvMs: Double?; var maxHrvMs: Double?; var hrvAnalysisTimeSec: Int?
    var avgHr: Int?; var breathRate: Double?; var breathQuality: Int?
    var tzIn15Min: Double?; var tzOffsetMin: Int?
}
struct SpO2Sample: Codable, Equatable { var timestamp: Int; var value: Int; var tzOffsetMin: Int? }
struct StressSample: Codable, Equatable { var timestamp: Int; var value: Int; var source: String?; var tzOffsetMin: Int? }
struct StepsRecord: Codable, Equatable { var timestamp: Int; var steps: Int; var tzOffsetMin: Int? }
struct CaloriesRecord: Codable, Equatable { var timestamp: Int; var calories: Int; var tzOffsetMin: Int? }
struct WorkoutHrZonesSec: Codable, Equatable { var warmup: Int; var fatBurn: Int; var aerobic: Int; var anaerobic: Int; var extreme: Int }
struct WorkoutRecord: Codable, Equatable {
    var startTime: Int; var endTime: Int; var sportKey: String; var category: String; var sportType: Int?
    var durationSec: Int; var distanceM: Double?; var calories: Double?
    var avgHr: Int?; var maxHr: Int?; var minHr: Int?; var avgPaceSecPerKm: Double?; var maxSpeedKmh: Double?
    var steps: Int?; var avgCadence: Int?; var zonesSec: WorkoutHrZonesSec
    var elevationGainM: Double?; var elevationLossM: Double?
    var aerobicEffect: Double?; var anaerobicEffect: Double?; var recoveryTimeHours: Int?
    var avgStrideCm: Int?; var avgGroundContactMs: Int?; var tzOffsetMin: Int?
    var weatherTempC: Double?; var weatherHumidityPct: Int?; var weatherDewPointC: Double?; var weatherCityId: String?
}
struct TimeInterval: Codable, Equatable { var start: Int; var end: Int }
```

注意：参考 `SleepSession.avgHrvMs` 等为 `number | null`——Swift 用 `Double?`，但**区分 `nil`**；`tzIn15Min` 在 TS 为 `number | null`（含小数），用 `Double?`。`WorkoutRecord.avgStrideCm` 在 TS 为 number|null，若可能非整数用 `Double?`——统一采用 TS 字段的可空性，数值精度以 golden JSON 为准（见任务 6 的 Codable 解码）。

- [ ] **步骤 3：编写 `SyncTypes.swift` 与 `ProfileTypes.swift`**

```swift
struct MiCredentials: Codable, Equatable, Sendable {
    var userId: String; var ssecurity: String; var serviceToken: String; var passToken: String
    var deviceId: String; var region: String; var cUserId: String?
}
struct RawFitnessEntry: Codable, Equatable { var key: String?; var time: Int; var value: String; var sid: String?; var zoneOffset: Int? }
struct RawSportRecord: Codable, Equatable { var key: String; var category: String?; var time: Int; var value: String; var sid: String?; var zoneOffset: Int? }
struct ParsedSyncBatch: Equatable {
    var heartRate: [HeartRateSample]; var restingHr: [RestingHrSample]; var sleep: [SleepSession]
    var spo2: [SpO2Sample]; var steps: [StepsRecord]; var calories: [CaloriesRecord]; var workouts: [WorkoutRecord]
    var stress: [StressSample] = []; var deviceModel: String?; var failedStreams: [FailedStream] = []
}
struct FailedStream: Equatable { var name: String; var error: String }
struct StoredSleepRow: Equatable { var session: SleepSession; var date: String }
struct StoredWorkoutRow: Equatable { var workout: WorkoutRecord; var date: String }
struct SyncCounts: Equatable { var heartRate: Int; var restingHr: Int; var sleep: Int; var spo2: Int; var steps: Int; var calories: Int; var workouts: Int; var stress: Int; var hrvSessionsFound: Int }
enum SyncStatusKind: String { case idle, syncing, ok, error }
struct SyncStatusInfo: Equatable {
    var lastSyncAt: Int?; var lastSyncStatus: SyncStatusKind = .idle; var lastSyncError: String?
    var lastAttemptAt: Int?; var consecutiveFailures: Int = 0; var authExpired: Bool = false
    var deviceModel: String?; var lastCounts: SyncCounts?
}
struct UserProfileSettings: Codable, Equatable, Sendable {
    var age: Int = 30; var sex: String = "male"; var customMaxHr: Int?; var heightCm: Int?; var weightKg: Double?
    var baseSleepNeedMin: Int = 450; var stepGoal: Int = 8000; var syncIntervalMinutes: Int = 60
    var language: String = "zh-CN"; var stressSource: String = "autonomic"
    var weatherHeatAdjust: Bool = false; var weatherLat: Double?; var weatherLon: Double?; var weatherTzOffsetMin: Int?
}
```

`UserProfileSettings` 默认值须与参考 `DEFAULT_USER_PROFILE` 对齐（language 仅简中可留 `"zh-CN"`）。提供 `normalizeUserProfilePatch` 等价方法（校验范围：age 10–110、sex male/female/other、customMaxHr 120–230、height 100–250、weight 30–250 且保留 1 位小数、baseSleepNeed 240–720、stepGoal 1000–50000、syncInterval 0–1440、stressSource autonomic/device，天气位置联动规则同参考）。

- [ ] **步骤 4：生成 `gen-time.ts` 并编写 `TimeGoldenTests.swift`**

`gen-time.ts` 覆盖：`formatDateInTz`（Asia/Shanghai、America/New_York 含 DST 边界、UTC、Asia/Kolkata）、`formatDateWithTzOffset`（±、nil）、`floorToLocalHourSec`（含 Kolkata 半小时）、`getLocalHourInTz`、`getLocalMinutesOfDay`、`shiftIsoDate`（跨月/跨年/闰年）、`buildDateList`。写入 `fixtures/time.json`，键为 `{ cases: [{ fn, args, expected }] }`。Swift 侧逐 case 断言。

运行：`cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-time.ts`。

- [ ] **步骤 5：Commit**

```bash
git add MiHealth/Core/Time MiHealth/Core/Domain MiHealth/Core/Storage scripts/golden Tests/MiHealthTests
git commit -m "feat: 时间工具、领域类型与时间向量对拍"
```

---

## 任务 4：去重合并与存储编码（Domain/Dedupe + SqlCodec）

**文件：**
- 创建：`MiHealth/Core/Domain/Dedupe.swift`、`MiHealth/Core/Storage/SqlCodec.swift`、`scripts/golden/gen-dedupe.ts`、`Tests/MiHealthTests/DedupeGoldenTests.swift`

- [ ] **步骤 1：移植 `Dedupe.swift`**

移植参考 `domain/dedupe.ts` 的纯函数（带 `>= 0.5` 重叠或 `|startTime差| <= 300` 归并、`donateSleepSignals` 字段捐赠、`workoutRichnessScore`、`clusterAndMergeWorkouts`、`dedupeStoredWorkouts`、`mergedIntervalSec`、`dedupeSleepRecords`）。接口：

```swift
enum Dedupe {
    static func mergedIntervalSec(_ intervals: [TimeInterval]) -> Int
    static func sleepRecordsOverlap(_ a: SleepSession, _ b: SleepSession) -> Bool
    static func dedupeStoredSleepRows(_ sessions: [StoredSleepRow]) -> [StoredSleepRow]
    static func dedupeStoredWorkouts(_ rows: [StoredWorkoutRow]) -> [StoredWorkoutRow]
    static func workoutRichnessScore(_ w: WorkoutRecord, phone: Bool) -> Double
}
```

- [ ] **步骤 2：生成 `gen-dedupe.ts` 黄金向量并写 `DedupeGoldenTests.swift`**

覆盖：重叠睡眠两行合并（stage 缺失由 donor 补全）、非重叠保留、睡眠多段聚类、运动重复（同 sportKey 重叠）合并取 richness 高者、空数组。`fixtures/dedupe.json` 用与参考相同的 JSON 输入/输出（字段名与 TS 一致）。Swift 测试断言合并后的关键字段（startTime/durationMin/avgHrvMs/stages 数量/动作合并后的 avgHr 等）。

- [ ] **步骤 3：编写 `SqlCodec.swift` 的行编解码**

与参考 `storage/sqlCodec.ts` 的 `encode*Params`、`mapSleepRow`、`mapWorkoutRow`、`mergeSleepRowInMemory`、`mergeWorkoutRowInMemory` 等价。提供 `SleepRowSQL`、`WorkoutRowSQL` 结构（列顺序与 `Schema` 对齐），`SqlCodec.encodeSleep(_:timeZone:) -> [DatabaseValueConvertible?]` 等；`zones_json`/`stages_json` 用 `JSONSerialization`/`JSONEncoder` 生成与 TS `JSON.stringify` 相同键序与数字格式的字符串（Swift `JSONEncoder` 会加空格——必须设置 `.withoutEscapingSlashes` 并**手写**紧凑 JSON 或用 `JSONSerialization.data(withJSONObject:)` 默认无空格；数字格式用 `Int`/`Double` 精确匹配）。`stages` 内字段顺序为 `startTime,endTime,stage`。

- [ ] **步骤 4：Commit**

```bash
git add MiHealth/Core/Domain MiHealth/Core/Storage scripts/golden Tests/MiHealthTests
git commit -m "feat: 睡眠/运动去重合并与 SQL 行编解码"
```

---

## 任务 5：HTTP 传输层、CookieJar 与 Passport 登录

**文件：**
- 创建：`MiHealth/Core/MiClient/MiHttp.swift`、`MiHealth/Core/MiClient/AuthConstants.swift`、`MiHealth/Core/MiClient/CookieJar.swift`、`MiHealth/Core/MiClient/PassportAuth.swift`、`Tests/MiHealthTests/MiHttpTests.swift`、`Tests/MiHealthTests/CookieJarTests.swift`、`Tests/MiHealthTests/PassportAuthTests.swift`

- [ ] **步骤 1：编写 `MiHttp.swift`**

```swift
struct MiHttpRequest {
    var url: String; var method: String = "GET"; var headers: [String: String] = [:]
    var body: String?; var redirect: RedirectPolicy = .follow
    var responseType: ResponseType = .text; var timeoutMs: Int = 30_000
    enum RedirectPolicy { case manual, follow }
    enum ResponseType { case text, bytes }
}
struct MiHttpResponse {
    var status: Int; var ok: Bool; var headers: [String: String]; var setCookies: [String]
    var text: String; var bytes: Data?
}
protocol MiHttpTransport {
    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse
}
```

`URLSessionHttpTransport: MiHttpTransport` 用 `URLSessionConfiguration.ephemeral`，`httpShouldSetCookies = false`、`httpCookieAcceptPolicy = .never`、`urlCache = nil`；非法 URL/非 HTTPS/xiaomi host 校验由上层 `isAllowedXiaomiHost` 负责（传输层本身不限制，便于测试）；请求超时用 `URLRequest.timeoutInterval = TimeInterval(timeoutMs)/1000`；`redirect == .manual` 时用 `URLSessionTaskDelegate.willPerformHTTPRedirection` 返回 `nil` 以保留 3xx 响应与 `Location`；`follow` 时校验跳转目标仍是允许的 Xiaomi host 并跨 host 移除 Cookie/Authorization；收集 `Set-Cookie`（使用 `HTTPURLResponse.value(forHTTPHeaderField:)` + `splitSetCookieHeaders` 拆分）；headers 统一小写键；`bytes` 模式返回 `Data`。网络错误映射为 `NSError` 文本带 `[timeout]`/`[network]` 前缀（`NSURLErrorTimedOut`、`URLError.notConnectedToInternet` 等）。

`splitSetCookieHeaders(_ raw: String?) -> [String]` 按参考 RFC-6265 规则拆分（保留 Expires 中的逗号）。

- [ ] **步骤 2：编写 `CookieJarTests.swift` 覆盖 `splitSetCookieHeaders` 与 `SimpleCookieJar`**

测试用例：`"a=1; Path=/, b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT"` 拆为 2 条；`SimpleCookieJar.set/get/find/delete`、`setOverride` 覆盖子域旧值、`findServiceToken("miothealth")`、空值/EXPIRED 删除。

- [ ] **步骤 3：编写 `AuthConstants.swift` 与 `CookieJar.swift`**

常量与参考 `auth/constants.ts` 完全一致：`DEFAULT_SID = "miothealth"`、`DEFAULT_STS_CALLBACK = "https://sts-hlth.io.mi.com/healthapp/sts"`、`ACCOUNT_DOMAIN = "https://account.xiaomi.com"`、`DEFAULT_PASSPORT_UA`、`XIAOMI_JSON_PREFIX = "&&&START&&&"`。函数：`stripXiaomiJsonPrefix`、`extractRawNonce`（正则 `"nonce"\s*:\s*"?(-?\d+)"?`）、`absAccountUrl`、`normalizeCookieDomain`、`isValidTokenValue`、`parsePassportJson`、`isAllowedXiaomiHost`。`SimpleCookieJar` 为 `final class`（参考 `cookieJar.ts`）：`set(name:value:domain:hostOnly:)`、`setOverride`、`delete`、`find(_:)`、`findServiceToken(_:)`、`cookieHeader(for url:)`、`absorb(response:)`（解析 `setCookies` 的 name/value/domain/path/secure/expires）、`fetchWithJar(transport:jar:url:method:headers:body:redirect:responseType:timeoutMs:)` 返回 `MiHttpResponse`。

- [ ] **步骤 4：编写 `PassportAuth.swift`（登录主流程）**

接口：

```swift
enum MiAuthError: Error, Equatable { case expired(String); case api(code: Int, message: String); case network(String); case cancelled }

enum PasswordLoginOutcome {
    case success(MiCredentials)
    case challenge(PendingLoginChallenge)
}
struct PendingLoginChallenge: Equatable {
    var type: String // "captcha" | "otp"
    var message: String
    var challengeId: String
    var channel: String? // "email" | "phone"
    var availableChannels: [String]?
    var maskedTarget: String?
    var notificationUrl: String?
    var captchaImageBase64: String?
    var otpSendNeedsCaptcha: Bool?
}
struct PendingAuthSession {  // 存在内存中（对应 challengeStore），按 challengeId 索引
    var jar: SimpleCookieJar; var email: String; var passwordHash: String; var deviceId: String
    var meta: (sign: String, qs: String, callback: String); var notificationUrl: String?
}
final class AuthChallengeStore {
    func put(_ session: PendingAuthSession, id: String)
    func get(_ id: String) -> PendingAuthSession?
    func remove(_ id: String)
    func prune()
}
enum PassportAuth {
    static func loginWithPassword(email: String, password: String, existingDeviceId: String? = nil,
                                   captcha: (challengeId: String, code: String)? = nil,
                                   transport: MiHttpTransport, store: AuthChallengeStore,
                                   ownerId: String? = nil) async throws -> PasswordLoginOutcome
    static func fetchMetaLoginData(transport: MiHttpTransport, jar: SimpleCookieJar, deviceId: String) async throws -> (sign: String, qs: String, callback: String)
    static func exchangeAuthObject(transport: MiHttpTransport, jar: SimpleCookieJar, res: MiHttpResponse,
                                   obj: [String: Any], deviceId: String, oldPassToken: String = "",
                                   rawText: String = "", throwAuthExpired: Bool = false) async throws -> MiCredentials
    static func followStsRedirects(transport: MiHttpTransport, jar: SimpleCookieJar, startUrl: String,
                                   maxHops: Int = 12) async throws -> StsResult
    static func refreshSession(_ current: MiCredentials, transport: MiHttpTransport) async throws -> MiCredentials
    static func discoverRegion(_ credentials: MiCredentials, transport: MiHttpTransport,
                               nowSec: Int? = nil, timeoutMs: Int = 5_000) async throws -> String
}
struct StsResult: Equatable { var serviceToken: String; var ssecurity: String; var region: String; var cUserId: String; var userId: String; var passToken: String; var finalUrl: String }
```

细节与参考一致：`fetchMetaLoginData` GET `${ACCOUNT_DOMAIN}/pass/serviceLogin?sid=miothealth&_json=true`，jar 先 `set("deviceId", deviceId, ".xiaomi.com")`，解析 `_sign`/`qs`/`callback`（callback 缺省用 `DEFAULT_STS_CALLBACK`）。`loginWithPassword` 表单字段 `sid/hash/callback/qs/user/_json/_locale`（可选 `_sign`、`captCode`），`hash = md5HexUpper(password)`；`parsePassportJson` 成功后：`code == 0 && location && ssecurity` → `exchangeAuthObject` → `.success`；若 `captchaUrl` 存在，获取图片 bytes（base64）并保存 challenge 返回 `.challenge(type:"captcha", ...)`，`captchaUrl` 需通过 `absAccountUrl` 与 `isAllowedXiaomiHost` 校验；若返回码为 `87001`（或需要 OTP）按参考 `passport.ts` 后续分支处理（保存 challenge 与 `notificationUrl`，返回 `.challenge(type:"otp" ...)`）；其它编码抛 `MiAuthError.api`。`exchangeAuthObject` 按参考：取 userId/ssecurity/nonce/location/passToken（header/body/cookie/old 回退与 `re-pass-token` 校验）、`clientSign` 拼接、独立新建 `stsJar`（只放 deviceId）走 `followStsRedirects` 直到拿 `serviceToken`，解析 `extension-pragma` 的 `ssecurity`、`p_idc`/`p_ur` 区域，组装凭据（`region: normalizeMiRegion(sts.region)`）。

`refreshSession`：jar 放 `deviceId/userId/passToken` → GET `/pass/serviceLogin?sid=miothealth&_json=true&callback=<DEFAULT_STS_CALLBACK>&d=<deviceId>` → `code == 0` → `exchangeAuthObject(..., oldPassToken: current.passToken, throwAuthExpired: true)` → 合并 region/cUserId。

`discoverRegion`：对 `ALL_MI_REGIONS = ["cn","sg","us","de","ru","i2"]` 并发 `fetchLatest(["sleep","heart_rate","steps"], 3)`（5 秒超时），返回 `maxTime` 最大且 `reachable` 的区域；若全部无数据返回 `normalizeMiRegion(credentials.region)`；fresh 命中后 1 秒宽限提前结算（参照参考实现）。

- [ ] **步骤 5：编写 `PassportAuthTests.swift`（注入 mock transport）**

覆盖：
1. `test_login_success`：mock 依次返回 serviceLogin（`&&&START&&&{"_sign":"s","qs":"?sid=miothealth","callback":"https://sts-hlth.io.mi.com/healthapp/sts"}`）、serviceLoginAuth2（`code:0, location, ssecurity, nonce, userId`）、STS 重定向链（首跳 302 到带 `serviceToken` 的 cookie，后续 200）→ 返回 `MiCredentials` 各字段正确、`region == "sg"`（由 p_idc 解析）。
2. `test_login_captcha_required`：auth2 返回 `captchaUrl` → `.challenge(type:"captcha")`，`captchaImageBase64` 非空；再次调用传入 `captcha(challengeId, code)` 成功（mock 返回正常）。
3. `test_login_wrong_password`：`code: 70016` → 抛 `MiAuthError.api`。
4. `test_refresh_session`：mock serviceLogin 返回 `code:0, location, ssecurity` 并走 STS → 新 `serviceToken` 替换、`passToken` 保留（当 body 返回不同且 `re-pass-token` 不匹配时）。
5. `test_discover_region_picks_newest_shard`：mock 对 6 个 host 返回不同 `time`，应选最大者。
6. `test_refresh_rejected_auth_expired`：`code != 0` 抛 `MiAuthError.expired`。

- [ ] **步骤 6：Commit**

```bash
git add MiHealth/Core/MiClient Tests/MiHealthTests
git commit -m "feat: URLSession 传输层、CookieJar 与小米 Passport/STS 登录"
```

---

## 任务 6：OTP 登录、区域发现与设备型号

**文件：**
- 创建：`MiHealth/Core/MiClient/OtpFlow.swift`、`MiHealth/Core/MiClient/DeviceModels.swift`、`scripts/golden/gen-device-models.ts`、`Tests/MiHealthTests/OtpFlowTests.swift`、`Tests/MiHealthTests/DeviceModelsGoldenTests.swift`

- [ ] **步骤 1：移植 `OtpFlow.swift`**

接口：

```swift
enum OtpChannel: String { case email, phone }
struct SendOtpOptions { var channel: OtpChannel?; var captchaCode: String?; var allowChannelFallback: Bool = false }
struct SendOtpResult: Equatable { var channel: OtpChannel; var availableChannels: [OtpChannel]; var maskedTarget: String; var sent: Bool; var captchaImageBase64: String?; var otpSendNeedsCaptcha: Bool?; var message: String? }
enum OtpFlow {
    static func sendEmailOtp(email: String, transport: MiHttpTransport, store: AuthChallengeStore) async throws -> SendOtpResult
    static func verifyEmailOtp(email: String, code: String, transport: MiHttpTransport, store: AuthChallengeStore) async throws -> MiCredentials
}
```

实现严格移植参考 `auth/otp.ts`：`/identity/list`、`/identity/auth/verifyEmail`、`/identity/auth/verifyPhone`、`/identity/auth/sendEmail`、`/identity/auth/sendPhone`（含 `_flag`、`_json`、`_dc` 参数与 `captcha` 处理），渠道 flag 4=phone / 8=email；`verifyEmailOtp` 成功后调用 `exchangeAuthObject` 得到凭据。与参考一致地使用 `finalNotificationUrl` 的 `context` 参数。

- [ ] **步骤 2：编写 `DeviceModels.swift`**

移植 `deviceModels.ts`：`sanitizeDeviceModel(_ raw: Any?) -> String?`、`parsePrimaryWearableModel(_ sources: [[String: Any]]) -> String?`、`XIAOMI_WEARABLE_MODELS: [String: String]`（完整 200 项映射，从参考文件逐条照抄）、`resolveWearableModelName(_ raw: String?) -> String?`。`gen-device-models.ts` 生成 `{ sanitize: [...], resolve: [...] }` 向量；Swift 测试逐项断言。

- [ ] **步骤 3：编写 `OtpFlowTests.swift`**

覆盖：`sendEmailOtp` 正常发送 → 返回 `maskedTarget`；`verifyEmailOtp` 后 mock 的 auth2 返回成功 → 得到凭据；需要图形验证码时返回 `otpSendNeedsCaptcha` / captcha base64；验证码错误抛出 API 错误。

- [ ] **步骤 4：Commit**

```bash
git add MiHealth/Core/MiClient scripts/golden Tests/MiHealthTests
git commit -m "feat: 小米 OTP 登录与设备型号映射"
```

---

## 任务 7：MiParsers 解析与黄金向量

**文件：**
- 创建：`MiHealth/Core/MiClient/MiParsers.swift`、`scripts/golden/gen-parsers.ts`、`Tests/MiHealthTests/ParsersGoldenTests.swift`

- [ ] **步骤 1：移植 `MiParsers.swift`**

接口（与 `parsers.ts` 一致）：

```swift
enum MiParsers {
    static func normalizeTzOffsetMin(zoneOffset: Int?, tzIn15Min: Int?, tzOffsetMin: Int?) -> Int?
    static func parseHeartRateSamples(_ entries: [RawFitnessEntry]) -> [HeartRateSample]
    static func parseRestingHeartRateSamples(_ entries: [RawFitnessEntry], timeZone: String?) -> [RestingHrSample]
    static func parseSleepSessions(_ entries: [RawFitnessEntry]) -> [SleepSession]
    static func parseSpO2Samples(_ entries: [RawFitnessEntry]) -> [SpO2Sample]
    static func parseStressSamples(_ entries: [RawFitnessEntry]) -> [StressSample]
    static func parseStepsRecords(_ entries: [RawFitnessEntry], timeZone: String? = nil) -> [StepsRecord]
    static func parseCaloriesRecords(_ entries: [RawFitnessEntry], timeZone: String? = nil) -> [CaloriesRecord]
    static func parseSportRecords(_ rawList: [RawSportRecord]) -> [WorkoutRecord]
}
```

要求：
- 每个 parse 的原始 JSON 字段名、单位换算（如 `sleep` 的分钟/秒、`hrv`、`zone_offset`）、量程过滤（HR 25–240、SpO2 70–100、stress 1–100、sleep 时长上限等）逐行对照参考实现；解析失败的条目跳过不抛错。
- `parseStepsRecords`/`parseCaloriesRecords` 按 `formatDateWithTzOffset` 归到整点 `floorToLocalHourWithOffset` 桶（与参考一致：以 15 分钟或小时对齐规则为准，照抄）。
- `parseSportRecords` 中 `zonesSec` 从 `hr_zone`/`zone` 字段解析；缺省全 0。
- 数值结果以整数/浮动类型对齐参考；`Math.round` 用 `jsRound`。

- [ ] **步骤 2：生成 `gen-parsers.ts` 黄金向量**

为 8 个 parse 各构造 3–5 组原始条目（正常、字段缺失、越界/非法 JSON、空数组），输出 `{ fn, entries, timeZone, expected }` 写入 `fixtures/parsers.json`。其中 `entries` 的 `value` 字段为原始字符串（与云端一致）。Swift 测试把 `fixtures` 的 JSON 解码为 `RawFitnessEntry`/`RawSportRecord`，调用对应函数，将结果编码回 JSON 与 `expected` 逐字段比较（浮点容差 1e-9）。

- [ ] **步骤 3：本地验证黄金文件可被 Node 解析**

运行：`node -e "const j=require('./scripts/golden/fixtures/parsers.json'); console.log(j.cases.length)"`。

- [ ] **步骤 4：Commit**

```bash
git add MiHealth/Core/MiClient scripts/golden Tests/MiHealthTests
git commit -m "feat: 8 路小米数据解析器与黄金向量对拍"
```

---

## 任务 8：MiDataClient、SyncEngine 与 SyncPolicy

**文件：**
- 创建：`MiHealth/Core/MiClient/MiDataClient.swift`、`MiHealth/Core/Sync/MiSyncEngine.swift`、`MiHealth/Core/Sync/SyncPolicy.swift`、`Tests/MiHealthTests/MiDataClientTests.swift`、`Tests/MiHealthTests/SyncPolicyTests.swift`、`Tests/MiHealthTests/PullAutoRefreshTests.swift`

- [ ] **步骤 1：编写 `MiDataClient.swift`**

```swift
final class MiDataClient {
    let healthHost: String
    init(credentials: MiCredentials, transport: MiHttpTransport = URLSessionHttpTransport(), timeoutMs: Int = 30_000)
    func encryptedPost<T>(_ path: String, payload: [String: Any], signPath: String? = nil) async throws -> [String: Any]
    func fetchAllByTime(_ key: String, startSec: Int, endSec: Int, maxPages: Int = 80) async throws -> [RawFitnessEntry]
    func fetchAllByTimeChunked(_ key: String, startSec: Int, endSec: Int, chunkSec: Int, concurrency: Int = 4, overlapSec: Int = 0) async throws -> [RawFitnessEntry]
    func fetchLatest(_ keys: [String], limit: Int = 60) async throws -> [RawFitnessEntry]
    func fetchSportRecords(_ startSec: Int, _ endSec: Int, maxPages: Int = 10) async throws -> [RawSportRecord]
    func fetchWearableModel() async throws -> String?
}
```

与参考 `client.ts` 一致：Cookie 头 `serviceToken=..; cUserId|userId=..; PassportDeviceId=..; locale=en; auth_key=rwelJuWBFJxmbMKD`；User-Agent 用 `DEFAULT_DATA_UA`；POST 表单 `_nonce/data/rc4_hash__/signature`；并发闸门 `MAX_CONCURRENT_REQUESTS = 6`（用 actor 或串行队列实现）；HTTP 401/403 → `MiAuthError.expired`；非 2xx → 可重试错误文本（408/429/500/502/503/504 带 `Transient` 前缀并可解析 `Retry-After`）；空 body → 可重试 `Transient Mi cloud empty response (HTTP 200)`；body 以 `{` 开头尝试明文 JSON（`code` 非 0 时按 401/403/-1 或 message 含 auth/token/login/expired → `MiAuthError.expired`，否则 `MiAuthError.api`）；否则解密、解析、校验 `code`；HTML/login 响应 → `MiAuthError.expired`；`timeoutMs <= 5000` 时 maxAttempts=1，否则 3 次指数退避（300ms*2^(n-1)+0~200ms 抖动，尊重 Retry-After 上限 10s）。分页逻辑与参考 `fetchAllByTime`/`fetchSportRecords`/`fetchLatest` 相同（`reverse: true`、`next_key`、`has_more` 终止）；`fetchAllByTimeChunked` 的 chunk 切分、重叠与小时对齐照抄（含 `overlapSec >= 3600` 对齐整点）。

- [ ] **步骤 2：编写 `MiDataClientTests.swift`**

用 mock transport（记录请求、按脚本返回加密响应）：`test_encryptedPost_builds_form_and_decrypts`（校验表单字段并返回加密 JSON）、`test_401_throws_expired`、`test_http_error_retryable`（两次 503 后成功）、`test_emptyBody_retryable`、`test_plainJsonError_authExpired`、`test_fetchAllByTime_pagination`（两页 next_key）、`test_fetchLatest_nested_data_list`、`test_chunked_splits_and_overlaps`。

- [ ] **步骤 3：编写 `SyncPolicy.swift`**

移植 `sync/policy.ts`：`SYNC_FAILURE_BACKOFF_SEC = [300, 900, 3600]`、`computeSyncFailureBackoffSec(_:)`、`isScheduledSyncDue(intervalMinutes:lastSyncAt:lastAttemptAt:lastSyncStatus:consecutiveFailures:authExpired:nowSec:minGapSec:)`、`buildAuthResetSyncStatus(_:)`、`recoverStaleSyncStatus(_:)`。写 `SyncPolicyTests.swift` 覆盖：间隔未到 false、authExpired false、失败退避（第 1/2/3 次）、无 lastSyncAt 初始间隔 5 分钟、stale syncing 恢复、auth 重置清除失败计数。

- [ ] **步骤 4：编写 `MiSyncEngine.swift`**

```swift
struct PullSyncOptions { var sinceSec: Int?; var lastHrDataSec: Int?; var knownDeviceModel: String?; var onCredentialsRefreshed: ((MiCredentials) async -> Void)? }
struct PullWithAutoRefreshResult { var batch: ParsedSyncBatch; var credentials: MiCredentials; var credentialsUpdated: Bool }
enum MiSyncEngine {
    static func startOfLocalDaySec(nowSec: Int, timeZone: String) -> Int
    static func pullMiFitnessBatch(creds: MiCredentials, days: Int, timeZone: String, transport: MiHttpTransport, transportOptions: PullSyncOptions = .init()) async throws -> ParsedSyncBatch
    static func pullMiFitnessWithAutoRefresh(creds: MiCredentials, days: Int, timeZone: String, transport: MiHttpTransport, options: PullSyncOptions = .init()) async throws -> PullWithAutoRefreshResult
}
```

移植 `sync/engine.ts` 的全部窗口计算（`INCREMENTAL_OVERLAP_SEC = 6h`、`LOW_FREQ_MIN_WINDOW_SEC = 48h`、`CHUNK_BOUNDARY_OVERLAP_SEC = 3h`、`hrQueryStartSec`、`alignedHourlyStartSec`、`hourlyQueryStartSec`、`lowFreqStartSec`）与 14 路流并发；critical 流为 `heart_rate`、`sleep`、`watch_night_sleep`、`steps`（与参考 `engine.ts` 的 `runStream(..., true)` 一致），任一失败则抛错；非 critical 失败进 `failedStreams`；`MiAuthError.expired` 向上抛。`pullMiFitnessWithAutoRefresh`：遇到 `expired` 且 `passToken` 非空 → `refreshSession` → 调 `onCredentialsRefreshed` → 重试一次（保留原 region，若空则 discoverRegion）；全量窗口 `recentTotal == 0 && options.sinceSec == nil` 时探测其他区域，不同则切换并重试。

- [ ] **步骤 5：编写 `PullAutoRefreshTests.swift`**（mock transport 返回加密空响应/错误码）

覆盖：`test_refresh_on_401`（首次请求 401 → refresh 流程 → 重试成功，`credentialsUpdated == true`）、`test_full_sync_zero_records_probes_regions`、`test_partial_noncritical_failure_recorded`、`test_critical_failure_throws`、`test_incremental_window_clamps`（通过检查请求 payload 中 start_time 验证窗口）。

- [ ] **步骤 6：Commit**

```bash
git add MiHealth/Core/MiClient MiHealth/Core/Sync Tests/MiHealthTests
git commit -m "feat: MiDataClient 加密请求、14 路同步引擎与同步策略"
```

---

## 任务 9：数据库 Schema、HealthDatabase 与 MetricStore

**文件：**
- 创建：`MiHealth/Core/Storage/Schema.swift`、`MiHealth/Core/Storage/HealthDatabase.swift`、`MiHealth/Core/Storage/MetricStore.swift`、`Tests/MiHealthTests/StorageTests.swift`

- [ ] **步骤 1：编写 `Schema.swift`**

与参考 `storage/schema.ts` 等价的独立单用户 DDL（`SCHEMA_VERSION = 7`）：`kv_store(key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at INTEGER NOT NULL)`、`heart_rate_samples(ts, date, bpm, source, PRIMARY KEY(ts))`、`resting_hr_daily(date PRIMARY KEY, ts, bpm)`、`sleep_sessions(start_ts, end_ts, date, duration_min, deep_min, light_min, rem_min, awake_min, efficiency, stages_json, avg_hrv, min_hrv, max_hrv, hrv_ts, avg_hr, in_bed_start_ts, in_bed_end_ts, breath_rate, breath_quality, tz_offset_min, PRIMARY KEY(start_ts))`、`spo2_samples(ts, date, value, PRIMARY KEY(ts))`、`stress_samples(ts, date, value, source, PRIMARY KEY(ts))`、`steps_hourly(ts, date, steps, PRIMARY KEY(ts))`、`calories_hourly(ts, date, calories, PRIMARY KEY(ts))`、`workouts(start_ts, end_ts, date, sport_key, category, sport_type, duration_sec, distance_m, calories, avg_hr, max_hr, min_hr, avg_pace, max_speed, steps, avg_cadence, zones_json, elevation_gain_m, elevation_loss_m, aerobic_effect, anaerobic_effect, recovery_time_hours, avg_stride_cm, avg_ground_contact_ms, tz_offset_min, weather_temp_c, weather_humidity_pct, weather_dew_point_c, weather_city_id, PRIMARY KEY(start_ts, sport_key))` 及索引 `idx_hr_date_ts`、`idx_sleep_date_ts`、`idx_spo2_date_ts`、`idx_stress_date_ts`、`idx_steps_date_ts_val`、`idx_calories_date_val`、`idx_workouts_date_ts`。每条语句单独执行（GRDB `db.execute` 一条一条）。

- [ ] **步骤 2：编写 `HealthDatabase.swift`**

用 GRDB：`final class HealthDatabase { let dbQueue: DatabaseQueue }`；`init(path: String? = nil)` 默认存 Application Support `MiHealth/mihealth.sqlite`（测试传 `":memory:"` 或临时路径）；`init` 内 `migrator.registerMigration("v1")` 建表；只读/写入 helper：`read<T>(_ block:) throws -> T`、`write<T>(_ block:) throws -> T`。启用 `PRAGMA journal_mode = WAL`（用 `dbQueue.inDatabase` 执行）。

- [ ] **步骤 3：编写 `MetricStore.swift`（实现 `PulseDataReader` 等价的同步读取接口）**

```swift
protocol PulseDataReader {
    func getUserProfile() -> UserProfileSettings
    func getSleepSessionsByDateRange(_ startDate: String, _ endDate: String) -> [StoredSleepRow]
    func getRestingHrRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getHeartRateByDateRange(_ startDate: String, _ endDate: String) -> [String: [HeartRateSample]]
    func getSpO2ByDateRange(_ startDate: String, _ endDate: String) -> [String: [Int]]
    func getSpO2SamplesWithTimestampsByDateRange(_ startDate: String, _ endDate: String) -> [SpO2Sample]
    func getStressByDateRange(_ startDate: String, _ endDate: String) -> [String: [StressSample]]
    func getStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getHourlyStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: [(ts: Int, steps: Int)]]
    func getCaloriesByDateRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getWorkoutsByDateRange(_ startDate: String, _ endDate: String) -> [StoredWorkoutRow]
}
```

读取口径与参考 SQL 查询一致：`date >= ? AND date <= ?`；`resting_hr_daily` 按 date 取 bpm；`spo2` 按 date 汇总 value 数组；`steps`/`calories` 按 date 求和；`hourly steps` 按 date 保留 `(ts, steps)` 数组；`heart_rate` 按 date 分组按 ts 升序；`workouts` 按 date。另外提供：`saveUserProfile(_:) -> UserProfileSettings`（经 `normalizeUserProfilePatch` 后存 `kv_store`）、`getSyncStatus()/saveSyncStatus(_:)`（`kv_store` 键 `sync_status`，JSON）、`getLastMiUserId()/setLastMiUserId(_:)`、`getLatestHeartRateTimestamp() -> Int?`、`upsertBatch(_ batch: ParsedSyncBatch, timeZone: String) throws -> SyncCounts`（事务内对每张表 `INSERT ... ON CONFLICT ... DO UPDATE`，睡眠/运动先按 `dedupeStoredSleepRows`/`dedupeStoredWorkouts` 与库中现有行合并——用 `mergeSleepRowInMemory`/`mergeWorkoutRowInMemory` 等价函数，写回时字段全量覆盖；返回各表计数与 `hrvSessionsFound`（含 avg_hrv 的睡眠数））、`pruneOldData(timeZone: String, retentionDays: Int = 155) throws`（`sampleCutoff = shiftIsoDate(today, -max(120, retentionDays))`、`dailyCutoff = shiftIsoDate(today, -max(365, retentionDays))`；删除 `heart_rate_samples/spo2_samples/stress_samples` 中 `date < sampleCutoff`，删除 `sleep_sessions/resting_hr_daily/workouts/steps_hourly/calories_hourly` 中 `date < dailyCutoff`）、`clearHealthMetrics()`（清空 8 张表，保留 profile 与 sync_status）、`updateWorkoutWeather(_ updates: [WorkoutWeatherUpdate])`。

`HealthDatabase` 的同步读接口在 GRDB 中通过 `dbQueue.read` 同步调用；`MetricStore` 持有 `HealthDatabase`，所有读写方法 `throws`。

- [ ] **步骤 4：编写 `StorageTests.swift`**

覆盖：建表成功（查询 `sqlite_master` 数量）；`upsertBatch` 后各范围查询返回正确行且同 ts 重复 sync 是覆盖而非重复；睡眠重叠两行合并保留 HRV；`pruneOldData` 删除 156 天前 HR 但保留 300 天前睡眠；`saveUserProfile` 越界字段被忽略；`clearHealthMetrics` 不清空 profile；`getLatestHeartRateTimestamp` 返回最大 ts。

- [ ] **步骤 5：Commit**

```bash
git add MiHealth/Core/Storage Tests/MiHealthTests
git commit -m "feat: GRDB 指标库、Schema、编解码与保留策略"
```

---

## 任务 10：天气热应激、粗粒度位置与 Open-Meteo

**文件：**
- 创建：`MiHealth/Core/Weather/HeatStress.swift`、`MiHealth/Core/Weather/CoarseLocation.swift`、`MiHealth/Core/Weather/OpenMeteo.swift`、`scripts/golden/gen-weather.ts`、`Tests/MiHealthTests/WeatherGoldenTests.swift`

- [ ] **步骤 1：移植 `HeatStress.swift` 与 `CoarseLocation.swift`**

`HeatStress`：`estimateDewPointC(tempC:humidityPct:)`、`evaluateHeatStress(tempC:dewPointC:humidityPct:) -> HeatStressEvaluation?`（`level: cool/mild/warm/hot/extreme`、`speedFactor`、`adjusted`），逐行照抄 `weather/heatStress.ts`（含 `sumF = 1.8*(T+D)+64` 分段、+8% 上限、`round4`）。

`CoarseLocation`：`roundCoarseCoord`、`isValidCoarseLocation`、`buildWeatherLocationKey`、`isWorkoutTimezoneCompatible`。

- [ ] **步骤 2：移植 `OpenMeteo.swift`**

`isOutdoorWorkoutForWeather`、`fetchOutdoorWorkoutWeather(location:workouts:nowSec:timeoutMs:httpGetJson:) async -> [WorkoutWeatherUpdate]`（`WeatherHttpGetJson` 为 `(String, Int) async throws -> Any` 可注入闭包；archive/forecast API URL 与采样匹配逻辑照抄），`WorkoutWeatherUpdate` 字段与参考一致（startTime, sportKey, tempC, humidityPct, dewPointC, cityId）。

- [ ] **步骤 3：生成 `gen-weather.ts` 向量 + `WeatherGoldenTests.swift`**

向量：`estimateDewPointC` 与 `evaluateHeatStress` 的多组输入（-40、18、25/20、30/25、35/28、空值、超范围）；`isOutdoorWorkoutForWeather` 各运动类型；`fetchOutdoorWorkoutWeather` 用 mock `httpGetJson` 返回固定 payload 验证所选样本与更新列表。

- [ ] **步骤 4：Commit**

```bash
git add MiHealth/Core/Weather scripts/golden Tests/MiHealthTests
git commit -m "feat: 跑步热应激、粗粒度位置与 Open-Meteo 天气补全"
```

---

## 任务 11：统计内核 A —— Recovery / HealthMonitor / Strain / Energy / TrainingLoad / Travel / Comparison

**文件：**
- 创建：`MiHealth/Core/Analytics/Recovery.swift`、`HealthMonitor.swift`、`Strain.swift`、`Energy.swift`、`TrainingLoad.swift`、`Travel.swift`、`Comparison.swift`
- 测试：`scripts/golden/gen-analytics-a.ts`、`Tests/MiHealthTests/AnalyticsAGoldenTests.swift`

> 移植规则（本任务与任务 12 通用）：以参考 `miband-pulse/packages/core/src/analytics/<同名>.ts` 为唯一权威，逐分支移植；所有 `Math.round` → `jsRound`，`Math.max/min` → `max/min`，`Number.isFinite` 过滤 → `.isFinite`；JS 对象可缺省字段在 Swift 用 optionals；`Map` → Swift `Dictionary`；`Set` → Swift `Set`；数组排序稳定（Swift `sorted` 不稳定，凡参考依赖相等元素原序处用带索引的排序）。每个公开函数写 Swift `struct`/`func` 签名与参考 `export interface`/`export function` 字段同名（Swift 驼峰同 TS）。

- [ ] **步骤 1：移植 `Recovery.swift`**

类型：`BaselineStats{mean,std,count}`、`RecoveryInput`、`RecoveryResult{score: Int?, zone: String, ...}`。函数：`computeStats(_ values:[Double], minStd:Double) -> BaselineStats?`（含 ≥7 样本 MAD Winsorization、样本方差 /(n-1) 与 `minStd` 下限）、`calculateRecovery(_ input: RecoveryInput) -> RecoveryResult`（ln(HRV) 45% + RHR 30% + sleep 25%，权重归一化、低血氧惩罚、`jetLagProtection` 0.65x 阻尼、`zScoreToSubScore` 非对称斜率）、`calculateHrvStatus(...)`（7 日 HRV 状态，签名与参考 `calculateHrvStatus` 同参）。

- [ ] **步骤 2：移植 `HealthMonitor.swift`**

类型：`HealthSignalKey`、`HealthSignalSeverity`、`HealthMonitorStatus`、`HealthMonitorReasonCode`、`HealthMonitorSignal`、`HealthMonitorInput`、`HealthMonitorResult`。函数 `calculateHealthMonitor(_ input:) -> HealthMonitorResult`（RHR/lnHRV/SpO2 中位数/呼吸频率四项，`MIN_BASELINE_DAYS = 7`、MAD 基线、z≥2 且 delta 阈值分级、SpO2 <94 等规则、`jetLagProtection` 抑制 marginal watch、`recommendRest`）。枚举在 Swift 用 `String` rawValue 与参考字符串完全一致（`"normal"`, `"elevated"`, `"alert"`, `"no_data"`, `"watch"`, `"calibrating"`, `"rhr_hrv_strain"`, ...）。

- [ ] **步骤 3：移植 `Strain.swift`**

类型：`HrZonesMinutes{zone1...zone5: Double}`、`StrainResult`、`StrainOptions`、`MaxHrWorkout`。函数：`estimateMaxHr(age:customMaxHr:)`、`resolveEffectiveMaxHr(age:customMaxHr:workouts:referenceDate:)`（观察最大心率 60 天窗口、≥10 分钟、高区≥60 秒等守卫，参照参考文件与 `Observed max HR` 常量）、`resolveEffectiveMaxHrForDate(...)`、`calculateDailyStrain(_ samples:[HeartRateSample], options: StrainOptions) -> StrainResult`（分性别 Banister 系数、区间 1–5 Karvonen %HRR、15 分钟离腕保护规则、对数 strainIndex、百分比映射）。

- [ ] **步骤 4：移植 `Energy.swift`**

`EnergyProfile`、`HrEnergyResult`、`SleepInterval`；`calculateBmrKcal(_:)`、`estimateFriendMedianVo2(age:sex:)`、`keytelKcalPerMin(...)`、`calculateHrEnergy(...)`（Mifflin/Keytel、Flex-HR 活动热量）。逐行对照。

- [ ] **步骤 5：移植 `TrainingLoad.swift`**

`DailyLoadEntry`、`TrainingLoadSummary`、`TargetAdviceCode`、`TargetStrainGuidance`；`TRAINING_LOAD_EWMA_DAYS = 56`；`calculateTrainingLoad(entries:)`（7/28 天 EWMA、acwr、status、wornDays/calibrating、非佩戴 ≤7 天暂停衰减、周有氧目标 150 分钟）、`calculateTargetStrain(recoveryScore:recoveryZone:currentStrainPct:trainingLoad:healthAlert:)`（各 adviceCode 与区间，警示日锁定 0–25%）。

- [ ] **步骤 6：移植 `Travel.swift` 与 `Comparison.swift`**

`Travel`：`TravelDirection`、`DailyTimezoneEntry`、`TravelStatusResult`；`circularTzShiftMin`、`formatUtcOffset`、`createInactiveTravelStatus`、`calculateTravelStatus(dailyOffsets:effectiveDate:)`。
`Comparison`：`ComparisonMetricKey`（9 项）、`ComparisonSentiment`、`ComparisonWindowStat`、`ComparisonMetricRow`、`PeriodComparisonResult`、`ComparisonDailyPoint`、`PeriodComparisonInput`；`computePeriodComparison(input:)`（排除当日、7/30 天窗口、deadband、geometric、可选指标规则照抄 METRIC_SPECS）。

- [ ] **步骤 7：生成 `gen-analytics-a.ts` 黄金向量并写 `AnalyticsAGoldenTests.swift`**

`gen-analytics-a.ts` 对每个函数生成 ≥4 组输入（正常、基线不足、缺值/NaN、极值/边界），输出 `fixtures/analytics-a.json`：`{ recovery: {inputs, expected}, healthMonitor: ..., strain: ..., energy: ..., trainingLoad: ..., targetStrain: ..., travel: ..., comparison: ... }`。Swift 测试解码输入构造 Swift 输入，调用对应函数，把结果用 `JSONEncoder` 转回字典后与 `expected` 递归比较：字符串/整数/布尔全等，Double 容差 1e-9，可选字段 nil 对应 JSON null。

- [ ] **步骤 8：Commit**

```bash
git add MiHealth/Core/Analytics scripts/golden Tests/MiHealthTests
git commit -m "feat: 恢复、异常雷达、负荷、能量、训练负荷、行程与多期对比统计内核"
```

---

## 任务 12：统计内核 B —— Sleep / Stress / Fitness / QueryPlanner / DashboardHelpers / DailyOverview / Trends

**文件：**
- 创建：`MiHealth/Core/Analytics/Sleep.swift`、`Stress.swift`、`Fitness.swift`、`QueryPlanner.swift`、`DashboardHelpers.swift`、`DailyOverview.swift`、`Trends.swift`
- 测试：`scripts/golden/gen-analytics-b.ts`、`Tests/MiHealthTests/AnalyticsBGoldenTests.swift`

- [ ] **步骤 1：移植 `Sleep.swift`**

类型：`BreathStatus`、`SleepRegularityStatus`、`SleepNapSummary`、`OvernightHrDipResult`、`SleepRegularityResult`、`SleepAnalysisResult`（字段见参考 `sleep.ts` 同名字段）。函数：`dedupeStoredSleepRows`、`groupSleepEpisodes`（断点 2h、拆分/合并且总 gap ≤2h）、`calculateSleepNeed(baseNeedMin:priorSleepDeficitMin:priorStrainPct:)`、`evaluateBreathStatus`、`calculateSleepRegularity`、`calculateOvernightHrDip`、`clipOverlappingDurationMin`、`calculateSleepAnalysis(sessions:baseNeedMin:priorSleepDeficitMin:priorStrainPct:)`。逐行移植，包含 `stages` 合并、split gap awake、睡眠分数公式、夜醒次数、入睡耗时、规律指数、夜间心率下降时间片、呼吸率/质量状态、午睡 35% 折抵。

- [ ] **步骤 2：移植 `Stress.swift`**

类型：`StressLevel`、`StressBalanceStatus`、`StressSource`、`StressZonesPct`、`StressZonesMin`、`StressAnalysisResult`、`StressHrvCorrelation`、`AutonomicStressInput`、`DerivedAutonomicStressResult`、`CalculateDailyStressOptions`、`ResolveDailyStressInput`。函数：`classifyStressLevel`、`deriveAutonomicStressSamples`（15 分钟 p25 地板心率、60 天静息心率与心率储备、睡眠/运动/未记录运动过滤、离腕/步数叠加规则）、`calculateDailyStress`、`downsampleStress`、`resolveDailyStress`、`calculateStressHrvCorrelation`。

- [ ] **步骤 3：移植 `Fitness.swift`**

类型：`CardioFitnessRating`、`CardioFitnessMethod`、`Vo2NormRange`、`WorkoutVo2Estimate`、`WorkoutVo2Evaluation`、`WorkoutVo2Context`、`CardioFitnessResult`、`CardioFitnessTrendPoint`、`DatedWorkoutRecord`。函数：`aggregateVo2MaxEwma`（α=0.3、单步 ±2.5、最多 10 次、前两次均值锚定）、`isHillyForVo2`、`runningOxygenCostCoef`、`evaluateWorkoutVo2Detailed`、`estimateWorkoutVo2Max`、`calculateCardioFitness`（FRIEND 常模、running_calibrated/walking_calibrated、60 天窗口、热应激补偿、体脂年龄 ageDelta、EWMA）、`buildCardioFitnessSeries`。

- [ ] **步骤 4：移植 `QueryPlanner.swift`**

`DailyQueryWindow`、`TrendsQueryWindow`、`planDailyQueryWindow(targetDate:timeZone:nowSec:)`、`planTrendsQueryWindow(days:endDate:timeZone:nowSec:)`、`mergeMissingHrMaps`、`assembleDailySpo2FromBatch`、`assembleTrendsSpo2FromBatch`。

- [ ] **步骤 5：移植 `DashboardHelpers.swift`**

全部 32 个导出函数与类型（`CaloriesSource`、`WorkoutSummary`、`DailyOverview`、`TrendPoint`、`TrendsResponse`、`DailySnapshot`、`TrendsSnapshot` 及 `isPartialDayForHr`、`getPrimaryOvernightEpisode`、`buildPrimaryOvernightMap`、`getEpisodeWindow`、`mergeEpisodeStages`、`extractHrvFromPrimaryEpisode`、`getOvernightEpisodeAvgHr`、`groupSleepRowsByDate`、`extractSleepIntervalsForDate`、`extractSleepEnvelopeIntervalsForDate`、`sliceSpO2ByTimestampRange`、`meanValidRhr`、`findMissingRhrDateSpans`、`averageSpo2`、`medianRecoverySpo2`、`resolveRestingHr`、`downsampleHr`、`resolveActiveCalories`、`summarizeWorkoutSpO2`、`resolveActiveWeatherLocationKey`、`scopeWorkoutsWeatherToProfile`、`attachWorkoutVo2Estimates`、`extractEpisodeTzOffsetMin`、`collectDailyTzOffsets`、`extractOvernightBreathRate`、`dedupeWorkoutRows`）。注意 `DailySnapshot`/`TrendsSnapshot` 中 `Map<String, ...>` 在 Swift 用 `[String: ...]`，`hourlySteps` 用 `[{ts:Int, steps:Int}]`（Swift `array` 字典编码时用 `Encodable` 结构体）。

- [ ] **步骤 6：移植 `DailyOverview.swift` 与 `Trends.swift`**

- `DailyOverview.swift`：`computeDailyOverview(snapshot: DailySnapshot) -> DailyOverview`、`buildDailyOverview(db: PulseDataReader, targetDate: String, timeZone: String) -> DailyOverview`、`buildDailyOverviewAsync(...) async -> DailyOverview`。逐行对照 `dailyOverview.ts`（基线 60 天、`effectiveMaxHr` 日期解析、`calculateRecovery`/`HealthMonitor`/`Strain`/`Sleep`/`Stress`/`TargetStrain`/`TrainingLoad`/`CardioFitness`/`Travel` 组装、`heartRateSeries` 降采样、`hourlyStepsSeries`、`stressSeries`）。
- `Trends.swift`：`computeTrends(snapshot: TrendsSnapshot) -> TrendsResponse`、`buildTrends(db:days:endDate:timeZone:) -> TrendsResponse`、`buildTrendsAsync(...) async -> TrendsResponse`。逐行对照 `trends.ts`（按日期 `resolveEffectiveMaxHrForDate`、`calculateTrainingLoad`（56 天 EWMA）、`computePeriodComparison`、`calculateStressHrvCorrelation`、`buildCardioFitnessSeries`、各 `TrendPoint` 字段与 `avgActiveCalories`/`avgStress`/`hrvStatus` 等）。

- [ ] **步骤 7：生成 `gen-analytics-b.ts` 黄金向量并写 `AnalyticsBGoldenTests.swift`**

- Sleep：`calculateSleepNeed`、`evaluateBreathStatus`、`calculateSleepRegularity`、`calculateOvernightHrDip`、`calculateSleepAnalysis`（含多段/午睡/split gap/stages 缺失）各多组。
- Stress：`classifyStressLevel`、`deriveAutonomicStressSamples`、`calculateDailyStress`、`resolveDailyStress`、`calculateStressHrvCorrelation`、`downsampleStress`。
- Fitness：`aggregateVo2MaxEwma`、`evaluateWorkoutVo2Detailed`、`estimateWorkoutVo2Max`、`calculateCardioFitness`（含男/女/other、跑步/步行、山地排除、热应激）、`buildCardioFitnessSeries`。
- QueryPlanner：`planDailyQueryWindow`/`planTrendsQueryWindow`（固定 nowSec）。
- End-to-end：构造确定性 `PulseDataReader` 假数据（或 `DailySnapshot`/`TrendsSnapshot` 直接输入），对 `computeDailyOverview`、`computeTrends` 生成完整预期 JSON（字段用参考 `DailyOverview`/`TrendsResponse` 结构）。⚠️ 这些结构嵌套深、可选字段多：golden 中为 null 的字段等于 Swift 可选 nil；断言时按 JSON 递归比较（数值容差 1e-9，忽略 `Date` 无）。若 `computeTrends` 输出含 `workouts` 数组，需确保 `WorkoutSummary` 字段完整。

运行：`cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-analytics-b.ts`（需要在 `gen-analytics-b.ts` 中用 `tsx` 能直接 import 参考 `packages/core/src/index.ts` 的 `buildDailyOverview`/`buildTrends`，并构造实现 `PulseDataReader` 接口的 JS 假对象——参考接口字段为 `getUserProfile` 等；`timeZone` 固定 `Asia/Shanghai`、`targetDate`/`endDate` 固定 `2026-06-15`）。

- [ ] **步骤 8：Commit**

```bash
git add MiHealth/Core/Analytics scripts/golden Tests/MiHealthTests
git commit -m "feat: 睡眠、压力、心肺、查询规划与每日总览/趋势统计内核"
```

---

## 任务 13：Keychain 凭据、SyncManager、后台同步、通知与 HealthKit

**文件：**
- 创建：`MiHealth/Services/CredentialStore.swift`、`MiHealth/Services/SyncManager.swift`、`MiHealth/Services/BackgroundSync.swift`、`MiHealth/Services/NotificationService.swift`、`MiHealth/Services/HealthKitService.swift`、`Tests/MiHealthTests/SyncManagerTests.swift`、`Tests/MiHealthTests/HealthKitServiceTests.swift`、`Tests/MiHealthTests/NotificationServiceTests.swift`

- [ ] **步骤 1：编写 `CredentialStore.swift`**

```swift
protocol CredentialStoring {
    func loadCredentials() -> MiCredentials?
    func saveCredentials(_ creds: MiCredentials, persistStableDeviceId: Bool) throws
    func clearCredentials()
    func getStableDeviceId() -> String?
    func clearStableDeviceId()
}
final class KeychainCredentialStore: CredentialStoring { ... }
final class InMemoryCredentialStore: CredentialStoring { ... } // 测试用，含失败注入
```

`KeychainCredentialStore`：Security 框架 `SecItemAdd/SecItemUpdate/SecItemCopyMatching/SecItemDelete`，`kSecClass = kSecClassGenericPassword`，`kSecAttrService = "com.mihealth.app"`，account 分别为 `mi_credentials_v1` 与 `mi_device_id_v1`，`kSecAttrAccessible = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`；`MiCredentials` JSON 编码存储；`saveCredentials(persistStableDeviceId:)` 为事务式（先写凭据，再按标志写/不写 deviceId）。`loadCredentials` 读失败/解码失败返回 nil（不崩溃）。`InMemoryCredentialStore` 支持 `failNextSave` 注入用于回滚测试。

- [ ] **步骤 2：编写 `SyncManager.swift`**

```swift
@MainActor final class SyncManager: ObservableObject {
    @Published private(set) var syncState: SyncState
    @Published private(set) var status: SyncStatusInfo
    let store: MetricStore; let credentials: CredentialStoring; let transport: MiHttpTransport
    var timeZone: () -> String
    func completeLogin(_ creds: MiCredentials) async throws -> MiCredentials   // discoverRegion → 保存 → 账号切换清理/回滚 → resetAuthStatus → 触发同步
    func sync(phase: SyncPhase, days: Int? = nil) async -> SyncCounts
    func syncInitial() async
    func syncNow() async
    func scheduledSyncIfDue(nowSec: Int = Int(Date().timeIntervalSince1970)) async -> Bool
    func cancelPending()
    func recoverOnLaunch()
    func clearLocalData() async throws
    var dataVersion: Int { get }
    var onSyncFinished: ((SyncOutcome) -> Void)?   // 供 NotificationService / HealthKitService / UI 订阅
}
enum SyncPhase { case quick, backfill, manual, auto, background }
struct SyncState { var syncing: Bool; var phase: SyncPhase?; var days: Int? }
struct SyncOutcome { var counts: SyncCounts; var status: SyncStatusInfo; var newHealthAlert: HealthMonitorResult?; var credentialsUpdated: Bool }
```

行为：
- `completeLogin` 顺序必须为：`discoverRegion` → `saveCredentials(saved, persistStableDeviceId: !switched)`（`switched = prevMiUserId != nil && prevMiUserId != saved.userId`）→ 若切换账号则 `clearLocalData()`（清库 + 清空健康指标，若失败则回滚凭据并重新抛出）→ 清空 `stableDeviceId`（仅切换时）→ `setLastMiUserId` → `resetAuthStatus`（用 `buildAuthResetSyncStatus`）→ `syncInitial()`。
- `sync(phase:days:)`：串行化（同一时间只有一个同步任务；用 actor/任务队列）；`days` 默认：首次 60 天（`phase == .quick` 时 3 天快速，再后台 60 天回填），增量用 `sinceSec = status.lastSyncAt`；调用 `MiSyncEngine.pullMiFitnessWithAutoRefresh`（`onCredentialsRefreshed` 里立即 `saveCredentials`）；成功后 `upsertBatch`、`pruneOldData`、更新 `status`（lastSyncAt=now、ok、consecutiveFailures=0、deviceModel、lastCounts）；`MiAuthError.expired` 时尝试 `refreshSession`（引擎内部已做）后仍失败则设置 `authExpired = true`、`lastSyncStatus = .error`、`lastSyncError` 给用户看的中文说明（不含 token），发通知；其它错误 `consecutiveFailures += 1`、记录错误；每次状态变更持久化 `saveSyncStatus`；完成后 `dataVersion += 1` 并回调 `onSyncFinished`。
- 可选天气：若 profile.weatherHeatAdjust 且坐标有效，同步后调用 `fetchOutdoorWorkoutWeather` 并 `updateWorkoutWeather`（失败忽略）。
- `recoverOnLaunch`：读取 status 后调用 `recoverStaleSyncStatus` 并保存；若 `authExpired` 不自动同步。
- `scheduledSyncIfDue`：用 `isScheduledSyncDue` 判定（`syncIntervalMinutes`、`lastSyncAt`、`lastAttemptAt`、`status`、`consecutiveFailures`、`authExpired`、`nowSec`），到点则 `sync(phase: .auto)`。
- `clearLocalData`：`store.clearHealthMetrics()` 并递增 `dataVersion`（不清 Keychain 凭据；另有 `logout()`：清凭据 + 清库 + 重置 status）。

- [ ] **步骤 3：编写 `BackgroundSync.swift`**

```swift
final class BackgroundSync {
    static let taskIdentifier = "com.mihealth.app.sync"
    init(syncManager: SyncManager, scheduler: BGTaskScheduling = BGTaskScheduler.shared)
    func register()                       // BGTaskScheduler.register(forTaskWithIdentifier:using:launchHandler:)
    func scheduleNext(earliest: Date?)
    func handle(task: BGTask)             // 调 syncManager.scheduledSyncIfDue；expirationHandler 取消；完成后 setTaskCompleted(success:)
}
```

闭包中使用 `Task { @MainActor in ... }`；`BGTaskScheduling` 协议用于测试（真实实现调用 `BGTaskScheduler`，测试实现记录 `submit` 调用）。`scheduleNext` 的 `earliestBeginDate` 取 `now + syncIntervalMinutes`（若 0 则不调度）。

- [ ] **步骤 4：编写 `NotificationService.swift`**

```swift
protocol NotificationCenterClient {  // 可注入 UNUserNotificationCenter
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
}
final class NotificationService {
    var isEnabled: Bool  // 用户设置（UserDefaults）
    var lastNotifiedKey: String?  // 去重键 date|status
    func requestAuthorizationIfNeeded() async
    func notifyIfNeeded(outcome: SyncOutcome, targetDate: String) async
}
```

规则：若 `!isEnabled` 或未授权则 no-op；同步失败且键 `error|<error msg hash>` 与上次不同 → 发 `同步失败` 本地通知（正文为无害中文说明）；`newHealthAlert` 的 `status` 为 `watch`/`alert` 且键 `health|<date>|<status>` 与上次不同 → 发 `身体异常提醒`（列出 flagged 信号的中文名与级别，不含原始数值以外的敏感信息）。`UNMutableNotificationContent` 的 `sound = .default`，`trigger = nil`。写 `NotificationServiceTests`（mock 客户端断言调用与否及去重）。

- [ ] **步骤 5：编写 `HealthKitService.swift`**

```swift
protocol HealthKitClient {  // 可注入，便于测试
    var isHealthDataAvailable: Bool { get }
    func requestAuthorization(toShare types: Set<HKSampleType>, read: Set<HKObjectType>) async throws
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func save(_ samples: [HKSample]) async throws
    func deleteObjects(of type: HKObjectType, predicate: NSPredicate, limit: Int) async throws
}
final class HealthKitService {
    var isEnabled: Bool  // 用户设置
    func requestAuthorizationIfNeeded() async
    func export(batch: ParsedSyncBatch, healthStore: HKHealthStore) async  // 或经 client
}
```

写入类型（仅在 `isEnabled && isHealthDataAvailable && 授权 == .sharingAuthorized` 时）：
- 睡眠：`HKCategoryType(.sleepAnalysis)`，按 `SleepStage.stage` 映射 2→`.asleepCore`、3→`.asleepDeep`、4→`.asleepREM`、5→`.awake`，区间 `startTime..endTime`，`metadata` 含 `HKMetadataKeySyncIdentifier`/`HKMetadataKeySyncVersion`（去重）。
- 心率：`HKQuantityType(.heartRate)`，`bpm` count/min，时间 `timestamp..timestamp`。
- HRV：`HKQuantityType(.heartRateVariabilitySDNN)`，`avgHrvMs` ms，时间 `hrvAnalysisTimeSec ?? startTime..+1s`。
- 静息心率：`HKQuantityType(.restingHeartRate)`。
- 步数：`HKQuantityType(.stepCount)`，按小时 bucket 时间 `timestamp..timestamp+3600`，值 `steps`。
- 活动能量：`HKQuantityType(.activeEnergyBurned)`，kcal，按小时桶。
- 距离：`HKQuantityType(.distanceWalkingRunning)` 从 workout `distanceM`（若存在）。
- 体重：profile `weightKg`（若设置）。
每个类型先做 `authorizationStatus` 检查；无权限跳过不抛错；保存失败记录日志但不影响同步。`HealthKitServiceTests` 用 mock `HealthKitClient`：`test_unauthorized_is_noop`、`test_exports_sleep_stage_mapping`、`test_disabled_is_noop`、`test_export_skips_weight_when_nil`。

- [ ] **步骤 6：编写 `SyncManagerTests.swift`**

用 `InMemoryCredentialStore` + `MetricStore(HealthDatabase(path: ":memory:"))` + mock transport：
1. `test_switchAccount_order_and_rollback`：先登录账号 A（凭据存入），再 `completeLogin` 账号 B 且让 `clearLocalData` 抛错（或 store 清理失败注入）→ 断言凭据回滚为 A、stableDeviceId 保留 A。
2. `test_switchAccount_clears_stable_device_id`：切换成功后 stableDeviceId 为 nil。
3. `test_partial_stream_failure_keeps_going`：mock 一路非 critical 失败 → `pullMiFitnessWithAutoRefresh` 返回 batch + `failedStreams`，`sync` 仍返回计数且 status=ok。
4. `test_auth_expired_sets_flag_and_notifies`：mock 持续 401 且 refresh 失败 → `status.authExpired == true`，`onSyncFinished` 收到 error 状态。
5. `test_scheduled_sync_due_respects_interval_and_backoff`。
6. `test_recover_stale_syncing_on_launch`。

- [ ] **步骤 7：Commit**

```bash
git add MiHealth/Services Tests/MiHealthTests
git commit -m "feat: Keychain 凭据库、同步管理、后台任务、本地通知与 HealthKit 写入"
```

---

## 任务 14：AppContainer 与 RootTabView 集成

**文件：**
- 修改：`MiHealth/App/AppContainer.swift`、`MiHealth/App/RootTabView.swift`、`MiHealth/App/MiHealthApp.swift`
- 测试：`Tests/MiHealthTests/AppContainerTests.swift`

- [ ] **步骤 1：扩展 `AppContainer.swift`**

```swift
@MainActor final class AppContainer: ObservableObject {
    let database: HealthDatabase
    let store: MetricStore
    let credentials: CredentialStoring
    let transport: MiHttpTransport
    let syncManager: SyncManager
    let notifications: NotificationService
    let healthKit: HealthKitService
    let backgroundSync: BackgroundSync
    let analyticsCache: AnalyticsCache   // 按 dataVersion 失效的 DailyOverview/TrendsResponse 缓存（16 项 LRU）
    init(...) { ... }   // 默认构造真实实现；可注入 mock
    func buildDailyOverview(for date: String) async -> DailyOverview
    func buildTrends(days: Int, endDate: String) async -> TrendsResponse
}
```

构造后执行 `syncManager.recoverOnLaunch()`、`backgroundSync.register()`；`syncManager.onSyncFinished` 串联 `notifications.notifyIfNeeded`、`healthKit.export`、`backgroundSync.scheduleNext`。`AppContainerTests`：用内存 store 验证 `buildDailyOverview` 对空库返回全 nil 结构不崩溃、缓存命中与 `dataVersion` 失效。

- [ ] **步骤 2：更新 `RootTabView.swift`**

4 个 Tab 分别挂载 `TodayView`、`TrendsView`、`ActivityView`、`SettingsView`（本任务先创建占位视图文件 `Features/<Tab>/<Tab>View.swift`，显示 `ContentUnavailableView("暂无数据", systemImage: "heart")`，后续任务替换），并通过 `.environmentObject(container)` 注入。`MiHealthApp` 创建 `@StateObject private var container = AppContainer()`（或 `@State` observables）。

- [ ] **步骤 3：Commit**

```bash
git add MiHealth/App MiHealth/Features Tests/MiHealthTests
git commit -m "feat: 依赖注入容器与 4 Tab 导航骨架"
```

---

## 任务 15：今日页（Liquid Glass 卡片）

**文件：**
- 创建：`MiHealth/Features/Today/TodayView.swift`、`MiHealth/Features/Today/TodayViewModel.swift`、`MiHealth/Features/Today/GlassCard.swift`、`MiHealth/Features/Today/RecoveryCard.swift`、`MiHealth/Features/Today/HealthRadarCard.swift`、`MiHealth/Features/Today/TargetStrainCard.swift`、`MiHealth/Features/Today/StrainCard.swift`、`MiHealth/Features/Today/SleepCard.swift`、`MiHealth/Features/Today/StressCard.swift`、`MiHealth/Features/Today/EnergyCard.swift`、`MiHealth/Features/Today/ComparisonCard.swift`、`MiHealth/Features/Today/TravelBanner.swift`、`Tests/MiHealthTests/TodayViewModelTests.swift`

- [ ] **步骤 1：编写 `TodayViewModel.swift`**

```swift
@MainActor final class TodayViewModel: ObservableObject {
    @Published var selectedDate: String
    @Published var overview: DailyOverview?
    @Published var comparison: PeriodComparisonResult?
    @Published var loading: Bool = false
    @Published var errorMessage: String?
    func load(container: AppContainer) async   // 调用 buildDailyOverview(for: selectedDate)
    func selectPreviousDay(); func selectNextDay(); func selectToday()
}
```

- [ ] **步骤 2：编写 `GlassCard.swift` 与 `TodayView.swift`**

`GlassCard<Content: View>`：`VStack(alignment: .leading) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 24))`（iOS 26 Liquid Glass API；若 `.glassEffect(_:in:)` 签名在 Xcode 26 中有细微差异，按 SDK 提示调整）。

`TodayView`：`NavigationStack { ScrollView { LazyVStack(spacing: 12) { 日期栏（左右按钮 + 日期文本 + 返回今日）; TravelBanner(if travelStatus.isActive); RecoveryCard; HealthRadarCard; TargetStrainCard; StrainCard; SleepCard; StressCard; EnergyCard; ComparisonCard } .padding(.horizontal, 16) }.scrollEdgeEffectStyle(.soft, for: .top).navigationTitle("今日").toolbar { 同步按钮 + 报告按钮 }.task { await vm.load(container:) } .refreshable { await container.syncManager.syncNow(); await vm.load(container:) } }`。`ContentUnavailableView` 当 `overview == nil && !loading`。日期校验只允许 `YYYY-MM-DD`；右按钮不越过今天。

- [ ] **步骤 3：编写各卡片**（依据 `DailyOverview` 字段）

- `RecoveryCard`：`recovery.score` 大数字 + 区间色（green/yellow/red/calibrating/pending 对应中文 绿/黄/红/校准中/待数据）；`Gauge` 或 `Ring` 自绘；分项：`hrvComponent/rhrComponent/sleepComponent` 百分比条、`hrvDeltaPct`、`rhrDeltaBpm`、`spo2Penalty`；`notes` 列表；7 日 HRV 状态来自 `trends.hrvStatus`（由 `Trends` 计算或 `TodayView` 另外取 `buildTrends(days:7)`，存入 `TodayViewModel.hrvStatus: HrvStatusResult?`）。校准中显示说明文案。
- `HealthRadarCard`：`healthMonitor.status`（normal→正常 / watch→留意 / alert→建议减量 / calibrating→校准中）与 `signals` 4 行（静息心率、HRV、夜间血氧、呼吸频率），每行 `severity` 色点 + 值 + `zScore` + `delta`；`reasonCodes` 中文解释；`recommendRest` 时显示「今日建议负荷 0–25%」。
- `TargetStrainCard`：`targetStrain.minPct/maxPct`、`currentPct` 进度条、`progressStatus`（below/in_zone/above 中文）、`adviceCode` 对应中文建议映射表（`green_push→积极推进`、`green_boost→状态很好可加量`、`yellow_steady→保持稳态`、`red_recover→优先恢复`、`health_alert_rest→异常警示，休息为主`、`capped_overreach→负荷过高已封顶`、`in_zone_done→今日达标`、`above_target→超过目标`、`calibrating_moderate→校准期适度活动`、`awaiting_sleep→等待睡眠数据`）、`loadAdjustment` 徽标。
- `StrainCard`：`strain.strainPct`、`strainIndex`（0–21）、`rawTrimp`、`maxHrUsed`/`restingHrUsed`、`peakBpm`/`avgBpm`、5 区间（zone1…zone5 分钟 + 横向条）；心率+每小时步数叠加曲线用 Swift Charts（`heartRateSeries` LineMark + `hourlyStepsSeries` BarMark 或 `AreaMark` 双轴；15 分钟离腕保护已在引擎内处理，界面标注「离腕 15 分钟以上不计入」）。
- `SleepCard`：`sleep.score`、`hasOvernight`、`durationMin`、`primaryDurationMin`、`napMin/napCreditMin`、`efficiency`、`deepMin/lightMin/remMin/awakeMin` 堆叠条、`restorativePct`、`debtMin`、`sleepNeedMin`、`bedtimeTs/wakeTimeTs`（格式化为本地 HH:mm）、`sleepLatencyMin`、`awakeningsCount`、`regularity`（`status` 中文：consistent→规律 / moderate→一般 / irregular→不规律 + `socialJetlagMin`）、`hrDip`（`status` 早/中/晚 + `dipPct`）、`breathRate/breathQuality/breathStatus`（normal→正常、elevated→偏高、low→偏低、watch→留意）、`sleepStages` 用 `SleepStagesChart`（Swift Charts RectMark 时间轴分期图）。
- `StressCard`：`stress.avg/max/level`（relaxed→放松 / normal→正常 / moderate→中等 / high→高压）、`zonesPct` 四个区间条、`balanceScore`、`stressSeries` 折线、`stressHrvCorrelation`（存在时显示「高压日隔夜 HRV 平均变化 X%」）；`stressSource` 标注 自研/小米原生。
- `EnergyCard`：`bmrCalories`、`activeCalories`、`totalCalories`、`caloriesSource`（heart_rate→心率估算 / device→设备 / none→无）、`steps`/`stepGoal` 进度条。
- `ComparisonCard`：`comparison.rows` 9 行（中文标签映射：恢复度 / HRV / 静息心率 / 睡眠 / 血氧 / 步数 / 活动热量 / 负荷 / 压力），每行 今日值 + 7 天均值差 + 30 天均值差，`sentiment` 箭头/颜色（positive 绿 negative 红 neutral 灰）；`excludedMetrics` 显示「数据不足」；`days7d/days30d` 说明。
- `TravelBanner`：`travelStatus.isActive/active` 时显示「跨时区调整中｜西行/东行 X 小时｜预计恢复 N 天」等（字段以 `TravelStatusResult` 为准）。

- [ ] **步骤 4：编写 `TodayViewModelTests.swift`**

用内存容器：空库 → `overview` 非 nil 且 `recovery.zone == "calibrating"` 或 `pending`（与参考一致）、`selectedDate` 切前/后/今日边界正确（今日不能前进到未来）、`errorMessage` 在库异常时设置。

- [ ] **步骤 5：Commit**

```bash
git add MiHealth/Features/Today Tests/MiHealthTests
git commit -m "feat: 今日页 Liquid Glass 卡片与数据绑定"
```

---

## 任务 16：趋势页与活动页

**文件：**
- 创建：`MiHealth/Features/Trends/TrendsView.swift`、`TrendsViewModel.swift`、`TrendCharts.swift`、`CardioFitnessCard.swift`、`StressHrvCard.swift`、`Features/Activity/ActivityView.swift`、`ActivityViewModel.swift`、`WorkoutDetailView.swift`、`WeeklyLoadCard.swift`、`Tests/MiHealthTests/TrendsAndActivityViewModelTests.swift`

- [ ] **步骤 1：`TrendsViewModel` 与 `TrendsView`**

`TrendsViewModel`：`days`（7/14/30/90 分段选择，默认 30）、`endDate`（今天）、`response: TrendsResponse?`、`load(container:)`。`TrendsView`：`NavigationStack` + `ScrollView`：`Picker`（分段：7/14/30/90 天）→ 指标卡片网格（每个卡片一小图 + 最新值 + 变化）：恢复度、HRV、静息心率、睡眠分数与时长、血氧、步数、活动热量、负荷（`strainPct`/`rawTrimp`）、压力（`stressAvg`）、`points` 数据驱动；`CardioFitnessCard`（VO₂max、rating 中文 superior→优秀 / excellent→很好 / good→良好 / fair→一般 / poor→偏弱、fitnessAge/ageDelta、method、calibratedRunsCount、normRange、`cardioFitnessSeries` 折线）；`StressHrvCard`（`stressHrvCorrelation` 配对天数、高低压日均值、差值%、阈值）；本周 vs 上周负荷（`trainingLoad.weeklyTrimpTotal`、`weeklyAerobicMin`/`weeklyAerobicGoalMin`，以及 `acwr`/`status` 中文）；多期对比（`periodComparison` 同 `ComparisonCard` 逻辑，抽出共享 `ComparisonListView` 供今日/趋势复用）。

- [ ] **步骤 2：`ActivityViewModel` 与 `ActivityView`**

`ActivityViewModel`：`selectedCategory: String?`、`workouts: [WorkoutSummary]`（来自 `buildTrends(days: 90)` 的 `workouts` 或直接查询 `MetricStore.getWorkoutsByDateRange` 最近 90 天并按 `Dedupe.dedupeStoredWorkouts`），`categories` 从 `category + sportKey` 汇总。`ActivityView`：筛选 chips（全部 + 各 category）、运动列表行（日期、图标、名称、时长、距离、平均心率、训练效果）、点击进入 `WorkoutDetailView`（时长/距离/配速/平均与最大心率/`zonesSec` 5 区间条/`calories`/`aerobicEffect`/`anaerobicEffect`/`recoveryTimeHours`/`elevationGainM`/`weatherTempC`/`weatherHumidityPct`/`vo2MaxEstimate` 单次估算/`spo2Avg/Min/Max`）；顶部 `WeeklyLoadCard`（本周有氧分钟 vs 150 目标、ACWR 状态、`weeklyTrimpTotal`）。

- [ ] **步骤 3：编写 `TrendsAndActivityViewModelTests.swift`**

内存库写入若干天假数据后断言：`days` 切换重新计算且 `response.days == days`、`points.count == days`（与参考 `computeTrends` 一致）；`workouts` 按 category 过滤正确；`selectedCategory == nil` 返回全部。

- [ ] **步骤 4：Commit**

```bash
git add MiHealth/Features/Trends MiHealth/Features/Activity Tests/MiHealthTests
git commit -m "feat: 趋势图表、心肺/压力关联与活动列表详情"
```

---

## 任务 17：设置页与小米登录流程

**文件：**
- 创建：`MiHealth/Features/Settings/SettingsView.swift`、`SettingsViewModel.swift`、`MiAccountView.swift`、`MiLoginView.swift`、`ProfileView.swift`、`SyncSettingsView.swift`、`IntegrationsView.swift`、`DataView.swift`、`Tests/MiHealthTests/SettingsViewModelTests.swift`

- [ ] **步骤 1：`SettingsViewModel` 与 `SettingsView`**

`SettingsViewModel`：`profile: UserProfileSettings`（读写 `store.saveUserProfile`）、`miConnected: Bool`、`syncStatus: SyncStatusInfo`、`syncing: Bool`、`lastSyncError`、`notificationsEnabled`、`healthKitEnabled`、`healthKitAuthorized: Bool`。
`SettingsView`：`NavigationStack { Form { 账号区（导航到 MiAccountView）；个人资料区（导航 ProfileView）；同步区（导航 SyncSettingsView）；集成区（导航 IntegrationsView）；数据区（导航 DataView）；关于（版本号） } .navigationTitle("设置") }`，`Form` 内用 `.glassEffect` 不强制（系统 Form 已适配 Liquid Glass），保持原生外观。

- [ ] **步骤 2：`MiLoginView` + `MiAccountView`（登录主流程）**

`MiLoginView` 支持两种方式分段控件：
1. **账号密码**：邮箱/手机输入、密码 `SecureField`、登录按钮 → `PassportAuth.loginWithPassword`；返回 `.success(creds)` → `container.syncManager.completeLogin(creds)` → 关闭登录页；返回 `.challenge(type == "captcha")` → 显示 `captchaImageBase64` 图片（`UIImage(data:)`/SwiftUI `Image(uiImage:)`）、验证码输入框、提交（带 `challengeId+code` 重新调用 `loginWithPassword(captcha:)`）；返回 `.challenge(type == "otp")` → 切到 OTP 输入步骤（输入 6 位验证码，调用 `OtpFlow.verifyEmailOtp`；发送验证码可调用 `OtpFlow.sendEmailOtp`）。
2. **验证码登录（邮箱/手机）**：输入邮箱/手机 → 「发送验证码」`OtpFlow.sendEmailOtp` → 显示 `maskedTarget` 提示 + 验证码输入 → 「登录」`OtpFlow.verifyEmailOtp` → `completeLogin`。
错误文案全部中文映射：`MiAuthError.api`（含错误码）、`MiAuthError.expired`（登录已过期，请重新登录）、网络错误（网络连接失败，请检查网络）。
`MiAccountView`：已登录显示 userId 尾号脱敏（如 `账号 ****1234`）、区域（`sg/cn/...` → 中文名）、设备型号（`resolveWearableModelName(syncStatus.deviceModel)`）、同步状态/时间/错误、按钮「立即同步」「重新登录」「退出登录」（退出调用 `logout()` 并清凭据清库）。

- [ ] **步骤 3：`ProfileView`、`SyncSettingsView`、`IntegrationsView`、`DataView`**

- `ProfileView`：年龄/性别（male 男 / female 女 / other 其他）/身高/体重/最大心率（空则自动 Tanaka）/睡眠需求（分钟，显示小时换算）/步数目标；保存调用 `saveUserProfile` 并递增 `dataVersion`（触发界面重算）。
- `SyncSettingsView`：同步间隔 `Stepper` 0–1440（0 关闭自动同步）、立即同步按钮（显示 `syncState` 进度与阶段）、状态卡片（上次成功时间、上次错误、连续失败次数、是否登录过期）。
- `IntegrationsView`：通知开关（切换时调用 `notifications.requestAuthorizationIfNeeded`，并用 `UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)` 提示跳系统设置）、HealthKit 开关（切换时 `healthKit.requestAuthorizationIfNeeded`，显示授权状态；无权限/不可用显示说明）、压力源 `Picker`（自研 autonomic / 小米原生 device，写入 profile.stressSource）、天气热应激 `Toggle` + 粗粒度城市坐标输入（纬度/经度，输入后 `roundCoarseCoord` 到 0.1° 并记录 `tzOffsetMin`；清除按钮）。
- `DataView`：显示本地条数统计（各表 count 查询）、保留策略说明（155 天高频 / 365 天日摘要）、「清空健康指标」「清空全部数据（含账号）」按钮（二次确认 alert）。

- [ ] **步骤 4：编写 `SettingsViewModelTests.swift`**

断言：保存 profile 后越界字段回退、`stepGoal` 修改持久化、退出登录清空凭据与健康指标、通知/HealthKit 开关持久化（UserDefaults 注入 suite name 用于测试）。

- [ ] **步骤 5：Commit**

```bash
git add MiHealth/Features/Settings Tests/MiHealthTests
git commit -m "feat: 设置页、小米账号登录（密码/验证码/OTP）与个人资料配置"
```

---

## 任务 18：报告与 PDF 导出

**文件：**
- 创建：`MiHealth/Services/ReportService.swift`、`MiHealth/Features/Report/ReportView.swift`、`ReportViewModel.swift`、`Tests/MiHealthTests/ReportServiceTests.swift`

- [ ] **步骤 1：编写 `ReportService.swift`**

```swift
struct HealthReport: Codable, Equatable {
    var targetDate: String; var generatedAt: Int; var isWeekly: Bool
    var recoveryScore: Int?; var recoveryZone: String
    var hrvMs: Double?; var restingHr: Int?; var sleepScore: Int?; var sleepDurationMin: Int
    var sleepNeedMin: Int?                                   // 个人睡眠需求（日 / 周均；无睡眠数据为 nil）
    var spo2Avg: Double?; var steps: Int; var activeCalories: Double; var strainPct: Double; var stressAvg: Double?
    var healthStatus: String; var healthSignals: [HealthSignalSummary]
    var trainingLoadStatus: String; var acwr: Double?; var vo2Max: Double?; var fitnessAge: Int?
    var hrvStatus: String?; var hrvDeltaPct: Double?         // HRV 7 日状态（原始状态串）与相对基线偏差百分比
    var comparisonRows: [ComparisonReportRow]; var highlights: [String]
}
struct HealthSignalSummary: Codable, Equatable { var key: String; var severity: String; var value: Double?; var zScore: Double? }
struct ComparisonReportRow: Codable, Equatable { var key: String; var today: Double; var delta7: Double?; var delta30: Double?; var sentiment: String }
enum ReportService {
    static func buildDailyReport(overview: DailyOverview, comparison: PeriodComparisonResult, hrvStatus: HrvStatusResult?, generatedAt: Int) -> HealthReport
    static func buildWeeklyReport(days: [DailyOverview], trends: TrendsResponse, generatedAt: Int) -> HealthReport
    static func highlights(for report: HealthReport) -> [String]   // 中文要点：如「恢复度 82（绿区）」...
    static func renderPDF(report: HealthReport, highlights: [String]) async -> Data?   // 后台队列调用 UIGraphicsPDFRenderer 绘制标题、指标表、要点
}
```

`highlights` 规则：恢复区间、异常雷达状态、睡眠是否达标（按个人睡眠需求 `sleepNeedMin` 动态判定，缺省回退默认需求）、HRV 偏差、HRV 7 日状态（平衡 / 偏低 / 偏高等）、负荷/ACWR 状态、VO₂max/体能年龄（若有）；周报的异常雷达取一周内最差 `healthStatus` 与各信号最差严重级（同级取较晚日期），睡眠需求取有睡眠日期的均值。PDF 用 `UIGraphicsPDFRenderer`（A4 595x842pt）在后台队列绘制多页；中文文本 `NSAttributedString` 绘制。`ReportServiceTests`：用固定 `DailyOverview`/`PeriodComparisonResult` 构造报告，断言 `highlights` 非空且含关键中文、`renderPDF` 产出 `Data` 以 `%PDF` 开头且长度 > 0。

- [ ] **步骤 2：`ReportView` + `ReportViewModel`**

`ReportView`：入口从今日页 toolbar 的「报告」按钮（或趋势页 toolbar）。顶部选择日期（今日）或周（本周）；加载 `buildDailyOverview` + `buildTrends(days: 7)` 生成报告；页面用 `GlassCard` 展示各模块摘要与要点列表；`ShareLink(item: pdfURL)`（把 PDF 写到临时目录）导出分享；用 `ImageRenderer` 生成预览图片。

- [ ] **步骤 3：Commit**

```bash
git add MiHealth/Services/ReportService.swift MiHealth/Features/Report Tests/MiHealthTests
git commit -m "feat: 分析报告生成与 PDF 分享导出"
```

---

## 任务 19：收尾、全量验证与侧载文档

**文件：**
- 创建：`README.md`、`docs/sideload.md`
- 修改：`.github/workflows/build-ipa.yml`（如需要：在 PR/push 时上传测试报告）、按需修复金测试暴露的移植偏差

- [ ] **步骤 1：编写 `README.md` 与 `docs/sideload.md`**

README：项目简介、架构、目录、本地开发（需要 Mac + Xcode 26 + XcodeGen：`xcodegen generate`、打开 `MiHealth.xcodeproj`、运行测试）、黄金向量再生成（`cd scripts/golden && MIHEALTH_REF=../miband-pulse npx tsx gen-*.ts`）、CI 构建未签名 IPA 的方法与下载 artifact、已知限制（侧载时 HealthKit entitlement 可能不可用；仅简中；iOS 26 最低）。
`sideload.md`：从 GitHub Actions artifact 下载 `MiHealth-unsigned.ipa` 后用 AltStore / SideStore / Sileo / TrollStore / LiveContainer 等工具侧载到 iOS 26 真机的步骤说明，以及签名/entitlement 注意事项。

- [ ] **步骤 2：全量验证**

- 本地：`node -e "for (const f of ['crypto','time','dedupe','parsers','device-models','analytics-a','analytics-b']) require('./scripts/golden/fixtures/'+f+'.json')"` 全部可解析。
- 推送 `V3` 到 `origin` 后，在 GitHub Actions 查看 `build-ipa.yml`：`xcodebuild test` 全部通过、IPA artifact 产出；若失败按日志修复（常见：黄金字段类型不匹配、`glassEffect` 签名、模拟器名称、GRDB API 差异）。修复后重跑直到绿色。
- 真机侧载 IPA，验证：登录 → 同步 → 今日/趋势/活动/设置显示；随后测试报告导出、通知、HealthKit（如 entitlement 可用）、后台同步（Xcode 无法调试时用 `BGTaskScheduler` 的 `_simulateLaunchForTaskWithIdentifier` 仅调试构建）。

- [ ] **步骤 3：Commit**

```bash
git add README.md docs/sideload.md .github
git commit -m "docs: 开发说明、侧载指南与收尾修复"
```

---

## 规格覆盖检查

| 规格章节 | 对应任务 |
|---|---|
| 工程骨架、Info.plist、entitlements、CI IPA | 1 |
| Crypto 黄金对拍 | 2 |
| Time / Domain / Profile 类型 | 3 |
| Dedupe / SqlCodec | 4 |
| HTTP/Cookie/Passport/STS/Region | 5 |
| OTP 登录、DeviceModels | 6 |
| MiParsers | 7 |
| MiDataClient、SyncEngine、SyncPolicy | 8 |
| Schema、GRDB 数据库、MetricStore、保留 | 9 |
| HeatStress、CoarseLocation、OpenMeteo | 10 |
| Recovery/HealthMonitor/Strain/Energy/TrainingLoad/Travel/Comparison | 11 |
| Sleep/Stress/Fitness/QueryPlanner/DashboardHelpers/DailyOverview/Trends | 12 |
| Keychain/SyncManager/BackgroundSync/Notification/HealthKit | 13 |
| AppContainer/Tab 骨架 | 14 |
| 今日页 | 15 |
| 趋势页、活动页 | 16 |
| 设置页、登录/OTP 界面 | 17 |
| 报告与 PDF | 18 |
| 文档与全量验证 | 19 |

---

## 修订记录（最终审查修复）

- **前台回到活跃增量同步（I1）**：`MiHealthApp` 监听 `scenePhase == .active`，调用 `AppContainer.foregroundDidBecomeActive()`（先重排后台刷新，再 `scheduledSyncIfDue()`）；到期判定与后台任务共用 `SyncPolicy.isScheduledSyncDue`（最小间隔 5 分钟，同一时刻只跑一次同步）。
- **后台刷新调度生命周期（I2 / I10 / M11）**：`scheduleNext` 为幂等提交（间隔 0 时取消请求），在启动、登录成功、修改同步间隔、前台回到活跃、同步完成、后台任务结束或过期时调用；后台任务过期时取消进行中的同步并重排下一次；同步间隔保存失败时回退 UI 到已持久化值。
- **分析缓存小时桶（I9）**：`AppContainer` 的 `buildDailyOverview` / `buildTrends` 在查询日期为今日时缓存键追加当前小时桶（配合可注入 `now` 时钟），避免跨小时 / 跨天命中旧结果；`AnalyticsCache` 仍按 `dataVersion` 失效。
- **异步分析离开主线程（I6 / M9）**：`buildDailyOverviewAsync` / `buildTrendsAsync` 在后台队列执行计算；`ReportService.renderPDF` 改为 `async` 并在后台队列渲染 PDF。
- **数据版本传播与界面刷新（I7 / I8 / I11 / M6）**：`SyncManager.$dataVersion` 转发到 `AppContainer.objectWillChange`，今日 / 趋势 / 活动 / 报告视图在 `dataVersion` 变化时重新加载；今日 / 活动 / 报告 ViewModel 增加请求代数与日期守卫，报告切换日期时清理旧显示状态。
- **清空健康指标重置游标（I3）**：`clearHealthMetricsAndResetCursor()` 在清空 8 张健康指标表后同时保存空同步状态并清除 `last_mi_user_id`，下次同步重新拉取历史（保留个人资料与登录状态）。
- **报告与通知（I4 / I5 / M7 / M8 / M1）**：`HealthReport` 增加 `sleepNeedMin`、`hrvStatus`、`hrvDeltaPct`；要点按个人睡眠需求与 HRV 7 日状态生成；周报聚合最差雷达状态 / 信号；通知失败与健康去重键相互独立，失败键为错误文本哈希。
- **Apple 健康（M2 / M3）**：8 类写入权限全部授予才视为已授权，授权请求失败不置位；体重样本使用稳定 `HKMetadataKeySyncIdentifier`；集成页增加「去系统设置」入口。
- **Info.plist（M14）**：`UIApplicationSupportsMultipleScenes` 设为 `false`（仅 iPhone 单窗口）。
