import Charts
import KortopiaKit
import SwiftUI

/// The top of the portfolio: what it is worth, how much prices and cards have changed that, and the value over time.
struct ValueView: View {
    let portfolio: Portfolio
    let history: ValueHistory
    @AppStorage("valuePeriod") private var period = ValuePeriod.month

    var body: some View {
        let totals = portfolio.totals
        // Made here and not below, so that a finger on the graph only moves what is drawn.
        ValueContent(totals: totals, graph: history.graph(of: portfolio, totals, period: period), period: $period)
    }
}

private struct ValueContent: View {
    let totals: Portfolio.Totals
    let graph: ValueGraph
    @Binding var period: ValuePeriod
    /// Where the finger is.
    @State private var touched: Double?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shown = touched.map(graph.point(closestTo:)), change = graph.change(to: shown ?? graph.points.last!)
        // Nothing to compare with yet.
        let first = graph.points.count == 1
        if width == .regular && !typeSize.isAccessibilitySize {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    value(shown)
                    if !first { ValueChange(change: change, stacked: true) }
                    Spacer(minLength: 0)
                    choice
                }
                .frame(width: 300, alignment: .leading)
                chart(shown, scale: true)
            }
            .frame(height: first ? 110 : 210)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                value(shown)
                if !first { ValueChange(change: change, stacked: false) }
                chart(shown, scale: false).frame(height: first ? 48 : typeSize.isAccessibilitySize ? 76 : 104)
                choice
            }
        }
    }

    @ViewBuilder private func value(_ shown: ValueGraph.Point?) -> some View {
        if let shown {
            // In the same place and as high as what it replaces, so that the graph stays under the finger.
            ValueSummary(totals: totals, font: .largeTitle.bold(), counted: Text("\(totals.cards) cards")).hidden()
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: PriceText.euro(Double(shown.value) / 100)).font(.largeTitle.bold()).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text(verbatim: PriceText.day(shown.day.date)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
        } else {
            ValueSummary(totals: totals, font: .largeTitle.bold(), counted: Text("\(totals.cards) cards"))
        }
    }

    private func chart(_ shown: ValueGraph.Point?, scale: Bool) -> some View {
        ValueChart(graph: graph, shown: shown, scale: scale, touched: $touched)
    }

    @ViewBuilder private var choice: some View {
        if !graph.periods.isEmpty {
            Picker("Period", selection: Binding { graph.period } set: { period = $0 }) {
                ForEach(graph.periods, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}

extension ValuePeriod {
    var title: LocalizedStringResource {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }
}

/// What prices did and what cards did, each with the mark it has in the graph.
private struct ValueChange: View {
    let change: ValueGraph.Change
    /// Under each other, where there is room for it.
    let stacked: Bool

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 6) { parts }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { parts }
                    VStack(alignment: .leading, spacing: 4) { parts }
                }
            }
        }
        .font(.subheadline)
        // Larger than this, the graph and these two would leave no room for the cards on a small phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    @ViewBuilder private var parts: some View {
        part(change.prices == 0 ? "equal" : change.prices > 0 ? "arrow.up.right" : "arrow.down.right", change.prices == 0 ? .secondary : ValueChart.color(rising: change.prices > 0),
             Text("Prices"), change.prices, change.share)
        part("square.stack.fill", .secondary, Text("Cards"), change.cards, nil)
    }

    private func part(_ symbol: String, _ color: Color, _ name: Text, _ cents: Int, _ share: Double?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small).fontWeight(.semibold).foregroundStyle(color).accessibilityHidden(true)
            name.foregroundStyle(.secondary)
            Text(verbatim: PriceText.change(cents)).fontWeight(.semibold).monospacedDigit()
            if let share, cents != 0 { Text(verbatim: "(\(PriceText.percent(share)))").foregroundStyle(.secondary).monospacedDigit() }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityElement()
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(name)
        .accessibilityValue(Text(verbatim: ([PriceText.spokenChange(cents)] + (cents == 0 ? [] : [share].compactMap(\.self).map { PriceText.percent($0) })).joined(separator: ", ")))
    }
}

/// The value as a line. Under it, in grey, what it would be if no price had moved: the coloured part between them is what prices did.
private struct ValueChart: View {
    let graph: ValueGraph
    let shown: ValueGraph.Point?
    /// With amounts beside it, where there is room for them.
    let scale: Bool
    @Binding var touched: Double?

    /// VoiceOver gets a description of its own, so nothing here needs a name. A text of its own, or it would be one to translate.
    private let unnamed = ""

    static func color(rising: Bool) -> Color { rising ? .green : .red }

