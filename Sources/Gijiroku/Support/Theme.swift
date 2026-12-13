import AppKit
import SwiftUI

/// Black base, white text, one accent: lime green normally, bright red while recording.
enum Palette {
    static let background = Color(hex: 0x000000)
    static let surface = Color(hex: 0x141414)
    static let line = Color(hex: 0x2A2A2A)
    static let text = Color.white
    static let secondaryText = Color.white.opacity(0.6)
    static let idleAccent = Color(hex: 0x32CD32)
    static let recordingAccent = Color(hex: 0xFF2D2D)

    static func accent(recording: Bool) -> Color {
        recording ? recordingAccent : idleAccent
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

private struct AccentKey: EnvironmentKey {
    static let defaultValue: Color = Palette.idleAccent
}

extension EnvironmentValues {
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

/// Square-cornered button: accent outline, accent tint when pressed or when `filled`.
struct SquareButtonStyle: ButtonStyle {
    var filled = false
    var compact = false
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11 : 13, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Palette.text.opacity(isEnabled ? 1 : 0.35))
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 4 : 7)
            .background(
                Rectangle().fill(
                    configuration.isPressed ? accent.opacity(0.55)
                        : filled ? accent.opacity(0.3) : Color.clear
                )
            )
            .overlay(Rectangle().stroke(isEnabled ? accent : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// Square chip used for on/off choices such as the audio sources.
struct SquareToggleStyle: ToggleStyle {
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.text.opacity(configuration.isOn ? 1 : 0.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Rectangle().fill(configuration.isOn ? accent.opacity(0.3) : Color.clear))
                .overlay(Rectangle().stroke(configuration.isOn ? accent : Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Flat square text field.
struct SquareFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Rectangle().fill(Palette.surface))
            .overlay(Rectangle().stroke(Palette.line, lineWidth: 1))
    }
}

extension View {
    func squareField() -> some View { modifier(SquareFieldStyle()) }
}

/// Square drop-down: a SquareButtonStyle button that pops up a native menu of the options.
struct SquarePicker<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var width: CGFloat = 180

    var body: some View {
        Button(action: popUp) {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.label ?? L("選択してください"))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .frame(width: width - 24, alignment: .leading)
        }
        .buttonStyle(SquareButtonStyle(compact: true))
    }

    private func popUp() {
        popUpMenu(options.map { option in
            (option.label, option.value == selection, { selection = option.value })
        })
    }
}

/// Show a native menu at the mouse pointer. Each item: title, checked, action.
func popUpMenu(_ items: [(String, Bool, () -> Void)]) {
    let menu = NSMenu()
    for (title, checked, handler) in items {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        let action = MenuAction(handler)
        item.target = action
        item.representedObject = action  // keeps the target alive while the menu is open
        item.state = checked ? .on : .off
        menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
}

private final class MenuAction: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}
