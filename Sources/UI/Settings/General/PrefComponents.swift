import SwiftUI

// Small building blocks shared by the Wake and General settings pages. Prefixed `Pref` so they can't clash
// with components other pages define. Colors and fonts come from `Theme` only.

/// A themed card with an uppercase section label and optional trailing accessory (e.g. a refresh button).
struct PrefCard<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var accessory: Accessory

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .center) {
                SectionLabel(text: title)
                Spacer(minLength: Theme.Spacing.s)
                accessory
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard(padding: Theme.Spacing.l)
    }
}

extension PrefCard where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, accessory: { EmptyView() })
    }
}

/// Severity of an inline message; maps to a Theme color and an SF Symbol.
enum PrefTone: Equatable, Sendable {
    case info, success, warning, failure, neutral

    var color: Color {
        switch self {
        case .info: Theme.Colors.accent
        case .success: Theme.Colors.success
        case .warning: Theme.Colors.warning
        case .failure: Theme.Colors.failure
        case .neutral: Theme.Colors.textSecondary
        }
    }

    var symbolName: String {
        switch self {
        case .info: "info.circle"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "xmark.octagon.fill"
        case .neutral: "minus.circle"
        }
    }
}

/// An icon + text line, e.g. "Applied — system matches". Text wraps; never truncates.
struct PrefMessage: View {
    let tone: PrefTone
    let text: String
    var systemImage: String?

    init(_ tone: PrefTone, _ text: String, systemImage: String? = nil) {
        self.tone = tone
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Image(systemName: systemImage ?? tone.symbolName)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Fonts.callout)
                .foregroundStyle(tone == .neutral ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

/// Secondary explanatory text under a control.
struct PrefFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Fonts.caption)
            .foregroundStyle(Theme.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A tinted, rounded banner (out-of-sync warnings and the like).
struct PrefBanner<Actions: View>: View {
    let tone: PrefTone
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: tone.symbolName)
                .foregroundStyle(tone.color)
                .font(Theme.Fonts.title)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title)
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                if let detail {
                    Text(detail)
                        .font(Theme.Fonts.callout)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.s)
            actions
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .fill(tone.color.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .strokeBorder(tone.color.opacity(0.35), lineWidth: Theme.Metrics.borderWidth)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Monospaced, selectable block for command output, paths and raw pmset/plist lines.
struct PrefMonoBlock: View {
    let text: String
    var maxHeight: CGFloat?

    var body: some View {
        Group {
            if let maxHeight {
                ScrollView {
                    content
                }
                .frame(maxHeight: maxHeight)
            } else {
                content
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                .fill(Theme.Colors.outputBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                .strokeBorder(Theme.Colors.border, lineWidth: Theme.Metrics.borderWidth)
        )
    }

    private var content: some View {
        Text(text)
            .font(Theme.Fonts.mono)
            .foregroundStyle(Theme.Colors.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.s)
    }
}

/// "Label ……… [value] [−|+]" row: a number field plus a stepper, so large ranges (e.g. 50…10 000 entries) don't
/// need hundreds of clicks. Values are clamped by `SettingsStore` anyway; the range here only bounds the stepper.
struct PrefNumberRow: View {
    let title: String
    var detail: String?
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title).font(Theme.Fonts.body)
                if let detail { PrefFootnote(detail) }
            }
            Spacer(minLength: Theme.Spacing.m)
            TextField(title, value: $value, format: .number.grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .font(Theme.Fonts.time)
                .frame(width: 64)
            Stepper(title, value: $value, in: range, step: step)
                .labelsHidden()
            Text(unit)
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(minWidth: 52, alignment: .leading)
        }
    }
}

/// A title (+ optional footnote) on the left and a switch on the right edge.
struct PrefSwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title).font(Theme.Fonts.body)
                if let detail { PrefFootnote(detail) }
            }
            Spacer(minLength: Theme.Spacing.m)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}
