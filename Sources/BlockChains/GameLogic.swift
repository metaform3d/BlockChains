import LCommon

// TODO: if a swap creates a shot, but also fires a shot, the new shot is destroyed too
// TODO: swap actions for bombs and rainbows

// MARK: Game State
// A single state of the game board and it's various valid transformations

struct GameState {
    enum BlockType {
        case empty
        case wall(Int)
        /// An obstacle that never moves and can't be destroyed
        case solid
        case plain(Int)
        case colorShot(Int, Axis2D)
        case bomb
        case nuke
        case undefined

        var color: Int? {
            switch self {
            case .plain(let color): return color
            case .colorShot(let color, _): return color
            default: return nil
            }
        }

        var mobile: Bool {
            switch self {
            case .plain, .colorShot, .bomb, .nuke: true
            case .empty, .wall, .solid, .undefined: false
            }
        }

        func match(_ other: BlockType) -> Bool {
            guard let c1 = self.color, let c2 = other.color else { return false }
            return c1 == c2
        }
    }

    enum Delta: CustomStringConvertible {
        case swap(Square, Square)
        case score([Square], (Square, BlockType)?)
        case slide(Square, Square)
        case emit(Square, BlockType)
        case line(Square, Axis2D)

        var description: String {
            switch self {
            case .swap(let a, let b):
                "swap(\(a), \(b))"
            case .score(let squares, let opt):
                "score(#\(squares.count), \(opt.map { _ in "+" } ?? "-"))"
            case .slide(let s, let d):
                "slide(\(s), \(d))"
            case .emit(let spot, _):
                "emit(\(spot))"
            case .line(let origin, let axis):
                "line(\(origin), \(axis))"
            }
        }
    }

    enum ComboType: Int {
        case triple
        case colorShot
        case bomb
        case nuke
    }
    enum Symmetry {
        case hv
        case rot

        func forms(_ seq: [Square]) -> [[Square]] {
            switch self {
            case .hv:
                return [
                    seq, 
                    seq.map { Square(x: $0.y, y: $0.x) }
                ]
            case .rot:
                return [
                    seq,
                    seq.map { Square(x: -$0.y, y: $0.x) },
                    seq.map { Square(x: $0.y, y: -$0.x) },
                    seq.map { Square(x: -$0.x, y: -$0.y) }
                ]
            }
        }
    }
    struct Combo {
        let type: ComboType
        let squares: [Square]
        let start: Int
    }
    struct ComboPrototype {
        let type: ComboType
        let squares: [Square]
        let starts: [Int]
        let symmetry: Symmetry
    }
    static let prototypes: [ComboPrototype] = [
        .init(
            type: .nuke,
            squares: [[0,0], [0,1], [0,2], [0,3], [0,4]], 
            starts: [2],
            symmetry: .hv
        ), .init(
            type: .bomb,
            squares: [[0,0], [0,1], [0,2],
                      [1,0],
                      [2,0]],
            starts: [0],
            symmetry: .rot
        ), .init(
            type: .bomb,
            squares: [[0,0],
                      [1,0], [1,1], [1,2],
                      [2,0]],
            starts: [1],
            symmetry: .rot
        ), .init(
            type: .colorShot,
            squares: [[0,0], [0,1], [0,2], [0,3]], 
            starts: [1, 2],
            symmetry: .hv
        ), .init(
            type: .triple,
            squares: [[0,0], [0,1], [0,2]], 
            starts: [0, 1, 2],
            symmetry: .hv
        )
    ]

    var board: Square.GridField<Square.Grid, BlockType>

    init() {
        self.board = .init(grid: .init(square: 8), value: .empty)
    }

    var grid: Square.Grid { board.grid }

    func validSwap(_ a: Square, _ b: Square) -> Delta? {
        guard let pa = board[a], let pb = board[b], pa.mobile && pb.mobile else { return nil }
        let d = a - b
        guard (d.x == 0 && abs(d.y) == 1) || (d.y == 0 && abs(d.x) == 1) else { fatalError() }
        return .swap(a, b)
    }

    func validSlide(_ src: Square, _ dest: Square) -> Delta? {
        guard let bsrc = board[src], bsrc.mobile, case .empty = board[dest] else { return nil }
        let d = dest - src
        guard d.y == 1 && abs(d.x) <= 1 else { fatalError() }
        return .slide(src, dest)
    }

    func validLine(_ origin: Square, _ axis: Axis2D) -> Delta? {
        guard grid.contains(origin) else { return nil }
        return .line(origin, axis)
    }

