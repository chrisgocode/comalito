import ComalitoKit
import SwiftUI

/// What to call something that isn't a recipe yet: a recording, or a page, photos, a video or words from another app.
extension MemoRecord {
    var source: RecipeSource? { draft?.source }
    var isRecording: Bool { source == nil }

    var icon: String {
        switch source?.kind {
        case nil: "waveform"
        case .link: "link"
        case .photo: "photo"
        case .video: "video"
        case .words: "text.alignleft"
        }
    }

    /// Until the dish has a name.
    var placeholder: String {
        switch source?.kind {
        case nil: String(localized: "Recording, \(duration.clock)")
        case .link: source?.site ?? String(localized: "A page")
        case .photo: String(localized: "Photos")
        case .video: String(localized: "Video")
        case .words: String(localized: "Shared words")
        }
    }

    var nothingFound: LocalizedStringKey {
        switch source?.kind {
        case nil: "No recipe in that recording"
        case .link: "No recipe on that page"
        case .photo: "No recipe in those photos"
        case .video: "No recipe in that video"
        case .words: "No recipe in those words"
        }
    }

    /// What to do instead.
    var nothingFoundAdvice: LocalizedStringKey {
        switch source?.kind {
        case nil: "Comal didn’t hear ingredients or steps. Move the phone closer and talk again, or type the recipe."
        case .link:
            "Comal found no ingredients or steps in its words, or in a video or site it could get to. You can share a screenshot of the recipe, or save the video and share that."
        case .photo:
            "Comal couldn’t read ingredients or steps. Try again closer, flat and in good light, or type the recipe."
        case .video: "Comal didn’t hear or see ingredients or steps in it. You can watch it and type the recipe."
        case .words: "Comal found no ingredients or steps in them. You can type the recipe."
        }
    }

    var opening: LocalizedStringKey {
        switch source?.kind {
        case nil: "Listening to your recording"
        case .link: "Reading the page"
        case .photo: "Reading your photos"
        case .video: "Listening to the video"
        case .words: "Reading the words"
        }
    }
}
