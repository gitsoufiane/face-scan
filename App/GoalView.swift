import Charts
import FaceCore
import SwiftUI

/// One goal: choose it, try one thing, and see if something really changed.
struct GoalView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store

    var body: some View {
        NavigationStack {
            Group {
                if let plan = store.goal { GoalProgressView(plan: plan) } else if let session = store.sessions.first {
                    GoalChoiceView(session: session)
                } else { ContentUnavailableView("Scan first", systemImage: "faceid", description: Text("A goal starts from a scan.")) }
            }
            .navigationTitle("My goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .navigationDestination(for: FaceGoal.self) { goal in
                if let session = store.sessions.first { GoalSetupView(goal: goal, session: session) }
            }
        }
    }
}

private struct GoalChoiceView: View {
    let session: ScanSession

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card(title: "What do you want to follow?") {
                    ForEach(FaceGoal.allCases) { goal in
                        NavigationLink(value: goal) {
                            HStack(spacing: 14) {
                                Image(systemName: goal.symbol).font(.title3).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(goal.title).font(.headline)
                                    Text(goal.short).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if goal != FaceGoal.allCases.last { Divider() }
                    }
                }
                Text("One goal at a time shows best what helps. You decide what matters to you. The app does not tell you what to change.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                WorryNote()
            }
            .padding(16)
        }
    }
}

private struct WorryNote: View {
    var body: some View {
        Text("If you think about a feature for a long time every day, or it stops you from meeting people, put the app away and talk to a doctor. This is a known condition, and treatment helps.")
            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }
}

