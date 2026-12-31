import Foundation

/// Facts about the person that do not change with each scan. All are optional.
public struct PersonFacts: Codable, Sendable, Equatable {
    public var birthYear: Int?
    /// Centimetres.
    public var height: Double?

    public static let heights = 100.0...230.0
    /// Kilograms.
    public static let weights = 30.0...300.0

    public init(birthYear: Int? = nil, height: Double? = nil) {
        self.birthYear = birthYear
        self.height = height
    }

    /// Can be one year too high before the birthday.
    public func age(in year: Int) -> Int? { birthYear.map { year - $0 } }

    public enum Comparison: Sendable, Equatable { case fits, tooYoung, olderThanDatabase }

    /// The adults in the database are 18 to 40 years old. Inside this range, age changes the averages by less than 1.3 mm.
    public func comparison(in year: Int) -> Comparison {
        guard let age = age(in: year) else { return .fits }
        return age < 18 ? .tooYoung : age > 40 ? .olderThanDatabase : .fits
    }

    /// Weight change in kilograms that other people start to notice in a face: 1.33 points of body mass index (Re and Rule, 2016; online 2015).
    public var noticeableWeightChange: Double? {
        guard let height, Self.heights.contains(height) else { return nil }
        return 1.33 * (height / 100) * (height / 100)
    }
}

/// Things on the day of a scan that change the skin or the shape for a short time.
public enum ScanCondition: String, CaseIterable, Sendable, Identifiable {
    case wokeUp = "Just woke up", warm = "After sport or a hot shower", cream = "Make-up or new cream"
    case beard = "Beard", dental = "Dental work or treatment", ill = "Swollen or ill"
    public var id: Self { self }
}
