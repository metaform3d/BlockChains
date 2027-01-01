import LCommon
import Jynx
import Observation

/// How long animations take, in seconds
enum Times {
    /// A block moving to the next square
    static let slideBlock: Float = 0.33
    /// Each block fading out when it is destroyed
    static let fadeBlock: Float = 0.5
    /// How much later the fade starts for each cell to the right and down
    static let fadeWaveDelay = GameVec(0.05, 0.02)
    /// The flash along a line that is destroyed
    static let smashLine: Float = 0.8
    /// After an effect starts, before the walls it damages do
    static let wallDelay: Float = 0.15
    /// A damaged wall fading to its new graphic
    static let fadeWall: Float = 0.35
    /// The longest that the dust from a damaged wall lasts
    static let wallDust: Float = 0.8
    /// Before what the first blocks set off starts
    static let secondaryDelay: Float = 0.2
    /// After a nuke turns blocks into shots, before the first of them fires
    static let volleyFuse: Float = 0.3
    /// From one of these shots firing to the next
    static let volley: Float = 0.6
    /// Showing a possible swap: the block moving out, and back again
    static let hintOut: Float = 0.5
    static let hintBack: Float = 0.3
}

/// The board, as big as fits in the middle of the window above the controls, up to the maximum zoom.
@Observable
final class BoardPlacement: LayerPlacement {
    private let context: AppContext
    private let board: GameVec

    init(context: AppContext, board: GameVec) {
        self.context = context
        self.board = board
    }

    func place(in parent: Rect) -> LayerGeometry {
        var parent = parent
        parent.height = max(parent.height - Controls.height * context.displayScale, 1)
        let width = Double(board.x), height = Double(board.y)
        let unitsPerPixel = max(width / parent.width, height / parent.height,
                                1 / (GameGraphics.maxZoom * context.displayScale))
        return AnchoredPlacement(size: .fixed(width: width / unitsPerPixel, height: height / unitsPerPixel),
                                 pin: .middleCenter, scale: unitsPerPixel).place(in: parent)
    }
}

/// The game on screen: a layer covering the board, with game units as its coordinates.
@MainActor
class GameWindow: Layer, SharedDrawing {
    let placement: any LayerPlacement
    let acceptsFocus = true

    let game: GameLogic
    let graphics: GameGraphics
    var animation: any Animated?
    var downPos: GameVec?
    /// Where the pointer is, or nil when it is outside the board
    var mousePos: GameVec?
    let settings = Settings()

    var grid: Square.Grid { game.state.grid }

    init(game: GameLogic, context: AppContext) {
        self.game = game
        self.graphics = .init(game: game)
        self.placement = BoardPlacement(context: context, board: graphics.boardSize)
        game.startGame()
    }

    func update(_ time: FrameTime) {
        let dt = Float(time.step / settings.slowMotion.dilation)
        graphics.update(dt: dt)
        guard let root = animation else { return }
        root.update(dt: dt)
        if root.done {
            if let cascade = animateMultiCascade() {
                animation = cascade
            } else if let scoring = animateScoring() {
                animation = scoring
            } else {
                animation = nil
                guard !game.anyPossibleSwap() else { return }
                // a new board only if solids leave no room for any swap
                if !game.recolor() { game.startGame() }
            }
        }
    }

    func animateSwap(_ a: Square, _ b: Square) -> any Animated? {
        guard let swap = game.state.validSwap(a, b) else { return nil }
        let moveTo = AnimationGang(.parallel, [
            animateBlock(a, sq0: a, sq1: b),
            animateBlock(b, sq0: b, sq1: a),
        ])
        if let shot = game.state.nukeShotSwap(swap), let volleys = game.fireworks(swap) {
            return AnimationGang(.serial, [
                moveTo,
                AnimationEvent {
                    self.game.apply(deltas: [swap])
                    self.game.state.makeShots(color: shot.color, axis: shot.axis)
                },
                animateFireworks(volleys)
            ])
        }
        let direct = game.state.swapDirectScoring(swap) + game.precomputeSwapScore(a, b)
        if direct.isEmpty {
            return AnimationGang(.serial, [
                moveTo,
                AnimationGang(.parallel, [
                    animateBlock(a, sq0: b, sq1: a),
                    animateBlock(b, sq0: a, sq1: b),
                ])
            ])
        }
        return AnimationGang(.serial, [
            moveTo,
            AnimationEvent { 
                self.game.apply(deltas: [swap])
            },
            animateScoring(direct: direct, swap: swap)!
        ])
    }

