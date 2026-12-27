import CoreGraphics

/// Turns the text found in a card's bottom-left corner into numbers: "12/198", or "SVP 45" on promos and energies.
enum CardNumberParser {
    struct Line {
        /// The reader's best guesses for one piece of text, best first.
        var strings: [String]
        var box: CGRect
    }

    static func numbers(in texts: [Line]) -> [String] {
        var found: [String] = []
        func add(_ s: String) { if !found.contains(s) { found.append(s) } }
        for (i, o) in texts.enumerated() {
            for t in o.strings {
                for m in t.matches(of: #/(\d{3})\s*[/|]\s*(\d{2,3})/#) {
                    if let n = Int(m.1), let total = Int(m.2) { add("\(n)/\(total)") }
                }
            }
            // The boxed code and the number next to it usually come back as separate pieces.
            guard let code = o.strings.lazy.compactMap({ $0.firstMatch(of: #/(SVP|MEP|SVE|MEE)(?:\W*E?N)?(.*)/#) }).first else { continue }
            let line = o.box
            let right = texts.enumerated()
                .filter { $0.offset != i && $0.element.box.minX > line.midX && abs($0.element.box.midY - line.midY) < line.height }
                .min { $0.element.box.minX < $1.element.box.minX }?.element
            for rest in [String(code.2)] + (right?.strings ?? []) {
                if let m = rest.firstMatch(of: #/^\W*(\d{3})(?!\d|\s*[/|])/#), let n = Int(m.1) { add("\(code.1) \(n)") }
            }
        }
        return found
    }
}
