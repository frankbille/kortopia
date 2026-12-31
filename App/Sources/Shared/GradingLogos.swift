import Foundation
import SwiftUI

/// The grading companies' logos, copied into the app at build time from the shared folder when they are there.
/// Where a company has no logo, the label writes the company's name as text instead.
@MainActor
enum GradingLogos {
    /// The logo for a company's code, such as `psa`, or nil when there is none, also when logos are turned off (`-no-logos`).
    /// Each code is looked up once and kept, nil included, so a missing logo is only looked for once.
    static func image(forCode code: String) -> Image? {
        // A kept entry is returned as it is, nil included: only a code that wasn't looked up is loaded.
        if let found = cache[code] { return found }
        let loaded = load(code)
        cache[code] = loaded
        return loaded
    }

    private static var cache: [String: Image?] = [:]

    private static func load(_ code: String) -> Image? {
        guard !DebugLaunch.noLogos,
              let url = Bundle.main.url(forResource: code, withExtension: "png", subdirectory: "grading-logos"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: image)
    }
}
