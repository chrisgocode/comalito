import Foundation

/// Where a recipe is read from when nobody tells it: a page, a photo, a video, or words from another app.
public struct RecipeSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case link, photo, video, words
    }

    public var kind: Kind
    /// The page it came from.
    public var url: URL?
    /// What was already read: a page that Safari shared, or the text shown in a video.
    var page: RecipePage?
    /// Where the cook has the recipe for people who pay, or seems to. Comal links to it and never copies it.
    public internal(set) var cooksPage: URL?
    var seen: String?

    /// `page` is what Safari shared, if it did.
    public static func link(_ url: URL, page: RecipePage? = nil) -> RecipeSource {
        RecipeSource(kind: .link, url: url, page: page)
    }

    public static var photo: RecipeSource { RecipeSource(kind: .photo) }
    public static var video: RecipeSource { RecipeSource(kind: .video) }
    public static func words(_ text: String) -> RecipeSource { RecipeSource(kind: .words, seen: text) }

    /// Text from another app: often only a link with a sentence around it, sometimes a whole recipe.
    public static func shared(_ text: String) -> RecipeSource {
        guard let url = link(in: text) else { return .words(text) }
        let isMostlyLink = text.count - url.absoluteString.count < 200
        return isMostlyLink ? .link(url) : RecipeSource(kind: .words, url: url, seen: text)
    }

    init(kind: Kind, url: URL? = nil, page: RecipePage? = nil, seen: String? = nil) {
        self.kind = kind
        self.url = url
        self.page = page
        self.seen = seen
    }

    /// "recipetineats.com", for showing where it came from.
    public var site: String? { url.flatMap(Self.site) }

    public static func site(of url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        for prefix in ["www.", "m.", "vm.", "vt."] where host.hasPrefix(prefix) {
            return String(host.dropFirst(prefix.count))
        }
        return host
    }

    /// The first web address in some text. Apps often share one inside a sentence.
    public static func link(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.lazy.compactMap(\.url).first { ["http", "https"].contains($0.scheme?.lowercased()) }
    }
}

/// What `ReadPage.js` found on a page.
public struct RecipePage: Codable, Hashable, Sendable {
    var url: String
    var title: String
    var site: String
    var caption: String
    /// A video's subtitles.
    var spoken: String
    /// What the cook wrote under it themselves. Many put the recipe there.
    var comments: String?
    /// The file the page plays, if it says so.
    var video: String?
    /// What the site needs to give that file.
    var cookies: String?
    /// Small pictures from the video, for sites that don't say where the file is.
    var previews: Previews?
    /// The cook's own page on the site, for "link in bio".
    var profile: String?
    var about: String
    /// The page's own description of itself for search engines, as JSON.
    var data: [String]
    var ingredients: [String]
    var steps: [String]
    var text: String

    init(
        url: String = "",
        title: String = "",
        site: String = "",
        caption: String = "",
        spoken: String = "",
        comments: String? = nil,
        video: String? = nil,
        previews: Previews? = nil,
        profile: String? = nil,
        about: String = "",
        data: [String] = [],
        ingredients: [String] = [],
        steps: [String] = [],
        text: String = ""
    ) {
        self.url = url
        self.title = title
        self.site = site
        self.caption = caption
        self.spoken = spoken
        self.comments = comments
        self.video = video
        self.previews = previews
        self.profile = profile
        self.about = about
        self.data = data
        self.ingredients = ingredients
        self.steps = steps
        self.text = text
    }

    /// From what Safari hands to the share sheet.
    public init?(shared values: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: values),
            let page = JSON.decode(RecipePage.self, from: json)
        else { return nil }
        self = page
    }

    public var address: URL? { URL(string: url) }

    /// The dish's name, if the page describes its recipe exactly.
    public var dish: String? { address.flatMap(recipe)?.title }

    /// The script that fills one of these.
    static let script: String = {
        guard let url = Bundle.module.url(forResource: "ReadPage", withExtension: "js"),
            let script = try? String(contentsOf: url, encoding: .utf8)
        else { preconditionFailure("ReadPage.js is missing from the package") }
        return script
    }()
}