    mutating func randomize(_ rand: () -> BlockType) {
        for pos in grid.allSquares {
            board[pos] = rand()
        }
    }

    mutating func stabilize(_ randCol: () -> Int) {
        while true {
            guard let mid = anyTriple() else { break }
            switch board[mid] {
            case .plain:
                board[mid] = .plain(randCol())
            case .colorShot(_, let axis):
                board[mid] = .colorShot(randCol(), axis)
            default:
                fatalError()
            }
        }
    }

    func isTriple(_ p1: Square) -> Bool {
        func isTriple(_ step: Square) -> Bool {
            let p0 = p1 - step
            let p2 = p1 + step
            guard 
                let blk0 = board[p0],
                let blk1 = board[p1],
                let blk2 = board[p2]
            else { return false }
            return blk1.match(blk0) && blk1.match(blk2)
        }
        return isTriple(.left) || isTriple(.down)
    }

    func anyTriple() -> Square? {
        for p1 in grid.allSquares {
            if isTriple(p1) {
                return p1
            }
        }
        return nil
    }

    func matchCombo(_ spot: Square) -> Combo? {
        guard let color = board[spot]?.color else { return nil }
        func match(_ combo: Combo, _ spot: Square) -> Combo? {
            let offset = spot - combo.squares[combo.start]
            for test in combo.squares {
                guard let col = board[test + offset]?.color, col == color else { return nil }
            }
            return .init(
                type: combo.type, 
                squares: combo.squares.map { $0 + offset }, 
                start: combo.start
            )
        }

        for proto in GameState.prototypes {
            for seq in proto.symmetry.forms(proto.squares) {
                for baseIndex in proto.starts {
                    let combo = Combo(
                        type: proto.type,
                        squares: seq,
                        start: baseIndex
                    )
                    if let res = match(combo, spot) {
                        return res
                    }
                }
            }
        }
        return nil
    }

    func validCombos(_ all: [Combo]) -> [Combo] {
        var result: [Combo] = []
        let sorted = all.sorted { $0.type.rawValue < $1.type.rawValue }
        var used: Set<Square> = []
        for combo in sorted {
            guard combo.squares.allSatisfy({ !used.contains($0) }) else { continue }
            combo.squares.forEach { used.insert($0) }
            result.append(combo)
        }
        return result
    }

    var allValidCombos: [Combo] {
        validCombos(grid.allSquares.compactMap(matchCombo))
    }

    private func comboToScore(_ combo: Combo) -> Delta {
        let spot = combo.squares[combo.start]
        switch combo.type {
        case .triple: 
            return .score(combo.squares, nil)
        case .colorShot:
            guard let color = board[spot]?.color else { fatalError() }
            let size = Box2(fitting: combo.squares.map(\.asFloat)).size
            return .score(combo.squares, (spot, .colorShot(color, .init(shortAxis: size))))
        case .bomb:
            return .score(combo.squares, (spot, .bomb))
        case .nuke:
            return .score(combo.squares, (spot, .nuke))
        }
    }

    func comboDidScore(at spot: Square) -> Bool {
        matchCombo(spot) != nil
    }

    func comboScoreAfterSwap(_ swap: Delta) -> [Delta] {
        guard case .swap(let a, let b) = swap else { fatalError() }
        return [a, b].compactMap(matchCombo).map(comboToScore)
    }

    var allComboScores: [Delta] {
        allValidCombos.map(comboToScore)
    }

    var anyComboScores: Bool {
        grid.allSquares.contains(where: comboDidScore)
    }

