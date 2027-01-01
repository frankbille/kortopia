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
    @State private var finger = Finger()
    /// The first graph after a start takes longer to draw than everything else here, so the value and the cards don't wait for it.
    @State private var drawsGraph = false
    @Environment(\.priceText) private var priceText
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shown = finger.day.map(graph.point(closestTo:)), change = graph.change(to: shown ?? graph.points.last!)
        // Nothing to compare with yet.
        let first = graph.points.count == 1
        Group { layout(shown, change, first: first) }
            .task {
                // Until the first frame is on the screen: without the pause, the graph would be part of it.
                try? await Task.sleep(for: .milliseconds(50))
                drawsGraph = true
            }
    }

    @ViewBuilder private func layout(_ shown: ValueGraph.Point?, _ change: ValueGraph.Change, first: Bool) -> some View {
        if width == .regular && !typeSize.isAccessibilitySize {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    value(shown)
                    PriceCredits(sources: totals.sources).padding(.top, -8)
                    if !first { ValueChange(change: change, stacked: true) }
                    Spacer(minLength: 0)
                    choice
                }
                .frame(width: 300, alignment: .leading)
                chart(scale: true)
            }
            .frame(height: first ? 110 : 210)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                value(shown)
                // As the line under it.
                PriceCredits(sources: totals.sources).dynamicTypeSize(...DynamicTypeSize.accessibility2).padding(.top, -4)
                if !first { ValueChange(change: change, stacked: false) }
                chart(scale: false).frame(height: first ? 48 : typeSize.isAccessibilitySize ? 76 : 104)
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
                        Text(verbatim: priceText.euro(Double(shown.value) / 100)).font(.largeTitle.bold()).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text(verbatim: PriceText.day(shown.day.date)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
        } else {
            ValueSummary(totals: totals, font: .largeTitle.bold(), counted: Text("\(totals.cards) cards"))
        }
    }

    /// In its place from the start, so that nothing moves when it comes.
    private func chart(scale: Bool) -> some View {
        Color.clear.overlay { if drawsGraph { ValueChart(graph: graph, scale: scale, finger: finger, priceText: priceText).equatable() } }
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
    @Environment(\.priceText) private var priceText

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
            Text(verbatim: priceText.change(cents)).fontWeight(.semibold).monospacedDigit()
            if let percent = PriceText.percent(share) { Text(verbatim: "(\(percent))").foregroundStyle(.secondary).monospacedDigit() }
        }
        .lineLimit(1).minimumScaleFactor(0.45)
        .accessibilityElement()
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(name)
        .accessibilityValue(Text(verbatim: [priceText.spokenChange(cents), PriceText.percent(share)].compactMap(\.self).joined(separator: ", ")))
    }
}

/// Where a finger is on the graph, as the number of a day. An object, so that the graph itself isn't drawn again each time it moves.
@Observable
private final class Finger { var day: Double? }

/// The value as a line. Under it, in grey, what it would be if no price had moved: the coloured part between them is what prices did.
private struct ValueChart: View, Equatable {
    let graph: ValueGraph
    /// With amounts beside it, where there is room for them.
    let scale: Bool
    let finger: Finger
    /// Given and compared, or the graph would keep the old currency.
    let priceText: PriceText

    static func == (a: ValueChart, b: ValueChart) -> Bool { a.graph == b.graph && a.scale == b.scale && a.finger === b.finger && a.priceText == b.priceText }

    /// VoiceOver gets a description of its own, so nothing here needs a name. A text of its own, or it would be one to translate.
    private let unnamed = ""

    static func color(rising: Bool) -> Color { rising ? .green : .red }

    /// A point in the currency that is shown.
    private struct Mark: Identifiable {
        let id: Int, value: Double, cards: Double
        /// The bottom of the graph.
        var floor = 0.0
        /// Without a series each, the three areas are drawn as one.
        let below = 0, risen = 1, fallen = 2
        var top: Double { max(value, cards) }
        var bottom: Double { min(value, cards) }

        init(_ point: ValueGraph.Point, _ priceText: PriceText) {
            // Cards that had gone up and left again can have taken more with them than was ever put in.
            (id, value, cards) = (point.day.number, priceText.shown(point.value), priceText.shown(max(point.withoutPrices, 0)))
        }
    }

    /// What is drawn, and from which amount to which, with a little room above and below.
    private var drawing: (marks: [Mark], range: ClosedRange<Double>) {
        var marks = graph.drawn().map { Mark($0, priceText) }
        let low = marks.map(\.bottom).min()!, high = marks.map(\.top).max()!
        let margin = max((high - low) * 0.1, high * 0.01, 0.01), floor = max(low - margin, 0)
        for index in marks.indices { marks[index].floor = floor }
        return (marks, floor...(high + margin))
    }

