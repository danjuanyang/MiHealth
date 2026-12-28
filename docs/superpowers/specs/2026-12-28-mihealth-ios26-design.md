# MiHealth iOS 26 原生 App 设计规格

日期：2026-12-28
分支：`V3`（孤立分支，不继承 `main` / `ios-jscore-lite` 历史）
参考：`D:\Projects\MiHealth\miband-pulse`（只读参考，不照搬 UI/工程结构）

## 1. 目标

纯 Swift 原生 iOS 26 应用（SwiftUI + Liquid Glass 控件，最低部署版本 iOS 26.0）：

1. 登录小米账号（账号密码 + 验证码 87001；邮箱/手机 OTP 登录）。
2. 同步并本地存储小米手环数据（14 路云端数据流）。
3. 本地统计分析与可视化报告：4 个 Tab（今日、趋势、活动、设置）+ 报告导出。
4. 统计口径与参考项目 `packages/core/src/analytics/` 保持逐字节一致（三层权威清单：指标维度、时间维度、对比维度）。
5. 系统集成：本地通知、后台同步（BGAppRefreshTask）、HealthKit 写入。

## 2. 约束

- 平台：iOS 26.0+，仅 iPhone；无 Mac 开发机，通过 GitHub Actions（`macos-latest` + Xcode 26）构建未签名 IPA，侧载到 iOS 26 真机测试。
- 语言：界面仅简体中文（String Catalog 结构保留本地化扩展能力）。
- 工程生成：XcodeGen `project.yml`（仓库不提交 `.xcodeproj`）。
- 存储：GRDB.swift（SQLite），表结构与参考项目 8 张指标表 + `kv_store` 对齐。
- 凭据：Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）。
- 依赖最小化：仅 GRDB.swift 一个第三方 SPM 包；图表用 Swift Charts，HealthKit/BackgroundTasks/UserNotifications 用系统框架。
- 不读取、不合并其他分支内容；所有工作在 `V3` 分支。

## 3. 架构

```
MiHealth/
  App/            MiHealthApp.swift、RootTabView、AppContainer（DI）
  Core/
    Crypto/       SHA1/SHA256/MD5（纯 Swift 或 CryptoKit 包装）、SkippedRC4、MiCrypto
    MiClient/     MiHttpTransport（URLSession）、SimpleCookieJar、PassportLogin、OtpFlow、
                  StsExchange、RegionDiscovery、MiDataClient、MiParsers、DeviceModels
    Sync/         MiSyncEngine、SyncPolicy
    Storage/      HealthDatabase（GRDB）、Schema、SqlCodec、MetricStore、Retention
    Domain/       DomainTypes、Dedupe
    Time/         TimeUtil
    Weather/      HeatStress、CoarseLocation、OpenMeteo
    Analytics/    Recovery、HealthMonitor、Strain、Sleep、Stress、TrainingLoad、Fitness、
                  Energy、Travel、Comparison、QueryPlanner、DashboardHelpers、DailyOverview、Trends
  Services/       CredentialStore、SyncManager、BackgroundSync、NotificationService、HealthKitService、ReportService
  Features/
    Today/        TodayView、RecoveryCard、HealthRadarCard、StrainCard、SleepCard、StressCard、EnergyCard、ComparisonCard、TravelBanner
    Trends/       TrendsView、TrendCharts、CardioFitnessCard、StressHrvCard
    Activity/     ActivityView、WorkoutDetailView、WeeklyLoadCard
    Settings/     SettingsView、MiAccountView、ProfileView、SyncSettingsView、IntegrationsView、DataView
    Report/       ReportView、PDFReportRenderer
  Resources/      Assets.xcassets、Info.plist、MiHealth.entitlements、zh-Hans.lproj
Tests/
  MiHealthTests/  纯逻辑单测（AnalyticsGoldenTests、CryptoGoldenTests、ParserGoldenTests、
                  StorageTests、SyncPolicyTests、TimeUtilTests、DedupeTests）
  MiHealthUITests 冒烟（可选）
scripts/golden/   生成黄金向量的 Node 脚本（开发期用，不打包进 App）
.github/workflows/build-ipa.yml
project.yml
```

