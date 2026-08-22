import SwiftUI
import ImageIO
import UIKit

/// A picture from a URL, animated when it has more than one frame.
///
/// `AsyncImage` decodes a GIF to its first frame. Rather than take a dependency
/// for one avatar, this reads the frames with ImageIO - which is what the system
/// uses anyway - and hands them to `UIImage.animatedImage`, which UIKit then
/// plays without further help.
///
/// A still picture takes the same path and behaves as it always did: one frame is
/// an animation of length one, so there is no branch to get wrong.
struct AnimatedImage<Placeholder: View>: View {
    let url: URL
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    // Fit, not fill.
                    //
                    // This draws avatars, which are circular and given a square
                    // frame by the caller. Fill let a wide picture overflow that
                    // frame before the circle clipped it, so a landscape avatar
                    // pushed the row beside it out of line.
                    //
                    // Fit inside a square is the same picture for anything
                    // already square, and stays inside its box for anything that
                    // is not.
                    .scaledToFit()
            } else {
                placeholder()
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        image = Self.decode(data)
    }

    /// Frames and their timing, or a still.
    ///
    /// Off the main actor would be better for a large picture; an avatar is a few
    /// kilobytes and the decode is over before a frame is drawn, so the extra
    /// hop would cost more in complexity than it saves.
    static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let count = CGImageSourceGetCount(source)
        if count <= 1 {
            return UIImage(data: data)
        }

        var frames: [UIImage] = []
        var total = 0.0
        for i in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            frames.append(UIImage(cgImage: cg))
            total += frameDelay(source, i)
        }
        guard !frames.isEmpty else { return UIImage(data: data) }
        return UIImage.animatedImage(with: frames, duration: total)
    }

    /// How long one frame is shown.
    ///
    /// The unclamped delay first, then the clamped one - the difference matters
    /// for a GIF authored with a very short frame time, which browsers clamp and
    /// which would otherwise play at the wrong speed. A missing or zero delay
    /// becomes 0.1s, which is what every renderer does with the many GIFs that
    /// declare none.
    private static func frameDelay(_ source: CGImageSource, _ index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                as? [CFString: Any],
              let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
            return 0.1
        }
        let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped   = gif[kCGImagePropertyGIFDelayTime] as? Double
        let delay = unclamped ?? clamped ?? 0.1
        return delay > 0 ? delay : 0.1
    }
}
