import SwiftUI

/// 本地数据：各表行数统计、保留策略说明与清空操作（二次确认）。
struct DataView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SettingsViewModel()

    @State private var counts: [(String, Int)] = []
    @State private var showClearMetricsConfirm: Bool = false
    @State private var showClearAllConfirm: Bool = false
    @State private var actionMessage: String? = nil

    private struct TableCountRow: Identifiable {
        let id: String
        let title: String
        let count: Int
    }

    private var rows: [TableCountRow] {
        counts.map { item in
            TableCountRow(
                id: item.0,
                title: Self.tableDisplayNames[item.0] ?? item.0,
                count: item.1
            )
        }
    }

    private static let tableDisplayNames: [String: String] = [
        "heart_rate_samples": "心率",
        "resting_hr_daily": "静息心率",
        "sleep_sessions": "睡眠",
        "spo2_samples": "血氧",
        "stress_samples": "压力",
        "steps_hourly": "步数",
        "calories_hourly": "热量",
        "workouts": "运动",
        "kv_store": "键值",
    ]

    var body: some View {
        Form {
            Section {
                ForEach(rows) { item in
                    HStack {
                        Text(item.title)
                        Spacer()
                        Text("\(item.count) 条")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("本地条数统计")
            } footer: {
                Text("高频样本（心率、血氧、压力）保留 155 天；日摘要（静息心率、睡眠、运动、小时步数、小时热量）保留 365 天。")
            }

            Section {
                Button {
                    showClearMetricsConfirm = true
                } label: {
                    Label("清空健康指标", systemImage: "trash")
                }

                Button(role: .destructive) {
                    showClearAllConfirm = true
                } label: {
                    Label("清空全部数据（含账号）", systemImage: "trash.fill")
                }
            } header: {
                Text("清理数据")
            } footer: {
                Text("清空健康指标会删除本地 8 张指标表并重置同步游标（保留个人资料与登录状态），下次同步将重新拉取历史数据（按同步间隔/手动同步触发）；清空全部数据会同时退出小米账号并删除本地同步状态。")
            }

            if let actionMessage = actionMessage {
                Section {
                    Text(actionMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("本地数据")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.refresh(container: container)
            reloadCounts()
        }
        .alert("清空健康指标？", isPresented: $showClearMetricsConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                let ok = vm.clearHealthMetrics(container: container)
                reloadCounts()
                actionMessage = ok
                    ? "已清空本地健康指标，下次同步将重新拉取历史数据。"
                    : "清空失败，请稍后重试。"
            }
        } message: {
            Text("将删除本地心率、睡眠、步数等全部健康数据并重置同步游标，且无法恢复。个人资料与登录状态会保留，清空后下次同步会重新拉取历史数据（按同步间隔/手动同步触发）。")
        }
        .alert("清空全部数据并退出登录？", isPresented: $showClearAllConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空并退出", role: .destructive) {
                vm.clearAllData(container: container)
                reloadCounts()
                actionMessage = "已清空全部本地数据并退出小米账号。"
            }
        } message: {
            Text("将删除全部本地健康数据、个人同步状态与小米账号登录凭据，且无法恢复。")
        }
    }

    private func reloadCounts() {
        counts = (try? container.store.tableCounts()) ?? []
    }
}
