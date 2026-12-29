import SwiftUI
import RemoteCore

struct Keycaps: View {
    let shortcut: Shortcut

    var body: some View {
        HStack(spacing: 3) {
            let caps = shortcut.keycaps
            ForEach(caps.indices, id: \.self) { index in
                Text(caps[index])
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .frame(minWidth: 15, minHeight: 21)
                    .padding(.horizontal, 4)
                    .background(.primary.opacity(0.055), in: .rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.085), lineWidth: 0.6))
            }
        }
        // "Space" and its localized names are a single key. Keeping the
        // whole chord together lets the surrounding row allocate it room.
        .fixedSize()
        .accessibilityRepresentation { Text(shortcut.spoken) }
    }
}

struct Dots: View {
    let count: Int
    var highlighted = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { _ in Circle().frame(width: 5, height: 5) }
        }
        .foregroundStyle(highlighted ? Color.accentColor : .secondary)
        .frame(width: 22)
        .accessibilityHidden(true)
    }
}

struct ActionLabel: View {
    let gesture: TapAction
    var highlighted = false
    var body: some View {
        HStack(spacing: 9) {
            Dots(count: gesture.rawValue, highlighted: highlighted)
            Text(gesture.label).foregroundStyle(.secondary)
            Text(gesture.name).fontWeight(.medium)
        }
    }
}

// The standalone macOS 27 Command Line Tools ship the State property wrapper
// but omit the optional SwiftUIMacros plug-in. Select the wrapper explicitly.
typealias ViewState<Value> = SwiftUI.State<Value>
