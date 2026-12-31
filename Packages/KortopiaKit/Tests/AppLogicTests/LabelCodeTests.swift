import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private typealias Found = LabelCode.Found

private func read(_ text: String, chosen: String? = nil, shop: Bool = false, list: GradingList = gradingList) -> Found? {
    LabelCode.read(text, isShopCode: shop, chosen: chosen, list: list)
}

private func moss(_ code: String = "moss", pattern: String = "^M[0-9]{4}$", page: String? = "https://check.moss.example/c/{number}") -> GradingCompany {
    GradingCompany(code: code, name: code, numberPattern: pattern, numberExample: "M0000", page: page, grades: [])
}

struct LabelAddresses {
    @Test(arguments: [
        ("psa", "psacard.com/cert/", "00012345", ""), ("cgc", "cgccards.com/certlookup/", "0000123456", "/"),
        ("bgs", "beckett.com/grading/card-lookup?item_type=BGS&item_id=", "0000123456", ""), ("tag", "tagd.co/", "A0000001", ""),
        ("ace", "acegrading.com/cert/", "000123", ""), ("ap", "check.apgrading.de/?id=", "000123", ""),
    ])
    func eachCompany(company: String, start: String, number: String, end: String) {
        let found = Found(company: company, number: number), more = start.contains("?") ? "&" : "?"
        for text in [
            "https://\(start)\(number)\(end)", "https://www.\(start)\(number)\(end)", "http://\(start)\(number)", "\(start)\(number)",
            "www.\(start)\(number)\(end)", "HTTPS://WWW.\(start.split(separator: "/")[0].uppercased())/\(start.drop { $0 != "/" }.dropFirst())\(number)",
            "https://\(start)\(number)\(end)#top", "https://\(start)\(number)\(end)\(end.isEmpty ? more : "?")utm_source=label&x=1",
            "  https://\(start)\(number)\n",
        ] {
            #expect(read(text) == found, "\(text)")
            #expect(read(text, chosen: "psa") == found, "\(text)")
        }
    }

    @Test func otherShapesOfAKnownHost() {
        #expect(read("https://my.taggrading.com/card/A0000001") == Found(company: "tag", number: "A0000001"))
        #expect(read("my.taggrading.com/card/a0000001") == Found(company: "tag", number: "A0000001"))
        #expect(read("https://psacard.com/cert/00012345/psa") == Found(company: "psa", number: "00012345"))
        #expect(read("https://cgccards.com/cards/view?cert=0000123456") == Found(company: "cgc", number: "0000123456"))
        #expect(read("https://psacard.com/a/00012345/b/00012345") == Found(company: "psa", number: "00012345"))
        #expect(read("https://psacard.com/cert/%30%30%30%31%32") == Found(company: "psa", number: "00012"))
        #expect(read("https://psacard.com./cert/00012345") == Found(company: "psa", number: "00012345"))
    }

    @Test(arguments: [
        "https://psacard.com/a/00012345/b/00054321", "https://psacard.com/cert/", "https://psacard.com/cert/abc", "https://psacard.com",
        "https://tagd.co/pricing", "https://my.taggrading.com/report", "https://my.taggrading.com/pop/report", "tagd.co/pricing",
        "https://psacard.com.evil.example/cert/00012345", "https://psacard.com@evil.example/cert/00012345",
        "https://evil.example@psacard.com/cert/00012345", "https://user:pass@psacard.com/cert/00012345",
        "https://evil.psacard.com/cert/00012345", "https://psacard.co/cert/00012345", "https://psаcard.com/cert/00012345",
        "https://evil.example/psacard.com/cert/00012345", "https://evil.example/?u=https://psacard.com/cert/00012345",
        "https://evil.example\\@psacard.com/cert/00012345", "evil.example/00012345", "ftp://psacard.com/cert/00012345",
        "javascript:alert(00012345)", "mailto:00012345@psacard.com", "tel:00012345", "WIFI:S:00012345;T:WPA;;",
        "BEGIN:VCARD\nVERSION:3.0\nTEL:00012345\nEND:VCARD", "psacard.com:00012345", "https://psacard.com/cert/000 12345",
        "00012345\n00054321", "🙂", "https://psacard.com/cert/🙂", "", "   ", "００００１２３４", "٠٠٠١٢٣٤٥",
        "https://psacard.com/cert/００００１２３４", "PSA", "ABCDEFGH",
    ])
    func notFromAGradingCompany(text: String) {
        #expect(read(text) == nil)
    }

    @Test func tooLong() {
        #expect(read("https://psacard.com/cert/00012345?x=" + String(repeating: "a", count: 2000)) == nil)
    }

    @Test func theExtraHostCountsOnlyWithItsCompanyInTheList() {
        let list = GradingList(companies: SampleData.gradingCompanies.filter { $0.code != "tag" })
        #expect(read("https://my.taggrading.com/card/A0000001", list: list) == nil)
        #expect(read("https://tagd.co/A0000001", list: list) == nil)
    }

