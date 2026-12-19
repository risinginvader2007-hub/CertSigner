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
                LinearGradient(colors: NameHue.tile(name), startPoint: .top, endPoint: .bottom)
                Text(initial)
                    .font(.system(size: size * 0.46, weight: .semibold).width(Prism.Typeface.heading))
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

/// A hue that belongs to a name: the same one every time.
enum NameHue {
    static func hue(_ name: String) -> Double {
        Double(name.unicodeScalars.reduce(0) { $0 + Int($1.value) } * 47 % 360) / 360
    }

    static func tile(_ name: String) -> [Color] {
        [Color(hue: hue(name), saturation: 0.56, brightness: 0.58), Color(hue: hue(name), saturation: 0.62, brightness: 0.38)]
    }
}
