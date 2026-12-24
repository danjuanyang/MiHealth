import SwiftUI
import UIKit

// MARK: - 语义颜色

enum Palette {
    static let emerald = Color(hex: 0x10b981)
    static let amber = Color(hex: 0xf59e0b)
    static let rose = Color(hex: 0xf43f5e)
    static let cyan = Color(hex: 0x06b6d4)
    static let sky = Color(hex: 0x0ea5e9)
    static let indigo = Color(hex: 0x6366f1)
    static let purple = Color(hex: 0xa855f7)
    static let neutral = Color(hex: 0x71717a)

    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let tileBackground = Color(uiColor: .tertiarySystemFill)
    static let gaugeTrack = Color(uiColor: .tertiarySystemFill)
}

// MARK: - 卡片容器

/// 玻璃质感核心指标卡（UI-03：需置于 `GlassEffectContainer` 内）。
struct GlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 20
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    }
}

/// 实色图表卡（UI-06：图表只放在实色卡片上，不叠加玻璃）。
struct SolidCard<Content: View>: View {
    var cornerRadius: CGFloat = 20
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}

// MARK: - 徽标

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 图表头部的小标题（图标 + 文案 + 可选提示）。
struct CardTitle: View {
    let systemImage: String?
    let title: String
    var color: Color = Palette.neutral
    var tip: String? = nil

    init(_ title: String, systemImage: String? = nil, color: Color = Palette.neutral, tip: String? = nil) {
        self.systemImage = systemImage
        self.title = title
        self.color = color
        self.tip = tip
    }

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            if let tip {
                InfoTip(text: tip)
            }
        }
    }
}

/// 信息提示按钮：点按以浮窗显示说明文案。
struct InfoTip: View {
    let text: String
    @State private var show = false

    var body: some View {
        Button {
            show = true
        } label: {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Copy.moreInfo)
        .popover(isPresented: $show) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .padding(14)
                .frame(width: 280, alignment: .leading)
                .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - 指标磁贴

struct StatTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var sub: String? = nil
    var valueColor: Color = .primary
    var background: Color = Palette.tileBackground
    var tip: String? = nil
    var icon: String? = nil
    var iconColor: Color = Palette.neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(iconColor)
                }
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if let tip {
                    InfoTip(text: tip)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if let sub {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 空数据占位

struct ChartPlaceholder: View {
    var body: some View {
        Text("—")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
    }
}

// MARK: - 日期范围切换（UI-05：glassEffectID / glassEffectUnion）

struct DayRangeToggle: View {
    let days: Int
    var options: [Int] = [7, 30, 90]
    let onChange: (Int) -> Void
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { d in
                Button {
                    onChange(d)
                } label: {
                    Text("\(d)D")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(days == d ? Color.primary : Color.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(days == d ? .isSelected : [])
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID(d, in: namespace)
                .glassEffectUnion(id: "dayRange", namespace: namespace)
            }
        }
        .padding(2)
    }
}
