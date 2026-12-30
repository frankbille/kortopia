import SwiftUI

/// Adding a scanned card, on the panel and in the list alike. Once added, the button's place says so and is no longer a
/// button; Undo and one more are beside it.
struct AddControls: View {
    /// Copies added from this scan.
    let added: Int
    let available: Bool
    /// The card's name, for VoiceOver.
    let card: AttributedString
    /// In a row of the list: smaller, and no wider than it has to be.
    var compact = false
    let add: () -> Bool
    let undo: () -> Bool
    @State private var changes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AddLayout(fill: !compact) {
            // One view in both states, so that VoiceOver stays on it and the plus can turn into the checkmark.
            Button { if added == 0 { addOne() } } label: {
                AddLabel(added: added, available: available)
            }
            .buttonStyle(AddButtonStyle(added: added > 0, compact: compact))
            .disabled(!available)
            .allowsHitTesting(added == 0)
            .accessibilityRemoveTraits(added > 0 ? .isButton : [])
            if added > 0 {
                Group {
                    Button(action: undoOne) {
                        ViewThatFits(in: .horizontal) {
                            // Not a `Label`: a list spreads its icon and text apart.
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("Undo").lineLimit(1)
                            }
                            // As tall as "+1" beside it.
                            ZStack {
                                Text(verbatim: "+1").fixedSize().hidden()
                                Image(systemName: "arrow.uturn.backward")
                            }
                        }
                        .frame(minHeight: 22)
                    }
                    .accessibilityLabel(Text("Undo"))
                    Button(action: addOne) {
                        Text(verbatim: "+1").monospacedDigit().frame(minHeight: 22)
                    }
                    .accessibilityLabel(Text("Add one more"))
                }
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(compact ? .regular : .large)
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.impact, trigger: changes)
    }

    private func addOne() {
        guard animated(add) else { return }
        announce(CardLabel.list([AttributedString(localized: "Added (\(added + 1))"), card]))
    }

    private func undoOne() {
        guard animated(undo) else { return }
        announce(CardLabel.list([AttributedString(localized: "Undone"), card]))
    }

    private func animated(_ change: () -> Bool) -> Bool {
        let done = withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { change() }
        if done { changes += 1 }
        return done
    }

    private func announce(_ text: AttributedString) { AccessibilityNotification.Announcement(text).post() }
}

/// "Add", "Add one more", "Added (2)", or why nothing can be added.
struct AddLabel: View {
    let added: Int
    /// Where there is no "+1" beside it: there are some already.
    var more = false
    let available: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if available {
            HStack(spacing: 6) {
                Image(systemName: added > 0 ? "checkmark" : "plus")
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .accessibilityHidden(true)
                Text(added > 0 ? "Added (\(added))" : more ? "Add one more" : "Add")
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
        } else {
            PortfolioUnavailableLabel()
        }
    }
}

/// Filled with the tint while it adds; a soft green once it is a status.
struct AddButtonStyle: ButtonStyle {
    var added = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Look(style: self, configuration: configuration)
    }

    private struct Look: View {
        let style: AddButtonStyle
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            // The tint is light on a dark screen and dark on a light one.
            let text = style.added ? AnyShapeStyle(.primary)
                : enabled ? AnyShapeStyle(colorScheme == .dark ? .black : .white) : AnyShapeStyle(.secondary)
            let fill = style.added ? AnyShapeStyle(.green.opacity(0.25))
                : enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)
            configuration.label
                .font(style.compact ? .subheadline.weight(.semibold) : .headline)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: style.compact ? 36 : 50)
                .foregroundStyle(text)
                .background(fill, in: .capsule)
                // While its width changes, the text would be outside.
                .clipShape(.capsule)
                .opacity(configuration.isPressed ? 0.7 : 1)
                // Easier to hit than it is tall.
                .contentShape(.interaction, Rectangle().inset(by: style.compact ? -4 : 0))
        }
    }
}

/// The Add button or its status, then Undo and "+1": on one line, with Undo as an icon when the word doesn't fit, and
/// else under the status. A layout rather than `ViewThatFits`, so that the button stays the same view.
private struct AddLayout: Layout {
    /// The status takes the width that is left.
    let fill: Bool
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(subviews, width: proposal.width).reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.midY), anchor: .leading,
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, width proposed: CGFloat?) -> [CGRect] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let width = proposed.flatMap { $0.isFinite ? $0 : nil } ?? ideal.reduce(0, +) + spacing * CGFloat(max(ideal.count - 1, 0))
        func height(_ index: Int, _ width: CGFloat) -> CGFloat {
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        func line(_ widths: [(Int, CGFloat)], at y: CGFloat) -> [CGRect] {
            let tallest = widths.map { height($0.0, $0.1) }.max() ?? 0
            var x: CGFloat = 0
            return widths.map { _, width in
                defer { x += width + spacing }
                return CGRect(x: x, y: y, width: width, height: tallest)
            }
        }
        guard subviews.count == 3 else { return line([(0, fill ? width : min(ideal[0], width))], at: 0) }
        let icon = subviews[1].sizeThatFits(ProposedViewSize(width: 0, height: nil)).width
        // Half a point of room for rounding.
        for undo in [ideal[1], icon] where ideal[0] + undo + ideal[2] + 2 * spacing <= width + 0.5 {
            let status = fill ? width - undo - ideal[2] - 2 * spacing : ideal[0]
            return line([(0, status), (1, undo), (2, ideal[2])], at: 0)
        }
        let first = line([(0, fill ? width : min(ideal[0], width))], at: 0)
        let undo = ideal[1] + ideal[2] + spacing <= width ? ideal[1] : icon
        return first + line([(1, undo), (2, ideal[2])], at: first[0].maxY + spacing)
    }
}

extension Ownership {
    /// Nil when there is nothing to say.
    var text: String? {
        switch self {
        case .none: nil
        case .owned(let count): String(localized: "You have \(count)")
        case .total(let count): String(localized: "You have \(count) in total")
        }
    }
}