    func animateFireworks(_ volleys: [[GameState.Blast]]) -> any Animated {
        func delayed(_ delay: Float, _ anim: any Animated) -> any Animated {
            AnimationGang(.serial, [AnimationInterval(total: delay), anim])
        }
        return AnimationGang(.parallel, volleys.enumerated().map { i, blasts in
            delayed(Times.volleyFuse + Float(i) * Times.volley, AnimationGang(.parallel, blasts.enumerated().map { j, blast in
                delayed(Float(j) * Times.secondaryDelay,
                        // only these squares: others on the lines may be shots waiting to fire
                        animateEffects(blast.lines, erased: blast.erased, apply: [.score(blast.erased, nil)]))
            }))
        })
    }

    func animateScoring() -> any Animated? {
        animateScoring(direct: game.state.allComboScores)
    }

    func animateScoring(direct: [GameState.Delta], swap: GameState.Delta? = nil) -> any Animated? {
        let later = game.state.secondaryScoring(swap, direct: direct)
        let directScore = animateScoring(events: direct)
        let laterScore = animateScoring(events: later)

        if let directScore {
            if let laterScore {
                return AnimationGang(.parallel, [
                    directScore,
                    AnimationGang(.serial, [
                        AnimationInterval(total: Times.secondaryDelay),
                        laterScore
                    ])
                ])
            } else {
                return directScore
            }
        } else {
            assert(laterScore == nil)
        }
        return nil
    }

    func animateScoring(events: [GameState.Delta]) -> any Animated? {
        guard !events.isEmpty else { return nil }
        return animateEffects(events, erased: events.flatMap(game.state.blocksErased), apply: events)
    }

    /// The lines, fading blocks and wall damage of events that happen together. `changes` are
    /// applied to the board when the blocks have faded.
    func animateEffects(_ events: [GameState.Delta], erased: [Square], apply changes: [GameState.Delta]) -> any Animated {
        var anim: [any Animated] = []
        for event in events {
            switch event {
            case .line(let origin, let axis):
                anim.append(LineSmasher(graphics, origin, axis: axis, time: Times.smashLine))
            case .score:
                break
            default:
                fatalError()
            }
        }
        // the blocks go as soon as they have faded, or they would show again until the rest is done
        anim.append(AnimationGang(.serial, [
            BlockFader(erased, time: erased.isEmpty ? 0 : Times.fadeBlock),
            AnimationEvent {
                self.game.apply(deltas: changes)
            }
        ]))
        let walls = game.wallsDamaged(by: events)
        if !walls.isEmpty {
            anim.append(AnimationGang(.serial, [
                AnimationInterval(total: Times.wallDelay),
                WallDamager(game, walls)
            ]))
        }
        return AnimationGang(.parallel, anim)
    }

    func animateMultiCascade() -> any Animated? {
        let stages = game.multiCascade(emit: settings.emitMode)
        guard !stages.isEmpty else { return nil }
        return AnimationGang(.serial, stages.flatMap { stage -> [any Animated] in
            let slides = stage.compactMap { event -> (any Animated)? in
                guard case .slide(let src, let dst) = event else { return nil }
                return animateBlock(src, sq0: src, sq1: dst)
            }
            return [
                AnimationGang(.parallel, slides),
                AnimationEvent {
                    self.game.apply(deltas: stage)
                }
            ]
        })
    }

    func animatePossibleSwaps() -> any Animated? {
        var anim: [any Animated] = []
        for swap in game.allPossibleSwaps() {
            guard case .swap(let a, let b) = swap else { continue }
            func moveOne(_ a: Square, _ b: Square) -> any Animated {
                let vA = graphics.center(a)
                let vB = graphics.center(b)
                let pp = 0.2 * (vB - vA) + vA
                return AnimationGang(.serial, [
                    BlockInterpolate(spot: a, time: Times.hintOut, from: vA, to: pp, curve: .easeOutBounce),
                    BlockInterpolate(spot: a, time: Times.hintBack, from: pp, to: vA)
                ])
            }
            anim.append(AnimationGang(.parallel, [
                moveOne(a, b),
                moveOne(b, a)
            ]))
        }
        return AnimationGang(.parallel, anim)
    }

