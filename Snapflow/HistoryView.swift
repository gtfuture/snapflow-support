import SwiftUI

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var pendingDeletion: HistoryItem?
    @State private var selectedItem: HistoryItem?

    private let columns = [
        GridItem(.adaptive(minimum: 145), spacing: 14)
    ]

    var body: some View {
        Group {
            if store.items.isEmpty {
                ContentUnavailableView(
                    "No Long Images Yet",
                    systemImage: "rectangle.3.group",
                    description: Text("Long images you create will be saved here.")
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(store.items) { item in
                            ZStack(alignment: .topTrailing) {
                                historyCard(item)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectedItem = item
                                    }
                                    .onLongPressGesture(minimumDuration: 0.5) {
                                        pendingDeletion = item
                                    }
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction {
                                        selectedItem = item
                                    }

                                historyMenu(for: item)
                            }
                            .id(item.id)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("Recent")
        .navigationDestination(item: $selectedItem) { item in
            historyDetail(item)
        }
        .alert(
            "Delete this long image?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let item = pendingDeletion { store.delete(item) }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        }
    }

    private func deleteButton(for item: HistoryItem) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) {
            pendingDeletion = item
        }
    }

    private func historyMenu(for item: HistoryItem) -> some View {
        Menu {
            deleteButton(for: item)
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More Actions")
        .padding(6)
        .zIndex(1)
    }

    private func historyCard(_ item: HistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image = store.thumbnail(for: item) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .clipped()

            Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                .font(.subheadline.weight(.medium))
            Text("\(item.width) × \(item.height)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func historyDetail(_ item: HistoryItem) -> some View {
        if let image = store.image(for: item) {
            ResultView(image: image, showsStartOver: false) {}
        } else {
            ContentUnavailableView("Image Not Found", systemImage: "photo.badge.exclamationmark")
        }
    }
}
