"""Encode rasterized artwork without needing third-party Python packages."""
import binascii
from pathlib import Path
import struct
import sys
import zlib


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", binascii.crc32(tag + data))


def png(raw, width, height, dpi=None):
    stride = 4 * width
    if len(raw) != stride * height:
        raise ValueError("Unexpected RGBA size")
    raw = bytearray(raw)
    for i in range(3, len(raw), 4):
        alpha = raw[i]
        if 0 < alpha < 255:
            for j in (i - 3, i - 2, i - 1):
                raw[j] = min(255, (raw[j] * 255 + alpha // 2) // alpha)
    header = struct.pack(">2I5B", width, height, 8, 6, 0, 0, 0)
    rows = b"".join(b"\x00" + raw[y:y + stride] for y in range(0, len(raw), stride))
    resolution = b""
    if dpi:
        ppm = int(round(dpi / 0.0254))
        resolution = chunk(b"pHYs", struct.pack(">IIB", ppm, ppm, 1))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + resolution +
            chunk(b"IDAT", zlib.compress(rows, 8)) + chunk(b"IEND", b""))


def retina_tiff(raw, width, height):
    """Opaque baseline RGB TIFF with explicit 144 dpi for Finder's 2x backdrop."""
    if len(raw) != 4 * width * height or any(a != 255 for a in raw[3::4]):
        raise ValueError("Expected an opaque RGBA backdrop")
    # Header, count, 13 directory entries, next-IFD pointer, sample depths,
    # one shared exact X/Y resolution ratio, then one uncompressed RGB strip.
    depths = 8 + 2 + 13 * 12 + 4
    resolution = depths + 6
    strip = resolution + 8
    entries = [
        (256, 4, 1, width), (257, 4, 1, height), (258, 3, 3, depths),
        (259, 3, 1, 1), (262, 3, 1, 2), (273, 4, 1, strip),
        (277, 3, 1, 3), (278, 4, 1, height), (279, 4, 1, 3 * width * height),
        (282, 5, 1, resolution), (283, 5, 1, resolution), (284, 3, 1, 1), (296, 3, 1, 2),
    ]
    header = struct.pack("<2sHIH", b"II", 42, 8, len(entries))
    directory = b"".join(struct.pack("<HHII", *item) for item in entries)
    trailer = struct.pack("<I3H2I", 0, 8, 8, 8, 144, 1)
    rgb = bytearray(raw)
    del rgb[3::4]
    return header + directory + trailer + rgb


def icns(folder):
    sizes = {b"icp4": 16, b"icp5": 32, b"icp6": 64, b"ic07": 128, b"ic08": 256,
             b"ic09": 512, b"ic10": 1024, b"ic11": 32, b"ic12": 64, b"ic13": 256, b"ic14": 512}
    entries = bytearray()
    for tag, size in sizes.items():
        raw = (folder / f"{size}.rgba").read_bytes()
        if not any(raw):
            raise ValueError(f"Empty app icon at {size}x{size}")
        data = png(raw, size, size)
        entries += tag + struct.pack(">I", len(data) + 8) + data
    return b"icns" + struct.pack(">I", len(entries) + 8) + entries


if __name__ == "__main__":
    src, dst = map(Path, sys.argv[1:3])
    if dst.suffix == ".icns":
        dst.write_bytes(icns(src))
    elif dst.suffix == ".tiff":
        dst.write_bytes(retina_tiff(src.read_bytes(), *map(int, sys.argv[3:])))
    else:
        dst.write_bytes(png(src.read_bytes(), *map(int, sys.argv[3:])))
