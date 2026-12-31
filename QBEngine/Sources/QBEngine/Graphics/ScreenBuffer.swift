import Foundation

public struct QBColor: Sendable, Equatable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum ScreenMode: Sendable, Equatable {
    case text(columns: Int, rows: Int)
    case medium(width: Int, height: Int, colors: Int)
    case high(width: Int, height: Int)
    case ega(width: Int, height: Int)
    case vga16(width: Int, height: Int)
    case vga256(width: Int, height: Int)
}

/// An immutable copy of the visible page, ready to become an image.
public struct ScreenSnapshot: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Width divided by height of the picture on a real monitor. Pixels are not square in every mode.
    public let displayAspect: Double
    /// Four bytes per pixel: red, green, blue, 255.
    public let rgba: [UInt8]
}

/// The program draws from its own thread while the app reads snapshots, so every access is locked.
public final class ScreenBuffer: @unchecked Sendable {
    public static let pageCount = 8

    private let lock = NSRecursiveLock()
    private var pages: [[UInt8]]
    private var activePage = 0
    private var visiblePage = 0
    private var palette: [QBColor]
    private var windowMap: WindowMap?
    /// The last point drawn, in pixels. LINE -(x, y), STEP and DRAW continue from here.
    private var lastX = 0
    private var lastY = 0
    private var drawAngle = 0
    private var drawScale = 1.0

    public private(set) var mode: ScreenMode = .text(columns: 80, rows: 25)
    public private(set) var width = 80
    public private(set) var height = 25
    public private(set) var foreground = 15
    public private(set) var background = 0
    public private(set) var cursorRow = 1
    public private(set) var cursorCol = 1
    public private(set) var textRows = 25
    public private(set) var textCols = 80
    public private(set) var textCells: [Character]
    private var sprites: [String: Sprite] = [:]
    private var changeCount = 0

    private struct Sprite {
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    /// WINDOW coordinates: maps logical units to pixels.
    private struct WindowMap {
        let left: Double
        let top: Double
        let scaleX: Double
        let scaleY: Double
    }

    public init() {
        palette = Palettes.ega16
        pages = [Array(repeating: 0, count: 80 * 25)]
        textCells = Array(repeating: " ", count: 80 * 25)
    }

    // MARK: - Reading

    /// Grows with every visible change, so the app can skip redrawing identical frames.
    public var revision: Int { lock.withLock { changeCount } }

    public var isGraphicsMode: Bool {
        lock.withLock {
            if case .text = mode { return false }
            return true
        }
    }

    public var pixels: [QBColor] {
        lock.withLock { pages[visiblePage].map { colorAt(index: Int($0)) } }
    }

    public func snapshot() -> ScreenSnapshot {
        lock.lock()
        defer { lock.unlock() }
        var lookup = [UInt8](repeating: 255, count: 256 * 4)
        for index in 0..<256 {
            let color = colorAt(index: index)
            lookup[index * 4] = color.red
            lookup[index * 4 + 1] = color.green
            lookup[index * 4 + 2] = color.blue
        }
        let page = pages[visiblePage]
        let rgba = [UInt8](unsafeUninitializedCapacity: page.count * 4) { buffer, count in
            for (offset, index) in page.enumerated() {
                let source = Int(index) * 4
                buffer[offset * 4] = lookup[source]
                buffer[offset * 4 + 1] = lookup[source + 1]
                buffer[offset * 4 + 2] = lookup[source + 2]
                buffer[offset * 4 + 3] = 255
            }
            count = page.count * 4
        }
        return ScreenSnapshot(width: width, height: height, displayAspect: displayAspect, rgba: rgba)
    }

    /// 320×200 keeps square pixels, which is what the bundled programs were drawn for.
    private var displayAspect: Double {
        width == 320 ? Double(width) / Double(height) : 4.0 / 3.0
    }

    public func colorAt(index: Int) -> QBColor {
        lock.withLock { palette[max(0, min(index, palette.count - 1))] }
    }

    public func point(x: Int, y: Int) -> Int {
        lock.withLock { contains(x, y) ? Int(pages[activePage][y * width + x]) : -1 }
    }

    public func textAt(row: Int, col: Int) -> Character {
        lock.withLock {
            let r = max(1, min(row, textRows))
            let c = max(1, min(col, textCols))
            return textCells[(r - 1) * textCols + (c - 1)]
        }
    }

