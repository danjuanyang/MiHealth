# 侧载指南（iOS 26 真机）

本文说明如何从 GitHub Actions 下载未签名 IPA，用自己的 Apple ID 重新签名后安装到 iOS 26 真机，并给出签名 / entitlement 注意事项与真机验证清单。

> **提醒：** MiHealth 是非官方个人项目，仅供个人使用。请使用自己的 Apple ID 签名，并遵守 Apple 开发者协议与小米账号服务条款。本文不包含任何账号、凭据或签名证书。

## 1. 获取未签名 IPA

### 前置条件

- 最近一次 **Build Unsigned IPA** 工作流运行成功（push `V3`、针对 `V3` 的 pull request，或 Actions 页面手动 `workflow_dispatch`）。
- 该次运行包含两个 artifact：
  - `mihealth-ipa` → `MiHealth-unsigned.ipa`（安装包）；
  - `mihealth-test-results` → `TestResults.xcresult`（测试结果，可选下载，用于排查测试失败）。

### 方式 A：网页下载

1. 打开仓库的 **Actions** 页面，进入最近一次成功的 **Build Unsigned IPA** 运行；
2. 滚动到运行详情页底部 **Artifacts** 区域；
3. 点击 **`mihealth-ipa`** 下载（浏览器得到 `mihealth-ipa.zip`）；
4. 解压后得到 **`MiHealth-unsigned.ipa`**。

### 方式 B：GitHub CLI（`gh`）

```bash
# 查看最近的运行（拿到 run-id）
gh run list --workflow build-ipa.yml --limit 10

# 下载指定运行的 IPA artifact 到 ./ipa-download
gh run download <run-id> -n mihealth-ipa -D ./ipa-download

# 查看该运行的测试结果 artifact（可选）
gh run download <run-id> -n mihealth-test-results -D ./test-results
```

在仓库目录内执行时可省略 `-R <owner>/<repo>`。`gh run download` 默认会把 artifact 内容解压到目标目录；网页下载的 zip 解开后，其内同样是 `MiHealth-unsigned.ipa`。

### 检查 IPA

```bash
ls -lh MiHealth-unsigned.ipa
unzip -l MiHealth-unsigned.ipa | head -20
# 应能看到 Payload/MiHealth.app/ 及其可执行文件、Info.plist 等
```

该 IPA **未签名**，直接拖入设备或使用签名工具时需先重签。

## 2. 选择侧载方式

不同工具的能力与对 iOS 26 的支持程度差异较大，**请以各工具官方文档和其声明的支持系统版本为准**；下面按「推荐程度 / 限制」说明，不保证任何第三方工具在某一 iOS 26 具体版本上可用。

| 工具 | 是否需要 Apple ID 重签 | 典型限制 | 适用场景 |
|---|---|---|---|
| **AltStore / AltStore Classic** | 是（自己的 Apple ID） | 免费账号 7 天到期需刷新；同时安装数受限；需要电脑配合（AltServer）或同一 Wi-Fi | 最通用的个人侧载方式 |
| **SideStore** | 是（自己的 Apple ID） | 使用本机生成的证书 / 配对文件；免费账号 7 天到期需刷新；依赖其配套电脑端工具与开发者模式 | 希望在设备上自刷新、减少电脑依赖 |
| **Sileo / Zebra** | 否（走越狱源） | 面向**已越狱**设备；如果 IPA 是未签名包，需由越狱环境提供的签名 / 注入机制安装，或改用支持未签名包的工具 | 已越狱设备 |
| **TrollStore** | 否 | 依赖可被利用的系统漏洞，通常只支持**特定旧版 iOS**；iOS 26 一般不在其支持范围内（以官方发布说明为准） | 仅限其明确支持的固件版本 |
| **LiveContainer** | 是（宿主应用需先签名安装） | 作为容器运行多个应用，本身需要先安装；未签名 IPA 仍需先签名或由容器处理，授权 / Keychain / HealthKit 行为可能与独立安装不同 | 需要多开或临时试装 |

**建议：** 若只是要在 iOS 26 真机上使用，优先使用 **AltStore** 或 **SideStore** 配合自己的 Apple ID 重新签名 `MiHealth-unsigned.ipa`。Sileo / TrollStore / LiveContainer 仅在设备环境与工具支持的前提下考虑，并自行确认对 iOS 26 的兼容性。

