"""Build the single shared 74 x 151 mm spectator phone.

Millimetres in this file. The game expects metres, with +Z towards the
display, and the origin on the grip line rather than the phone centre.
"""

import argparse
import math
from pathlib import Path
import xml.etree.ElementTree as ET


def generate():
    points, faces, colours = [], [], []

    def face(indices, colour):
        faces.append(" ".join(map(str, indices)) + " -1")
        colours.append(str(colour))

    def shell(x, y, width, height, radius, steps, rings, back, front):
        last = None
        for z, inset, colour in rings:
            ring = []
            for corner, (dx, dy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
                cx = x + dx * (width / 2 - radius)
                cy = y + dy * (height / 2 - radius)
                for k in range(steps + 1):
                    a = (corner + k / steps) * math.pi / 2
                    p = (
                        cx + (radius - inset) * math.cos(a),
                        cy + (radius - inset) * math.sin(a),
                        z,
                    )
                    ring.append(len(points))
                    points.append(" ".join(f"{v / 1000:.7f}" for v in p))

            if last is None:
                face(reversed(ring), back)
            else:
                for i in range(len(ring)):
                    face([last[i - 1], last[i], ring[i], ring[i - 1]], colour)
            last = ring
        face(last, front)

    # Two narrow bevels shade the transition from the glass to the frame.
    shell(
        0,
        23.5,
        74,
        151,
        7.5,
        4,
        [
            (-5.4, 2.0, 0),
            (-4.94, 0.72, 1),
            (-3.82, 0, 2),
            (3.85, 0, 3),
            (4.96, 0.64, 2),
            (5.4, 1.65, 1),
        ],
        0,
        4,
    )
    # The lens island is part of the same IndexedFaceSet. The optical
    # detail and the front glass stay in the material even at close range.
    shell(
        -19.75,
        73,
        21,
        35,
        6.7,
        3,
        [(-6.48, 0.72, 0), (-6.08, 0.11, 6), (-5.25, 0, 5)],
        5,
        5,
    )
    doc = ET.Element("X3D", profile="Interchange", version="3.3")
    shape = ET.SubElement(ET.SubElement(doc, "Scene"), "Shape", DEF="HandPhone")
    ET.SubElement(
        ET.SubElement(shape, "Appearance"),
        "Material",
        diffuseColor="1 1 1",
        ambientIntensity="0.22",
        specularColor="0.022 0.024 0.026",
        shininess="0.33",
    )
    mesh = ET.SubElement(
        shape,
        "IndexedFaceSet",
        solid="true",
        colorPerVertex="false",
        colorIndex=" ".join(colours),
        coordIndex="\n".join(faces),
    )
    ET.SubElement(mesh, "Coordinate", point=",\n".join(points))
    ET.SubElement(
        mesh,
        "Color",
        color=", ".join(
            (
                "0.073 0.079 0.090",
                "0.10 0.11 0.125",
                "0.23 0.25 0.28",
                "0.078 0.09 0.103",
                "0.023 0.026 0.033",
                "0.020 0.023 0.028",
                "0.11 0.12 0.14",
            )
        ),
    )
    ET.indent(doc, space="  ")
    return ET.tostring(doc, encoding="utf-8", xml_declaration=True) + b"\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--check", action="store_true", help="compare without writing")
    args = parser.parse_args()
    data = generate()
    if args.check:
        if data != args.output.read_bytes():
            parser.error(f"unexpected geometry in {args.output}")
    else:
        args.output.write_bytes(data)


if __name__ == "__main__":
    main()
