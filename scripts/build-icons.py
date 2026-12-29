#!/usr/bin/env python3
"""Makes the pictures of Keel's icon from the pair the owner chose (design/icon/, "Refinement 1").

Reads:
  - design/icon/icon-{light,dark}-source.png (1024x1024, the tile as it was drawn, on a grey ground)
  - design/icon/icon-{light,dark}-512.png    (512x512, the tile cut out along its own round corners)

Writes into --document-dir:
  - AppIcon.icon, a document of Icon Composer. scripts/make-app.sh compiles it with actool into Assets.car: the icon that the notices of
    macOS and the Finder always draw, and the Dock while Keel is closed. It is the white one in light and in dark alike (the owner,
    2026-12-24); only the tinted look, which macOS colours itself, takes the black one. Each is one finished picture without glass,
    shadow or highlight of the system; only the outline and the hairline at its edge are those of macOS.

Writes into --output-dir (Contents/Resources):
  - AppIcon.icns (light, also the fallback of the bundle and the icon of .keel files) and AppIconDark.icns: what the running app hands to
    the Dock (LiveDockIcon), where the black one still goes with the dark look. They are drawn by Icon Composer in the same form, with the margin and the shadow of a macOS icon, so that the
    icon neither moves nor changes its size when Keel opens or quits.
  - icon-light-512.png and icon-dark-512.png for the About window.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from typing import Dict, List, Tuple

from PIL import Image, ImageCms, ImageFilter

CANVAS = 1024
LOOKS = ("light", "dark")
SRGB = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB"))

# The part of the sources that the cut-outs show: the tile without its rim. The same square in both.
TILE_BOX = (176, 176, 848, 848)

# An icon of macOS on its canvas of 1024: a tile of 824 with a margin of 100 and this shadow, measured on what macOS draws.
MARGIN = 100
SHADOW_DROP = 8
SHADOW_BLUR = 14.5
SHADOW_OPACITY = 0.25

# Apple's ICNS types from 16 pt to 512 pt at @1x and @2x. The two smallest at @1x are ARGB: as PNG (icp4, icp5) macOS draws them as
# coloured noise when they belong to an app or a volume, which only a screen of the plain resolution shows.
ICNS_SLOTS: List[Tuple[bytes, int]] = [
    (b"ic04", 16),
    (b"ic11", 32),
    (b"ic05", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
]


def open_checked(path: str, size: int) -> Image.Image:
    if not os.path.isfile(path):
        raise FileNotFoundError(f"Missing icon source: {path}")
    image = Image.open(path).convert("RGBA")
    if image.size != (size, size):
        raise ValueError(f"Expected {size}x{size} in {path}, got {image.size}")
    return image


def full_square(source: Image.Image, cutout: Image.Image) -> Image.Image:
    """The tile as a square without corners: macOS cuts its own outline. The colours at the round corners run on into the corners."""
    size = (CANVAS, CANVAS)
    tile = source.resize(size, Image.Resampling.LANCZOS, box=TILE_BOX)
    inside = cutout.getchannel("A").resize(size, Image.Resampling.LANCZOS).point(lambda a: 255 if a > 250 else 0)
    tile.putalpha(inside)
    result = tile.copy()
    step = CANVAS // 2
    while step >= 1:
        small = tile.resize((step, step), Image.Resampling.BOX)
        small.putalpha(small.getchannel("A").point(lambda a: 255 if a > 0 else 0))
        result = Image.alpha_composite(small.resize(size, Image.Resampling.BICUBIC), result)
        step //= 2
    return result.convert("RGB")


def write_document(squares: Dict[str, Image.Image], document: str, in_dark: str) -> None:
    """The form of Icon Composer 27.3. With an "image-name" beside the specializations it would show the light picture everywhere, the
    tinted look included. `in_dark` names the picture of the dark appearance; left out, macOS would make one of its own."""
    if os.path.isdir(document):
        shutil.rmtree(document)
    os.makedirs(os.path.join(document, "Assets"))
    for look, picture in squares.items():
        picture.save(os.path.join(document, "Assets", f"{look}.png"))
    manifest = {
        "fill": "none",
        "groups": [
            {
                "layers": [
                    {
                        "glass": False,
                        "image-name-specializations": [
                            {"value": "light.png"},
                            {"appearance": "dark", "value": f"{in_dark}.png"},
                            {"appearance": "tinted", "value": "dark.png"},
                        ],
                        "name": "Keel",
                    }
                ],
                "name": "Keel",
                "shadow": {"kind": "none", "opacity": 0},
                "specular": False,
                "translucency": {"enabled": False, "value": 0},
            }
        ],
        "supported-platforms": {"squares": ["macOS"]},
    }
    with open(os.path.join(document, "icon.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")


def icon_composer_tool() -> str:
    developer = subprocess.run(["/usr/bin/xcode-select", "-p"], check=True, capture_output=True, text=True).stdout.strip()
    tool = os.path.join(os.path.dirname(developer), "Applications", "Icon Composer.app", "Contents", "Executables", "ictool")
    if not os.access(tool, os.X_OK):
        raise FileNotFoundError(f"Icon Composer belongs to Xcode and is not there: {tool}")
    return tool


def draw_document(document: str, look: str) -> Image.Image:
    size = str(CANVAS - 2 * MARGIN)
    with tempfile.TemporaryDirectory(prefix="keel-icon") as folder:
        out = os.path.join(folder, f"{look}.png")
        drawn = subprocess.run(
            [icon_composer_tool(), document, "--export-image", "--output-file", out, "--platform", "macOS",
             "--rendition", "Dark" if look == "dark" else "Default", "--width", size, "--height", size, "--scale", "1"],
            capture_output=True, text=True,
        )
        if drawn.returncode != 0 or not os.path.isfile(out):
            raise RuntimeError(f"Icon Composer did not draw the {look} icon: {drawn.stdout}{drawn.stderr}")
        return in_srgb(Image.open(out))


def in_srgb(image: Image.Image) -> Image.Image:
    """Icon Composer writes one look in Display P3 and the other in sRGB; without its profile the first would be paler than it is."""
    profile = image.info.get("icc_profile")
    rgba = image.convert("RGBA")
    if not profile:
        return rgba
    colours = ImageCms.profileToProfile(rgba.convert("RGB"), ImageCms.ImageCmsProfile(io.BytesIO(profile)), SRGB)
    colours.putalpha(rgba.getchannel("A"))
    return colours


def on_canvas(tile: Image.Image) -> Image.Image:
    shape = Image.new("L", (CANVAS, CANVAS), 0)
    shape.paste(tile.getchannel("A"), (MARGIN, MARGIN + SHADOW_DROP))
    icon = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    icon.putalpha(shape.filter(ImageFilter.GaussianBlur(SHADOW_BLUR)).point(lambda a: round(a * SHADOW_OPACITY)))
    icon.alpha_composite(tile, (MARGIN, MARGIN))
    return icon


def packed_channel(values: bytes) -> bytes:
    """The run lengths of ICNS: a byte below 0x80 is followed by that many and one more as they are, one from 0x80 on by a single byte
    that stands three times and as often again as the byte is above 0x80."""
    out, plain, at = bytearray(), bytearray(), 0

    def put_plain() -> None:
        for start in range(0, len(plain), 128):
            part = plain[start:start + 128]
            out.append(len(part) - 1)
            out.extend(part)
        plain.clear()

    while at < len(values):
        run = 1
        while run < 130 and at + run < len(values) and values[at + run] == values[at]:
            run += 1
        if run >= 3:
            put_plain()
            out.extend((0x80 + run - 3, values[at]))
        else:
            plain.extend(values[at:at + run])
        at += run
    put_plain()
    return bytes(out)


def argb(picture: Image.Image) -> bytes:
    red, green, blue, alpha = picture.convert("RGBA").split()
    return b"ARGB" + b"".join(packed_channel(channel.tobytes()) for channel in (alpha, red, green, blue))


def pack_icns(icon: Image.Image) -> bytes:
    png_cache: Dict[int, bytes] = {}
    toc_entries: List[bytes] = []
    body_chunks: List[bytes] = []

    for ostype, px in ICNS_SLOTS:
        resized = icon if icon.size == (px, px) else icon.resize((px, px), Image.Resampling.LANCZOS)
        if px not in png_cache:
            buf = io.BytesIO()
            resized.save(buf, format="PNG", optimize=False, icc_profile=SRGB.tobytes())
            png_cache[px] = buf.getvalue()
        payload = argb(resized) if ostype in (b"ic04", b"ic05") else png_cache[px]
        head = struct.pack(">4sI", ostype, 8 + len(payload))
        toc_entries.append(head)
        body_chunks.append(head + payload)

    toc_payload = b"".join(toc_entries)
    toc_chunk = struct.pack(">4sI", b"TOC ", 8 + len(toc_payload)) + toc_payload
    all_chunks = toc_chunk + b"".join(body_chunks)
    return struct.pack(">4sI", b"icns", 8 + len(all_chunks)) + all_chunks


def main(argv: List[str]) -> int:
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    parser = argparse.ArgumentParser(description="Makes the pictures of Keel's icon.")
    parser.add_argument("--source-dir", default=os.path.join(repo_root, "design", "icon"), help="The folder with the chosen pair.")
    parser.add_argument("--output-dir", required=True, help="Contents/Resources of the app.")
    parser.add_argument("--document-dir", required=True, help="Where AppIcon.icon goes; it is compiled, not shipped.")
    args = parser.parse_args(argv)

    os.makedirs(args.output_dir, exist_ok=True)
    document = os.path.join(os.path.abspath(args.document_dir), "AppIcon.icon")
    squares = {}
    for look in LOOKS:
        source = open_checked(os.path.join(args.source_dir, f"icon-{look}-source.png"), 1024)
        squares[look] = full_square(source, open_checked(os.path.join(args.source_dir, f"icon-{look}-512.png"), 512))
    write_document(squares, document, in_dark="light")

    with tempfile.TemporaryDirectory(prefix="keel-icon") as folder:
        pair = os.path.join(folder, "Pair.icon")
        write_document(squares, pair, in_dark="dark")
        for look, name in (("light", "AppIcon.icns"), ("dark", "AppIconDark.icns")):
            with open(os.path.join(args.output_dir, name), "wb") as f:
                f.write(pack_icns(on_canvas(draw_document(pair, look))))
            shutil.copyfile(
                os.path.join(args.source_dir, f"icon-{look}-512.png"), os.path.join(args.output_dir, f"icon-{look}-512.png")
            )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
