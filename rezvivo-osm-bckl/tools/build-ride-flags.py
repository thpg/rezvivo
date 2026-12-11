"""Build the packaged hand-flag atlas and offline point lookup.

Usage: python tools/build-ride-flags.py path/to/source-cache
Dependencies: pillow, resvg-py, pymupdf, pyshp, shapely. Downloads are build-time only.
Natural Earth 1:10m (public domain), country-flags/Wikimedia (national designs),
and the short UCI mark from UCI Jerseys Visual Guidelines 5.3, page 7 (UCI).
"""

import argparse
from collections import defaultdict
import hashlib
import io
from pathlib import Path
import struct
import urllib.request
import zipfile

from PIL import Image
import pymupdf
import resvg_py
import shapefile
from shapely import STRtree, box, make_valid, union_all
from shapely.geometry import shape

GAME = Path(__file__).resolve().parents[1]
NATURAL_EARTH = "https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_"
SOURCES = {
    "admin_0_map_units.zip": (NATURAL_EARTH + "admin_0_map_units.zip", "45bebe2aaf8bf42b9daf4428594925bcb11eabd32fe9dc6e0acf681438053eb5"),
    "admin_0_disputed_areas.zip": (NATURAL_EARTH + "admin_0_disputed_areas.zip", "a250c1cf8ab68898399928a1fa1d5c242eb4de6335cb51a7f7a7f12a9f3c8438"),
    "admin_0_boundary_lines_disputed_areas.zip": (NATURAL_EARTH + "admin_0_boundary_lines_disputed_areas.zip", "d9eedd54bcc222d25a41438dc1c547a4034e787f228ad04273038995bca27301"),
    "admin_1_states_provinces.zip": (NATURAL_EARTH + "admin_1_states_provinces.zip", "efc59726337323058f9446210adc96673179cd344e053666ee3d28cb58ba2b05"),
    "flag-art.zip": ("https://codeload.github.com/hampusborgos/country-flags/zip/c09927e63705529bbf59ca6684cd9b23225dddad", "fe3e40259e3d26f130e1516d988f5454cb3b47b66bba97ec3b8a17079d0ca183"),
    "uci.pdf": ("https://downloads.ctfassets.net/761l7gh5x5an/4LXQmaBRcTBbKNfeeMoSCL/8f6316bf2f267d9479abb477636a9efb/2025_UCI_JERSEY_guidelines_5.3-light.pdf", "366ec93bc3f0a0cf8b1866c1a22ea6b4cdc79954b9f691c0ce8457f4964edc8f"),
}
# Use the entire administrative polygons wherever the source's dispute layer
# only covers older enclaves in these areas. Avoid encoding a changing front.
NEUTRAL_REGIONS = {"UA-09", "UA-14", "UA-23", "UA-40", "UA-43", "UA-65"}
CELL = 128
GRID = 16
TILE_DEGREES = 5
PRECISION = 10000


def fetch(cache):
    cache.mkdir(parents=True, exist_ok=True)
    for name, (url, digest) in SOURCES.items():
        path = cache / name
        if not path.exists():
            with urllib.request.urlopen(url, timeout=90) as source:
                content = source.read()
            if hashlib.sha256(content).hexdigest() != digest:
                raise ValueError(f"Unexpected download for {name}")
            path.write_bytes(content)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Unexpected version of {name}")


def shapes(cache, layer):
    with shapefile.Reader(str(cache / (layer + ".zip"))) as records:
        for feature in records.iterShapeRecords():
            yield feature.record, feature.shape


def polygons(g):
    if g.is_empty:
        return
    if g.geom_type == "Polygon":
        yield g
    elif g.geom_type in ("MultiPolygon", "GeometryCollection"):
        for item in g.geoms:
            yield from polygons(item)


def country_polygons(cache):
    neutral = [make_valid(shape(s)) for _, s in shapes(cache, "admin_0_disputed_areas")]
    neutral.extend(shape(s).buffer(.006) for _, s in shapes(cache, "admin_0_boundary_lines_disputed_areas"))
    for region, s in shapes(cache, "admin_1_states_provinces"):
        if region["iso_3166_2"] in NEUTRAL_REGIONS:
            neutral.append(make_valid(shape(s)))
    neutral_index = STRtree(neutral)
    parts = defaultdict(list)
    for unit, s in shapes(cache, "admin_0_map_units"):
        code = unit["ISO_A2_EH"].lower()
        if len(code) != 2 or not code.isalpha() or code in {"aq", "xk"}:
            continue
        if unit["TYPE"] in {"Disputed", "Indeterminate", "Lease", "Overlay"}:
            continue
        parts[code].append(make_valid(shape(s)))
    countries = {}
    for code, pieces in sorted(parts.items()):
        land = union_all(pieces)
        danger = neutral_index.query(land, predicate="intersects")
        if len(danger):
            land = land.difference(union_all([neutral[i] for i in danger]))
        # Only issue a national design inside the source polygon. The inset
        # exceeds simplification and coordinate rounding, including at coasts.
        land = land.buffer(-.002, quad_segs=2).simplify(.0008)
        pieces = list(polygons(land))
        if pieces:
            countries[code] = pieces
    return countries


