import SwiftUI

/// Where the lines go, worked out once.
///
/// Its own type rather than maths inside a `Shape`, because three things have to
/// agree about it - the market line, the flat purchase line and the sale marker -
/// and three copies of "which y is this amount" is how they come to disagree.
///
/// The web client's `templates/items/show.php` draws the same picture from the
/// same rules, deliberately: a chart that means one thing on a phone and another
/// in a browser is a difference somebody has to work out for themselves.
struct ValueHistoryScale {
    /// Every amount drawn, whatever line it belongs to.
    let ceiling: Double
    /// The gridline interval, a round number.
    let step: Double
    /// Four steps above zero.
    var top: Double { step * 4 }

    /// Zero at the bottom, not the cheapest quote.
    ///
    /// The old sparkline scaled low-to-high, which makes a 5% drift look like a
    /// collapse - and this chart exists to be read as two heights compared,
    /// which only works from a common floor.
    init(amounts: [Double]) {
        let highest = amounts.max() ?? 0
        ceiling = highest
        guard highest > 0 else { step = 1; return }
        // A round number above the tallest thing drawn, so the top gridline is a
        // figure somebody can hold in their head rather than 1,873.40.
        let magnitude = pow(10, (log10(highest / 4)).rounded(.down))
        var chosen = magnitude
        // 1.25 is in the list because without it a ceiling of 45,000 jumps to a
        // top gridline of 80,000 and draws the whole series in the bottom half.
        for multiplier in [1.0, 1.25, 2.0, 2.5, 5.0, 10.0] {
            chosen = magnitude * multiplier
            if chosen * 4 >= highest { break }
        }
        step = chosen
    }

    /// A view counts down and money reads up.
    func y(_ amount: Double, in rect: CGRect) -> CGFloat {
        guard top > 0 else { return rect.maxY }
        return rect.maxY - CGFloat(amount / top) * rect.height
    }

    /// Time across, evenly spaced when everything was recorded on one day.
    ///
    /// A series squeezed to one x is a dot pretending to be a trend - the same
    /// fallback the web client uses, and for the same reason.
    static func x(at moment: Date, from: Date, to: Date, index: Int, count: Int,
                  in rect: CGRect) -> CGFloat {
        let width = to.timeIntervalSince(from)
        guard width > 0 else {
            guard count > 1 else { return rect.midX }
            return rect.minX + CGFloat(index) / CGFloat(count - 1) * rect.width
        }
        return rect.minX + CGFloat(moment.timeIntervalSince(from) / width) * rect.width
    }
}

/// The value history: what a copy has been quoted at, against what this one cost.
///
/// This was a 34pt sparkline with no axis at all - a shape, with no way to say
/// what any point on it was worth or when it happened, and the figures in a
/// sentence underneath. Reading a trend meant looking at a shape in one place
/// and its scale in another.
struct ValueHistoryChart: View {
    /// The market's observations, oldest first.
    let series: [PricePoint]
    /// What was paid, already checked to be in the same money as the line.
    let paid: Double?
    /// What it sold for, same check, and the day it sold.
    let sold: Double?
    let soldOn: Date?
    /// Formats an amount for the axis - short, no decimals.
    let axisLabel: (Double) -> String

    @Environment(\.palette) private var palette

    private var moments: [Date] { series.compactMap { $0.date } }

