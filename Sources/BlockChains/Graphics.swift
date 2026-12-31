import LCommon
import Jynx

typealias GameVec = SIMD2<Float>

class GameGraphics {
    static let bgColor = Color(ColorF.black)
    static let blockColor: [ColorF] = [
        ColorF.blue,
        ColorF.green,
        ColorF.red,
        ColorF.yellow,
        ColorF.magenta,
    ]
    static let margin = GameVec(12, 12)
    static let cellSize = 32
    static let blockWidth = 22
    /// The most the board is enlarged to fit the window, in points per game unit
    static let maxZoom = 3.0

    enum BlockImage {
        case none
        case plain
        case shotH
        case shotV
        case bomb
        case nuke
        case wall1
        case wall2
        case wall3
    }
    struct BlockInfo {
        let image: BlockImage
        let color: Int?
        let opacity: Float?
        let position: GameVec?
        let hide: Bool?

        init(
            _ image: BlockImage = .none, 
            color: Int? = nil, 
            opacity: Float? = nil, 
            position: GameVec? = nil, 
            hide: Bool? = nil
        ) {
            self.image = image
            self.color = color
            self.opacity = opacity
            self.position = position
            self.hide = hide
        }

        func with(_ over: BlockInfo?) -> BlockInfo {
            .init(
                image,
                color: over?.color ?? color, 
                opacity: over?.opacity ?? opacity, 
                position: over?.position ?? position, 
                hide: over?.hide ?? hide
            )
        }

        var indexColor: Color {
            guard let color else { fatalError() }
            return fadeColor(GameGraphics.blockColor[color])
        }

        func fadeColor(_ colF: ColorF) -> Color {
            guard let opacity else { return Color(colF) }
            return Color(colF.with(alpha: opacity))
        }
    }

    let game: GameLogic
    var context: SharedCanvas?
    var time: Float = 0

    /// The outline of a wall, around its center
    static let wallPoints: [GameVec] = [
        [-15, 5], [-10, 15], [15, 15], [15, -5], [10, -15], [-15, -15]
    ]

    init(game: GameLogic) {
        self.game = game
    }

    func update(dt: Float) {
        time += dt
    }

    func blockInfo(_ spot: Square) -> BlockInfo? {
        guard let block = game.state.board[spot] else { return nil }
        let pos = center(spot)
        switch block {
        case .empty, .undefined:
            return nil
        case .solid:
            return nil // drawn by drawSolids
        case .plain(let color):
           return .init(.plain, color: color, position: pos)
        case .colorShot(let color, let axis):
           return .init(axis == .x ? .shotH : .shotV, color: color, position: pos)
        case .wall(let level):
            return .init(GameGraphics.wallImage(level), position: pos)
        case .bomb:
            return .init(.bomb, position: pos)
        case .nuke:
            return .init(.nuke, position: pos)
        }
    }

    static func wallImage(_ level: Int) -> BlockImage {
        switch level {
        case 1: .wall1
        case 2: .wall2
        case 3: .wall3
        default: fatalError()
        }
    }

    @MainActor func draw(_ info: BlockInfo) {
        guard info.hide != true else { return }
        guard let pos = info.position else { fatalError() }
        let x = Double(pos.x), y = Double(pos.y)
        switch info.image {
        case .none:
            break
        case .plain, .shotH, .shotV:
            let width = Double(GameGraphics.blockWidth)
            fillRect(x: x, y: y, width: width, height: width, color: info.indexColor)
            if info.image == .plain { return }
            let (w, h): (Double, Double) = info.image == .shotH ? (24, 4) : (4, 24)
            fillRect(x: x, y: y, width: w, height: h, color: info.fadeColor(.white))
        case .bomb:
            context?.fillCircle(x: x, y: y, radius: 10, color: info.fadeColor(.white))
        case .nuke:
            // the outline lies outside the circle
            let line = 1.2
            context?.fillCircle(x: x, y: y, radius: 10, color: info.fadeColor(.black))
            context?.strokeCircle(x: x, y: y, radius: 10 + line / 2, color: info.fadeColor(.white), lineWidth: line)
        case .wall1, .wall2, .wall3:
            let wide: Float = switch info.image {
                case .wall1: 4
                case .wall2: 7
                case .wall3: 10
                default: fatalError()
            }
            // the outline lies inside the shape
            context?.stroke(wallPath(at: pos, inset: wide / 2), color: info.fadeColor(.white), lineWidth: Double(wide))
        }
    }

