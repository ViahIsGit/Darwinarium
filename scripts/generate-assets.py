#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generates original DKLabs Darwinarium ('Nebula') Assets.xcassets:
- 1024x1024 AppIcon PNG (OLED black backdrop, electric violet #8B5CF6 orbital rings & nebula core)
- AccentColor (#8B5CF6)
- LaunchBackground (#000000 OLED black)
100% original artwork compliant with tiann/iDroid TRADEMARKS.md.
"""

import json
import math
import struct
import zlib
from pathlib import Path


def write_png(path: Path, width: int, height: int, rgba: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(rgba[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def render_nebula_icon(size: int = 1024) -> bytes:
    cx = cy = size / 2.0
    buf = bytearray(size * size * 4)
    # Render pure geometric Nebula emblem: deep obsidian backdrop + #8B5CF6 glow + dual orbital rings + core diamond
    for y in range(size):
        dy = (y - cy) / (size * 0.5)
        for x in range(size):
            dx = (x - cx) / (size * 0.5)
            r = math.hypot(dx, dy)

            # Deep OLED black with radial violet nebula halo (#8B5CF6 -> 139, 92, 246)
            glow = math.exp(-r * r * 3.4) * 0.65
            red = 139.0 * glow
            green = 92.0 * glow
            blue = 246.0 * glow

            # Outer orbital ring (r ~ 0.62)
            ring1 = math.exp(-((r - 0.62) ** 2) / 0.00055)
            red += 155.0 * ring1
            green += 112.0 * ring1
            blue += 255.0 * ring1

            # Tilted elliptical orbit (35 degrees)
            ex = dx * 0.819 - dy * 0.574
            ey = (dx * 0.574 + dy * 0.819) * 2.2
            er = math.hypot(ex, ey)
            ring2 = math.exp(-((er - 0.64) ** 2) / 0.0009)
            red += 180.0 * ring2
            green += 145.0 * ring2
            blue += 255.0 * ring2

            # Central glowing Nebula star core (4-point diamond)
            diamond = abs(dx) + abs(dy)
            if diamond < 0.24:
                core = max(0.0, 1.0 - diamond / 0.24)
                red += 245.0 * core
                green += 235.0 * core
                blue += 255.0 * core

            idx = (y * size + x) * 4
            buf[idx] = min(255, int(red))
            buf[idx + 1] = min(255, int(green))
            buf[idx + 2] = min(255, int(blue))
            buf[idx + 3] = 255
    return bytes(buf)


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    assets = root / "DarwinariumApp/Assets.xcassets"
    iconset = assets / "AppIcon.appiconset"
    accent = assets / "AccentColor.colorset"
    launch = assets / "LaunchBackground.colorset"
    for d in (iconset, accent, launch):
        d.mkdir(parents=True, exist_ok=True)

    (assets / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    write_png(iconset / "AppIcon-1024.png", 1024, 1024, render_nebula_icon(1024))
    (iconset / "Contents.json").write_text(
        json.dumps(
            {
                "images": [
                    {"filename": "AppIcon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n"
    )

    (accent / "Contents.json").write_text(
        json.dumps(
            {
                "colors": [
                    {
                        "color": {
                            "color-space": "srgb",
                            "components": {"alpha": "1.000", "blue": "0.965", "green": "0.361", "red": "0.545"},
                        },
                        "idiom": "universal",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n"
    )

    (launch / "Contents.json").write_text(
        json.dumps(
            {
                "colors": [
                    {
                        "color": {
                            "color-space": "srgb",
                            "components": {"alpha": "1.000", "blue": "0.000", "green": "0.000", "red": "0.000"},
                        },
                        "idiom": "universal",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n"
    )
    print(f"[darwinarium] Generated original Nebula Assets.xcassets at {assets}")


if __name__ == "__main__":
    main()
