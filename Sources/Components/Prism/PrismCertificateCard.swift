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
    /// SHA-1 as hexadecimal; nil where it isn't known, and then nothing is engraved.
    var fingerprint: String?
    var serial: String?

    init(name: String, kind: String, material: PrismMaterial, state: State, days: Int?, remaining: Double, expires: Date?,
         fingerprint: String? = nil, serial: String? = nil) {
        self.name = name; self.kind = kind; self.material = material; self.state = state
        self.days = days; self.remaining = min(1, max(0, remaining)); self.expires = expires
        self.fingerprint = fingerprint; self.serial = serial
    }

    init(_ certificate: Certificate, now: Date = Date()) {
        let state: State
        switch certificate.status(now: now) {
        case .valid: state = .valid
        case .expiringSoon: state = .expiring
        case .expired: state = .expired
        case .unknown: state = .unknown
        }
        let summary = certificate.record.signingCertificate
        self.init(name: certificate.displayName, kind: certificate.profile?.type.rawValue ?? "Certificate",
                  material: state == .expired ? .crystal : .obsidian,
                  state: state, days: certificate.daysLeft,
                  remaining: state == .expired ? 0 : certificate.lifetimeRemaining ?? 0, expires: certificate.expirationDate,
                  fingerprint: summary?.fingerprint, serial: summary?.serial)
    }

    func accent(_ user: Accent, dark: Bool) -> SIMD3<Float> {
        switch state {
        case .valid: return user.emitted(dark: dark)
        case .expiring: return PrismOptics.expiring
        case .expired, .unknown: return PrismOptics.expired
        }
    }

    /// Over the date.
    var caption: String {
        switch state {
        case .valid, .expiring: return "Valid until"
        case .expired: return "Expired"
        case .unknown: return "No expiry date"
        }
    }

    var daysLine: String {
        guard state != .expired else { return "Expired" }
        return days.map { $0 == 1 ? "1 day" : "\($0) days" } ?? ""
    }

    var spoken: String {
        var parts = [name, kind]
        if state == .expired { parts.append("Expired \(expires?.formatted(date: .long, time: .omitted) ?? "")".trimmingCharacters(in: .whitespaces)) }
        else if let days { parts.append("\(days) \(days == 1 ? "day" : "days") left") }
        if state != .expired, let expires { parts.append("Valid until \(expires.formatted(date: .long, time: .omitted))") }
        return parts.joined(separator: ", ")
    }
}

/// The fingerprint of a certificate: forty lines, one for each digit of its SHA-1, as tall as the digit.
/// The same one is engraved on the card and stands beside the words on its page.
struct FingerprintLines: View {
    let hex: String
    /// Cut into a surface: a groove with a lit lower lip.
    var engraved = false
    /// Lines grow from the middle instead of standing on the base.
    var centred = false
    var color: Color = Prism.ink

    /// 0…15 for each digit.
    static func values(_ hex: String) -> [Int] { hex.compactMap { $0.hexDigitValue } }

    var body: some View {
        let values = Self.values(hex)
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let step = size.width / CGFloat(values.count), width = max(0.9, step * 0.44)
            var path = Path()
            for (index, value) in values.enumerated() {
                let height = size.height * (0.18 + 0.82 * CGFloat(value) / 15)
                path.addRect(CGRect(x: CGFloat(index) * step + (step - width) / 2, y: centred ? (size.height - height) / 2 : size.height - height, width: width, height: height))
            }
            if engraved {
                context.fill(path.offsetBy(dx: 0, dy: 0.8), with: .color(.white.opacity(0.20)))
                context.fill(path, with: .color(.black.opacity(0.55)))
                context.fill(path.offsetBy(dx: 0, dy: 0.35), with: .color(color))
            } else {
                context.fill(path, with: .color(color))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Fingerprint \(hex.prefix(4).uppercased()) to \(hex.suffix(4).uppercased())")
    }
}

/// The certificate. A slab in the ID-1 card ratio with a crystal set into it; the validity is printed
/// on the dial under the crystal, so it bends and dims with the glass. The words are native text.
struct PrismCertificateCard: View {
    /// Review & Sign puts the app under the crystal.
    struct Signing: Equatable {
        var icon: UIImage?
        var name: String
    }

    let face: CertificateFace
    var signing: Signing?
    var light: CGPoint = PrismLight.rest
    /// Under other cards in a stack: its name and its days stand on the one line that shows.
    var isTucked = false

    init(face: CertificateFace, signing: Signing? = nil, light: CGPoint = PrismLight.rest, isTucked: Bool = false) {
        self.face = face
        self.signing = signing
        self.light = light
        self.isTucked = isTucked
    }