    /// Draw the outlines of the areas of solid blocks: lines between them and any other squares
    @MainActor func drawSolids() {
        func isSolid(_ spot: Square) -> Bool {
            if case .solid = game.state.board[spot] { true } else { false }
        }
        let line = 2.0
        let half = Double(GameGraphics.cellSize) / 2
        let length = 2 * half + line // so that lines meet at the corners
        for spot in game.state.grid.allSquares where isSolid(spot) {
            let pos = center(spot)
            let x = Double(pos.x), y = Double(pos.y)
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                let other = Square(x: spot.x + dx, y: spot.y + dy)
                guard game.state.grid.contains(other), !isSolid(other) else { continue }
                fillRect(x: x + Double(dx) * half, y: y + Double(dy) * half,
                         width: dx == 0 ? length : line, height: dy == 0 ? length : line, color: .white)
            }
        }
    }

    /// Fill a rectangle given its center
    @MainActor func fillRect(x: Double, y: Double, width: Double, height: Double, color: Color) {
        context?.fillRect(x: x - width / 2, y: y - height / 2, width: width, height: height, color: color)
    }

    /// The wall shape with every edge moved inwards by `inset`
    private func wallPath(at pos: GameVec, inset: Float) -> Path {
        let points = GameGraphics.wallPoints
        func inwardNormal(_ a: GameVec, _ b: GameVec) -> GameVec {
            let d = normalize(b - a)
            let n = GameVec(-d.y, d.x)
            return dot(n, a) > 0 ? -n : n
        }
        return Path { path in
            for (i, p) in points.enumerated() {
                let n0 = inwardNormal(points[(i + points.count - 1) % points.count], p)
                let n1 = inwardNormal(p, points[(i + 1) % points.count])
                let v = pos + p + (inset / (1 + dot(n0, n1))) * (n0 + n1)
                if i == 0 {
                    path.move(to: Double(v.x), Double(v.y))
                } else {
                    path.line(to: Double(v.x), Double(v.y))
                }
            }
            path.close()
        }
    }
    
    /// The whole board, with the margin on every side
    var boardSize: GameVec {
        (game.state.grid.size * GameGraphics.cellSize).asFloat + 2 * GameGraphics.margin
    }

    func center(_ spot: Square) -> GameVec {
        let cell = cell(spot)
        return cell.position + 0.5 * cell.size
    }

    func cell(_ spot: Square) -> (position: GameVec, size: GameVec) {
        return ((spot * GameGraphics.cellSize).asFloat + GameGraphics.margin, 
                .init(repeating: Float(GameGraphics.cellSize)))
    }
    
    func cell(_ pos: GameVec) -> Square? {
        let rel = pos - GameGraphics.margin
        // Int() rounds towards zero, which would put positions just outside in the first row or column
        guard rel.x >= 0, rel.y >= 0 else { return nil }
        let spot = Square(x: Int(rel.x) / GameGraphics.cellSize, y: Int(rel.y) / GameGraphics.cellSize)
        return game.state.grid.contains(spot) ? spot : nil
    }
}

protocol BlockAnimation: Animated {
    func modifyBlock(_ spot: Square) -> GameGraphics.BlockInfo?
    @MainActor func draw(_ graphics: GameGraphics)
}

extension BlockAnimation {

    func modifyBlock(_ spot: Square) -> GameGraphics.BlockInfo? {
        return nil
    }

    @MainActor func draw(_ graphics: GameGraphics) {
    }
}

class BlockBlocker: BlockAnimation {
    let spots: Set<Square>
    let val: AnimationInterval

    init(spots: [Square], time: Float) {
        self.spots = .init(spots)
        self.val = .init(total: time)
    }

    func modifyBlock(_ spot: Square) -> GameGraphics.BlockInfo? {
        guard spots.contains(spot) else { return nil }
        return .init(hide: true)
    }

    func update(dt: Float) { val.update(dt: dt) }
    var remainder: Float? { val.remainder }
}

class BlockInterpolate: BlockAnimation {
    let spot: Square
    let val: AnimationInterval
    let v0, v1: GameVec
    let curve: AnimationCurve

    init(spot: Square, time: Float, from v0: GameVec, to v1: GameVec, curve: AnimationCurve = .linear) {
        self.spot = spot
        self.val = .init(total: time)
        self.v0 = v0
        self.v1 = v1
        self.curve = curve
    }

    func modifyBlock(_ spot: Square) -> GameGraphics.BlockInfo? {
        guard spot == self.spot else { return nil }
        return .init(position: val.curve(curve) * (v1 - v0) + v0)
    }

    func update(dt: Float) { val.update(dt: dt) }
    var remainder: Float? { val.remainder }
}

/// Fades blocks out in a wave, mostly from left to right but also from top to bottom
class BlockFader: BlockAnimation {
    /// When each block starts to fade; the first starts at zero
    let starts: [Square: Float]
    /// How long each block takes to fade
    let fadeTime: Float
    let val: AnimationInterval

