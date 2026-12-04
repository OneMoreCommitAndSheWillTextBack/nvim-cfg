#!/usr/bin/env python3
"""Zero-dependency WOFF1/TTF icon font remapper for cinder-icons.

Downloads (or reads a local) `.woff` / `.ttf` icon font, remaps glyphs from
`[orig_start, orig_end]` into a dedicated Plane-16 PUA slot starting at
`slot_start`, renames the font family so multiple icon packs can coexist in
`~/.local/share/fonts`, and optionally runs `fc-cache`.

Uses only the Python 3 standard library (`struct`, `zlib`, `urllib.request`) so
it works out-of-the-box on any Linux/macOS machine without `pip install`.
"""

from __future__ import annotations

import argparse
import math
import shutil
import struct
import subprocess
import sys
import urllib.request
import zlib
from pathlib import Path


def u32_checksum(data: bytes) -> int:
    padded = data + b"\x00" * ((4 - len(data) % 4) % 4)
    total = 0
    for (word,) in struct.iter_unpack(">I", padded):
        total = (total + word) & 0xFFFFFFFF
    return total


def parse_font_tables(raw: bytes) -> tuple[int, dict[bytes, bytes]]:
    if len(raw) < 12:
        raise ValueError("font data too short")
    sig = raw[:4]
    if sig == b"wOFF":
        if len(raw) < 44:
            raise ValueError("truncated WOFF header")
        _, flavor, _, num_tables = struct.unpack_from(">4sIIH", raw, 0)
        tables: dict[bytes, bytes] = {}
        offset = 44
        for _ in range(num_tables):
            tag, tbl_off, comp_len, orig_len, _ = struct.unpack_from(">4sIIII", raw, offset)
            offset += 20
            chunk = raw[tbl_off : tbl_off + comp_len]
            if comp_len < orig_len:
                data = zlib.decompress(chunk)
            else:
                data = chunk
            if len(data) != orig_len:
                raise ValueError(f"WOFF table {tag!r} length mismatch ({len(data)} != {orig_len})")
            tables[tag] = data
        return flavor, tables

    if sig == b"wOF2":
        raise ValueError("WOFF2 requires brotli/fontTools; use a .woff or .ttf source")

    flavor, num_tables = struct.unpack_from(">IH", raw, 0)
    if sig not in (b"\x00\x01\x00\x00", b"OTTO", b"true"):
        raise ValueError(f"unsupported font signature: {sig!r}")
    tables = {}
    offset = 12
    for _ in range(num_tables):
        tag, _, tbl_off, length = struct.unpack_from(">4sIII", raw, offset)
        offset += 16
        tables[tag] = raw[tbl_off : tbl_off + length]
    return flavor, tables


def parse_cmap_format4(sub: bytes) -> dict[int, int]:
    _, length, _, seg_count_x2 = struct.unpack_from(">HHHH", sub, 0)
    sub = sub[:length]
    seg_count = seg_count_x2 // 2
    pos = 14
    end_codes = struct.unpack_from(f">{seg_count}H", sub, pos)
    pos += 2 * seg_count + 2  # skip reservedPad
    start_codes = struct.unpack_from(f">{seg_count}H", sub, pos)
    pos += 2 * seg_count
    id_deltas = struct.unpack_from(f">{seg_count}h", sub, pos)
    pos += 2 * seg_count
    id_range_pos = pos
    id_range_offsets = struct.unpack_from(f">{seg_count}H", sub, pos)

    mapping: dict[int, int] = {}
    for i in range(seg_count):
        start = start_codes[i]
        end = end_codes[i]
        if start == 0xFFFF and end == 0xFFFF:
            continue
        delta = id_deltas[i]
        rof = id_range_offsets[i]
        for cp in range(start, end + 1):
            if rof == 0:
                gid = (cp + delta) & 0xFFFF
            else:
                glyph_idx_off = id_range_pos + 2 * i + rof + 2 * (cp - start)
                if glyph_idx_off + 2 > len(sub):
                    continue
                (gid,) = struct.unpack_from(">H", sub, glyph_idx_off)
                if gid != 0:
                    gid = (gid + delta) & 0xFFFF
            if gid != 0:
                mapping[cp] = gid
    return mapping


def parse_cmap_format12(sub: bytes) -> dict[int, int]:
    _, _, _, _, num_groups = struct.unpack_from(">HHIII", sub, 0)
    mapping: dict[int, int] = {}
    pos = 16
    for _ in range(num_groups):
        start_cp, end_cp, start_gid = struct.unpack_from(">III", sub, pos)
        pos += 12
        for cp in range(start_cp, end_cp + 1):
            gid = start_gid + (cp - start_cp)
            if gid != 0:
                mapping[cp] = gid
    return mapping


