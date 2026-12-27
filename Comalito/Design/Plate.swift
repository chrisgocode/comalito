import ComalitoKit
import SwiftUI

extension Rim {
    var color: Color {
        switch self {
        case .tomato: Color(red: 0.788, green: 0.227, blue: 0.169)
        case .herb: Color(red: 0.310, green: 0.478, blue: 0.208)
        case .bean: Color(red: 0.494, green: 0.318, blue: 0.251)
        case .jamaica: Color(red: 0.659, green: 0.227, blue: 0.376)
        case .steel: Color(red: 0.361, green: 0.498, blue: 0.525)
        }
    }
}

/// One meal: its photo cut to a circle, or an enamel plate when there is none.
struct Plate: View {
    var photoID: UUID?
    var crop: PhotoCrop?
    var rim: Rim
    /// Replaces the well line, such as the date or the dish's name.
    var label: String?
    var diameter: CGFloat

    @Environment(\.photos) private var photos
    @State private var image: UIImage?
    /// Until then the photo may still arrive.
    @State private var hasTried = false

    init(photoID: UUID? = nil, crop: PhotoCrop? = nil, rim: Rim, label: String? = nil, diameter: CGFloat) {
        self.photoID = photoID
        self.crop = crop
        self.rim = rim
        self.label = label
        self.diameter = diameter
        // Shown at once when it was seen before, so scrolling doesn't flash.
        _image = State(initialValue: photoID.flatMap { PhotoCache.shared.image($0, Self.size(diameter)) })
    }

    init(_ meal: Served, label: String? = nil, diameter: CGFloat) {
        self.init(photoID: meal.photoID, crop: meal.crop, rim: meal.rim, label: label, diameter: diameter)
    }

    init(_ meal: MealRecord, label: String? = nil, diameter: CGFloat) {
        self.init(photoID: meal.photoID, crop: meal.crop, rim: meal.rim, label: label, diameter: diameter)
    }

    private static func size(_ diameter: CGFloat) -> Library.PhotoSize { diameter > 170 ? .large : .small }

    var body: some View {
        Group {
            if let image {
                CroppedPhoto(image: image, crop: crop ?? .centred, diameter: diameter)
            } else if photoID != nil, !hasTried {
                Circle().fill(Color.fill)
            } else {
                enamel
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
        .task(id: photoID) {
            guard let photoID else { return image = nil }
            let loaded = await photos.load(photoID, Self.size(diameter))
            if let loaded { image = loaded }
            if !Task.isCancelled { hasTried = true }
        }
    }

    private var enamel: some View {
        ZStack {
            Circle().fill(Color.enamel)
            Circle().strokeBorder(rim.color, lineWidth: max(4.5, diameter * 0.085))
            if let label {
                Text(label)
                    .font(.system(size: max(10, diameter * 0.145), weight: .semibold).width(.expanded))
                    .foregroundStyle(Color.onEnamel)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .padding(diameter * 0.15)
            } else {
                Circle().inset(by: diameter * 0.21).stroke(Color.enamelWell, lineWidth: 1)
            }
        }
    }
}

/// A photo cut to its circle, with a hairline so white photos keep their edge.
struct CroppedPhoto: View {
    var image: UIImage
    var crop: PhotoCrop
    var diameter: CGFloat

    var body: some View {
        let shorter = min(image.size.width, image.size.height)
        let scale = diameter / max(1, crop.radius * 2 * shorter)
        let width = image.size.width * scale
        let height = image.size.height * scale
        Color.fill
            .frame(width: diameter, height: diameter)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: height)
                    .offset(x: (0.5 - crop.x) * width, y: (0.5 - crop.y) * height)
            }
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 1) }
    }
}