    static let design = CGSize(width: 358, height: 226)
    static let radius: CGFloat = 28
    /// Below this size the figures under the crystal would be too small to read, so there are none.
    static let readable: CGFloat = 0.56
    /// The crystal's centre from the card's corner.
    static let lens = CGPoint(x: 265, y: 113)
    /// Smaller than this (a preview) the serial number and the fingerprint would be specks.
    static let detailed: CGFloat = 0.85

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Only asked for at accessibility sizes, where the words decide the height.
    @State private var measured: CGFloat = PrismCertificateCard.design.width

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                drawing(measured).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured = max($0, 1) }
            } else {
                // The width alone decides the card's height, and the drawing is made for the width it really
                // has, in the same pass: never first for another one.
                Color.clear
                    .aspectRatio(Self.design.width / Self.design.height, contentMode: .fit)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay { GeometryReader { drawing(max($0.size.width, 1)) } }
            }
        }
        // The whole card, to its rounded corners. Its slab is a picture that takes no touches, so
        // without this only the words and figures themselves could be tapped.
        .contentShape([.interaction, .contextMenuPreview], CardOutline())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }

    private func drawing(_ width: CGFloat) -> some View {
        CardDrawing(face: face, signing: signing, light: light, isTucked: isTucked, width: width)
    }

    private struct CardOutline: Shape {
        func path(in rect: CGRect) -> Path {
            RoundedRectangle(cornerRadius: PrismCertificateCard.radius * rect.width / PrismCertificateCard.design.width, style: .continuous).path(in: rect)
        }
    }

    /// A long serial number by its ends.
    static func short(_ serial: String) -> String {
        serial.count <= 10 ? serial : "\(serial.prefix(4))\u{2026}\(serial.suffix(4))"
    }
}

