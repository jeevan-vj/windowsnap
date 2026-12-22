import Foundation

package struct UsageStats: Codable, Equatable {
    package var expansionCount: Int
    package var charactersSaved: Int

    package init(expansionCount: Int = 0, charactersSaved: Int = 0) {
        self.expansionCount = expansionCount
        self.charactersSaved = charactersSaved
    }

    package func recording(trigger: String, replacement: String) -> UsageStats {
        let saved = max(0, replacement.count - trigger.count)
        return UsageStats(
            expansionCount: expansionCount + 1,
            charactersSaved: charactersSaved + saved
        )
    }

    package func timeSavedEstimate(wpm: Int = 40) -> String {
        guard charactersSaved > 0 else { return "0 minutes saved" }
        let wordsSaved = Double(charactersSaved) / 5.0
        let minutes = wordsSaved / Double(wpm)
        if minutes < 1 {
            return "Less than 1 minute saved"
        }
        let rounded = Int(minutes.rounded())
        return "\(rounded) minute\(rounded == 1 ? "" : "s") saved"
    }
}
