import CoreGraphics

/// Turns the text found in a bottom corner of a card into numbers: "12/198", "60a/122", "TG1/TG30", "SL1", or a code
/// and number on promos and energies ("SVP 45", "SWSH 1").
enum CardNumberParser {
    struct Line {
        /// The reader's best guesses for one piece of text, best first.
        var strings: [String]
        var box: CGRect
    }

    /// What was read: every number, and the ones with four digits before the line, as Gem Packs print them ("2607/07").
    struct Read {
        var all: [String] = []
        /// Both forms of each such number: "2607/7" and the bare "2607".
        var gemPack: [String] = []
    }

    // Each starts with what may not come before, so that the end of a longer word or number isn't taken for a number.
    // The after-guard refuses a digit and "th": "001/30th-P" is a promo number, not "1/30", but "012/198RR" is "12/198".
    nonisolated(unsafe) private static let plain = #/(?:^|[^A-Za-z0-9.\/])(\d{1,3})([ab])?\s*[\/|]\s*(\d{1,3})(?!\d|[Tt][Hh])/#
    /// Gem Pack sets print four digits before the line and two after, as "2607/07".
    nonisolated(unsafe) private static let gemPack = #/(?:^|[^A-Za-z0-9.\/])(\d{4})[\/|](\d{2})(?!\d)/#
    nonisolated(unsafe) private static let lettered = #/(?:^|[^A-Za-z0-9])(TG|GG|SV|RC|H)(\d{1,3})\s*[\/|]\s*(TG|GG|SV|RC|H)(\d{1,3})(?!\d)/#
    nonisolated(unsafe) private static let asianPromo = #/(?:^|[^A-Za-z0-9])(\d{3})\s*[\/|]\s*(SV|SM|M|S|30th)-?P(?![A-Za-z0-9])/#
    nonisolated(unsafe) private static let letters = #/(?:^|[^A-Za-z0-9])(SL|SH|AR|RT)(\d{1,2})(?![A-Za-z0-9]|\s*[\/|])/#
    nonisolated(unsafe) private static let promo = #/(?:^|[^A-Za-z0-9])(SWSH|HGSS|SM|XY|BW|DP)\s?(\d{2,3})([ab])?(?![A-Za-z0-9]|\s*[\/|])/#

    static func numbers(in texts: [Line]) -> Read {
        var found = Read()
        func add(_ s: String, gemPack: Bool = false) {
            if !found.all.contains(s) { found.all.append(s) }
            if gemPack && !found.gemPack.contains(s) { found.gemPack.append(s) }
        }
        for (i, o) in texts.enumerated() {
            for t in o.strings where t.utf8.contains(where: { (48...57).contains($0) }) {
                // Each form is only looked for where it can be: the matching is slow, and runs on every frame.
                if t.contains("/") || t.contains("|") {
                    for m in t.matches(of: plain) {
                        if let n = Int(m.1), let total = Int(m.3) { add("\(n)\(m.2.map(String.init) ?? "")/\(total)") }
                    }
                    for m in t.matches(of: gemPack) {
                        // Both the full number and the bare four digits can be what the card is filed under.
                        if let n = Int(m.1), let total = Int(m.2) {
                            add("\(n)/\(total)", gemPack: true)
                            add("\(n)", gemPack: true)
                        }
                    }
                    for m in t.matches(of: asianPromo) {
                        if let n = Int(m.1) { add("\(n)/\(m.2)-P") }
                    }
                    for m in t.matches(of: lettered) where m.1 == m.3 {
                        if let n = Int(m.2), let total = Int(m.4) { add("\(m.1)\(n)/\(m.3)\(total)") }
                    }
                }
                if ["SL", "SH", "AR", "RT"].contains(where: t.contains) {
                    for m in t.matches(of: letters) {
                        if let n = Int(m.2) { add("\(m.1)\(n)") }
                    }
                }
                if ["SWSH", "HGSS", "SM", "XY", "BW", "DP"].contains(where: t.contains) {
                    for m in t.matches(of: promo) {
                        if let n = Int(m.2) { add("\(m.1) \(n)\(m.3.map(String.init) ?? "")") }
                    }
                }
            }
            // The boxed code and the number next to it usually come back as separate pieces.
            guard let code = o.strings.lazy.compactMap({ $0.firstMatch(of: #/(SVP|MEP|SVE|MEE)(?:\W*E?N)?(.*)/#) }).first else { continue }
            let line = o.box
            let right = texts.enumerated()
                .filter { $0.offset != i && $0.element.box.minX > line.midX && abs($0.element.box.midY - line.midY) < line.height }
                .min { $0.element.box.minX < $1.element.box.minX }?.element
            for rest in [String(code.2)] + (right?.strings ?? []) {
                if let m = rest.firstMatch(of: #/^\W*(\d{3})(?!\d|\s*[\/|])/#), let n = Int(m.1) { add("\(code.1) \(n)") }
            }
        }
        return found
    }
}
