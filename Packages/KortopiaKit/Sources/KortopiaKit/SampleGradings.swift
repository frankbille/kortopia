import Foundation

extension SampleData {
    /// The companies and grades as the server has them in December 2026, for previews.
    public static let gradingCompanies: [GradingCompany] = [
        GradingCompany(code: "psa", name: "PSA", numberPattern: "^[0-9]{5,10}$", numberExample: "00000000",
                       page: "https://www.psacard.com/cert/{number}", grades: grades([
            ("10", "10", "Gem Mint"), ("9", "9", "Mint"), ("8.5", "8.5", nil), ("8", "8", "Near Mint-Mint"), ("7.5", "7.5", nil),
            ("7", "7", "Near Mint"), ("6.5", "6.5", nil), ("6", "6", "Excellent-Mint"), ("5.5", "5.5", nil), ("5", "5", "Excellent"),
            ("4.5", "4.5", nil), ("4", "4", "Very Good-Excellent"), ("3.5", "3.5", nil), ("3", "3", "Very Good"), ("2.5", "2.5", nil),
            ("2", "2", "Good"), ("1.5", "1.5", "Fair"), ("1", "1", "Poor"), ("authentic", "Authentic", nil),
            ("authentic-altered", "Authentic Altered", nil)
        ])),
        GradingCompany(code: "cgc", name: "CGC", numberPattern: "^[0-9]{7,13}$", numberExample: "0000000000",
                       page: "https://www.cgccards.com/certlookup/{number}/", grades: grades([
            ("pristine-10", "Pristine 10", nil), ("perfect-10", "Perfect 10", nil), ("10", "10", "Gem Mint"), ("9.5", "9.5", "Mint+"),
            ("9", "9", "Mint"), ("8.5", "8.5", "NM/Mint+"), ("8", "8", "NM/Mint"), ("7.5", "7.5", "Near Mint+"), ("7", "7", "Near Mint"),
            ("6.5", "6.5", "Ex/NM+"), ("6", "6", "Ex/NM"), ("5.5", "5.5", "Excellent+"), ("5", "5", "Excellent"), ("4.5", "4.5", "VG/Ex+"),
            ("4", "4", "VG/Ex"), ("3.5", "3.5", "Very Good+"), ("3", "3", "Very Good"), ("2.5", "2.5", "Good+"), ("2", "2", "Good"),
            ("1.5", "1.5", "Fair"), ("1", "1", "Poor"), ("authentic", "Authentic", nil), ("authentic-altered", "Authentic Altered", nil)
        ])),
        GradingCompany(code: "bgs", name: "BGS", numberPattern: "^[0-9]{5,12}$", numberExample: "0000000000",
                       page: "https://www.beckett.com/grading/card-lookup?item_type=BGS&item_id={number}", grades: grades([
            ("black-label-10", "Black Label 10", "Pristine"), ("pristine-10", "Pristine 10", nil), ("9.5", "9.5", "Gem Mint"), ("9", "9", "Mint"),
            ("8.5", "8.5", "Near Mint-Mint+"), ("8", "8", "Near Mint-Mint"), ("7.5", "7.5", "Near Mint+"), ("7", "7", "Near Mint"),
            ("6.5", "6.5", nil), ("6", "6", "Excellent-Mint"), ("5.5", "5.5", "Excellent+"), ("5", "5", "Excellent"),
            ("4.5", "4.5", "Very Good-Excellent+"), ("4", "4", "Very Good-Excellent"), ("3.5", "3.5", nil), ("3", "3", "Very Good"),
            ("2.5", "2.5", nil), ("2", "2", "Good"), ("1.5", "1.5", nil), ("1", "1", "Poor"), ("authentic", "Authentic", nil),
            ("authentic-altered", "Authentic Altered", nil)
        ])),
        GradingCompany(code: "tag", name: "TAG", numberPattern: "^[A-Z0-9]{6,12}$", numberExample: "A0000000",
                       page: "https://tagd.co/{number}", grades: grades([
            ("pristine-10", "Pristine 10", nil), ("10", "10", "Gem Mint"), ("9", "9", "Mint"), ("8.5", "8.5", nil), ("8", "8", nil),
            ("7.5", "7.5", nil), ("7", "7", nil), ("6.5", "6.5", nil), ("6", "6", nil), ("5.5", "5.5", nil), ("5", "5", nil), ("4.5", "4.5", nil),
            ("4", "4", nil), ("3.5", "3.5", nil), ("3", "3", nil), ("2.5", "2.5", nil), ("2", "2", nil), ("1.5", "1.5", nil), ("1", "1", "Poor"),
            ("authentic", "Authentic", nil)
        ])),
        GradingCompany(code: "ace", name: "ACE", numberPattern: "^[0-9]{4,10}$", numberExample: "000000",
                       page: "https://acegrading.com/cert/{number}", grades: grades([
            ("10", "10", "Gem Mint"), ("9", "9", "Mint"), ("8", "8", "Near Mint - Mint"), ("7", "7", "Near Mint"), ("6", "6", "Excellent - Mint"),
            ("5", "5", "Excellent"), ("4", "4", "Very Good"), ("3", "3", "Good"), ("2", "2", "Fair"), ("1", "1", "Poor"),
            ("authentic", "Authentic", nil)
        ])),
        GradingCompany(code: "ap", name: "AP", numberPattern: "^[0-9]{5,7}$", numberExample: "000000",
                       page: "https://check.apgrading.de/?id={number}", grades: grades([
            ("perfect-10", "Perfect 10", nil), ("10", "10", "Gem Mint"), ("9.5", "9.5", "Mint+"), ("9", "9", "Mint"), ("8.5", "8.5", "NM - Mint"),
            ("8", "8", "NM - Mint"), ("7.5", "7.5", "NM"), ("7", "7", "NM"), ("6.5", "6.5", "EX - Mint"), ("6", "6", "EX - Mint"),
            ("5.5", "5.5", "EX"), ("5", "5", "EX"), ("4.5", "4.5", "VG - EX"), ("4", "4", "VG - EX"), ("3.5", "3.5", "VG"), ("3", "3", "VG"),
            ("2.5", "2.5", "Good"), ("2", "2", "Good"), ("1.5", "1.5", "Poor"), ("1", "1", "Poor"), ("authentic", "Authentic", nil)
        ])),
    ]

    private static func grades(_ list: [(String, String, String?)]) -> [GradingCompany.Grade] {
        list.map { GradingCompany.Grade(code: $0.0, name: $0.1, title: $0.2) }
    }
}
