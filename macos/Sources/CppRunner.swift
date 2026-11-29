import Foundation

// C 结构体布局必须与 cyd_sdk.h 的 CydApi 一致
typealias F0 = @convention(c) () -> Void
typealias F3 = @convention(c) (Int32, Int32, Int32) -> Void
typealias F5 = @convention(c) (Int32, Int32, Int32, Int32, Int32) -> Void
typealias F4 = @convention(c) (Int32, Int32, Int32, Int32) -> Void
typealias FText = @convention(c) (Int32, Int32, UnsafePointer<CChar>?, Int32, Int32) -> Void
typealias FStr = @convention(c) (UnsafePointer<CChar>?) -> Void
typealias F1 = @convention(c) (Int32) -> Void
typealias FState = @convention(c) () -> Int32
typealias FTouchPos = @convention(c) (UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Void
typealias FTouchIn = @convention(c) (Int32, Int32, Int32, Int32) -> Int32

private let noop0: F0 = {}
private let noop1: F1 = { _ in }
private let noop3: F3 = { _, _, _ in }
private let noop4: F4 = { _, _, _, _ in }
private let noop5: F5 = { _, _, _, _, _ in }
private let noopText: FText = { _, _, _, _, _ in }
private let noopStr: FStr = { _ in }
private let noopState: FState = { 0 }
private let noopTouchPos: FTouchPos = { _, _, _ in }
private let noopTouchIn: FTouchIn = { _, _, _, _ in 0 }
private let noopSleep: F1 = { _ in }

struct CydApiSwift {
    var clear: F0 = noop0
    var present: F0 = noop0
    var pixel: F3 = noop3
    var line: F5 = noop5
    var rect: F5 = noop5
    var fill_rect: F5 = noop5
    var circle: F4 = noop4
    var text: FText = noopText
    var put_html: FStr = noopStr
    var backlight: F1 = noop1
    var state: FState = noopState
    var touch_pos: FTouchPos = noopTouchPos
    var touch_in: FTouchIn = noopTouchIn
    var sleep_ms: F1 = noopSleep
    var log: FStr = noopStr
}

private func cStr(_ p: UnsafePointer<CChar>?) -> String {
    guard let p else { return "" }
    return String(cString: p)
}
private let hostClear: F0 = { Framebuffer.shared.clear() }
private let hostPresent: F0 = { _ = Serial.shared.send(bits: Framebuffer.shared.bytes()) }
private let hostPixel: F3 = { Framebuffer.shared.pixel(Int($0), Int($1), Int($2)) }
private let hostLine: F5 = { Framebuffer.shared.line(Int($0), Int($1), Int($2), Int($3), Int($4)) }
private let hostRect: F5 = { Framebuffer.shared.rect(Int($0), Int($1), Int($2), Int($3), Int($4)) }
private let hostFillRect: F5 = { Framebuffer.shared.fillRect(Int($0), Int($1), Int($2), Int($3), Int($4)) }
private let hostCircle: F4 = { Framebuffer.shared.circle(Int($0), Int($1), Int($2), Int($3)) }
private let hostText: FText = { Framebuffer.shared.text(Int($0), Int($1), cStr($2), Int($3), Int($4)) }
private let hostPutHTML: FStr = { Framebuffer.shared.putHTML(cStr($0)) }
private let hostBacklight: F1 = { _ = Serial.shared.backlight($0 != 0) }
private let hostState: FState = { Serial.shared.stateBits() }
private let hostTouchPos: FTouchPos = { x, y, down in
    Serial.shared.queryTouch()
    x?.pointee = Int32(Serial.shared.touchX)
    y?.pointee = Int32(Serial.shared.touchY)
    down?.pointee = Serial.shared.touchDown ? 1 : 0
}
private let hostTouchIn: FTouchIn = { x1, y1, x2, y2 in
    Serial.shared.touchIn(Int(x1), Int(y1), Int(x2), Int(y2)) ? 1 : 0
}
private let hostSleep: F1 = { ms in
    Thread.sleep(forTimeInterval: Double(max(0, ms)) / 1000.0)
}
private let hostLog: FStr = { CppRunner.shared.log(cStr($0)) }

final class CppRunner: ObservableObject {
    static let shared = CppRunner()
    @Published var terminal = ""
    @Published var running = false
    private var api = CydApiSwift()

    func log(_ s: String) { DispatchQueue.main.async { self.terminal += s + "\n" } }

    private func cString(_ p: UnsafePointer<CChar>?) -> String {
        guard let p else { return "" }
        return String(cString: p)
    }

    func prepareAPI() {
        api.clear = hostClear
        api.present = hostPresent
        api.pixel = hostPixel
        api.line = hostLine
        api.rect = hostRect
        api.fill_rect = hostFillRect
        api.circle = hostCircle
        api.text = hostText
        api.put_html = hostPutHTML
        api.backlight = hostBacklight
        api.state = hostState
        api.touch_pos = hostTouchPos
        api.touch_in = hostTouchIn
        api.sleep_ms = hostSleep
        api.log = hostLog
    }

    func compileAndRun(_ code: String) {
        prepareAPI()
        running = true
        log("=== 编译开始 ===")
        DispatchQueue.global(qos: .userInitiated).async {
            let tmp = NSTemporaryDirectory() + "cydcpp-" + UUID().uuidString
            try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
            let bundled = Bundle.main.bundleURL
                .appendingPathComponent("Contents/Resources/SDK").path
            let fallback = "/Users/chen/esp32-cyd-uart/macos/SDK"
            let sdk = FileManager.default.fileExists(atPath: bundled + "/cyd_sdk.h") ? bundled : fallback
            let header = "#include \"cyd_sdk.h\"\n"
            let src = tmp + "/user.cpp"
            try? (header + code).write(toFile: src, atomically: true, encoding: .utf8)
            let dylib = tmp + "/user.dylib"
            let clang = "/usr/bin/xcrun"
            let args = ["clang++", "-shared", "-fPIC", "-std=c++17", "-O2",
                        "-I", sdk, src, sdk + "/cyd_sdk.cpp", "-o", dylib]
            let task = Process()
            task.launchPath = clang
            task.arguments = args
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            do {
                try task.run()
            } catch {
                self.log("[err] 启动 clang++ 失败: \(error)")
                DispatchQueue.main.async { self.running = false }
                return
            }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            task.waitUntilExit()
            if !out.isEmpty { self.log(out.trimmingCharacters(in: .newlines)) }
            guard task.terminationStatus == 0 else {
                self.log("[err] 编译失败 status=\(task.terminationStatus)")
                DispatchQueue.main.async { self.running = false }
                return
            }
            self.log("[ok] 编译成功，加载 dylib")

            guard let handle = dlopen(dylib, RTLD_NOW) else {
                if let e = dlerror() { self.log("[err] dlopen: \(String(cString: e))") }
                DispatchQueue.main.async { self.running = false }
                return
            }
            defer { dlclose(handle) }
            guard let bindPtr = dlsym(handle, "cyd_bind"),
                  let mainPtr = dlsym(handle, "cyd_main") else {
                self.log("[err] 找不到 cyd_bind / cyd_main")
                DispatchQueue.main.async { self.running = false }
                return
            }
            typealias BindFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
            typealias MainFn = @convention(c) () -> Void
            let bind = unsafeBitCast(bindPtr, to: BindFn.self)
            let main = unsafeBitCast(mainPtr, to: MainFn.self)
            withUnsafeMutablePointer(to: &self.api) { bind(UnsafeMutableRawPointer($0)) }
            self.log("=== 运行 cyd_main() ===")
            main()
            self.log("=== 运行结束 ===")
            DispatchQueue.main.async { self.running = false }
        }
    }
}
