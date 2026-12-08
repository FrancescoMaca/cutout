import SwiftUI
import Combine

struct ScreenshotsTabView: View {
    @ObservedObject var manager: ScreenshotManager

    var body: some View {
        if let error = manager.errorMessage {
            PanelEmptyState(symbolName: "lock.fill", title: "No folder access", detail: error)
        } else if manager.items.isEmpty {
            PanelEmptyState(symbolName: "camera.viewfinder", title: "No screenshots yet",
                            detail: "New captures appear here. Drag one straight into another app.")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(manager.items) { item in
                        card(item)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }
        }
    }

    private func card(_ item: ScreenshotItem) -> some View {
        VStack(spacing: 6) {
            Button { manager.open(item) } label: {
                ScreenshotThumbnail(image: manager.thumbnails[item.id])
                    .frame(width: 140, height: 90)
                    .padding(3)
            }
            .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.03))
            .panelCard()
            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
            .help("Click to open, drag to share")

            Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            HStack(spacing: 8) {
                PanelIconButton(symbolName: "doc.on.doc", label: "Copy") { manager.copy(item) }
                PanelIconButton(symbolName: "folder", label: "Show in Finder") { manager.reveal(item) }
                PanelIconButton(symbolName: "xmark", label: item.isFromClipboard ? "Delete this screenshot" : "Remove from list (keeps the file)") { manager.dismiss(item) }
            }
        }
    }
}

struct ScreenshotThumbnail: View {
    let image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }
}

struct ScreenshotToastView: View {
    let item: ScreenshotItem
    @ObservedObject var manager: ScreenshotManager
    let size: CGSize
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 22, height: 22)
                Spacer()
                ScreenshotThumbnail(image: manager.thumbnails[item.id])
                    .frame(width: 36, height: 22)
            }

            Text(item.isFromClipboard ? "Screenshot saved from the clipboard. Drag me or click." : "Screenshot saved. Drag me or click.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height - 10, alignment: .top)
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
    }
}
