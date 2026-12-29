# MiHealth

MiHealth 是一个原生 iOS 26 应用：使用小米账号登录，同步小米手环（小米健康）的健康数据，在本地完成统计分析与报告生成。界面仅提供简体中文。

> **免责声明：** 本项目不是小米官方应用，与小米公司、小米健康/Zepp 无任何关联。仅供个人学习与个人使用，请勿用于商业或医疗用途。

## 项目简介

- **形态：** 纯 Swift 原生 App，SwiftUI + Liquid Glass 界面，仅 iPhone、仅竖屏，最低 iOS 26.0。
- **数据来源：** 通过小米账号（账号密码 / 验证码登录，含图形验证码与 OTP 挑战）访问小米健康接口，拉取心率、睡眠、血氧、压力、静息心率、步数、热量、运动记录、设备型号等数据。
- **数据归属：** 同步数据全部落本地 SQLite（GRDB），凭据存钥匙串；不依赖任何自建服务端。
- **分析能力：** 恢复度、健康雷达、训练负荷（TRIMP / ACWR）、睡眠、压力、能量、心肺适能、天气热应激、多期对比等，统计口径与参考实现（TypeScript）保持一致，并通过黄金向量对拍校验。
- **系统集成：** 本地通知、后台刷新（`BGAppRefreshTask`）、写入 Apple 健康（HealthKit，默认关闭）。
- **分发方式：** 通过 GitHub Actions 构建未签名 IPA，自行签名后侧载到 iOS 26 真机，详见 [`docs/sideload.md`](docs/sideload.md)。

## 功能概览

应用底部为 4 个原生 Tab：**今日**、**趋势**、**活动**、**设置**。

### 今日

日期可切换（前一天 / 后一天 / 今日，不允许越过今天），页面以 Liquid Glass 卡片展示当日总览：

- **恢复度**：评分、区间与 HRV 状态；
- **健康雷达**：静息心率、HRV、夜间血氧、呼吸频率 4 项信号；
- **目标负荷**：当日建议负荷区间（健康雷达出现警示且恢复度已有数据时，建议区间降为 0–25%）；
- **负荷**：训练负荷 / TRIMP、心率曲线与小时步数；
- **睡眠**：评分、时长与需求、睡眠分期图、规律性、夜间心率下降、呼吸、午睡折抵；
- **压力**：均值、峰值、等级、四区间分布、平衡、时间线，以及压力 × HRV 关联；
- **能量**：BMR、活动热量、总热量、步数与步数目标；
- **多期对比**：今日 vs 7 日均值 vs 30 日均值（基线窗口不含目标日当天，9 项指标）；
- 另有**旅行**提示横幅（时区变化时出现）。

今日页支持下拉刷新（触发同步并重新加载），工具栏提供同步按钮与「报告」按钮。

### 趋势

- 范围切换：7 / 14 / 30 / 90 天（默认 30 天）。
- 摘要头：近 N 天概览、HRV 基线、静息心率基线、日均活动热量、日均压力。
- 10 项指标卡（每卡含小折线图、最新值与变化）：恢复度、HRV、静息心率、睡眠评分、睡眠时长、血氧、步数、活动热量、负荷、压力。
- **心肺适能**：VO₂max、评级、体能年龄、实际年龄、校准次数、常模条、逐次训练 VO₂max。
- **压力 × HRV** 关联、**训练负荷**（ACWR 与状态）与**多期对比**卡片。

### 活动

- 最近 90 天的运动记录（去重、按日期倒序），支持按运动分类筛选。
- **本周训练负荷**卡片：有氧分钟与 150 分钟目标、状态、ACWR、本周 TRIMP、急性 7 天 / 慢性 28 天 TRIMP、佩戴天数。
- **运动详情**：平均 / 最大 / 最小心率与心率区间（Z1 热身 – Z5 极限）、训练效果、环境与地形（含温度、湿度）、恢复指标与估算（单次训练 VO₂ 估算、热应激补偿）、SpO₂。