def extract_cmap(cmap_bytes: bytes) -> dict[int, int]:
    _, num_records = struct.unpack_from(">HH", cmap_bytes, 0)
    best_f12: dict[int, int] | None = None
    best_f4: dict[int, int] | None = None
    pos = 4
    for _ in range(num_records):
        _, _, sub_off = struct.unpack_from(">HHI", cmap_bytes, pos)
        pos += 8
        (fmt,) = struct.unpack_from(">H", cmap_bytes, sub_off)
        if fmt == 12 and best_f12 is None:
            best_f12 = parse_cmap_format12(cmap_bytes[sub_off:])
        elif fmt == 4 and best_f4 is None:
            best_f4 = parse_cmap_format4(cmap_bytes[sub_off:])
    if best_f12:
        return best_f12
    if best_f4:
        return best_f4
    raise ValueError("no supported cmap subtable (format 4 or 12) found")


def build_cmap_format12(mapping: dict[int, int]) -> bytes:
    items = sorted((cp, gid) for cp, gid in mapping.items() if gid > 0)
    if not items:
        raise ValueError("remapped cmap is empty — check orig_start / orig_end range")

    groups: list[tuple[int, int, int]] = []
    run_start, run_gid = items[0]
    prev_cp, prev_gid = run_start, run_gid
    for cp, gid in items[1:]:
        if cp == prev_cp + 1 and gid == prev_gid + 1:
            prev_cp, prev_gid = cp, gid
        else:
            groups.append((run_start, prev_cp, run_gid))
            run_start, run_gid = cp, gid
            prev_cp, prev_gid = cp, gid
    groups.append((run_start, prev_cp, run_gid))

    sub_len = 16 + 12 * len(groups)
    sub = bytearray(struct.pack(">HHIII", 12, 0, sub_len, 0, len(groups)))
    for s_cp, e_cp, s_gid in groups:
        sub.extend(struct.pack(">III", s_cp, e_cp, s_gid))

    # Expose under both Unicode (0, 4) and Windows UCS-4 (3, 10) for universal support.
    sub_offset = 4 + 2 * 8
    header = struct.pack(
        ">HH HHI HHI",
        0,
        2,
        0,
        4,
        sub_offset,
        3,
        10,
        sub_offset,
    )
    return header + bytes(sub)


def build_name_table(family: str) -> bytes:
    ps_name = "".join(ch for ch in family if ch.isalnum() or ch == "-")
    entries = [
        (1, family),
        (2, "Regular"),
        (3, f"{ps_name}-Regular"),
        (4, family),
        (5, "Version 1.0"),
        (6, f"{ps_name}-Regular"),
        (16, family),
    ]
    records: list[tuple[int, int, int, int, bytes]] = []
    for name_id, text in entries:
        records.append((1, 0, 0, name_id, text.encode("ascii", errors="replace")))
        records.append((3, 1, 0x0409, name_id, text.encode("utf-16-be")))
        records.append((3, 10, 0x0409, name_id, text.encode("utf-16-be")))

    records.sort(key=lambda r: (r[0], r[1], r[2], r[3]))
    string_offset = 6 + 12 * len(records)
    pool = bytearray()
    dir_bytes = bytearray()
    for plat, enc, lang, nid, encoded in records:
        dir_bytes.extend(struct.pack(">HHHHHH", plat, enc, lang, nid, len(encoded), len(pool)))
        pool.extend(encoded)

    return struct.pack(">HHH", 0, len(records), string_offset) + bytes(dir_bytes) + bytes(pool)


def patch_os2_ranges(os2: bytes) -> bytes:
    # Ensure OS/2 version >= 1 ulUnicodeRange bit 57 ("Non-Plane 0") is set so
    # DirectWrite / Windows Terminal / strict harfbuzz shapers scan Plane 16.
    if len(os2) < 58:
        return os2
    buf = bytearray(os2)
    (ur2,) = struct.unpack_from(">I", buf, 46)
    ur2 |= 1 << (57 - 32)
    struct.pack_into(">I", buf, 46, ur2)
    if len(buf) >= 68:
        struct.pack_into(">HH", buf, 64, 0xFFFF, 0xFFFF)
    return bytes(buf)


