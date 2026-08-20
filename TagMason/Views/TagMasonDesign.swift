import AppKit
import SwiftUI

enum TagMasonDesign {
    static let window = Color(hex: 0x1E1E1F)
    static let canvas = Color(hex: 0x161617)
    static let toolbar = Color(hex: 0x262627)
    static let panel = Color(hex: 0x262627)
    static let field = Color(hex: 0x1E1E1F)
    static let border = Color(hex: 0x303031)
    static let rowBorder = Color(hex: 0x383839)
    static let primaryText = Color(hex: 0xF5F5F7)
    static let secondaryText = Color(hex: 0xA1A1A6)
    static let tertiaryText = Color(hex: 0x76767D)
    static let accent = Color(hex: 0x0A84FF)
    static let green = Color(hex: 0x30D158)
    static let orange = Color(hex: 0xFF9F0A)
    static let red = Color(hex: 0xFF453A)
    static let purple = Color(hex: 0xBF5AF2)

    static let smallCaption = Font.system(size: 11, weight: .regular)
    static let tableText = Font.system(size: 12, weight: .regular)
    static let tableHeader = Font.system(size: 11, weight: .semibold)
    static let sectionHeader = Font.system(size: 11, weight: .bold)
}
extension Color {
    init(hex: UInt, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            opacity: opacity
        )
    }
}

struct TagMasonPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(TagMasonDesign.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(TagMasonDesign.border, lineWidth: 1)
            }
    }
}

struct TagMasonBadge: View {
    enum Kind {
        case neutral, success, warning, danger, manual, accent

        var foreground: Color {
            switch self {
            case .neutral: TagMasonDesign.secondaryText
            case .success: TagMasonDesign.green
            case .warning: TagMasonDesign.orange
            case .danger: TagMasonDesign.red
            case .manual: TagMasonDesign.purple
            case .accent: TagMasonDesign.accent
            }
        }
    }

    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(kind.foreground.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            .lineLimit(1)
    }
}

struct CompactToolbarButton: View {
    let title: String
    let systemImage: String
    var isActive = false
    var isPrimary = false
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isPrimary || isActive ? TagMasonDesign.accent : TagMasonDesign.secondaryText)
            .frame(minWidth: 46, minHeight: 42)
            .padding(.horizontal, 3)
            .background((isPrimary || isActive ? TagMasonDesign.accent.opacity(0.13) : Color.clear), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
    }
}

struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { configure(view.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.toolbarStyle = .unifiedCompact
    }
}
