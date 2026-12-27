import Foundation

/// The JSON the server reads and writes. Times are whole milliseconds.
enum Wire {
    struct SaveRecipe: Encodable {
        struct Version: Encodable {
            var id: UUID
            var parentId: UUID?
            var schema: Int
            var content: RecipeContent
            var reason: String?
            var createdAt: Int
        }

        struct Source: Encodable {
            var recipeId: UUID
            var versionId: UUID
        }

        let type = "recipe.save"
        var id: UUID
        var recipeId: UUID
        var version: Version
        var forkedFrom: Source?
    }

    struct RecipeCommand: Encodable {
        enum Kind: String, Encodable {
            case delete = "recipe.delete"
            case restore = "recipe.restore"
        }

        var type: Kind
        var id: UUID
        var recipeId: UUID
    }

    /// Puts one of their own recipes in the household's cookbook, or takes it out.
    struct SetAtHome: Encodable {
        let type = "recipe.home"
        var id: UUID
        var recipeId: UUID
        var home: Bool
    }

    struct SaveMeal: Encodable {
        let type = "meal.save"
        var id: UUID
        var mealId: UUID
        var schema: Int
        var photoId: UUID?
        var content: MealContent
        var updatedAt: Int
    }

    struct DeleteMeal: Encodable {
        let type = "meal.delete"
        var id: UUID
        var mealId: UUID
    }

    /// A small record that stands on its own: something to buy, or a planned meal. The last change wins.
    struct SaveEntry<Content: Encodable>: Encodable {
        /// "grocery.save" or "plan.save"
        var type: String
        var id: UUID
        var entryId: UUID
        var schema: Int
        var content: Content
        var updatedAt: Int
    }

    struct DeleteEntry: Encodable {
        let type = "entry.delete"
        var id: UUID
        var entryId: UUID
    }

    enum EntryType: String, Codable { case grocery, plan }

    struct GroceryContent: Codable {
        var name: String
        var amount: String
        var aisle: Aisle
        var checked: Bool
        var recipeId: UUID?
        var recipeTitle: String?
        var planId: UUID?
        var addedAt: Int
        var checkedAt: Int?
        var apart: Bool?
        // Written by the server, which knows who sent it.
        var addedBy: UUID?
        var changedBy: UUID?
        var checkedBy: UUID?
    }

    struct PlanContent: Codable {
        var day: Day
        var recipeId: UUID?
        var title: String
        var servings: Int?
        var groceriesAdded: Bool
        var cookId: UUID?
        var cookedBy: UUID?
    }

    struct MealContent: Codable {
        var recipeId: UUID?
        var versionId: UUID?
        var title: String
        var cookedAt: Int
        var stars: Int?
        var note: String
        var crop: PhotoCrop?
        var rim: Rim
        var hidden: Bool?
        var audience: String?
        var caption: String?
    }

    struct PushReply: Decodable {
        struct Result: Decodable {
            enum Status: String, Decodable { case applied, conflict, rejected }

            var id: UUID
            var status: Status
            var code: String?
        }

        var epoch: String
        var results: [Result]
    }

    struct PullReply: Decodable {
        var epoch: String
        var cursor: Int
        var more: Bool
        var items: [Item]
    }

    enum Item: Decodable {
        case recipe(Recipe)
        case version(Version)
        case meal(Meal)
        case photo(Photo)
        case publication(Publication)
        case entry(Entry)
        /// From a newer server. Ignored; the next app version pulls everything again.
        case unknown