    // MARK: - Modes, pages and colors

    /// Restores the default text mode and clears all pixels (e.g. before running a new program).
    public func reset() {
        lock.withLock {
            foreground = 15
            background = 0
            sprites.removeAll()
            configure(mode: .text(columns: 80, rows: 25), width: 80, height: 25, columns: 80)
        }
    }

    /// Returns false when the mode is not supported.
    @discardableResult
    public func setScreen(modeValue: Int, activePage: Int? = nil, visiblePage: Int? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let next: (mode: ScreenMode, width: Int, height: Int, columns: Int)
        switch modeValue {
        case 0: next = (.text(columns: 80, rows: 25), 640, 400, 80)
        case 1: next = (.medium(width: 320, height: 200, colors: 4), 320, 200, 40)
        case 2: next = (.high(width: 640, height: 200), 640, 200, 80)
        case 7: next = (.ega(width: 320, height: 200), 320, 200, 40)
        case 8: next = (.ega(width: 640, height: 200), 640, 200, 80)
        case 9: next = (.ega(width: 640, height: 350), 640, 350, 80)
        case 12: next = (.vga16(width: 640, height: 480), 640, 480, 80)
        case 13: next = (.vga256(width: 320, height: 200), 320, 200, 40)
        default: return false
        }
        // Switching pages within the same mode must not erase them.
        let isPageSwitch = next.mode == mode && (activePage != nil || visiblePage != nil)
        if !isPageSwitch {
            configure(mode: next.mode, width: next.width, height: next.height, columns: next.columns)
        }
        self.activePage = preparePage(activePage ?? 0)
        self.visiblePage = preparePage(visiblePage ?? activePage ?? 0)
        changeCount += 1
        return true
    }

    public func copyPage(from source: Int, to destination: Int) {
        lock.withLock {
            let from = preparePage(source)
            let to = preparePage(destination)
            pages[to] = pages[from]
            changeCount += 1
        }
    }

    public func setColor(foreground fg: Int?, background bg: Int? = nil) {
        lock.withLock {
            if let fg { foreground = max(0, min(fg, 255)) }
            if let bg { background = max(0, min(bg, 255)) }
        }
    }

    /// PALETTE attribute, color. The color number is packed the way the current mode expects it.
    public func setPalette(attribute: Int, color: Int) {
        lock.withLock {
            guard palette.indices.contains(attribute) else { return }
            switch mode {
            case .vga16, .vga256:
                palette[attribute] = Palettes.vgaColor(color)
            case .ega(_, 350):
                palette[attribute] = Palettes.egaColor(color)
            default:
                palette[attribute] = Palettes.ega16[max(0, min(color, 15))]
            }
            changeCount += 1
        }
    }

    public func resetPalette() {
        lock.withLock {
            palette = Palettes.defaults(for: mode)
            changeCount += 1
        }
    }

    public func cls() {
        lock.withLock {
            pages[activePage] = Array(repeating: UInt8(background), count: width * height)
            textCells = Array(repeating: " ", count: textCols * textRows)
            cursorRow = 1
            cursorCol = 1
            changeCount += 1
        }
    }

    private func configure(mode: ScreenMode, width: Int, height: Int, columns: Int) {
        self.mode = mode
        self.width = width
        self.height = height
        textCols = columns
        textRows = 25
        palette = Palettes.defaults(for: mode)
        windowMap = nil
        activePage = 0
        visiblePage = 0
        pages = [[]]
        lastX = width / 2
        lastY = height / 2
        drawAngle = 0
        drawScale = 1
        cls()
    }

    private func preparePage(_ index: Int) -> Int {
        let page = max(0, min(index, Self.pageCount - 1))
        while pages.count <= page {
            pages.append(Array(repeating: UInt8(background), count: width * height))
        }
        return page
    }

    // MARK: - Coordinates

    /// WINDOW (x1, y1)-(x2, y2). `flipped` puts larger y values at the top, like a math graph.
    public func setWindow(x1: Double, y1: Double, x2: Double, y2: Double, flipped: Bool) {
        lock.withLock {
            let left = min(x1, x2)
            let right = max(x1, x2)
            let bottom = min(y1, y2)
            let top = max(y1, y2)
            guard right > left, top > bottom else { return }
            let scaleY = Double(height - 1) / (top - bottom)
            windowMap = WindowMap(
                left: left,
                top: flipped ? top : bottom,
                scaleX: Double(width - 1) / (right - left),
                scaleY: flipped ? -scaleY : scaleY
            )
        }
    }

