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
                guard let url = match.url.flatMap(Self.lead) else { continue }
                if isAboutRecipe { said.append(url) } else { others.append(url) }
            }
        }
        // One lone address without a word about it is probably the cook's own. Several are sponsors.
        let found = said.isEmpty && Set(others.map(RecipeSource.site)).count == 1 ? others : said
        var seen: Set<URL> = []
        return Array(found.filter { seen.insert($0).inserted }.prefix(2))
    }

    /// An address that may lead to a recipe. Nothing for shops and other social sites.
    static func lead(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let site = RecipeSource.site(of: url),
            !isVideoSite(url.absoluteString),
            !notRecipes.contains(where: { site == $0 || site.hasSuffix(".\($0)") }),
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        // "myblog.com" becomes an http address, which an app may not open.
        parts.scheme = "https"
        // The cook's page on Substack doesn't list their recipes. Their own address there does.
        if site == "substack.com", let name = url.pathComponents.dropFirst().first, name.hasPrefix("@") {
            parts = URLComponents()
            parts.scheme = "https"
            parts.host = "\(name.dropFirst().lowercased()).substack.com"
        }
        return parts.url
    }

    /// "Link in bio", or a word for where the cook keeps recipes, without an address.
    var mentionsBio: Bool {
        words.contains(
            /\b(?:link|recipes?|receta|enlace)\b.{0,60}\b(?:bio|profile|perfil)\b|substack|newsletter|\bmy (?:web)?site|\bmy blog|mi blog/
                .ignoresCase()
        )
    }

    /// Of all the links in someone's bio, the ones that may lead to their recipes, most likely first.
    static func leads(inBio links: [PageLink]) -> [URL] {
        let about = /recipe|receta|blog|website|newsletter|substack|cook|kitchen|cocina|food/.ignoresCase()
        var seen: Set<URL> = []
        let sites = links.compactMap { link in URL(string: link.url).flatMap(lead).map { (url: $0, link: link) } }
            // A page deep inside another site is something they sell or like.
            .filter { $0.url.pathComponents.count < 2 || $0.link.text.contains(about) }
            .filter { seen.insert($0.url).inserted }
        let named = sites.filter { "\($0.link.text) \($0.link.url)".contains(about) }
        return (named + sites.filter { site in !named.contains { $0.url == site.url } }).prefix(2).map(\.url)
    }

    /// Pages that only list someone's links.
    static func isListOfLinks(_ url: URL) -> Bool {
        ["linktr.ee", "beacons.ai", "stan.store", "bio.site", "lnk.bio", "campsite.bio", "linkin.bio"]
            .contains(RecipeSource.site(of: url))
    }

    private static let notRecipes: Set<String> = [
        "amazon.com", "amzn.to", "a.co", "linktr.ee", "beacons.ai", "stan.store", "shopmy.us", "liketk.it", "ltk.app",
        "bio.site", "lnk.bio", "campsite.bio", "linkin.bio", "link.amazon", "amazon.ca", "amazon.co.uk",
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
        // A video's title names the cook, whose every page has that name.
        let about = Self.isVideoSite(url) && !words.isEmpty ? words : "\(words) \(title)"
        let mine = Set(Words.stems(in: about.replacing(/[^\p{L}\s\-]/, with: " ")))
        let shared = Double(parts.intersection(mine).count)
        let share = shared / Double(parts.count)
        return share >= 0.5 && shared >= min(2, Double(parts.count)) ? shared * share : 0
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
        return page.tellsRecipe && fit(page.title) > 0
    }

    /// Whether a page is about this dish without saying how to make it, as when it is for people who pay.
    func isNamed(by page: RecipePage) -> Bool {
        !Self.isVideoSite(page.url) && !page.title.contains(/not found|404|no encontrad/.ignoresCase())
            && (page.address?.pathComponents.count ?? 0) > 1 && fit(page.title) > 0
    }

    /// Whether the words are a recipe already, and nothing else has to be found. Some give no amounts.
    var tellsRecipe: Bool {
        tellsAmounts
            || words.contains(/^\W*(?:ingredients?|ingredientes?)\b/.ignoresCase().anchorsMatchLineEndings())
                && words.contains(
                    /^\W*(?:instructions?|directions?|method|steps?|preparation|preparaci[oó]n|instrucciones|pasos|modo de preparaci[oó]n|procedimiento)\b/
                        .ignoresCase().anchorsMatchLineEndings()
                )
    }

    /// Whether the words say what to do. Some captions only list what goes in, and the rest is in the video.
    var tellsSteps: Bool {
        let actions =
            /\b(?:mix|add|bake|cook|fry|stir|heat|simmer|whisk|blend|boil|pour|roast|combine|drain|chop|sear|mezcla\w*|agreg\w+|añad\w+|horne\w+|cocin\w+|fr[ií]\w+|hierv\w+|herv\w+|licu\w+|sofr\w+|calient\w+|calent\w+|bat[ei]\w*)\b/
            .ignoresCase()
        return Set(words.matches(of: actions).map { $0.output.lowercased() }).count >= 3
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
    /// The page may also only be about it, for people who pay: ask the caption whether it `isAnswered`.
    static func follow(_ caption: RecipePage) async -> RecipePage? {
        let search = Task { () -> RecipePage? in
            var named: RecipePage?
            var tried: Set<URL> = []
            for lead in caption.leads where !Task.isCancelled {
                tried.insert(lead)
                guard let page = await follow(lead, from: caption) else { continue }
                if caption.isAnswered(by: page) { return page }
                named = named ?? page
            }
            guard named == nil, !caption.tellsRecipe, caption.mentionsBio else { return named }
            for lead in await bio(of: caption) where !Task.isCancelled && tried.insert(lead).inserted {
                guard let page = await follow(lead, from: caption) else { continue }
                if caption.isAnswered(by: page) { return page }
                named = named ?? page
            }
            return named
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
        var places = caption.searches.map { lead.appending(queryItems: [URLQueryItem(name: "s", value: $0)]) } + [lead]
        if lead.host()?.hasSuffix(".substack.com") == true {
            let year = Calendar.current.component(.year, from: .now)
            places = [year, year - 1].map { lead.appending(path: "sitemap/\($0)") }
        }
        for place in places {
            guard !Task.isCancelled, let links = try? await links(on: place) else { return nil }
            if let found = caption.best(of: links) { return await recipe(at: found, for: caption) }
        }
        return nil
    }

    private static func recipe(at url: URL, for caption: RecipePage) async -> RecipePage? {
        guard let page = try? await read(url) else { return nil }
        return caption.isAnswered(by: page) || caption.isNamed(by: page) ? page : nil
    }

    /// What the cook's profile links to, also through a page that lists their links.
    private static func bio(of caption: RecipePage) async -> [URL] {
        guard let profile = caption.profile.flatMap(URL.init(string:)), var found = try? await bio(on: profile) else {
            return []
        }
        if let list = found.lazy.compactMap({ URL(string: $0.url) }).first(where: RecipePage.isListOfLinks) {
            found += (try? await bio(on: list)) ?? []
        }
        return RecipePage.leads(inBio: found)
    }
}
