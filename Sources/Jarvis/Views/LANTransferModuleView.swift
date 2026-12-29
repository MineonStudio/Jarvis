import AppKit
import LANTransfer
import SwiftUI

struct LANTransferModuleView: View {
    @ObservedObject private var store = ShareStore.shared

    @State private var search = TransferSearch()

    var body: some View {
        JarvisContentArea(
            leadingToolbar: {
                JarvisLeadingToolbarItem(id: "lan-transfer.sharing") {
                    JarvisToolbarTextButton(title: store.running ? "停止共享" : "启动共享") {
                        if store.running {
                            store.stop()
                        } else {
                            store.start()
                        }
                    }
                }
            },
            trailingToolbar: {
                ToolbarItem(id: "lan-transfer.search", placement: .automatic) {
                    JarvisToolbarSearchField(
                        text: $search.query,
                        placeholder: "搜索文件、文本或设备",
                        onSubmit: { search.advance() }
                    )
                }
            },
            content: {
                VStack(spacing: JarvisSpacing.columnGap) {
                    LANTransferView()
                        .frame(maxWidth: .infinity)
                        .frame(height: 176)
                        .jarvisModulePanel()

                    LANTransferTasksView(search: $search)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .jarvisModulePanel()
                }
            }
        )
    }
}