    var body: some View {
        let (marks, range) = drawing
        let first = marks[0].id, last = marks.last!.id, alone = marks.count == 1
        let end = priceText.euro(Double(graph.points.last!.value) / 100)
        Chart {
            if alone {
                // The first day: where the line will go on from.
                RuleMark(xStart: .value(unnamed, last - 1), xEnd: .value(unnamed, last), y: .value(unnamed, marks[0].value))
                    .foregroundStyle(.tertiary).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
            } else {
                // All points in one mark of each kind, which is much quicker than a mark for each point.
                AreaPlot(marks, x: .value(unnamed, \.id), yStart: .value(unnamed, \.floor), yEnd: .value(unnamed, \.cards), series: .value(unnamed, \.below))
                    .foregroundStyle(.linearGradient(colors: [.gray.opacity(0.35), .gray.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                AreaPlot(marks, x: .value(unnamed, \.id), yStart: .value(unnamed, \.cards), yEnd: .value(unnamed, \.top), series: .value(unnamed, \.risen))
                    .foregroundStyle(Self.color(rising: true).opacity(0.35))
                AreaPlot(marks, x: .value(unnamed, \.id), yStart: .value(unnamed, \.bottom), yEnd: .value(unnamed, \.cards), series: .value(unnamed, \.fallen))
                    .foregroundStyle(Self.color(rising: false).opacity(0.35))
                LinePlot(marks, x: .value(unnamed, \.id), y: .value(unnamed, \.value))
                    .foregroundStyle(.tint).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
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
                    AxisValueLabel(format: priceText.whole)
                }
            }
        }
        .chartXScale(domain: (alone ? first - 1 : first)...last)
        .chartYScale(domain: range)
        .chartOverlay { FingerMark(graph: graph, finger: finger, chart: $0, priceText: priceText) }
        // Only told, never asked: to read it here would draw the graph again.
        .chartXSelection(value: Binding { nil } set: { finger.day = $0 })
        .accessibilityElement()
        .accessibilityLabel("Value over time")
        .accessibilityValue(alone ? Text(verbatim: end)
            : Text("From \(priceText.euro(Double(graph.points[0].value) / 100)) on \(PriceText.day(graph.points[0].day.date)) to \(end) today"))
        .accessibilityChartDescriptor(ValueDescription(graph: graph, priceText: priceText))
    }
}

/// The dot at the value now, or at the day under the finger.
private struct FingerMark: View {
    let graph: ValueGraph
    let finger: Finger
    let chart: ChartProxy
    let priceText: PriceText

    var body: some View {
        GeometryReader { space in
            let point = finger.day.map(graph.point(closestTo:)) ?? graph.points.last!
            if let plot = chart.plotFrame.map({ space[$0] }), let x = chart.position(forX: point.day.number), let y = chart.position(forY: priceText.shown(point.value)) {
                if finger.day != nil {
                    Rectangle().fill(.secondary).frame(width: 1, height: plot.height).position(x: plot.minX + x, y: plot.midY)
                }
                Circle().fill(.tint).frame(width: 9, height: 9).position(x: plot.minX + x, y: plot.minY + y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The graph as VoiceOver reads it aloud and plays it.
private struct ValueDescription: AXChartDescriptorRepresentable {
    let graph: ValueGraph
    let priceText: PriceText

    /// What was made is kept, so that another currency or graph has to be put into it.
    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let new = makeChartDescriptor()
        (descriptor.xAxis, descriptor.yAxis, descriptor.series) = (new.xAxis, new.yAxis, new.series)
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let points = graph.drawn(), values = points.map { priceText.shown($0.value) }
        let first = Double(points[0].day.number), last = Double(points.last!.day.number)
        return AXChartDescriptor(
            title: String(localized: "Value over time"), summary: nil,
            xAxis: AXNumericDataAxisDescriptor(title: String(localized: "Day"), range: first...max(last, first + 1), gridlinePositions: []) {
                PriceText.day(Day(number: Int($0.rounded())).date)
            },
            yAxis: AXNumericDataAxisDescriptor(title: String(localized: "Value"), range: values.min()!...max(values.max()!, values.min()! + 0.01), gridlinePositions: []) {
                priceText.inShownCurrency($0)
            },
            additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: String(localized: "Value"), isContinuous: true,
                                            dataPoints: zip(points, values).map { AXDataPoint(x: Double($0.day.number), y: $1) })])
    }
}
