/// 別の言葉に化けたスコア（「じゅうのはち」→「自由の8」、「ななのに」→「なのに」）を、いまの得点から読み取る。
///
/// 次に言うはずのスコア（どちらかが1点進んだ形）の言い方と、聞き取った読みを比べ、ほぼ同じなら採用する。
/// 会話を点にしないよう、発話の区切りで、ほかの読み方が全部外れたときだけ使う。
public enum GarbledScore {
    /// - Parameters:
    ///   - reading: 発話の読み（ひらがな。数字はそのままでもよい）。
    ///   - scores: いまの得点。
    /// - Returns: 言ったとみなす数の組（言った順のまま）。向きは `ScoreCallResolver` が決める。
    public static func pairs(in reading: String, scores: [Int]) -> Set<[Int]> {
        // スコアとして読めるのに得点と合わない言葉は、言い間違いか別の話。似た数に読み替えない
        guard scores.count == 2, ScoreCallParser.pairs(in: reading).isEmpty else { return [] }
        let hasDigit = reading.contains { $0.isASCII && $0.isNumber }
        let heard = Array(trimmingTail(fold(spellingDigits(reading))))
        guard heard.count >= minLength else { return [] }

        var exact = Set<[Int]>(), close = Set<[Int]>()
        for pair in nextScores(scores) {
            for phrase in phrases(pair) {
                // 前に話がくっついた形は、数だとはっきりわかるものだけ（「山田さんの……」を 3 にしない）
                let isWhole = heard.count == phrase.count
                if phrase.count >= minLength, heard.count >= phrase.count, Array(heard.suffix(phrase.count)) == phrase,
                   isWhole || (phrase.count > minLength && (pair[0] >= 10 || hasDigit)) {
                    exact.insert(pair)
                } else if phrase.count > minLength, isOneEditApart(heard, phrase) {
                    close.insert(pair)
                }
            }
        }
        return exact.isEmpty ? close : exact
    }

    /// これより短い言い方は、会話と見分けがつかないので比べない（かなの数）。
    private static let minLength = 3

    /// どちらかが1点進んだスコアを、言う順番の両方で。
    private static func nextScores(_ s: [Int]) -> Set<[Int]> {
        let next = [[s[0] + 1, s[1]], [s[0], s[1] + 1]]
        return Set(next + next.map { [$0[1], $0[0]] })
    }

    private static let words: [Int: [String]] = [
        0: ["ぜろ"], 1: ["いち"], 2: ["に"], 3: ["さん"], 4: ["よん", "よ"], 5: ["ご"],
        6: ["ろく"], 7: ["なな", "しち"], 8: ["はち"], 9: ["きゅう", "く"], 10: ["じゅう"],
    ]

    private static func spoken(_ n: Int) -> [String] {
        if let w = words[n] { return w }
        guard (11...19).contains(n), let ones = words[n - 10] else { return [] }
        return ones.map { "じゅう" + $0 }
    }

    private static func phrases(_ pair: [Int]) -> [[Character]] {
        spoken(pair[0]).flatMap { a in
            spoken(pair[1]).flatMap { b in ["の", "たい"].map { Array(fold(a + $0 + b)) } }
        }
    }

    /// 数字を言い方に直す（「じゆうの8」→「じゆうのはち」）。20以上は1桁ずつ読む（「77」→「なななな」）。
    private static func spellingDigits(_ text: String) -> String {
        var out = "", digits = ""
        func flush() {
            defer { digits = "" }
            guard digits.count <= 2, let n = Int(digits) else {
                out += digits // 桁の多い数はスコアではない
                return
            }
            out += spoken(n).first ?? digits.compactMap { $0.wholeNumberValue }.compactMap { words[$0]?.first }.joined()
        }
        for ch in text {
            if ch.isASCII, ch.isNumber { digits.append(ch) } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }

    /// 認識が取り違えやすい違い（長音・小さい字・濁点）をなくす。「じゅう」と「じゆう」はどちらも「しゆ」になる。
    private static func fold(_ text: String) -> String {
        String(KanaNormalizer.canonical(text).map { folded[$0] ?? $0 })
    }

    private static let folded: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
        "ゃゅょっがぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽ",
        "やゆよつかきくけこさしすせそたちつてとはひふへほはひふへほ"
    ))

    /// 言い終わりに付く「です」「ね」など。
    private static let tails = ["てす", "ね", "て", "と", "か", "た"]

    private static func trimmingTail(_ text: String) -> String {
        guard let tail = tails.first(where: text.hasSuffix), text.count - tail.count >= minLength else { return text }
        return String(text.dropLast(tail.count))
    }

    /// 1文字の違い・抜け・余分だけか。
    /// 短い言い方の1文字違いは数そのものが違う（「やのさん」と「ごのさん」）ので、抜けと余分だけ認める。
    private static func isOneEditApart(_ a: [Character], _ b: [Character]) -> Bool {
        guard abs(a.count - b.count) <= 1, a.count != b.count || a.count > minLength + 1 else { return false }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        let same = zip(short, long).prefix { $0 == $1 }.count
        let rest = short.count == long.count ? short.dropFirst(same + 1) : short.dropFirst(same)
        return Array(rest) == Array(long.dropFirst(same + 1))
    }
}