    @Test func aCompanyThatCameLaterAndOneWithoutAPage() {
        let list = GradingList(companies: [moss(), moss("bare", pattern: "^B[0-9]{4}$", page: nil)])
        #expect(read("https://check.moss.example/c/m0001", list: list) == Found(company: "moss", number: "M0001"))
        #expect(read("https://check.moss.example/c/B0001", list: list) == nil)
        #expect(read("b0001", list: list) == Found(company: nil, number: "B0001"))
        #expect(read("B0001", chosen: "bare", list: list) == Found(company: "bare", number: "B0001"))
        #expect(read("https://bare.example/B0001", list: list) == nil)
    }

    @Test func aHostOfSeveralCompanies() {
        let page = "https://one.example/c/{number}"
        let list = GradingList(companies: [moss(page: page), moss("fern", pattern: "^F[0-9]{4}$", page: page),
                                           moss("reed", pattern: "^M[0-9]{4}$", page: page)])
        #expect(read("https://one.example/c/F0001", list: list) == Found(company: "fern", number: "F0001"))
        #expect(read("https://one.example/c/M0001", list: list) == Found(company: nil, number: "M0001"))
        #expect(read("https://one.example/?a=F0001&b=M0001", list: list) == nil)
    }
}

struct LabelNumbers {
    @Test func aBareNumberNeverSaysTheCompany() {
        #expect(read("00012345") == Found(company: nil, number: "00012345"))
        // Only TAG takes it, and still.
        #expect(read("a000 0001") == Found(company: nil, number: "A0000001"))
        #expect(read("0001") == Found(company: nil, number: "0001"))
        #expect(read("001") == nil)
    }

    @Test func withAChosenCompanyItHasToFit() {
        #expect(read(" 000 123 45 ", chosen: "psa") == Found(company: "psa", number: "00012345"))
        #expect(read("0001", chosen: "psa") == nil)
        #expect(read("A0000001", chosen: "psa") == nil)
        #expect(read("a0000001", chosen: "tag") == Found(company: "tag", number: "A0000001"))
        // Not in the list: as without one.
        #expect(read("00012345", chosen: "moss") == Found(company: nil, number: "00012345"))
    }

    @Test func shopCodes() {
        #expect(read("4006381333931", shop: true) == nil)
        #expect(read("00012345", chosen: "psa", shop: true) == nil)
    }
}

struct LabelReading {
    private func bar(_ text: String) -> LabelReader.Seen { .init(text: text, isShopCode: false, isTwoDimensional: false) }
    private func square(_ text: String) -> LabelReader.Seen { .init(text: text, isShopCode: false, isTwoDimensional: true) }

    private func see(_ frames: [[LabelReader.Seen]], chosen: String? = nil) -> [LabelReader.Outcome?] {
        var reader = LabelReader()
        return frames.map { reader.see($0, chosen: chosen, list: gradingList) }
    }

    private let number = LabelReader.Outcome.found(.init(company: nil, number: "00012345"))

    @Test func aBarCodeCountsTheThirdTimeInARow() {
        let one = bar("00012345")
        #expect(see([[one], [one], [one]]) == [nil, nil, number])
        #expect(see([[one], [], [one], [], [], [one]]) == [nil, nil, nil, nil, nil, number])
        #expect(see([[one], [one], [bar("00054321")], [one], [one], [one]]) == [nil, nil, nil, nil, nil, number])
    }

    @Test func aSquareCodeAtOnce() {
        #expect(see([[square("https://psacard.com/cert/00012345")]]) == [.found(.init(company: "psa", number: "00012345"))])
        #expect(see([[square("00012345")]], chosen: "psa") == [.found(.init(company: "psa", number: "00012345"))])
    }

    @Test func anAddressBeforeABareNumber() {
        let both = [square("00054321"), square("https://psacard.com/cert/00012345")]
        #expect(see([both]) == [.found(.init(company: "psa", number: "00012345"))])
        #expect(see([both.reversed()]) == [.found(.init(company: "psa", number: "00012345"))])
    }

    @Test func twoNumbersSayNothing() {
        #expect(see([[square("00012345"), square("00054321")]]) == [nil])
        #expect(see([[square("https://psacard.com/cert/00012345"), square("https://psacard.com/cert/00054321")]]) == [nil])
        #expect(see([[square("00012345"), square("0001 2345")]]) == [number])
    }

    @Test func notUnderstoodOnceUntilSomethingElse() {
        let web = square("https://example.com/00012345"), other = square("WIFI:S:x;;")
        #expect(see([[web], [web], [], [web], [other], [web]]) == [.notUnderstood, nil, nil, nil, .notUnderstood, .notUnderstood])
        #expect(see([[web], [square("00012345")], [web]]) == [.notUnderstood, number, .notUnderstood])
        let shop = LabelReader.Seen(text: "4006381333931", isShopCode: true, isTwoDimensional: false)
        #expect(see([[shop], [shop], [shop], [shop]]) == [nil, nil, .notUnderstood, nil])
    }

    @Test func nothingIsSaidWhileSomethingThereIsUnderstoodOrMayBe() {
        let web = square("https://example.com/")
        #expect(see([[web, square("00012345")]]) == [number])
        #expect(see([[web, bar("00012345")]]) == [nil])
    }
}
