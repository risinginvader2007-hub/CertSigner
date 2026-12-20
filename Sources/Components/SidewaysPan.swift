import SwiftUI
import UIKit

/// A finger drawn sideways over something inside a scrolling page. Up and down stays the page's.
///
/// UIKit's recognizer, because it can decline before it begins. SwiftUI's drag takes the touch first and can
/// only ignore the movement afterwards, and then the page stands still under a finger that began on a control.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    struct Place: Equatable {
        /// In the view the gesture is on.
        var x: CGFloat
        var translation: CGFloat
        /// Points a second.
        var velocity: CGFloat
    }

    /// How much more sideways than up or down it has to be.
    var slope: CGFloat = 1.5
    let onMove: (Place) -> Void
    /// `nil`: it was taken away, so nothing was decided.
    let onEnd: (Place?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(slope: slope) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let place = Place(x: context.converter.localLocation.x, translation: pan.translation(in: pan.view).x, velocity: pan.velocity(in: pan.view).x)
        switch pan.state {
        case .began, .changed: onMove(place)
        case .ended: onEnd(place)
        case .cancelled, .failed: onEnd(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let slope: CGFloat
        init(slope: CGFloat) { self.slope = slope }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * slope
        }
    }
}
