import SwiftUI

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var pendingDeletion: HistoryItem?

    private let columns = [
        GridItem(.adaptive(minimum: 145), spacing: 14)
    ]

    var body: some View {
        Group {
            if store.items.isEmpty {
                ContentUnavailableView(
                    "还没有长图",
                    systemImage: "rectangle.3.group",
                    description: Text("生成的长图会保存在这里。")
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(store.items) { item in
                            ZStack(alignment: .topTrailing) {
                                NavigationLink {
                                    historyDetail(item)
                                } label: {
                                    historyCard(item)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    deleteButton(for: item)
                                }

                                Menu {
                                    deleteButton(for: item)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.headline)
                                        .frame(width: 36, height: 36)
                                        .background(.regularMaterial, in: Circle())
                                }
                                .accessibilityLabel("更多操作")
                                .padding(8)
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("最近生成")
        .confirmationDialog(
            "删除这张长图？",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let item = pendingDeletion { store.delete(item) }
                pendingDeletion = nil
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        }
    }

    private func deleteButton(for item: HistoryItem) -> some View {
        Button("删除", systemImage: "trash", role: .destructive) {
            pendingDeletion = item
        }
    }

    private func historyCard(_ item: HistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image = store.image(for: item) {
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
            ContentUnavailableView("图片不存在", systemImage: "photo.badge.exclamationmark")
        }
    }
}