def assemble_sfnt(flavor: int, tables: dict[bytes, bytes]) -> bytes:
    if b"head" in tables and len(tables[b"head"]) >= 12:
        head = bytearray(tables[b"head"])
        struct.pack_into(">I", head, 8, 0)
        tables = dict(tables)
        tables[b"head"] = bytes(head)

    num_tables = len(tables)
    max_pow2 = 1 << int(math.log2(num_tables)) if num_tables > 0 else 1
    search_range = max_pow2 * 16
    entry_selector = int(math.log2(max_pow2)) if max_pow2 > 0 else 0
    range_shift = num_tables * 16 - search_range

    tags = sorted(tables.keys())
    body_offset = 12 + 16 * num_tables
    directory = bytearray()
    body = bytearray()
    head_offset: int | None = None

    for tag in tags:
        data = tables[tag]
        cur_offset = body_offset + len(body)
        if tag == b"head":
            head_offset = cur_offset
        chk = u32_checksum(data)
        directory.extend(struct.pack(">4sIII", tag, chk, cur_offset, len(data)))
        body.extend(data)
        pad = (4 - len(data) % 4) % 4
        if pad:
            body.extend(b"\x00" * pad)

    sfnt = bytearray(struct.pack(">IHHHH", flavor, num_tables, search_range, entry_selector, range_shift))
    sfnt.extend(directory)
    sfnt.extend(body)

    if head_offset is not None and head_offset + 12 <= len(sfnt):
        adj = (0xB1B0AFBA - u32_checksum(bytes(sfnt))) & 0xFFFFFFFF
        struct.pack_into(">I", sfnt, head_offset + 8, adj)

    return bytes(sfnt)


def fetch_bytes(sources: list[str], timeout: float = 20.0) -> bytes:
    last_err: Exception | None = None
    for src in sources:
        path = Path(src)
        if path.is_file():
            return path.read_bytes()
        try:
            req = urllib.request.Request(src, headers={"User-Agent": "cinder-icons/1.0"})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except Exception as exc:  # noqa: BLE001
            last_err = exc
    raise RuntimeError(f"failed to fetch font from {sources}: {last_err}")


def remap_font_bytes(
    raw: bytes,
    family: str,
    orig_start: int,
    orig_end: int,
    slot_start: int,
) -> tuple[bytes, int, int, int]:
    flavor, tables = parse_font_tables(raw)
    if b"cmap" not in tables:
        raise ValueError("font has no cmap table")

    cmap = extract_cmap(tables[b"cmap"])
    remapped: dict[int, int] = {}
    for cp, gid in cmap.items():
        if orig_start <= cp <= orig_end:
            remapped[slot_start + (cp - orig_start)] = gid

    tables[b"cmap"] = build_cmap_format12(remapped)
    tables[b"name"] = build_name_table(family)
    if b"OS/2" in tables:
        tables[b"OS/2"] = patch_os2_ranges(tables[b"OS/2"])

    out = assemble_sfnt(flavor, tables)
    return out, min(remapped), max(remapped), len(remapped)


def parse_hex_int(val: str) -> int:
    return int(val, 0)


def main() -> None:
    parser = argparse.ArgumentParser(description="Build a remapped PUA TTF font for cinder-icons.")
    parser.add_argument("--source", action="append", required=True, help="URL or local file path (repeatable fallback)")
    parser.add_argument("--family", required=True, help='Target font family name, e.g. "Cinder Icons Seti"')
    parser.add_argument("--orig-start", type=parse_hex_int, required=True, help="Original start codepoint, e.g. 0xE000")
    parser.add_argument("--orig-end", type=parse_hex_int, required=True, help="Original end codepoint, e.g. 0xE1FF")
    parser.add_argument("--slot-start", type=parse_hex_int, required=True, help="Target PUA start codepoint, e.g. 0x100000")
    parser.add_argument("--out", type=Path, required=True, help="Output .ttf file path")
    parser.add_argument("--no-fc-cache", action="store_true", help="Skip running fc-cache")
    args = parser.parse_args()

    raw = fetch_bytes(args.source)
    ttf_bytes, first_cp, last_cp, count = remap_font_bytes(
        raw=raw,
        family=args.family,
        orig_start=args.orig_start,
        orig_end=args.orig_end,
        slot_start=args.slot_start,
    )

    args.out.parent.mkdir(parents=True, exist_ok=True)
    tmp = args.out.with_suffix(".ttf.tmp")
    tmp.write_bytes(ttf_bytes)
    tmp.replace(args.out)

    if not args.no_fc_cache and shutil.which("fc-cache"):
        subprocess.run(["fc-cache", "-f", str(args.out.parent)], check=False)

    print(
        f"ok\t{args.out}\tU+{first_cp:04X}-U+{last_cp:04X}\t{count} glyphs\tfamily={args.family}"
    )


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # noqa: BLE001
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
