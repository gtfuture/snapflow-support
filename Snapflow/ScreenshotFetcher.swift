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

    static func recentScreenshots(within seconds: TimeInterval = 30, limit: Int = 20) async -> [UIImage] {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else { return [] }

        return await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = limit
            options.predicate = NSPredicate(
                format: "mediaSubtype & %d != 0",
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )

            let assets = PHAsset.fetchAssets(with: .image, options: options)
            let recentAssets = contiguousScreenshotAssets(from: assets, within: seconds)
            var results: [UIImage] = []
            let imageManager = PHImageManager.default()
            let requestOptions = PHImageRequestOptions()
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.resizeMode = .exact
            requestOptions.isSynchronous = true
            requestOptions.isNetworkAccessAllowed = true

            for asset in recentAssets.reversed() {
                let targetSize = CGSize(
                    width: CGFloat(asset.pixelWidth),
                    height: CGFloat(asset.pixelHeight)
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

            return results
        }.value
    }

    static func detectBurst(
        within seconds: TimeInterval = 30,
        latestWithin maximumAge: TimeInterval = 5 * 60,
        limit: Int = 20
    ) async -> [UIImage]? {
        let status = currentAuthorization
        guard status == .authorized || status == .limited else { return nil }

        return await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = limit
            options.predicate = NSPredicate(
                format: "mediaSubtype & %d != 0",
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )

            let assets = PHAsset.fetchAssets(with: .image, options: options)
            guard let latestDate = assets.firstObject?.creationDate,
                  Date().timeIntervalSince(latestDate) <= maximumAge else { return nil }
            let burstAssets = contiguousScreenshotAssets(from: assets, within: seconds)
            guard burstAssets.count >= 2 else { return nil }

            var results: [UIImage] = []
            let imageManager = PHImageManager.default()
            let requestOptions = PHImageRequestOptions()
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.resizeMode = .exact
            requestOptions.isSynchronous = true
            requestOptions.isNetworkAccessAllowed = true

            for asset in burstAssets.reversed() {
                let targetSize = CGSize(
                    width: CGFloat(asset.pixelWidth),
                    height: CGFloat(asset.pixelHeight)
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

    /// Returns the newest contiguous group. Assets must be sorted newest first.
    /// The group ends as soon as two adjacent screenshots are farther apart.
    private static func contiguousScreenshotAssets(
        from assets: PHFetchResult<PHAsset>,
        within seconds: TimeInterval
    ) -> [PHAsset] {
        guard assets.count > 0 else { return [] }

        var result = [assets[0]]
        for index in 1 ..< assets.count {
            let newer = assets[index - 1]
            let older = assets[index]
            guard let newerDate = newer.creationDate,
                  let olderDate = older.creationDate,
                  newerDate.timeIntervalSince(olderDate) <= seconds else { break }
            result.append(older)
        }
        return result
    }
}
