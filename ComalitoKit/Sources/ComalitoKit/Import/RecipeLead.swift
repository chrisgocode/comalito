import Foundation

/// "Recipe is on my blog kennascooks.com (link in bio)". A caption often only says where the recipe is.
extension RecipePage {
    /// A link on a page, with what it says.
    struct PageLink: Codable, Hashable, Sendable {
        var url: String
        var text: String
    }

    /// The sites a caption sends people to for its recipe, best first.
    var leads: [URL] {
        guard Self.isVideoSite(url) else { return [] }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        var said: [URL] = []
        var others: [URL] = []
        for line in words.split(separator: "\n").map(String.init) {
            let isAboutRecipe = line.contains(
                /recipe|receta|blog|website|sitio|p[aá]gina|ingredient|full|completa/.ignoresCase()
            )
            for match in detector?.matches(in: line, range: NSRange(line.startIndex..., in: line)) ?? [] {
                guard var url = match.url, ["http", "https"].contains(url.scheme),
                    let site = RecipeSource.site(of: url),
                    !Self.isVideoSite(url.absoluteString),
                    !Self.notRecipes.contains(where: { site == $0 || site.hasSuffix(".\($0)") })
                else { continue }
                // "myblog.com" becomes an http address, which an app may not open.
                if url.scheme == "http", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    parts.scheme = "https"
                    url = parts.url ?? url
                }
                if isAboutRecipe { said.append(url) } else { others.append(url) }
            }
        }
        // One lone address without a word about it is probably the cook's own. Several are sponsors.
        let found = said.isEmpty && Set(others.map(RecipeSource.site)).count == 1 ? others : said
        var seen: Set<URL> = []
        return Array(found.filter { seen.insert($0).inserted }.prefix(2))
    }

    private static let notRecipes: Set<String> = [
        "amazon.com", "amzn.to", "a.co", "linktr.ee", "beacons.ai", "stan.store", "shopmy.us", "liketk.it", "ltk.app",
        "patreon.com", "paypal.com", "ko-fi.com", "spotify.com", "apple.com", "google.com", "snapchat.com",
        "discord.gg",
        "wa.me", "t.me",
    ]

    /// The first words of a caption are nearly always the dish. What to type in a site's own search, most exact first.
    var searches: [String] {
        let first =
            words.split(separator: "\n").map(String.init)
            .map { $0.replacing(/[#@]\S+/, with: "").replacing(/https?:\S+/, with: "") }
            .first { $0.contains(/\p{L}{3}/) } ?? ""
        let phrase =
            first.trimmingPrefix(/[^\p{L}]+/).split(separator: /[.!?:|(–—]|\s-\s|\p{Emoji_Presentation}/).first ?? ""
        let dish = phrase.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map { $0.lowercased() }
            .filter { !Self.hype.contains($0) }
        guard !dish.isEmpty else { return [] }
        return dish.count > 3
            ? [dish.prefix(5).joined(separator: " "), dish.prefix(3).joined(separator: " ")]
            : [dish.joined(separator: " ")]
    }

    private static let hype: Set<String> = [
        "the", "a", "an", "my", "this", "these", "best", "easy", "easiest", "viral", "creamiest", "crispiest",
        "juiciest",
        "perfect", "favorite", "favourite", "famous", "ultimate", "quick", "simple", "homemade", "recipe", "for", "you",
        "how", "to", "make", "el", "la", "los", "las", "un", "una", "mi", "mis", "estos", "estas", "receta", "fácil",
        "fáciles", "rico", "ricos", "deliciosos", "deliciosas", "cómo", "hacer", "de",
    ]

    /// How well a name fits what this caption is about: 0 for another dish.
    func fit(_ name: String) -> Double {
        let parts = Set(
            Words.stems(in: name.replacing(/[^\p{L}\s\-]/, with: " ")).filter { !Self.fillers.contains($0) }
        )
        guard !parts.isEmpty else { return 0 }
        let mine = Set(Words.stems(in: "\(words) \(title)".replacing(/[^\p{L}\s\-]/, with: " ")))
        let shared = Double(parts.intersection(mine).count)
        let share = shared / Double(parts.count)
        return share >= 0.6 && shared >= min(2, Double(parts.count)) ? shared * share : 0
    }

    private static let fillers = Set(hype.map { Words.stem($0) } + ["and", "with", "in", "y", "con", "en"])

    /// The link that is most likely this recipe.
    func best(of links: [PageLink]) -> URL? {
        let scored = links.compactMap { link -> (url: URL, fit: Double)? in
            guard let url = URL(string: link.url), url.pathComponents.count > 1, url.query() == nil,
                !url.path().contains(/\/(?:tag|category|categoria|author|page|product|shop)\//)
            else { return nil }
            // Pictures link too, and have no words of their own.
            let slug = url.lastPathComponent.replacing("-", with: " ")
            // One word is a kind of dish, such as a menu's "Meatballs".
            let names = [link.text, slug].filter { $0.count < 120 && $0.split(separator: " ").count > 1 }
            guard let fit = names.map(fit).max(), fit > 0 else { return nil }
            return (url, fit)
        }
        return scored.max { $0.fit < $1.fit }?.url
    }

    /// Whether a page has the recipe that this caption promises. A short link can also end on the cook's channel, and an
    /// old one on "Page not found".
    func isAnswered(by page: RecipePage) -> Bool {
        guard let address = page.address, !Self.isVideoSite(page.url) else { return false }
        if let recipe = page.recipe(from: address) { return fit(recipe.title) > 0 }
        return page.tellsAmounts && fit(page.title) > 0
    }

    /// Whether the words hold amounts, and not only how good it tastes.
    var tellsAmounts: Bool {
        let kitchen =
            /[\d¼½¾⅓⅔⅛]\s*(?:cups?|tbsps?|tsps?|tablespoons?|teaspoons?|t|g|kg|ml|l|oz|lbs?|pounds?|cloves?|cans?|tazas?|cucharad(?:it)?as?|cdas?|cditas?|gramos?|kilos?|litros?|dientes?|latas?)\b/
            .ignoresCase()
        return words.matches(of: kitchen).count >= 3
    }
}

extension PageLoader {
    /// Finds the recipe that a caption sends people to. Nothing if it isn't there, or takes too long.
    static func follow(_ caption: RecipePage) async -> RecipePage? {
        let search = Task { () -> RecipePage? in
            for lead in caption.leads {
                if let page = await follow(lead, from: caption) { return page }
                if Task.isCancelled { break }
            }
            return nil
        }
        let deadline = Task {
            try await Task.sleep(for: .seconds(40))
            search.cancel()
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler {
            await search.value
        } onCancel: {
            search.cancel()
        }
    }

    private static func follow(_ lead: URL, from caption: RecipePage) async -> RecipePage? {
        if lead.pathComponents.count > 1 { return await recipe(at: lead, for: caption) }
        // Only the site's name: search there as a person would, then look at what is newest.
        let places = caption.searches.map { lead.appending(queryItems: [URLQueryItem(name: "s", value: $0)]) } + [lead]
        for place in places {
            guard !Task.isCancelled, let links = try? await links(on: place) else { return nil }
            if let found = caption.best(of: links) { return await recipe(at: found, for: caption) }
        }
        return nil
    }

    private static func recipe(at url: URL, for caption: RecipePage) async -> RecipePage? {
        guard let page = try? await read(url) else { return nil }
        return caption.isAnswered(by: page) ? page : nil
    }
}
