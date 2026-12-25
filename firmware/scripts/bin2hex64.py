#!/usr/bin/env python3
"""Binary image -> $readmemh file with one 64-bit word per line.

The SRAM model (sram_behavioral.sv) holds 64-bit words; byte 0 of the image
is bits [7:0] of word 0 (little-endian, as the CPU sees it).
Usage: bin2hex64.py firmware.bin firmware.hex [max_bytes]
"""
import sys

data = open(sys.argv[1], "rb").read()
if len(sys.argv) > 3 and len(data) > int(sys.argv[3], 0):
    sys.exit(f"bin2hex64: image is {len(data)} bytes, Exec SRAM has {int(sys.argv[3], 0)}")
data += bytes(-len(data) % 8)
with open(sys.argv[2], "w") as f:
    for i in range(0, len(data), 8):
        f.write(int.from_bytes(data[i:i + 8], "little").to_bytes(8, "big").hex() + "\n")
