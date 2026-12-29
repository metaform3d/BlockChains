import Jynx

@main
struct BlockChains: App {
    static let config = AppConfig(title: "Block Game", width: 800, height: 600, frames: .continuous)

    let context: AppContext
    let canvas: Canvas
    let window = GameWindow(game: GameLogic())

    init(context: AppContext) {
        self.context = context
        self.canvas = Canvas(gpu: context.gpu)
    }

    func handle(_ event: InputEvent) -> Bool {
        // the game works in points, Jynx in pixels
        window.event(event.converted(originX: 0, originY: 0, scale: 1 / context.displayScale))
        return true
    }

    func update(_ time: FrameTime) {
        window.update(dt: Float(time.delta))
    }

    func draw(_ frame: GPUFrame) {
        canvas.withState {
            canvas.scale(context.displayScale)
            window.draw(context: canvas)
        }
        frame.renderPass(clear: GameGraphics.bgColor) { pass in canvas.render(in: pass) }
    }
}