private struct AdviceRow: View {
    let item: Advice

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.text).fixedSize(horizontal: false, vertical: true)
            Label(item.evidence.rawValue, systemImage: item.evidence.symbol).font(.footnote.bold())
                .foregroundStyle(item.evidence == .unproven ? Color.orange : Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct GoalSetupView: View {
    let goal: FaceGoal
    let session: ScanSession
    @Environment(ScanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var estimates: [MeasurementKind: Estimate]?
    @State private var kind: MeasurementKind?
    @State private var action: String?
    @State private var message: String?
    @State private var showsPerson = false
    @State private var scanToDescribe: ScanInfo?

    /// Scans in which the chosen size was found.
    private var scanCount: Int { kind.flatMap { estimates?[$0]?.count } ?? session.scans.count }
    private var year: Int { Calendar.current.component(.year, from: .now) }
    private var range: PersonFacts.WeightRange? { store.weightRange }
    private var needsFacts: Bool { goal == .slimmer && store.person.comparison(in: year) != .tooYoung && range == nil }
    /// Sizes that can show a result. A side difference that is not clear at the start cannot become clearly smaller.
    private var kinds: [MeasurementKind] {
        goal.kinds.filter { kind in estimates?[kind].map { goal != .evenSides || $0.isClearlyNotZero } ?? false }
    }

    private var obstacle: String? {
        if goal == .slimmer, store.person.comparison(in: year) == .tooYoung { return "This goal starts at 18 years. A younger face still grows, so its width changes by itself." }
        if needsFacts { return "This goal is only for adults who are not underweight. Enter your year of birth, height and weight first, so that the app can check it." }
        if goal == .slimmer, range == .low { return "Your weight is below the usual range for your height. A slimmer face is not a good goal now. Please talk to a doctor about your weight." }
        if goal.kinds.isEmpty { return session.scans[0].hasPhotos ? nil : "The newest scan has no photos. This goal needs them." }
        guard estimates != nil, kinds.isEmpty else { return nil }
        return goal == .evenSides ? "Your left and right side are already equal, within the scan error. There is nothing to follow." : "The face width was not found in the newest scan. Scan again with the full face in view."
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let message { Card { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } } else if let obstacle {
                    Card {
                        Label(obstacle, systemImage: "info.circle")
                        if needsFacts {
                            if store.person.birthYear == nil || store.person.height == nil { Button("Enter year of birth and height") { showsPerson = true }.buttonStyle(.bordered) }
                            if !store.scans.contains(where: { $0.weight != nil }) { Button("Enter weight") { scanToDescribe = store.scans.first }.buttonStyle(.bordered) }
                        }
                    }
                } else if estimates == nil { ProgressView().padding(40) } else { setup }
            }
            .padding(16)
        }
        .navigationTitle(goal.title)
        .sheet(isPresented: $showsPerson) { PersonView() }
        .sheet(item: $scanToDescribe) { ScanDetailsView(scan: $0) }
        .safeAreaInset(edge: .bottom) {
            if message == nil, obstacle == nil, estimates != nil {
                Button { start() } label: { Text("Start").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }
                    .buttonStyle(.borderedProminent).padding().background(.bar)
            }
        }
        .task {
            guard estimates == nil else { return }
            do {
                estimates = try await store.estimates(for: session)
                // Not the largest side difference: an extreme value is partly chance, so it looks smaller in the next session even when the face stays the same.
                kind = kinds.first
            } catch { message = error.localizedDescription }
        }
    }

    @ViewBuilder private var setup: some View {
        Card(title: "Your start") {
            Text(session.date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute()).font(.subheadline).foregroundStyle(.secondary)
            if goal.kinds.isEmpty { Text("The photos of this scan.") }
            ForEach(kinds) { item in
                Button { kind = item } label: {
                    HStack {
                        Image(systemName: item == kind ? "checkmark.circle.fill" : "circle").foregroundStyle(item == kind ? Color.accentColor : .secondary).accessibilityHidden(true)
                        Text(item.name)
                        Spacer()
                        if let e = estimates?[item] {
                            Text(item.text(e.value)).bold().monospacedDigit()
                            Text("± \(item.text(e.margin, signed: false))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == kind ? .isSelected : [])
            }
            if kinds.count > 1 { Text("Choose the size that decides the result.").font(.footnote).foregroundStyle(.secondary) }
            if scanCount < TrustCheck.scanCount {
                Text("This start has \(scanCount == 1 ? "1 good scan" : "\(scanCount) good scans"). With \(TrustCheck.scanCount), the app can see a smaller change. \(Date.now.timeIntervalSince(session.date) < ScanSession.length ? "Make the others now, before you start." : "For a better start, make \(TrustCheck.scanCount) new scans first.")")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        Card(title: "Try one thing") {
            ForEach(goal.actions(range)) { item in choice(item.text, item) }
            choice(nil, Advice(text: "Nothing special, only follow it", evidence: .practical))
            if goal == .slimmer { Text(weightNote + " The usual range is a body mass index from 18.5 to 25. For people with an Asian, Middle Eastern, Black African or African-Caribbean background, the upper limit is lower: 23.").font(.footnote).foregroundStyle(.secondary) }
        }
        Card(title: "Good to know") { ForEach(goal.facts) { AdviceRow(item: $0) } }
        if let doctor = goal.topic.content.doctor { Card(title: "When to get help") { Text(doctor) } }
        Card(title: "Sources") {
            ForEach(goal.sources, id: \.url) { source in if let url = URL(string: source.url) { Link(source.name, destination: url).foregroundStyle(.tint) } }
        }
        WorryNote()
    }

    private var weightNote: String {
        switch range {
        case .high: "Your weight is above the usual range for your height, so slow weight loss is one of the choices."
        case .healthy, .low, nil: "Your weight is in the usual range for your height, so the app does not suggest weight loss."
        }
    }

    private func choice(_ value: String?, _ item: Advice) -> some View {
        Button { action = value } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: action == value ? "checkmark.circle.fill" : "circle").foregroundStyle(action == value ? Color.accentColor : .secondary).accessibilityHidden(true)
                if value == nil { Text(item.text).frame(maxWidth: .infinity, alignment: .leading) } else { AdviceRow(item: item) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(action == value ? .isSelected : [])
    }

    private func start() {
        store.setGoal(GoalPlan(goal: goal, kind: kind, start: session.date, startScans: session.scans.map(\.id), action: action))
        // The first page then shows the running goal.
        if store.goal != nil { dismiss() }
    }
}

private struct GoalProgressView: View {
    let plan: GoalPlan
    @Environment(ScanStore.self) private var store
    @State private var asksToEnd = false
    @State private var isReminderBlocked = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if store.goalStart == nil {
                    Card { Label("The scans from the start were deleted. End this goal and choose a new start.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                } else {
                    GoalSummary(plan: plan)
                    reminder
                    if let action = plan.action { Card(title: "You try") { Text(action) } }
                    if let start = store.goalStart { conditions(start) }
                }
                Button("End this goal", role: .destructive) { asksToEnd = true }.padding(.top, 8)
                WorryNote()
            }
            .padding(16)
        }
        .confirmationDialog("End this goal?", isPresented: $asksToEnd, titleVisibility: .visible) {
            Button("End goal", role: .destructive) { store.setGoal(nil) }
        } message: { Text("Your scans stay. Only the goal and its reminder are removed.") }
    }

    private var reminder: some View {
        Card {
            Toggle(isOn: .init(get: { plan.hasReminder }, set: { new in Task { await setReminder(new) } })) {
                if let date = store.nextGoalScan, date > .now { Text("Remind me on \(date, format: .dateTime.day().month(.wide))") } else { Text("Remind me of the next scan") }
            }
            if isReminderBlocked { Text("Messages are off for this app. Switch them on in the Settings app, under Notifications.").font(.footnote).foregroundStyle(.orange) }
        }
    }

    private func conditions(_ start: ScanSession) -> some View {
        Card(title: "Make it comparable") {
            Text("Scan at about \(start.date.formatted(date: .omitted, time: .shortened)), like at the start. Use the same place and light.")
            if !start.conditions.isEmpty { Text("At the start: \(ScanCondition.allCases.filter(start.conditions.contains).map(\.rawValue).formatted(.list(type: .and))).") }
            if let last = store.goalSessions.last, last.hasDetails, start.hasDetails, last.conditions != start.conditions {
                Label("The last session was not like the start. This can cause a change.", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
            if plan.goal == .slimmer, start.weight == nil { Text("Enter your weight in the details of each scan. It helps to explain a change.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func setReminder(_ isOn: Bool) async {
        var changed = plan
        do {
            changed.hasReminder = isOn ? try await GoalReminder.isAllowed() : false
            isReminderBlocked = isOn && !changed.hasReminder
            // The goal can end while iOS asks for permission.
            if store.goal != nil { store.setGoal(changed) }
        } catch { store.errorMessage = "The reminder could not be set: \(error.localizedDescription)" }
    }
}

/// The result of a goal and the one thing to do next. The goal page and the report show the same.
struct GoalSummary: View {
    private struct Input: Equatable {
        let kind: MeasurementKind?, sessions: [ScanSession]
    }
    private struct Point: Identifiable {
        let session: ScanSession
        let estimate: Estimate
        var id: UUID { session.id }
    }
    private struct Pair: Identifiable {
        let newer: ScanInfo, older: ScanInfo
        var id: UUID { newer.id }
    }

    let plan: GoalPlan
    @Environment(ScanStore.self) private var store
    @State private var points: [Point] = []
    @State private var isLoaded = false
    @State private var message: String?
    @State private var pair: Pair?

    var body: some View {
        VStack(spacing: 16) {
            result
            if let step { nextStep(step) }
        }
        .fullScreenCover(item: $pair) { CompareView(newer: $0.newer, older: $0.older, startsWithPhoto: plan.kind == nil) }
        .task(id: Input(kind: plan.kind, sessions: [store.goalStart].compactMap { $0 } + store.goalSessions)) { await load() }
    }

    private var outcome: GoalResult? {
        guard isLoaded, let kind = plan.kind, let start = points.first else { return nil }
        return GoalResult(kind, start: start.estimate, later: points.dropFirst().map(\.estimate))
    }

    /// Nil while a measured goal has no result.
    private var step: NextStep? {
        guard plan.kind == nil || outcome != nil, let next = store.nextGoalScan else { return nil }
        return NextStep(plan, result: outcome, lastFollowUp: store.goalSessions.last?.date, missingScans: store.goalMissingScans, weight: store.weightRange, next: next)
    }

    private func nextStep(_ step: NextStep) -> some View {
        let text = step.text(plan, next: store.nextGoalScan ?? .now)
        return Card(title: "Your next step") {
            VStack(alignment: .leading, spacing: 4) {
                Text(text.title).font(.headline)
                Text(text.reason).font(.subheadline).foregroundStyle(.secondary)
                Label(text.evidence.rawValue, systemImage: text.evidence.symbol).font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if let outcome, step != .seeDoctor {
                Divider()
                if let count = points.last?.estimate.count { check("Good scans in the last session", "\(count) of \(TrustCheck.scanCount)", count >= TrustCheck.scanCount) }
                if let last = store.goalSessions.last { check("Same time of day as the start", plan.isSameTime(last.date) ? "Yes" : "No", plan.isSameTime(last.date)) }
                switch outcome {
                case .once: check("Change seen on 2 days", "Not yet", false)
                case .confirmed: check("Change seen on 2 days", "Yes", true)
                case .waiting, .same: EmptyView()
                }
            }
        }
    }

    private func check(_ name: String, _ value: String, _ isGood: Bool) -> some View {
        LabeledContent(name) { Text(value).bold().monospacedDigit().foregroundStyle(isGood ? .green : .orange) }.font(.subheadline)
    }

    @ViewBuilder private var result: some View {
        Card(title: plan.goal.title) {
            if let message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } else if let kind = plan.kind {
                if let outcome, let start = points.first { measured(kind, start, outcome) } else if isLoaded { Text("This size was not found in the start scans.") } else { ProgressView() }
            } else if store.goalSessions.isEmpty {
                state("hourglass", "Started", "Your next scan is compared with the start, side by side.")
            } else {
                state("eye", "Compare by eye", "The app gives no verdict, because skin colors differ too much between scans, even on one day.")
            }
            if let start = (plan.kind == nil ? store.goalStart?.scans.first(where: \.hasPhotos) : nil) ?? store.goalStart?.scans.first,
               let last = (plan.kind == nil ? store.goalSessions.last?.scans.first(where: \.hasPhotos) : nil) ?? store.goalSessions.last?.scans.first {
                Button("Compare start and now", systemImage: "square.split.2x1") { pair = Pair(newer: last, older: start) }.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder private func measured(_ kind: MeasurementKind, _ start: Point, _ outcome: GoalResult) -> some View {
        let balance = kind.group == .balance
        switch outcome {
        case .waiting:
            state("hourglass", "Started", "\(kind.name): \(kind.text(start.estimate.value)). The app can see a change from about \(kind.text(start.estimate.smallestRealChange(from: start.estimate), signed: false)).")
        case .same: state("equal", "No clear change", "The difference is not larger than the scan error.")
        case .once(let change):
            state("questionmark.circle", "Maybe: \(size(change, balance))", "Seen in one session only, so it can be chance.")
        case .confirmed(let change):
            state("checkmark.seal.fill", size(change, balance), "Two sessions agree, so this is probably a real change of the shape. It does not prove the cause.")
        }
        if points.count > 1 { chart(kind, start) }
        if let old = start.session.weight, let now = points.last?.session.weight, points.count > 1 {
            LabeledContent("Weight", value: "\((now - old).formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))) kg")
        }
    }

    private func size(_ change: Float, _ isBalance: Bool) -> String {
        let text = String(format: "%.1f mm", abs(change) * 1000)
        return isBalance ? "sides \(text) \(change < 0 ? "more" : "less") equal" : "\(text) \(change < 0 ? "narrower" : "wider")"
    }

    private func state(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.prefix(1).uppercased() + title.dropFirst()).font(.title3.bold())
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Points outside the gray band differ from the start by more than the scan error.
    private func chart(_ kind: MeasurementKind, _ start: Point) -> some View {
        func shown(_ v: Float) -> Double { kind.display(kind.group == .balance ? abs(v) : v) }
        let base = shown(start.estimate.value)
        let limit = kind.display(points.dropFirst().map { $0.estimate.smallestRealChange(from: start.estimate) }.max() ?? 0)
        let values = points.map { shown($0.estimate.value) } + [base - limit, base + limit]
        let low = values.min() ?? 0, high = values.max() ?? 1, space = max((high - low) * 0.15, 0.3)
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                RectangleMark(yStart: .value("Low", base - limit), yEnd: .value("High", base + limit)).foregroundStyle(Color(.systemGray4).opacity(0.5)).accessibilityHidden(true)
                ForEach(points) { point in
                    LineMark(x: .value("Date", point.session.date), y: .value(kind.name, shown(point.estimate.value))).foregroundStyle(Color(.systemGray2)).lineStyle(StrokeStyle(lineWidth: 2)).accessibilityHidden(true)
                    PointMark(x: .value("Date", point.session.date), y: .value(kind.name, shown(point.estimate.value))).symbolSize(90).foregroundStyle(Color.accentColor)
                        .annotation(position: .top) { if point.id == points.first?.id || point.id == points.last?.id { Text(kind.text(kind.group == .balance ? abs(point.estimate.value) : point.estimate.value, signed: false)).font(.caption.monospacedDigit()) } }
                        .accessibilityLabel(point.session.date.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue(kind.text(point.estimate.value))
                }
            }
            .chartYScale(domain: (low - space)...(high + space * 2))
            .chartXScale(range: .plotDimension(padding: 28))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine().foregroundStyle(Color(.systemGray5))
                    AxisValueLabel { if let v = mark.as(Double.self) { Text("\(v.formatted(.number.precision(.fractionLength(0...1)))) mm") } }
                }
            }
            .frame(height: 190)
            Text("Gray band: too close to the start to be sure. Its size comes from scans of one day. A face can differ a little more from day to day.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        isLoaded = false
        message = nil
        guard let kind = plan.kind, let start = store.goalStart else { return }
        do {
            var found: [Point] = []
            for session in [start] + store.goalSessions {
                if let e = try await store.estimates(for: session)[kind] { found.append(Point(session: session, estimate: e)) } else if session == start { break }
            }
            // A newer list of sessions can be on its way already.
            guard !Task.isCancelled else { return }
            points = found
            isLoaded = true
        } catch { message = error.localizedDescription }
    }
}
