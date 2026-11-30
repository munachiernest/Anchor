import Foundation

public enum GauntletTheme: Equatable {
    case nonAI, social, both

    public static func from(_ policy: Policy) -> GauntletTheme {
        let ai = policy.aiEnabled
        let social = !policy.socialEnabled.isEmpty
        if ai && social { return .both }
        if social { return .social }
        return .nonAI
    }
}

public struct ExcuseOption: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let roast: String
    public init(id: String, label: String, roast: String) {
        self.id = id; self.label = label; self.roast = roast
    }
}

public struct MathChallenge: Equatable {
    public let prompt: String
    public let answer: Int
    public init(prompt: String, answer: Int) {
        self.prompt = prompt; self.answer = answer
    }
}

public struct EarlyExitGauntlet: Equatable {
    public let theme: GauntletTheme
    public let remainingMinutes: Int
    public let headline: String
    public let openingRoast: String
    public let waitSeconds: Int
    public let excuses: [ExcuseOption]
    public let mathChallenges: [MathChallenge]
    public let confession: String
    public let holdSeconds: Double

    public static let pasteRoasts = [
        "Nice try pasting that. Type every single character of your defeat.",
        "⌘V? Really? You can't even quit without a shortcut.",
        "Paste blocked. Your fingers got you into this mess; they can type you out."
    ]

    public static let wrongMathRoasts = [
        "Wrong. No wonder you're begging for the unblock button.",
        "Nope. Try using the organ behind your forehead.",
        "Incorrect. Maybe stay locked in until basic arithmetic returns.",
        "Not even close. Take a breath and actually calculate it."
    ]

    public static let earlyReleaseRoasts = [
        "Let go too early. Even your quitting lacks commitment.",
        "Released at the finish line. Back to 0%.",
        "You couldn't even hold a button for 5 seconds and you think you're ready to unblock?"
    ]

    public static func make(for session: Session, now: Date = Date(), seed: UInt64? = nil) -> EarlyExitGauntlet {
        let theme = GauntletTheme.from(session.policy)
        let mins = max(1, Int(ceil(session.ends.timeIntervalSince(now) / 60)))
        var rng = SeededGenerator(seed: seed ?? UInt64(bitPattern: Int64(session.id.uuidString.hashValue)))

        let (headline, openingRoast, excuses, confession): (String, String, [ExcuseOption], String) = {
            switch theme {
            case .nonAI:
                return (
                    "Giving up already?",
                    "There are still \(mins) minute\(mins == 1 ? "" : "s") left and you're already crawling back to autocomplete. You literally turned this timer on yourself.",
                    [
                        ExcuseOption(id: "tokens", label: "My own brain ran out of tokens",
                                     roast: "Tragic. Humans shipped Unix and landed on the Moon with zero context window, and you folded after one error message."),
                        ExcuseOption(id: "docs", label: "I forgot how to read documentation without a chatbot",
                                     roast: "Bold confession. The docs are literally still there, written in plain English, waiting patiently."),
                        ExcuseOption(id: "lie", label: "I promised I'd think for myself, which was clearly a lie",
                                     roast: "At least you're finally being honest with yourself. Still embarrassing though."),
                        ExcuseOption(id: "hard", label: "The problem got slightly uncomfortable so I panicked",
                                     roast: "That mild discomfort was your neurons actually forming a connection. Naturally, you ran for the exit."),
                        ExcuseOption(id: "weak", label: "I am weaker than a focus timer I configured myself",
                                     roast: "You lost a 1v1 against a Swift app with a countdown clock. Respect the honesty.")
                    ],
                    "I am quitting my own non-AI focus session with \(mins) minute\(mins == 1 ? "" : "s") left because thinking without a chatbot got slightly uncomfortable and I folded."
                )
            case .social:
                let sites = session.policy.socialEnabled.prefix(3).joined(separator: ", ")
                let targetLabel = sites.isEmpty ? "social media" : sites
                return (
                    "Crawling back to the feed?",
                    "With \(mins) minute\(mins == 1 ? "" : "s") left on the clock, you're really trying to unblock \(targetLabel). Spoiler: nobody posted anything life-changing while you were gone.",
                    [
                        ExcuseOption(id: "wrong", label: "Someone might be wrong on X and I need to see it",
                                     roast: "They are definitely wrong, and you staring at it for 40 minutes will fix exactly nothing."),
                        ExcuseOption(id: "dopamine", label: "My dopamine receptors are filing a formal complaint",
                                     roast: "Oh no, five minutes of silence. Better go let a recommendation algorithm fry what's left."),
                        ExcuseOption(id: "break", label: "I just need a 'quick 2-minute scroll' (it will be 45)",
                                     roast: "We both know '2 minutes' ends with you wondering where the last hour went."),
                        ExcuseOption(id: "goldfish", label: "I have the attention span of a concussed goldfish",
                                     roast: "Insulting to goldfish, honestly. At least they don't bypass their own firewall."),
                        ExcuseOption(id: "algo", label: "I set this block myself and still lost to an algorithm",
                                     roast: "Billions in ad-tech R&D vs. your willpower, and you're tapping out before the timer even ends.")
                    ],
                    "I am deliberately breaking my own social media block with \(mins) minute\(mins == 1 ? "" : "s") left because an infinite feed owns my attention span."
                )
            case .both:
                return (
                    "Folding on AI AND social media?",
                    "\(mins) minute\(mins == 1 ? "" : "s") left and you want both the chatbots and the doomscroll back. Truly an all-time collapse.",
                    [
                        ExcuseOption(id: "both_weak", label: "Silence is too loud and thinking is too hard",
                                     roast: "Noted. You couldn't handle being alone with your own thoughts for one session."),
                        ExcuseOption(id: "procrastinate", label: "I want to ask an LLM one thing and then scroll X for an hour",
                                     roast: "At least you mapped out the whole downward spiral in advance."),
                        ExcuseOption(id: "crutch", label: "I need both my autocomplete crutch and my dopamine slot machine",
                                     roast: "Peak 2026 cognitive dependency. Congratulations on admitting it."),
                        ExcuseOption(id: "timer", label: "Past me had ambition; present me has zero spine",
                                     roast: "Past you would be deeply disappointed right now."),
                        ExcuseOption(id: "quit", label: "I simply refuse to finish what I started",
                                     roast: "Short, direct, and thoroughly pathetic. Proceed to the math test.")
                    ],
                    "I am surrendering my own focus and social media block with \(mins) minute\(mins == 1 ? "" : "s") left because I folded under mild discomfort."
                )
            }
        }()

        let challenges = (0..<3).map { _ -> MathChallenge in
            let a = Int.random(in: 12...24, using: &rng)
            let b = Int.random(in: 3...8, using: &rng)
            let c = Int.random(in: 7...29, using: &rng)
            let add = Bool.random(using: &rng)
            if add {
                return MathChallenge(prompt: "\(a) × \(b) + \(c)", answer: a * b + c)
            } else {
                return MathChallenge(prompt: "\(a) × \(b) − \(c)", answer: a * b - c)
            }
        }

        return EarlyExitGauntlet(
            theme: theme,
            remainingMinutes: mins,
            headline: headline,
            openingRoast: openingRoast,
            waitSeconds: 10,
            excuses: excuses,
            mathChallenges: challenges,
            confession: confession,
            holdSeconds: 5.0
        )
    }

    public static func detectPaste(previous: String, updated: String) -> Bool {
        updated.count - previous.count > 2
    }

    public static func confessionMatches(_ input: String, target: String) -> Bool {
        input == target
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9e3779b97f4a7c15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
