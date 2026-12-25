import SwiftUI

struct TodayView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        NavigationStack {
            Group {
                if let r = app.report {
                    ScrollView {
                        VStack(spacing: 16) {
                            if let err = app.errorMessage {
                                Text(err).font(.caption).foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            recoveryCard(r)
                            sleepCard(r)
                            loadCard(r)
                            summaryCard(r)
                            if let ts = app.lastSyncAt {
                                Text("上次同步：\(ts)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding()
                    }
                } else {
                    ContentUnavailableView("尚无数据", systemImage: "heart.text.square", description: Text("首次同步 60 天历史需要一点时间"))
                }
            }
            .navigationTitle("今日")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await app.sync() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.disabled(app.isBusy)
                }
            }
        }
    }

    private func recoveryCard(_ r: DailyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("恢复度").font(.headline)
                    Text(r.recovery.zone == .pending ? "等待睡眠" :
                         (r.recovery.calibrating ? "个人基线校准中" : "60 天个人基线"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let score = r.recovery.score {
                    Text("\(score)").font(.system(size: 44, weight: .bold))
                        .foregroundStyle(Theme.zoneColor(r.recovery.zone))
                } else { Text("—").font(.system(size: 44, weight: .bold)).foregroundStyle(.secondary) }
            }
            if let hrv = r.hrvMs, let base = r.recovery.hrvBaseline {
                HStack {
                    Text("夜间 HRV").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(hrv)) ms（基线 \(base.mean, specifier: "%.1f") ms）")
                }.font(.subheadline)
            } else {
                Text("夜间 HRV 数据不足").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .modifier(Theme.GlassCard())
    }

    private func sleepCard(_ r: DailyReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("睡眠").font(.headline)
            HStack {
                Text(r.sleep.score.map { "分数 \($0)" } ?? "仅有午睡 / 数据不足")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text("\(r.sleep.primaryDurationMin / 60)小时\(r.sleep.primaryDurationMin % 60)分")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("需求 \(r.sleep.sleepNeedMin) 分钟 · 深睡 \(r.sleep.deepMin) · REM \(r.sleep.remMin) · 效率 \(r.sleep.efficiency)%")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .modifier(Theme.GlassCard())
    }

    private func loadCard(_ r: DailyReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("心血管负荷与目标").font(.headline)
            HStack {
                Text("\(r.strain.strainPct)%").font(.title3.weight(.semibold))
                Text("/ 目标 \(Int(r.target.minPct))–\(Int(r.target.maxPct))%").foregroundStyle(.secondary)
                Spacer()
                Text(Theme.statusText(r.trainingLoad.status)).font(.caption)
            }
            Text(Theme.adviceText(r.target.adviceCode)).font(.caption).foregroundStyle(.secondary)
            if let acwr = r.trainingLoad.acwr {
                Text("ACWR \(acwr, specifier: "%.2f") · 周负荷 \(r.trainingLoad.weeklyTrimpTotal, specifier: "%.0f")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .modifier(Theme.GlassCard())
    }

    private func summaryCard(_ r: DailyReport) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            stat("步数", "\(r.steps)")
            stat("静息心率", r.restingHrBpm.map { "\(Int($0)) bpm" } ?? "—")
            stat("夜间血氧", r.spo2Avg.map { "\(Int($0))%" } ?? "—")
            stat("活动热量", "\(r.activeCalories) kcal")
            stat("基础代谢", r.bmrCalories.map { "\($0) kcal" } ?? "需填写身高体重")
            stat("峰值心率", r.strain.peakBpm.map { "\($0) bpm" } ?? "—")
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
