import KortopiaKit
import SwiftUI

/// A row of a list that shows the condition and, tapped anywhere, offers the steps.
struct ConditionMenu: View {
    let title: Text
    let condition: String
    /// What it is graded, and then the condition isn't shown.
    var grading: Grading? = nil
    /// The graded copies that there are to choose from.
    var graded: [Grading] = []
    var chooseGrading: (Grading) -> Void = { _ in }
    let help: () -> Void
    let choose: (String) -> Void
    @Environment(\.gradings) private var gradings

    private var value: Text { Text(verbatim: grading.map(gradings.name) ?? CardCondition.name(condition)) }

    /// The number too, which tells two slabs apart.
    private var spokenValue: Text {
        guard let grading, let number = grading.number else { return value }
        return Text(AttributedString(gradings.name(grading) + ", ") + .spokenNumber(number))
    }

    var body: some View {
        Menu {
            if graded.isEmpty {
                ConditionChoices(condition: condition, help: help, choose: choose)
            } else {
                Section("Graded copies") {
                    ForEach(graded, id: \.self) { each in
                        Toggle(isOn: Binding(get: { grading == each }, set: { if $0 { chooseGrading(each) } })) {
                            Text(verbatim: [gradings.name(each), each.number].compactMap(\.self).joined(separator: "\u{A0}· "))
                        }
                    }
                }
                Section("Not graded") {
                    ConditionChoices(condition: grading == nil ? condition : nil, help: help, choose: choose)
                }
            }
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
        .accessibilityValue(spokenValue)
    }
}

/// The steps in a menu, and the help about them.
struct ConditionChoices: View {
    /// Nil: the copies differ.
    let condition: String?
    let help: () -> Void
    let choose: (String) -> Void

    var body: some View {
        choice("", Text("Not set"))
        ForEach(CardCondition.allCases, id: \.self) { choice($0.rawValue, Text(verbatim: "\($0.name) (\($0.short))")) }
        if let condition, !condition.isEmpty, CardCondition(rawValue: condition) == nil {
            choice(condition, Text(verbatim: CardCondition.name(condition)))
        }
        Divider()
        Button("Help choosing", systemImage: "questionmark.circle", action: help)
    }

    /// A toggle has a checkmark.
    private func choice(_ code: String, _ name: Text) -> some View {
        Toggle(isOn: Binding(get: { condition == code }, set: { if $0 { choose(code) } })) { name }
    }
}