    func swapDirectScoring(_ swap: Delta) -> [Delta] {
        func nukeColor(_ color: Int) -> [Delta] {
            [.score(
                grid.allSquares.filter { board[$0]?.color == color }, 
                nil
            )]
        }

        /// The line through `center`, where the bomb ends up, and those on either side of it
        func threeLines(_ center: Square, _ axis: Axis2D) -> [Delta] {
            let d: Square = axis == .x ? .down : .left
            return [validLine(center - d, axis), validLine(center, axis), validLine(center + d, axis)].compactMap(\.self)
        }

        guard case .swap(let a, let b) = swap else { fatalError() }
        guard let tA = board[a], let tB = board[b] else { return [] }
        switch (tA, tB) {
        case (.plain, .colorShot(_, let axis)):
            return [.line(a, axis)]
        case (.colorShot(_, let axis), .plain):
            return [.line(b, axis)]
        case (.colorShot(_, let axis1), .colorShot):
            return [.line(a, axis1), .line(b, axis1.opposite)]
        case (.plain, .bomb):
            let axis: Axis2D = a.x == b.x ? .y : .x
            return [.line(a, axis)]
        case (.bomb, .plain):
            let axis: Axis2D = a.x == b.x ? .y : .x
            return [.line(b, axis)]
        case (.bomb, .bomb):
            let axis: Axis2D = a.x == b.x ? .y : .x
            return [.line(a, axis), .line(b, axis.opposite)]
        case (.bomb, .colorShot(_, let axis)):
            return threeLines(b, axis)
        case (.colorShot(_, let axis), .bomb):
            return threeLines(a, axis)
        case (.bomb, .nuke):
            return threeLines(b, .x) + threeLines(b, .y)
        case (.nuke, .bomb):
            return threeLines(a, .x) + threeLines(a, .y)
        case (.nuke, .plain(let color)):
            return nukeColor(color)
        case (.plain(let color), .nuke):
            return nukeColor(color)
        case (.nuke, .nuke):
            return [.score(grid.allSquares.filter { board[$0]!.mobile }, nil)]
        default:
            return []
        }
    }

    /// Whether a swap does something whatever the colors around it
    func swapHasEffect(_ swap: Delta) -> Bool {
        !swapDirectScoring(swap).isEmpty || nukeShotSwap(swap) != nil
    }

    /// For a swap of a nuke and a shot: the color and axis of the shot, and where they both end up
    func nukeShotSwap(_ swap: Delta) -> (color: Int, axis: Axis2D, shot: Square, nuke: Square)? {
        guard case .swap(let a, let b) = swap else { fatalError() }
        return switch (board[a], board[b]) {
        case (.nuke, .colorShot(let color, let axis)): (color, axis, a, b)
        case (.colorShot(let color, let axis), .nuke): (color, axis, b, a)
        default: nil
        }
    }

    /// Turn the plain blocks of a color into shots
    mutating func makeShots(color: Int, axis: Axis2D) {
        for spot in grid.allSquares {
            if case .plain(color) = board[spot] { board[spot] = .colorShot(color, axis) }
        }
    }

    /// Shots firing at the same time, and all the blocks that they destroy
    struct Blast {
        let lines: [Delta]
        let erased: [Square]
    }

    /// Fire `shots` one after another. Each gives a volley: its own blast, then those of the
    /// other shots it sets off, and so on. The ones still to fire can't be destroyed before
    /// their turn. `nuke` goes with the first.
    func volleys(_ shots: [Square], nuke: Square) -> [[Blast]] {
        func shotLine(_ spot: Square, _ board: Square.GridField<Square.Grid, BlockType>) -> Delta? {
            guard case .colorShot(_, let axis) = board[spot] else { return nil }
            return .line(spot, axis)
        }
        var alt = self
        var waiting = Set(shots)
        var extra: Set<Square> = [nuke]
        return shots.map { shot in
            waiting.remove(shot)
            var blasts: [Blast] = []
            var lines = [shotLine(shot, alt.board)!]
            while !lines.isEmpty {
                let erased = Set(lines.flatMap(alt.blocksErased)).union(extra).subtracting(waiting)
                extra = []
                blasts.append(.init(lines: lines, erased: Array(erased)))
                lines = erased.filter { $0 != shot }.compactMap { shotLine($0, alt.board) }
                for spot in erased { alt.board[spot] = .empty }
            }
            return blasts
        }
    }

    func secondaryScoring(_ swap: Delta?, direct: [Delta]) -> [Delta] {
        var processed: Set<Square> = []
        if let swap {
            guard case .swap(let a, let b) = swap else { fatalError() }
            processed = [a, b]
        }
        var result: [Delta] = []
        var updates = direct
        while !updates.isEmpty {
            let destroyed = Set(updates.flatMap(blocksErased))
            updates = []
            for spot in destroyed {
                guard !processed.contains(spot), let blk = board[spot] else { continue }
                processed.insert(spot)
                switch blk {
                case .colorShot(_, let axis):
                    updates.append(.line(spot, axis))
                default:
                    break
                }
            }
            result += updates
        }
        return result
    }

    /// Squares that make a swap possible when `same` have one color: swapping `spot` with one
    /// of them lines all three up
    struct SwapSetup {
        let spot: Square
        let same: [Square]
        /// Those of the squares that are walls, to be destroyed first
        let walls: [Square]
    }

