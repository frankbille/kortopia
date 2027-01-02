import KortopiaKit
import SwiftUI

/// Our copies of the card, a line for those that are alike, and what they are worth.
struct CopiesSection: View {
    let copies: CardCopies
    let lines: [CopyLine]
    /// Those of `copies`, which the page has worked out already.
    let names: [String: String]
    /// The page asks before copies are removed, and presents the explanations: a line or a header can go away under them.
    let remove: ([CopyLine]) -> Void
    let conditionHelp: () -> Void
    let priceHelp: () -> Void
    let grade: (CopyLine) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    var body: some View {
        let versions = copies.versions
        let prices = copies.portfolio.prices[copies.card.id]
        Section {
            if lines.isEmpty { Text("Not in your portfolio").foregroundStyle(.secondary) }
            ForEach(lines) { line in
                CopyLineRow(copies: copies, line: line, name: names[line.version] ?? line.version, alone: lines.count == 1,
                            part: copies.portfolio.part(line), known: prices != nil, remove: { remove([line]) }) {
                    CopyMenu(copies: copies, line: line, alone: lines.count == 1, versions: versions, names: names, remove: { remove([line]) }, help: conditionHelp,
                             grade: { grade(line) })
                }
                // Part of the line above it.
                .listRowSeparator(line.grading?.number == nil ? .automatic : .hidden, edges: .bottom)
                .listRowInsets(.bottom, line.grading?.number == nil ? nil : 0)
                if let grading = line.grading, let number = grading.number {
                    NumberRow(grading: grading, number: number)
                        .listRowSeparator(.hidden, edges: .top)
                        .listRowInsets(.vertical, 0)
                }
            }
            add(versions.filter { !$0.isEmpty }, names, prices)
        } header: {
            header(versions, names)
        } footer: {
            let sources = copies.portfolio.total(of: lines).worth?.sources ?? []
            if copies.changedElsewhere || !PriceCredit.of(sources).isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    PriceCredits(sources: sources, font: .footnote)
                    if copies.changedElsewhere { Text("Your portfolio has just changed. Check again.") }
                }
            }
        }
        .onChange(of: lines) { copies.changed($0, $1) }
        .task(id: copies.changedElsewhere) {
            guard copies.changedElsewhere else { return }
            AccessibilityNotification.Announcement(String(localized: "Your portfolio has just changed. Check again.")).post()
            if (try? await Task.sleep(for: .seconds(8))) != nil { copies.noted() }
        }
    }

    /// With one line, the line says it all.
    @ViewBuilder private func header(_ versions: [String], _ names: [String: String]) -> some View {
        let total = copies.portfolio.total(of: lines)
        let help = PriceHelpText(total.worth)
        if lines.count > 1 {
            let count = lines.reduce(0) { $0 + $1.count }
            // A condition is only for those that aren't graded.
            let ungraded = lines.filter { $0.grading == nil }, left = ungraded.reduce(0) { $0 + $1.count }
            let title = HStack(spacing: 0) {
                Menu {
                    CopyChoices(count: count, versions: versions, names: names, version: Set(lines.map(\.version)),
                                condition: left == 0 ? nil : Set(ungraded.map(\.condition)), ungraded: left < count ? left : nil,
                                help: conditionHelp) { copies.change(lines, $0) }
                } label: {
                    HStack(spacing: 4) {
                        Text("All \(count) cards")
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                    }
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .menuOrder(.fixed)
                .tint(.secondary)
                // On one line where the amount is next to it, which gives way.
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                // Large enough to hit, without making the header taller.
                .padding(.vertical, -13)
                if !help.isEmpty { HelpButton(label: "How the price is worked out", text: help.text, showHelp: priceHelp) }
            }
            let amount = VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                Text(verbatim: total.worth.map { priceText.worth($0) } ?? "").foregroundStyle(.primary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel(Text(verbatim: total.worth.map { priceText.spoken($0) } ?? ""))
                if total.unpriced > 0 { Text("\(total.unpriced) without a price").font(.footnote) }
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading) { title; amount }
            } else {
                HStack(alignment: total.unpriced > 0 ? .firstTextBaseline : .center) { title; Spacer(); amount }
            }
        } else if !help.isEmpty {
            HStack(spacing: 0) {
                Text(help.byGrade ? "Price by grade" : "Price by condition")
                HelpButton(label: "How the price is worked out", text: help.text, showHelp: priceHelp)
            }
        }
    }

    /// A copy in any version. One more of a kind that is there is the plus on its line.
    @ViewBuilder private func add(_ versions: [String], _ names: [String: String], _ prices: CardPrices?) -> some View {
        if versions.count > 1 {
            Menu {
                Section("Which version?") {
                    ForEach(versions, id: \.self) { version in
                        Button { copies.add(version: version) } label: {
                            Text(verbatim: names[version] ?? version)
                            Text(verbatim: priceText.text(prices, version: version))
                        }
                    }
                }
            } label: {
                Label(lines.isEmpty ? "Add" : "Add another version", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .menuOrder(.fixed)
        } else if lines.isEmpty {
            Button("Add", systemImage: "plus") { copies.add(version: versions.first ?? "") }
        }
    }
}

/// Copies that are the same in everything: how many, what they are and what they are worth. Tapped, it offers to change them.
private struct CopyLineRow<Choices: View>: View {
    let copies: CardCopies
    let line: CopyLine
    let name: String
    /// The only line there is.
    let alone: Bool
    let part: Portfolio.WorthPart?
    /// False when the prices haven't come yet.
    let known: Bool
    /// The last one of the line is only removed after a question.
    let remove: () -> Void
    @ViewBuilder let menu: Choices
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText
    @Environment(\.gradings) private var gradings

    var body: some View {
        let large = typeSize.isAccessibilitySize
        Menu { menu } label: {
            Group {
                if large {
                    VStack(alignment: .leading, spacing: 4) { what; amount; explanation; place }.multilineTextAlignment(.leading)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        what
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 6) { amount; place }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .tint(.primary)
        .accessibilityLabel(Text(verbatim: spokenName))
        .accessibilityValue(Text(verbatim: spokenWorth))
        // In the place that is kept for it, and not in the label, where it couldn't be tapped.
        .overlay(alignment: large ? .bottomLeading : .bottomTrailing) { count }
    }

    private var title: Text {
        if name.isEmpty { return Text("\(line.count) cards") }
        return line.count > 1 ? Text(verbatim: "\(line.count) × \(name)") : Text(verbatim: name)
    }

    /// What the line says of its copies: the grade, or else the condition.
    private var condition: String {
        if let grading = line.grading { return [gradings.name(grading), gradings.title(grading)].compactMap(\.self).joined(separator: ", ") }
        return line.conditionText
    }

    private var what: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.fontWeight(.semibold)
            HStack(spacing: 4) {
                if let grading = line.grading {
                    // Under each other with very large text, where they don't fit beside each other.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                    layout {
                        GradeTag(name: gradings.name(grading), lines: typeSize.isAccessibilitySize ? 3 : 1)
                        if let title = gradings.title(grading) { Text(verbatim: title) }
                    }
                } else {
                    Text(verbatim: condition)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(.secondary)
            // Under the amount where that is in the same column: above it, it reads as the amount.
            if !typeSize.isAccessibilitySize { explanation }
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private var explanation: some View {
        if let part, let explanation = priceText.explanation(part) {
            Text(verbatim: explanation).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var amount: some View {
        Text(verbatim: part.map { priceText.worth($0.worth) } ?? (known ? PriceText.none : PriceText.unknown))
            .fontWeight(part == nil ? .regular : .semibold).foregroundStyle(part == nil ? .secondary : .primary).monospacedDigit()
            // A price broken over two lines reads as another price.
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    /// Kept free for `count`. Its size and not a hidden one, because making these is most of what opening the page takes.
    private var place: some View {
        Color.clear.frame(width: CountSize.value.width, height: CountSize.value.height)
    }

    private var count: some View {
        Stepper { EmptyView() } onIncrement: {
            copies.addOne(to: line)
        } onDecrement: {
            if line.count > 1 { copies.removeOne(from: line) } else { remove() }
        }
        // Without a label rather than with a hidden one, which makes the control darker.
        .fixedSize()
        .accessibilityLabel(Text(verbatim: spokenName))
        .accessibilityValue(Text("\(line.count) cards"))
    }

    private var spokenName: String {
        ([String(localized: "\(line.count) cards")] + [name].filter { !$0.isEmpty } + [condition]).joined(separator: ", ")
    }

    private var spokenWorth: String {
        guard let part else { return known ? PriceText.none : String(localized: "Price not fetched yet") }
        return [priceText.spoken(part.worth), priceText.explanation(part)].compactMap(\.self).joined(separator: ", ")
    }
}

/// The number on the label of a graded line. Tapped, it opens the company's page about it, where there is one.
private struct NumberRow: View {
    let grading: Grading
    let number: String
    @Environment(\.gradings) private var gradings
    @Environment(\.openURL) private var openURL

    var body: some View {
        let company = gradings[grading.company]?.name ?? grading.company
        Group {
            if let page = gradings.page(grading) {
                Button { openURL(page) } label: {
                    HStack {
                        text
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .tint(.primary)
                .accessibilityLabel(Text(AttributedString.spokenNumber(number)))
                .accessibilityRemoveTraits(.isButton)
                .accessibilityAddTraits(.isLink)
                .accessibilityHint(Text("Opens the page at \(company)"))
            } else {
                text.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                    .accessibilityElement()
                    .accessibilityLabel(Text(AttributedString.spokenNumber(number)))
            }
        }
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = number } }
    }

    private var text: some View { Text("Number \(number)").font(.subheadline).monospacedDigit().foregroundStyle(Color.primary).multilineTextAlignment(.leading) }
}

/// The system's stepper, which is the same with every text size.
private enum CountSize {
    static let value = UIStepper().intrinsicContentSize
}

/// What can be done to the copies of a line. What is chosen is for all of it, as the line shows it; one of them has a menu of its own.
private struct CopyMenu: View {
    let copies: CardCopies
    let line: CopyLine
    let alone: Bool
    let versions: [String]
    let names: [String: String]
    let remove: () -> Void
    let help: () -> Void
    let grade: () -> Void
    @Environment(\.gradings) private var gradings

    var body: some View {
        // Of a graded line, only the version can be chosen for one.
        if line.count > 1, line.grading == nil || versions.count(where: { !$0.isEmpty }) > 1 {
            Menu("Only one of them") { choices(.one) }
        }
        choices(.all)
        // The page has a button that removes all there are.
        if line.count > 1, !alone {
            Section { Button("Remove all \(line.count)", systemImage: "trash", role: .destructive, action: remove) }
        }
    }

    private func choices(_ which: Portfolio.Which) -> some View {
        CopyChoices(count: which == .all ? line.count : 1, versions: versions, names: names, version: [line.version],
                    condition: line.grading == nil ? [line.condition] : nil, help: help,
                    grade: which == .all && (line.grading != nil || !gradings.companies.isEmpty) ? (gradeTitle, grade) : nil) {
            copies.change(line, which, $0)
        }
    }

    private var gradeTitle: LocalizedStringKey {
        switch (line.grading == nil, line.count > 1) {
        case (true, false): "Graded…"
        case (true, true): "One of them is graded…"
        case (false, false): "Change grade or number…"
        case (false, true): "Change one of them…"
        }
    }
}

/// The versions and conditions that copies can be given.
private struct CopyChoices: View {
    /// The copies that a choice is for.
    let count: Int
    let versions: [String]
    let names: [String: String]
    /// What they are now. Without a checkmark when they differ.
    let version: Set<String>
    /// Nil: they are all graded, and have none to choose.
    let condition: Set<String>?
    /// How many aren't graded, where the others are.
    var ungraded: Int? = nil
    let help: () -> Void
    /// The item that leads to the grading, and what it is called.
    var grade: (LocalizedStringKey, () -> Void)? = nil
    let choose: (CopyChange) -> Void

    var body: some View {
        let choices = versions.filter { !$0.isEmpty || version == [""] }
        if choices.count > 1 {
            Section(count > 1 ? "Version of all \(count) cards" : "Version") {
                ForEach(choices, id: \.self) { each in
                    Toggle(isOn: Binding(get: { version == [each] }, set: { if $0 { choose(.version(each)) } })) {
                        Text(verbatim: names[each].flatMap { $0.isEmpty ? nil : $0 } ?? CardCondition.name(""))
                    }
                }
            }
        }
        if let (title, action) = grade {
            Section { Button(title, systemImage: "rectangle.portrait.inset.filled", action: action) }
        }
        if let condition {
            Section(conditionTitle) {
                ConditionChoices(condition: condition.count == 1 ? condition.first : nil, help: help) { choose(.condition($0)) }
            }
        }
    }

    private var conditionTitle: LocalizedStringKey {
        if let ungraded { return "Condition of \(ungraded) cards that aren't graded" }
        return count > 1 ? "Condition of all \(count) cards" : "Condition"
    }
}
