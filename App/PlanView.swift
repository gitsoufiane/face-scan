import FaceCore
import SwiftUI
import UIKit

/// Minimal, easy-to-follow personal plan (Skin, Face, Hair, Skip) with private on-device AI and 1-tap AI export.
struct PlanView: View {
    let scan: ScanInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @AppStorage("referencePeople") private var people = ReferencePeople.everyone
    @AppStorage("planFocuses") private var savedFocuses = ""
    @AppStorage("careHabits") private var savedHabits = ""

    @State private var area = PlanArea.skin
    @State private var showsHabits = false
    @State private var estimates: [MeasurementKind: Estimate] = [:]
    @State private var earlierSession: ScanSession?
    @State private var earlierEstimates: [MeasurementKind: Estimate]?
    @State private var glassesFit: GlassesFit?
    @State private var hairBase: HairBase?
    @State private var scanLight: ScanLight?
    @State private var earlierLight: ScanLight?
    @State private var isLoaded = false
    @State private var loadError: String?

    @State private var aiSummary: CoachSummary?
    @State private var isGeneratingAI = false
    @State private var summaryError: String?
    @State private var summaryTask: Task<Void, Never>?
    @State private var question = ""
    @State private var answer: String?
    @State private var isAsking = false
    @State private var askError: String?
    @State private var askTask: Task<Void, Never>?

    @State private var copiedFeedback = false
    @State private var showsBriefPreview = false
    @State private var exportFiles: [URL] = []
    @State private var hairTryChoice: HairLaunch?

    private struct HairLaunch: Identifiable {
        let id = UUID()
        let style: HairStyle?
        let beard: BeardStyle?
    }

    private var currentScan: ScanInfo { store.scans.first { $0.id == scan.id } ?? scan }
    private var session: ScanSession { store.session(of: currentScan) }
    private var year: Int { Calendar.current.component(.year, from: session.date) }

    private var focuses: Set<PlanFocus> {
        Set(savedFocuses.split(separator: ",").compactMap { PlanFocus(rawValue: String($0)) })
    }

    private var habits: Set<CareHabit> { CareHabit.decode(savedHabits) }

    private func toggleHabit(_ habit: CareHabit) {
        var next = habits
        if next.contains(habit) { next.remove(habit) } else { next.insert(habit) }
        savedHabits = CareHabit.encode(next)
    }

    private var healthScore: HealthScore {
        let hasConsistentLightOrFollowUp: Bool = {
            if let earlierSession {
                let comp = ScanLight.compare(
                    newer: scanLight ?? currentScan.light,
                    older: earlierLight ?? earlierSession.scans.first?.light,
                    newerDate: session.date,
                    olderDate: earlierSession.date
                )
                return comp.match == .good
            }
            if let advice = ScanLight.evaluate(scanLight ?? currentScan.light) {
                return advice.isGood
            }
            return false
        }()
        return HealthScore(
            habits: habits,
            hasCardCheck: CardCheck.saved != nil,
            scansInSession: session.scans.count,
            hasConsistentLightOrFollowUp: hasConsistentLightOrFollowUp,
            hasPhotos: currentScan.hasPhotos
        )
    }

    private func toggle(_ focus: PlanFocus) {
        var next = focuses
        if next.contains(focus) { next.remove(focus) } else { next.insert(focus) }
        savedFocuses = PlanFocus.allCases.filter(next.contains).map(\.rawValue).joined(separator: ",")
    }

    private var plan: FacePlan {
        FacePlan(
            estimates: estimates,
            form: glassesFit?.form,
            hairThickness: hairBase?.ownThickness,
            person: store.person,
            weight: session.weight ?? store.scans.lazy.compactMap(\.weight).first,
            year: year,
            focuses: focuses
        )
    }

