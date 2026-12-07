import SwiftUI

/// Inject Claude's styled content with the resolved press pose. The actual Button owns touch delivery.
struct PrismPressStyle<StyledLabel: View>: ButtonStyle {
    var scale: CGFloat = 0.97
    var isLoading = false
    let styledLabel: (Configuration, PressPose) -> StyledLabel

    func makeBody(configuration: Configuration) -> some View {
        PressedLabel(configuration: configuration, scale: scale, isLoading: isLoading, styledLabel: styledLabel)
    }

    private struct PressedLabel: View {
        let configuration: Configuration
        let scale: CGFloat
        let isLoading: Bool
        let styledLabel: (Configuration, PressPose) -> StyledLabel
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
        @Environment(\.prismReduceMotionOverride) private var forceReduceMotion
        @Environment(\.scenePhase) private var scenePhase

        var body: some View {
            let reduced = systemReduceMotion || forceReduceMotion
            let context = MotionContext(isVisible: true, isSceneActive: scenePhase == .active, reduceMotion: reduced)
            let pose = PressPose(isPressed: configuration.isPressed, isEnabled: isEnabled, isLoading: isLoading, context: context)
            styledLabel(configuration, pose)
                .scaleEffect(pose.allowsCompression ? scale : 1)
                .animation(PrismMotion.animation(pose.isEngaged ? .press : .release, reduceMotion: reduced), value: pose)
        }
    }
}
