import SwiftUI
import QBEngine

/// One frame of the graphics screen, ready to draw.
struct ScreenPicture {
    let image: CGImage
    let displayAspect: Double

    init?(_ snapshot: ScreenSnapshot) {
        guard let image = snapshot.makeImage() else { return nil }
        self.image = image
        displayAspect = snapshot.displayAspect
    }
}

/// The graphics screen, scaled with hard pixel edges.
struct GraphicsCanvasView: View {
    let picture: ScreenPicture

    var body: some View {
        Image(decorative: picture.image, scale: 1)
            .interpolation(.none)
            .resizable()
            .aspectRatio(picture.displayAspect, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement()
            .accessibilityLabel("Graphics screen")
            .accessibilityIdentifier("graphicsScreen")
    }
}

private extension ScreenSnapshot {
    func makeImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
