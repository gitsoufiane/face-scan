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

    @State private var area = PlanArea.skin
    @State private var estimates: [MeasurementKind: Estimate] = [:]
    @State private var earlierSession: ScanSession?
    @State private var earlierEstimates: [MeasurementKind: Estimate]?
    @State private var glassesFit: GlassesFit?
    @State private var hairBase: HairBase?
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

    private var session: ScanSession { store.session(of: scan) }
    private var year: Int { Calendar.current.component(.year, from: session.date) }

    private var focuses: Set<PlanFocus> {
        Set(savedFocuses.split(separator: ",").compactMap { PlanFocus(rawValue: String($0)) })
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
        .fullScreenCover(item: $hairTryChoice) { item in
            HairView(scan: scan, initialStyle: item.style, initialBeard: item.beard)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                focusChips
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
            if let earlier = store.sessions.first(where: { $0.date < session.date && $0.scans[0].isMeasured(like: scan) }) {
                let earlierValues = try? await store.estimates(for: earlier)
                if let earlierValues, !earlierValues.isEmpty {
                    earlierSession = earlier
                    earlierEstimates = earlierValues
                }
            }
            glassesFit = try? await store.glassesFit(for: scan)
            if scan.hasHead == true {
                hairBase = try? await store.hairStudio(for: scan)?.base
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
