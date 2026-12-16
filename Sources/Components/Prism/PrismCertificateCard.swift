import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// What a certificate shows on its face. Plain values, so the card draws the same in a list, a
/// transition, a test or a screenshot.
struct CertificateFace: Equatable {
    enum State: Equatable { case valid, expiring, expired, unknown }

    var name: String
    var kind: String
    var material: PrismMaterial
    var state: State
    var days: Int?
    /// Share of its life that is left, 0…1.
    var remaining: Double
    var expires: Date?

    init(name: String, kind: String, material: PrismMaterial, state: State, days: Int?, remaining: Double, expires: Date?) {
        self.name = name; self.kind = kind; self.material = material; self.state = state
        self.days = days; self.remaining = min(1, max(0, remaining)); self.expires = expires
    }

    init(_ certificate: Certificate, now: Date = Date()) {
        let state: State
        switch certificate.status(now: now) {
        case .valid: state = .valid
        case .expiringSoon: state = .expiring
        case .expired: state = .expired
        case .unknown: state = .unknown
        }
        let development = certificate.profile?.type == .development
        self.init(name: certificate.displayName, kind: certificate.profile?.type.rawValue ?? "Certificate",
                  material: state == .expired ? .crystal : (development ? .obsidian : .titanium),
                  state: state, days: certificate.daysLeft,
                  remaining: state == .expired ? 0 : certificate.lifetimeRemaining ?? 0, expires: certificate.expirationDate)
    }

    var accent: SIMD3<Float> {
        switch state {
        case .valid: return PrismOptics.valid
        case .expiring: return PrismOptics.expiring
        case .expired, .unknown: return PrismOptics.expired
        }
    }

    var caption: String {
        switch state {
        case .valid: return "Valid until"
        case .expiring: return "Expires soon"
        case .expired: return "Expired"
        case .unknown: return "No date"
        }
    }

    var daysLine: String {
        guard state != .expired else { return "Expired" }
        return days.map { $0 == 1 ? "1 day left" : "\($0) days left" } ?? "No expiry date"
    }

    var spoken: String {
        var parts = [name, kind]
        if state == .expired { parts.append("Expired") }
        else if let days { parts.append("\(days) \(days == 1 ? "day" : "days") left") }
        if let expires { parts.append("\(caption) \(expires.formatted(date: .long, time: .omitted))") }
        return parts.joined(separator: ", ")
    }
}

/// The certificate. A slab in the ID-1 card ratio with a crystal lens set into it; the lens holds
/// the validity dial. Text is native and sits over the Metal slab.
struct PrismCertificateCard: View {
    /// Review & Sign puts the app into the lens and says what the certificate is for.
    struct Signing: Equatable {
        var icon: UIImage?
        var name: String
        var canChange: Bool
    }

    let face: CertificateFace
    var signing: Signing?
    var light: CGPoint = PrismLight.rest
    /// Under other cards in a stack: the name stands on the one line that shows.
    var isTucked = false

    init(face: CertificateFace, signing: Signing? = nil, light: CGPoint = PrismLight.rest, isTucked: Bool = false) {
        self.face = face
        self.signing = signing
        self.light = light
        self.isTucked = isTucked
    }

    static let design = CGSize(width: 358, height: 226)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = PrismCertificateCard.design.width
    @ScaledMetric(relativeTo: .title3) private var textScale: CGFloat = 1

    private var dark: Bool { scheme == .dark }
    private var lit: Bool { face.material.litFace(dark: dark) }
    private var ink: Color { lit ? Prism.rgb(0xF4F3EF) : Prism.rgb(0x17181C) }
    private var ink2: Color { ink.opacity(contrast == .increased ? 1 : (face.material == .titanium && lit ? 0.9 : 0.74)) }
    private var captionInk: Color {
        guard face.state == .expiring else { return ink2 }
        return lit ? Prism.rgb(0xFFC164) : Prism.rgb(0x7A3F00)
    }
    /// Points on screen per point of the approved drawing.
    private var unit: CGFloat { width / Self.design.width }
    /// At accessibility sizes the text moves under the lens and the card grows.
    private var stacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        Group { if stacked { stackedText } else { text } }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background { slab }
            .background { shadow }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
            // The whole card, to its rounded corners. Its slab is a picture that takes no touches, so
            // without this only the words and figures themselves could be tapped.
            .contentShape([.interaction, .contextMenuPreview], outline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(face.spoken)
    }

