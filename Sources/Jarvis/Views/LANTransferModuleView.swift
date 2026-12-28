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
                    Button {
                        if store.running {
                            store.stop()
                        } else {
                            store.start()
                        }
                    } label: {
                        HStack(spacing: JarvisSpacing.iconGap) {
                            Image(systemName: store.running ? "stop.fill" : "wifi")
                            Text(store.running ? "停止共享" : "启动共享")
                        }
                    }
                    .buttonStyle(JarvisToolbarButtonStyle.menu(
                        tint: store.running ? .red : nil
                    ))
                    .help(store.running ? "停止文件传输" : "启动文件传输")
                }
            },
            trailingToolbar: {
                ToolbarItem(id: "lan-transfer.search", placement: .automatic) {
                    JarvisToolbarSearchField(
                        text: $search.query,
                        placeholder: "搜索文件、文本或设备",
                        onSubmit: { search.advance() }
                    )
                    .onExitCommand { search.query = "" }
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