    public func clearWindow() {
        lock.withLock { windowMap = nil }
    }

    /// Converts program coordinates to pixels. STEP coordinates are relative to the last point.
    public func pixel(x: Double, y: Double, isStep: Bool = false) -> (x: Int, y: Int) {
        lock.withLock {
            var px = x
            var py = y
            if let map = windowMap {
                px = isStep ? x * map.scaleX : (x - map.left) * map.scaleX
                py = isStep ? y * map.scaleY : (y - map.top) * map.scaleY
            }
            if isStep {
                px += Double(lastX)
                py += Double(lastY)
            }
            return (Self.clampToCanvas(Int(rounding: px)), Self.clampToCanvas(Int(rounding: py)))
        }
    }

    public var lastPoint: (x: Int, y: Int) { lock.withLock { (lastX, lastY) } }

    public func moveTo(x: Int, y: Int) {
        lock.withLock {
            lastX = x
            lastY = y
        }
    }

    /// Converts a horizontal length, such as a CIRCLE radius, to pixels.
    public func pixelLength(_ length: Double) -> Int {
        lock.withLock { Self.clampToCanvas(Int(rounding: length * (windowMap?.scaleX ?? 1))) }
    }

    /// Far-away points are legal, but walking a line to them must stay cheap.
    private static func clampToCanvas(_ value: Int) -> Int {
        max(-32_768, min(value, 32_767))
    }

    private func contains(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && y >= 0 && x < width && y < height
    }

    // MARK: - Text

    public func locate(row: Int?, col: Int?) {
        lock.withLock {
            if let row { cursorRow = max(1, min(row, textRows)) }
            if let col { cursorCol = max(1, min(col, textCols)) }
        }
    }

    public func writeText(_ text: String, advanceLine: Bool) {
        lock.lock()
        defer { lock.unlock() }
        for char in text {
            if char == "\n" {
                newLine()
                continue
            }
            textCells[(cursorRow - 1) * textCols + (cursorCol - 1)] = char
            cursorCol += 1
            if cursorCol > textCols { newLine() }
        }
        if advanceLine { newLine() }
    }

    private func newLine() {
        cursorCol = 1
        cursorRow += 1
        guard cursorRow > textRows else { return }
        textCells.removeFirst(textCols)
        textCells += Array(repeating: " ", count: textCols)
        cursorRow = textRows
    }

    // MARK: - Drawing (pixel coordinates)

    public func pset(x: Int, y: Int, colorIndex: Int) {
        lock.withLock {
            plot(x, y, UInt8(clamping: colorIndex))
            changeCount += 1
        }
    }

    private func plot(_ x: Int, _ y: Int, _ color: UInt8) {
        guard contains(x, y) else { return }
        pages[activePage][y * width + x] = color
    }

    public func drawLine(x1: Int, y1: Int, x2: Int, y2: Int, colorIndex: Int, style: LineBoxStyle) {
        lock.lock()
        defer { lock.unlock() }
        let color = UInt8(clamping: colorIndex)
        changeCount += 1
        switch style {
        case .filled:
            let left = max(0, min(x1, x2))
            let right = min(width - 1, max(x1, x2))
            let top = max(0, min(y1, y2))
            let bottom = min(height - 1, max(y1, y2))
            guard left <= right, top <= bottom else { return }
            for y in top...bottom {
                for x in left...right { pages[activePage][y * width + x] = color }
            }
        case .box:
            strokeLine(x1, y1, x2, y1, color)
            strokeLine(x2, y1, x2, y2, color)
            strokeLine(x2, y2, x1, y2, color)
            strokeLine(x1, y2, x1, y1, color)
        case .none:
            strokeLine(x1, y1, x2, y2, color)
        }
    }

    private func strokeLine(_ x1: Int, _ y1: Int, _ x2: Int, _ y2: Int, _ color: UInt8) {
        var x = x1
        var y = y1
        let dx = abs(x2 - x1)
        let dy = abs(y2 - y1)
        let sx = x1 < x2 ? 1 : -1
        let sy = y1 < y2 ? 1 : -1
        var error = dx - dy
        while true {
            plot(x, y, color)
            if x == x2 && y == y2 { return }
            let doubled = error * 2
            if doubled > -dy {
                error -= dy
                x += sx
            }
            if doubled < dx {
                error += dx
                y += sy
            }
        }
    }