    private var brief: AIBrief {
        AIBrief(
            date: session.date,
            scansInSession: session.scans.count,
            estimates: estimates,
            referencePeople: people,
            person: store.person,
            weight: session.weight ?? store.scans.lazy.compactMap(\.weight).first,
            conditions: Array(session.conditions),
            focuses: focuses,
            healthScore: healthScore.total,
            activeHabits: habits,
            form: glassesFit?.form,
            glassesFit: glassesFit,
            hairBase: hairBase,
            cardCheck: CardCheck.saved,
            earlierDate: earlierSession?.date,
            earlierEstimates: earlierEstimates,
            chosenGoalKind: store.goal?.kind
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView("Could not load plan", systemImage: "exclamationmark.triangle", description: Text(loadError))
                } else if !isLoaded {
                    ProgressView("Preparing your plan")
                } else {
                    content
                }
            }
            .navigationTitle("Your plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink("Share AI Brief", items: exportFiles).disabled(exportFiles.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .task { await load() }
        .onDisappear {
            summaryTask?.cancel()
            askTask?.cancel()
        }
        .onChange(of: savedFocuses) {
            summaryTask?.cancel()
            askTask?.cancel()
            isGeneratingAI = false
            isAsking = false
            aiSummary = nil
            summaryError = nil
            answer = nil
            askError = nil
            updateExportFiles()
        }
        .onChange(of: savedHabits) {
            updateExportFiles()
        }
        .fullScreenCover(item: $hairTryChoice) { item in
            HairView(scan: scan, initialStyle: item.style, initialBeard: item.beard)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                focusChips
                healthScoreCard
                aiCoachCard
                Picker("Area", selection: $area) {
                    ForEach(PlanArea.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                ForEach(plan.steps(in: area)) { stepCard($0) }
                aiExportCard
                Text(plan.watchOut)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .background(Color(.systemBackground))
        .sensoryFeedback(.selection, trigger: area)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: savedHabits)
    }

    private var healthScoreCard: some View {
        let score = healthScore
        let ringColor: Color = score.total >= 80 ? .green : score.total >= 50 ? .accentColor : .orange
        return Card {
            HStack(spacing: 14) {
                Gauge(value: Double(score.total), in: 0...Double(score.maxTotal)) {
                    Text("Score")
                } currentValueLabel: {
                    Text("\(score.total)").font(.system(.title3, design: .rounded).bold().monospacedDigit())
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(ringColor)
                .frame(width: 58, height: 58)
                .accessibilityLabel("Health and care score: \(score.total) out of \(score.maxTotal)")

                VStack(alignment: .leading, spacing: 3) {
                    Text("Health & care score").font(.headline)
                    Text(score.summaryLabel).font(.subheadline)
                    Text("Care \(score.carePoints)/\(score.maxCarePoints) · Scan accuracy \(score.accuracyPoints)/\(score.maxAccuracyPoints)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Text("Measures daily habits and scan reliability you control — never bone shape.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let boost = score.nextBoost {
                Label(boost, systemImage: "arrow.up.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.tint)
            }
            DisclosureGroup("Track habits & scan checks", isExpanded: $showsHabits) {
                VStack(alignment: .leading, spacing: 10) {
                    Divider()
                    Text("Daily habits (tap what you do consistently)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(CareHabit.allCases) { habit in
                        let checked = habits.contains(habit)
                        Button { toggleHabit(habit) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(checked ? .green : .secondary)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(habit.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                    Text(habit.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Text("+\(habit.points)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(checked ? .green : .secondary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(checked ? .isSelected : [])
                    }
                    Divider()
                    Text("Scan accuracy (automatic)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(score.accuracyItems) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.isComplete ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.body)
                                .foregroundStyle(item.isComplete ? .green : .secondary)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline.weight(.medium))
                                Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Text("\(item.earned)/\(item.possible)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(item.isComplete ? .green : .secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    private var focusChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Focus on").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(PlanFocus.allCases) { item in
                        let selected = focuses.contains(item)
                        Button { toggle(item) } label: {
                            Text(item.rawValue)
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .foregroundStyle(selected ? Color.accentColor : .primary)
                                .background(Color(.secondarySystemBackground), in: .capsule)
                                .overlay {
                                    Capsule().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .padding(.horizontal, -16)
        }
    }

    @ViewBuilder private var aiCoachCard: some View {
        switch OnDeviceCoach.availability {
        case .ready:
            Card {
                HStack {
                    Label("On-device AI", systemImage: "sparkles").font(.headline)
                    Spacer()
                    if isGeneratingAI {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(aiSummary == nil ? "Summarize" : "Refresh") {
                            startSummary()
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                }
                if let aiSummary {
                    Text(aiSummary.takeaway).font(.subheadline)
                    VStack(alignment: .leading, spacing: 6) {
                        miniLine("sun.max", "Morning", aiSummary.morning)
                        miniLine("moon", "Night", aiSummary.night)
                        miniLine("comb", "Hair", aiSummary.hairTip)
                        miniLine("xmark.circle", "Skip", aiSummary.skipOne)
                    }
                    if aiSummary.usedFallback {
                        Text("Built from your verified plan steps.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(plan.headline).font(.subheadline).foregroundStyle(.secondary)
                }
                if let summaryError {
                    Text(summaryError).font(.footnote).foregroundStyle(.orange)
                }
                Divider()
                askBar
            }
        case .unavailable(let note):
            Card {
                Text(plan.headline).font(.subheadline)
                Label(note, systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var askBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    quickPrompt("Simple skin routine")
                    quickPrompt("Best haircut for me")
                    quickPrompt("What should I skip?")
                    quickPrompt("Glasses & VR fit")
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
            HStack(spacing: 8) {
                TextField("Ask privately about your scan", text: $question)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .submitLabel(.send)
                    .onSubmit { startQuestion(question) }
                Button {
                    startQuestion(question)
                } label: {
                    if isAsking {
                        ProgressView().controlSize(.small).frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                }
                .disabled(isAsking || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask on-device AI")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemBackground), in: .capsule)
            if let askError {
                Text(askError).font(.footnote).foregroundStyle(.orange)
            }
            if let answer {
                VStack(alignment: .leading, spacing: 8) {
                    markdownText(answer)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Clear") { self.answer = nil }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemBackground), in: .rect(cornerRadius: 14))
            }
        }
    }

    private func markdownText(_ raw: String) -> Text {
        if let parsed = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(parsed)
        }
        return Text(raw)
    }

    private func quickPrompt(_ text: String) -> some View {
        Button(text) {
            question = text
            startQuestion(text)
        }
        .font(.caption.weight(.medium))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(isAsking)
    }

    private func miniLine(_ symbol: String, _ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.caption).foregroundStyle(.tint).frame(width: 18).accessibilityHidden(true)
            Text("**\(label):** \(text)").font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepCard(_ step: PlanStep) -> some View {
        Card {
            HStack(spacing: 8) {
                if let schedule = step.schedule {
                    Text(schedule)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: .capsule)
                }
                Text(step.evidence.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(evidenceColor(step.evidence))
                Spacer()
                if let raw = step.sourceURL, let url = URL(string: raw) {
                    Link("Source", destination: url)
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel("Source: \(step.sourceName ?? "Study")")
                }
            }
            Text(step.title).font(.headline)
            Text(step.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if scan.hasHead == true, step.tryHair != nil || step.tryBeard != nil {
                Button("Try in 3D", systemImage: "comb") {
                    hairTryChoice = HairLaunch(style: step.tryHair, beard: step.tryBeard)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var aiExportCard: some View {
        Card(title: "Use with any AI") {
            Text("Copy a clean summary of your numbers and rules for Claude, ChatGPT, or Gemini. No photos are included.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = brief.markdownPrompt()
                    copiedFeedback = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "Copied" : "Copy AI brief", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                ShareLink(items: exportFiles) {
                    Label("JSON + MD", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(exportFiles.isEmpty)
            }
            .controlSize(.regular)
            DisclosureGroup("Preview brief", isExpanded: $showsBriefPreview) {
                Text(brief.markdownPrompt())
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
            .font(.footnote.weight(.semibold))
        }
    }

    private func evidenceColor(_ level: EvidenceLevel) -> Color {
        switch level {
        case .proven: .green
        case .specialist: .accentColor
        case .style: .secondary
        case .unproven: .orange
        }
    }

    private func load() async {
        guard !isLoaded else { return }
        do {
            estimates = try await store.estimates(for: session)
            scanLight = await store.light(for: currentScan)
            if let earlier = store.sessions.first(where: { $0.date < session.date && $0.scans[0].isMeasured(like: currentScan) }) {
                let earlierValues = try? await store.estimates(for: earlier)
                if let earlierValues, !earlierValues.isEmpty {
                    earlierSession = earlier
                    earlierEstimates = earlierValues
                    if let refScan = earlier.scans.first { earlierLight = await store.light(for: refScan) }
                }
            }
            glassesFit = try? await store.glassesFit(for: currentScan)
            if currentScan.hasHead == true {
                hairBase = try? await store.hairStudio(for: currentScan)?.base
            }
            updateExportFiles()
            isLoaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func updateExportFiles() {
        let day = AIBrief.localDay(session.date)
        var files: [URL] = []
        if let mdURL = try? store.exportFile("face-ai-brief-\(day).md", Data(brief.markdownPrompt().utf8)) {
            files.append(mdURL)
        }
        if let jsonString = try? brief.json(), let jsonURL = try? store.exportFile("face-ai-brief-\(day).json", Data(jsonString.utf8)) {
            files.append(jsonURL)
        }
        exportFiles = files
    }

    private func startSummary() {
        summaryTask?.cancel()
        let currentBrief = brief
        let currentPlan = plan
        isGeneratingAI = true
        summaryError = nil
        summaryTask = Task {
            do {
                let result = try await OnDeviceCoach.summarize(brief: currentBrief, plan: currentPlan)
                guard !Task.isCancelled else { return }
                aiSummary = result
            } catch {
                guard !Task.isCancelled else { return }
                summaryError = OnDeviceCoach.friendlyError(error)
            }
            isGeneratingAI = false
        }
    }

    private func startQuestion(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        askTask?.cancel()
        let currentBrief = brief
        let currentPlan = plan
        isAsking = true
        askError = nil
        askTask = Task {
            do {
                let result = try await OnDeviceCoach.ask(trimmed, brief: currentBrief, plan: currentPlan)
                guard !Task.isCancelled else { return }
                answer = result
            } catch {
                guard !Task.isCancelled else { return }
                askError = OnDeviceCoach.friendlyError(error)
            }
            isAsking = false
        }
    }
}
