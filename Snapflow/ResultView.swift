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
                    Button("重新选择", systemImage: "arrow.counterclockwise", action: startOver)
                        .buttonStyle(.bordered)
                }

                ShareLink(
                    item: ImageTransferable(image: image),
                    preview: SharePreview("Snapflow 长截图", image: Image(uiImage: image))
                ) {
                    Label("分享", systemImage: "square.and.arrow.up")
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
        .navigationTitle("长图预览")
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
        case .ready: "保存到照片"
        case .saving: "正在保存…"
        case .saved: "已保存"
        case .failed: "保存失败，请重试"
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
        case .ready: "保存"
        case .saving: "保存中…"
        case .saved: "已保存"
        case .failed: "重试"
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
    private let preview = UIImageView()
    private var currentImage: UIImage?
    private var didSetInitialZoom = false

    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        preview.contentMode = .scaleAspectFit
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
        preview.image = image
        didSetInitialZoom = false
        setNeedsLayout()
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
