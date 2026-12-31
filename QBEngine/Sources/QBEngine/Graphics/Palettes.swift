import Foundation

enum Palettes {
    /// The 16 classic EGA / VGA text colors.
    static let ega16: [QBColor] = [
        QBColor(red: 0, green: 0, blue: 0),
        QBColor(red: 0, green: 0, blue: 170),
        QBColor(red: 0, green: 170, blue: 0),
        QBColor(red: 0, green: 170, blue: 170),
        QBColor(red: 170, green: 0, blue: 0),
        QBColor(red: 170, green: 0, blue: 170),
        QBColor(red: 170, green: 85, blue: 0),
        QBColor(red: 170, green: 170, blue: 170),
        QBColor(red: 85, green: 85, blue: 85),
        QBColor(red: 85, green: 85, blue: 255),
        QBColor(red: 85, green: 255, blue: 85),
        QBColor(red: 85, green: 255, blue: 255),
        QBColor(red: 255, green: 85, blue: 85),
        QBColor(red: 255, green: 85, blue: 255),
        QBColor(red: 255, green: 255, blue: 85),
        QBColor(red: 255, green: 255, blue: 255)
    ]

    /// SCREEN 13: the 16 classic colors, a 6×6×6 color cube and a gray ramp.
    static let vga256: [QBColor] = {
        var colors = ega16
        let levels: [UInt8] = [0, 51, 102, 153, 204, 255]
        for red in levels {
            for green in levels {
                for blue in levels {
                    colors.append(QBColor(red: red, green: green, blue: blue))
                }
            }
        }
        for level in 0..<24 {
            let gray = UInt8(level * 10 + 8)
            colors.append(QBColor(red: gray, green: gray, blue: gray))
        }
        return colors
    }()

    static func defaults(for mode: ScreenMode) -> [QBColor] {
        if case .vga256 = mode { return vga256 }
        return ega16
    }

    /// SCREEN 12 and 13: 65536 * blue + 256 * green + red, each from 0 to 63.
    static func vgaColor(_ value: Int) -> QBColor {
        func component(_ shift: Int) -> UInt8 {
            let level: Int = min((value >> shift) & 0xFF, 63)
            return UInt8(level * 255 / 63)
        }
        return QBColor(red: component(0), green: component(8), blue: component(16))
    }

    /// SCREEN 9: six bits, `rgbRGB`, where the capital bits are twice as bright.
    static func egaColor(_ value: Int) -> QBColor {
        func component(_ high: Int, _ low: Int) -> UInt8 {
            let bright: Int = (value >> high) & 1
            let dim: Int = (value >> low) & 1
            return UInt8(bright * 170 + dim * 85)
        }
        return QBColor(red: component(2, 5), green: component(1, 4), blue: component(0, 3))
    }
}