## 3. 用 AltStore / SideStore 侧载（推荐）

以下为通用流程示意，具体按钮名称与版本要求以工具官方说明为准。

### 3.1 准备

- 一台电脑（macOS 或 Windows），安装 AltServer（AltStore）或 SideStore 配套的电脑端组件；
- 手机上安装好 AltStore / SideStore（首次安装通常也需要通过电脑完成）；
- 在 iPhone「设置 → 隐私与安全性」中开启**开发者模式**（Developer Mode），并重启确认；
- 自己的 Apple ID（免费账号即可；如开启双重认证，需准备应用专用密码或按工具提示登录）；
- 同一 Apple ID 下不要超过免费账号允许的侧载数量，否则会提示达到上限。

### 3.2 导入并重签

- **AltStore：** 在电脑上让 AltServer 发现设备 → 在手机 AltStore 的「My Apps」中点击 **+** → 选择 `MiHealth-unsigned.ipa` → 输入 Apple ID 与密码完成签名并安装。
- **SideStore：** 将 `MiHealth-unsigned.ipa` 传到手机（隔空投送、iCloud Drive 或文件 App）→ 在 SideStore 中通过 **+** / 导入安装，使用本机已配置的 Apple ID 证书签名。

### 3.3 刷新与后台刷新

- 免费 Apple ID 签名的应用 **7 天到期**，需在到期前用同一工具刷新（AltStore 可通过电脑 / 同一 Wi-Fi 自动刷新；SideStore 可在设备上刷新）；
- 刷新需要保持同一 Apple ID，且重签后应用数据通常保留；
- 侧载应用的**后台 App 刷新**由系统按常规策略调度，但可能受到低电量模式、后台刷新总开关、使用频率影响。

### 3.4 Bundle ID 冲突

- 应用 Bundle ID 固定为 `com.mihealth.app`。若同一设备上已安装另一个 `com.mihealth.app`（例如你自己用 Xcode 直接部署的版本），签名工具会报冲突；
- 处理方式：先删除已安装的旧版本再侧载；或在 `project.yml` 中修改两处 target 的 `PRODUCT_BUNDLE_IDENTIFIER`（应用如改为 `com.example.mihealth`，测试 target 改为对应 `<新 Bundle ID>.tests`）后重新 `xcodegen generate` 并让 CI 重新构建（或在 Xcode 工程的 Signing & Capabilities 中改）。注意：修改 Bundle ID 后，钥匙串中的旧凭据与本地数据不会自动迁移，需要重新登录；健康数据授权也需重新确认。

## 4. 签名与 entitlement 注意事项

### 4.1 未签名 IPA 必须用自己的 Apple ID 重签

工作流产出的 IPA 没有签名，不能直接安装。使用 AltStore / SideStore 或其他签名工具时，等于用你的 Apple ID 生成的开发证书对 `MiHealth.app` 重签；证书与描述文件由工具自动处理。

### 4.2 HealthKit entitlement

- 工程原始配置（`MiHealth/Resources/MiHealth.entitlements`）仅包含：
  - `com.apple.developer.healthkit = true`
  - `com.apple.developer.healthkit.access = []`
- 免费 Apple ID 的个人开发团队通常**无法**为第三方 Bundle ID 启用 HealthKit capability，重签时该 entitlement 可能被工具剥离或系统拒绝授权。此时：
  - 应用不会崩溃：`HealthKitService` 在不可用 / 未授权时静默跳过写入；
  - 设置 → 集成 → Apple 健康 的「授权状态」会显示“此设备不支持健康数据”或“未授权”；
  - 核心功能（同步、分析、报告、通知）不受影响。
- 若你拥有付费开发者账号并希望启用 HealthKit：建议本地用 Xcode 打开工程，在 Signing & Capabilities 中选择自己的团队并添加 HealthKit capability，然后直接安装到真机调试；这样 entitlement 与签名一致，授权才可能成功。

### 4.3 Background Modes（后台刷新）