    /// Angles are in radians, counterclockwise from the right. A negative angle also draws the
    /// line from the center to that end of the arc, which is how QuickBASIC makes pie slices.
    public func drawCircle(
        cx: Int, cy: Int, radius: Int, colorIndex: Int,
        start: Double? = nil, end: Double? = nil, aspect: Double? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        let color = UInt8(clamping: colorIndex)
        let radius = abs(radius)
        changeCount += 1
        guard radius > 0 else {
            plot(cx, cy, color)
            return
        }
        let ratio = abs(aspect ?? defaultCircleAspect)
        if start == nil, end == nil, ratio == 1 {
            fullCircle(cx: cx, cy: cy, radius: radius, color: color)
            return
        }

        let radiusX = ratio > 1 ? Double(radius) / ratio : Double(radius)
        let radiusY = ratio > 1 ? Double(radius) : Double(radius) * ratio
        func position(_ angle: Double) -> (Int, Int) {
            (cx + Int(rounding: radiusX * cos(angle)), cy - Int(rounding: radiusY * sin(angle)))
        }
        let from = abs(start ?? 0)
        var to = abs(end ?? 2 * .pi)
        if to < from { to += 2 * .pi }
        guard from.isFinite, to.isFinite else { return }
        let steps = max(12, min(4096, Int(rounding: Double(radius) * (to - from))))
        var previous = position(from)
        for step in 1...steps {
            let next = position(from + (to - from) * Double(step) / Double(steps))
            strokeLine(previous.0, previous.1, next.0, next.1, color)
            previous = next
        }
        if let start, start < 0 {
            let edge = position(from)
            strokeLine(cx, cy, edge.0, edge.1, color)
        }
        if let end, end < 0 {
            let edge = position(to)
            strokeLine(cx, cy, edge.0, edge.1, color)
        }
    }

    /// Makes circles look round in modes whose pixels are not square.
    private var defaultCircleAspect: Double {
        width == 320 ? 1 : displayAspect * Double(height) / Double(width)
    }

    public func paint(x: Int, y: Int, paintColor: Int, borderColor: Int?) {
        lock.lock()
        defer { lock.unlock() }
        guard contains(x, y) else { return }
        let fill = UInt8(clamping: paintColor)
        let border = borderColor.map { UInt8(clamping: $0) }
        let target = pages[activePage][y * width + x]
        if target == border || (border == nil && target == fill) { return }
        changeCount += 1
        var visited = [Bool](repeating: false, count: width * height)
        var stack = [y * width + x]
        while let index = stack.popLast() {
            if visited[index] { continue }
            visited[index] = true
            let current = pages[activePage][index]
            if let border {
                if current == border { continue }
            } else if current != target {
                continue
            }
            pages[activePage][index] = fill
            let column = index % width
            if column + 1 < width { stack.append(index + 1) }
            if column > 0 { stack.append(index - 1) }
            if index + width < visited.count { stack.append(index + width) }
            if index >= width { stack.append(index - width) }
        }
    }

    // MARK: - Sprites

    public func getSprite(x1: Int, y1: Int, x2: Int, y2: Int, name: String) {
        lock.lock()
        defer { lock.unlock() }
        let left = max(0, min(x1, x2))
        let right = min(width - 1, max(x1, x2))
        let top = max(0, min(y1, y2))
        let bottom = min(height - 1, max(y1, y2))
        guard left <= right, top <= bottom else { return }
        var data: [UInt8] = []
        for y in top...bottom {
            data += pages[activePage][(y * width + left)...(y * width + right)]
        }
        sprites[name] = Sprite(width: right - left + 1, height: bottom - top + 1, pixels: data)
    }

    /// Returns false when nothing was stored under `name` with GET.
    public func putSprite(x: Int, y: Int, name: String, mode: PutMode) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let sprite = sprites[name] else { return false }
        changeCount += 1
        let mask = UInt8(palette.count - 1)
        for row in 0..<sprite.height {
            for column in 0..<sprite.width where contains(x + column, y + row) {
                let source = sprite.pixels[row * sprite.width + column]
                let index = (y + row) * width + x + column
                let current = pages[activePage][index]
                pages[activePage][index] = switch mode {
                case .pset: source
                case .preset: ~source & mask
                case .and: current & source
                case .or: current | source
                case .xor: current ^ source
                }
            }
        }
        return true
    }

