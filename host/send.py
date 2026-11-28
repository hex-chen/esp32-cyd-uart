#!/usr/bin/env python3
"""给 CYD 串口显示器发内容（上位机渲染中英文点阵，板子零字库）。

依赖: pip3 install pillow pyserial
用法:
  python3 send.py --text "你好，串口屏"
  python3 send.py --text "多行\n第二行" --size 20 --title "状态"
  python3 send.py --image /path/to/pic.png
  python3 send.py --clear
  python3 send.py --bl 0
  python3 send.py --port /dev/cu.usbserial-210 --text "test"
"""
import argparse
import glob
import os
import sys
import time

W, H = 240, 320
SYNC = bytes([0xA5, 0x5A])
CMD_DRAW, CMD_CLEAR, CMD_BL, CMD_PING = 0x01, 0x02, 0x03, 0x04

FONT_CANDIDATES = [
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/STHeiti Light.ttc",
    "/Library/Fonts/Arial Unicode.ttf",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
]


def pick_port(explicit):
    if explicit:
        return explicit
    ports = sorted(glob.glob("/dev/cu.usbserial-*"))
    if not ports:
        sys.exit("找不到串口。用 --port 指定，例如 /dev/cu.usbserial-210")
    return ports[0]


def font(size):
    from PIL import ImageFont
    for p in FONT_CANDIDATES:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    sys.exit("找不到中文字体，安装 Pillow 或改 FONT_CANDIDATES")


def wrap(text, fnt, max_w, max_lines):
    from PIL import Image, ImageDraw
    d = ImageDraw.Draw(Image.new("1", (1, 1)))
    lines, cur = [], ""
    for ch in text or "":
        if ch == "\n":
            lines.append(cur)
            cur = ""
            continue
        if d.textlength(cur + ch, font=fnt) > max_w:
            lines.append(cur)
            cur = ch
        else:
            cur += ch
        if len(lines) >= max_lines:
            break
    if cur and len(lines) < max_lines:
        lines.append(cur)
    return lines[:max_lines]


def render_text(text, title, size, invert):
    from PIL import Image, ImageDraw
    img = Image.new("1", (W, H), 0 if not invert else 1)  # 0=黑底
    d = ImageDraw.Draw(img)
    fg = 1 if not invert else 0

    if title:
        tf = font(14)
        d.rectangle((0, 0, W - 1, 26), fill=fg)
        d.text((8, 5), title, font=tf, fill=0 if not invert else 1)

    body = font(size)
    lines = wrap(text, body, W - 16, (H - 50) // (size + 6))
    y = 40 if title else 12
    for line in lines:
        d.text((8, y), line, font=body, fill=fg)
        y += size + 6

    d.line((8, H - 24, W - 9, H - 24), fill=fg, width=1)
    d.text((8, H - 19), "CYD SERIAL DISPLAY", font=font(11), fill=fg)
    return img


def render_image(path, invert):
    from PIL import Image, ImageOps
    img = Image.open(path).convert("L").resize((W, H), Image.LANCZOS)
    bw = img.point(lambda p: 255 if p > 127 else 0).convert("1")
    if invert:
        bw = ImageOps.invert(bw.convert("L")).convert("1")
    return bw


def frame(cmd, payload=b""):
    lo, hi = len(payload) & 0xFF, (len(payload) >> 8) & 0xFF
    chk = (cmd + lo + hi + sum(payload)) & 0xFF
    return SYNC + bytes([cmd, lo, hi]) + payload + bytes([chk])


def send(ser, cmd, payload=b"", expect_reply=True):
    data = frame(cmd, payload)
    for i in range(0, len(data), 128):
        ser.write(data[i:i + 128])
        ser.flush()
        time.sleep(0.002)          # CH340 缓冲保守一点
    if expect_reply:
        reply = ser.readline().decode(errors="replace").strip()
        print("[reply]", reply)
        return reply
    return ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", help="串口设备，默认自动找 /dev/cu.usbserial-*")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--text", help="要显示的文字，\\n 换行")
    ap.add_argument("--image", help="图片文件，按 240x320 缩放成 1bit")
    ap.add_argument("--title", default="", help="顶部标题（可选）")
    ap.add_argument("--size", type=int, default=20, help="正文字号，默认 20")
    ap.add_argument("--invert", action="store_true", help="反白显示")
    ap.add_argument("--clear", action="store_true", help="清屏")
    ap.add_argument("--bl", type=int, choices=[0, 1], help="背光 0/1")
    ap.add_argument("--ping", action="store_true", help="只测试连通性")
    args = ap.parse_args()

    import serial
    port = pick_port(args.port)
    print("[port]", port)
    with serial.Serial(port, args.baud, timeout=5) as ser:
        time.sleep(0.3)            # ESP32 复位后启动时间
        ser.reset_input_buffer()
        print("[ping]", send(ser, CMD_PING))
        if args.ping:
            return
        if args.clear:
            send(ser, CMD_CLEAR)
        if args.bl is not None:
            send(ser, CMD_BL, bytes([args.bl]))
        if args.image:
            img = render_image(args.image, args.invert)
        elif args.text:
            img = render_text(args.text.replace("\\n", "\n"), args.title,
                              args.size, args.invert)
        else:
            return
        raw = img.tobytes()
        assert len(raw) == W * H // 8, len(raw)
        send(ser, CMD_DRAW, raw)
        print("[done] 已发送 %d 字节点阵" % len(raw))


if __name__ == "__main__":
    main()
