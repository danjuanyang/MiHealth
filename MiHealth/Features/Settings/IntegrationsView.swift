import SwiftUI
import UIKit

/// 集成设置：本地通知、Apple 健康、压力算法与天气热应激补偿。
struct IntegrationsView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SettingsViewModel()

    @State private var latText: String = ""
    @State private var lonText: String = ""
    @State private var locationError: String? = nil
    @State private var savingLocation: Bool = false
    @State private var loaded: Bool = false
    /// 本地待启用标记：Toggle 打开但尚未保存有效坐标时保持输入区可见（`normalized` 仅在坐标合法时保留开启状态）。
    @State private var pendingEnable: Bool = false

    var body: some View {
        Form {
            notificationsSection
            healthKitSection
            algorithmSection
            weatherSection
        }
        .navigationTitle("通知、健康与算法")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.refresh(container: container)
            syncLocationFields()
            loaded = true
        }
        .onChange(of: vm.profile) { _, _ in
            guard loaded else { return }
            syncLocationFields()
        }
    }

    // MARK: - 本地通知

    private var notificationsSection: some View {
        Section {
            Toggle("本地通知", isOn: Binding(
                get: { vm.notificationsEnabled },
                set: { enabled in
                    Task { await vm.setNotificationsEnabled(enabled, container: container) }
                }
            ))
            if vm.notificationsEnabled {
                Button {
                    openSystemSettings()
                } label: {
                    Label("去系统设置", systemImage: "gear")
                }
            }
        } header: {
            Text("通知")
        } footer: {
            Text("同步失败或身体异常提醒时发送本地通知。若系统未授权，请前往系统设置开启通知权限。")
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - HealthKit

    private var healthKitSection: some View {
        Section {
            Toggle("写入 Apple 健康", isOn: Binding(
                get: { vm.healthKitEnabled },
                set: { enabled in
                    Task { await vm.setHealthKitEnabled(enabled, container: container) }
                }
            ))
            HStack {
                Text("授权状态")
                Spacer()
                Text(healthKitStatusText).foregroundStyle(.secondary)
            }
            if vm.healthKitEnabled && vm.healthDataAvailable && !vm.healthKitAuthorized {
                Button {
                    openSystemSettings()
                } label: {
                    Label("去系统设置", systemImage: "gear")
                }
            }
        } header: {
            Text("Apple 健康")
        } footer: {
            Text("写入睡眠、心率、HRV、静息心率、步数、活动能量等；未授权或无权限的类型会自动跳过。若系统未授权，请前往系统设置开启写入权限。")
        }
    }

    private var healthKitStatusText: String {
        if !vm.healthDataAvailable { return "此设备不支持健康数据" }
        if vm.healthKitAuthorized { return "已授权" }
        return vm.healthKitEnabled ? "未授权" : "未开启"
    }

    // MARK: - 压力算法

    private var algorithmSection: some View {
        Section {
            Picker("压力算法", selection: Binding(
                get: { vm.profile.stressSource },
                set: { value in
                    Task { await vm.saveProfile(UserProfilePatch(stressSource: value), container: container) }
                }
            )) {
                Text("自研模型").tag("autonomic")
                Text("小米原生").tag("device")
            }
        } header: {
            Text("压力")
        } footer: {
            Text("自研模型基于心率变异性等信号估算；小米原生使用手环上报的压力值。")
        }
    }

    // MARK: - 天气热应激

    private var weatherSection: some View {
        Section {
            Toggle("跑步热应激补偿", isOn: Binding(
                get: { vm.profile.weatherHeatAdjust || pendingEnable },
                set: { enabled in
                    Task { await setWeatherHeatAdjust(enabled) }
                }
            ))

            if vm.profile.weatherHeatAdjust || pendingEnable {
                if vm.profile.weatherHeatAdjust,
                   let lat = vm.profile.weatherLat, let lon = vm.profile.weatherLon {
                    HStack {
                        Text("当前坐标")
                        Spacer()
                        Text(String(format: "%.1f, %.1f", lat, lon)).foregroundStyle(.secondary)
                    }
                    if let tz = vm.profile.weatherTzOffsetMin {
                        HStack {
                            Text("记录时区")
                            Spacer()
                            Text(formatUtcOffset(Double(tz))).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("尚未保存城市位置：输入纬度与经度并点击「保存位置」后热应激补偿才会生效。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("纬度")
                    TextField("-90 ~ 90", text: $latText)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("经度")
                    TextField("-180 ~ 180", text: $lonText)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                }

                if let locationError = locationError {
                    Text(locationError).font(.footnote).foregroundStyle(.red)
                }

                Button {
                    Task { await saveLocation() }
                } label: {
                    HStack {
                        Spacer()
                        if savingLocation { ProgressView().padding(.trailing, 6) }
                        Text("保存位置").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(savingLocation)

                if vm.profile.weatherHeatAdjust {
                    Button("清除位置", role: .destructive) {
                        Task { await clearLocation() }
                    }
                    .disabled(savingLocation)
                }
            }
        } header: {
            Text("天气热应激")
        } footer: {
            Text("仅使用约 0.1°（约 11km）城市级粗粒度位置匹配 Open-Meteo 历史天气；保存位置时坐标自动四舍五入到 0.1° 并记录当前时区偏移，开启开关后需保存有效坐标才会生效。")
        }
    }

    // MARK: - 操作

    private func syncLocationFields() {
        if let lat = vm.profile.weatherLat, let lon = vm.profile.weatherLon {
            latText = String(format: "%.1f", lat)
            lonText = String(format: "%.1f", lon)
            locationError = nil
        }
        if vm.profile.weatherHeatAdjust {
            pendingEnable = false
        }
    }

    /// Toggle 仅控制输入区显示；开启本身不写入档案（无坐标时 `normalized` 会回退为关闭），
    /// 关闭则清空已保存位置。
    private func setWeatherHeatAdjust(_ enabled: Bool) async {
        if enabled {
            pendingEnable = true
            locationError = nil
        } else {
            pendingEnable = false
            if vm.profile.weatherHeatAdjust {
                await clearLocation()
            } else {
                latText = ""
                lonText = ""
                locationError = nil
            }
        }
    }

    private func saveLocation() async {
        let latTrim = latText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lonTrim = lonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lat = Double(latTrim), let lon = Double(lonTrim) else {
            locationError = "请输入有效的经纬度数字（例如 31.2 和 121.5）"
            return
        }
        guard CoarseLocation.isValidCoarseLocation(lat, lon) else {
            locationError = "纬度需在 -90 到 90 之间，经度需在 -180 到 180 之间"
            return
        }
        savingLocation = true
        defer { savingLocation = false }
        locationError = nil
        let coarseLat = CoarseLocation.roundCoarseCoord(lat)
        let coarseLon = CoarseLocation.roundCoarseCoord(lon)
        let tzOffsetMin = TimeZone.current.secondsFromGMT() / 60
        await vm.saveProfile(
            UserProfilePatch(
                weatherHeatAdjust: true,
                weatherLat: .value(coarseLat),
                weatherLon: .value(coarseLon),
                weatherTzOffsetMin: .value(tzOffsetMin)
            ),
            container: container
        )
        pendingEnable = false
        latText = String(format: "%.1f", coarseLat)
        lonText = String(format: "%.1f", coarseLon)
    }

    private func clearLocation() async {
        savingLocation = true
        defer { savingLocation = false }
        await vm.saveProfile(
            UserProfilePatch(
                weatherHeatAdjust: false,
                weatherLat: .null,
                weatherLon: .null,
                weatherTzOffsetMin: .null
            ),
            container: container
        )
        pendingEnable = false
        latText = ""
        lonText = ""
        locationError = nil
    }
}