    // MARK: - DRAW

    /// Executes a subset of QB DRAW macro language: U/D/L/R/E/F/G/H, M, B, N, C, A, S, numbers.
    public func drawMacro(_ command: String) {
        lock.lock()
        defer { lock.unlock() }
        var i = command.startIndex
        var noDrawNext = false
        var blankMove = false
        while i < command.endIndex {
            let ch = command[i].uppercased()
            i = command.index(after: i)
            switch ch {
            case " ":
                continue
            case "B":
                blankMove = true
            case "N":
                noDrawNext = true
            case "C":
                let (n, next) = readNumber(command, from: i)
                i = next
                if let n { foreground = n }
            case "A":
                let (n, next) = readNumber(command, from: i)
                i = next
                if let n { drawAngle = (n % 4) * 90 }
            case "S":
                let (n, next) = readNumber(command, from: i)
                i = next
                if let n { drawScale = Double(n) / 4.0 }
            case "M":
                let rel = i < command.endIndex && (command[i] == "+" || command[i] == "-")
                let (xVal, afterX) = readSignedNumber(command, from: i)
                i = afterX
                if i < command.endIndex && command[i] == "," {
                    i = command.index(after: i)
                }
                let (yVal, afterY) = readSignedNumber(command, from: i)
                i = afterY
                let nx = rel ? lastX + (xVal ?? 0) : (xVal ?? lastX)
                let ny = rel ? lastY + (yVal ?? 0) : (yVal ?? lastY)
                moveDraw(toX: Self.clampToCanvas(nx), toY: Self.clampToCanvas(ny), blank: blankMove, noDraw: noDrawNext)
                blankMove = false
                noDrawNext = false
            case "U", "D", "L", "R", "E", "F", "G", "H":
                let (n, next) = readNumber(command, from: i)
                i = next
                let dist = Int(rounding: Double(n ?? 1) * drawScale)
                var dx = 0
                var dy = 0
                switch ch {
                case "U": dy = -dist
                case "D": dy = dist
                case "L": dx = -dist
                case "R": dx = dist
                case "E": dx = dist; dy = -dist
                case "F": dx = dist; dy = dist
                case "G": dx = -dist; dy = dist
                case "H": dx = -dist; dy = -dist
                default: break
                }
                // Apply angle rotation in 90° steps
                let steps = ((drawAngle % 360) + 360) % 360 / 90
                for _ in 0..<steps {
                    let tx = dx
                    dx = -dy
                    dy = tx
                }
                moveDraw(toX: Self.clampToCanvas(lastX + dx), toY: Self.clampToCanvas(lastY + dy), blank: blankMove, noDraw: noDrawNext)
                blankMove = false
                noDrawNext = false
            default:
                continue
            }
        }
    }

    private func moveDraw(toX: Int, toY: Int, blank: Bool, noDraw: Bool) {
        if !blank {
            strokeLine(lastX, lastY, toX, toY, UInt8(clamping: foreground))
            changeCount += 1
        }
        if !noDraw {
            lastX = toX
            lastY = toY
        }
    }

    private func readNumber(_ s: String, from: String.Index) -> (Int?, String.Index) {
        var i = from
        while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
        var digits = ""
        while i < s.endIndex && s[i].isNumber {
            digits.append(s[i])
            i = s.index(after: i)
        }
        return (digits.isEmpty ? nil : Int(digits), i)
    }

    private func readSignedNumber(_ s: String, from: String.Index) -> (Int?, String.Index) {
        var i = from
        while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
        var sign = 1
        if i < s.endIndex && (s[i] == "+" || s[i] == "-") {
            if s[i] == "-" { sign = -1 }
            i = s.index(after: i)
        }
        let (n, next) = readNumber(s, from: i)
        return (n.map { $0 * sign }, next)
    }

    private func fullCircle(cx: Int, cy: Int, radius: Int, color: UInt8) {
        var x = 0
        var y = radius
        var decision = 3 - 2 * radius
        while x <= y {
            for (dx, dy) in [(x, y), (-x, y), (x, -y), (-x, -y), (y, x), (-y, x), (y, -x), (-y, -x)] {
                plot(cx + dx, cy + dy, color)
            }
            if decision < 0 {
                decision += 4 * x + 6
            } else {
                decision += 4 * (x - y) + 10
                y -= 1
            }
            x += 1
        }
    }
}
