import Cocoa
import SwiftUI

struct ImageItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let name: String
}

final class ImageLibrary: ObservableObject {
    static let shared = ImageLibrary()
    @Published var items: [ImageItem] = []
    @Published var status = ""
    private let dir: URL

    init() {
        let app = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = app.appendingPathComponent("CYD串口屏/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir,
                        includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        items = files.filter { ["png", "jpg", "jpeg", "heic", "tiff", "gif"]
            .contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ImageItem(id: $0.lastPathComponent, url: $0, name: $0.deletingPathExtension().lastPathComponent) }
    }

    @discardableResult
    func importImage(_ url: URL) -> Bool {
        guard let img = NSImage(contentsOf: url) else {
            setStatus("读取图片失败")
            return false
        }
        // 统一转 PNG 存入 app 目录，避免格式/权限问题
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            setStatus("转换图片失败")
            return false
        }
        let base = url.deletingPathExtension().lastPathComponent
        let name = "\(base)-\(Int(Date().timeIntervalSince1970)).png"
        let dest = dir.appendingPathComponent(name)
        do {
            try png.write(to: dest)
            reload()
            setStatus("已存入 app：\(name)")
            return true
        } catch {
            setStatus("保存失败：\(error.localizedDescription)")
            return false
        }
    }

    func send(_ item: ImageItem) {
        guard Serial.shared.connected else { setStatus("未连接串口"); return }
        guard let img = NSImage(contentsOf: item.url) else { setStatus("读取失败"); return }
        let bits = Framebuffer.shared.renderImage(img)
        let ok = Serial.shared.send(bits: bits)
        setStatus(ok ? "已发送：\(item.name)" : "发送失败")
    }

    func remove(_ item: ImageItem) {
        try? FileManager.default.removeItem(at: item.url)
        reload()
        setStatus("已删除")
    }

    func openPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.title = "选择图片（会存进 app）"
        if panel.runModal() == .OK {
            for url in panel.urls { _ = importImage(url) }
        }
    }

    private func setStatus(_ s: String) {
        DispatchQueue.main.async { self.status = s }
    }
}

struct ImageThumbnail: View {
    let item: ImageItem
    var body: some View {
        Group {
            if let img = NSImage(contentsOf: item.url) {
                Image(nsImage: img).resizable().scaledToFit()
            } else {
                Color.gray.opacity(0.2)
            }
        }
    }
}