### 设置

- **账号（小米账号）**：登录 / 重新登录 / 退出登录、立即同步；展示脱敏账号、区域、设备型号、同步状态、阶段、上次成功时间、连续失败次数、登录是否过期与错误信息。
  - 登录支持「账号密码」与「验证码登录」两种方式；密码登录遇到图形验证码或 OTP 挑战时按提示继续完成。
- **个人资料**：年龄、性别、身高、体重、最大心率（留空按 Tanaka 公式 `208 − 0.7 × 年龄` 自动估算）、睡眠需求、步数目标。
- **同步**：自动同步间隔（0–1440 分钟，步进 15，默认 60；设为 0 关闭自动同步）、立即同步、同步状态。
- **通知、健康与算法**（位于「集成」分组）：
  - 本地通知开关（默认关闭）；
  - 「写入 Apple 健康」开关（默认关闭）与授权状态；
  - 压力算法：自研模型（`autonomic`，默认）/ 小米原生（`device`）；
  - 天气热应激补偿：手动输入城市级纬度 / 经度（四舍五入到 0.1°，约 11 km），用于匹配 Open-Meteo 历史天气，不请求设备定位。
- **本地数据**（位于「数据」分组）：本地 9 张表条数统计、清空健康指标（保留个人资料与登录状态；会同时重置同步游标，下次同步重新拉取历史数据）、清空全部数据（含账号，同时清除稳定设备 ID）。
- **关于**：版本号（`0.1.0`）。

### 分析报告

从今日页工具栏「报告」进入，可切换**日报**与**周报**（周报为截至所选日期的近 7 天），并前后翻日期：

- 要点摘要、核心指标（13 项）、多期对比、异常雷达、摘要预览图；要点中的睡眠达标按个人睡眠需求（`baseSleepNeedMin` 动态计算）判定，并包含 HRV 7 日状态（平衡 / 偏低 / 偏高等）；
- 一键导出并分享 PDF（A4 595×842，多页分页），临时文件名为 `MiHealth-report-<日期>-<daily|weekly>.pdf`，通过系统分享面板保存、AirDrop 或发送。

### 同步与系统集成

- **初次同步：** 登录后先快速同步 3 天，成功后再回填 60 天。
- **增量同步：** 7 天窗口；自动同步最小间隔 5 分钟；失败退避 5 / 15 / 60 分钟。
- **自动同步：** 由系统后台刷新（`BGAppRefreshTask`，标识 `com.mihealth.app.sync`）与**回到前台时若已到期**触发；后台任务或前台回到活跃时读取同步间隔决定是否到期，最小自动同步间隔 5 分钟。后台刷新请求在 App 启动、登录成功、修改同步间隔、前台回到活跃、每次同步完成、后台任务结束或过期时按当前间隔提交 / 重排（`scheduleNext` 幂等；间隔为 0 时取消请求）。
- **手动同步入口：** 今日页下拉刷新与工具栏同步按钮、同步设置「立即同步」、小米账号页「立即同步」。
- **本地通知**（仅本地通知，无远程推送）：同步失败时发「同步失败」，健康雷达为 `watch` / `alert` 时发「身体异常提醒」；失败与健康提醒分别按各自的键去重（失败键为错误文本哈希，健康键为日期 + 雷达状态），默认关闭，开启时请求通知授权。
- **Apple 健康**（默认关闭）：同步完成后写入睡眠分析、心率、HRV（SDNN）、静息心率、步数、活动能量、距离、体重（个人资料填写体重时）8 类样本；逐类型检查写入授权，未授权 / 不可用 / 无 entitlement 时静默跳过；8 类写入权限全部授予时设置页才显示「已授权」，否则可点「去系统设置」前往系统健康权限页。

## 架构与目录结构

应用采用「纯逻辑核心 + 服务层 + SwiftUI 界面」分层，依赖注入集中在 `AppContainer`（含 LRU 16 项的查询缓存，数据版本变化时失效）。

