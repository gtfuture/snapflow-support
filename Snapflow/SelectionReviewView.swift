import SwiftUI

struct SelectionReviewView: View {
    @Binding var images: [UIImage]
    let isProcessing: Bool
    let wasAutomaticallyOrdered: Bool
    let generate: () -> Void
    let cancel: () -> Void
    @State private var preview: ScreenshotPreview?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: wasAutomaticallyOrdered ? "checkmark.circle.fill" : "hand.draw.fill")
                    .foregroundStyle(wasAutomaticallyOrdered ? Color.accentColor : .orange)
                let statusText: LocalizedStringKey = wasAutomaticallyOrdered
                    ? "Auto-sorted. Long-press the handle on the right to adjust."
                    : "Couldn't detect the full order. Long-press the handle on the right to adjust."
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemBackground))

            List {
                ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                    screenshotRow(image, index: index)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            preview = ScreenshotPreview(index: index, image: image)
                        }
                }
                .onMove { source, destination in
                    images.move(fromOffsets: source, toOffset: destination)
                }
                .onDelete { offsets in
                    images.remove(atOffsets: offsets)
                    if images.isEmpty { cancel() }
                }
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(.active))

            Button(action: generate) {
                Label(
                    isProcessing ? "Analyzing overlapping areas…" : "Create Long Image",
                    systemImage: isProcessing ? "hourglass" : "rectangle.3.group"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(images.count < 2 || isProcessing)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .navigationTitle("\(images.count) Selected")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Choose Again", role: .cancel, action: cancel)
                    .disabled(isProcessing)
            }
        }
        .fullScreenCover(item: $preview) { item in
            NavigationStack {
                ZoomableImageView(image: item.image)
                    .background(Color.black.ignoresSafeArea())
                    .navigationTitle("Screenshot \(item.index + 1)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { preview = nil }
                        }
                    }
            }
        }
    }

    private func screenshotRow(_ image: UIImage, index: Int) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)

            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 46, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text("Screenshot \(index + 1)")
                    .font(.subheadline.weight(.semibold))
                Text("\(Int(image.size.width)) × \(Int(image.size.height))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Screenshot \(index + 1)")
        .accessibilityHint("Tap to view full size")
    }
}

private struct ScreenshotPreview: Identifiable {
    let index: Int
    let image: UIImage
    var id: Int { index }
}
