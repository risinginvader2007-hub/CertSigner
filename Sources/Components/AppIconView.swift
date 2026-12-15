import SwiftUI

/// Rounded app icon. Without a picture: a plain tile with the app's initial, in a hue taken from its name.
struct AppIconView: View {
    var image: UIImage? = nil
    var name: String
    var size: CGFloat = 60

    private var initial: String {
        name.first.map { String($0).uppercased() } ?? "?"
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: CoverArt.tile(for: name), startPoint: .top, endPoint: .bottom)
                Text(initial)
                    .font(.system(size: size * 0.46, weight: .semibold).width(Prism.Typeface.wide))
                    .foregroundStyle(Prism.coverInk)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.16), radius: 1.5, x: 0, y: 1)
        .accessibilityHidden(true)
    }
}
