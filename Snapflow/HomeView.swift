import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLanguage.storedKey) private var languageRaw = AppLanguage.system.rawValue
    @StateObject private var historyStore = HistoryStore()
    @State private var selections: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var result: UIImage?
    @State private var isProcessing = false
    @State private var wasAutomaticallyOrdered = false
    @State private var offersDirectJoin = false
    @State private var errorMessage: String?
    @State private var burstImages: [UIImage] = []
    @State private var showBurstAlert = false

    @ViewBuilder
    private var mainContent: some View {
        if let result {
            ResultView(image: result) {
                self.result = nil
                images = []
                selections = []
            }
        } else if !images.isEmpty {
            SelectionReviewView(
                images: $images,
                isProcessing: isProcessing,
                wasAutomaticallyOrdered: wasAutomaticallyOrdered
            ) {
                generateLongImage()
            } cancel: {
                images = []
                selections = []
                wasAutomaticallyOrdered = false
            }
        } else {
            landing
        }
    }

    var body: some View {
        NavigationStack {
            mainContent
                .navigationTitle("Snapflow")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        languageMenu
                    }
                }
            .alert("Continuous Screenshots Detected", isPresented: $showBurstAlert) {
                Button("Stitch Now") {
                    Task { await processScreenshots(burstImages) }
                }
                Button("Ignore", role: .cancel) {
                    burstImages = []
                }
            } message: {
                Text("Found \(burstImages.count) recent screenshots. Stitch them into one long image?")
            }
            .alert("Couldn't Create Long Image", isPresented: errorPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "Please try again")
            }
            .alert("No Continuous Content Found", isPresented: $offersDirectJoin) {
                Button("Stitch Web Content") { generateWebContent() }
                Button("Stitch Full Images") { generateDirectly() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("There isn't enough common content between the images. Web Content mode removes the fixed side columns; Full Stitch keeps the whole image.")
            }
        }
        .tint(.flowBlue)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await detectScreenshotBurst() }
            }
        }
    }

    private var languageMenu: some View {
        Menu {
            ForEach(AppLanguage.allCases) { language in
                Button {
                    languageRaw = language.rawValue
                } label: {
                    if language.rawValue == languageRaw {
                        Label(language.displayName, systemImage: "checkmark")
                    } else {
                        Text(language.displayName)
                    }
                }
            }
        } label: {
            Image(systemName: "globe")
                .accessibilityLabel(AppLanguage.localize("Switch Language"))
        }
    }

    private var landing: some View {
        let pickerTitle = AppLanguage.localize(
            isProcessing ? "Analyzing…" : "Select Screenshots"
        )
        return VStack(alignment: .leading, spacing: 0) {
            Spacer()

            Image(systemName: "rectangle.3.group.fill")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(Color.flowBlue)
                .accessibilityHidden(true)

            Text("Let Screenshots Flow Naturally")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .padding(.top, 24)

            Text("Select consecutive screenshots and Snapflow removes overlapping parts to create one long image.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .lineSpacing(5)
                .padding(.top, 12)

            if !historyStore.items.isEmpty {
                NavigationLink {
                    HistoryView(store: historyStore)
                } label: {
                    HStack {
                        Label("Recent", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("\(historyStore.items.count)")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .padding(.top, 24)
            }

            Spacer()

            PhotosPicker(
                selection: $selections,
                maxSelectionCount: 20,
                matching: .images,
                photoLibrary: .shared()
            ) {
                Label(pickerTitle, systemImage: "photo.on.rectangle.angled")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 17)
                    .foregroundStyle(.white)
                    .background(Color.flowBlue, in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(isProcessing)
            .onChange(of: selections) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task { await importImages(newItems) }
            }

            Button {
                Task { await importRecentScreenshots() }
            } label: {
                Label("Recent Screenshots", systemImage: "camera.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 17)
                    .foregroundStyle(.primary)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(isProcessing)
            .padding(.top, 12)

            Label("Processed only on this device", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    @MainActor
    private func importImages(_ items: [PhotosPickerItem]) async {
        isProcessing = true
        defer { isProcessing = false }

        do {
            var imported: [UIImage] = []
            for item in items {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    throw StitchError.unreadableImage
                }
                imported.append(image)
            }
            guard imported.count >= 2 else { throw StitchError.tooFewImages }
            if let ordered = try ImageStitcher.ordered(imported) {
                images = ordered
                wasAutomaticallyOrdered = true
            } else {
                images = imported
                wasAutomaticallyOrdered = false
            }
        } catch {
            errorMessage = error.localizedDescription
            selections = []
        }
    }

    private func generateLongImage() {
        Task { @MainActor in
            isProcessing = true
            await Task.yield()
            defer { isProcessing = false }
            do {
                let stitched = try autoreleasepool {
                    try ImageStitcher.stitch(images)
                }
                try finish(with: stitched)
            } catch {
                if let stitchError = error as? StitchError, case .noOverlap = stitchError {
                    offersDirectJoin = true
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func generateDirectly() {
        Task { @MainActor in
            isProcessing = true
            await Task.yield()
            defer { isProcessing = false }
            do {
                let stitched = try autoreleasepool {
                    try ImageStitcher.concatenate(images)
                }
                try finish(with: stitched)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func generateWebContent() {
        Task { @MainActor in
            isProcessing = true
            await Task.yield()
            defer { isProcessing = false }
            do {
                let stitched = try autoreleasepool {
                    try ImageStitcher.concatenateWebContent(images)
                }
                try finish(with: stitched)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func finish(with stitched: UIImage) throws {
        try historyStore.add(stitched)
        result = stitched
        images.removeAll(keepingCapacity: false)
        selections.removeAll(keepingCapacity: false)
    }

    private func importRecentScreenshots() async {
        isProcessing = true
        defer { isProcessing = false }
        let status = await ScreenshotFetcher.requestAuthorization()
        guard status == .authorized || status == .limited else {
            errorMessage = AppLanguage.localize("Photo library access is required to read recent screenshots. You can also use \"Select Screenshots\" to pick from your library.")
            return
        }
        let screenshots = await ScreenshotFetcher.recentScreenshots(within: 30, limit: 20)
        guard screenshots.count >= 2 else {
            errorMessage = StitchError.tooFewImages.localizedDescription
            return
        }
        await processScreenshots(screenshots)
    }

    private func detectScreenshotBurst() async {
        guard images.isEmpty, result == nil, !isProcessing else { return }
        if let burst = await ScreenshotFetcher.detectBurst(
            within: 30,
            latestWithin: 5 * 60,
            limit: 20
        ) {
            burstImages = burst
            showBurstAlert = true
        }
    }

    private func processScreenshots(_ screenshots: [UIImage]) async {
        do {
            guard screenshots.count >= 2 else { throw StitchError.tooFewImages }
            if let ordered = try ImageStitcher.ordered(screenshots) {
                images = ordered
                wasAutomaticallyOrdered = true
            } else {
                images = screenshots
                wasAutomaticallyOrdered = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

}
