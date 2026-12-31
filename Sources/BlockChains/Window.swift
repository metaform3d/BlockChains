import LCommon
import Jynx
import Observation

/// The board, as big as fits in the middle of the window, up to the maximum zoom.
@Observable
final class BoardPlacement: LayerPlacement {
    private let context: AppContext
    private let board: GameVec

    init(context: AppContext, board: GameVec) {
        self.context = context
        self.board = board
    }

    func place(in parent: Rect) -> LayerGeometry {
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

    var grid: Square.Grid { game.state.grid }

    init(game: GameLogic, context: AppContext) {
        self.game = game
        self.graphics = .init(game: game)
        self.placement = BoardPlacement(context: context, board: graphics.boardSize)
        game.startGame()
    }

    func update(_ time: FrameTime) {
        let dt = Float(time.step)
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
                game.startGame()
            }
        }
    }

    func animateSwap(_ a: Square, _ b: Square) -> any Animated? {
        guard let swap = game.state.validSwap(a, b) else { return nil }
        let moveTo = AnimationGang(.parallel, [
            animateBlock(a, sq0: a, sq1: b),
            animateBlock(b, sq0: b, sq1: a),
        ])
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
                        AnimationInterval(total: 0.2),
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
        var anim: [any Animated] = []
        var fade: [Square] = []
        for event in events {
            fade.append(contentsOf: game.state.blocksErased(delta: event))
            switch event {
            case .line(let origin, let axis):
                anim.append(LineSmasher(graphics, origin, axis: axis, time: 0.8))
            case .score:
                break
            default:
                fatalError()
            }
        }
        if !fade.isEmpty {
            anim.append(BlockFader(fade, time: 1.2))
        }
        guard !anim.isEmpty else { return nil }
        return AnimationGang(.serial, [
            AnimationGang(.parallel, anim),
            AnimationEvent { 
                self.game.apply(deltas: events)
            }
        ])
    }

    func animateCascade() -> any Animated? {
        let events = game.cascade()
        guard !events.isEmpty else { return nil }
        var anim: [any Animated] = []
        for event in events {
            switch event {
            case .slide(let src, let dest):
                anim.append(animateBlock(src, sq0: src, sq1: dest))
            case .emit:
                break
            default:
                fatalError()
            }
        }
        return AnimationGang(.serial, [
            AnimationGang(.parallel, anim),
            AnimationEvent { 
                self.game.apply(deltas: events)
            }
        ])
    }

    func animateMultiCascade() -> any Animated? {
        var events = game.multiCascade()
        guard !events.isEmpty else { return nil }
//        print("cascade: \(events)")
        var serial: [any Animated] = []
        while !events.isEmpty {
            var destinations: Set<Square> = []
            var stage: [GameState.Delta] = []
            var anim: [any Animated] = []
            while let next = events.first {
                var current = false
                switch next {
                case .slide(let src, let dst):
                    if !destinations.contains(src) {
                        current = true
                        assert(!destinations.contains(dst))
                        anim.append(animateBlock(src, sq0: src, sq1: dst))
                        destinations.insert(dst)
                    }
                case .emit(let spot, _):
                    destinations.insert(spot)
                    current = true
                default:
                    fatalError()
                }
                guard current else { break }
                events.removeFirst()
                stage.append(next)
            }
//            print("  stage: \(stage)")
            serial.append(AnimationGang(.parallel, anim))
            serial.append(AnimationEvent { 
                self.game.apply(deltas: stage)
            })
        }
        return AnimationGang(.serial, serial)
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
                    BlockInterpolate(spot: a, time: 0.5, from: vA, to: pp, curve: .easeOutBounce),
                    BlockInterpolate(spot: a, time: 0.3, from: pp, to: vA)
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
        .init(spot: spot, time: 1.33, from: graphics.center(sq0), to: graphics.center(sq1))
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
