import SwiftUI

/// One set of pictures, full screen, swipeable.
///
/// The web client opens a picture over the page and pages through the section it
/// came from; this is the same idea where the gesture is a swipe rather than an
/// arrow key. Sections stay separate for the same reason: the publisher's
/// artwork and somebody's photographs answer different questions, and swiping
/// from the last box scan into a picture of a shelf is not what the gesture
/// should do.
struct ImageViewer: View {
    let images: [ItemImage]
    let title: String
    @State var index: Int

    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    /// Zoom, and where the picture has been dragged to.
    ///
    /// Reset on every page. Arriving at the next photograph still zoomed into
    /// the corner the last one was zoomed into shows a piece of something
    /// nobody chose.
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var pinchFrom: CGFloat = 1
    @State private var dragFrom: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(Array(images.enumerated()), id: \.offset) { at, image in
                    picture(image)
                        .tag(at)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            // Paging is off while zoomed in, because a drag then means "move the
            // picture" and both gestures would be fighting for it.
            .disabled(scale > 1)

            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    if images.count > 1 {
                        Text("\(index + 1) of \(images.count)")
                            .font(.footnote)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding()
                Spacer()

                if let caption = label(for: images[safe: index]) {
                    Text(caption)
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, images.count > 1 ? 44 : 16)
                }
            }
            .foregroundStyle(.white)
        }
        .onChange(of: index) { _, _ in reset() }
    }

    @ViewBuilder
    private func picture(_ image: ItemImage) -> some View {
        // The largest the engine has. A display copy enlarged is a bigger blurry
        // picture rather than more of the photograph.
        let url = (image.urls?.original ?? image.urls?.display ?? image.urls?.thumb)
            .flatMap(URL.init(string:))

        AsyncImage(url: url) { picture in
            picture
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(8, max(1, pinchFrom * value))
                        }
                        .onEnded { _ in
                            pinchFrom = scale
                            if scale <= 1 { reset() }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: dragFrom.width + value.translation.width,
                                            height: dragFrom.height + value.translation.height)
                        }
                        .onEnded { _ in dragFrom = offset }
                )
                .onTapGesture(count: 2) {
                    // A second tap is "closer" or "back to whole", which is
                    // faster than pinching for either.
                    if scale > 1 { reset() } else { scale = 3; pinchFrom = 3 }
                }
        } placeholder: {
            ProgressView().tint(.white)
        }
    }

    private func reset() {
        scale = 1
        pinchFrom = 1
        offset = .zero
        dragFrom = .zero
    }

    private func label(for image: ItemImage?) -> String? {
        guard let image else { return nil }
        // `ItemImage` carries the raw slug and the app turns it into words, the
        // way the photo screen does. `kindLabel` is on `Item`, which is a
        // different type - and grepping for the name found that one.
        let kind = image.kind.flatMap { ImageKind(rawValue: $0)?.label }
        let words = [kind, image.caption]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
}

extension Array {
    /// The element at an index, or nothing.
    ///
    /// A viewer's index and its list are separate pieces of state, and a
    /// deletion between them being updated is a crash rather than a blank.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
