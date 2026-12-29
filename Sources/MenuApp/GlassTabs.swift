import SwiftUI

/// Keep native tab roles, focus and keyboard selection. The glass covers the
/// complete bar so the touch target and the visible capsule coincide.
struct GlassTabs: View {
    @Binding var selection: Hub.Section
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        tabs
            .labelsHidden()
            .controlSize(.extraLarge)
            .frame(minWidth: 240)
            .fixedSize(horizontal: true, vertical: false)
            .background {
                // Keep labels out of the material pass, including when the
                // app is inactive. The system tab thumb supplies interaction.
                Color.clear.glassEffect(.regular, in: .capsule)
            }
            .transaction {
                if reduceMotion {
                    $0.disablesAnimations = true
                    $0.animation = nil
                }
            }
    }

    @ViewBuilder private var tabs: some View {
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                picker.pickerStyle(.tabs)
            } else {
                picker.pickerStyle(.segmented)
            }
        #else
            picker.pickerStyle(.segmented)
        #endif
    }

    private var picker: some View {
        Picker("设置页", selection: $selection) {
            ForEach(Hub.Section.allCases, id: \.self) { item in
                Text(item.title).tag(item)
            }
        }
    }
}
