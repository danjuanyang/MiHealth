import SwiftUI
import Foundation

/// 个人资料：年龄、性别、身高、体重、最大心率、睡眠需求与步数目标。
/// 已设置且未编辑时显示精简摘要；首次填写或点「编辑」时显示完整表单。
struct ProfileView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SettingsViewModel()

    @State private var ageText: String = ""
    @State private var sex: String = "male"
    @State private var heightText: String = ""
    @State private var weightText: String = ""
    @State private var maxHrText: String = ""
    @State private var sleepNeedMin: Int = 450
    @State private var stepGoalText: String = ""

    @State private var loaded: Bool = false
    @State private var editing: Bool = false
    @State private var savedMessage: String? = nil
    @State private var saving: Bool = false

    /// 是否已保存过非默认的生理参数（决定首次进入是摘要还是完整表单）。
    private var hasCustomProfile: Bool {
        ProfileSummary.isCustomized(vm.profile)
    }

    private var showsSummary: Bool {
        loaded && hasCustomProfile && !editing
    }

    var body: some View {
        Form {
            if showsSummary {
                summarySection
            } else {
                formSections
            }
        }
        .navigationTitle("个人资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsSummary {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") {
                        savedMessage = nil
                        populateFromProfile()
                        editing = true
                    }
                }
            }
        }
        .task {
            await vm.refresh(container: container)
            if !loaded { populateFromProfile() }
        }
        .onChange(of: vm.profile) { _, _ in
            if loaded && editing { populateTextFieldsKeepingEdits() }
        }
    }

    // MARK: - 精简摘要

    @ViewBuilder
    private var summarySection: some View {
        Section {
            Text(ProfileSummary.primaryLine(vm.profile))
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(ProfileSummary.secondaryLine(vm.profile))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } header: {
            Text("当前设置")
        } footer: {
            Text(savedMessage ?? "参数用于心率区间、负荷与睡眠目标计算。")
        }

        Section {
            Button {
                savedMessage = nil
                populateFromProfile()
                editing = true
            } label: {
                Label("编辑个人资料", systemImage: "pencil")
            }
        }
    }

    // MARK: - 完整表单

    @ViewBuilder
    private var formSections: some View {
        Section("基础") {
            HStack {
                Text("年龄")
                Spacer()
                TextField("10–110", text: $ageText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                Text("岁").foregroundStyle(.secondary)
            }

            Picker("性别", selection: $sex) {
                Text("男").tag("male")
                Text("女").tag("female")
                Text("其他").tag("other")
            }

            HStack {
                Text("身高")
                Spacer()
                TextField("100–250", text: $heightText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                Text("cm").foregroundStyle(.secondary)
            }

            HStack {
                Text("体重")
                Spacer()
                TextField("30–250", text: $weightText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                Text("kg").foregroundStyle(.secondary)
            }
        }

        Section {
            HStack {
                Text("最大心率")
                Spacer()
                TextField("自动", text: $maxHrText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                Text("bpm").foregroundStyle(.secondary)
            }
        } header: {
            Text("心率区间")
        } footer: {
            Text("留空时按 Tanaka 公式（208 − 0.7 × 年龄）自动估算；填写范围 120–230。")
        }

        Section("睡眠与活动") {
            Stepper(value: $sleepNeedMin, in: 240...720, step: 15) {
                HStack {
                    Text("睡眠需求")
                    Spacer()
                    Text("\(sleepNeedMin) 分钟（\(SettingsViewModel.sleepHoursText(sleepNeedMin))）")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("步数目标")
                Spacer()
                TextField("1000–50000", text: $stepGoalText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
            }
        }

        Section {
            Button {
                Task { await save() }
            } label: {
                HStack {
                    Spacer()
                    if saving { ProgressView().padding(.trailing, 6) }
                    Text("保存").fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(saving)

            if editing {
                Button("取消") {
                    populateFromProfile()
                    savedMessage = nil
                    editing = false
                }
                .foregroundStyle(.secondary)
            }

            if let savedMessage = savedMessage {
                Text(savedMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            if editing {
                Text("保存")
            }
        } footer: {
            Text("超出有效范围的输入不会生效，保存后以归一化结果为准。")
        }
    }

    // MARK: - 数据绑定

    private func populateFromProfile() {
        let p = vm.profile
        ageText = String(p.age)
        sex = p.sex
        heightText = p.heightCm.map { String($0) } ?? ""
        weightText = p.weightKg.map { formattedWeight($0) } ?? ""
        maxHrText = p.customMaxHr.map { String($0) } ?? ""
        sleepNeedMin = p.baseSleepNeedMin
        stepGoalText = String(p.stepGoal)
        loaded = true
    }

    /// 保存后回显归一化结果（仅覆盖文本字段，避免覆盖正在编辑的 Stepper）。
    private func populateTextFieldsKeepingEdits() {
        let p = vm.profile
        ageText = String(p.age)
        sex = p.sex
        heightText = p.heightCm.map { String($0) } ?? ""
        weightText = p.weightKg.map { formattedWeight($0) } ?? ""
        maxHrText = p.customMaxHr.map { String($0) } ?? ""
        sleepNeedMin = p.baseSleepNeedMin
        stepGoalText = String(p.stepGoal)
    }

    private func formattedWeight(_ v: Double) -> String {
        if v == v.rounded() { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 构造并保存补丁；非法数字按「未提供」处理，范围越界交由 store 归一化回退旧值。
    private func save() async {
        saving = true
        defer { saving = false }

        var patch = UserProfilePatch()

        if let age = Int(trimmed(ageText)) {
            patch.age = age
        }
        if UserProfileSettings.supportedSexes.contains(sex) {
            patch.sex = sex
        }
        if let h = Int(trimmed(heightText)) {
            patch.heightCm = .value(h)
        } else if trimmed(heightText).isEmpty {
            patch.heightCm = .null
        } else {
            patch.heightCm = .value(-1) // 非法输入：越界值由 normalized 回退旧值
        }
        if let w = Double(trimmed(weightText)) {
            patch.weightKg = .value(w)
        } else if trimmed(weightText).isEmpty {
            patch.weightKg = .null
        } else {
            patch.weightKg = .value(-1)
        }
        if trimmed(maxHrText).isEmpty {
            patch.customMaxHr = .null
        } else if let hr = Int(trimmed(maxHrText)) {
            patch.customMaxHr = .value(hr)
        } else {
            patch.customMaxHr = .value(-1)
        }
        patch.baseSleepNeedMin = sleepNeedMin
        if let goal = Int(trimmed(stepGoalText)) {
            patch.stepGoal = goal
        }

        await vm.saveProfile(patch, container: container)
        populateTextFieldsKeepingEdits()
        savedMessage = "已保存"
        editing = false
    }
}

/// 个人资料展示辅助：判断是否已自定义，并生成精简摘要文案。
enum ProfileSummary {
    /// 任一字段偏离默认值即视为已设置（与 `UserProfileSettings.defaultProfile` 对比）。
    static func isCustomized(_ p: UserProfileSettings) -> Bool {
        let d = UserProfileSettings.defaultProfile
        return p.age != d.age
            || p.sex != d.sex
            || p.heightCm != nil
            || p.weightKg != nil
            || p.customMaxHr != nil
            || p.baseSleepNeedMin != d.baseSleepNeedMin
            || p.stepGoal != d.stepGoal
    }

    /// 第一行：年龄 · 性别 · 身高 · 体重。
    static func primaryLine(_ p: UserProfileSettings) -> String {
        var parts: [String] = ["\(p.age) 岁", sexLabel(p.sex)]
        if let h = p.heightCm { parts.append("\(h) cm") }
        if let w = p.weightKg { parts.append("\(weightText(w)) kg") }
        return parts.joined(separator: " · ")
    }

    /// 第二行：最大心率 · 睡眠需求 · 步数目标。
    static func secondaryLine(_ p: UserProfileSettings) -> String {
        let maxHr = p.customMaxHr.map { "\($0) bpm" } ?? "自动"
        let steps = TodayFormat.compactNumber(p.stepGoal)
        return "最大心率 \(maxHr) · 睡眠 \(SettingsViewModel.sleepHoursText(p.baseSleepNeedMin)) · 步数 \(steps)k"
    }

    static func sexLabel(_ sex: String) -> String {
        switch sex {
        case "male": return "男"
        case "female": return "女"
        case "other": return "其他"
        default: return sex
        }
    }

    static func weightText(_ v: Double) -> String {
        if v == v.rounded() { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }
}
