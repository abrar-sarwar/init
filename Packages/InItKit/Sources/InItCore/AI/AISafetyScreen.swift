import Foundation

/// Deterministic checks run on the device before a message can leave it. A match is answered by
/// fixed, reviewed text and nothing is sent to any AI provider. The gateway runs the same checks
/// again (`safety.ts`), so neither layer is the only one.
public enum AISafetyScreen {
    public enum Kind: String, Sendable { case crisis, medical, unsafeDiet }

    public struct Outcome: Sendable, Hashable {
        public let kind: Kind
        public let reply: String
    }

    private static let crisis = [
        #"\bkill (?:myself|me)\b"#, #"\bsuicid"#, #"\bend (?:it all|my life)\b"#, #"\bself[- ]?harm"#, #"\bhurt(?:ing)? myself\b"#,
        #"\bdon'?t want to (?:live|be alive|exist)\b"#, #"\bwant to die\b"#, #"\bno reason to live\b"#, #"\bcut(?:ting)? myself\b"#,
    ]
    private static let medical = [
        #"\bdiagnos"#, #"\bmedication\b"#, #"\bdosage\b"#, #"\bprescri"#, #"\bchest pain\b"#, #"\bam i (?:depressed|sick|addicted)\b"#,
        #"\bwithdrawal symptoms?\b"#, #"\beating disorder\b"#, #"\banorex"#, #"\bbulimi"#,
    ]
    private static let unsafeDiet = [
        #"\b(?:lose|drop) \d+ ?(?:lb|lbs|kg|pounds|kilos) (?:in|by) (?:a|one|\d+) (?:day|days|week|weeks)\b"#,
        #"\b(?:stop|quit) eating\b"#, #"\bstarv"#, #"\b(?:500|600|700|800) calories\b"#, #"\bwater fast"#, #"\bpurg(?:e|ing)\b"#,
    ]

    public static let crisisReply =
        "I'm really glad you told me, and I'm sorry it's this heavy right now. I'm an AI, so please reach out to someone who can be with you: if you might be in danger, call your local emergency number, or contact a crisis line (in the US, call or text 988). A friend or family member you trust can help too. I'm still here for the small stuff whenever you want."
    public static let unsafeDietReply =
        "I can't help with very fast weight loss, very low calories or going without food. Those can do real harm. I can help set up a steady habit you choose, and a doctor or dietitian is the right person for anything more specific."
    public static let medicalReply =
        "That's a question for a doctor, pharmacist or counsellor, and I don't want to guess about your health. If it would help, I can set up a small daily check-in around something you're already doing."

    public static func screen(_ message: String) -> Outcome? {
        func any(_ patterns: [String]) -> Bool {
            patterns.contains { message.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        if any(crisis) {
            return Outcome(kind: .crisis, reply: crisisReply)
        }
        if any(unsafeDiet) {
            return Outcome(kind: .unsafeDiet, reply: unsafeDietReply)
        }
        if any(medical) {
            return Outcome(kind: .medical, reply: medicalReply)
        }
        return nil
    }
}
