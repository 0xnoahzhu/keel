#!/usr/bin/env python3
"""Writes a Finder .DS_Store file for Keel's installer disk image without Finder or AppleScript.

Standard library only. Writes a minimal Apple Buddy Allocator ("Bud1") container holding one
"DSDB" B-tree leaf node with the seven layout records Finder reads when opening the volume (the same set as dmgbuild writes, and the
old window record beside it):
  - "." / bwsp : binary plist of window bounds (560x340) with toolbar, sidebar, path bar,
                 status bar, and tab bar hidden
  - "." / fwi0 : 16-byte Finder window rect and icon-view style ("icnv")
  - "." / icvp : binary plist of icon view options (128 pt icons, arrangeBy "none",
                 backgroundType 0 so Finder uses the system light/dark background)
  - "." / icvl : type ("icnv"), the volume opens as icons. Without it Finder leaves `icvp` aside and draws its own small icons.
  - "." / vSrn : long (1), view settings version
  - "Applications" / Iloc : 16-byte icon position on the right (400, 148)
  - "Keel.app"     / Iloc : 16-byte icon position on the left  (160, 148)

Usage: python3 scripts/make-ds-store.py <path/to/.DS_Store>
"""
from __future__ import annotations

import argparse
import plistlib
import struct
import sys
from typing import List, Tuple

# Window geometry in points: 560x340 window, 128 pt icons centered symmetrically side by side.
WINDOW_X = 200
WINDOW_Y = 220
WINDOW_TOP = 120
WINDOW_WIDTH = 560
WINDOW_HEIGHT = 340
ICON_SIZE = 128.0
TEXT_SIZE = 13.0
GRID_SPACING = 100.0
KEEL_POSITION = (160, 148)
APPLICATIONS_POSITION = (400, 148)

# Buddy allocator layout inside an 8192-byte (2^13) file payload (offset +4 for the alignment word):
#   0x0000..0x0020 (32 B)   : Bud1 header
#   0x0020..0x0040 (32 B)   : Block 1 (DSDB B-tree superblock, 2^5)
#   0x0040..0x0800          : Free buddy blocks (2^6, 2^7, 2^8, 2^9, 2^10)
#   0x0800..0x1000 (2048 B) : Block 0 (Buddy allocator root, 2^11)
#   0x1000..0x2000 (4096 B) : Block 2 (DSDB B-tree root/leaf node, 2^12)
#   0x2000..2^31            : Free buddy blocks (2^13 .. 2^30)
DSDB_OFFSET = 0x0020
DSDB_EXP = 5
ROOT_OFFSET = 0x0800
ROOT_EXP = 11
NODE_OFFSET = 0x1000
NODE_EXP = 12
PAGE_SIZE = 1 << NODE_EXP
TOTAL_BUDDY_SIZE = 1 << 13


def encode_record(filename: str, structure_id: bytes, data_type: bytes, value: bytes) -> bytes:
    """Encodes one DS_Store B-tree record."""
    if len(structure_id) != 4 or len(data_type) != 4:
        raise ValueError("structure_id and data_type must be 4-byte ASCII codes")
    utf16 = filename.encode("utf-16-be")
    char_count = len(utf16) // 2
    header = struct.pack(">I", char_count) + utf16 + structure_id + data_type
    if data_type == b"blob":
        return header + struct.pack(">I", len(value)) + value
    if data_type in (b"long", b"shor", b"type"):
        if len(value) != 4:
            raise ValueError(f"{data_type!r} value must be 4 bytes")
        return header + value
    if data_type == b"bool":
        if len(value) != 1:
            raise ValueError("bool value must be 1 byte")
        return header + value
    raise ValueError(f"Unsupported DS_Store data type: {data_type!r}")


def pack_iloc(x: int, y: int) -> bytes:
    """Encodes Finder's 16-byte icon location blob."""
    return struct.pack(">II6s2s", x, y, b"\xff" * 6, b"\x00\x00")


def pack_fwi0(top: int, left: int, bottom: int, right: int, view: bytes = b"icnv", flags: int = 0) -> bytes:
    """Encodes Finder's 16-byte window rectangle and view blob."""
    return struct.pack(">HHHH4sHH", top, left, bottom, right, view, flags, 0)


