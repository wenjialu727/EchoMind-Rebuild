import Foundation

enum ASRSegmentCheck {
    // Whisper returns complete segments, not the word tokens emitted by Apple Speech.
    static func plan(_ rows:[VoiceLine], duration:Int) throws -> VoiceTimeline {
        guard (1...VoiceTimeline.maxMS).contains(duration) else { throw VoiceTimeline.Failure.invalid }
        let clean = try rows.map { row in
            let text = row.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty, !text.hasPrefix("["), !text.hasPrefix("("),
                  !text.contains("<|"), !text.contains("♪"), !text.contains("�"),
                  row.end <= duration + 150 else { throw VoiceTimeline.Failure.invalid }
            return VoiceLine(text,row.start,min(row.end,duration))
        }
        return try VoiceTimeline(clean,duration:duration)
    }
}
