import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var serial = Serial.shared
    @ObservedObject var cpp = CppRunner.shared
    @ObservedObject var images = ImageLibrary.shared
    @ObservedObject var video = VideoPlayer.shared
    @State private var tab = 0
    @State private var text = "你好，串口屏！\n拖拽图片或写 C++ 都能控制它。"
    @State private var titleText = "Mac 上位机"
    @State private var fontSize = 20
    @State private var invert = false
    @State private var templates: [String] = UserDefaults.standard.stringArray(forKey: "templates") ?? ["你好，串口屏！"]
    @State private var history: [String] = UserDefaults.standard.stringArray(forKey: "history") ?? []
    @State private var newTemplate = ""
    @State private var code = (try? String(contentsOfFile: Bundle.main.bundleURL
        .appendingPathComponent("Contents/Resources/SDK/example.cpp").path)) ?? "// 写 cyd_main() 控制屏幕"
    @State private var dropTargeted = false
    @State private var status = ""
    @State private var rx1 = "40"; @State private var ry1 = "60"
    @State private var rx2 = "200"; @State private var ry2 = "260"

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏：串口选择 + 状态
            HStack {
                Text("CYD 串口屏").font(.headline)
                Picker("", selection: $serial.portPath) {
                    ForEach(serial.ports, id: \.self) { Text($0).tag($0) }
                }.frame(width: 260)
                Button("扫描") { if let p = serial.ports.first { serial.portPath = p } }
                Button(serial.connected ? "断开" : "连接") {
                    if serial.connected { serial.disconnect() } else { serial.connect(serial.portPath) }
                }
                Button("Ping") { status = serial.ping() }
                Circle().fill(serial.connected ? Color.green : Color.gray).frame(width: 10, height: 10)
                if serial.bootPressed { Text("BOOT").font(.caption).foregroundColor(.orange) }
                Text(status).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("清屏") { _ = serial.clear() }
                Button("背光") { _ = serial.backlight(true) }
                Button("熄屏") { _ = serial.backlight(false) }
            }
            .padding(8).background(Color(NSColor.windowBackgroundColor))

            TabView(selection: $tab) {
                // 文字
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("标题", text: $titleText).textFieldStyle(.roundedBorder).frame(width: 200)
                        Stepper("字号 \(fontSize)", value: $fontSize, in: 12...32)
                        Toggle("反白", isOn: $invert)
                        Spacer()
                        Button("发送到屏幕") { sendText(text) }.keyboardShortcut(.defaultAction)
                    }
                    TextEditor(text: $text).font(.system(size: 14)).border(Color.gray.opacity(0.3))
                    HStack {
                        TextField("新模板", text: $newTemplate).textFieldStyle(.roundedBorder).frame(width: 180)
                        Button("存为模板") {
                            if !newTemplate.isEmpty {
                                templates.append(newTemplate)
                                UserDefaults.standard.set(templates, forKey: "templates")
                                newTemplate = ""
                            }
                        }
                        Spacer()
                    }
                    Text("模板").font(.caption)
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(templates, id: \.self) { t in
                                Button(t) { text = t; sendText(t) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }.frame(height: 32)
                    Text("历史").font(.caption)
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(history, id: \.self) { h in
                                Button(h) { text = h; sendText(h) }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding().tabItem { Label("文字", systemImage: "textformat") }.tag(0)

                // 图片
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button("导入图片到 app…") { images.openPanel() }
                        Text("拖进来也会存到 app").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Text(images.status).font(.caption).foregroundColor(.secondary)
                    }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 12) {
                            ForEach(images.items) { item in
                                VStack(spacing: 4) {
                                    ImageThumbnail(item: item)
                                        .frame(width: 110, height: 110)
                                        .background(Color.gray.opacity(0.1))
                                        .cornerRadius(6)
                                        .onTapGesture { images.send(item) }
                                    HStack {
                                        Text(item.name).font(.caption).lineLimit(1)
                                        Button("删") { images.remove(item) }.font(.caption)
                                    }
                                }
                            }
                        }
                    }
                    Rectangle().fill(dropTargeted ? Color.blue.opacity(0.2) : Color.gray.opacity(0.05))
                        .overlay(Text("拖图片到这里存入 app，点缩略图发送"))
                        .frame(height: 60)
                        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                            for p in providers {
                                _ = p.loadObject(ofClass: NSURL.self) { obj, _ in
                                    guard let url = obj as? URL else { return }
                                    _ = images.importImage(url)
                                }
                            }
                            return !providers.isEmpty
                        }
                }.padding().tabItem { Label("图片", systemImage: "photo") }.tag(1)

                // C++
                VStack(spacing: 8) {
                    HStack {
                        Text("C++ 代码（自动包含 cyd_sdk.h）").font(.caption)
                        Spacer()
                        Button("载入示例") { code = (try? String(contentsOfFile: Bundle.main.bundleURL
                            .appendingPathComponent("Contents/Resources/SDK/example.cpp").path)) ?? code }
                        Button(cpp.running ? "运行中…" : "编译并运行") { cpp.compileAndRun(code) }
                            .buttonStyle(.borderedProminent).disabled(cpp.running)
                    }
                    TextEditor(text: $code).font(.system(size: 13, design: .monospaced))
                        .border(Color.gray.opacity(0.3))
                    Text("终端").font(.caption)
                    ScrollView {
                        ScrollViewReader { proxy in
                            Text(cpp.terminal).font(.system(.footnote, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onChange(of: cpp.terminal) { _ in proxy.scrollTo("end") }
                            Text("").id("end")
                        }
                    }.frame(height: 160).border(Color.gray.opacity(0.3))
                }.padding().tabItem { Label("C++", systemImage: "chevron.left.forwardslash.chevron.right") }.tag(2)

                // 触摸
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(serial.touchDown ? "● 按压中" : "○ 未按压")
                            .foregroundColor(serial.touchDown ? .green : .secondary)
                            .font(.title2)
                        Text("X: \(serial.touchX)  Y: \(serial.touchY)")
                            .font(.system(.title2, design: .monospaced))
                        Spacer()
                        Text("原始: \(serial.touchRaw())").font(.caption).foregroundColor(.secondary)
                    }
                    Divider()
                    Text("区域判断（板子上执行）").font(.headline)
                    HStack {
                        TextField("x1", text: $rx1).textFieldStyle(.roundedBorder).frame(width: 70)
                        TextField("y1", text: $ry1).textFieldStyle(.roundedBorder).frame(width: 70)
                        TextField("x2", text: $rx2).textFieldStyle(.roundedBorder).frame(width: 70)
                        TextField("y2", text: $ry2).textFieldStyle(.roundedBorder).frame(width: 70)
                    }
                    HStack {
                        Button("查询区域") {
                            let a = Int(rx1) ?? 0, b = Int(ry1) ?? 0
                            let c = Int(rx2) ?? 239, d = Int(ry2) ?? 319
                            status = serial.touchIn(a, b, c, d) ? "区域内：被按压" : "区域内：未按压"
                        }
                        Text(status).foregroundColor(.secondary)
                    }
                    Text("点击屏幕后用「原始」值校准坐标映射。").font(.caption).foregroundColor(.secondary)
                    Spacer()
                }.padding().tabItem { Label("触摸", systemImage: "hand.tap") }.tag(3)

                // 视频
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button("导入视频…") { video.openPanel() }
                        Stepper("每 \(video.everyN) 帧取 1", value: $video.everyN, in: 1...30)
                        Stepper("亮度阈值 \(video.threshold)", value: $video.threshold, in: 10...120)
                        Spacer()
                        if video.playing {
                            Button("停止") { video.pause() }.buttonStyle(.borderedProminent)
                        } else {
                            Button("循环播放") { video.play() }.buttonStyle(.borderedProminent)
                        }
                    }
                    Text(video.status).font(.caption).foregroundColor(.secondary)
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 12) {
                            ForEach(video.frames) { f in
                                VStack(spacing: 4) {
                                    FramePreview(bits: f.bits)
                                        .frame(width: 110, height: 146)
                                        .background(Color.black).cornerRadius(4)
                                        .onTapGesture { video.sendFrame(f) }
                                    Text("帧 \(f.id + 1)").font(.caption)
                                }
                            }
                        }
                    }
                }.padding().tabItem { Label("视频", systemImage: "film") }.tag(4)
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .onAppear { if serial.portPath.isEmpty { serial.portPath = serial.ports.first ?? "" } }
    }

    private func sendText(_ s: String) {
        let bits = Framebuffer.shared.renderText(s, title: titleText, size: fontSize, invert: invert)
        if serial.send(bits: bits) {
            status = "已发送"
            var h = history
            h.insert(s, at: 0)
            history = Array(h.prefix(20))
            UserDefaults.standard.set(history, forKey: "history")
        } else { status = "未连接" }
    }
}
