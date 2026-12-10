// SettingsScreen —— 设置（同时也是框架的「活样式面板」）。
//
// 这里不是普通设置页：它把 nt-ui 的语义槽位直接暴露成可调项，
// 用来证明「主题是数据」这条纪律真的成立 ——
//   · 外观（system/light/dark）→ NtThemeMode
//   · 气泡主圆角 → NtBubbleCorners.mainRadius
//   · 圆角合并 / 尾巴开关 → mergeBubbleCorners / hasTails
// 改动即时作用于会话页（同一份 state，无第二套主题）。

import SwiftUI
import NtUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.ntTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("设置")
                    .ntText(NtToken.Typography.display, weight: .bold, color: theme.colors.ink)
                    .padding(.horizontal, theme.geometry.space4)
                    .padding(.top, theme.geometry.space2)

                NtSectionHeader("外观", identifier: "section-appearance")
                NtGroup {
                    row {
                        Text("主题")
                            .ntText(NtToken.Typography.body, color: theme.colors.ink)
                        Spacer()
                        Picker("主题", selection: $model.themeMode) {
                            ForEach(NtThemeMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 210)
                    }
                    divider
                    sliderRow(
                        title: "气泡圆角",
                        value: $model.bubbleMainRadius,
                        range: 8...30,
                        readout: "\(Int(model.bubbleMainRadius))pt"
                    )
                    divider
                    toggleRow("合并相邻气泡圆角", isOn: $model.mergeBubbleCorners)
                    divider
                    toggleRow("显示气泡尾巴", isOn: $model.hasTails)
                }

                NtSectionHeader("无障碍门（实时）", identifier: "section-a11y")
                NtGroup {
                    metricRow("正文对比度", value: String(format: "%.2f:1", bodyContrast), pass: bodyContrast >= NtA11y.bodyContrastAA)
                    divider
                    metricRow("气泡文字对比度", value: String(format: "%.2f:1", bubbleContrast), pass: bubbleContrast >= NtA11y.bodyContrastAA)
                    divider
                    metricRow("字号缩放", value: dynamicTypeLabel, pass: true)
                }

                NtSectionHeader("关于", identifier: "section-about")
                NtGroup {
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("nt-ui (iOS)")
                                .ntText(NtToken.Typography.body, color: theme.colors.ink)
                            Text("token 摘要 \(NtToken.digest) · schema \(NtToken.schema)")
                                .ntText(NtToken.Typography.caption, color: theme.colors.inkMuted)
                                .monospaced()
                        }
                        Spacer()
                        Text("v0.1.0")
                            .ntText(NtToken.Typography.caption, color: theme.colors.inkMuted)
                    }
                }
                .padding(.bottom, theme.geometry.space12)
            }
        }
        .background(theme.colors.surface.color)
        .ntHiddenSystemNavBar()
    }

    // MARK: - 计算

    private var bodyContrast: Double {
        NtA11y.ratio(foreground: theme.colors.ink, background: theme.colors.surface)
    }

    private var bubbleContrast: Double {
        NtA11y.ratio(foreground: theme.chat.incomingText, background: theme.chat.incomingBubble)
    }

    private var dynamicTypeLabel: String {
        switch dynamicTypeSize {
        case .xSmall: return "xSmall"
        case .small: return "Small"
        case .medium: return "Medium（默认）"
        case .large: return "Large"
        case .xLarge: return "xLarge"
        case .xxLarge: return "xxLarge"
        case .xxxLarge: return "xxxLarge"
        default: return "辅助功能档"
        }
    }

    // MARK: - 排版零件

    private var divider: some View {
        Rectangle()
            .fill(theme.colors.hairline.color)
            .frame(height: theme.geometry.hairline)
            .padding(.leading, theme.geometry.space4)
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: theme.geometry.space2) {
            content()
        }
        .padding(.horizontal, theme.geometry.space4)
        .frame(minHeight: 48)
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        readout: String
    ) -> some View {
        VStack(alignment: .leading, spacing: theme.geometry.space1) {
            HStack {
                Text(title)
                    .ntText(NtToken.Typography.body, color: theme.colors.ink)
                Spacer()
                Text(readout)
                    .ntText(NtToken.Typography.caption, color: theme.colors.inkMuted)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: 1)
                .tint(theme.colors.accent.color)
                .onChange(of: value.wrappedValue) { newValue in
                    // 磁吸档位：靠近 2 的倍数就吸过去（不给全程吸附，否则拖不动）
                    let snapped = NtSnap.magnetic(newValue, step: 2, threshold: 0.35)
                    if snapped != newValue {
                        value.wrappedValue = snapped
                        NtHaptics.play(.selection)
                    }
                }
        }
        .padding(.horizontal, theme.geometry.space4)
        .padding(.vertical, theme.geometry.space2)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        row {
            Text(title)
                .ntText(NtToken.Typography.body, color: theme.colors.ink)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(theme.colors.accent.color)
        }
    }

    private func metricRow(_ title: String, value: String, pass: Bool) -> some View {
        row {
            Text(title)
                .ntText(NtToken.Typography.body, color: theme.colors.ink)
            Spacer()
            Text(value)
                .ntText(NtToken.Typography.body, weight: .medium, color: pass ? theme.colors.stateSuccess : theme.colors.stateDanger)
                .monospacedDigit()
            Image(systemName: pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle((pass ? theme.colors.stateSuccess : theme.colors.stateDanger).color)
                .accessibilityLabel(pass ? "通过" : "未通过")
        }
    }
}