```
数据流：
小米账号登录 → STS 换取凭据 → 区域发现 → Keychain 存凭据
  → MiSyncEngine 14 路并发拉取（HTTP 并发上限 6；heart_rate、single_heart_rate、sleep、watch_night_sleep、
    watch_daytime_sleep、resting_heart_rate、resting_latest、spo2、stress、single_stress、
    steps、calories、sport_records、device_model）
  → MiParsers 解析 → MetricStore.upsertBatch（GRDB 事务去重合并）→ pruneOldData（数据保留）
  → 可选 Open-Meteo 天气补全 → 分析（Recovery / HealthMonitor / Strain / Sleep / Stress /
    TrainingLoad / Fitness / Energy / Travel / Comparison / DailyOverview / Trends）
  → 界面、报告、本地通知、HealthKit 写入、后台刷新重排
```

```
MiHealth/
├── App/                      MiHealthApp（入口，启动前注册后台任务；前台回到活跃且到期时增量同步）、RootTabView、AppContainer（依赖注入与缓存）
├── Core/                     纯逻辑层（不依赖界面，可单测与黄金对拍）
│   ├── Analytics/            Comparison、DailyOverview、DashboardHelpers、Energy、Fitness、HealthMonitor、
│   │                         QueryPlanner、Recovery、Sleep、Strain、Stress、TrainingLoad、Travel、Trends
│   ├── Crypto/               MiCrypto（SHA1 / SHA256 / MD5、RC4、签名与加密请求）
│   ├── Domain/               Dedupe、DomainTypes、SyncTypes
│   ├── MiClient/             AuthConstants、CookieJar、DeviceModels、MiDataClient、MiHttp、MiParsers、OtpFlow、PassportAuth
│   ├── Storage/              HealthDatabase、MetricStore、ProfileTypes、Schema、SqlCodec
│   ├── Support/              JsMath（jsRound，对齐 JS Math.round 语义）
│   ├── Sync/                 MiSyncEngine（14 路并发拉取与增量游标）、SyncPolicy（到期判定与失败退避）
│   ├── Time/                 TimeUtil
│   └── Weather/              CoarseLocation、HeatStress、OpenMeteo
├── Services/                 BackgroundSync、CredentialStore、HealthKitService、NotificationService、ReportService、SyncManager
├── Features/                 SwiftUI 界面
│   ├── Today/                TodayView / TodayViewModel 与各卡片（GlassCard、RecoveryCard、HealthRadarCard、
│   │                         TargetStrainCard、StrainCard、SleepCard、SleepStagesChart、StressCard、EnergyCard、
│   │                         ComparisonCard、TravelBanner、TodayFormat）
│   ├── Trends/               TrendsView / TrendsViewModel、TrendCharts、CardioFitnessCard、StressHrvCard
│   ├── Activity/             ActivityView / ActivityViewModel、WeeklyLoadCard、WorkoutDetailView
│   ├── Report/               ReportView / ReportViewModel（日报、周报、预览图、PDF 导出）
│   ├── Settings/             SettingsView / SettingsViewModel、MiAccountView、MiLoginView / MiLoginViewModel、
│   │                         ProfileView、SyncSettingsView、IntegrationsView、DataView
│   └── Shared/               ComparisonListView、WorkoutFormat
└── Resources/                Info.plist、MiHealth.entitlements、Assets.xcassets

Tests/MiHealthTests/          28 个 XCTestCase 类、319 个测试方法（含 9 份黄金向量对拍）
scripts/golden/               Node / tsx 黄金向量生成脚本（gen-*.ts）与 fixtures/（9 个 JSON）
docs/                         设计规格与实现计划（docs/superpowers/）及侧载指南（docs/sideload.md）
.github/workflows/            build-ipa.yml（CI：测试 + 未签名 IPA）
project.yml                   XcodeGen 工程定义（不提交 MiHealth.xcodeproj）
```