/// The card, drawn for one width.
private struct CardDrawing: View {
    private typealias Card = PrismCertificateCard
    let face: CertificateFace
    let signing: PrismCertificateCard.Signing?
    let light: CGPoint
    let isTucked: Bool
    let width: CGFloat

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.prismAccent) private var accent
    @ScaledMetric(relativeTo: .title3) private var textScale: CGFloat = 1

    private var dark: Bool { scheme == .dark }
    /// Clouded crystal in a light room is pale; everything else is dark enough for light ink.
    private var isPale: Bool { !face.material.litFace(dark: dark) }
    private var ink: Color { isPale ? Prism.rgb(0x16171A) : Prism.rgb(0xF2F1EC) }
    private var ink2: Color { ink.opacity(contrast == .increased ? 1 : isPale ? 0.72 : 0.74) }
    private var ink3: Color { ink.opacity(contrast == .increased ? 1 : isPale ? 0.62 : 0.56) }
    private static let soon = Prism.rgb(0xFFB08F)
    /// Points on screen per point of the approved drawing.
    private var unit: CGFloat { width / Card.design.width }
    private var detailed: Bool { unit >= Card.detailed }
    /// At accessibility sizes the text moves under the lens and the card grows.
    private var stacked: Bool { typeSize.isAccessibilitySize }
    private var figures: Int? { signing == nil && face.state != .expired && unit > Card.readable ? face.days.map { max(0, $0) } : nil }

    var body: some View {
        Group { if stacked { stackedText } else { text } }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background { slab }
            .background { shadow }
            // A made thing: its lens is on the right wherever it is read.
            .environment(\.layoutDirection, .leftToRight)
    }

    private var slab: some View {
        GeometryReader { proxy in
            let height = proxy.size.height / unit
            PrismOptics(material: face.material, darkness: dark ? 1 : 0, fraction: face.remaining, accent: face.accent(accent, dark: dark), days: figures,
                        light: light, lensCenter: stacked ? CGPoint(x: 0, y: height / 2 - 112) : CGPoint(x: 86, y: 0), unit: unit)
                .overlay {
                    // Behind others, a little less light reaches it.
                    outline.fill(LinearGradient(stops: [.init(color: .black.opacity(dark ? 0.20 : 0.04), location: 0), .init(color: .black.opacity(dark ? 0.34 : 0.12), location: 0.3)],
                                                startPoint: .top, endPoint: .bottom))
                        .opacity(isTucked ? 1 : 0)
                }
        }
        .overlay {
            if contrast == .increased { outline.strokeBorder(ink.opacity(0.8), lineWidth: 1) }
        }
    }

    private var outline: RoundedRectangle { RoundedRectangle(cornerRadius: Card.radius * unit, style: .continuous) }

    /// Only the shadow, cut out under the slab, so clouded crystal stays translucent.
    private var shadow: some View {
        outline.fill(.black)
            .shadow(color: .black.opacity(dark ? 0.85 : 0.35), radius: (dark ? 3 : 0.5) * unit, y: (dark ? 2 : 1) * unit)
            .shadow(color: .black.opacity(dark ? 0 : 0.20), radius: 8 * unit, y: 10 * unit)
            .overlay { outline.inset(by: 0.5).fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
            .allowsHitTesting(false)
    }

    // MARK: Text

    /// The words are laid out on the finished card. (As siblings in a stack they stretched the card to any
    /// height it was offered, and a deck that measured its cards grew without end.)
    private var text: some View {
        Color.clear
            .frame(width: width, height: width * Card.design.height / Card.design.width)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    kind
                    name(lines: 2).padding(.top, 7 * unit)
                }
                .frame(width: 168 * unit, alignment: .leading)
                .padding(.leading, 22 * unit)
                .padding(.top, 21 * unit)
                .opacity(isTucked ? 0 : 1)
            }
            .overlay(alignment: .topLeading) {
                HStack(alignment: .firstTextBaseline, spacing: 12 * unit) {
                    Text(face.name).font(wide(18)).tracking(-0.3 * unit).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(face.daysLine).font(size(14, .medium)).monospacedDigit().foregroundStyle(face.state == .expiring && !isPale ? Self.soon : ink2)
                        .fixedSize()
                }
                .lineLimit(1)
                .padding(.horizontal, 22 * unit)
                .padding(.top, 12 * unit)
                .opacity(isTucked ? 1 : 0)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    if detailed, let hex = face.fingerprint {
                        FingerprintLines(hex: hex, engraved: true, color: ink.opacity(0.42))
                            .frame(width: 104 * unit, height: 13 * unit)
                            .padding(.bottom, 15 * unit)
                    }
                    validity
                }
                .padding(.leading, 22 * unit)
                .padding(.bottom, 19 * unit)
                .opacity(isTucked ? 0 : 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if detailed, let serial = face.serial {
                    Text("SN \(Card.short(serial))")
                        .font(.system(size: 9.5 * unit, weight: .medium, design: .monospaced))
                        .tracking(0.6 * unit)
                        .foregroundStyle(ink3)
                        .lineLimit(1)
                        .padding(.trailing, 24 * unit)
                        .padding(.bottom, 21 * unit)
                        .opacity(isTucked ? 0 : 1)
                }
            }
            .overlay { lens(unit).position(x: Card.lens.x * unit, y: Card.lens.y * unit) }
    }

    private var stackedText: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Color.clear.frame(height: 206 * unit)
                .overlay(alignment: .top) { lens(unit).frame(height: 224 * unit) }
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
        Text(face.kind)
            .font(size(10.5, .semibold))
            .tracking(1.3 * unit)
            .textCase(.uppercase)
            .foregroundStyle(ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func name(lines: Int?) -> some View {
        Text(face.name)
            .font(wide(face.name.count > 22 ? 18 : 21))
            .tracking(-0.45 * unit)
            .lineSpacing(-1 * unit)
            .foregroundStyle(ink)
            .lineLimit(lines)
            .minimumScaleFactor(stacked ? 1 : 0.7)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var validity: some View {
        VStack(alignment: .leading, spacing: 4 * unit) {
            Text(face.caption).font(size(9.5, .semibold)).tracking(1.2 * unit).textCase(.uppercase).foregroundStyle(ink2)
            if let expires = face.expires {
                Text(expires.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(size(16, .semibold)).monospacedDigit().tracking(-0.2 * unit)
                    .foregroundStyle(face.state == .expiring && !isPale ? Self.soon : ink)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private func lens(_ unit: CGFloat) -> some View {
        if let signing {
            AppIconView(image: signing.icon, name: signing.name, size: 60 * unit).shadow(color: .black.opacity(0.5), radius: 4 * unit, y: 2 * unit)
        } else if face.state == .expired {
            Image(systemName: "xmark").font(.system(size: 22 * unit, weight: .light)).foregroundStyle(ink.opacity(0.6)).opacity(isTucked ? 0 : 1)
        }
    }

    /// The drawing's sizes, scaled with the card and with Dynamic Type (capped: it has a fixed frame).
    private func size(_ points: CGFloat, _ weight: Font.Weight) -> Font {
        .system(size: points * (stacked ? textScale * max(1, 13 / points) : unit * min(textScale, 1.15)), weight: weight)
    }

    private func wide(_ points: CGFloat) -> Font {
        .system(size: points * (stacked ? textScale : unit * min(textScale, 1.15)), weight: .semibold).width(Prism.Typeface.title)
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
