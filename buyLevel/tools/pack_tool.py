"""轻量 PFH5 (.pack) 解包与打包工具，面向 Total War: WARHAMMER III。

用法:
    uv run python tools/pack_tool.py list <pack_path> [keyword]
    uv run python tools/pack_tool.py extract <pack_path> <out_dir> [keyword]
    uv run python tools/pack_tool.py build <src_dir> <out_pack>
"""

from __future__ import annotations

import lzma
import struct
import sys
import time
from dataclasses import dataclass
from pathlib import Path

PFH5_MAGIC = b"PFH5"
PFH_TYPE_MOD = 3
BITMASK_HAS_INDEX_TIMESTAMPS = 0x40
BITMASK_HAS_EXTENDED_HEADER = 0x10


@dataclass
class PackEntry:
    path: str
    size: int
    offset: int
    compressed: bool
    timestamp: int = 0


def parse_pfh5(pack_path: Path) -> tuple[int, list[PackEntry]]:
    """解析 PFH5 文件头和文件索引表。"""
    data = pack_path.read_bytes()
    if len(data) < 28 or data[:4] != PFH5_MAGIC:
        raise ValueError(f"不是有效的 PFH5 文件: {pack_path}")

    flags, dep_count, dep_size, file_count, index_size, _hdr_ts = struct.unpack_from("<IIIIII", data, 4)
    pos = 28

    if flags & BITMASK_HAS_EXTENDED_HEADER:
        # 跳过扩展头（20 字节保留区域）
        pos += 20

    # 跳过依赖 pack 索引
    pos += dep_size

    has_ts = bool(flags & BITMASK_HAS_INDEX_TIMESTAMPS)
    index_start = pos
    index_end = index_start + index_size
    data_offset = index_end

    entries: list[PackEntry] = []
    cur_data_offset = data_offset

    for _ in range(file_count):
        file_size = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        ts = 0
        if has_ts:
            ts = struct.unpack_from("<I", data, pos)[0]
            pos += 4
        is_compressed = data[pos] != 0
        pos += 1
        nul = data.index(b"\x00", pos)
        rel_path = data[pos:nul].decode("utf-8", errors="replace")
        pos = nul + 1

        entries.append(
            PackEntry(
                path=rel_path,
                size=file_size,
                offset=cur_data_offset,
                compressed=is_compressed,
                timestamp=ts,
            )
        )
        cur_data_offset += file_size

    if pos != index_end:
        raise ValueError(f"索引解析偏移不匹配: pos={pos}, expected={index_end}")

    return flags, entries


def read_entry_bytes(pack_bytes: bytes, entry: PackEntry) -> bytes:
    raw = pack_bytes[entry.offset : entry.offset + entry.size]
    if not entry.compressed:
        return raw

    # WH3 PFH5 压缩格式：前 4 字节为解压后大小 (uint32 LE)，后续为 LZMA1 (5 字节 props + 压缩流)
    if len(raw) < 9:
        raise ValueError(f"压缩数据过短: {entry.path}")
    uncompressed_size = struct.unpack_from("<I", raw, 0)[0]
    lzma_props = raw[4:9]
    lzma_payload = raw[9:]
    # 组装标准 .lzma 头 (5 字节 props + 8 字节 uncompressed_size LE)
    lzma_stream = lzma_props + struct.pack("<Q", uncompressed_size) + lzma_payload
    return lzma.decompress(lzma_stream, format=lzma.FORMAT_ALONE)


def cmd_list(pack_path: Path, keyword: str = "") -> None:
    _, entries = parse_pfh5(pack_path)
    kw = keyword.lower()
    matched = [e for e in entries if not kw or kw in e.path.lower()]
    print(f"Total entries: {len(entries)}, matched: {len(matched)}")
    for e in matched:
        comp_tag = " [LZMA]" if e.compressed else ""
        print(f"  {e.size:>10}  {e.path}{comp_tag}")


def cmd_extract(pack_path: Path, out_dir: Path, keyword: str = "") -> None:
    pack_bytes = pack_path.read_bytes()
    _, entries = parse_pfh5(pack_path)
    kw = keyword.lower()
    matched = [e for e in entries if not kw or kw in e.path.lower()]
    out_dir.mkdir(parents=True, exist_ok=True)
    for e in matched:
        rel = Path(e.path.replace("\\", "/"))
        target = out_dir / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        content = read_entry_bytes(pack_bytes, e)
        target.write_bytes(content)
    print(f"Extracted {len(matched)} files to {out_dir}")


def cmd_build(src_dir: Path, out_pack: Path) -> None:
    if not src_dir.is_dir():
        raise FileNotFoundError(f"源码目录不存在: {src_dir}")

    files: list[tuple[str, bytes]] = []
    for p in sorted(src_dir.rglob("*")):
        if p.is_file():
            rel = p.relative_to(src_dir).as_posix().replace("/", "\\")
            files.append((rel, p.read_bytes()))

    if not files:
        raise ValueError(f"源码目录为空: {src_dir}")

    index_buf = bytearray()
    data_buf = bytearray()
    for rel, content in files:
        index_buf += struct.pack("<I", len(content))
        index_buf += b"\x00"  # uncompressed
        index_buf += rel.encode("utf-8") + b"\x00"
        data_buf += content

    flags = PFH_TYPE_MOD  # Mod pack, no timestamps, uncompressed
    header = struct.pack(
        "<4sIIIIII",
        PFH5_MAGIC,
        flags,
        0,  # dep_count
        0,  # dep_size
        len(files),
        len(index_buf),
        int(time.time()),
    )

    out_pack.parent.mkdir(parents=True, exist_ok=True)
    out_pack.write_bytes(header + index_buf + data_buf)
    print(f"Built {out_pack} ({len(files)} files, {out_pack.stat().st_size} bytes)")


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 1

    action = sys.argv[1]
    if action == "list":
        cmd_list(Path(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else "")
    elif action == "extract":
        if len(sys.argv) < 4:
            print("用法: extract <pack_path> <out_dir> [keyword]")
            return 1
        cmd_extract(Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4] if len(sys.argv) > 4 else "")
    elif action == "build":
        if len(sys.argv) < 4:
            print("用法: build <src_dir> <out_pack>")
            return 1
        cmd_build(Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        print(f"未知命令: {action}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
