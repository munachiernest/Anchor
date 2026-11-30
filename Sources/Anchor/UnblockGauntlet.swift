import SwiftUI
import Combine
import AnchorCore

struct UnblockGauntletView: View {
    let session: Session
    let remaining: String
    let close: () -> Void

    private let gauntlet: EarlyExitGauntlet
    @State private var stage = 1
    @State private var waitLeft: Int
    @State private var selectedExcuse: String?
    @State private var mathIndex = 0
    @State private var mathInput = ""
    @State private var mathRoast: String?
    @State private var mathAttempts = 0
    @State private var confessionInput = ""
    @State private var lastConfession = ""
    @State private var pasteRoast: String?
    @State private var pasteCount = 0
    @State private var holding = false
    @State private var holdProgress: Double = 0
    @State private var holdRoast: String?
    @State private var releaseCount = 0
    @State private var submitError: String?

    private let tick = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    @State private var waitAccumulator: Double = 0

    init(session: Session, remaining: String, close: @escaping () -> Void) {
        self.session = session
        self.remaining = remaining
        self.close = close
        let g = EarlyExitGauntlet.make(for: session)
        self.gauntlet = g
        _waitLeft = State(initialValue: g.waitSeconds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("Stage \(stage) of 5 · Unskippable", systemImage: "flame.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(rgb: 0xffb3da))
                Spacer()
                Text(remaining + " left")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.mist)
            }

            ProgressView(value: Double(stage), total: 5)
                .tint(Color(rgb: 0xd856dd))

            switch stage {
            case 1: stageIntervention
            case 2: stageExcuse
            case 3: stageMath
            case 4: stageConfession
            default: stageHold
            }

            if let submitError {
                Text(submitError)
                    .font(.callout)
                    .foregroundStyle(Color(rgb: 0xffb4c4))
            }

            Divider().overlay(.white.opacity(0.12))

            HStack {
                Button("Fine, I’ll stay focused") { close() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(rgb: 0x962b9c))
                Spacer()
                if stage > 1 && stage < 5 {
                    Text("No shortcuts.")
                        .font(.caption)
                        .foregroundStyle(Color.mist.opacity(0.75))
                }
            }
        }
        .padding(26)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .background(Aurora())
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(true)
        .onReceive(tick) { _ in
            if stage == 1 && waitLeft > 0 {
                waitAccumulator += 0.05
                if waitAccumulator >= 1.0 {
                    waitAccumulator -= 1.0
                    waitLeft = max(0, waitLeft - 1)
                }
            }
            if stage == 5 && holding {
                holdProgress = min(1.0, holdProgress + (0.05 / gauntlet.holdSeconds))
                if holdProgress >= 1.0 {
                    holding = false
                    completeOverride()
                }
            }
        }
    }

    // MARK: - Stage 1: Mandatory 10s Shame Wait
    private var stageIntervention: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(gauntlet.headline)
                .font(.title2.weight(.semibold))
            Text(gauntlet.openingRoast)
                .font(.body)
                .foregroundStyle(Color.mist)
                .fixedSize(horizontal: false, vertical: true)

            Surface {
                HStack(spacing: 12) {
                    IconTile(symbol: "hourglass", size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(waitLeft > 0 ? "Mandatory reflection timer" : "Still determined to fold?")
                            .font(.headline)
                        Text(waitLeft > 0
                             ? "Sit with your decision for \(waitLeft) more second\(waitLeft == 1 ? "" : "s")."
                             : "You can still close this and keep your streak.")
                            .font(.callout)
                            .foregroundStyle(Color.mist)
                    }
                    Spacer()
                }.padding(14)
            }

            HStack {
                Spacer()
                Button(waitLeft > 0 ? "Wait \(waitLeft)s…" : "Keep crawling out →") {
                    stage = 2
                }
                .disabled(waitLeft > 0)
            }
        }
    }

    // MARK: - Stage 2: Pick Your Pathetic Excuse
    private var stageExcuse: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pick your excuse")
                .font(.title2.weight(.semibold))
            Text("Be honest about why you’re quitting early.")
                .font(.callout)
                .foregroundStyle(Color.mist)

            Surface {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(gauntlet.excuses) { option in
                        Button {
                            selectedExcuse = option.id
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selectedExcuse == option.id ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selectedExcuse == option.id ? Color(rgb: 0xf6bcff) : .mist)
                                Text(option.label)
                                    .font(.callout)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if option.id != gauntlet.excuses.last?.id {
                            Divider().padding(.leading, 38)
                        }
                    }
                }
            }

            if let chosen = gauntlet.excuses.first(where: { $0.id == selectedExcuse }) {
                Text("“\(chosen.roast)”")
                    .font(.callout.italic())
                    .foregroundStyle(Color(rgb: 0xffcce6))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            }

            HStack {
                Spacer()
                Button("Accept the roast & continue →") { stage = 3 }
                    .disabled(selectedExcuse == nil)
            }
        }
    }

    // MARK: - Stage 3: Prove Your Brain Still Works
    private var stageMath: some View {
        let challenge = gauntlet.mathChallenges[mathIndex]
        return VStack(alignment: .leading, spacing: 14) {
            Text("Prove your brain still works (\(mathIndex + 1)/\(gauntlet.mathChallenges.count))")
                .font(.title2.weight(.semibold))
            Text("No calculator, no chatbot. Solve three in a row to keep quitting.")
                .font(.callout)
                .foregroundStyle(Color.mist)

            Surface {
                VStack(alignment: .leading, spacing: 12) {
                    Text(challenge.prompt + " = ?")
                        .font(.system(size: 28, weight: .light, design: .monospaced))
                    HStack {
                        TextField("Answer", text: $mathInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                            .onSubmit { checkMath() }
                        Button("Check") { checkMath() }
                            .disabled(mathInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(16)
            }

            if let mathRoast {
                Text(mathRoast)
                    .font(.callout)
                    .foregroundStyle(Color(rgb: 0xffb4c4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func checkMath() {
        let challenge = gauntlet.mathChallenges[mathIndex]
        if Int(mathInput.trimmingCharacters(in: .whitespacesAndNewlines)) == challenge.answer {
            mathInput = ""
            mathRoast = nil
            if mathIndex + 1 < gauntlet.mathChallenges.count {
                mathIndex += 1
            } else {
                stage = 4
            }
        } else {
            let roasts = EarlyExitGauntlet.wrongMathRoasts
            mathRoast = roasts[mathAttempts % roasts.count]
            mathAttempts += 1
            mathInput = ""
        }
    }

    // MARK: - Stage 4: Type the Confession (No Paste)
    private var stageConfession: some View {
        let matches = EarlyExitGauntlet.confessionMatches(confessionInput, target: gauntlet.confession)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Type your confession")
                .font(.title2.weight(.semibold))
            Text("Character for character. Copy-paste is disabled.")
                .font(.callout)
                .foregroundStyle(Color.mist)

            Text(gauntlet.confession)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(Color(rgb: 0xf9d5ff))
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 11))

            TextField("Start typing every word of your defeat…", text: $confessionInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...5)
                .onChange(of: confessionInput) { _, updated in
                    if EarlyExitGauntlet.detectPaste(previous: lastConfession, updated: updated) {
                        let roasts = EarlyExitGauntlet.pasteRoasts
                        pasteRoast = roasts[pasteCount % roasts.count]
                        pasteCount += 1
                        confessionInput = ""
                        lastConfession = ""
                        return
                    }
                    lastConfession = updated
                    if updated.isEmpty || gauntlet.confession.hasPrefix(updated) {
                        pasteRoast = nil
                    } else {
                        pasteRoast = "Typo detected. Read carefully and fix it."
                    }
                }

            HStack {
                Text("\(confessionInput.count) / \(gauntlet.confession.count) characters")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.mist)
                Spacer()
                Button("Proceed to final step →") { stage = 5 }
                    .disabled(!matches)
            }

            if let pasteRoast {
                Text(pasteRoast)
                    .font(.callout)
                    .foregroundStyle(Color(rgb: 0xffb4c4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Stage 5: The 5-Second Hold of Shame
    private var stageHold: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Final hold of shame")
                .font(.title2.weight(.semibold))
            Text("Press and hold the button below for \(Int(gauntlet.holdSeconds)) unbroken seconds to end your session early. Letting go resets the bar.")
                .font(.callout)
                .foregroundStyle(Color.mist)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                ProgressView(value: holdProgress)
                    .tint(Color(rgb: 0xff6b9d))

                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(holding
                              ? LinearGradient(colors: [Color(rgb: 0xc92a6a), Color(rgb: 0x7c1747)], startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(.white.opacity(holding ? 0.55 : 0.2), lineWidth: 1.5)
                        )
                    Text(holding
                         ? String(format: "Holding… %.1fs left", max(0, gauntlet.holdSeconds * (1 - holdProgress)))
                         : "Hold for \(Int(gauntlet.holdSeconds))s to surrender")
                        .font(.headline.monospacedDigit())
                }
                .frame(height: 52)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !holding {
                                holding = true
                                holdRoast = nil
                            }
                        }
                        .onEnded { _ in
                            if holding && holdProgress < 1.0 {
                                holding = false
                                holdProgress = 0
                                let roasts = EarlyExitGauntlet.earlyReleaseRoasts
                                holdRoast = roasts[releaseCount % roasts.count]
                                releaseCount += 1
                            }
                        }
                )
            }

            if let holdRoast {
                Text(holdRoast)
                    .font(.callout)
                    .foregroundStyle(Color(rgb: 0xffb4c4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func completeOverride() {
        do {
            try TestOverride.request(TestOverride.code, for: session)
            close()
        } catch {
            submitError = error.localizedDescription
            holdProgress = 0
        }
    }
}