    var body: some View {
        // A date on every observation, or there is no timeline to place them on.
        // Without one this falls back to even spacing, which is what the scale
        // does when everything shares a day.
        let dates = series.map { $0.date }
        let known = dates.compactMap { $0 }
        let from = known.min() ?? Date(timeIntervalSince1970: 0)
        let to   = known.max() ?? from
        let scale = ValueHistoryScale(amounts: series.map(\.amount)
                                        + [paid, sold].compactMap { $0 })

        HStack(alignment: .top, spacing: 6) {
            // The money axis, outside the plot rather than drawn over it: a
            // figure sitting on a gridline is a figure somebody has to read
            // around.
            VStack(alignment: .trailing, spacing: 0) {
                ForEach((0...4).reversed(), id: \.self) { rung in
                    Text(axisLabel(scale.step * Double(rung)))
                        .font(.system(size: 9))
                        .foregroundStyle(palette.faint)
                        .frame(maxHeight: .infinity, alignment: rung == 4 ? .top : (rung == 0 ? .bottom : .center))
                }
            }
            .frame(height: 150)
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: 2) {
                GeometryReader { geo in
                    let rect = CGRect(origin: .zero, size: geo.size)

                    ZStack {
                        // Gridlines, dashed and dim: there to be read off, not
                        // to be looked at.
                        ForEach(0...4, id: \.self) { rung in
                            let y = scale.y(scale.step * Double(rung), in: rect)
                            Path { p in
                                p.move(to: CGPoint(x: rect.minX, y: y))
                                p.addLine(to: CGPoint(x: rect.maxX, y: y))
                            }
                            .stroke(palette.line, style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        }

                        if let paid {
                            // What was paid, level across the whole width.
                            //
                            // It was a dashed rule, which reads as a note
                            // scribbled on the market's line rather than the
                            // other half of the comparison. The price never
                            // moved, and a flat line is what that looks like
                            // beside one that did.
                            let y = scale.y(paid, in: rect)
                            Path { p in
                                p.move(to: CGPoint(x: rect.minX, y: y))
                                p.addLine(to: CGPoint(x: rect.maxX, y: y))
                            }
                            .stroke(palette.good, lineWidth: 2)
                        }

                        Path { p in
                            for (index, point) in series.enumerated() {
                                let x = ValueHistoryScale.x(at: point.date ?? from,
                                                            from: from, to: to,
                                                            index: index, count: series.count,
                                                            in: rect)
                                let y = scale.y(point.amount, in: rect)
                                if index == 0 {
                                    p.move(to: CGPoint(x: x, y: y))
                                } else {
                                    p.addLine(to: CGPoint(x: x, y: y))
                                }
                            }
                        }
                        .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

                        // A mark at each observation, so two of them read as two
                        // moments rather than as a line somebody drew.
                        ForEach(Array(series.enumerated()), id: \.offset) { index, point in
                            let x = ValueHistoryScale.x(at: point.date ?? from,
                                                        from: from, to: to,
                                                        index: index, count: series.count,
                                                        in: rect)
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 5, height: 5)
                                .position(x: x, y: scale.y(point.amount, in: rect))
                        }

                        // Where the sale actually happened, against what the
                        // market was saying at the time. Hollow, because it is
                        // one settled fact rather than a series - and dropped to
                        // the axis, so "sold early" is visible and not inferred.
                        if let sold, let soldOn, to > from {
                            let x = ValueHistoryScale.x(at: soldOn, from: from, to: to,
                                                        index: 0, count: series.count, in: rect)
                            Path { p in
                                p.move(to: CGPoint(x: x, y: rect.minY))
                                p.addLine(to: CGPoint(x: x, y: rect.maxY))
                            }
                            .stroke(palette.dim.opacity(0.5),
                                    style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                            Circle()
                                .strokeBorder(palette.good, lineWidth: 2)
                                .background(Circle().fill(palette.base))
                                .frame(width: 9, height: 9)
                                .position(x: x, y: scale.y(sold, in: rect))
                        }
                    }
                }
                .frame(height: 150)

                // The years spanned, and never more than can be read: a decade
                // of observations is not ten legible labels on a phone.
                if to > from {
                    GeometryReader { geo in
                        let rect = CGRect(origin: .zero, size: geo.size)
                        ForEach(ValueHistoryChart.years(from: from, to: to), id: \.self) { year in
                            let at = ValueHistoryChart.startOf(year: year, notBefore: from)
                            Text(String(year))
                                .font(.system(size: 9))
                                .foregroundStyle(palette.faint)
                                .position(x: ValueHistoryScale.x(at: at, from: from, to: to,
                                                                 index: 0, count: 1, in: rect),
                                          y: rect.midY)
                        }
                    }
                    .frame(height: 12)
                }
            }
        }
    }

    /// One label per year, thinned until at most four remain.
    static func years(from: Date, to: Date) -> [Int] {
        let calendar = Calendar(identifier: .gregorian)
        let first = calendar.component(.year, from: from)
        let last  = calendar.component(.year, from: to)
        guard last >= first else { return [] }
        let every = max(1, Int(ceil(Double(last - first + 1) / 4.0)))
        var out = Array(stride(from: first, through: last, by: every))
        // The last year always, so the right-hand end is dated.
        if out.last != last { out.append(last) }
        return out
    }

    /// January of that year, or the start of the series when the series begins
    /// mid-year - a label placed before the first point would sit off the plot.
    static func startOf(year: Int, notBefore: Date) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = 1
        components.day = 1
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: components) ?? notBefore
        return max(start, notBefore)
    }
}

/// The key, under the picture rather than in it.
///
/// Two lines of the same weight in different colours need one; the shapes alone
/// were doing that work before, and a hollow dot meaning "this is the one you
/// paid" is a convention somebody has to be told.
struct ValueHistoryKey: View {
    let showsPaid: Bool
    let showsSold: Bool

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            item(colour: palette.accent, filled: true, label: "Market value")
            if showsPaid { item(colour: palette.good, filled: true, label: "Purchase price") }
            if showsSold { item(colour: palette.good, filled: false, label: "Sold") }
        }
        .font(.system(size: 10))
        .foregroundStyle(palette.faint)
    }

    private func item(colour: Color, filled: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            Group {
                if filled {
                    Circle().fill(colour)
                } else {
                    Circle().strokeBorder(colour, lineWidth: 1.5)
                }
            }
            .frame(width: 7, height: 7)
            Text(label)
        }
    }
}

/// The figures with the dates they belong to, under the chart.
///
/// The same three rows the web client's table shows, in the same order and the
/// same colours - so the key above is the table and there is nothing to remember
/// between looking at the line and looking at the numbers.
struct ValueHistoryRows: View {
    struct Row: Identifiable {
        enum Colour { case good, accent }
        let label: String
        let amount: String
        let when: String
        let colour: Colour
        var id: String { label + amount + when }
    }

    let rows: [Row]

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 2) {
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Circle()
                        .fill(row.colour == .good ? palette.good : palette.accent)
                        .frame(width: 6, height: 6)
                    Text(row.label)
                        .foregroundStyle(palette.dim)
                    Spacer(minLength: 8)
                    Text(row.amount)
                        .foregroundStyle(palette.text)
                    Text(row.when)
                        .foregroundStyle(palette.faint)
                        .frame(minWidth: 74, alignment: .trailing)
                }
            }
        }
        .font(.caption2)
    }
}
