import SwiftUI

/// Prism determinate ring (downloads, small progress): a recessed well track with the spectral
/// light arc. Spectral colour is earned here: progress is light leaving the glass.
struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 10
    /// A status colour replaces the spectrum (e.g. a failed transfer).
    var color: Color? = nil
    var showsPercentage: Bool = true

    private var clamped: Double { min(max(progress, 0), 1) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Prism.well, lineWidth: lineWidth)
                .overlay(Circle().stroke(Prism.line, lineWidth: 0.5).padding(lineWidth / 2))
            Circle()
                .trim(from: 0, to: CGFloat(max(clamped, 0.001)))
                .stroke(arcStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: clamped)
            if showsPercentage {
                Text("\(Int(clamped * 100))%")
                    .font(.system(.title2, design: .default).weight(.light))
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink)
                    .transaction { $0.animation = nil }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(clamped * 100)) percent")
    }

    private var arcStyle: AnyShapeStyle {
        if let color { return AnyShapeStyle(color) }
        return AnyShapeStyle(AngularGradient(colors: Prism.spectrum, center: .center,
                                             startAngle: .degrees(0), endAngle: .degrees(360 * max(clamped, 0.01))))
    }
}

/// Prism progress bar: a 6 pt recessed well, the spectral fill with a top sheen and a white bead
/// at its head.
struct ProgressBar: View {
    var progress: Double
    var height: CGFloat = 6
    var color: Color? = nil

    var body: some View {
        GeometryReader { geo in
            let fraction = CGFloat(min(max(progress, 0), 1))
            let width = max(height, geo.size.width * fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Prism.well)
                    .overlay(Capsule().strokeBorder(Prism.line, lineWidth: 0.5))
                Capsule()
                    .fill(color.map { AnyShapeStyle($0) }
                          ?? AnyShapeStyle(LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)))
                    .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.55), .clear],
                                                           startPoint: .top, endPoint: .center)))
                    .shadow(color: Prism.rgb(0x788CFF).opacity(color == nil ? 0.45 : 0), radius: 5)
                    .frame(width: width)
                if fraction > 0.01 && fraction < 0.999 {
                    Circle()
                        .fill(.white)
                        .frame(width: height + 4, height: height + 4)
                        .shadow(color: Prism.rgb(0xAA96FF).opacity(0.8), radius: 4)
                        .overlay(Circle().strokeBorder(Prism.rgb(0x1E2860).opacity(0.2), lineWidth: 0.5))
                        .offset(x: width - (height + 4) / 2 - 1)
                }
            }
            .animation(.linear(duration: 0.25), value: progress)
        }
        .frame(height: height + 4)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(min(max(progress, 0), 1) * 100)) percent")
    }
}
