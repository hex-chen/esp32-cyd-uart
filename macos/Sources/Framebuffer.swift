import Cocoa
import CoreText

final class Framebuffer {
    static let shared = Framebuffer()
    let W = 240, H = 320, ROW = 30
    private var bits = [UInt8](repeating: 0, count: 240 * 320 / 8)
    private let lock = NSLock()

    func clear() { lock.withLock { bits = [UInt8](repeating: 0, count: W * H / 8) } }

    func set(_ x: Int, _ y: Int, _ on: Bool) {
        guard x >= 0, x < W, y >= 0, y < H else { return }
        lock.withLock {
            let i = y * ROW + x / 8
            let m: UInt8 = 1 << (7 - UInt8(x % 8))
            if on { bits[i] |= m } else { bits[i] &= ~m }
        }
    }

    func pixel(_ x: Int, _ y: Int, _ on: Int) { set(x, y, on != 0) }

    func line(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ on: Int) {
        var x = x0, y = y0
        let dx = abs(x1 - x0), dy = abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1
        var err = dx - dy
        while true {
            set(x, y, on != 0)
            if x == x1 && y == y1 { break }
            let e2 = 2 * err
            if e2 > -dy { err -= dy; x += sx }
            if e2 < dx { err += dx; y += sy }
        }
    }

    func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ on: Int) {
        line(x, y, x + w - 1, y, on)
        line(x, y + h - 1, x + w - 1, y + h - 1, on)
        line(x, y, x, y + h - 1, on)
        line(x + w - 1, y, x + w - 1, y + h - 1, on)
    }

    func fillRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ on: Int) {
        for yy in y..<(y + h) { line(x, yy, x + w - 1, yy, on) }
    }

    func circle(_ cx: Int, _ cy: Int, _ r: Int, _ on: Int) {
        var x = r, y = 0, err = 1 - r
        while x >= y {
            set(cx + x, cy + y, on != 0); set(cx + y, cy + x, on != 0)
            set(cx - y, cy + x, on != 0); set(cx - x, cy + y, on != 0)
            set(cx - x, cy - y, on != 0); set(cx - y, cy - x, on != 0)
            set(cx + y, cy - x, on != 0); set(cx + x, cy - y, on != 0)
            y += 1
            if err < 0 { err += 2 * y + 1 } else { x -= 1; err += 2 * (y - x) + 1 }
        }
    }

    func text(_ x: Int, _ y: Int, _ s: String, _ size: Int, _ on: Int) {
        let mask = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: W * H)
        defer { mask.deinitialize(); mask.deallocate() }
        mask.initialize(repeating: 0)
        guard let ctx = CGContext(data: mask.baseAddress, width: W, height: H,
                                  bitsPerComponent: 8, bytesPerRow: W,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, CGFloat(max(6, size)), nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)
        ]
        let astr = CFAttributedStringCreate(kCFAllocatorDefault, s as CFString, attrs as CFDictionary)!
        let ctline = CTLineCreateWithAttributedString(astr)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        ctx.translateBy(x: CGFloat(x), y: CGFloat(H - y - max(6, size)))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        CTLineDraw(ctline, ctx)
        ctx.restoreGState()
        lock.withLock {
            for yy in 0..<H {
                for xx in 0..<W where mask[yy * W + xx] > 100 {
                    let i = yy * ROW + xx / 8
                    let m: UInt8 = 1 << (7 - UInt8(xx % 8))
                    if on != 0 { bits[i] |= m } else { bits[i] &= ~m }
                }
            }
        }
    }

    func putHTML(_ html: String) {
        let wrapped = "<html><head><meta charset='utf-8'><style>body{margin:6px;background:#000;color:#fff;font-family:'PingFang SC',sans-serif;font-size:17px;line-height:1.35}</style></head><body>" + html + "</body></html>"
        let attr = try? NSAttributedString(
            html: Data(wrapped.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
        guard let attr else { return }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 32) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: W, height: H).fill()
        attr.draw(in: NSRect(x: 6, y: 4, width: W - 12, height: H - 8))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return }
        let stride = rep.bytesPerRow
        lock.withLock {
            bits = [UInt8](repeating: 0, count: W * H / 8)
            for y in 0..<H {
                for x in 0..<W {
                    let p = data + y * stride + x * 4
                    let lum = 0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])
                    if lum > 110 {
                        bits[y * ROW + x / 8] |= 1 << (7 - UInt8(x % 8))
                    }
                }
            }
        }
    }

    func renderText(_ text: String, title: String, size: Int, invert: Bool) -> [UInt8] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                    isPlanar: false, colorSpaceName: .deviceRGB,
                                    bytesPerRow: 0, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let bg = invert ? NSColor.white : NSColor.black
        let fg = invert ? NSColor.black : NSColor.white
        bg.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        if !title.isEmpty {
            fg.setFill(); NSRect(x: 0, y: 0, width: W, height: 26).fill()
            let tf = NSFont(name: "PingFangSC-Medium", size: 14) ?? NSFont.systemFont(ofSize: 14)
            let ta = NSAttributedString(string: title, attributes: [.font: tf, .foregroundColor: invert ? NSColor.white : NSColor.black])
            ta.draw(at: NSPoint(x: 8, y: 5))
        }
        let f = NSFont(name: "PingFangSC-Regular", size: CGFloat(size)) ?? NSFont.systemFont(ofSize: CGFloat(size))
        let a = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: fg])
        a.draw(in: NSRect(x: 8, y: title.isEmpty ? 12 : 38, width: W - 16, height: H - 60))
        fg.setFill()
        NSBezierPath(rect: NSRect(x: 8, y: H - 24, width: W - 17, height: 1)).fill()
        let ff = NSFont(name: "PingFangSC-Regular", size: 11) ?? NSFont.systemFont(ofSize: 11)
        NSAttributedString(string: "CYD SERIAL DISPLAY", attributes: [.font: ff, .foregroundColor: fg])
            .draw(at: NSPoint(x: 8, y: H - 19))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return [] }
        let stride = rep.bytesPerRow
        var out = [UInt8](repeating: 0, count: W * H / 8)
        for y in 0..<H {
            for x in 0..<W {
                let p = data + y * stride + x * 4
                let lum = 0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])
                if lum > 110 { out[y * ROW + x / 8] |= 1 << (7 - UInt8(x % 8)) }
            }
        }
        return out
    }

    func renderImage(_ image: NSImage) -> [UInt8] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                    isPlanar: false, colorSpaceName: .deviceRGB,
                                    bytesPerRow: 0, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return [] }
        let stride = rep.bytesPerRow
        var out = [UInt8](repeating: 0, count: W * H / 8)
        for y in 0..<H {
            for x in 0..<W {
                let p = data + y * stride + x * 4
                let lum = 0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])
                if lum > 110 { out[y * ROW + x / 8] |= 1 << (7 - UInt8(x % 8)) }
            }
        }
        return out
    }

    func bytes() -> [UInt8] { lock.withLock { bits } }
}
