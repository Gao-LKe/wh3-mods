"""扫描所有 PFH5 pack，找出覆写兵牌栏/单位卡相关 UI 的 mod（只读文件头与索引）。"""
import struct
import sys
from pathlib import Path

PFH5_MAGIC = b"PFH5"
BITMASK_HAS_INDEX_TIMESTAMPS = 0x40
BITMASK_HAS_EXTENDED_HEADER = 0x10
KEYWORDS = ("units_panel", "land_unit_card", "unit_card", "unit_banner")


def scan_pack(path: Path):
    try:
        with path.open("rb") as f:
            head = f.read(28)
            if len(head) < 28 or head[:4] != PFH5_MAGIC:
                return []
            flags, dep_count, dep_size, file_count, index_size, _ts = struct.unpack_from("<IIIIII", head, 4)
            pos = 28
            if flags & BITMASK_HAS_EXTENDED_HEADER:
                pos += 20
            f.seek(pos)
            buf = f.read(dep_size + index_size)
            idx = buf[dep_size:]
            p = 0
            has_ts = bool(flags & BITMASK_HAS_INDEX_TIMESTAMPS)
            hits = []
            for _ in range(file_count):
                size = struct.unpack_from("<I", idx, p)[0]
                p += 4
                if has_ts:
                    p += 4
                p += 1  # compressed flag
                nul = idx.index(b"\x00", p)
                name = idx[p:nul].decode("utf-8", "replace")
                p = nul + 1
                low = name.lower()
                if any(k in low for k in KEYWORDS):
                    hits.append(name)
            return hits
    except Exception as exc:  # noqa: BLE001
        return [f"<error: {exc}>"]


def main(root: str):
    root_path = Path(root)
    packs = list(root_path.rglob("*.pack"))
    print(f"packs: {len(packs)}")
    for p in packs:
        hits = scan_pack(p)
        if hits:
            print(f"\n### {p}")
            for h in hits[:15]:
                print("   ", h)


if __name__ == "__main__":
    main(sys.argv[1])
