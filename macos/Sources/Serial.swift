import Foundation

final class Serial: ObservableObject {
    static let shared = Serial()
    @Published var portPath = ""
    @Published var connected = false
    @Published var bootPressed = false
    @Published var log = ""

    private var fd: Int32 = -1
    private let lock = NSLock()

    var ports: [String] {
        var gt = glob_t()
        defer { globfree(&gt) }
        glob("/dev/cu.usbserial-*", GLOB_NOSORT, nil, &gt)
        return (0..<Int(gt.gl_matchc)).compactMap { i in
            guard let p = gt.gl_pathv[i] else { return nil }
            return String(cString: p)
        }
    }

    private func say(_ s: String) {
        DispatchQueue.main.async { self.log += s + "\n" }
    }

    func connect(_ path: String) {
        disconnect()
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { say("[err] open \(path) 失败"); return }
        var to = termios()
        tcgetattr(fd, &to)
        cfsetspeed(&to, speed_t(115200))
        to.c_cflag = (to.c_cflag & ~tcflag_t(CSIZE) & ~tcflag_t(PARENB) & ~tcflag_t(CSTOPB))
            | tcflag_t(CS8 | CLOCAL | CREAD)
        to.c_iflag = 0; to.c_oflag = 0; to.c_lflag = 0
        withUnsafeMutablePointer(to: &to.c_cc) { cc in
            cc.pointee.16 = 0   // VMIN
            cc.pointee.17 = 1   // VTIME
        }
        tcsetattr(fd, TCSANOW, &to)
        tcflush(fd, TCIOFLUSH)
        portPath = path
        connected = true
        say("[serial] 已连接 \(path)")
        pollStatus()
    }

    func disconnect() {
        if fd >= 0 { close(fd); fd = -1 }
        connected = false
    }

    private func frame(_ cmd: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let lo = UInt8(payload.count & 0xff), hi = UInt8((payload.count >> 8) & 0xff)
        var chk = cmd + lo + hi
        for b in payload { chk &+= b }
        return [0xA5, 0x5A, cmd, lo, hi] + payload + [chk]
    }

    func writeFrame(_ cmd: UInt8, _ payload: [UInt8] = []) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return false }
        let data = frame(cmd, payload)
        var sent = 0
        while sent < data.count {
            let n = data.withUnsafeBytes { raw in
                write(fd, raw.baseAddress!.advanced(by: sent), data.count - sent)
            }
            if n <= 0 { usleep(1000); continue }
            sent += n
        }
        return true
    }

    func send(bits: [UInt8]) -> Bool { writeFrame(0x01, bits) }
    func clear() -> Bool { writeFrame(0x02) }
    func backlight(_ on: Bool) -> Bool { writeFrame(0x03, [on ? 1 : 0]) }

    func readLine(timeoutMs: Int = 300) -> String? {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000)
        var buf = [UInt8]()
        while Date() < deadline {
            var c: UInt8 = 0
            let n = withUnsafeMutablePointer(to: &c) { read(fd, $0, 1) }
            if n > 0 {
                if c == 0x0A { return String(bytes: buf, encoding: .utf8) }
                buf.append(c)
                if buf.count > 64 { buf.removeAll() }
            } else {
                usleep(2000)
            }
        }
        return nil
    }

    func ping() -> String {
        guard writeFrame(0x04) else { return "未连接" }
        return readLine(timeoutMs: 500) ?? "超时"
    }

    func pollStatus() {
        DispatchQueue.global(qos: .utility).async {
            while self.fd >= 0 {
                if self.writeFrame(0x05) {
                    if let line = self.readLine(timeoutMs: 200), line.hasPrefix("ST ") {
                        let v = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                        let pressed = v == "1"
                        DispatchQueue.main.async { self.bootPressed = pressed }
                    }
                }
                Thread.sleep(forTimeInterval: 0.4)
            }
        }
    }

    func stateBits() -> Int32 {
        var v: Int32 = connected ? 1 : 0
        if bootPressed { v |= 2 }
        return v
    }
}
