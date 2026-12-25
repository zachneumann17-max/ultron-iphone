import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var assistant: Assistant
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Character") {
                    Toggle("Ultron mode", isOn: $assistant.persona)
                    Stepper("Attitude level \(assistant.attitude)", value: $assistant.attitude, in: 1...5)
                    Text("Also by voice: \u{201C}plain mode\u{201D}, \u{201C}Ultron mode\u{201D}, \u{201C}attitude level three\u{201D}. Safety questions are always answered plainly.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Voice") {
                    Picker("Voice", selection: $assistant.voiceID) {
                        Text("Best available").tag("")
                        ForEach(assistant.voices) { voice in
                            Text("\(voice.name) (\(voice.detail))").tag(voice.id)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Pitch: \(assistant.pitch, specifier: "%.2f")")
                        Slider(value: $assistant.pitch, in: 0.5...1.3, step: 0.05)
                    }
                    VStack(alignment: .leading) {
                        Text("Speed: \(assistant.rate, specifier: "%.2f")")
                        Slider(value: $assistant.rate, in: 0.35...0.62, step: 0.01)
                    }
                    Button("Test the voice") { assistant.testVoice() }
                    Text(assistant.personalVoiceAllowed
                         ? "Personal Voice is allowed. If you have made one, it is at the top of the list."
                         : "To have Ultron speak in your own voice: Settings, Accessibility, Personal Voice. Create one, switch on Allow Apps to Request to Use, then reopen this app.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Listening") {
                    Toggle("Keep listening after a reply", isOn: $assistant.followUp)
                    Toggle("Wake on \u{201C}Ultron\u{201D} alone", isOn: $assistant.nameAlone)
                    Toggle("Beeps", isOn: $assistant.chimes)
                    Text("Ultron can only hear \u{201C}Hey Ultron\u{201D} while this app is open on the screen. The screen stays awake while it is.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Status") {
                    LabeledContent("Mind", value: assistant.modelNote.isEmpty ? "Ready" : "Not ready")
                    if !assistant.modelNote.isEmpty {
                        Text(assistant.modelNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Awakenings", value: "\(assistant.awakenings)")
                    LabeledContent("Notes", value: "\(assistant.noteCount)")
                    LabeledContent("Job log entries", value: "\(assistant.jobCount)")
                    Text("Notes, job log and journal are plain files. Open the Files app, On My iPhone, Ultron.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { assistant.refreshVoices() }
        }
    }
}
