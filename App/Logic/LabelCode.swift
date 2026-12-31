import Foundation
import KortopiaKit

/// What a code on the label of a graded card says. Only a number, and maybe whose it is, is ever taken from it: the address is never kept or
/// opened.
enum LabelCode {
    struct Found: Equatable {
        /// Nil: the code doesn't say.
        let company: String?
        let number: String
    }

    /// Nil: it isn't from a grading company.
    /// - Parameters:
    ///   - isShopCode: EAN or UPC, which shops use.
    ///   - chosen: the company that the user has chosen.
    static func read(_ text: String, isShopCode: Bool, chosen: String?, list: GradingList) -> Found? {
        understand(text, isShopCode: isShopCode, chosen: chosen, list: list)?.found
    }

    static func understand(_ text: String, isShopCode: Bool, chosen: String?, list: GradingList) -> (found: Found, isAddress: Bool)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isShopCode, !text.isEmpty, text.count <= 2000, !text.contains(where: \.isNewline) else { return nil }
        let start = String(text.prefix { $0 != "/" && $0 != "?" })
        if start.count < text.count, hosts(list)[normalised(start)] != nil {
            return address("https://" + text, list).map { ($0, true) }
        }
        if let scheme = text.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):/)?.1 {
            return ["http", "https"].contains(scheme.lowercased()) ? address(text, list).map { ($0, true) } : nil
        }
        let number = GradingCompany.clean(text)
        if let company = chosen.flatMap({ list[$0] }) {
            return company.accepts(number) ? (Found(company: company.code, number: number), false) : nil
        }
        // A number alone never says whose it is: many fit more than one.
        return hasDigit(number) && list.companies.contains { $0.accepts(number) } ? (Found(company: nil, number: number), false) : nil
    }

    /// Hosts that a company's codes lead to, beside that of its page.
    private static let otherHosts = ["tag": ["my.taggrading.com"]]

    /// The companies by the hosts of their addresses.
    private static func hosts(_ list: GradingList) -> [String: [GradingCompany]] {
        var hosts: [String: [GradingCompany]] = [:]
        for company in list.companies {
            let page = company.page.flatMap(template)?.host
            for host in Set(([page].compactMap(\.self) + (otherHosts[company.code] ?? [])).map(normalised)) {
                hosts[host, default: []].append(company)
            }
        }
        return hosts
    }

    private static func normalised(_ host: String) -> String {
        var host = host.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    private static let place = "NUMBERPLACE"

    private static func template(_ page: String) -> URLComponents? {
        URLComponents(string: page.replacingOccurrences(of: "{number}", with: place))
    }

    private static func address(_ text: String, _ list: GradingList) -> Found? {
        // Nothing before the host and nothing that is read in more than one way: "psacard.com@somebody.else" is somebody else's.
        guard !text.contains("\\"), !text.contains(where: \.isWhitespace), let address = URLComponents(string: text), address.user == nil,
              address.password == nil, let host = address.percentEncodedHost, host.allSatisfy(\.isASCII)
        else { return nil }
        let fitting = (hosts(list)[normalised(host)] ?? []).compactMap { company in
            number(of: company, in: address).map { (company: company.code, number: $0) }
        }
        guard let first = fitting.first, fitting.allSatisfy({ $0.number == first.number }) else { return nil }
        return Found(company: fitting.count == 1 ? first.company : nil, number: first.number)
    }

    private static func number(of company: GradingCompany, in address: URLComponents) -> String? {
        func parts(_ address: URLComponents) -> [String] { address.percentEncodedPath.split(separator: "/").map(String.init) }
        func decoded(_ part: String) -> String { GradingCompany.clean(part.removingPercentEncoding ?? "") }
        func number(_ part: String) -> String? {
            let part = decoded(part)
            // A digit, so that a word such as "pricing" isn't taken for a number.
            return hasDigit(part) && company.accepts(part) ? part : nil
        }
        let path = parts(address), query = address.percentEncodedQueryItems ?? []
        // Shaped as the company's page: what is in the number's place counts, and nothing else.
        if let page = company.page.flatMap(template) {
            let wanted = parts(page)
            if wanted.count == path.count, zip(wanted, path).allSatisfy({ $0 == place || $0.lowercased() == $1.lowercased() }) {
                if let index = wanted.firstIndex(of: place) { return number(path[index]) }
                if let name = page.percentEncodedQueryItems?.first(where: { $0.value == place })?.name,
                   let item = query.first(where: { $0.name == name }) {
                    return item.value.flatMap(number)
                }
            }
        }
        let found = Set((path + query.compactMap(\.value)).compactMap(number))
        return found.count == 1 ? found.first : nil
    }

    private static func hasDigit(_ text: String) -> Bool { text.contains { $0.isASCII && $0.isNumber } }
}

/// What the camera sees of codes over time.
struct LabelReader {
    struct Seen: Equatable {
        let text: String
        let isShopCode, isTwoDimensional: Bool
    }

    enum Outcome: Equatable {
        case found(LabelCode.Found)
        case notUnderstood
    }

    /// A bar code can be misread, so it has to be read this many times in a row.
    static let sightings = 3

    /// How many times in a row each code has been seen. A frame without any says nothing.
    private var seen: [String: Int] = [:]
    /// Said already, and not again while it is all that is seen.
    private var rejected: Set<String> = []

    mutating func see(_ codes: [Seen], chosen: String?, list: GradingList) -> Outcome? {
        guard !codes.isEmpty else { return nil }
        let texts = Set(codes.map(\.text))
        seen = Dictionary(uniqueKeysWithValues: texts.map { ($0, (seen[$0] ?? 0) + 1) })
        if !rejected.isSubset(of: texts) || !texts.isSubset(of: rejected) { rejected = [] }

        let read = codes.map { code in
            (sure: code.isTwoDimensional || seen[code.text]! >= Self.sightings,
             what: LabelCode.understand(code.text, isShopCode: code.isShopCode, chosen: chosen, list: list))
        }
        var sure = read.filter(\.sure).compactMap(\.what)
        if sure.contains(where: \.isAddress) { sure.removeAll { !$0.isAddress } }
        if let first = sure.first?.found {
            guard sure.allSatisfy({ $0.found.number == first.number }) else { return nil }
            return .found(sure.first { $0.found.company != nil }?.found ?? first)
        }
        guard read.allSatisfy({ $0.what == nil }), read.contains(where: \.sure), rejected.isEmpty else { return nil }
        rejected = texts
        return .notUnderstood
    }
}
