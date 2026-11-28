#!/usr/bin/env python3
"""触摸校准探针：连续读 TR 原始值，按住屏幕不同位置记录。"""
import glob
import sys
import time
import serial


def frame(cmd, payload=b""):
    lo, hi = len(payload) & 0xFF, (len(payload) >> 8) & 0xFF
    chk = (cmd + lo + hi + sum(payload)) & 0xFF
    return bytes([0xA5, 0x5A, cmd, lo, hi]) + payload + bytes([chk])


port = sorted(glob.glob("/dev/cu.usbserial-*"))[0]
print("port:", port)
with serial.Serial(port, 115200, timeout=1) as s:
    time.sleep(0.5)
    s.reset_input_buffer()
    last = ""
    while True:
        s.write(frame(0x08))
        line = s.readline().decode(errors="replace").strip()
        if line and line != last:
            print(line, flush=True)
            last = line
        time.sleep(0.1)
