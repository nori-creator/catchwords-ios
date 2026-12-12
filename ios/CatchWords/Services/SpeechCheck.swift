import Foundation

/// Whether what the phone heard is the word (the wordbook review's 「中国語で言ってみよう」): its characters, or the same
/// syllables without tones (the recogniser may write a homophone: the sound was right). The listening itself is the
/// pronunciation coach's (`SpokenTurn`, 2026-12-07); this kept only the matching.
nonisolated enum SpeechCheck {
    /// The word heard: its characters, or its syllables without tones.
    static func matches(_ heard: String, expected: String, pinyin: String) -> Bool {
        let h = heard.filter { !$0.isWhitespace && !$0.isPunctuation }
        guard !h.isEmpty else { return false }
        if h.contains(expected) { return true }
        let want = toneless(pinyin.isEmpty ? latin(expected) : pinyin)
        return !want.isEmpty && toneless(latin(h)).contains(want)
    }

    /// Han → pinyin (the system's transliteration).
    static func latin(_ s: String) -> String {
        s.applyingTransform(.mandarinToLatin, reverse: false) ?? s
    }

    static func toneless(_ s: String) -> String {
        (s.applyingTransform(.stripDiacritics, reverse: false) ?? s).lowercased().filter { $0.isLetter }
    }
}