### 本地存储

- **SQLite 数据库：** `Application Support/MiHealth/mihealth.sqlite`（GRDB，WAL 模式），共 9 张表：
  `kv_store`、`heart_rate_samples`、`resting_hr_daily`、`sleep_sessions`、`spo2_samples`、`stress_samples`、`steps_hourly`、`calories_hourly`、`workouts`。
- **数据保留：** 每次同步写入后调用 `pruneOldData`：高频样本（心率、血氧、压力）保留 155 天，日摘要（静息心率、睡眠、运动、小时步数、小时热量）保留 365 天。
- **钥匙串：** service `com.mihealth.app`，account `mi_credentials_v1`（登录凭据）与 `mi_device_id_v1`（稳定设备 ID），可访问性 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。
- **退出登录：** 清除凭据、本地健康数据与同步状态，但保留稳定设备 ID 供重新登录复用；重新登录时若切换了小米账号，会清空旧账号的本地数据。「清空全部数据」则额外清除稳定设备 ID。

### 设备标识与配置项

| 项目 | 值 |
|---|---|
| Bundle ID | `com.mihealth.app`（测试 target：`com.mihealth.app.tests`） |
| 版本 | `0.1.0`（build 1） |
| 后台刷新任务标识 | `com.mihealth.app.sync`（`BGTaskSchedulerPermittedIdentifiers` 同值） |
| `UIBackgroundModes` | `fetch`、`processing` |
| Entitlements | `com.apple.developer.healthkit = true`、`com.apple.developer.healthkit.access = []` |
| Info.plist 区域 | `CFBundleDevelopmentRegion = zh-Hans`，版本占位 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` |

## 技术栈与约束

- **最低系统：** iOS 26.0（`IPHONEOS_DEPLOYMENT_TARGET = 26.0`），仅 iPhone（`TARGETED_DEVICE_FAMILY = 1`），仅竖屏。
- **语言：** Swift 5 语言模式（`SWIFT_VERSION = 5.0`）。
- **界面：** SwiftUI、Liquid Glass（iOS 26 原生 `Tab`、`.glassEffect(.regular, in: .rect(cornerRadius: 24))`、`.scrollEdgeEffectStyle(.soft, for: .top)`）、Swift Charts。
- **存储与网络：** GRDB.swift 7.x（`from: 7.0.0`，**唯一第三方 SPM 依赖**）；系统框架 Foundation、Combine、UIKit（PDF 渲染与图片）、Security、CryptoKit（`Insecure` 哈希）、BackgroundTasks、UserNotifications、HealthKit，以及 Swift Charts。
- **语言与本地化：** 仅简体中文，界面文案硬编码为中文，不使用 String Catalog / `Localizable.xcstrings`。
- **工程管理：** XcodeGen（`project.yml`）；**不提交** `MiHealth.xcodeproj`、`scripts/golden/node_modules/`、`build/`、`DerivedData/`、`*.ipa`（见 `.gitignore`）。
- **测试：** XCTest（单元测试 + 黄金向量对拍）。
- **CI：** GitHub Actions `macos-latest` + Xcode 26（工作流未固定 Xcode 版本，使用 runner 预装的默认 Xcode；需为 Xcode 26）。
- **统计口径：** 以参考实现（TypeScript）为准，`Math.round(x)` 统一用 `jsRound(x)` 实现；公式、阈值、权重不做自行改动。
- **隐私与安全：** 不打印或记录 `serviceToken` / `passToken` / `ssecurity` / `userId` / `cUserId` / `deviceId` 等敏感字段；凭据只存钥匙串。
- **外部服务：** 小米健康接口（登录、STS、区域发现、数据拉取）；Open-Meteo 历史天气与预报接口（无需 API Key，仅使用手动输入的城市级粗粒度坐标）。

## 本地开发

### 环境要求

- macOS + **Xcode 26**（含 iOS 26 SDK 与 iOS 26 模拟器，如 iPhone 17 Pro）。
- **XcodeGen**：`brew install xcodegen`。
- **Node.js 24 + npm**（仅重新生成黄金向量时需要）。

Windows 上无法编译或运行 Swift 测试，但仍可用 Node 校验 fixtures 或重新生成黄金向量（需要本机有参考项目）。

### 生成工程并打开

```bash
# 仓库根目录
xcodegen generate
open MiHealth.xcodeproj
```

首次打开时 Xcode 会自动解析 GRDB 包；在 Scheme 中选择 `MiHealth`，运行目标选任意 iPhone 模拟器（iOS 26）即可。真机运行需要在 Xcode 的 Signing & Capabilities 中选择自己的开发团队，并留意 HealthKit capability 是否可用（见 [`docs/sideload.md`](docs/sideload.md)）。

### 运行测试

```bash
xcodegen generate
xcodebuild test \
  -project MiHealth.xcodeproj \
  -scheme MiHealth \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

