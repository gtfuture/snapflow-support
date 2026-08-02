import Photos
import SwiftUI

struct ResultView: View {
    let image: UIImage
    var showsStartOver = true
    let startOver: () -> Void
    @State private var saveState = SaveState.ready

    var body: some View {
        ZoomableImageView(image: image)
            .background(.black)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                if showsStartOver {
                    Button("Choose Again", systemImage: "arrow.counterclockwise", action: startOver)
                        .buttonStyle(.bordered)
                }

                ShareLink(
                    item: ImageTransferable(image: image),
                    preview: SharePreview("Snapflow Long Screenshot", image: Image(uiImage: image))
                ) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }

                    Button {
                        Task { await save() }
                    } label: {
                        Label(saveState.shortTitle, systemImage: saveState.icon)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(saveState == .saving || saveState == .saved)
                }
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .background {
                Color.black.ignoresSafeArea()
            }
        .navigationTitle("Long Image Preview")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor
    private func save() async {
        saveState = .saving
        do {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { throw SaveError.denied }
            try await PhotoLibraryWriter.save(image)
            saveState = .saved
        } catch {
            saveState = .failed
        }
    }
}

private enum SaveState {
    case ready, saving, saved, failed

    var title: String {
        switch self {
        case .ready: return AppLanguage.localize("Save to Photos")
        case .saving: return AppLanguage.localize("Saving…")
        case .saved: return AppLanguage.localize("Saved")
        case .failed: return AppLanguage.localize("Save failed. Try again.")
        }
    }

    var icon: String {
        switch self {
        case .ready, .failed: "square.and.arrow.down"
        case .saving: "hourglass"
        case .saved: "checkmark"
        }
    }

    var shortTitle: String {
        switch self {
        case .ready: return AppLanguage.localize("Save")
        case .saving: return AppLanguage.localize("Saving…")
        case .saved: return AppLanguage.localize("Saved")
        case .failed: return AppLanguage.localize("Retry")
        }
    }
}

private enum SaveError: Error { case denied }

private enum PhotoLibraryWriter {
    nonisolated static func save(_ image: UIImage) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }, completionHandler: { succeeded, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if succeeded {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: SaveError.denied)
                }
            })
        }
    }
}

struct ImageTransferable: Transferable {
    let image: UIImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { value in
            guard let data = value.image.pngData() else { throw StitchError.exportFailed }
            return data
        }
    }
}

struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingScrollView {
        ZoomingScrollView(image: image)
    }

    func updateUIView(_ scrollView: ZoomingScrollView, context: Context) {
        scrollView.setImage(image)
    }
}

final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
    private let preview = UIView()
    private var currentImage: UIImage?
    private var didSetInitialZoom = false
    private let tileHeight = 4096

    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        preview.clipsToBounds = true
        addSubview(preview)
        setImage(image)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !didSetInitialZoom, bounds.width > 0, let image = currentImage else {
            centerPreview()
            return
        }
        preview.frame = CGRect(origin: .zero, size: image.size)
        let fitWidth = bounds.width / max(image.size.width, 1)
        minimumZoomScale = fitWidth
        maximumZoomScale = max(fitWidth * 5, 1)
        zoomScale = fitWidth
        didSetInitialZoom = true
        centerPreview()
    }

    func setImage(_ image: UIImage) {
        guard currentImage !== image else { return }
        currentImage = image
        rebuildTiles(for: image)
        didSetInitialZoom = false
        setNeedsLayout()
    }

    private func rebuildTiles(for image: UIImage) {
        preview.subviews.forEach { $0.removeFromSuperview() }
        guard let source = image.cgImage else { return }

        let scale = image.scale
        for pixelY in stride(from: 0, to: source.height, by: tileHeight) {
            let height = min(tileHeight, source.height - pixelY)
            let rect = CGRect(x: 0, y: pixelY, width: source.width, height: height)
            guard let cropped = source.cropping(to: rect) else { continue }

            let tile = UIImageView(image: UIImage(cgImage: cropped, scale: scale, orientation: .up))
            tile.contentMode = .scaleToFill
            tile.frame = CGRect(
                x: 0,
                y: CGFloat(pixelY) / scale,
                width: CGFloat(source.width) / scale,
                height: CGFloat(height) / scale
            )
            preview.addSubview(tile)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { preview }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPreview() }

    private func centerPreview() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        preview.center = CGPoint(
            x: contentSize.width / 2 + horizontal,
            y: contentSize.height / 2 + vertical
        )
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.1 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let targetScale = min(maximumZoomScale, minimumZoomScale * 2.5)
            let point = gesture.location(in: preview)
            let size = CGSize(width: bounds.width / targetScale, height: bounds.height / targetScale)
            zoom(to: CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            ), animated: true)
        }
    }
}
