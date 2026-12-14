"""临时工具：解包 Zstd 压缩的 PFH5（原版 data_script.pack）到目录。"""
import struct
import sys
from pathlib import Path

import zstandard

PFH5_MAGIC = b"PFH5"
BITMASK_HAS_INDEX_TIMESTAMPS = 0x40
BITMASK_HAS_EXTENDED_HEADER = 0x10


def main(pack_path: str, out_dir: str, keyword: str = "") -> None:
    data = Path(pack_path).read_bytes()
    if data[:4] != PFH5_MAGIC:
        raise ValueError("not PFH5")
    flags, _dep_count, dep_size, file_count, index_size, _ts = struct.unpack_from("<IIIIII", data, 4)
    pos = 28
    if flags & BITMASK_HAS_EXTENDED_HEADER:
        pos += 20
    pos += dep_size
    has_ts = bool(flags & BITMASK_HAS_INDEX_TIMESTAMPS)
    cur = pos + index_size
    kw = keyword.lower()
    out = Path(out_dir)
    n_ok = n_err = 0
    dctx = zstandard.ZstdDecompressor()
    for _ in range(file_count):
        size = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        if has_ts:
            pos += 4
        compressed = data[pos] != 0
        pos += 1
        nul = data.index(b"\x00", pos)
        rel = data[pos:nul].decode("utf-8", "replace")
        pos = nul + 1
        raw = data[cur:cur + size]
        cur += size
        if kw and kw not in rel.lower():
            continue
        try:
            if not compressed:
                blob = raw
            elif raw[4:8] == b"\x28\xb5\x2f\xfd":
                usz = struct.unpack_from("<I", raw, 0)[0]
                blob = dctx.decompress(raw[4:], max_output_size=usz)
            else:
                raise ValueError("unknown compression")
            dest = out / Path(rel.replace("\\", "/"))
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
            n_ok += 1
        except Exception as exc:  # noqa: BLE001
            n_err += 1
            if n_err <= 5:
                print(f"ERR {rel}: {exc}")
    print(f"done ok={n_ok} err={n_err}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "")
