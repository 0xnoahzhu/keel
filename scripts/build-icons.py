#!/usr/bin/env python3
"""Assembles Keel's macOS 27 layered icon bundle and multi-size .icns assets from design/icon/.

Reads:
  - design/icon/icon-layers.svg       (1024x1024 flat construction layers, zero blur/shadows/SF Symbols)
  - design/icon/icon-dark-512.png     (512x512 dark RGBA cut-out)
  - design/icon/icon-light-512.png    (512x512 light RGBA cut-out)
  - design/icon/icon-dark-source.png  (1024x1024 dark master drawing)
  - design/icon/icon-light-source.png (1024x1024 light master drawing)

Writes into --output-dir (typically build/Keel.app/Contents/Resources):
  - AppIcon.icns, AppIconDark.icns, AppIconLight.icns (all 10 standard 16..1024 px ICNS slots + TOC)
  - AppIcon.icon/icon.json + AppIcon.icon/Assets/{01-tile,02-grey-candles,03-blue-candle}.png
    (square 1024x1024 flat layers + 6 Liquid Glass appearances per LIQUID-GLASS-RULES.md §12, §19)
  - icon-dark-512.png, icon-light-512.png, icon-layers.svg (direct bundle resources for About Keel)
"""
from __future__ import annotations

import argparse
import io
import json
import os
import shutil
import struct
import sys
import xml.etree.ElementTree as ET
from typing import Dict, List, Tuple

from PIL import Image, ImageDraw

CANVAS_SIZE = 1024
SUPERSAMPLE = 4

