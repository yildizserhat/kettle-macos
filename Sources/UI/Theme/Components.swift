import SwiftUI

// Small reusable building blocks. Colors/fonts come from Theme only.

/// Card surface: #161A33, 1px white-6% border, radius 12.
struct CardModifier: ViewModifier {
    var padding: CGFloat = Theme.Spacing.m

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                    .fill(Theme.Colors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Colors.border, lineWidth: Theme.Metrics.borderWidth)
            )
    }
}

extension View {
    func themedCard(padding: CGFloat = Theme.Spacing.m) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

/// Full-bleed night background, optionally with stars.
struct NightBackground: View {
    var stars = false

    var body: some View {
        ZStack {
            Theme.backgroundGradient
            if stars { Starfield() }
        }
        .ignoresSafeArea()
    }
}

/// A rounded capsule chip with an icon, e.g. "Mac wakes 05:28 every day".
struct StatusChip: View {
    let text: String
    let systemImage: String
    var tint: Color = Theme.Colors.textSecondary

    var body: some View {
        Label {
            Text(text)
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textPrimary)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, Theme.Spacing.s + 2)
        .padding(.vertical, Theme.Spacing.xs + 1)
        .background(Capsule().fill(Theme.Colors.surface))
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: Theme.Metrics.borderWidth))
    }
}

/// Header for a settings page: rounded title + secondary subtitle.
struct PageHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title)
                .font(Theme.Fonts.largeTitle)
                .foregroundStyle(Theme.Colors.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small uppercase section label inside cards.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Fonts.sectionHeader)
            .tracking(0.6)
            .foregroundStyle(Theme.Colors.textSecondary)
    }
}

/// Accent-filled button (primary actions like "Apply", "Add task").
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.headline)
            .foregroundStyle(Theme.Colors.textOnAccent)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.xs + 2)
            .background(
                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                    .fill(Theme.Colors.accent.opacity(configuration.isPressed ? 0.75 : 1))
            )
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Quiet, surface-colored button (secondary actions).
struct SubtleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.callout)
            .foregroundStyle(Theme.Colors.textPrimary)
            .padding(.horizontal, Theme.Spacing.s + 2)
            .padding(.vertical, Theme.Spacing.xs + 1)
            .background(
                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? Theme.Colors.surfaceRaised : Theme.Colors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                    .strokeBorder(Theme.Colors.borderStrong, lineWidth: Theme.Metrics.borderWidth)
            )
            .opacity(isEnabled ? 1 : 0.4)
    }
}

extension ButtonStyle where Self == AccentButtonStyle {
    static var accent: AccentButtonStyle { AccentButtonStyle() }
}

extension ButtonStyle where Self == SubtleButtonStyle {
    static var subtle: SubtleButtonStyle { SubtleButtonStyle() }
}

/// M T W T F S S toggles.
struct WeekdayToggles: View {
    @Binding var selection: Set<Weekday>

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(Weekday.allCases) { day in
                let isOn = selection.contains(day)
                Button {
                    if isOn { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(day.initial)
                        .font(Theme.Fonts.headline)
                        .frame(width: 26, height: 26)
                        .foregroundStyle(isOn ? Theme.Colors.textOnAccent : Theme.Colors.textSecondary)
                        .background(Circle().fill(isOn ? Theme.Colors.accent : Theme.Colors.surface))
                        .overlay(Circle().strokeBorder(Theme.Colors.borderStrong, lineWidth: isOn ? 0 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.shortName)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
