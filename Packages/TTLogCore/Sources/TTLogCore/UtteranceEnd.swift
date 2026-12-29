import Foundation

/// 発話をいつ区切るか。
///
/// 文字は声より1秒ほど遅れて届く。文字が止まっただけで区切ると、「危ない、6の5」の「6の5」が
/// 文字になる前に捨てられる（2026-12 の練習で、入らなかったスコアの4割がこの形だった）。
/// 声が続いていたら、その声が文字になるまで待つ。
public enum UtteranceEnd {
    /// 声が終わってから、文字が届くまで待つ時間（秒）。12月の記録で9割がこの時間までに届いた。
    public static let voiceToText = 1.3
    /// 文字が止まってから、声を理由に待つ上限（秒）。打球音や笑い声が続いても区切れるように。
    public static let maxWait = 2.5

    /// 文字が止まって区切ろうとしたときに、あと何秒待つか。待たなくてよければ nil。
    /// - Parameters:
    ///   - lastText: 最後に文字が届いた時刻。
    ///   - lastVoice: 最後に声らしい音がしていた時刻。
    public static func remainingWait(now: Date, lastText: Date, lastVoice: Date?) -> TimeInterval? {
        guard let lastVoice else { return nil }
        let end = min(lastVoice.addingTimeInterval(voiceToText), lastText.addingTimeInterval(maxWait))
        let rest = end.timeIntervalSince(now)
        return rest > 0 ? rest : nil
    }
}