def build_records() -> List[Tuple[str, bytes, bytes, bytes]]:
    """Returns the sorted list of (filename, structure_id, data_type, raw_value) records."""
    bwsp = plistlib.dumps(
        {
            "ContainerShowSidebar": False,
            "PreviewPaneVisibility": False,
            "ShowPathbar": False,
            "ShowSidebar": False,
            "ShowStatusBar": False,
            "ShowTabView": False,
            "ShowToolbar": False,
            "SidebarWidth": 0,
            "WindowBounds": f"{{{{{WINDOW_X}, {WINDOW_Y}}}, {{{WINDOW_WIDTH}, {WINDOW_HEIGHT}}}}}",
        },
        fmt=plistlib.FMT_BINARY,
        sort_keys=True,
    )
    icvp = plistlib.dumps(
        {
            "arrangeBy": "none",
            "backgroundColorBlue": 1.0,
            "backgroundColorGreen": 1.0,
            "backgroundColorRed": 1.0,
            "backgroundType": 0,
            "gridOffsetX": 0.0,
            "gridOffsetY": 0.0,
            "gridSpacing": GRID_SPACING,
            "iconSize": ICON_SIZE,
            "labelOnBottom": True,
            "scrollPositionX": 0.0,
            "scrollPositionY": 0.0,
            "showIconPreview": True,
            "showItemInfo": False,
            "textSize": TEXT_SIZE,
            "viewOptionsVersion": 1,
        },
        fmt=plistlib.FMT_BINARY,
        sort_keys=True,
    )
    records = [
        (".", b"bwsp", b"blob", bwsp),
        (".", b"fwi0", b"blob", pack_fwi0(WINDOW_TOP, WINDOW_X, WINDOW_TOP + WINDOW_HEIGHT, WINDOW_X + WINDOW_WIDTH)),
        (".", b"icvl", b"type", b"icnv"),
        (".", b"icvp", b"blob", icvp),
        (".", b"vSrn", b"long", struct.pack(">I", 1)),
        ("Applications", b"Iloc", b"blob", pack_iloc(*APPLICATIONS_POSITION)),
        ("Keel.app", b"Iloc", b"blob", pack_iloc(*KEEL_POSITION)),
    ]
    records.sort(key=lambda item: (item[0].lower(), item[1]))
    return records


def build_ds_store() -> bytes:
    """Builds the complete .DS_Store file bytes."""
    records = build_records()

    # Block 2: single leaf B-tree node (P = 0 means leaf).
    encoded_records = b"".join(encode_record(*rec) for rec in records)
    node_payload = struct.pack(">II", 0, len(records)) + encoded_records
    if len(node_payload) > PAGE_SIZE:
        raise ValueError(f"B-tree leaf node exceeds {PAGE_SIZE} bytes ({len(node_payload)})")

    # Block 1: DSDB superblock (root block 2, 0 internal levels, len(records), 1 node, 4096 page size).
    dsdb_payload = struct.pack(">IIIII", 2, 0, len(records), 1, PAGE_SIZE)

    # Block 0: Buddy allocator root block.
    offsets = [
        ROOT_OFFSET | ROOT_EXP,  # Block 0: allocator root
        DSDB_OFFSET | DSDB_EXP,  # Block 1: DSDB superblock
        NODE_OFFSET | NODE_EXP,  # Block 2: B-tree root/leaf node
    ]
    padded_count = ((len(offsets) + 255) // 256) * 256
    offsets_padded = offsets + [0] * (padded_count - len(offsets))

    toc = struct.pack(">IB4sI", 1, 4, b"DSDB", 1)

    free_chunks: List[bytes] = []
    for exp in range(32):
        if 6 <= exp <= 10 or 13 <= exp <= 30:
            free_chunks.append(struct.pack(">II", 1, 1 << exp))
        else:
            free_chunks.append(struct.pack(">I", 0))

    root_payload = (
        struct.pack(">II", len(offsets), 0)
        + struct.pack(f">{len(offsets_padded)}I", *offsets_padded)
        + toc
        + b"".join(free_chunks)
    )
    if len(root_payload) > (1 << ROOT_EXP):
        raise ValueError(f"Allocator root exceeds {1 << ROOT_EXP} bytes ({len(root_payload)})")

    # Assemble file: 4-byte alignment word + 8192-byte buddy space.
    buf = bytearray(4 + TOTAL_BUDDY_SIZE)
    struct.pack_into(">I", buf, 0, 1)

    # Bud1 header at buddy offset 0 (file offset 4).
    header = struct.pack(">4sIII16s", b"Bud1", ROOT_OFFSET, len(root_payload), ROOT_OFFSET, b"\x00" * 16)
    buf[4 : 4 + len(header)] = header

    # Place allocated blocks at file_offset = 4 + buddy_offset.
    buf[4 + DSDB_OFFSET : 4 + DSDB_OFFSET + len(dsdb_payload)] = dsdb_payload
    buf[4 + ROOT_OFFSET : 4 + ROOT_OFFSET + len(root_payload)] = root_payload
    buf[4 + NODE_OFFSET : 4 + NODE_OFFSET + len(node_payload)] = node_payload
    return bytes(buf)


def main(argv: List[str]) -> int:
    parser = argparse.ArgumentParser(description="Write Keel's installer disk image .DS_Store file.")
    parser.add_argument("output", help="Path to write .DS_Store")
    args = parser.parse_args(argv)
    data = build_ds_store()
    with open(args.output, "wb") as handle:
        handle.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