    private var slab: some View {
        GeometryReader { proxy in
            let height = proxy.size.height / unit
            PrismOptics(material: face.material, darkness: dark ? 1 : 0, fraction: face.remaining, accent: face.accent,
                        light: light, lensCenter: stacked ? CGPoint(x: 0, y: height / 2 - 112) : CGPoint(x: 86, y: 0),
                        unit: unit)
        }
        .overlay {
            if contrast == .increased { outline.strokeBorder(ink.opacity(0.8), lineWidth: 1) }
        }
    }

    private var outline: RoundedRectangle { RoundedRectangle(cornerRadius: 28 * unit, style: .continuous) }

    /// Only the shadow, cut out under the slab, so clouded crystal stays translucent.
    private var shadow: some View {
        let tone = dark ? Color.black.opacity(0.8) : Prism.rgb(0x281C12).opacity(0.42)
        return outline.fill(.black)
            .shadow(color: tone, radius: dark ? 3 : 2.5, x: dark ? 0 : -1, y: dark ? 2 : 2.5)
            .overlay { outline.inset(by: 0.5).fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
            .allowsHitTesting(false)
    }

    // MARK: Text

    /// The width alone decides the card's height; the words are laid out on the finished card. (As
    /// siblings in a stack they stretched the card to any height it was offered, and a deck that
    /// measured its cards grew without end.)
    private var text: some View {
        Color.clear
            .aspectRatio(Self.design.width / Self.design.height, contentMode: .fit)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    kind
                    name(lines: 3).opacity(isTucked ? 0 : 1)
                        .overlay(alignment: .topLeading) {
                            // Beside the lens there is more room at the top of the card than lower down.
                            name(lines: 1).frame(width: 182 * unit, alignment: .leading).opacity(isTucked ? 1 : 0)
                        }
                        .padding(.top, 4 * unit)
                    Spacer(minLength: 2 * unit)
                    validity
                }
                .frame(width: 154 * unit, alignment: .leading)
                .padding(.leading, 22 * unit)
                .padding(.top, 20 * unit)
                .padding(.bottom, 19 * unit)
            }
            .overlay {
                figures
                    .frame(width: 112 * unit, height: 148 * unit)
                    .position(x: 265 * unit, y: 113 * unit)
            }
    }

    private var stackedText: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Color.clear.frame(height: 206 * unit)
            kind
            name(lines: nil)
            if let days = face.days, face.state != .expired {
                Text("\(days) \(days == 1 ? "day" : "days") left").font(.title3.weight(.semibold)).foregroundStyle(ink)
            }
            validity
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 24)
    }

    private var kind: some View {
        Text(signing == nil ? face.kind : "Sign with")
            .font(size(13, .medium))
            .foregroundStyle(ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func name(lines: Int?) -> some View {
        Text(face.name)
            .font(size(20, .semibold).width(Prism.Typeface.wide))
            .tracking(-0.35)
            .foregroundStyle(ink)
            .lineLimit(lines)
            .minimumScaleFactor(stacked ? 1 : 0.6)
            .fixedSize(horizontal: false, vertical: stacked)
            .shadow(color: lit ? .clear : .white.opacity(0.65), radius: 0, y: 1)
    }

    private var validity: some View {
        VStack(alignment: .leading, spacing: 3 * unit) {
            Text(signing == nil ? face.caption : face.daysLine).font(size(13, .medium)).foregroundStyle(captionInk)
            if let signing {
                if signing.canChange { Text("Change").font(size(17, .semibold)).tracking(-0.25).foregroundStyle(ink) }
            } else if let expires = face.expires {
                Text(expires.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(size(17, .semibold)).monospacedDigit().tracking(-0.25).foregroundStyle(ink)
                    .shadow(color: lit ? .clear : .white.opacity(0.65), radius: 0, y: 1)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var figures: some View {
        if let signing {
            AppIconView(image: signing.icon, name: signing.name, size: 62 * unit)
        } else if face.state == .expired {
            Image(systemName: "xmark").font(size(26, .light)).foregroundStyle(ink.opacity(0.62))
        } else {
            VStack(spacing: 3 * unit) {
                Text(face.days.map(String.init) ?? "–")
                    .font(size(46, .light)).monospacedDigit().tracking(-2.2).numericTransition()
                Text(face.days == 1 ? "day" : "days").font(size(12, .medium)).opacity(0.92)
            }
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .shadow(color: lit ? .black.opacity(0.75) : .white.opacity(0.6), radius: lit ? 2 : 0, y: 1)
        }
    }

    /// The drawing's sizes, scaled with the card and with Dynamic Type (capped: it has a fixed frame).
    private func size(_ points: CGFloat, _ weight: Font.Weight) -> Font {
        .system(size: points * (stacked ? textScale : unit * min(textScale, 1.18)), weight: weight)
    }
}

/// The certificate people can handle: it answers to the phone's tilt and to a finger, and goes
/// still (no sensor, no redraws) as soon as it isn't the thing being looked at.
struct PrismLiveCertificate: View {
    let face: CertificateFace
    var signing: PrismCertificateCard.Signing?
    /// False while something covers it (a sheet, a menu, another tab).
    var active = true
    var isTucked = false

    @State private var light = PrismLight()
    /// In the visible part of the page, and on the page that is showing.
    @State private var inView = false
    @State private var present = false
    @State private var hot = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabVisible) private var tabVisible
    @Environment(\.sheetDepth) private var sheetDepth
    /// Settings, Appearance, "Motion-responsive lighting".
    @AppStorage(SettingsKeys.backgroundAnimation) private var moves = true
    @ObservedObject private var power = PowerMonitor.shared
    @ObservedObject private var sheets = SheetDepth.shared

    private var liveliness: PrismLiveliness {
        PrismLiveliness(onscreen: inView && present, sceneActive: scenePhase == .active, covered: !active || !moves || !tabVisible || sheets.count > sheetDepth,
                        reduceMotion: reduceMotion, lowPower: power.lowPower, hot: hot)
    }

    var body: some View {
        PrismCertificateCard(face: face, signing: signing, light: light.position, isTucked: isTucked)
            .animation(liveliness.allowsMotion ? nil : PrismMotion.animation(.elevation, reduceMotion: reduceMotion), value: liveliness.allowsMotion)
            .gesture(TouchLight { unit in
                guard liveliness.allowsMotion else { return }
                withAnimation(unit == nil ? PrismMotion.animation(.elevation) : .interactiveSpring(response: 0.24, dampingFraction: 0.9)) { light.hold(unit) }
            })
            .onScrollVisibilityChange(threshold: 0.2) { inView = $0 }
            .onDisappear { present = false }
            .onChange(of: liveliness, initial: true) { _, now in
                if now.allowsMotion { light.start() }
                else { withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { light.stop() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
                hot = Self.isHot
            }
            .onAppear {
                present = true
                hot = Self.isHot
            }
    }

    private static var isHot: Bool { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }
}

/// Reports where a finger rests without taking part in recognition, so taps, links, context menus
/// and scrolling on the certificate work exactly as without it.
private struct TouchLight: UIGestureRecognizerRepresentable {
    /// −1…1 from the centre, y up; nil when the finger lifts or scrolling takes over.
    let onChange: (CGPoint?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.delegate = context.coordinator
        recognizer.onChange = onChange
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) { recognizer.onChange = onChange }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    final class Recognizer: UIGestureRecognizer {
        var onChange: (CGPoint?) -> Void = { _ in }

        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        private func report(_ touches: Set<UITouch>) {
            guard let view, let touch = touches.first, view.bounds.width > 0, view.bounds.height > 0 else { return }
            let point = touch.location(in: view)
            onChange(CGPoint(x: max(-1, min(1, point.x / view.bounds.width * 2 - 1)),
                             y: max(-1, min(1, 1 - point.y / view.bounds.height * 2))))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { report(touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { report(touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func reset() { super.reset(); onChange(nil) }
    }
}
