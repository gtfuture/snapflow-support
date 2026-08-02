import PhotosUI
import SwiftUI

struct HomeView: View {
    @StateObject private var historyStore = HistoryStore()
    @State private var selections: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var result: UIImage?
    @State private var isProcessing = false
    @State private var wasAutomaticallyOrdered = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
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
            .navigationTitle("Snapflow")
            .navigationBarTitleDisplayMode(.inline)
            .alert("无法生成长图", isPresented: errorPresented) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "请重试")
            }
        }
        .tint(.flowBlue)
    }

    private var landing: some View {
        let pickerTitle = isProcessing ? "正在分析…" : "选择截图"
        return VStack(alignment: .leading, spacing: 0) {
            Spacer()

            Image(systemName: "rectangle.3.group.fill")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(Color.flowBlue)
                .accessibilityHidden(true)

            Text("让截图自然延伸")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .padding(.top, 24)

            Text("选择连续截图，自动去除重叠部分，生成一张长图。")
                .font(.title3)
                .foregroundStyle(.secondary)
                .lineSpacing(5)
                .padding(.top, 12)

            if !historyStore.items.isEmpty {
                NavigationLink {
                    HistoryView(store: historyStore)
                } label: {
                    HStack {
                        Label("最近生成", systemImage: "clock.arrow.circlepath")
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

            Label("仅在此 iPhone 上处理", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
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
                try historyStore.add(stitched)
                result = stitched
                images.removeAll(keepingCapacity: false)
                selections.removeAll(keepingCapacity: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
}

private extension Color {
    static let flowBlue = Color(red: 40 / 255, green: 120 / 255, blue: 1)
}
