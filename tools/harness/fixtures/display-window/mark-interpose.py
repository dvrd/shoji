# ld moves __interpose into __DATA_CONST and clears S_INTERPOSER. Put the type back
# before codesign. dyld skips the tuples otherwise.

import struct
import sys

LC_SEGMENT_64 = 0x19
MH_MAGIC_64 = 0xFEEDFACF
S_INTERPOSER = 0xD
SECTION_64 = 80


def main() -> None:
    path = sys.argv[1]
    data = bytearray(open(path, "rb").read())
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != MH_MAGIC_64:
        raise SystemExit(f"not a thin 64-bit mach-o: {magic:#x}")
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off = 32
    found = 0
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            sect = off + 72
            for _s in range(nsects):
                name = bytes(data[sect : sect + 16]).split(b"\0", 1)[0]
                if name == b"__interpose":
                    flags = struct.unpack_from("<I", data, sect + 64)[0]
                    struct.pack_into("<I", data, sect + 64, (flags & ~0xFF) | S_INTERPOSER)
                    found += 1
                sect += SECTION_64
        off += cmdsize
    if found != 1:
        raise SystemExit(f"__interpose sections patched: {found}")
    open(path, "wb").write(data)


if __name__ == "__main__":
    main()
