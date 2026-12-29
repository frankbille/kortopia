import SwiftUI

/// A row of a list that shows the condition and, tapped anywhere, offers the steps.
struct ConditionMenu: View {
    let title: Text
    /// Nil: the copies differ.
    let condition: String?
    let help: () -> Void
    let choose: (String) -> Void

    private var value: Text { condition.map { Text(verbatim: CardCondition.name($0)) } ?? Text("Different") }

    var body: some View {
        Menu {
            choice("", Text("Not set"))
            ForEach(CardCondition.allCases, id: \.self) { choice($0.rawValue, Text(verbatim: "\($0.name) (\($0.short))")) }
            if let condition, !condition.isEmpty, CardCondition(rawValue: condition) == nil {
                choice(condition, Text(verbatim: CardCondition.name(condition)))
            }
            Divider()
            Button("Help choosing", systemImage: "questionmark.circle", action: help)
        } label: {
            // Puts the value under the title when there isn't room beside it.
            LabeledContent {
                HStack(spacing: 4) {
                    value
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            } label: {
                title.foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .tint(.primary)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    /// A toggle has a checkmark, and there can be none: when the copies differ.
    private func choice(_ code: String, _ name: Text) -> some View {
        Toggle(isOn: Binding(get: { condition == code }, set: { if $0 { choose(code) } })) { name }
    }
}
