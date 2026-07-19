#!/usr/bin/env python3
"""Convert a 32-bit RISC-V ELF into a $readmemh word image plus a JSON
metadata file (entry point and the symbols the testbenches care about).

Image addresses are word indices relative to --base, matching the memory
model's array indexing.
"""

import argparse
import json
import sys

from elftools.elf.elffile import ELFFile

WANTED_SYMBOLS = ("tohost", "fromhost", "begin_signature", "end_signature")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("elf")
    ap.add_argument("-o", "--out", required=True, help="output hex file")
    ap.add_argument("--meta", required=True, help="output JSON metadata file")
    ap.add_argument("--base", type=lambda v: int(v, 0), default=0x80000000)
    args = ap.parse_args()

    words = {}
    with open(args.elf, "rb") as f:
        elf = ELFFile(f)
        for seg in elf.iter_segments():
            if seg["p_type"] != "PT_LOAD" or seg["p_memsz"] == 0:
                continue
            paddr = seg["p_paddr"]
            data = bytearray(seg.data())
            data += b"\x00" * (seg["p_memsz"] - seg["p_filesz"])
            if paddr < args.base:
                sys.exit(f"segment at {paddr:#x} below base {args.base:#x}")
            # word-align the segment start
            pre = paddr & 3
            paddr -= pre
            data = b"\x00" * pre + bytes(data)
            data += b"\x00" * (-len(data) % 4)
            for i in range(0, len(data), 4):
                widx = (paddr + i - args.base) // 4
                words[widx] = int.from_bytes(data[i : i + 4], "little")

        meta = {"entry": elf.header["e_entry"]}
        symtab = elf.get_section_by_name(".symtab")
        if symtab:
            for sym in symtab.iter_symbols():
                if sym.name in WANTED_SYMBOLS:
                    meta[sym.name] = sym["st_value"]

    with open(args.out, "w") as f:
        prev = None
        for widx in sorted(words):
            if widx != prev:
                f.write(f"@{widx:x}\n")
            f.write(f"{words[widx]:08x}\n")
            prev = widx + 1

    with open(args.meta, "w") as f:
        json.dump(meta, f)


if __name__ == "__main__":
    main()
