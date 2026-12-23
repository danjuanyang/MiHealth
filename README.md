# MiHealth（iOS 原生版）

基于原项目 [MiBand Pulse](https://github.com/danjuanyang/miband-pulse) 重构的**个人自用** iOS 健康数据应用：SwiftUI + 原生 Liquid Glass（iOS 26+），全原生移植统计内核与小米数据同步，不使用 WebView，不含遥测、不上架、不分发。

> **当前状态：M0 骨架**。已完成仓库结构、Swift 包、XcodeGen 描述与 GitHub Actions 自动打包 IPA；业务逻辑按里程碑逐步实现。

## 目标与范围

1. **原有统计维度一项不减、口径不变**：恢复度、身体异常雷达、心血管负荷、睡眠、压力、心肺、能量、训练负荷、跨时区、多期对比、趋势与总览，详见 [`计划书.md`](计划书.md) 第 2.2 节。
2. 参考文档中的 9 项新增算法与 5 类数据修正，详见 [`规划需求.md`](规划需求.md) 第 5 节。
3. 体重/体脂数据域：手动录入、Apple Health 导入，以及可扩展蓝牙体脂秤协议适配框架（首个适配器为蚂蚁阿福 × 沃莱体脂秤 A1，`AFU-WL-TZ-A1`）。身体数据默认独立展示，不参与既有指标计算。
4. 小米账号登录、区域探测、14 路数据流同步与 60 天历史回填，全部在本机完成。

原项目文档提出的另 8 项指标（心率恢复、压力韧性、训练单调性、时型、健康寿命评分、血氧下降线索、临界速度、跑步冲击负荷）安排在二期。

## 文档

| 文件 | 内容 |
|---|---|
| [`计划书.md`](计划书.md) | 目标、现状基线、统计维度清单、技术方案、里程碑、风险 |
| [`规划需求.md`](规划需求.md) | 逐条需求、数据规格、Liquid Glass 界面要求、测试与验收标准 |
| [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | 参考项目、论文与开源许可说明 |

## 目录结构

```
├── Package.swift               Swift 包：内核库与测试
├── Sources/MiHealthCore/       统计内核（纯函数）
├── App/                        SwiftUI 界面（Liquid Glass）
├── Tests/                      单元测试 + Golden 一致性样本
├── project.yml                 XcodeGen 描述文件
├── tools/export-golden.mjs     从原 TypeScript 内核导出一致性样本
├── docs/                       参考文档
└── .github/workflows/          CI：swift test + 未签名 IPA 打包
```

## 构建与安装

### 方式一：GitHub Actions 生成 IPA + Windows 侧载（现阶段）

1. 推送到 `main` 后，`.github/workflows/build-ipa.yml` 在 `macos-26` 镜像上校验 Xcode 26+、执行 `swift test`，并用 `xcodebuild` 生成未签名 `.ipa` 作为构建产物。
2. 下载 Artifacts 中的 `MiHealth-unsigned-IPA`，在 Windows 上用 Sideloadly 或 AltStore 侧载到 iPhone。
3. 免费 Apple ID 签名有效期 7 天，需定期重签；使用 AltStore 自动续签或改用付费开发者账号可缓解。

### 方式二：迁移到 Xcode 开发（后续）

在 Mac 上执行 `xcodegen generate` 即可从 `project.yml` 生成工程，无需重建项目结构。

### 一致性样本

首次构建测试前，需在原项目目录完成依赖安装与 core 构建，然后导出黄金样本：

```bash
cd D:/Projects/miband-pulse && npm ci && npm run build -w @miband-pulse/core
node D:/Projects/MiHealth/tools/export-golden.mjs
```

## 运行环境与权限

- iPhone 支持 iOS 26，最低部署目标与构建 SDK 均为 iOS 26（Liquid Glass 由构建时链接的 SDK 决定）。
- 小米账号区域：中国大陆。
- 蓝牙体脂秤与 Apple Health 读取均为可选功能、默认关闭，按需申请权限；运动天气可选、默认关闭。
- 界面默认简体中文，多语言留到二期。

## 许可与声明

本仓库为**个人自用私有仓库，暂不对外授权**。项目依据原项目（CC BY-NC-SA 4.0）的统计口径与多篇开源实现独立移植，第三方许可与署名统一记录在 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。若后续对外开源，需要统一处理 CC BY-NC-SA 4.0 与 GPL-3.0 的兼容问题，详见该文档。

**免责声明**：本应用仅用于个人健康数据观察，不提供医疗诊断、筛查或治疗建议；消费级体脂秤的身体成分由阻抗估算，仅供趋势参考。