分层规则：`Core` 为纯逻辑（无 UI、无单例）；`Services` 封装系统能力与 Core；`Features` 只依赖 Services/Core 的公开接口。依赖方向单向：Features → Services → Core。

## 4. 数据流

1. 登录：`PassportLogin.loginWithPassword` 或 `OtpFlow.sendEmailOtp → verifyEmailOtp` → `exchangeAuthObject` → `StsExchange.followStsRedirects` 获得 `serviceToken/ssecurity/passToken/deviceId/userId/cUserId/region` → `RegionDiscovery.discoverRegion` 校正区域 → `CredentialStore` 写入 Keychain。
2. 同步：`SyncManager.sync(phase)` → `MiSyncEngine.pullMiFitnessWithAutoRefresh`（14 路并发：heart_rate、single_heart_rate、sleep、watch_night_sleep、watch_daytime_sleep、resting_heart_rate、resting_latest、spo2、stress、single_stress、steps、calories、sport_records、device_model）→ `MiParsers` 解析 → `MetricStore.upsertBatch`（GRDB 事务，去重合并）→ `pruneOldData`（155 天高频 / 365 天日摘要）→ 可选 Open-Meteo 天气补全 → 触发通知/HealthKit 写入/界面刷新。
3. 计算：`DailyOverviewBuilder.build(targetDate)` 与 `TrendsBuilder.build(days, endDate)` 从 `MetricStore` 读取并按参考项目相同路径计算；结果缓存按 `dataVersion` 失效。
4. 后台：`BGAppRefreshTask` 判定 `isScheduledSyncDue` → 增量同步（无唤醒时等待下一次系统调度）；前台回到活跃时若过期也执行一次增量同步。
5. 通知：同步成功后若 `HealthMonitor.status` 为 `watch/alert`，或同步失败/登录过期，发送本地通知；对相同日期+状态去重。
6. HealthKit：同步完成后写入 `HKQuantityType` 睡眠分析、心率、HRV(SDNN)、静息心率、步数、活动能量、距离、体重（如有）。运行时 `HKHealthStore.isHealthDataAvailable()` + 授权状态检查；未授权或无 entitlement 时静默降级，设置页显示状态。

## 5. 口径一致性保证

- `scripts/golden/` Node 脚本加载参考项目 `packages/core/src/index.ts`（`tsx`），对每个纯函数生成多组确定性输入 + 期望输出 JSON（覆盖正常、边界、空数据、跨时区、夏令时、异常值）。
- Swift 单测 `AnalyticsGoldenTests` 读取同一份 JSON 并逐字段断言（数值容差 1e-9；舍入必须完全相同）。
- 覆盖模块：Crypto（sha1/sha256/md5/SkippedRC4/buildEncryptedRequest/decryptMiResponse/computeClientSign）、Parsers（8 个 parse*）、Domain Dedupe、TimeUtil、Recovery、HealthMonitor、Strain、Sleep（含 sleepNeed/regularity/hrDip/breathStatus/analysis）、Stress（autonomic/calculateDailyStress/resolveDailyStress/correlation）、TrainingLoad、Fitness、Energy、Travel、Comparison、QueryPlanner、DailyOverview（computeDailyOverview 全量）、Trends（computeTrends 全量）、Weather HeatStress、DeviceModels。
- 类型与枚举命名使用 Swift 习惯（蛇形 JSON 字段在 golden 中用 Codable `CodingKeys` 映射），但字段语义和取值集合必须与参考完全一致。

## 6. 界面（4 Tab + 报告）

