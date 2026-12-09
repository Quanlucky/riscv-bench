#!/usr/bin/env python3
"""将二进制 firmware.bin 转为小端 32-bit 十六进制 firmware.hex"""
import sys
from pathlib import Path

data = Path(sys.argv[1]).read_bytes()
if len(data) % 4:
    data += b"\x00" * (4 - len(data) % 4)

lines = [f"{int.from_bytes(data[i:i+4], 'little'):08x}\n" for i in range(0, len(data), 4)]
Path(sys.argv[2]).write_text("".join(lines), encoding="ascii")
