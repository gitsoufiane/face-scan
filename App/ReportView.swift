import FaceCore
import SwiftUI

/// All numbers of one scan session: what they are, how exact they are, and what changed.
struct ReportView: View {
    private enum Part: String, CaseIterable, Identifiable {
        case summary = "Summary", sizes = "Sizes", changes = "Changes"
        var id: Self { self }
    }

    let scan: ScanInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @AppStorage("referencePeople") private var people = ReferencePeople.everyone
    @State private var part = Part.summary
    @State private var report: FaceReport?
    @State private var photo: CGImage?
    @State private var estimates: [MeasurementKind: Estimate] = [:]
    @State private var history: [SessionValues] = []
    @State private var earlierID: UUID?
    @State private var files: [URL] = []
    @State private var message: String?
    @State private var showsGoal = false
    @State private var showsPlan = false

    struct SessionValues: Identifiable {
        let session: ScanSession
        let estimates: [MeasurementKind: Estimate]
        var id: UUID { session.id }
    }

    private var session: ScanSession { store.session(of: scan) }
    private var comparison: PersonFacts.Comparison { store.person.comparison(in: Calendar.current.component(.year, from: session.date)) }
    private func range(_ kind: MeasurementKind) -> ClosedRange<Float>? { comparison == .tooYoung ? nil : kind.range(for: people) }
    private var earlier: SessionValues? { earlierSessions.first { $0.id == earlierID } }
    private var earlierSessions: [SessionValues] { history.filter { $0.session.date < session.date } }
    private var isNewest: Bool { session.id == store.sessions.first?.id }

