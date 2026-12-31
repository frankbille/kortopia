import SwiftUI

/// Asks once, at the top of the portfolio, whether what came of scans may be sent. It covers nothing.
struct ScanResultsQuestion: View {
    // Also asked in the settings.
    static var title: Text { Text("Help make the scanner better?") }
    static var text: Text {
        Text("Kortopia can tell the server what the scanner answers when you scan, and which card it really was, with the time, the kind of device and the versions. Never a picture. It is used to make the scanner better. You can turn it off again in the settings.")
    }

    let results: ScanResults
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // On a wide window the buttons are beside the text, as in the other notices.
        let wide = width == .regular && !typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 6) {
                Self.title.font(.headline).accessibilityAddTraits(.isHeader)
                Self.text.font(.subheadline)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons(wide: wide)
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
    }

    private func buttons(wide: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { say(false) } label: { Text("No thanks").frame(maxWidth: wide ? nil : .infinity) }
                .buttonStyle(.bordered)
            Button { say(true) } label: { Text("Yes").frame(minWidth: wide ? 60 : nil, maxWidth: wide ? nil : .infinity) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color(.systemBackground))
        }
        .controlSize(.large)
        .fixedSize(horizontal: wide, vertical: false)
    }

    private func say(_ yes: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { results.say(yes) }
    }
}