    /// The ways to make a swap possible by coloring blocks, filling empty squares and destroying
    /// walls. Only the best: those with the fewest walls, and of these the ones with the lowest.
    func bestSwapSetups() -> [SwapSetup] {
        func isWall(_ spot: Square) -> Bool {
            if case .wall = board[spot] { true } else { false }
        }
        func canColor(_ spot: Square) -> Bool {
            switch board[spot] {
            case .plain, .colorShot, .empty, .wall: true
            case .bomb, .nuke, .solid, .undefined, nil: false
            }
        }
        var best: [SwapSetup] = []
        var bestCost = (Int.max, 0)
        for start in grid.allSquares {
            for step: Square in [.right, .down] {
                let line = [start, start + step, start + step + step]
                for spot in line where canColor(spot) || board[spot]?.mobile == true {
                    let others = line.filter { $0 != spot }
                    guard others.allSatisfy(canColor) else { continue }
                    for dir: Square in [.left, .right, .up, .down] {
                        let from = spot + dir
                        guard !line.contains(from), canColor(from) else { continue }
                        let same = others + [from]
                        let walls = (same + [spot]).filter(isWall)
                        let cost = (walls.count, -walls.reduce(0) { $0 + $1.y })
                        if cost < bestCost {
                            best = []
                            bestCost = cost
                        }
                        if cost == bestCost { best.append(.init(spot: spot, same: same, walls: walls)) }
                    }
                }
            }
        }
        return best
    }

    func lineSquares(_ origin: Square, _ axis: Axis2D) -> [Square] {
        switch axis {
        case .x:
            return (0 ..< grid.width).map { Square(x: $0, y: origin.y) }
        case .y:
            return (0 ..< grid.height).map { Square(x: origin.x, y: $0) }
        }
    }

    /// The squares where new blocks appear: the top row, and those under a solid that blocks
    /// from elsewhere can't get to, either straight down or sideways.
    func emitters() -> Set<Square> {
        var result: Set<Square> = []
        /// Squares that blocks can get to, given what is in the way now
        var reachable: Set<Square> = []
        for y in 0 ..< grid.height {
            for x in 0 ..< grid.width {
                let spot = Square(x: x, y: y)
                switch board[spot]! {
                case .wall, .solid: continue
                default: break
                }
                let above = spot + .up
                if ![above, above + .left, above + .right].contains(where: reachable.contains) {
                    if y > 0 {
                        guard case .solid = board[above] else { continue }
                    }
                    result.insert(spot)
                }
                reachable.insert(spot)
            }
        }
        return result
    }

    /// One step of falling: moves that all happen at the same time, in an order they can be
    /// applied in. A block falls straight down whenever it can. It slides sideways only when
    /// it can't fall, into a hole that nothing will fall into from above.
    func slotGravity() -> [Delta] {
        var result: [Delta] = []
        var next = self
        let emitters = emitters()
        /// Blocks that moved in this step, which can't move again
        var arrived: Set<Square> = []

        func isEmpty(_ spot: Square) -> Bool {
            if case .empty = next.board[spot] { true } else { false }
        }
        func slide(from src: Square, to dest: Square) -> Bool {
            guard !arrived.contains(src), let slide = next.validSlide(src, dest) else { return false }
            next.apply(delta: slide)
            arrived.insert(dest)
            result.append(slide)
            return true
        }
        /// Whether a block, old or new, will come straight down to `spot`
        func isSupplied(_ spot: Square) -> Bool {
            var hole = spot
            while !emitters.contains(hole) {
                hole = hole + .up
                guard let block = next.board[hole] else { return false }
                if !isEmpty(hole) { return block.mobile }
            }
            return true
        }

        // from the bottom up, so that blocks follow those below them in the same step
        for y in (1 ..< grid.height).reversed() {
            let row = (0 ..< grid.width).map { Square(x: $0, y: y) }
            for spot in row where isEmpty(spot) {
                _ = slide(from: spot + .up, to: spot)
            }
            // the blocks still in the row above have something under them
            for spot in row where isEmpty(spot) && !isSupplied(spot) {
                let diag: [Square] = [spot + .up + .left, spot + .up + .right]
                let j = (spot.x + y) % 2
                if !slide(from: diag[j], to: spot) {
                    _ = slide(from: diag[1 - j], to: spot)
                }
            }
        }
        for spot in grid.allSquares where emitters.contains(spot) && isEmpty(spot) {
            result.append(.emit(spot, .undefined))
        }
        return result
    }

