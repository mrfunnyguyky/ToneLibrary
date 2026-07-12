import Foundation

struct EmbeddedUser: Codable, Hashable {
    let id: String
    let username: String
    let avatarURL: String?
    let url: String?

    enum CodingKeys: String, CodingKey {
        case id, username, url
        case avatarURL = "avatar_url"
    }
}

struct Tone: Codable, Identifiable, Hashable {
    let id: Int
    let userID: String?
    let user: EmbeddedUser?
    let createdAt: String?
    let updatedAt: String?
    let title: String
    let description: String?
    let gear: String?
    let images: [String]?
    let isPublic: Bool?
    let links: [String]?
    let format: String?
    let license: String?
    let sizes: [JSONValue]?
    let makes: [NamedAPIValue]?
    let tags: [NamedAPIValue]?
    let modelsCount: Int?
    let a1ModelsCount: Int?
    let a2ModelsCount: Int?
    let irsCount: Int?
    let customModelsCount: Int?
    let downloadsCount: Int?
    let favoritesCount: Int?
    let url: String?

    // Compatibility properties used by the existing views and library code.
    var name: String { title }
    var username: String? { user?.username }
    var imageURL: String? { images?.first }

    enum CodingKeys: String, CodingKey {
        case id, user, title, description, gear, images, links, format, license, sizes, makes, tags, url
        case userID = "user_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case isPublic = "is_public"
        case modelsCount = "models_count"
        case a1ModelsCount = "a1_models_count"
        case a2ModelsCount = "a2_models_count"
        case irsCount = "irs_count"
        case customModelsCount = "custom_models_count"
        case downloadsCount = "downloads_count"
        case favoritesCount = "favorites_count"
    }
}

struct NamedAPIValue: Codable, Hashable {
    let id: String?
    let name: String

    enum CodingKeys: String, CodingKey {
        case id, name
    }

    init(from decoder: Decoder) throws {
        if let string = try? decoder.singleValueContainer().decode(String.self) {
            id = nil
            name = string
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)

        if let stringID = try? container.decodeIfPresent(String.self, forKey: .id) {
            id = stringID
        } else if let integerID = try? container.decodeIfPresent(Int.self, forKey: .id) {
            id = String(integerID)
        } else {
            id = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(name, forKey: .name)
    }
}

struct ToneModel: Codable, Identifiable, Hashable {
    let id: Int
    let createdAt: String?
    let updatedAt: String?
    let userID: String?
    let modelURL: String
    let name: String
    let size: JSONValue?
    let toneID: Int
    let architectureVersion: JSONValue?

    enum CodingKeys: String, CodingKey {
        case id, name, size
        case createdAt = "created_at", updatedAt = "updated_at", userID = "user_id"
        case modelURL = "model_url", toneID = "tone_id", architectureVersion = "architecture_version"
    }
}

enum JSONValue: Codable, Hashable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var display: String {
        switch self {
        case .string(let v): return v
        case .number(let v): return v.rounded() == v ? String(Int(v)) : String(v)
        case .bool(let v): return String(v)
        case .object(let v): return v.map { "\($0.key): \($0.value.display)" }.joined(separator: ", ")
        case .array(let v): return v.map(\.display).joined(separator: ", ")
        case .null: return ""
        }
    }
}

struct Page<T: Codable>: Codable {
    let data: [T]
    let page: Int?
    let pageSize: Int?
    let total: Int?
    let totalPages: Int?

    enum CodingKeys: String, CodingKey {
        case data, page, total
        case pageSize = "page_size"
        case totalPages = "total_pages"
    }
}

struct LibraryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var fileName: String
    var filePath: String
    var displayName: String
    var toneID: Int?
    var modelID: Int?
    var creator: String?
    var gear: String?
    var format: String
    var architecture: String?
    var labels: [String]
    var collection: String?
    var notes: String
    var downloadedAt: Date
    var sourceURL: String?

    var url: URL { URL(fileURLWithPath: filePath) }
    var creatorSort: String { creator ?? "" }
    var gearSort: String { gear ?? "" }
    var architectureSort: String { architecture ?? "" }
    var collectionSort: String { collection ?? "" }
}
