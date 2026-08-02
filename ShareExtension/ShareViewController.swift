import Photos
import SwiftUI
import UIKit

@MainActor
final class ShareViewController: UIViewController {

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        guard let extensionContext,
              let items = extensionContext.inputItems as? [NSExtensionItem] else {
            dismiss()
            return
        }

        Task {
            let images = await loadImages(from: items)
            guard images.count >= 2 else { dismiss(); return }

            let stitchedView = StitchHostingController(
                images: images,
                onDismiss: { [weak self] in self?.dismiss() },
                onComplete: { [weak self] in self?.dismiss() }
            )
            stitchedView.view.frame = view.bounds
            stitchedView.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addChild(stitchedView)
            view.addSubview(stitchedView.view)
            stitchedView.didMove(toParent: self)
        }
    }

    private func loadImages(from items: [NSExtensionItem]) async -> [UIImage] {
        var results: [UIImage] = []
        for item in items {
            guard let attachments = item.attachments else { continue }
            for provider in attachments {
                guard provider.hasItemConformingToTypeIdentifier("public.image") else { continue }
                if let image = try? await loadImage(from: provider) {
                    results.append(image)
                }
            }
        }
        return results
    }

    private func loadImage(from provider: NSItemProvider) async throws -> UIImage {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: "public.image") { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let url = item as? URL, let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else if let data = item as? Data, let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else if let image = item as? UIImage {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: StitchError.unreadableImage)
                }
            }
        }
    }

    private func dismiss() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}

private final class StitchHostingController: UIHostingController<StitchResultView> {
    init(images: [UIImage], onDismiss: @escaping () -> Void, onComplete: @escaping () -> Void) {
        super.init(rootView: StitchResultView(
            images: images,
            onDismiss: onDismiss,
            onComplete: onComplete
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct StitchResultView: View {
    let images: [UIImage]
    let onDismiss: () -> Void
    let onComplete: () -> Void

    @State private var status: Status = .stitching
    @State private var result: UIImage?

    enum Status {
        case stitching
        case failed(String)
        case done
    }

    var body: some View {
        NavigationStack {
            Group {
                switch status {
                case .stitching:
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Stitching…")
                            .foregroundStyle(.secondary)
                    }
                case .failed(let message):
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(message)
                            .foregroundStyle(.secondary)
                    }
                case .done:
                    if let result {
                        ScrollView {
                            Image(uiImage: result)
                                .resizable()
                                .scaledToFit()
                        }
                        .background(.black)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            HStack(spacing: 16) {
                                Button {
                                    onDismiss()
                                } label: {
                                    Text("Close")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.bordered)

                                Button {
                                    saveToPhotos(result)
                                } label: {
                                    Text("Save to Photos")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(.regularMaterial)
                        }
                    }
                }
            }
            .navigationTitle("Snapflow")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            await performStitch()
        }
    }

    private func performStitch() async {
        do {
            let stitched = try ImageStitcher.stitch(images)
            result = stitched
            status = .done
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func saveToPhotos(_ image: UIImage) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
                saveToPhotos(image)
            }
            return
        }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}
