import Charts
import FaceCore
import SwiftUI

/// One number: what it is, what it means, how it compares, and how it changed.
struct MeasurementView: View {
    let kind: MeasurementKind
    let session: ScanSession
    let estimate: Estimate?
    let history: [ReportView.SessionValues]
    @Binding var people: ReferencePeople
    /// False for a person under 18, because the database values here are from adults.
    let isCompared: Bool

    @Environment(ScanStore.self) private var store

    private struct Entry: Identifiable {
        let id: UUID
        let date: Date
        let estimate: Estimate
        let isCurrent: Bool
    }

    private var entries: [Entry] {
        var all = history.compactMap { item in item.estimates[kind].map { Entry(id: item.id, date: item.session.date, estimate: $0, isCurrent: false) } }
        if let estimate { all.append(Entry(id: session.id, date: session.date, estimate: estimate, isCurrent: true)) }
        return all.sorted { $0.date < $1.date }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card {
                    if let estimate {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(kind.text(estimate.value)).font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                            Text("± \(kind.text(estimate.margin, signed: false))").font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text(estimate.count == 1 ? "From 1 scan" : "Average of \(estimate.count) scans").font(.subheadline).foregroundStyle(.secondary)
                        Label(
                            kind.mutability.rawValue,
                            systemImage: kind.mutability == .softTissue ? "arrow.triangle.2.circlepath" : "lock.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(kind.mutability == .softTissue ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            kind.mutability == .softTissue ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemFill),
                            in: .capsule
                        )
                    } else {
                        Text("Not measured in this session").font(.headline)
                    }
                }
                if isCompared, let estimate, let range = kind.range(for: people), let share = kind.share(below: estimate.value, among: people) {
                    Card(title: "Compared with adults") {
                        RangeBar(kind: kind, estimate: estimate, range: range, showsNumbers: true)
                        Text(Self.sentence(share, people))
                        Picker("Compare with", selection: $people) { ForEach(ReferencePeople.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented)
                        NavigationLink("About this comparison") { StandardView() }.font(.footnote.bold())
                    }
                } else if isCompared, let estimate, let ref = kind.clinicalReference {
                    Card(title: ref.title) {
                        RangeBar(kind: kind, estimate: estimate, range: ref.range, showsNumbers: true)
                        Text(ref.note).font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            if let url = URL(string: ref.sourceURL) {
                                Link(ref.sourceName, destination: url).font(.footnote.bold())
                            }
                            Spacer()
                            NavigationLink("About comparisons") { StandardView() }.font(.footnote.bold())
                        }
                    }
                }
                Card(title: "What it means") {
                    Text(kind.meaning)
                    Text(kind.definition).font(.footnote).foregroundStyle(.secondary)
                    if kind == .chinShift, let url = URL(string: "https://pubmed.ncbi.nlm.nih.gov/32304663/") { Link("Open the study", destination: url).font(.footnote.bold()) }
                    if kind == .leftEyeWidth || kind == .rightEyeWidth, let url = URL(string: "https://doi.org/10.1136/bjo.83.3.347") { Link("Open the study", destination: url).font(.footnote.bold()) }
                }
                Card(title: "History") { chart }
                Card {
                    DisclosureGroup("How exact is it") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Two single scans of the same face usually differ by about \(kind.text(kind.scanError * 1.4, signed: false)). This was measured with 13 scans of one person in four hours. The difference between days was not measured yet and can be larger.")
                            Text("A constant error of the camera is not part of this number. " + (CardCheck.saved.map { $0.summary + " " + $0.meaning } ?? "Check it with a bank card: open This iPhone on the first screen.") + " Studies of other iPhone apps do not agree. With an iPhone X, the average difference was about 0.5 mm. With an iPhone 14 Pro, most sizes could differ by more than 3 mm.")
                            if let url = URL(string: "https://pubmed.ncbi.nlm.nih.gov/38390355/") { Link("Study with iPhone 14 Pro", destination: url).bold() }
                            if let url = URL(string: "https://doi.org/10.1097/prs.0000000000007387") { Link("Study with iPhone X", destination: url).bold() }
                        }
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                    .font(.headline)
                }
            }
            .padding(16)
        }
        .navigationTitle(kind.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Rounded to 5, because the comparison itself is not more exact.
    static func sentence(_ share: Float, _ people: ReferencePeople) -> String {
        let group = switch people {
        case .everyone: "adults"
        case .women: "women"
        case .men: "men"
        }
        let count = Int((share * 20).rounded()) * 5
        return switch count {
        case ..<5: "Fewer than 5 of 100 \(group) have a smaller value."
        case 96...: "More than 95 of 100 \(group) have a smaller value."
        default: "About \(count) of 100 \(group) have a smaller value."
        }
    }

    @ViewBuilder private var chart: some View {
        let entries = entries
        if entries.count > 1, let first = entries.first, let last = entries.last {
            let lows = entries.map { kind.display($0.estimate.value - $0.estimate.margin) }, highs = entries.map { kind.display($0.estimate.value + $0.estimate.margin) }
            let low = lows.min() ?? 0, high = highs.max() ?? 1, space = max((high - low) * 0.15, 0.3)
            // Equal steps keep sessions of one day apart. The date stands below each point.
            Chart(Array(entries.enumerated()), id: \.element.id) { i, entry in
                let value = kind.display(entry.estimate.value), margin = kind.display(entry.estimate.margin)
                LineMark(x: .value("Session", i), y: .value(kind.name, value)).foregroundStyle(Color(.systemGray2)).lineStyle(StrokeStyle(lineWidth: 2))
                    .accessibilityHidden(true)
                RuleMark(x: .value("Session", i), yStart: .value("Low", value - margin), yEnd: .value("High", value + margin))
                    .foregroundStyle(Color.accentColor.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round)).accessibilityHidden(true)
                PointMark(x: .value("Session", i), y: .value(kind.name, value)).symbolSize(entry.isCurrent ? 130 : 70).foregroundStyle(Color.accentColor)
                    .accessibilityLabel(entry.date.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityValue(kind.text(entry.estimate.value))
            }
            .chartYScale(domain: (low - space)...(high + space))
            .chartXScale(domain: -0.4...(Double(entries.count) - 0.6))
            .chartXAxis {
                AxisMarks(values: ticks(entries.count)) { mark in
                    AxisValueLabel(anchor: .top) {
                        if let i = mark.as(Int.self), entries.indices.contains(i) {
                            VStack(spacing: 0) {
                                Text(entries[i].date, format: .dateTime.day().month(.abbreviated))
                                Text(entries[i].date, format: .dateTime.hour().minute())
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine().foregroundStyle(Color(.systemGray5))
                    AxisValueLabel { if let v = mark.as(Double.self) { Text("\(v.formatted(.number.precision(.fractionLength(0...1))))\(kind.isAngle ? "°" : " mm")") } }
                }
            }
            .frame(height: 200)
            let change = last.estimate.value - first.estimate.value, isGoal = store.goal?.kind == kind,
                limit = isGoal ? last.estimate.smallestRealChange(from: first.estimate) : last.estimate.smallestListedChange(from: first.estimate)
            Text("From the first to the last session: \(kind.text(change, signed: true)). "
                 + (abs(change) > limit ? "This is a clear change." : "This is too small to be sure.")
                 + " The limit is \(kind.text(limit, signed: false)). It comes from scans of one day, and a face can differ more from day to day.")
        } else {
            Text("The graph starts with your second session. Scan again in some weeks, in the same light and at the same time of day.").foregroundStyle(.secondary)
        }
    }

    /// At most four labels, always with the first and the last session.
    private func ticks(_ count: Int) -> [Int] {
        guard count > 4 else { return Array(0..<count) }
        return (0..<4).map { $0 * (count - 1) / 3 }
    }
}