- **今日**：日期切换（左右滑动/日期选择）；恢复度大环（分数/区间/HRV 30%/RHR 25%/睡眠 25% 权重分解 + 低血氧惩罚 + 7 日 HRV 状态）；身体异常雷达 4 项（正常/留意/建议减量 + 警示日目标负荷锁定 0–25%）；目标负荷条；心血管负荷（TRIMP、1–5 区间、15 分钟离腕保护、心率+每小时步数叠加曲线）；睡眠（结构柱状/分期、效率、入睡/起床、午睡折抵、睡眠需求、入睡耗时、夜醒、规律指数、夜间心率下降、呼吸率/质量）；压力（全天曲线、等级、压力×HRV 关联）；能量（BMR/活动/总热量）；步数/活动热量；行程横幅；今日 vs 7 天 vs 30 天 9 项对比。无数据用 `ContentUnavailableView`。
- **趋势**：7–90 天范围；指标卡片（恢复度、HRV、静息心率、睡眠、血氧、步数、活动热量、负荷、压力）；VO₂max、体能年龄、跑步有氧效率；压力×HRV 关联；本周 vs 上周负荷；多期对比。
- **活动**：按类型筛选的运动列表；运动详情（时长/距离/配速/心率区间/训练效果/天气/海拔）；每周有氧目标（Z2+ 150 分钟）；ACWR 状态；运动内 VO₂ 估算。
- **设置**：小米账号（登录/退出/重新同步）；个人资料（年龄/性别/身高/体重/最大心率/睡眠需求/步数目标）；同步（间隔 0–1440、立即同步、状态/错误、失败重试退避）；压力源（自研 autonomic / 小米 device）；天气热应激开关 + 粗粒度城市（0.1°）；通知开关；HealthKit 开关；本地数据管理（清空健康指标/清空全部）；关于（版本）。
- **报告**：今日报告 / 周报 / 区间报告，页面内展示 + `ImageRenderer` 生成 PDF + `ShareLink` 分享导出。
- Liquid Glass：`TabView` 原生标签栏、`.glassEffect(_:in:)`、`GlassEffectContainer`、`.buttonStyle(.glass)` / `.glassProminent`、`.scrollEdgeEffectStyle(.soft, for: .top)`、`NavigationStack`、卡片圆角与材质统一。

## 7. 同步与错误处理

- 增量窗口：`sinceSec` 为最后成功同步时间；高频流 `sinceSec - 6h`；`lastHrDataSec` 丢失时回退到 `lastHrDataSec - 6h`；步数/热量按本地整点对齐；低频流最小 48h 窗口；首次同步默认 60 天回填（可配置 3 天快速首同步 + 60 天回填）。
- 并发上限 6；网络瞬断 3 次重试（指数退避 + 抖动，429 Retry-After 尊重）。
- `401/403`/登录失效：抛 `MiAuthExpiredError` → 用 `passToken` `refreshSession` → 重试一次；失败则标记 `authExpired` 并暂停自动同步，通知用户重新登录。
- 首次全量同步返回零记录时探测全部 6 个区域分片并迁移。
- 失败退避：5 分钟 → 15 分钟 → 60 分钟；`isScheduledSyncDue` 判定是否到点。
- 卡片级错误：单卡片计算失败不影响其他卡片。

## 8. 测试

- 单元测试：黄金向量对拍（Core 全部纯函数）、SyncPolicy、TimeUtil、Dedupe、Storage（内存 GRDB：upsert 合并/去重/保留/读写）。
- 登录/同步流程：注入 `MiHttpTransport` 模拟，覆盖密码登录成功/验证码/OTP/STS 跳转/region 探测/refreshSession/重试/错误码。
- 无 Mac 环境：本地无法编译 Swift，测试在 GitHub Actions `macos-latest` 上 `xcodebuild test`（iOS Simulator）执行；本地用 Node 校验黄金向量生成脚本本身正确。
- CI：`build-ipa.yml` 在 push/PR/手动触发时：`xcodegen generate` → `xcodebuild test` → `xcodebuild build`（未签名，Release, iphoneos）→ 打包 IPA → 上传 artifact。

## 9. 非目标 / 限制

- 不搭建服务端；多用户/多设备同步不在范围内。
- 不实现 Android。
- HealthKit 在未签名 IPA 侧载场景下可能因缺少 entitlement 无法授权；应用运行时降级处理，不影响核心功能。
- 不做 iCloud 备份/同步。

## 10. 里程碑

M0 骨架+CI；M1 Crypto；M2 登录；M3 同步与解析；M4 存储；M5 统计内核；M6 服务（密钥链/同步管理/后台/通知/HealthKit）；M7 UI；M8 报告与收尾。