模拟器名称请以 `xcrun simctl list devices available` 中实际存在的 iOS 26 iPhone 模拟器为准。测试包含纯逻辑单测、服务层单测（使用可注入替身）以及 9 份黄金向量对拍；其中 `ReportServiceTests` 会使用 UIKit 的 `UIGraphicsPDFRenderer`，需在模拟器环境运行。

## 黄金向量再生成

`scripts/golden/` 下的 TypeScript 脚本通过 `tsx` 从**参考实现**的 `packages/core/src/index.ts` 导出纯函数，计算固定输入的输出并写入 `scripts/golden/fixtures/<name>.json`；Swift 测试再用 `Golden.load(name)` 读取这些 JSON 逐字段对拍，保证 Swift 移植与参考实现口径一致。

参考实现位于本仓库之外（同一台机器上的另一个只读项目目录），通过环境变量 `MIHEALTH_REF` 指定，**不是本仓库的相对路径**。

### 生成步骤

```bash
cd scripts/golden
npm install

# 逐个生成（推荐显式指定参考项目路径，可写绝对路径，或相对 scripts/golden 的路径）
MIHEALTH_REF=/path/to/reference-project npx tsx gen-crypto.ts

# 或一次运行全部 9 个脚本（不要写成 `npx tsx gen-*.ts`：tsx 只会执行第一个脚本）
for s in gen-*.ts; do MIHEALTH_REF=/path/to/reference-project npx tsx "$s"; done
```

- `MIHEALTH_REF` 省略时默认使用 `../../../miband-pulse`（相对脚本所在目录 `scripts/golden`，即与本仓库同级的 `miband-pulse` 目录）。
- 若设置 `MIHEALTH_REF`，请设为非空的有效路径（相对路径按当前目录 `scripts/golden` 解析；也可使用绝对路径）；设为空字符串会导致找不到参考实现。
- 参考项目需能提供 `packages/core/src/index.ts`（由 Node 24 + tsx 直接加载，无需先构建）。

### 输出与对拍

- 输出目录：`scripts/golden/fixtures/`，共 9 个 JSON：

  | 文件 | 生成脚本 | 对拍内容 |
  |---|---|---|
  | `crypto.json` | `gen-crypto.ts` | 哈希、RC4、签名与加密请求 |
  | `time.json` | `gen-time.ts` | 时区日期格式化与日期偏移 |
  | `profile.json` | `gen-profile.ts` | 用户档案默认值、补丁与归一化 |
  | `dedupe.json` | `gen-dedupe.ts` | 数据去重与合并（心率、睡眠、运动等） |
  | `parsers.json` | `gen-parsers.ts` | 小米接口原始数据解析 |
  | `device-models.json` | `gen-device-models.ts` | 设备型号清单、清洗与解析 |
  | `weather.json` | `gen-weather.ts` | 粗粒度坐标、露点、热应激、天气匹配与抓取 |
  | `analytics-a.json` | `gen-analytics-a.ts` | 恢复度、健康雷达、负荷、睡眠、压力、训练负荷、对比等 |
  | `analytics-b.json` | `gen-analytics-b.ts` | 每日总览、趋势、心肺适能等端到端纯函数结果 |

