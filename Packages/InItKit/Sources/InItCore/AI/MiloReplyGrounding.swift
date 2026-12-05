import Foundation

/// The device's own check on a live reply, after the gateway's grounding (`grounding.ts`). Defence in depth:
/// a figure in a reply must be one InIt sent, and a reply may not say a suggested change already happened.
/// Sentences that fail are removed; a reply with nothing left is treated as no answer.
public enum MiloReplyGrounding {
    /// Every number a grounded reply may contain, derived from what was sent.
    public static func allowedNumbers(in payload: AIContextPayload) -> Set<String> {
        var values: [Double] = []
        for goal in payload.goals ?? [] {
            values += [goal.target, goal.progress, max(0, goal.target - goal.progress)]
            values.append(goal.target > 0 ? (min(1, goal.progress / goal.target) * 100).rounded() : 0)
            if let streak = goal.streak {
                values.append(Double(streak))
            }
            if let recent = goal.recent {
                values += [Double(recent.met), Double(recent.of)]
            }
        }
        for adjustment in payload.adjustments ?? [] {
            values += [adjustment.from, adjustment.to]
        }
        if let today = payload.today {
            values += [Double(today.due), Double(today.done)]
        }
        var allowed = Set(values.map(MiloNumbers.number))
        // Digits that are part of goal titles ("Run a 5K").
        for goal in payload.goals ?? [] {
            allowed.formUnion(numbers(in: goal.title))
        }
        return allowed
    }

    static func numbers(in text: String) -> [String] {
        var found: [String] = []
        var rest = text[...]
        while let range = rest.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) {
            found.append(String(rest[range]))
            rest = rest[range.upperBound...]
        }
        return found
    }

    private static let claims = [
        #"\b(?:i['’]?ve|i have|i just|i went ahead and)\s+(?:\w+\s+)?(?:set|added|created|changed|updated|scheduled|lowered|raised|adjusted|started|logged|saved|sent|invited|shared|removed|moved|reduced|increased)\b"#,
        #"\b(?:target|goal|reminder|session|commitment)\s+(?:is now|has been|was)\s+(?:\w+\s+)?(?:set|changed|updated|lowered|raised|added|created|scheduled|started|adjusted|reduced|increased)\b"#,
        #"\b(?:target|goal) is now\b"#,
        #"\b(?:all set|done for you|taken care of)\b"#,
    ]

    /// The reply with unsupported sentences removed, or nil if none survive.
    public static func check(_ text: String, payload: AIContextPayload) -> String? {
        let allowed = allowedNumbers(in: payload)
        var kept: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty else { return }
            var stripped = sentence
            for goal in payload.goals ?? [] {
                stripped = stripped.replacingOccurrences(of: goal.title, with: " ")
            }
            let invented = numbers(in: stripped).contains { !allowed.contains($0) }
            let claims = Self.claims.contains { stripped.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
            if !invented, !claims {
                kept.append(sentence)
            }
        }
        let result = kept.joined(separator: " ")
        return result.isEmpty ? nil : result
    }
}
