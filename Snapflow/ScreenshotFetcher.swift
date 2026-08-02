import Photos
import UIKit

enum ScreenshotFetcher {}

extension ScreenshotFetcher {

    /// Requests read/write authorization. Only call from explicit user actions,
    /// since it may present the system photo-library permission prompt.
    static func requestAuthorization() async -> PHAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .notDetermined:
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        default:
            return status
        }
    }

    /// Non-prompting status check. Used by background heuristics (e.g. burst
    /// detection) that must never surface the permission prompt on their own.
    static var currentAuthorization: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func recentScreenshots(limit: Int = 20) async -> [UIImage] {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else { return [] }
        let scale = await UIScreen.main.scale

        return await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = limit
            options.predicate = NSPredicate(
                format: "mediaSubtype & %d != 0",
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )

            let assets = PHAsset.fetchAssets(with: .image, options: options)
            var results: [UIImage] = []
            let imageManager = PHImageManager.default()
            let requestOptions = PHImageRequestOptions()
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.isSynchronous = true

            assets.enumerateObjects { asset, _, _ in
                let targetSize = CGSize(
                    width: CGFloat(asset.pixelWidth) / scale,
                    height: CGFloat(asset.pixelHeight) / scale
                )
                imageManager.requestImage(
                    for: asset,
                    targetSize: targetSize,
                    contentMode: .aspectFit,
                    options: requestOptions
                ) { image, _ in
                    if let image {
                        results.append(image)
                    }
                }
            }

            return results.reversed()
        }.value
    }

    static func detectBurst(within seconds: TimeInterval = 10, limit: Int = 20) async -> [UIImage]? {
        let status = currentAuthorization
        guard status == .authorized || status == .limited else { return nil }
        let scale = await UIScreen.main.scale

        return await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = limit
            options.predicate = NSPredicate(
                format: "mediaSubtype & %d != 0",
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )

            let assets = PHAsset.fetchAssets(with: .image, options: options)
            guard assets.count >= 2 else { return nil }

            let mostRecent = assets[0]
            let oldest = assets[assets.count - 1]

            guard let recentDate = mostRecent.creationDate,
                  let oldestDate = oldest.creationDate else { return nil }

            let gap = recentDate.timeIntervalSince(oldestDate)
            guard gap <= seconds else { return nil }

            let burstAssets = (0 ..< assets.count).compactMap { assets[$0] }
            guard burstAssets.count >= 2 else { return nil }

            var results: [UIImage] = []
            let imageManager = PHImageManager.default()
            let requestOptions = PHImageRequestOptions()
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.isSynchronous = true

            for asset in burstAssets.reversed() {
                let targetSize = CGSize(
                    width: CGFloat(asset.pixelWidth) / scale,
                    height: CGFloat(asset.pixelHeight) / scale
                )
                imageManager.requestImage(
                    for: asset,
                    targetSize: targetSize,
                    contentMode: .aspectFit,
                    options: requestOptions
                ) { image, _ in
                    if let image {
                        results.append(image)
                    }
                }
            }

            return results.count >= 2 ? results : nil
        }.value
    }
}
