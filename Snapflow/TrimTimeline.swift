import SwiftUI

/// Timeline with draggable start/end handles, a thumbnail background, and a
/// playhead. Double-tapping a handle restores the full range.
struct TrimTimeline: View {
    let duration: Double
    @Binding var startTime: Double
    @Binding var endTime: Double
    let currentTime: Double
    let thumbnails: [UIImage]

    private let handleWidth: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            let total = max(duration, 0.01)
            ZStack(alignment: .topLeading) {
                // Thumbnail background
                filmstripBackground(in: geo.size)

                // Selected region highlight
                let startX = CGFloat(startTime / total) * geo.size.width
                let endX = CGFloat(endTime / total) * geo.size.width
                Rectangle()
                    .fill(Color.accentColor.opacity(0.25))
                    .frame(width: max(endX - startX, 0), height: geo.size.height)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                // Playhead
                let playX = CGFloat(min(max(currentTime, 0), duration) / total) * geo.size.width
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: geo.size.height)
                    .offset(x: playX - 1)
                    .allowsHitTesting(false)

                // Start handle
                handle(isStart: true)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: max(startX - handleWidth / 2, 0))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let newTime = value.location.x / geo.size.width * total
                                startTime = min(max(newTime, 0), endTime - 0.5)
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation { startTime = 0 }
                    }

                // End handle
                handle(isStart: false)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: min(endX - handleWidth / 2, geo.size.width - handleWidth))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let newTime = value.location.x / geo.size.width * total
                                endTime = min(max(newTime, startTime + 0.5), duration)
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation { endTime = duration }
                    }
            }
        }
    }

    private func filmstripBackground(in size: CGSize) -> some View {
        HStack(spacing: 0) {
            if thumbnails.isEmpty {
                Rectangle().fill(Color.secondary.opacity(0.2))
            } else {
                ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width / CGFloat(thumbnails.count), height: size.height)
                        .clipped()
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func handle(isStart: Bool) -> some View {
        ZStack {
            Capsule()
                .fill(Color.white)
            Capsule()
                .stroke(Color.accentColor, lineWidth: 2)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .frame(width: 3, height: 26)
        }
        .shadow(radius: 2)
    }
}