    init(_ locs: [Square], time: Float) {
        let delays = locs.map { dot($0.asFloat, Times.fadeWaveDelay) }
        let first = delays.min() ?? 0
        let last = delays.max() ?? 0
        // the same block can be in more than one combo
        self.starts = .init(zip(locs, delays.map { $0 - first }), uniquingKeysWith: { a, _ in a })
        self.fadeTime = time
        self.val = .init(total: time + last - first)
    }

    func modifyBlock(_ spot: Square) -> GameGraphics.BlockInfo? {
        guard let start = starts[spot] else { return nil }
        let elapsed = val.fraction * val.total - start
        return .init(opacity: 1 - max(0, min(1, elapsed / fadeTime)))
    }

    func update(dt: Float) { val.update(dt: dt) }
    var remainder: Float? { val.remainder }
}

/// Takes a level off walls: the old graphic fades to the new one, with a puff of dust
class WallDamager: BlockAnimation {
    struct Particle {
        let origin: GameVec
        let velocity: GameVec
        let size: Float
        /// How long it lasts
        let life: Float
    }

    /// How fast the dust speeds up downwards, in game units
    static let gravity: Float = 50
    static let particlesPerWall: Float = 16

    let game: GameLogic
    let spots: Set<Square>
    let val: AnimationInterval
    /// The levels the walls had, once it has started
    private var oldLevels: [Square: Int]?
    private var particles: [Particle] = []

    init(_ game: GameLogic, _ spots: Set<Square>) {
        self.game = game
        self.spots = spots
        self.val = .init(total: max(Times.fadeWall, Times.wallDust))
    }

    func update(dt: Float) {
        if oldLevels == nil { start() }
        val.update(dt: dt)
    }

    var remainder: Float? { val.remainder }

    /// The board gets the new walls now, and the old ones fade out on top of them
    private func start() {
        let levels = game.damageWalls(spots)
        oldLevels = levels
        let rng = game.rng
        for spot in levels.keys {
            let center = (spot.asFloat + GameVec(0.5, 0.5)) * Float(GameGraphics.cellSize) + GameGraphics.margin
            for _ in 0 ..< rng.poisson(lambda: WallDamager.particlesPerWall) {
                let offset = GameVec(rng.range(-14, 14), rng.range(-14, 14))
                particles.append(.init(
                    origin: center + offset,
                    velocity: 1.2 * offset + GameVec(rng.range(-8, 8), rng.range(-8, 8)),
                    size: rng.range(1.5, 3.5),
                    life: rng.range(0.5, 1) * Times.wallDust
                ))
            }
        }
    }

    @MainActor func draw(_ graphics: GameGraphics) {
        let time = val.fraction * val.total
        // the new graphic lies within the old one, so fading only the old one is a cross-fade
        let opacity = 1 - time / Times.fadeWall
        if opacity > 0 {
            for (spot, level) in oldLevels ?? [:] {
                graphics.draw(.init(GameGraphics.wallImage(level), opacity: min(1, opacity), position: graphics.center(spot)))
            }
        }
        for particle in particles where time < particle.life {
            let pos = particle.origin + time * particle.velocity + GameVec(0, 0.5 * WallDamager.gravity * time * time)
            let color = ColorF.white.with(alpha: 0.8 * (1 - time / particle.life))
            graphics.fillRect(x: Double(pos.x), y: Double(pos.y), width: Double(particle.size),
                              height: Double(particle.size), color: Color(color))
        }
    }
}

class LineSmasher: BlockAnimation {
    let rect: Rect
    let val: AnimationInterval

    init(_ graphics: GameGraphics, _ center: Square, axis: Axis2D, time: Float) {
        self.val = .init(total: time)
        let dim = (graphics.game.state.grid.size * GameGraphics.cellSize).asDouble
        let offX = Double(GameGraphics.margin.x) + 7.5
        let offY = Double(GameGraphics.margin.y) + 7.5
        let pos = graphics.center(center)
        self.rect = switch axis {
        case .x: .init(x: offX, y: Double(pos.y) - 3, width: dim.x - 15, height: 6)
        case .y: .init(x: Double(pos.x) - 3, y: offY, width: 6, height: dim.y - 15)
        }
    }

    @MainActor func draw(_ graphics: GameGraphics) {
        let col = ColorF.white.with(alpha: 1 - val.curve(.easeInQuart))
        graphics.context?.fillRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height, color: Color(col))
    }

    func update(dt: Float) { val.update(dt: dt) }
    var remainder: Float? { val.remainder }
}

