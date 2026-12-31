#if DEBUG
import CardScanner
import CoreImage

/// Cards as the recogniser would have seen them, through `ScanPipeline.decide`, so that they are saved and shown like real ones. For a simulator,
/// where Vision doesn't work. `ids` are those of `-seen`.
enum DebugSeen {
    static func run(_ ids: String, index: @escaping @Sendable () -> CardIndex?, into pipeline: ScanPipeline) {
        let items = ids.split(separator: ",").map { Item(String($0)) }
        Task.detached {
            // On a new install the cards are still on their way.
            var found: CardIndex?
            for _ in 0..<60 {
                if let index = index(), items.allSatisfy({ $0.ids.allSatisfy { index.card(id: $0) != nil } }) {
                    found = index
                    break
                }
                try? await Task.sleep(for: .seconds(2))
            }
            guard let index = found else { return print("SEEN not all of these cards are there: \(ids)") }
            for (number, item) in items.enumerated() {
                // A question waits for its answer, and nothing is seen while the scanner isn't what the user sees.
                while await busy(pipeline) { try? await Task.sleep(for: .milliseconds(500)) }
                feed(item, number: number, index: index, into: pipeline)
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private nonisolated struct Item: Sendable {
        enum Kind: Sendable { case found, gaveUp, asked, knownPicture }
        let kind: Kind
        /// None for `gave-up`.
        let ids: [String]

        init(_ text: String) {
            if text == "gave-up" {
                (kind, ids) = (.gaveUp, [])
            } else if text.hasPrefix("ask:") {
                (kind, ids) = (.asked, text.dropFirst(4).split(separator: "+").map { Self.full(String($0)) })
            } else if text.hasPrefix("picture:") {
                (kind, ids) = (.knownPicture, [Self.full(String(text.dropFirst(8)))])
            } else {
                (kind, ids) = (.found, [Self.full(text)])
            }
        }

        /// As `DebugScreens.id`: the language can be left out when it is English.
        private static func full(_ text: String) -> String { text.contains("/") ? text : "en/\(text)" }
    }

    private nonisolated static func busy(_ pipeline: ScanPipeline) async -> Bool {
        await withCheckedContinuation { done in pipeline.queue.async { done.resume(returning: pipeline.asking || !pipeline.active) } }
    }

    private nonisolated static func feed(_ item: Item, number: Int, index: CardIndex, into pipeline: ScanPipeline) {
        let wanted = item.ids.compactMap { index.card(id: $0) }
        // Others that it could also have been.
        let others = Array(index.cards.lazy.filter { !item.ids.contains($0.id) }.prefix(3))
        guard others.count == 3 else { return }
        let top = wanted.first ?? others[0], rest = others.filter { $0.id != top.id }
        var result: FrameResult
        let frames: Int
        switch item.kind {
        case .found:
            result = FrameResult(candidates: [Candidate(card: top, similarity: 0.83), Candidate(card: rest[0], similarity: 0.71),
                                              Candidate(card: rest[1], similarity: 0.64)],
                                 printed: top.printed.map { [$0] } ?? [], confirmed: top)
            frames = 1
        case .gaveUp:
            result = FrameResult(candidates: [Candidate(card: top, similarity: 0.65), Candidate(card: rest[0], similarity: 0.57),
                                              Candidate(card: rest[1], similarity: 0.5)])
            frames = 10
        case .asked:
            guard wanted.count == 2 else { return }
            result = FrameResult(candidates: [Candidate(card: wanted[0], similarity: 0.83), Candidate(card: wanted[1], similarity: 0.81),
                                              Candidate(card: others[0], similarity: 0.64)])
            frames = 12
        case .knownPicture:
            result = FrameResult(printed: ["7/9"])
            (result.foreign, result.script, result.samePicture) = (true, .simplified, [Candidate(card: top, similarity: 0.91)])
            frames = 15
        }
        // Another card than the one before, which would count as still being there.
        let gone = FrameResult(candidates: [Candidate(card: rest[0], similarity: 0.3)])
        let colours = [CIColor.blue, .green, .red, .yellow, .cyan, .magenta, .gray]
        let picture = CIImage(color: colours[number % colours.count]).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
        pipeline.queue.async { [result] in
            func see(_ result: FrameResult, _ times: Int) {
                for _ in 0..<times { pipeline.decide(result, frame: picture, numberOnly: [:], setSizes: []) }
            }
            // The card before is taken away, so that this is a scan of its own.
            see(gone, 10)
            see(result, frames)
            if item.kind == .gaveUp || item.kind == .knownPicture { see(gone, 10) }
        }
    }
}
#endif
