import SwiftUI

/// Rounded, themed text field with optional secure entry and a show/hide toggle.
public struct InItTextField: View {
    private let title: String
    @Binding private var text: String
    private let isSecure: Bool
    private let systemImage: String?
    private let identifier: String?
    @State private var revealed = false
    @Environment(\.colors) private var colors
    @FocusState private var focused: Bool

    public init(_ title: String, text: Binding<String>, isSecure: Bool = false, systemImage: String? = nil, identifier: String? = nil) {
        self.title = title
        _text = text
        self.isSecure = isSecure
        self.systemImage = systemImage
        self.identifier = identifier
    }

    public var body: some View {
        HStack(spacing: Spacing.sm) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(focused ? colors.accentStrong : colors.textTertiary).frame(width: 22)
            }
            Group {
                if isSecure && !revealed {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .font(Typography.body)
            .focused($focused)
            .accessibilityIdentifier(identifier ?? "")
            if isSecure {
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").foregroundStyle(colors.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "Hide password" : "Show password")
                .accessibilityIdentifier((identifier ?? "secure") + ".reveal")
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md + Spacing.xxs)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
            focused ? colors.accentStrong : colors.border,
            lineWidth: focused ? 1.5 : 1
        ))
    }
}

/// Toggleable chip for multi-select pickers (interests, categories, weekdays).
public struct SelectableChip: View {
    private let title: String
    private let systemImage: String?
    private let isSelected: Bool
    private let action: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, systemImage: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                if let systemImage {
                    Image(systemName: systemImage).imageScale(.small)
                }
                Text(title)
            }
            .font(Typography.bodyEmphasis)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm + Spacing.xxs)
            .foregroundStyle(isSelected ? colors.textOnAccent : colors.textPrimary)
            .background(isSelected ? colors.accent : colors.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : colors.border, lineWidth: 1))
            .scaleEffect(isSelected && !reduceMotion ? 1.03 : 1)
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Step indicator for multi-step flows.
public struct StepDots: View {
    private let count: Int
    private let current: Int
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(count: Int, current: Int) {
        self.count = count
        self.current = current
    }

    public var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0 ..< count, id: \.self) { index in
                Capsule()
                    .fill(index <= current ? colors.accentStrong : colors.accentSoft)
                    .frame(width: index == current ? 22 : 8, height: 8)
                    .animation(Motion.standard(reduceMotion: reduceMotion), value: current)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

/// The provisional wordmark. Branding is not final; swap here, not in views.
public struct Wordmark: View {
    private let size: CGFloat
    @Environment(\.colors) private var colors

    public init(size: CGFloat = 40) {
        self.size = size
    }

    public var body: some View {
        Text("init")
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .kerning(-size * 0.04)
            .foregroundStyle(colors.textPrimary)
            .accessibilityLabel("InIt")
    }
}

/// Inline error / info banner.
public struct NoticeBanner: View {
    public enum Kind { case error, info, success }
    private let text: String
    private let kind: Kind
    @Environment(\.colors) private var colors

    public init(_ text: String, kind: Kind = .info) {
        self.text = text
        self.kind = kind
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(Typography.footnote).foregroundStyle(colors.textPrimary)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier(kind == .error ? "notice.error" : "notice")
    }

    private var symbol: String {
        switch kind {
        case .error: "exclamationmark.triangle"
        case .info: "info.circle"
        case .success: "checkmark.circle"
        }
    }

    private var tint: Color {
        switch kind {
        case .error: colors.danger
        case .info: colors.info
        case .success: colors.success
        }
    }
}