        private enum Key: CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            switch try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .kind) {
            case "recipe": self = .recipe(try Recipe(from: decoder))
            case "version": self = .version(try Version(from: decoder))
            case "meal": self = .meal(try Meal(from: decoder))
            case "photo": self = .photo(try Photo(from: decoder))
            case "publication": self = .publication(try Publication(from: decoder))
            case "entry": self = try Entry(reading: decoder).map { .entry($0) } ?? .unknown
            default: self = .unknown
            }
        }
    }

    struct Recipe: Decodable {
        var id: UUID
        var versionId: UUID
        var forkedRecipeId: UUID?
        var forkedVersionId: UUID?
        var forkedName: String?
        /// The recipe at home that this one was copied from when somebody left.
        var copiedFrom: UUID?
        var createdAt: Int
        var updatedAt: Int
        var deletedAt: Int?
    }

    struct Version: Decodable {
        var id: UUID
        var recipeId: UUID
        var parentId: UUID?
        var schema: Int
        var content: RecipeContent
        var reason: String?
        var createdAt: Int
        var authorId: UUID?
        var authorName: String?
    }

    struct Meal: Decodable {
        var id: UUID
        var photoId: UUID?
        var schema: Int
        /// Nothing once a deleted meal has been erased.
        var content: MealContent?
        var updatedAt: Int
        var deletedAt: Int?
        /// Who sees it now, as far as the server is. Nothing when nobody else does.
        var shareState: String?
        var refusal: String?

        private enum CodingKeys: CodingKey {
            case id, photoId, schema, content, updatedAt, deletedAt, shareState, refusal
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            photoId = try values.decodeIfPresent(UUID.self, forKey: .photoId)
            schema = try values.decode(Int.self, forKey: .schema)
            content = try? values.decode(MealContent.self, forKey: .content)
            updatedAt = try values.decode(Int.self, forKey: .updatedAt)
            deletedAt = try values.decodeIfPresent(Int.self, forKey: .deletedAt)
            shareState = try values.decodeIfPresent(String.self, forKey: .shareState)
            refusal = try values.decodeIfPresent(String.self, forKey: .refusal)
        }
    }

    struct Entry {
        enum Content {
            case grocery(GroceryContent)
            case plan(PlanContent)
            /// A deleted one is emptied after a while.
            case erased
        }

        var id: UUID
        var schema: Int
        var content: Content
        var updatedAt: Int
        var deletedAt: Int?

        private enum CodingKeys: CodingKey { case id, type, schema, content, updatedAt, deletedAt }

        /// Nothing for a type that only a newer app knows.
        init?(reading decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard let type = EntryType(rawValue: try values.decode(String.self, forKey: .type)) else { return nil }
            id = try values.decode(UUID.self, forKey: .id)
            schema = try values.decode(Int.self, forKey: .schema)
            updatedAt = try values.decode(Int.self, forKey: .updatedAt)
            deletedAt = try values.decodeIfPresent(Int.self, forKey: .deletedAt)
            switch type {
            case .grocery:
                content = (try? values.decode(GroceryContent.self, forKey: .content)).map { .grocery($0) } ?? .erased
            case .plan:
                content = (try? values.decode(PlanContent.self, forKey: .content)).map { .plan($0) } ?? .erased
            }
        }
    }

    struct Photo: Decodable {
        var id: UUID
        var ready: Int
    }

    struct Publication: Decodable {
        var id: UUID
        var state: String
        var refusal: String?
        var liveVersionId: UUID?
        var livePhotoId: UUID?
        var hidden: Int
    }
}

// MARK: - What a household shares

extension Wire {
    struct HomeReply: Decodable {
        var epoch: String
        /// Nothing when this person isn't in one, or not any more.
        var household: Household?
        var cursor: Int
        var more: Bool
        var items: [HomeItem]
    }

    struct Household: Decodable {
        var id: UUID
        var name: String
        var tableSize: Int?
        var startedBy: UUID
    }

    enum HomeItem: Decodable {
        case person(HomePerson)
        case version(Version)
        case recipe(HomeRecipe)
        case plate(Plate)
        case entry(Entry)
        case unknown

        private enum Key: CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            switch try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .kind) {
            case "person": self = .person(try HomePerson(from: decoder))
            case "version": self = .version(try Version(from: decoder))
            case "recipe": self = .recipe(try HomeRecipe(from: decoder))
            case "plate": self = .plate(try Plate(from: decoder))
            case "entry": self = try Entry(reading: decoder).map { .entry($0) } ?? .unknown
            default: self = .unknown
            }
        }
    }

    struct HomePerson: Decodable {
        var id: UUID
        var name: String?
        var showsPlates: Int
        var joinedAt: Int
        var leftAt: Int?
    }

    /// A recipe in the cookbook. Once it was taken out, only `removedAt` and what replaced it are said.
    struct HomeRecipe: Decodable {
        var id: UUID
        var ownerId: UUID?
        var versionId: UUID?
        var createdAt: Int?
        var updatedAt: Int?
        var removedAt: Int?
        var replacedBy: UUID?
    }

    struct Plate: Decodable {
        var id: UUID
        var userId: UUID
        var recipeId: UUID
        var photoId: UUID?
        var crop: PhotoCrop?
        var title: String
        var cookedAt: Int
        var removedAt: Int?
    }
}

extension Date {
    var milliseconds: Int { Int((timeIntervalSince1970 * 1000).rounded()) }
    init(milliseconds: Int) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
}
