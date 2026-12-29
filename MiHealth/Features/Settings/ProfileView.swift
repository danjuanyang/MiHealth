import SwiftUI
import Foundation

/// 个人资料：年龄、性别、身高、体重、最大心率、睡眠需求与步数目标。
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
    @State private var savedMessage: String? = nil
    @State private var saving: Bool = false

    var body: some View {
        Form {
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

                if let savedMessage = savedMessage {
                    Text(savedMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("超出有效范围的输入不会生效，保存后以归一化结果为准。")
            }
        }
        .navigationTitle("个人资料")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.refresh(container: container)
            populateFromProfile()
        }
        .onChange(of: vm.profile) { _, _ in
            if loaded { populateTextFieldsKeepingEdits() }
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
    }
}