- Swift 侧：`Tests/MiHealthTests/GoldenTestSupport.swift` 中的 `Golden.load(_:)` 以 `#filePath` 上溯 3 层定位 `scripts/golden/fixtures/<name>.json`；`Golden.assertClose` 默认容差 `1e-9`，黄金对拍主要使用 `accuracy: 1e-9`（少量附加断言使用 `1e-4` / `1e-12` 或精确相等）。`GoldenTestSupport.swift` 是支持文件，不是测试类。
- 重新生成后请运行 `xcodebuild test` 确认对拍通过；fixtures 与代码一起提交。当前 9 个 fixtures 由上述脚本生成，与仓库中已提交版本一致（重复生成不应产生 diff）。

### 本地校验 fixtures（任意平台）

```bash
# 仓库根目录：确认 9 个 fixtures 均为合法 JSON
node -e "const fs=require('fs'); for (const f of ['crypto','time','profile','dedupe','parsers','device-models','weather','analytics-a','analytics-b']) { const p='./scripts/golden/fixtures/'+f+'.json'; JSON.parse(fs.readFileSync(p,'utf8')); console.log('OK', f); }"
```

## CI：构建未签名 IPA

GitHub Actions 工作流 `.github/workflows/build-ipa.yml` 负责测试并产出未签名 IPA。

### 触发方式

- `push` 到 `V3` 分支；
- 针对 `V3` 的 `pull_request`；
- 手动触发（`workflow_dispatch`）。

### 工作流步骤

1. 检出代码（`actions/checkout@v4`）；
2. `brew install xcodegen`；
3. `xcodegen generate`；
4. 自动选择一个 iOS 26 及以上的 iPhone 模拟器（`xcrun simctl list devices available`）；
5. 运行单元测试：`xcodebuild test -project MiHealth.xcodeproj -scheme MiHealth -destination "platform=iOS Simulator,name=<模拟器>" -derivedDataPath build -resultBundlePath TestResults.xcresult CODE_SIGNING_ALLOWED=NO`；
6. 上传测试结果（`if: always()`，artifact 名称 `mihealth-test-results`，路径 `TestResults.xcresult`，文件不存在时忽略）。测试失败时也会上传，便于下载 `.xcresult` 排查；
7. 构建未签名 Release（`-configuration Release -sdk iphoneos -destination 'generic/platform=iOS'`，并关闭代码签名：`CODE_SIGNING_ALLOWED=NO`、`CODE_SIGNING_REQUIRED=NO`、`CODE_SIGN_IDENTITY=""`、`AD_HOC_CODE_SIGNING_ALLOWED=NO`）；
8. 打包：将 `build/Build/Products/Release-iphoneos/MiHealth.app` 放入 `Payload/`，用 `zip -r -y artifacts/MiHealth-unsigned.ipa Payload` 生成 IPA；
9. 上传 IPA：artifact 名称 **`mihealth-ipa`**，路径 `artifacts/MiHealth-unsigned.ipa`，`if-no-files-found: error`。

> 测试步骤失败时不会继续构建和上传 IPA；这是预期行为。测试结果 artifact 独立上传，不受影响。

### 下载 IPA

**网页方式：**

1. 打开仓库的 **Actions** 页面，选择最近一次成功的 **Build Unsigned IPA** 运行；
2. 在运行详情页底部 **Artifacts** 区域点击 **`mihealth-ipa`** 下载（得到 `mihealth-ipa.zip`）；
3. 解压后得到 `MiHealth-unsigned.ipa`（测试结果在 `mihealth-test-results` artifact 中，按需下载）。

**命令行（GitHub CLI）：**