    /// A point in the currency that is shown.
    private struct Mark: Identifiable {
        let id: Int, value: Double, cards: Double
        init(_ point: ValueGraph.Point) {
            // Cards that had gone up and left again can have taken more with them than was ever put in.
            (id, value, cards) = (point.day.number, PriceText.shown(point.value), PriceText.shown(max(point.withoutPrices, 0)))
        }
    }

    var body: some View {
        let marks = graph.drawn().map(Mark.init), first = marks[0].id, last = marks.last!.id, alone = marks.count == 1
        let low = marks.map { min($0.value, $0.cards) }.min()!, high = marks.map { max($0.value, $0.cards) }.max()!
        let margin = max((high - low) * 0.1, high * 0.01, 0.01), floor = max(low - margin, 0)
        let end = PriceText.euro(Double(graph.points.last!.value) / 100)
        Chart {
            if alone {
                // The first day: where the line will go on from.
                RuleMark(xStart: .value(unnamed, last - 1), xEnd: .value(unnamed, last), y: .value(unnamed, marks[0].value))
                    .foregroundStyle(.tertiary).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
            } else {
                ForEach(marks) { mark in
                    AreaMark(x: .value(unnamed, mark.id), yStart: .value(unnamed, floor), yEnd: .value(unnamed, mark.cards), series: .value(unnamed, "cards"))
                        .foregroundStyle(.linearGradient(colors: [.gray.opacity(0.35), .gray.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                    AreaMark(x: .value(unnamed, mark.id), yStart: .value(unnamed, mark.cards), yEnd: .value(unnamed, max(mark.value, mark.cards)), series: .value(unnamed, "up"))
                        .foregroundStyle(Self.color(rising: true).opacity(0.35))
                    AreaMark(x: .value(unnamed, mark.id), yStart: .value(unnamed, min(mark.value, mark.cards)), yEnd: .value(unnamed, mark.cards), series: .value(unnamed, "down"))
                        .foregroundStyle(Self.color(rising: false).opacity(0.35))
                    LineMark(x: .value(unnamed, mark.id), y: .value(unnamed, mark.value))
                        .foregroundStyle(.tint).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
            if let shown { RuleMark(x: .value(unnamed, shown.day.number)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1)) }
            let mark = shown.map(Mark.init) ?? marks.last!
            PointMark(x: .value(unnamed, mark.id), y: .value(unnamed, mark.value)).foregroundStyle(.tint).symbolSize(70)
        }
        .chartXAxis {
            // The ends, and part of the chart so that they are under the ends of the line.
            AxisMarks(values: alone ? [last] : [first, last]) { mark in
                let isLast = mark.index == mark.count - 1
                AxisValueLabel(anchor: isLast ? .topTrailing : .topLeading, collisionResolution: .disabled, horizontalSpacing: 0) {
                    (isLast ? Text("Today") : Text(verbatim: PriceText.day(graph.points[0].day.date)))
                        .font(.caption).foregroundStyle(Color(.secondaryLabel)).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            }
        }
        .chartYAxis {
            if scale, !alone {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: PriceText.whole)
                }
            }
        }
        .chartXScale(domain: (alone ? first - 1 : first)...last)
        .chartYScale(domain: floor...(high + margin))
        .chartXSelection(value: $touched)
        .accessibilityElement()
        .accessibilityLabel("Value over time")
        .accessibilityValue(alone ? Text(verbatim: end)
            : Text("From \(PriceText.euro(Double(graph.points[0].value) / 100)) on \(PriceText.day(graph.points[0].day.date)) to \(end) today"))
        .accessibilityChartDescriptor(ValueDescription(graph: graph))
    }
}

/// The graph as VoiceOver reads it aloud and plays it.
private struct ValueDescription: AXChartDescriptorRepresentable {
    let graph: ValueGraph

    func makeChartDescriptor() -> AXChartDescriptor {
        let points = graph.drawn(), values = points.map { PriceText.shown($0.value) }
        let first = Double(points[0].day.number), last = Double(points.last!.day.number)
        return AXChartDescriptor(
            title: String(localized: "Value over time"), summary: nil,
            xAxis: AXNumericDataAxisDescriptor(title: String(localized: "Day"), range: first...max(last, first + 1), gridlinePositions: []) {
                PriceText.day(Day(number: Int($0.rounded())).date)
            },
            yAxis: AXNumericDataAxisDescriptor(title: String(localized: "Value"), range: values.min()!...max(values.max()!, values.min()! + 0.01), gridlinePositions: []) {
                PriceText.inShownCurrency($0)
            },
            additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: String(localized: "Value"), isContinuous: true,
                                            dataPoints: zip(points, values).map { AXDataPoint(x: Double($0.day.number), y: $1) })])
    }
}
