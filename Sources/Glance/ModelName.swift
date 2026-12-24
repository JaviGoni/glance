import Foundation

enum ModelName {
    /// "Opus 5.6" for "claude-opus-5-6", "GPT-6 Luna" for "gpt-6-luna". Names it can't read stay as they are.
    static func short(_ id: String) -> String {
        var words = id.split(separator: "-").map(String.init)
        guard words.count > 1, words.allSatisfy({ $0.wholeMatch(of: /[a-z0-9.]+/) != nil }) else { return id }
        switch words.removeFirst() {
        case "claude":
            // Drops the date: "claude-haiku-4-5-20251001".
            words.removeAll { $0.count == 8 && Int($0) != nil }
            // The family goes first; until 3.5 it came after the version ("claude-3-5-sonnet").
            guard let family = words.first(where: { $0.allSatisfy(\.isLetter) }) else { return id }
            let version = words.filter { Double($0) != nil }.joined(separator: ".")
            let rest = words.filter { $0 != family && Double($0) == nil }
            return ([family.capitalized, version] + rest).filter { !$0.isEmpty }.joined(separator: " ")
        case "gpt":
            return (["GPT-" + words[0]] + words.dropFirst().map(\.capitalized)).joined(separator: " ")
        default:
            return id
        }
    }
}