def make_atlas(cache, codes, target):
    with pymupdf.open(cache / "uci.pdf") as doc:
        mark = doc[6].get_pixmap(matrix=pymupdf.Matrix(2, 2),
                                 clip=pymupdf.Rect(501, 730, 728, 804), alpha=False)
        logo = Image.frombytes("RGB", (mark.width, mark.height), mark.samples)
    uci = Image.new("RGB", (600, 320), "white")
    logo.thumbnail((430, 160), Image.Resampling.LANCZOS)
    uci.paste(logo, ((uci.width-logo.width)//2, (uci.height-logo.height)//2))
    atlas = Image.new("RGBA", (GRID * CELL, GRID * CELL), "white")
    aspects = []
    with zipfile.ZipFile(cache / "flag-art.zip") as archive:
        svg_files = {Path(f).stem: f for f in archive.namelist() if f.endswith(".svg")}
        for index, code in enumerate(["uci", *codes]):
            if code == "uci":
                art = uci.convert("RGBA")
            else:
                svg = archive.read(svg_files[code]).decode("utf8")
                art = Image.open(io.BytesIO(resvg_py.svg_to_bytes(svg_string=svg, width=512))).convert("RGBA")
            aspects.append(round(1000 * art.width / art.height))
            # The hand mesh supplies the native aspect. Extrude the design
            # around the cloth UV island; the pole samples a separate white pad.
            art = art.resize((104, 104), Image.Resampling.LANCZOS)
            tile = art.resize((CELL, CELL), Image.Resampling.NEAREST)
            tile.paste(art, (12, 12))
            tile.paste(art.crop((0,0,1,104)).resize((12,104)), (0,12))
            tile.paste(art.crop((103,0,104,104)).resize((12,104)), (116,12))
            tile.paste(tile.crop((0,12,CELL,13)).resize((CELL,12)), (0,0))
            tile.paste(tile.crop((0,115,CELL,116)).resize((CELL,12)), (0,116))
            tile.paste("white", (0,0,10,10))
            atlas.paste(tile, (index % GRID * CELL, index // GRID * CELL))
    if len(aspects) > GRID*GRID:
        raise ValueError("Flag atlas is full")
    atlas.save(target, optimize=True)
    return aspects


def write_lookup(countries, codes, target):
    pieces = [(index, p) for index, code in enumerate(codes, 1) for p in countries[code]]
    index = STRtree([p for _, p in pieces])
    offsets, payload = [], bytearray()
    for south in range(-90, 90, TILE_DEGREES):
        for west in range(-180, 180, TILE_DEGREES):
            offsets.append(len(payload))
            tile = box(west, south, west + TILE_DEGREES, south + TILE_DEGREES)
            for i in sorted(index.query(tile)):
                design, piece = pieces[i]
                for p in polygons(piece.intersection(tile)):
                    rings = []
                    for ring_index, ring in enumerate([p.exterior, *p.interiors]):
                        pts = [(round((x-west)*PRECISION), round((y-south)*PRECISION)) for x,y in list(ring.coords)[:-1]]
                        if len(set(pts)) >= 3:
                            rings.append(pts)
                        elif ring_index == 0:
                            break
                    if not rings:
                        continue
                    payload += struct.pack("<BH", design, len(rings))
                    for pts in rings:
                        payload += struct.pack("<H", len(pts))
                        payload += b"".join(struct.pack("<HH", *point) for point in pts)
    offsets.append(len(payload))
    target.write_bytes(b"RVF1" + b"".join(c.encode("ascii") for c in codes)
                       + struct.pack("<" + "I" * len(offsets), *offsets) + payload)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    cache = parser.parse_args().cache
    fetch(cache)
    props = GAME / "data" / "props"
    countries = country_polygons(cache)
    codes = sorted(countries)
    aspects = make_atlas(cache, codes, props / "ride-flags.png")
    write_lookup(countries, codes, props / "ride-countries.bin")
    def rows(values):
        return ",\n    ".join(",".join(values[i:i+12]) for i in range(0,len(values),12))
    (GAME / "code" / "GameRideFlagDesigns.inc").write_text(
        "{ Generated by tools/build-ride-flags.py. Index zero is UCI. }\n"
        f"  LastFlagDesign = {len(codes)};\n"
        "  FlagCode: array[0..LastFlagDesign] of string[3] = (\n    "
        + rows([repr(c.upper()) for c in ["uci", *codes]]) + ");\n"
        "  FlagAspectMilli: array[0..LastFlagDesign] of Word = (\n    "
        + rows([str(a) for a in aspects]) + ");\n", encoding="ascii")
    print(f"{len(codes)} national designs, {len(aspects)} cells")


if __name__ == "__main__":
    main()
