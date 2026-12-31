import Jynx

@main
struct BlockChains: App {
    static let config = AppConfig(title: "Block Game", width: 800, height: 600, frames: .continuous)

    let context: AppContext
    let window: GameWindow

    init(context: AppContext) {
        self.context = context
        self.window = GameWindow(game: GameLogic(), context: context)
        context.addLayer(window)
    }

    func handle(_ event: InputEvent) -> Bool {
        // a click beside the board focuses the app: give the keys back to the game
        if case .pointerDown = event { context.focus(window) }
        return false
    }

    func draw(_ frame: GPUFrame) {
        // the game's layer draws over this
        frame.renderPass(clear: GameGraphics.bgColor) { _ in }
    }
}
