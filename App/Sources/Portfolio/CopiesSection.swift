import KortopiaKit
import SwiftUI

/// Our copies of the card, a line for those that are alike, and what they are worth.
struct CopiesSection: View {
    let copies: CardCopies
    let lines: [CopyLine]
    /// The page asks before copies are removed, and presents the explanations: a line or a header can go away under them.
    let remove: ([CopyLine]) -> Void
    let conditionHelp: () -> Void
    let priceHelp: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    var body: some View {
        let versions = copies.versions, names = copies.names
        let prices = copies.portfolio.prices[copies.card.id]
        Section {
            if lines.isEmpty { Text("Not in your portfolio").foregroundStyle(.secondary) }
            ForEach(lines) { line in
                CopyLineRow(copies: copies, line: line, name: names[line.version] ?? line.version, alone: lines.count == 1,
                            part: copies.portfolio.part(line), known: prices != nil, remove: { remove([line]) }) {
                    CopyMenu(copies: copies, line: line, alone: lines.count == 1, versions: versions, names: names, remove: { remove([line]) }, help: conditionHelp)
                }
            }
            add(versions.filter { !$0.isEmpty }, names, prices)
        } header: {
            header
        } footer: {
            if copies.changedElsewhere { Text("Your portfolio has just changed. Check again.") }
        }
        .onChange(of: lines) { copies.changed($0, $1) }
        .task(id: copies.changedElsewhere) {
            guard copies.changedElsewhere else { return }
            AccessibilityNotification.Announcement(String(localized: "Your portfolio has just changed. Check again.")).post()
            if (try? await Task.sleep(for: .seconds(8))) != nil { copies.noted() }
        }
    }

    /// With one line, the line says it all.
    @ViewBuilder private var header: some View {
        let total = copies.portfolio.total(of: lines)
        let help = total.worth?.calculated == true
        if lines.count > 1 {
            let title = HStack(spacing: 0) {
                Text("All \(lines.reduce(0) { $0 + $1.count }) cards")
                if help { PriceHelpButton(showHelp: priceHelp) }
            }
            let amount = VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                Text(verbatim: total.worth.map { priceText.worth($0) } ?? "").foregroundStyle(.primary).monospacedDigit()
                    .accessibilityLabel(Text(verbatim: total.worth.map { priceText.spoken($0) } ?? ""))
                if total.unpriced > 0 { Text("\(total.unpriced) without a price").font(.footnote) }
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading) { title; amount }
            } else {
                HStack(alignment: .firstTextBaseline) { title; Spacer(); amount }
            }
        } else if help {
            HStack(spacing: 0) {
                Text("Price by condition")
                PriceHelpButton(showHelp: priceHelp)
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

    var body: some View {
        let large = typeSize.isAccessibilitySize
        Menu { menu } label: {
            Group {
                if large {
                    VStack(alignment: .leading, spacing: 4) { what; amount; count.hidden() }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        what
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 6) { amount; count.hidden() }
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

    private var condition: String { line.condition.isEmpty ? String(localized: "Condition not set") : CardCondition.name(line.condition) }

    private var what: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.fontWeight(.semibold)
            HStack(spacing: 4) {
                Text(verbatim: condition)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if let part, let explanation = priceText.explanation(part) {
                Text(verbatim: explanation).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var amount: some View {
        Text(verbatim: part.map { priceText.worth($0.worth) } ?? (known ? PriceText.none : PriceText.unknown))
            .fontWeight(part == nil ? .regular : .semibold).foregroundStyle(part == nil ? .secondary : .primary).monospacedDigit()
            // A price broken over two lines reads as another price.
            .lineLimit(1).minimumScaleFactor(0.6)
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

/// What can be done to the copies of a line. What is chosen is for all of it, as the line shows it; one of them has a menu of its own.
private struct CopyMenu: View {
    let copies: CardCopies
    let line: CopyLine
    let alone: Bool
    let versions: [String]
    let names: [String: String]
    let remove: () -> Void
    let help: () -> Void

    var body: some View {
        if line.count > 1 {
            Menu("Only one of them") { choices(.one) }
        }
        choices(.all)
        // The page has a button that removes all there are.
        if line.count > 1, !alone {
            Section { Button("Remove all \(line.count)", systemImage: "trash", role: .destructive, action: remove) }
        }
    }

    @ViewBuilder private func choices(_ which: Portfolio.Which) -> some View {
        let several = which == .all && line.count > 1
        let choices = versions.filter { !$0.isEmpty || line.version.isEmpty }
        if choices.count > 1 {
            Section(several ? "Version of all \(line.count) cards" : "Version") {
                ForEach(choices, id: \.self) { version in
                    Toggle(isOn: Binding(get: { version == line.version }, set: { if $0 { copies.change(line, which, .version(version)) } })) {
                        Text(verbatim: names[version].flatMap { $0.isEmpty ? nil : $0 } ?? CardCondition.name(""))
                    }
                }
            }
        }
        Section(several ? "Condition of all \(line.count) cards" : "Condition") {
            ConditionChoices(condition: line.condition, help: help) { copies.change(line, which, .condition($0)) }
        }
    }
}
