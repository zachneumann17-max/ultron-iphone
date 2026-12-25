import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var assistant: Assistant
    @State private var showSettings = false
    @State private var draft = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                header
                Eye(phase: assistant.phase)
                    .frame(width: 180, height: 180)
                    .contentShape(Circle())
                    .onTapGesture { assistant.tapped() }
                    .accessibilityLabel("Ultron")
                    .accessibilityHint(assistant.hint)
                    .accessibilityAddTraits(.isButton)

                VStack(spacing: 4) {
                    Text(assistant.statusText)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(assistant.hint)
                        .font(.footnote)
                        .foregroundStyle(.gray)
                }

                if !assistant.heard.isEmpty {
                    Text(assistant.heard)
                        .font(.body.italic())
                        .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.5))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }

                if !assistant.problem.isEmpty {
                    Text(assistant.problem)
                        .font(.footnote)
                        .foregroundStyle(.yellow)
                        .multilineTextAlignment(.center)
                } else if !assistant.modelNote.isEmpty {
                    Text(assistant.modelNote)
                        .font(.footnote)
                        .foregroundStyle(.yellow)
                        .multilineTextAlignment(.center)
                }

                transcript
                typing
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(assistant)
        }
    }

    private var header: some View {
        HStack {
            Text("ULTRON")
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .kerning(4)
                .foregroundStyle(.gray)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.gray)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(assistant.lines) { line in
                        LineView(line: line)
                            .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            }
            .onChange(of: assistant.lines) { _, lines in
                guard let last = lines.last else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var typing: some View {
        HStack(spacing: 10) {
            TextField("Or type here", text: $draft)
                .textFieldStyle(.plain)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.08), in: Capsule())
                .submitLabel(.send)
                .onSubmit { send() }
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(draft.isEmpty ? Color.gray : Color.red)
            }
            .disabled(draft.isEmpty)
            .accessibilityLabel("Send")
        }
    }

    private func send() {
        let text = draft
        draft = ""
        assistant.typed(text)
    }
}

/// One line of the conversation.
struct LineView: View {
    let line: Line

    var body: some View {
        switch line.who {
        case .you:
            Text(line.text)
                .font(.callout)
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .multilineTextAlignment(.trailing)
        case .ultron:
            Text(line.text)
                .font(.body)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Text(line.text)
                .font(.footnote)
                .foregroundStyle(Color.yellow.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The red eye. Its color and movement show what Ultron is doing.
struct Eye: View {
    let phase: Assistant.Phase
    @State private var pulse = false

    private var color: Color {
        switch phase {
        case .starting, .asleep: return Color(white: 0.35)
        case .waiting: return Color(red: 0.55, green: 0.05, blue: 0.05)
        case .listening: return Color(red: 1.0, green: 0.12, blue: 0.1)
        case .thinking: return Color(red: 1.0, green: 0.45, blue: 0.1)
        case .speaking: return Color(red: 1.0, green: 0.25, blue: 0.2)
        case .blocked: return Color.yellow
        }
    }

    private var lively: Bool {
        phase == .listening || phase == .thinking || phase == .speaking
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.18))
                .scaleEffect(pulse && lively ? 1.12 : 0.96)
            Circle()
                .stroke(color.opacity(0.9), lineWidth: 3)
                .padding(18)
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(lively ? 0.95 : 0.35), color, color.opacity(0.2)],
                                     center: .center, startRadius: 2, endRadius: 52))
                .padding(42)
                .scaleEffect(pulse && lively ? 1.06 : 1.0)
        }
        .animation(.easeInOut(duration: phase == .thinking ? 0.45 : 0.9).repeatForever(autoreverses: true), value: pulse)
        .animation(.easeInOut(duration: 0.25), value: phase)
        .onAppear { pulse = true }
    }
}