# Standard Apple ICNS chunk types covering 16pt..512pt at @1x and @2x (up to 1024x1024).
ICNS_SLOTS: List[Tuple[bytes, int]] = [
    (b"icp4", 16),
    (b"ic11", 32),
    (b"icp5", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
]

FORBIDDEN_SVG_TAGS = {"filter", "fegaussianblur", "fedropshadow", "image"}


def parse_hex_rgba(hex_color: str, alpha: int = 255) -> Tuple[int, int, int, int]:
    cleaned = hex_color.strip().lstrip("#")
    if len(cleaned) != 6:
        raise ValueError(f"Expected 6-digit hex color, got {hex_color!r}")
    r = int(cleaned[0:2], 16)
    g = int(cleaned[2:4], 16)
    b = int(cleaned[4:6], 16)
    return (r, g, b, alpha)


def local_tag(elem: ET.Element) -> str:
    return elem.tag.split("}")[-1].lower()


def parse_icon_layers_svg(svg_path: str) -> List[Dict[str, object]]:
    tree = ET.parse(svg_path)
    root = tree.getroot()
    if local_tag(root) != "svg":
        raise ValueError(f"{svg_path} root element is not <svg>")

    width = int(float(root.attrib.get("width", str(CANVAS_SIZE))))
    height = int(float(root.attrib.get("height", str(CANVAS_SIZE))))
    if (width, height) != (CANVAS_SIZE, CANVAS_SIZE):
        raise ValueError(f"Expected {CANVAS_SIZE}x{CANVAS_SIZE} SVG canvas, got {width}x{height}")

    raw_text = open(svg_path, "r", encoding="utf-8").read().lower()
    if "sf symbol" in raw_text or "sfsymbol" in raw_text:
        raise ValueError("SF Symbols may not appear in the app icon (LIQUID-GLASS-RULES.md §12)")

    for elem in root.iter():
        tag = local_tag(elem)
        if tag in FORBIDDEN_SVG_TAGS:
            raise ValueError(
                f"Forbidden baked-in effect tag <{tag}> in {svg_path} (LIQUID-GLASS-RULES.md §12)"
            )

    layers: List[Dict[str, object]] = []
    for child in root:
        if local_tag(child) != "g":
            continue
        layer_id = child.attrib.get("id", "").strip()
        if not layer_id:
            continue
        group_fill = child.attrib.get("fill")
        rects: List[Dict[str, object]] = []
        for desc in child.iter():
            if local_tag(desc) != "rect":
                continue
            fill = desc.attrib.get("fill", group_fill)
            if not fill:
                raise ValueError(f"Missing fill color on rect {desc.attrib.get('id')!r} in layer {layer_id!r}")
            rects.append(
                {
                    "id": desc.attrib.get("id", ""),
                    "x": float(desc.attrib["x"]),
                    "y": float(desc.attrib["y"]),
                    "width": float(desc.attrib["width"]),
                    "height": float(desc.attrib["height"]),
                    "rx": float(desc.attrib.get("rx", "0")),
                    "fill": fill,
                }
            )
        if not rects:
            raise ValueError(f"Layer {layer_id!r} in {svg_path} contains no <rect> shapes")

        layers.append(
            {
                "id": layer_id,
                "fill": group_fill or rects[0]["fill"],
                "fill_top": child.attrib.get("data-fill-top"),
                "fill_bottom": child.attrib.get("data-fill-bottom"),
                "rim": child.attrib.get("data-rim"),
                "rects": rects,
            }
        )

    expected_ids = ["tile", "grey-candles", "blue-candle"]
    actual_ids = [str(layer["id"]) for layer in layers]
    if actual_ids != expected_ids:
        raise ValueError(f"Expected SVG layers {expected_ids}, found {actual_ids}")

    return layers


def rasterize_flat_layer(layer: Dict[str, object]) -> Image.Image:
    hi_size = CANVAS_SIZE * SUPERSAMPLE
    hi = Image.new("RGBA", (hi_size, hi_size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(hi)

    rects = layer["rects"]
    assert isinstance(rects, list)
    for rect in rects:
        assert isinstance(rect, dict)
        x0 = round(float(rect["x"]) * SUPERSAMPLE)
        y0 = round(float(rect["y"]) * SUPERSAMPLE)
        x1 = round((float(rect["x"]) + float(rect["width"])) * SUPERSAMPLE)
        y1 = round((float(rect["y"]) + float(rect["height"])) * SUPERSAMPLE)
        radius = round(float(rect["rx"]) * SUPERSAMPLE)
        rgba = parse_hex_rgba(str(rect["fill"]))
        draw.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=rgba)

    return hi.resize((CANVAS_SIZE, CANVAS_SIZE), Image.Resampling.LANCZOS)


def pack_icns(cutout_rgba: Image.Image) -> bytes:
    if cutout_rgba.mode != "RGBA":
        cutout_rgba = cutout_rgba.convert("RGBA")

    png_cache: Dict[int, bytes] = {}
    toc_entries: List[bytes] = []
    body_chunks: List[bytes] = []

    for ostype, px in ICNS_SLOTS:
        if px not in png_cache:
            resized = (
                cutout_rgba
                if cutout_rgba.size == (px, px)
                else cutout_rgba.resize((px, px), Image.Resampling.LANCZOS)
            )
            buf = io.BytesIO()
            resized.save(buf, format="PNG", optimize=False)
            png_cache[px] = buf.getvalue()
        png_bytes = png_cache[px]
        chunk_len = 8 + len(png_bytes)
        toc_entries.append(struct.pack(">4sI", ostype, chunk_len))
        body_chunks.append(struct.pack(">4sI", ostype, chunk_len) + png_bytes)

    toc_payload = b"".join(toc_entries)
    toc_chunk = struct.pack(">4sI", b"TOC ", 8 + len(toc_payload)) + toc_payload
    all_chunks = toc_chunk + b"".join(body_chunks)
    return struct.pack(">4sI", b"icns", 8 + len(all_chunks)) + all_chunks


def build_layered_icon_bundle(layers: List[Dict[str, object]], bundle_dir: str) -> None:
    assets_dir = os.path.join(bundle_dir, "Assets")
    os.makedirs(assets_dir, exist_ok=True)

    layer_entries: List[Dict[str, object]] = []
    for index, layer in enumerate(layers, start=1):
        layer_id = str(layer["id"])
        asset_filename = f"{index:02d}-{layer_id}.png"
        asset_path = os.path.join(assets_dir, asset_filename)
        rendered = rasterize_flat_layer(layer)
        rendered.save(asset_path, format="PNG")

        layer_entries.append(
            {
                "index": index,
                "id": layer_id,
                "image": f"Assets/{asset_filename}",
                "width": CANVAS_SIZE,
                "height": CANVAS_SIZE,
                "fill": layer["fill"],
                "fillTop": layer["fill_top"],
                "fillBottom": layer["fill_bottom"],
                "rim": layer["rim"],
                "shapeCount": len(layer["rects"]),  # type: ignore[arg-type]
            }
        )

    # All 6 macOS 27 Liquid Glass icon appearances (LIQUID-GLASS-RULES.md §19:
    # default, dark, clear light and dark, tinted light and dark).
    manifest = {
        "formatVersion": 1,
        "platform": "macOS",
        "minimumSystemVersion": "27.0",
        "canvas": {"width": CANVAS_SIZE, "height": CANVAS_SIZE},
        "layers": layer_entries,
        "appearances": {
            "default": {
                "tileFillTop": "#F7F8FA",
                "tileFillBottom": "#E7E8EC",
                "greyCandles": "#888890",
                "blueCandle": "#2E62AD",
                "glass": "regular",
            },
            "dark": {
                "tileFillTop": "#323136",
                "tileFillBottom": "#1B1B1D",
                "greyCandles": "#59595E",
                "blueCandle": "#81A6DE",
                "glass": "regular",
            },
            "clear-light": {
                "tileFillTop": "#FFFFFF",
                "tileFillBottom": "#ECEEF2",
                "greyCandles": "#7A7B82",
                "blueCandle": "#2E62AD",
                "glass": "clear",
            },
            "clear-dark": {
                "tileFillTop": "#2A2A2E",
                "tileFillBottom": "#161618",
                "greyCandles": "#6C6C72",
                "blueCandle": "#81A6DE",
                "glass": "clear",
            },
            "tinted-light": {
                "tileFillTop": "#F2F3F6",
                "tileFillBottom": "#E2E4E9",
                "greyCandles": "tint-secondary",
                "blueCandle": "tint-primary",
                "glass": "tinted",
            },
            "tinted-dark": {
                "tileFillTop": "#28282C",
                "tileFillBottom": "#18181A",
                "greyCandles": "tint-secondary",
                "blueCandle": "tint-primary",
                "glass": "tinted",
            },
        },
    }

    manifest_path = os.path.join(bundle_dir, "icon.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, sort_keys=False)
        f.write("\n")


def validate_source_images(source_dir: str) -> Tuple[Image.Image, Image.Image]:
    required_files = [
        "icon-layers.svg",
        "icon-dark-512.png",
        "icon-light-512.png",
        "icon-dark-source.png",
        "icon-light-source.png",
    ]
    for name in required_files:
        path = os.path.join(source_dir, name)
        if not os.path.isfile(path):
            raise FileNotFoundError(f"Missing required icon source: {path}")

    for master_name in ("icon-dark-source.png", "icon-light-source.png"):
        master_path = os.path.join(source_dir, master_name)
        with Image.open(master_path) as master_img:
            if master_img.size != (1024, 1024):
                raise ValueError(f"Expected 1024x1024 master icon {master_name}, got {master_img.size}")

    dark_512 = Image.open(os.path.join(source_dir, "icon-dark-512.png")).convert("RGBA")
    light_512 = Image.open(os.path.join(source_dir, "icon-light-512.png")).convert("RGBA")
    if dark_512.size != (512, 512) or light_512.size != (512, 512):
        raise ValueError(
            f"Expected 512x512 cut-outs, got dark={dark_512.size}, light={light_512.size}"
        )
    return dark_512, light_512


def main(argv: List[str]) -> int:
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    default_source_dir = os.path.join(repo_root, "design", "icon")

    parser = argparse.ArgumentParser(description="Build Keel macOS 27 icon assets.")
    parser.add_argument(
        "--source-dir",
        default=default_source_dir,
        help="Directory containing design/icon/ source assets.",
    )
    parser.add_argument(
        "--output-dir",
        required=True,
        help="Target Resources directory (e.g. build/Keel.app/Contents/Resources).",
    )
    args = parser.parse_args(argv)

    source_dir = os.path.abspath(args.source_dir)
    output_dir = os.path.abspath(args.output_dir)
    os.makedirs(output_dir, exist_ok=True)

    dark_512, light_512 = validate_source_images(source_dir)
    svg_path = os.path.join(source_dir, "icon-layers.svg")
    layers = parse_icon_layers_svg(svg_path)

    # 1. Multi-resolution .icns bundles (Primary, Dark, and Light).
    dark_icns_bytes = pack_icns(dark_512)
    light_icns_bytes = pack_icns(light_512)

    for filename, payload in (
        ("AppIcon.icns", dark_icns_bytes),
        ("AppIconDark.icns", dark_icns_bytes),
        ("AppIconLight.icns", light_icns_bytes),
    ):
        with open(os.path.join(output_dir, filename), "wb") as f:
            f.write(payload)

    # 2. Layered macOS 27 Icon Composer bundle (AppIcon.icon/).
    layered_bundle_dir = os.path.join(output_dir, "AppIcon.icon")
    if os.path.exists(layered_bundle_dir):
        shutil.rmtree(layered_bundle_dir)
    build_layered_icon_bundle(layers, layered_bundle_dir)

    # 3. Direct PNG & SVG resources used by AboutWindowController and runtime inspection.
    for direct_name in ("icon-dark-512.png", "icon-light-512.png", "icon-layers.svg"):
        shutil.copyfile(
            os.path.join(source_dir, direct_name),
            os.path.join(output_dir, direct_name),
        )

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
