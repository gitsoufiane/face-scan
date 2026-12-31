import FaceCore
import SwiftUI

/// A number field with limits. `value` stays nil while the text is empty or not possible.
private struct NumberRow: View {
    let title: String
    let unit: String
    let limits: ClosedRange<Double>
    var prompt = "Optional"
    @Binding var value: Double?
    /// False while the text is not a possible value, so that it is never lost without a message.
    @Binding var isValid: Bool
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                TextField(title, text: $text, prompt: Text(prompt)).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 150)
                Text(unit).foregroundStyle(.secondary)
            }
            if !isValid {
                Text("Enter a number from \(limits.lowerBound, format: .number) to \(limits.upperBound, format: .number).").font(.footnote).foregroundStyle(.orange)
            }
        }
        .onAppear { text = value?.formatted(.number.grouping(.never)) ?? "" }
        .onChange(of: text) {
            let entered = text.trimmingCharacters(in: .whitespaces)
            // Both signs are accepted, because the keyboard follows the region and not the habit.
            let number = Double(entered.replacing(",", with: "."))
            value = number.flatMap { limits.contains($0) ? $0 : nil }
            isValid = entered.isEmpty || value != nil
        }
    }
}

/// Facts that stay the same between scans. Everything is optional.
struct PersonView: View {
    @Environment(ScanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("referencePeople") private var people = ReferencePeople.everyone
    @State private var facts = PersonFacts()
    @State private var isHeightValid = true
    @State private var isLoaded = false

    var body: some View {
        let year = Calendar.current.component(.year, from: .now)
        NavigationStack {
            Form {
                if isLoaded {
                    Section {
                        Picker("Sex", selection: $people) {
                            Text("Not given").tag(ReferencePeople.everyone)
                            Text("Woman").tag(ReferencePeople.women)
                            Text("Man").tag(ReferencePeople.men)
                        }
                        Picker("Year of birth", selection: $facts.birthYear) {
                            Text("Not given").tag(Int?.none)
                            ForEach((year - 100...year - 5).reversed(), id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                        }
                    } footer: { Text("Used to compare your sizes with the right adults.") }
                    Section {
                        NumberRow(title: "Height", unit: "cm", limits: PersonFacts.heights, value: $facts.height, isValid: $isHeightValid)
                    } footer: { Text("Used to calculate which weight change other people notice in a face. You enter your weight with each scan.") }
                    Section {} footer: { Label("Everything is optional and stays on this iPhone, unless you share a report.", systemImage: "lock") }
                }
            }
            .navigationTitle("About you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if facts != store.person { store.setPerson(facts) }
                        dismiss()
                    }
                    .disabled(!isHeightValid)
                }
            }
        }
        .onAppear {
            guard !isLoaded else { return }
            facts = store.person
            isLoaded = true
        }
        .interactiveDismissDisabled(isLoaded && facts != store.person)
    }
}

/// What was special on the day of a scan. It explains changes later.
struct ScanDetailsView: View {
    let scan: ScanInfo
    @Environment(ScanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double?
    @State private var conditions: Set<ScanCondition> = []
    @State private var note = ""
    @State private var isWeightValid = true
    @State private var isLoaded = false

    var body: some View {
        NavigationStack {
            Form {
                if isLoaded {
                    Section {
                        NumberRow(title: "Weight", unit: "kg", limits: PersonFacts.weights,
                                  prompt: store.lastWeight(before: scan).map { "Last: \($0.formatted(.number.precision(.fractionLength(0...1))))" } ?? "Optional",
                                  value: $weight, isValid: $isWeightValid)
                    }
                    Section("Today") {
                        ForEach(ScanCondition.allCases) { item in
                            Toggle(item.rawValue, isOn: .init(get: { conditions.contains(item) }, set: { if $0 { conditions.insert(item) } else { conditions.remove(item) } }))
                        }
                    }
                    Section { TextField("Note", text: $note) } footer: { Text("Optional. These details help to explain a change between two scans.") }
                }
            }
            .navigationTitle("Scan details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.setDetails(weight: weight, conditions: conditions, note: note, for: scan)
                        dismiss()
                    }
                    .disabled(!isWeightValid)
                }
            }
        }
        .onAppear {
            guard !isLoaded else { return }
            weight = scan.weight
            conditions = Set(scan.knownConditions)
            note = scan.note ?? ""
            isLoaded = true
        }
    }
}
