import Foundation
import AVFoundation
import CoreVideo
import AppKit
import SwiftUI

struct VideoFrame: Identifiable {
    let id: Int
    let bits: [UInt8]
}

final class VideoPlayer: ObservableObject {
    static let shared = VideoPlayer()
    @Published var frames: [VideoFrame] = []
    @Published var status = ""
    @Published var playing = false
    @Published var current = 0
    @Published var threshold: Int = 45     // 二值化阈值：暗底(约15-25)压成0，亮 logo 保留
    @Published var everyN: Int = 5         // 每 N 帧取 1 帧（30fps -> 6fps）
    private var stop = false

    func load(_ url: URL) {
        status = "解码中…"
        frames = []
        DispatchQueue.global(qos: .userInitiated).async {
            let asset = AVURLAsset(url: url)
            guard let reader = try? AVAssetReader(asset: asset),
                  let track = asset.tracks(withMediaType: .video).first else {
                self.setStatus("无法读取视频")
                return
            }
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            reader.add(out)
            reader.startReading()

            var all: [[UInt8]] = []
            var idx = 0
            while let sample = out.copyNextSampleBuffer(),
                  let buf = CMSampleBufferGetImageBuffer(sample) {
                CVPixelBufferLockBaseAddress(buf, .readOnly)
                if idx % self.everyN == 0 {
                    let bits = Self.convert(buf, threshold: self.threshold)
                    all.append(bits)
                }
                CVPixelBufferUnlockBaseAddress(buf, .readOnly)
                idx += 1
            }
            let picked = all.enumerated().map { VideoFrame(id: $0.offset, bits: $0.element) }
            DispatchQueue.main.async {
                self.frames = picked
                self.status = "已解码 \(idx) 帧，取 \(picked.count) 帧"
            }
        }
    }

    static func convert(_ buf: CVPixelBuffer, threshold: Int) -> [UInt8] {
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        let base = CVPixelBufferGetBaseAddress(buf)!
        let stride = CVPixelBufferGetBytesPerRow(buf)
        let sx = Double(w) / 240, sy = Double(h) / 320

        // 先降采样成 240x320 灰度
        var gray = [Int](repeating: 0, count: 240 * 320)
        for y in 0..<320 {
            let srcY = min(h - 1, Int(Double(y) * sy))
            let row = base.advanced(by: srcY * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<240 {
                let srcX = min(w - 1, Int(Double(x) * sx))
                let p = row + srcX * 4
                // BGRA -> 亮度，暗底(约13)映射成0，亮面(约180)映射成高值
                let raw = Int((UInt16(p[0]) * 29 + UInt16(p[1]) * 150 + UInt16(p[2]) * 77) / 256)
                gray[y * 240 + x] = max(0, min(255, (raw - 12) * 255 / 210))
            }
        }

        // Floyd-Steinberg 抖动：保留立方体三个面的明暗层次
        var out = [UInt8](repeating: 0, count: 240 * 320 / 8)
        for y in 0..<320 {
            for x in 0..<240 {
                let i = y * 240 + x
                let v = gray[i]
                let on = v >= 128
                if on { out[y * 30 + x / 8] |= 1 << (7 - UInt8(x % 8)) }
                let err = v - (on ? 255 : 0)
                func add(_ xx: Int, _ yy: Int, _ weight: Int) {
                    let nx = x + xx, ny = y + yy
                    guard nx >= 0, nx < 240, ny >= 0, ny < 320 else { return }
                    let ni = ny * 240 + nx
                    gray[ni] = max(0, min(255, gray[ni] + err * weight / 16))
                }
                add(1, 0, 7); add(-1, 1, 3); add(0, 1, 5); add(1, 1, 1)
            }
        }
        return out
    }

    func play() {
        guard !frames.isEmpty else { setStatus("先导入视频"); return }
        guard Serial.shared.connected else { setStatus("未连接串口"); return }
        playing = true
        stop = false
        DispatchQueue.global(qos: .userInitiated).async {
            while !self.stop {
                for f in self.frames {
                    if self.stop { break }
                    _ = Serial.shared.send(bits: f.bits)
                    DispatchQueue.main.async { self.current = f.id }
                }
            }
            DispatchQueue.main.async { self.playing = false }
        }
    }

    func pause() { stop = true }

    func sendFrame(_ f: VideoFrame) {
        guard Serial.shared.connected else { setStatus("未连接串口"); return }
        _ = Serial.shared.send(bits: f.bits)
        setStatus("已发送第 \(f.id + 1) 帧")
    }

    @discardableResult
    func importVideo(_ url: URL) -> Bool {
        load(url)
        return true
    }

    func openPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.title = "选择视频（转成点阵帧）"
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func setStatus(_ s: String) { DispatchQueue.main.async { self.status = s } }
}

struct FramePreview: View {
    let bits: [UInt8]
    var body: some View {
        if let img = Self.image(from: bits) {
            Image(nsImage: img).resizable().scaledToFit()
        } else {
            Color.black
        }
    }

    private static func image(from bits: [UInt8]) -> NSImage? {
        let w = 240, h = 320
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                          bitsPerSample: 8, samplesPerPixel: 1, hasAlpha: false,
                                          isPlanar: false, colorSpaceName: .deviceWhite,
                                          bytesPerRow: w, bitsPerPixel: 8) else { return nil }
        guard let data = rep.bitmapData else { return nil }
        for y in 0..<h {
            for x in 0..<w {
                let on = (bits[y * 30 + x / 8] & (1 << (7 - UInt8(x % 8)))) != 0
                data[y * w + x] = on ? 255 : 0
            }
        }
        return NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
            rep.draw(in: rect)
            return true
        }
    }
}