    var body: some View {
        NavigationStack {
            Group {
                if let report { content(report) } else if let message {
                    ContentUnavailableView("No report", systemImage: "face.dashed", description: Text(message))
                } else {
                    ProgressView("Measuring \(session.scans.count == 1 ? "your scan" : "\(session.scans.count) scans")")
                }
            }
            .navigationTitle("Face report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ShareLink(items: files).disabled(files.isEmpty) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Your plan", systemImage: "sparkles") { showsPlan = true }.disabled(report == nil)
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: GuideTopic.self) { GuideTopicView(topic: $0) }
            .navigationDestination(for: MeasurementKind.self) { kind in
                MeasurementView(kind: kind, session: session, estimate: estimates[kind], history: history, people: $people, isCompared: comparison != .tooYoung)
            }
        }
        .task { await load() }
        .sheet(isPresented: $showsGoal) { GoalView() }
        .sheet(isPresented: $showsPlan) { PlanView(scan: scan) }
    }

    private func content(_ report: FaceReport) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                switch part {
                case .summary: summary(report)
                case .sizes: sizes(report)
                case .changes: changes
                }
            }
            .padding(16)
        }
        // Each part starts at its top.
        .id(part)
        .background(Color(.systemBackground))
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Part of the report", selection: $part) { ForEach(Part.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar)
        }
    }

    @ViewBuilder private func summary(_ report: FaceReport) -> some View {
        if isNewest { nextStep }
        if let photo, report.photoPoints.count == 8 { PhotoFigure(photo: photo, points: report.photoPoints) }
        if let problem = report.landmarkProblem {
            Card { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        findings
        planLink
        accuracy
        Text("These are facts about shape, not a rating and not a medical result. See a doctor if you have pain, or if one side changes quickly.")
            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
    }

    @ViewBuilder private var nextStep: some View {
        if let plan = store.goal {
            if store.goalStart != nil {
                GoalSummary(plan: plan)
                Button("Open my goal", systemImage: plan.goal.symbol) { showsGoal = true }.buttonStyle(.bordered)
            } else {
                Card(title: "Your next step") {
                    fact("exclamationmark.triangle", "Start scans were deleted", "Open My goal to end it and choose a new start.")
                    Button("Open my goal", systemImage: plan.goal.symbol) { showsGoal = true }.buttonStyle(.bordered)
                }
            }
        } else {
            let missing = store.missingScans
            Card(title: "Your next step") {
                if missing > 0 {
                    let text = NextStep.finishSession(missing).text(nil, next: .now)
                    fact("faceid", text.title, text.reason)
                } else {
                    fact("target", "Choose one thing to follow", "One goal shows better what really changes than \(MeasurementKind.allCases.count) sizes at once.")
                    Button("Choose a goal") { showsGoal = true }.buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder private func sizes(_ report: FaceReport) -> some View {
        Card(title: "Compared with adults") {
            if comparison == .tooYoung {
                Text("The comparison is made for adults. It starts at 18 years.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Picker("Compare with", selection: $people) { ForEach(ReferencePeople.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                Text("A gray band holds the middle 95 of 100 adults (18 to 40 years, European ancestry). It is not a goal." + (comparison == .olderThanDatabase ? " Your usual range can be different for your age." : ""))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Rows marked Changeable can shift with weight, sleep, salt, or swelling. Unmarked rows are fixed bone structure for reference only.")
                .font(.footnote).foregroundStyle(.secondary)
            NavigationLink("About this comparison") { StandardView() }.font(.footnote.bold())
        }
        ForEach([MeasurementGroup.eyes, .nose, .mouth]) { group in
            Card(title: group.rawValue) {
                rows(group)
                if group == .mouth { ProfileDrawing(outline: report.outline).frame(height: 280) }
            }
        }
        Card(title: MeasurementGroup.balance.rawValue) {
            HStack {
                Text("Right further out")
                Spacer()
                Text("Left further out")
            }
            .font(.caption).foregroundStyle(.secondary)
            rows(.balance)
            Text("Blue is larger than the scan error. Each small line is 1 mm.").font(.footnote).foregroundStyle(.secondary)
        }
        Card(title: MeasurementGroup.face.rawValue) {
            rows(.face)
            if let proportion = FaceProportion(estimates) { ProportionRows(proportion: proportion) }
        }
    }

    private var sessionTime: String {
        guard let last = session.scans.first?.date, session.scans.count > 1 else { return session.date.formatted(.dateTime.day().month().hour().minute()) }
        return (session.date..<last).formatted(.interval.day().month().hour().minute())
    }

    private var accuracy: some View {
        let count = session.scans.count
        return Card {
            HStack(alignment: .firstTextBaseline) {
                Text(count == 1 ? "From 1 scan" : "Average of \(count) scans").font(.headline)
                Spacer()
                Text(sessionTime).font(.subheadline).foregroundStyle(.secondary)
            }
            if count < TrustCheck.scanCount {
                Text("\(TrustCheck.scanCount) scans within one hour give more exact numbers.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private struct Finding: Identifiable {
        let kind: MeasurementKind
        let title: String
        let text: String
        var id: MeasurementKind { kind }
    }

    /// Facts that scan error does not explain. They describe the face and do not judge it.
    private var sideFindings: [Finding] {
        MeasurementKind.allCases.filter { $0.group == .balance }.compactMap { kind in
            guard let e = estimates[kind], e.isClearlyNotZero else { return nil }
            let side = e.value > 0 ? "left" : "right", size = kind.text(abs(e.value), signed: false)
            return switch kind {
            case .chinShift:
                Finding(kind: kind, title: "Chin \(size) toward your \(side)", text: abs(e.value) + e.margin < 0.004
                        ? "Less than the 4 mm that people clearly noticed in a study." : "In a study, people clearly noticed a shift from 4 mm.")
            case .underEyeBalance: Finding(kind: kind, title: "Under your \(side) eye: \(size) further out", text: "Compared with the other side.")
            default: Finding(kind: kind, title: "\(side.capitalized) \(kind == .jawBalance ? "jaw" : "cheek"): \(size) further out", text: "Compared with the other side.")
            }
        }
    }

    private var sizeFindings: [Finding] {
        MeasurementKind.allCases.compactMap { kind in
            guard let e = estimates[kind], let range = range(kind) else { return nil }
            if e.value - e.margin > range.upperBound { return Finding(kind: kind, title: "\(kind.name): \(kind.text(e.value))", text: "Larger than in most adults.") }
            if e.value + e.margin < range.lowerBound { return Finding(kind: kind, title: "\(kind.name): \(kind.text(e.value))", text: "Smaller than in most adults.") }
            return nil
        }
    }

    private var findings: some View {
        let sides = sideFindings, outside = sizeFindings, compared = estimates.keys.filter { range($0) != nil }.count
        return Card(title: "In short") {
            if sides.isEmpty { fact("equal", "Left and right are equal", "No difference is larger than the scan error.") }
            ForEach(sides) { link("arrow.left.and.right", $0) }
            ForEach(outside) { link("person.2", $0) }
            if outside.isEmpty, compared > 0 {
                Button { part = .sizes } label: {
                    HStack {
                        fact("person.2", "Eyes, nose and mouth: usual sizes", compared == 1 ? "1 size compared with adults." : "All \(compared) compared sizes are in the range of most adults.")
                        chevron
                    }
                }
                .buttonStyle(.plain)
            }
            if earlier != nil {
                let count = realChanges.count
                Button { part = .changes } label: {
                    HStack {
                        fact("clock.arrow.circlepath", count == 0 ? "No clear change" : count == 1 ? "1 size changed" : "\(count) sizes changed",
                             "Since \(earlier?.session.date.formatted(.dateTime.day().month().hour().minute()) ?? "")."
                             + (count > 0 ? " Confirm on another day." : ""))
                        chevron
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var planLink: some View {
        Button { showsPlan = true } label: {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").font(.title3).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your plan & AI").font(.headline)
                        Text("Skin, face and hair steps, on-device AI, and AI brief export.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    chevron
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var chevron: some View { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true) }

    private func link(_ symbol: String, _ finding: Finding) -> some View {
        NavigationLink(value: finding.kind) {
            HStack {
                fact(symbol, finding.title, finding.text)
                chevron
            }
        }
        .buttonStyle(.plain)
    }

    private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var realChanges: [(kind: MeasurementKind, change: Float)] {
        earlier.map { estimates.changes(since: $0.estimates, chosen: store.goal?.kind) } ?? []
    }

    @ViewBuilder private var changes: some View {
        if earlierSessions.isEmpty {
            Card {
                fact("clock.arrow.circlepath", "Nothing to compare yet", history.isEmpty ? "Scan again in 4 to 8 weeks, at the same time of day and in the same light."
                     : "This is your first session. Open the report of a later scan to see what changed.")
            }
        } else {
            let real = realChanges
            Card {
                LabeledContent("Compared with") {
                    Picker("Compared with", selection: $earlierID) {
                        ForEach(earlierSessions) { item in
                            Text(item.session.date, format: .dateTime.day().month().hour().minute()).tag(UUID?.some(item.id))
                        }
                    }
                }
                context
                if real.isEmpty { fact("equal", "No clear change in the face", "All differences are too small to be sure.") }
                ForEach(real, id: \.kind) { item in
                    NavigationLink(value: item.kind) {
                        HStack {
                            Text(item.kind.name)
                            Spacer()
                            Text(item.kind.text(item.change, signed: true)).monospacedDigit().bold()
                            chevron
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if !real.isEmpty {
                    Text("The limit comes from scans of one day. A face can differ more from day to day, so scan again on another day before you trust a change.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// What the person entered about both days. It can explain a change, but it does not prove the cause.
    @ViewBuilder private var context: some View {
        if let now = session.weight, let old = earlier?.session.weight {
            let change = now - old
            fact("scalemass", "Weight \(change.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))) kg",
                 store.person.noticeableWeightChange.map { "At your height, other people notice a change in a face from about \($0.formatted(.number.precision(.fractionLength(0)))) kg." }
                 ?? "From \(old.formatted(.number.precision(.fractionLength(0...1)))) to \(now.formatted(.number.precision(.fractionLength(0...1)))) kg.")
        }
        if let before = earlier?.session, before.hasDetails, session.hasDetails, before.conditions != session.conditions {
            let different = ScanCondition.allCases.filter { before.conditions.contains($0) != session.conditions.contains($0) }
            fact("exclamationmark.circle", "The two days were not the same", "Different: \(different.map(\.rawValue).formatted(.list(type: .and))). This can cause a change.")
        } else if !session.conditions.isEmpty {
            let active = ScanCondition.allCases.filter(session.conditions.contains)
            fact("exclamationmark.circle", "Conditions noted on this day", "Noted: \(active.map(\.rawValue).formatted(.list(type: .and))). This can affect the scan.")
        }
    }

    private func rows(_ group: MeasurementGroup) -> some View {
        let kinds = MeasurementKind.allCases.filter { $0.group == group }
        return VStack(spacing: 0) {
            ForEach(kinds) { kind in
                NavigationLink(value: kind) { row(kind) }.buttonStyle(.plain)
                if kind != kinds.last { Divider() }
            }
        }
    }

    private func row(_ kind: MeasurementKind) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(kind.name)
                if kind.mutability == .softTissue {
                    Text(kind.mutability.shortLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.12), in: .capsule)
                }
                Spacer(minLength: 8)
                if let estimate = estimates[kind] {
                    Text(kind.text(estimate.value)).font(.body.monospacedDigit().bold())
                    Text("± \(kind.text(estimate.margin, signed: false))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                } else { Text("Not measured").foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            if let estimate = estimates[kind], let range = range(kind) { RangeBar(kind: kind, estimate: estimate, range: range) }
            if kind.group == .balance, let estimate = estimates[kind] { BalanceBar(kind: kind, estimate: estimate, limit: BalanceBar.limit(estimates)) }
        }
        .padding(.vertical, 11)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the meaning and the history")
    }

    private func load() async {
        guard report == nil else { return }
        do {
            guard let main = try await store.report(for: scan) else {
                message = "The nose, lips and chin were not found in this scan. Scan again with the full face in view."
                return
            }
            estimates = try await store.estimates(for: session)
            if let index = main.photoIndex { photo = try await store.photo(index, of: scan) }
            report = main
            var found: [SessionValues] = []
            for other in store.sessions where other.id != session.id && other.scans[0].isMeasured(like: scan) {
                let values = try await store.estimates(for: other)
                if !values.isEmpty { found.append(SessionValues(session: other, estimates: values)) }
            }
            history = found
            earlierID = earlierSessions.first?.id
            files = try export(main)
        } catch {
            if report == nil { message = error.localizedDescription } else { store.errorMessage = error.localizedDescription }
        }
    }

    /// A PDF to read or show to somebody, and a table for a spreadsheet. The photo is left out on purpose.
    private func export(_ report: FaceReport) throws -> [URL] {
        let day = AIBrief.localDay(session.date)
        var files: [URL] = []
        if let pdf = ReportPage(date: session.date, scanCount: session.scans.count, outline: report.outline, estimates: estimates).pdf() {
            files.append(try store.exportFile("face-report-\(day).pdf", pdf))
        }
        var table = "date,scans,measurement,unit,value,margin\n"
        for item in ([SessionValues(session: session, estimates: estimates)] + history).sorted(by: { $0.session.date < $1.session.date }) {
            if let weight = item.session.weight {
                table += "\(item.session.date.formatted(.iso8601)),\(item.session.scans.count),Weight,kg," + String(format: "%.1f,\n", locale: Locale(identifier: "en_US_POSIX"), weight)
            }
            for kind in MeasurementKind.allCases {
                guard let e = item.estimates[kind] else { continue }
                table += "\(item.session.date.formatted(.iso8601)),\(e.count),\(kind.name.replacing(",", with: "")),\(kind.isAngle ? "degrees" : "mm"),"
                    + String(format: "%.2f,%.2f\n", locale: Locale(identifier: "en_US_POSIX"), kind.display(e.value), kind.display(e.margin))
            }
        }
        files.append(try store.exportFile("face-measurements-\(day).csv", Data(table.utf8)))
        return files
    }
}

/// Who the adults in the comparison are, and what the comparison cannot tell.
struct StandardView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card(title: "Who they are") {
                    Text("About 1,850 adults from 18 to 40 years: about 650 men and 1,200 women, measured on professional 3D photos in the United States. Women and men count equally in \"Everyone\".")
                    Text("The database recruited people of European ancestry. Usual sizes can differ for other origins and ages.")
                }
                Card(title: "What is compared") {
                    Text("Eyes, nose width, nose depth and mouth. The app measures these between the same points as the database.")
                    Text("Face height, nose length and face width are not compared. The database measures them from points on the bone, which the camera cannot see.")
                }
                Card(title: "How to read it") {
                    Text("With 7 sizes, it is common to have one outside the band. This is not a problem by itself.")
                    Text("The database sets its points by hand, and the app finds them automatically. This can add a difference of some millimetres.")
                }
                Card(title: "Fixed vs. changeable") {
                    Text("Most facial measurements are fixed bone structure in adults. Daily habits cannot change eye spacing, nose length, or jaw bone.")
                    Text("Only soft-tissue widths (cheeks and jaw level) and side balance can realistically shift with healthy weight, sleep, salt intake, or swelling. Lower-face fullness relative to cheeks tracks healthy BMI across studies (Coetzee, 2010).")
                    Text("Profile angle and lip position also show published orthodontic reference averages for young European-American adults. These are clinical reference averages, not universal beauty targets — fuller lips and varied profiles are completely normal across ancestries.")
                }
                Card(title: "Sources") {
                    Link("3D Facial Norms, FaceBase", destination: URL(string: "https://www.facebase.org/resources/human/facial_norms/")!)
                    Link("The study behind it (Weinberg, 2016)", destination: URL(string: "https://doi.org/10.1597/15-199")!)
                    Link("Chin shift that people notice (Dong, 2020)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/32304663/")!)
                    Link("Facial fullness & BMI (Coetzee, 2010)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/20301846/")!)
                    Link("Soft-tissue profile reference (Legan & Burstone, 1980)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/6932485/")!)
                    Link("Esthetic lip line reference (Ricketts, 1968)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/5238879/")!)
                    Link("Facial ratios & averageness (Pallett, 2010)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/19896961/")!)
                }
            }
            .padding(16)
        }
        .navigationTitle("The comparison")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One printed page.
private struct ReportPage: View {
    static let size = CGSize(width: 595, height: 842)
    let date: Date
    let scanCount: Int
    let outline: FaceOutline
    let estimates: [MeasurementKind: Estimate]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Face report").font(.system(size: 22, weight: .bold))
            Text("\(date.formatted(date: .long, time: .shortened)), \(scanCount == 1 ? "1 scan" : "average of \(scanCount) scans"), iPhone Face ID depth camera").font(.system(size: 10))
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(MeasurementGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.rawValue).font(.system(size: 11, weight: .bold))
                            ForEach(MeasurementKind.allCases.filter { $0.group == group && estimates[$0] != nil }) { kind in
                                HStack {
                                    Text(kind.name)
                                    Spacer()
                                    if let e = estimates[kind] { Text("\(kind.text(e.value))  ± \(kind.text(e.margin, signed: false))").monospacedDigit() }
                                }
                                .font(.system(size: 9.5))
                                Rectangle().fill(.black.opacity(0.12)).frame(height: 0.5)
                            }
                        }
                    }
                }
                .frame(width: 270)
                ProfileDrawing(outline: outline, ink: .black, accent: .blue).frame(width: 235, height: 300)
            }
            Spacer(minLength: 0)
            Text("± is the 95% margin from repeated scans of one face on one day. "
                 + (CardCheck.saved.map { "Camera scale check: \($0.summary) " } ?? "It does not include a constant error of the camera, which was not checked with a card. ")
                 + "Left and right are the person's own sides. This is not a medical result.")
                .font(.system(size: 8.5))
        }
        .foregroundStyle(.black)
        .padding(36)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    @MainActor func pdf() -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ImageRenderer(content: self).render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