```bash
# 查看最近的运行及状态
gh run list --workflow build-ipa.yml --limit 10

# 下载指定运行的 IPA artifact（在仓库目录内执行可省略 -R）
gh run download <run-id> -n mihealth-ipa -D ./ipa-download

# 解压/下载后得到 ./ipa-download/MiHealth-unsigned.ipa
```

`gh run download` 会自动解压 artifact 包；若网页下载的 zip 解开后是目录，其内即为 `MiHealth-unsigned.ipa`。可用 `unzip -l MiHealth-unsigned.ipa` 确认包含 `Payload/MiHealth.app`。

该 IPA 未签名，不能直接安装到真机，需要使用自己的 Apple ID 重新签名后侧载；完整步骤与签名 / entitlement 注意事项见 [`docs/sideload.md`](docs/sideload.md)。

## 已知限制

- **侧载时 HealthKit entitlement 可能不可用。** 未签名 IPA 经第三方工具用免费 Apple ID 签名时，HealthKit capability / entitlement 可能丢失或无法授权；此时「写入 Apple 健康」会静默跳过，设置页授权状态显示“此设备不支持健康数据”或“未授权”，不影响核心功能。
- **仅简体中文。** 无多语言与本地化资源。
- **最低 iOS 26.0、仅 iPhone、仅竖屏。** 不支持 iPad 适配与横屏。
- **未签名 IPA 需自签。** 免费 Apple ID 签名的应用 7 天到期，需要重新签名；同时安装数量受 Apple 限制。App Store 未上架。
- **自动同步触发时机受系统限制。** 自动同步由系统后台刷新（实际触发时机由系统决定：低电量模式、关闭“后台 App 刷新”、近期未使用等情况可能延迟或跳过）与前台回到活跃时若已到期共同决定；没有前台定时轮询。设置页「同步设置」中的同步间隔同时用于后台刷新最早开始时间与到期判定，设为 0 可关闭自动同步（同时取消已提交的后台刷新请求）；手动入口始终可用。
- **无远程推送。** 仅本地通知（同步失败、身体异常提醒），默认关闭。
- **报告类型有限。** 仅日报与周报，不支持任意日期区间报告；PDF 使用系统字体绘制。
- **天气为手动城市坐标。** 不请求设备定位，需手动输入约 0.1°（约 11 km）的经纬度；天气数据来自 Open-Meteo（无 API Key），仅在符合条件的户外运动上做热应激估算。
- **App 图标为空占位。** `Assets.xcassets/AppIcon.appiconset` 目前不含图标图片，安装后可能显示系统默认样式图标。
- **数据依赖小米接口。** 登录与数据拉取遵循小米健康接口协议，若官方接口或风控策略变更，同步可能失败（界面会显示中文错误提示并按策略重试 / 退避）。
- **本地数据库未加密。** 健康数据存放在 App 沙盒内的 SQLite 中；敏感登录凭据存于钥匙串（`AfterFirstUnlockThisDeviceOnly`）。

## 文档

- [`docs/sideload.md`](docs/sideload.md)：下载未签名 IPA、AltStore / SideStore / Sileo / TrollStore / LiveContainer 侧载步骤、签名与 entitlement 注意事项、真机验证清单。
- [`docs/superpowers/specs/2026-12-28-mihealth-ios26-design.md`](docs/superpowers/specs/2026-12-28-mihealth-ios26-design.md)：设计规格。
- [`docs/superpowers/plans/2026-12-28-mihealth-ios26.md`](docs/superpowers/plans/2026-12-28-mihealth-ios26.md)：实现计划与验证约定。

## 免责声明

本项目为非官方的个人项目，与小米公司及小米健康 / Zepp 无任何关联。项目中的接口协议、算法口径与数据结构参考第三方开源实现，仅用于个人学习与个人数据查看；请遵守小米账号服务条款及所在地法律法规。健康分析结果仅供参考，不构成医疗建议或诊断依据。