    func blocksErased(delta: Delta) -> [Square] {
        func basis() -> [Square] {
            switch delta {
            case .swap, .slide, .emit:
                return []
            case .score(let squares, let optNew):
                guard let optNew else { return squares }
                return squares.filter { $0 != optNew.0 }
            case .line(let origin, let axis):
                return lineSquares(origin, axis)
            }
        }
        return basis().filter { board[$0]?.mobile ?? false }
    }

    func blastDamage(delta: Delta) -> [Square] {
        switch delta {
        case .swap, .slide, .emit:
            return []
        case .score(let squares, _):
            var region: Set<Square> = []
            for s in squares {
                region.insert(s + .left)
                region.insert(s + .right)
                region.insert(s + .up)
                region.insert(s + .down)
            }
            region.subtract(squares)
            return region.filter(grid.contains)
        case .line(let origin, let axis):
            return lineSquares(origin, axis)
        }
    }

    mutating func apply(delta: Delta) {
        for spot in blocksErased(delta: delta) {
            board[spot] = .empty
        }
        switch delta {
        case .line: // erase only
            break
        case .swap(let a, let b):
            let valA = board[a]
            board[a] = board[b]
            board[b] = valA
        case .score(_, let genPair):
            if let genPair {
                board[genPair.0] = genPair.1
            }
        case .slide(let a, let b):
            board[b] = board[a]
            board[a] = .empty
        case .emit(let top, let type):
            board[top] = type
        }
    }

    mutating func apply(damage: Set<Square>) {
        for spot in damage {
            guard case .wall(let level) = board[spot] else { continue }
            if level > 1 {
                board[spot] = .wall(level - 1)
            } else {
                board[spot] = .empty
            }
        }
    }
}

// MARK: Game Logic
// The state of the board and alternate board evolutions

/// What the new blocks are like
enum EmitMode {
    /// Plain blocks of any color
    case random
    /// Plain blocks with colors that never make a match by themselves
    case stable
    /// Like random, but sometimes a shot or a bomb
    case active
}

class GameLogic {
    /// How often a new block is one of these, in active mode
    static let shotChance: Float = 0.06
    static let bombChance: Float = 0.02

    typealias Block = GameState.BlockType
    var state = GameState()
    let rng = Random()

    func startGame() {
        state.randomize { .plain(randomColor()) }
        state.stabilize(randomColor)
    }

    /// Make swaps possible on the same board: give the blocks new colors and fill the empty
    /// squares, destroying walls only if that isn't enough. Nothing scores until a swap is made.
    /// False, with nothing changed, if there is no way to do it.
    func recolor() -> Bool {
        let setups = state.bestSwapSetups()
        guard !setups.isEmpty else { return false }
        let setup = setups[rng.integer(setups.count)]
        for wall in setup.walls { state.board[wall] = .empty }

        let swapColor = randomColor()
        var colors: [Square: Int] = [:]
        for spot in setup.same { colors[spot] = swapColor }
        for spot in state.grid.allSquares {
            let axis: Axis2D?
            switch state.board[spot]! {
            case .plain, .empty: axis = nil
            case .colorShot(_, let shotAxis): axis = shotAxis
            default: continue
            }
            if colors[spot] == nil {
                colors[spot] = quietColor(at: spot, among: colors)
            }
            state.board[spot] = axis.map { .colorShot(colors[spot]!, $0) } ?? .plain(colors[spot]!)
        }
        return true
    }

    /// A random color for `spot` that doesn't complete a line of three. There is always one:
    /// the neighbors rule out at most two colors along each axis, which leaves one of five.
    private func quietColor(at spot: Square, among colors: [Square: Int]) -> Int {
        var allowed = Set(GameGraphics.blockColor.indices)
        for step: Square in [.right, .down] {
            for (a, b) in [(spot - step - step, spot - step), (spot - step, spot + step),
                           (spot + step, spot + step + step)] {
                if let color = colors[a], color == colors[b] { allowed.remove(color) }
            }
        }
        let choices = allowed.sorted()
        return choices[rng.integer(choices.count)]
    }

    func randomColor() -> Int {
        rng.integer(GameGraphics.blockColor.count)
    }

    func precomputeSwapScore(_ a: Square, _ b: Square) -> [GameState.Delta] {
        var alt = state
        alt.apply(delta: .swap(a, b))
        return alt.comboScoreAfterSwap(.swap(a, b))
    }

