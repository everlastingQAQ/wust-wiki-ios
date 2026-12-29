import Foundation

/// Only project public fields used by the reader. In particular, image URLs
/// from the response are never used as request destinations.
public struct FoodEnvelope<Value: Codable & Sendable>: Codable, Sendable {
    public let data: Value?
    public let error: FoodAPIError?
}

public struct FoodAPIError: Codable, Error, Sendable {
    public let code, message: String?

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        code = fields.text(.code)
        message = fields.text(.message)
    }
}

public struct FoodCanteen: Codable, Sendable, Identifiable {
    public let id, name: String
    public let shortName, description, location: String?

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = fields.identifier(.id)
        shortName = fields.text(.shortName)
        name = fields.text(.name) ?? shortName ?? ""
        description = fields.text(.description)
        location = fields.text(.location)
    }
}

public struct FoodStall: Codable, Sendable, Identifiable {
    public let id, name: String
    public let canteenId, address, category, description, floorName, openTime: String?
    public let rating: Double?

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = fields.identifier(.id)
        name = fields.text(.name) ?? ""
        canteenId = fields.text(.canteenId)
        address = fields.text(.address)
        category = fields.text(.category)
        description = fields.text(.description)
        floorName = fields.text(.floorName)
        openTime = fields.text(.openTime)
        rating = try? fields.decode(Double.self, forKey: .rating)
    }
}

public struct FoodDish: Codable, Sendable, Identifiable {
    public struct Cover: Codable, Sendable {
        public let mediaId: String
    }

    public let id, name: String
    public let stallId, stallName, locationText, description, category, unit: String?
    public let tags: [String]?
    public let price: Decimal?
    public let rating: Double?
    public let cover: Cover?

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = fields.identifier(.id)
        name = fields.text(.name) ?? ""
        stallId = fields.text(.stallId)
        stallName = fields.text(.stallName)
        locationText = fields.text(.locationText)
        description = fields.text(.description)
        category = fields.text(.category)
        unit = fields.text(.unit)
        tags = try? fields.decode([String].self, forKey: .tags)
        if let amount = try? fields.decode(Decimal.self, forKey: .price) {
            price = amount
        } else if let raw = fields.text(.price), raw.wholeMatch(of: /[0-9]{1,6}(\.[0-9]{1,2})?/) != nil {
            price = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        } else {
            price = nil
        }
        rating = try? fields.decode(Double.self, forKey: .rating)
        cover = try? fields.decode(Cover.self, forKey: .cover)
    }
}

private extension KeyedDecodingContainer {
    func text(_ field: Key) -> String? {
        guard let raw = try? decode(String.self, forKey: field) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func identifier(_ field: Key) -> String {
        if let raw = try? decode(String.self, forKey: field) { return raw }
        if let number = try? decode(Int.self, forKey: field) { return String(number) }
        return ""
    }
}
