import Jynx
import JynxUI
import Observation

/// Plays the animations slower, to check them
@Observable @MainActor
final class SlowMotion {
    var isOn = true
    /// How many times slower
    var factor = 3.0

    var factorText: String { "\(factor.formatted(decimals: 1))x" }

    /// What to divide time by
    var dilation: Double { isOn ? factor : 1 }
}

/// What the controls change
@Observable @MainActor
final class Settings {
    let slowMotion = SlowMotion()
    var emitMode = EmitMode.random
}

/// The controls in a strip along the bottom of the window
@MainActor
struct Controls {
    /// Height of the strip, in points
    static let height = 44.0

    let layout: Layout<Settings>

    init(settings: Settings) {
        layout = Layout(settings, theme: .dark, .hStack(gap: 12, [
            .text("Slow motion").vAlign(.center),
            .toggle(\.slowMotion.isOn, look: .switch).vAlign(.center),
            .slider(\.slowMotion.factor, in: 1...10, step: 0.5).frame(width: 160).enable(\.slowMotion.isOn).vAlign(.center),
            .text(\.slowMotion.factorText).frame(width: 60).enable(\.slowMotion.isOn).vAlign(.center),
            .text("New blocks").vAlign(.center),
            .choice([("Random", EmitMode.random), ("Stable", .stable), ("Active", .active)], selection: \.emitMode)
                .vAlign(.center),
        ]).centered())
    }

    func arrange(in context: AppContext) {
        let scale = context.displayScale
        let width = Double(context.width) / scale, height = Double(context.height) / scale
        layout.arrange(in: Rect(x: 0, y: height - Controls.height, width: width, height: Controls.height), scale: scale,
                       shrinkingTo: 0.5)
    }
}