    /// What happens after a nuke and a shot are swapped, and all plain blocks of the shot's
    /// color have become shots: every shot of the color fires, the swapped one first.
    func fireworks(_ swap: GameState.Delta) -> [[GameState.Blast]]? {
        guard let (color, axis, first, nuke) = state.nukeShotSwap(swap) else { return nil }
        var alt = state
        alt.apply(delta: swap)
        alt.makeShots(color: color, axis: axis)
        let others = alt.grid.allSquares.filter { $0 != first && alt.board[$0]?.color == color }
        return alt.volleys([first] + rng.shuffled(from: others), nuke: nuke)
    }

    func allPossibleSwaps() -> [GameState.Delta] {
        var result: [GameState.Delta] = []
        var alt = state
        for a in state.grid.allSquares {
            func trySwap(b: Square) {
                guard let swap = alt.validSwap(a, b) else { return }
                let direct = alt.swapHasEffect(swap)
                alt.apply(delta: swap)
                if direct || !alt.comboScoreAfterSwap(swap).isEmpty {
                    result.append(swap)
                }
                alt.apply(delta: swap)
            }
            trySwap(b: a + .left)
            trySwap(b: a + .down)
        }
        return result
    }

    func anyPossibleSwap() -> Bool {
        var alt = state
        for a in state.grid.allSquares {
            func trySwap(b: Square) -> Bool {
                guard let swap = alt.validSwap(a, b) else { return false }
                if alt.swapHasEffect(swap) { return true }
                alt.apply(delta: swap)
                if !alt.comboScoreAfterSwap(swap).isEmpty {
                    return true
                }
                alt.apply(delta: swap)
                return false
            }
            if trySwap(b: a + .left) || trySwap(b: a + .down) {
                return true
            }
        }
        return false
    }

    /// Everything that falls until the board is settled, in steps: the moves of a step happen
    /// at the same time.
    func multiCascade(emit mode: EmitMode) -> [[GameState.Delta]] {
        var steps: [[GameState.Delta]] = []
        var alt = state
        while true {
            // the new blocks have to be there now, since they may fall further
            let step = alt.slotGravity().map { event in
                guard case .emit(let spot, _) = event else { return event }
                return .emit(spot, newBlock(mode))
            }
            guard !step.isEmpty else {
                if mode == .stable { quietEmits(&steps, settled: alt) }
                return steps
            }
            step.forEach { alt.apply(delta: $0) }
            steps.append(step)
        }
    }

    private func newBlock(_ mode: EmitMode) -> Block {
        if mode == .active {
            let roll = rng.uniform()
            if roll < GameLogic.bombChance { return .bomb }
            if roll < GameLogic.bombChance + GameLogic.shotChance {
                return .colorShot(randomColor(), rng.boolean() ? .x : .y)
            }
        }
        return .plain(randomColor())
    }

    /// Recolor the new blocks so that none is in a line of three where it ends up, in the
    /// `settled` board that `steps` lead to
    private func quietEmits(_ steps: inout [[GameState.Delta]], settled: GameState) {
        // where each new block ends up, and the event that made it
        var emits: [Square: (step: Int, event: Int, top: Square)] = [:]
        for (i, step) in steps.enumerated() {
            for (j, event) in step.enumerated() {
                switch event {
                case .emit(let spot, _): emits[spot] = (i, j, spot)
                case .slide(let src, let dst): emits[dst] = emits.removeValue(forKey: src)
                default: fatalError()
                }
            }
        }
        var colors: [Square: Int] = [:]
        for spot in settled.grid.allSquares where emits[spot] == nil {
            colors[spot] = settled.board[spot]!.color
        }
        for (spot, emit) in emits {
            let color = quietColor(at: spot, among: colors)
            colors[spot] = color
            steps[emit.step][emit.event] = .emit(emit.top, .plain(color))
        }
    }

    /// Everything but the damage to walls, which has its own timing: see `damageWalls`
    func apply(deltas: [GameState.Delta]) {
        for delta in deltas {
            state.apply(delta: delta)
        }
    }

    /// The squares where `deltas`, happening together, damage walls: one level each
    func wallsDamaged(by deltas: [GameState.Delta]) -> Set<Square> {
        Set(deltas.flatMap(state.blastDamage)).filter { wallLevel($0) != nil }
    }

    /// Take a level off the walls at `spots`. Returns the levels they had.
    func damageWalls(_ spots: Set<Square>) -> [Square: Int] {
        var levels: [Square: Int] = [:]
        for spot in spots { levels[spot] = wallLevel(spot) }
        state.apply(damage: spots)
        return levels
    }

    private func wallLevel(_ spot: Square) -> Int? {
        guard case .wall(let level) = state.board[spot] else { return nil }
        return level
    }
}