- Info.plist 声明了 `UIBackgroundModes = [fetch, processing]` 与 `BGTaskSchedulerPermittedIdentifiers = [com.mihealth.app.sync]`；
- 这两项是 Info.plist 声明，**不需要单独的 entitlement**；但免费账号重签时若工具改写 Info.plist 或描述文件受限，后台刷新仍可能被系统限制或不触发。
- 后台同步任务标识为 `com.mihealth.app.sync`，注册与调度由 `BackgroundSync` 完成。系统只在认为合适时拉起，不保证按你设置的间隔准时执行。

### 4.4 推送通知

- 应用**没有远程推送**（无 `aps-environment` entitlement，也不依赖 APNs），只使用本地通知（`UNUserNotificationCenter`）；
- 本地通知只需要用户在系统弹窗中允许通知权限，与开发者账号 / 描述文件无关；若未授权，可在「设置 → 集成 → 通知、健康与算法」点击「去系统设置」开启。

### 4.5 Keychain

- 凭据写入钥匙串时使用 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（不随备份迁移到其他设备）；
- 重签或卸载重装后，旧钥匙串条目通常会被清除，需要重新登录小米账号；
- 使用 LiveContainer 等容器工具时，钥匙串访问组可能被隔离，登录状态与普通独立安装的表现可能不同。

### 4.6 其他

- **描述文件有效期：** 免费账号 7 天，付费账号更长；过期后应用无法启动，需重新签名安装（数据通常保留）；
- **设备数量限制：** 免费账号每年可注册的设备数有限；
- **不要使用来源不明的 IPA 或签名服务：** 请只使用本仓库工作流产出的 `MiHealth-unsigned.ipa` 并用自己的账号签名；
- **版本：** 应用最低 iOS 26.0，仅支持 iPhone；请确认设备已升级到 iOS 26 且非 iPad。

## 5. 真机验证清单

安装启动后，建议按以下顺序验证；每项记下结果，异常时附上现象（不要记录账号、密码、token 等敏感信息）。

### 5.1 登录

- [ ] 设置 → 小米账号 →「登录小米账号」（或账号页的「重新登录」），选择「账号密码」或「验证码登录」；
- [ ] 账号密码模式：输入邮箱 / 手机号与密码；若小米返回图形验证码，输入图片字符后重新提交；若返回 OTP 挑战，按提示发送并输入验证码；
- [ ] 验证码登录模式：发送验证码 → 输入 6 位验证码 → 登录；
- [ ] 登录成功后自动开始初始同步（先快速 3 天，成功后再回填 60 天）；小米账号页显示脱敏账号、区域、设备型号与同步状态。

### 5.2 同步

- [ ] 今日页下拉刷新 / 点击同步按钮可触发「立即同步」；同步完成后状态变为成功、上次成功时间更新；
- [ ] 同步失败（如断网、账号过期）时界面显示中文错误，连续失败次数增加，并按 5 / 15 / 60 分钟退避；
- [ ] 「登录已过期」时按提示重新登录。

### 5.3 各 Tab 显示

- [ ] **今日：** 恢复度、健康雷达、目标负荷、负荷（含心率 / 小时步数图）、睡眠（分期图）、压力、能量、多期对比卡片正常渲染，日期可前后切换且不能越过今天；跨时区后出现旅行提示横幅；
- [ ] **趋势：** 7 / 14 / 30 / 90 天切换，10 项指标卡、心肺适能、压力 × HRV、训练负荷、多期对比正常显示；
- [ ] **活动：** 最近 90 天运动列表、分类筛选、本周训练负荷卡片；点开运动可看心率区间、训练效果、环境与地形、恢复估算、SpO₂；
- [ ] **设置：** 账号、个人资料、同步、集成、数据、关于各页可进入并保存；个人资料修改后今日 / 趋势的数字随之变化。

### 5.4 报告导出

- [ ] 今日页工具栏「报告」打开分析报告；切换日报 / 周报、前后翻日期；
- [ ] 要点摘要、核心指标、多期对比、异常雷达、预览图正常显示；
- [ ] 点击「分享 / 导出 PDF」或工具栏分享按钮，系统分享面板可保存到「文件」、AirDrop 或发送；PDF 为多页 A4，中文与表格正常显示。

### 5.5 本地通知