    func animateBlock(_ spot: Square, sq0: Square, sq1: Square) -> BlockInterpolate {
        .init(spot: spot, time: Times.slideBlock, from: graphics.center(sq0), to: graphics.center(sq1))
    }

    func animModifyBlock(_ spot: Square) -> GameGraphics.BlockInfo? {
        guard let root = animation else { return nil }
        return root.queryActive { anim in
            guard let blk = anim as? BlockAnimation else { return nil }
            return blk.modifyBlock(spot)
        }
    }

    func animDraw(_ graphics: GameGraphics) {
        guard let root = animation else { return }
        root.enumActive { anim in
            guard let blk = anim as? BlockAnimation else { return }
            blk.draw(graphics)
        }
    }

    func draw(_ target: SharedDrawContext) {
        graphics.context = target.canvas
        graphics.drawSolids()
        for spot in grid.allSquares {
            guard let base = graphics.blockInfo(spot) else { continue }
            let block = base.with(animModifyBlock(spot))
            graphics.draw(block)
        }
        animDraw(graphics)
        graphics.context = nil
    }

    /// Positions in `event` are in game units, like all of the game's drawing
    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerExit:
            mousePos = nil
        default:
            if let (x, y) = event.position { mousePos = .init(Float(x), Float(y)) }
        }

        guard animation == nil else {
            downPos = nil
            return true
        }
        if case .keyDown(let key, isRepeat: false) = event { keyDown(key) }

        switch event {
        case .pointerDown:
            downPos = mousePos
        case .pointerUp:
            guard let down = downPos, let up = mousePos else { return true }
            swipe(from: down, to: up)
        default:
            break
        }
        return true
    }

    private func keyDown(_ key: Key) {
        func insertBlock(_ type: GameState.BlockType) {
            guard let mousePos, let spot = graphics.cell(mousePos) else { return }
            var insert = type
            if case .colorShot(_, let axis) = type {
                if case .plain(let col) = game.state.board[spot] {
                    insert = .colorShot(col, axis)
                } else {
                    insert = .colorShot(game.rng.integer(GameGraphics.blockColor.count), axis)
                }
            }
            game.state.board[spot] = insert
        }
        switch key {
        case .space:
            animation = animatePossibleSwaps()
        case .letter("H"):
            insertBlock(.colorShot(-1, .x))
        case .letter("V"):
            insertBlock(.colorShot(-1, .y))
        case .letter("B"):
            insertBlock(.bomb)
        case .letter("N"):
            insertBlock(.nuke)
        case .digit(1):
            insertBlock(.wall(1))
        case .digit(2):
            insertBlock(.wall(2))
        case .digit(3):
            insertBlock(.wall(3))
        case .letter("S"):
            insertBlock(.solid)
        case .letter("Z"):
            for s in grid.allSquares {
                let b = (s.x + s.y) % 2
                game.state.board[s] = .plain(b)
            }
        default:
            for color in GameGraphics.blockColor.indices where key == .numpad(color + 1) {
                insertBlock(.plain(color))
            }
        }
    }

    private func swipe(from down: GameVec, to up: GameVec) {
        func swipe(dx: Trinary, dy: Trinary) {
            guard let pos0 = graphics.cell(down) else { return }
            let pos1 = Square(x: pos0.x + dx.sign, y: pos0.y + dy.sign)
            animation = animateSwap(pos0, pos1)
        }
        let delta = up - down
        let ax = abs(delta.x)
        let ay = abs(delta.y)
        if ax > 12 && ax > ay * 3 {
            swipe(dx: .init(sign: Int(delta.x)), dy: .none)
        } else if ay > 12 && ay > ax * 3 {
            swipe(dx: .none, dy: .init(sign: Int(delta.y)))
        }
    }
}