- [ ] 设置 → 集成 → 打开「本地通知」，允许系统通知权限；
- [ ] 制造一次同步失败（如飞行模式下手动同步），应收到「同步失败」本地通知；
- [ ] 健康雷达为 `watch` / `alert` 时（如夜间血氧等信号异常），同步完成后应收到「身体异常提醒」；失败提醒与健康提醒分别按各自的去重键判断（失败键为错误文本哈希，不存明文；健康键为日期 + 雷达状态），同一键不重复提醒，与上一次同类提醒的键不同则会提醒，两类提醒互不影响；
- [ ] 关闭开关后不再发送；未授权时可在集成页点击「去系统设置」开启。

### 5.6 HealthKit（如 entitlement 可用）

- [ ] 设置 → 集成 → 打开「写入 Apple 健康」，弹出写入授权；需 8 类写入权限全部授予才显示「已授权」，缺任一类显示「未授权」并可点「去系统设置」前往系统健康权限页补授；
- [ ] 同步后打开系统「健康」App，检查睡眠分析、心率、HRV、静息心率、步数、活动能量、距离、体重（个人资料填写体重时）是否出现 MiHealth 来源的数据；
- [ ] 若无权限 / 无 entitlement：应用不崩溃，授权状态显示“此设备不支持健康数据”或“未授权”，同步与分析不受影响。

### 5.7 后台同步（仅调试构建）

自动同步由 `BGAppRefreshTask`（标识 `com.mihealth.app.sync`）与**从后台切回前台且已到期**触发，系统不保证后台任务立即执行。**仅调试构建**（Xcode 本地运行 Debug scheme）可用 LLDB 模拟系统拉起后台任务，验证到期判定、同步与重新调度：

1. 在 Xcode 中 Debug 运行 App 到真机或模拟器（模拟器无法验证真实后台调度时机，但可验证任务逻辑）；在 `BackgroundSync.handle(task:)` 处下断点；
2. 让 App 进入后台（Home 或锁屏），在 Xcode 的 LLDB 控制台执行（以下命令为 Apple 文档中的调试方法；符号与参数以所用 Xcode 版本为准）：

   ```text
   e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.mihealth.app.sync"]
   ```

3. 恢复运行后应命中 `handle(task:)`：若距上次成功同步已达到设定的同步间隔（且未处于失败退避 / 登录过期），执行一次「后台同步」；完成后重新提交下一次 `BGAppRefreshTaskRequest`；
4. 若同步间隔为 0（关闭自动同步），`scheduledSyncIfDue` 直接返回不执行；下一次 `scheduleNext` 时会取消已提交的请求（修改间隔为 0 时立即取消）；
5. 从后台切回前台（不经过后台任务）：若距上次同步已达到同步间隔，会自动执行一次到期增量同步并重新提交后台刷新请求；未到期则只重排后台刷新、不触发同步；切到后台后长时间未同步时也应验证这一路径。

说明：

- `_simulateLaunchForTaskWithIdentifier:` 是私有调试接口，**只在调试构建的调试器附加时有效**；Release / 侧载 IPA 无法使用，也不能在 Xcode 未附加调试器时触发；
- 后台刷新请求在 App 启动、登录成功、修改同步间隔、前台回到活跃、每次同步完成、后台任务结束或过期时按当前间隔提交 / 重排（`scheduleNext` 幂等，同标识覆盖旧请求；间隔为 0 时取消）；后台任务过期（系统回收）时会取消进行中的同步并重新调度下一次；
- 前台回到活跃时的到期判定与后台任务共用同一规则（最小自动同步间隔 5 分钟；同一时刻只允许一次同步）；
- 真机侧载包只能在日常使用中等待系统按策略拉起后台刷新，或依赖前台回到活跃时的到期同步；可用「设置 → 同步」中「上次成功时间」「同步状态」间接观察，或将 App 保持在后台并连接电源、关闭低电量模式后等待；
- 若后台刷新未按预期触发，先查看同步设置中的错误信息与上次尝试时间，不要用该私有接口做线上排查。

## 6. 卸载与数据清理

- 在「设置 → 数据」中可「清空健康指标」（保留个人资料与登录状态；会同时重置同步游标，下次同步重新拉取历史数据）或「清空全部数据」（同时退出小米账号并清除本地同步状态）；
- 卸载应用会删除沙盒内 SQLite 数据库；钥匙串中的凭据通常也会随重签 / 卸载失效，重新安装后需要再次登录小米账号。
