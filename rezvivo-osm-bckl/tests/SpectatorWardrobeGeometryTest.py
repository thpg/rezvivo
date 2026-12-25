"""Check fit and distance meshes in the actual bundled spectator outfits."""
import argparse
from collections import Counter
from math import cos, dist, hypot, radians, sin
import json
import struct
import zlib
from pathlib import Path

PACK = struct.Struct("<8s32s32s32s32s4I")


def glb_document(raw):
    json_size = struct.unpack_from("<I", raw, 12)[0]
    return json.loads(raw[20:20 + json_size]), 28 + json_size


def positions(document, binary, primitive, attribute="POSITION"):
    accessor = document["accessors"][primitive["attributes"][attribute]]
    view = document["bufferViews"][accessor["bufferView"]]
    width = {"JOINTS_0": 4, "WEIGHTS_0": 4, "TEXCOORD_0": 2}.get(attribute, 3)
    fmt = "H" if attribute == "JOINTS_0" else "f"
    assert accessor["componentType"] == (5123 if fmt == "H" else 5126)
    assert accessor["type"] == f"VEC{width}"
    offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    stride = view.get("byteStride", struct.calcsize("<" + fmt) * width)
    for i in range(accessor["count"]):
        yield struct.unpack_from(f"<{width}{fmt}", binary, offset + i * stride)


def triangles(document, binary, primitive):
    acc = document["accessors"][primitive["indices"]]
    view = document["bufferViews"][acc["bufferView"]]
    fmt = {5121: "B", 5123: "H", 5125: "I"}[acc["componentType"]]
    step = struct.calcsize("<" + fmt)
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    assert view.get("byteStride", step) == step and acc["count"] % 3 == 0
    for i in range(0, acc["count"], 3):
        yield struct.unpack_from("<3" + fmt, binary, start + step * i)


def leg_panel(document, binary, mesh, preset):
    """The two legs form a single sewn surface, including the skirt liner."""
    # The body patch and trim details are separate primitives.
    primitive = max(
        (p for p in mesh["primitives"] if not p.get("extras", {}).get("wardrobeBareBody")),
        key=lambda p: document["accessors"][p["indices"]]["count"],
    )
    # A pair of trousers has a waist opening and two cuffs.
    points = sewn_surface(document, binary, primitive, preset, -1)
    # Geometry duplicates vertices at UV cuts. A shared point has to
    # keep the same bone influences when the legs swing apart.
    names = [document["nodes"][i]["name"] for i in document["skins"][0]["joints"]]
    seams, bridge = {}, False
    ids = positions(document, binary, primitive, "JOINTS_0")
    weights = positions(document, binary, primitive, "WEIGHTS_0")
    for xyz, indices, influences in zip(points, ids, weights):
        assert min(influences) >= 0 and abs(sum(influences) - 1) < 1e-5, ("leg weights", influences)
        key = tuple(round(v * 1e6) for v in xyz)
        mix = {names[k]: round(w, 5) for k, w in zip(indices, influences) if w > 1e-5}
        if key in seams:
            assert seams[key] == mix, (preset, "bone weights split seam", key)
            if key[0] == 0 and min(mix.get("R_Thigh", 0), mix.get("L_Thigh", 0)) > 0.02:
                bridge = True
        seams[key] = mix
    if preset != "short_skirt":
        assert bridge, (preset, "inner seam pinned rigidly to pelvis")
    if preset in ("jeans", "trousers"):
        check_trouser_cuffs(document, binary, primitive, points)
        check_thigh_profile(points)
        check_striding_thigh(document, binary, primitive, points)
    elif preset == "shorts":
        check_shorts_profile(document, binary, mesh, points)
        check_shorts_lods(document, binary, mesh, primitive, points)
    return points


def lod_triangles(document, binary, mesh, primitive, panel):
    """Read both reduced meshes as indices into the original panel."""
    lod = document["extras"]["riderLod"]
    view = document["bufferViews"][lod["bufferView"]]
    name = mesh["name"]
    if len(mesh["primitives"]) > 1:
        name += "_Primitive" + str(mesh["primitives"].index(primitive))
    shape = next(s for s in lod["shapes"] if s["name"] == name)
    assert shape["source_vertices"] == len(panel) and len(shape["levels"]) == 2
    for level in shape["levels"]:
        nv, ni = level["vertices"], level["indices"]
        start = view.get("byteOffset", 0) + level["offset"]
        remap = struct.unpack_from(f"<{nv}I", binary, start)
        indices = struct.unpack_from(f"<{ni}I", binary, start + 4 * nv)
        assert ni > 0 and ni % 3 == 0 and max(indices) < nv and max(remap) < len(panel)
        yield [remap[i] for i in indices]


def check_shorts_lods(document, binary, mesh, primitive, panel):
    low, high = min(p[1] for p in panel), max(p[1] for p in panel)
    for indices in lod_triangles(document, binary, mesh, primitive, panel):
        heights = [panel[i][1] for i in indices]
        assert min(heights) == low and max(heights) == high, "lost cuff or waistband"
        # A long edge from the cuff to the hip bridges the fold during a squat.
        span = max(max(face) - min(face) for face in zip(*[iter(heights)] * 3))
        assert span < 0.075, ("shorts LOD spans hip fold", len(indices) // 3, span)


def check_shorts_profile(document, binary, mesh, panel):
    """Measure the front of the cuff against the actual thigh at the same height."""
    hem = min(y for _, y, _ in panel)
    # The tangent rings meet once at the inseam. A broad thigh can
    # expand about 3 mm towards the centre on either side of the join.
    seam = min(y for x, y, _ in panel if abs(x) < 1e-6)
    section = {-1: [], 1: []}
    for primitive in mesh["primitives"]:
        if not primitive.get("extras", {}).get("wardrobeBareBody"):
            continue
        skin = list(positions(document, binary, primitive))
        for a, b, c in triangles(document, binary, primitive):
            for i, j in ((a, b), (b, c), (c, a)):
                (x, y, z), (x1, y1, z1) = skin[i], skin[j]
                if min(y, y1) <= hem < max(y, y1):
                    t = (hem - y) / (y1 - y)
                    side = 1 if x + (x1 - x) * t > 0 else -1
                    section[side].append(z + (z1 - z) * t)
    for side, thigh in section.items():
        assert thigh, ("no leg under shorts", side)
        inner = min(side * x for x, y, _ in panel if side * x > 1e-6 and y == seam)
        assert inner > 0.003, ("shorts panels can cross at inseam", side, inner)
        front = {}
        for x, y, z in panel:
            if side * x > 0 and y <= hem + 0.13:
                front[y] = max(front.get(y, z), z)
        gap = front[hem] - max(thigh)
        assert 0.003 < gap < 0.020, ("shorts cuff to thigh", side, gap)
        # Exclude the turn-under. The outer panel must flow into the
        # pelvis without a second projecting ridge above the cuff.
        face = [z for y, z in front.items() if y > hem + 0.015]
        assert len(face) >= 4 and max(face) - min(face) < 0.008, ("shorts front", side, face)


def check_thigh_profile(points):
    """The cut itself must not bow forward halfway from knee to hip."""
    for side in (-1, 1):
        rings = {}
        for x, y, z in points:
            if side * x >= 0 and 0.48 < y < 0.87:
                rings.setdefault(y, []).append(z)
        assert len(rings) >= 12, ("incomplete upper leg", side)
        low, high = min(rings), max(rings)
        for channel, limit in (("axis", 0.012), ("front", 0.016)):
            values = {
                y: (min(row) + max(row)) / 2 if channel == "axis" else max(row)
                for y, row in rings.items()
            }
            bow = max(
                z - values[low] - (values[high] - values[low]) * (y - low) / (high - low)
                for y, z in values.items()
            )
            assert bow < limit, ("thigh ridge", side, channel, bow)


def check_striding_thigh(document, binary, primitive, points):
    """Apply a split stance to the real skin weights, including the opposite leg."""
    skin = document["skins"][0]
    names = [document["nodes"][i]["name"] for i in skin["joints"]]
    access = document["accessors"][skin["inverseBindMatrices"]]
    assert access["type"] == "MAT4" and access["componentType"] == 5126
    view = document["bufferViews"][access["bufferView"]]
    offset = view.get("byteOffset", 0) + access.get("byteOffset", 0)

    def pivot(name):
        mat = struct.unpack_from("<16f", binary, offset + names.index(name) * view.get("byteStride", 64))
        # Invert the orthogonal (scaled) bind columns in glTF storage order.
        return tuple(-sum(mat[c + i] * mat[12 + i] for i in range(3)) /
                     sum(mat[c + i] ** 2 for i in range(3)) for c in (4, 8))

    def rotate(point, center, angle):
        y, z = (x - b for x, b in zip(point, center))
        c, s = cos(radians(angle)), sin(radians(angle))
        return center[0] + c * y + s * z, center[1] - s * y + c * z

    ids = positions(document, binary, primitive, "JOINTS_0")
    weights = positions(document, binary, primitive, "WEIGHTS_0")
    # Mid-thigh material rings in the bundled 1.70 m template. Exclude both joint folds.
    panels = {"L": {}, "R": {}}
    for (x, y, z), indices, influences in zip(points, ids, weights):
        if 0.544 < y < 0.742:
            leg = panels["L" if x > 0 else "R"]
            leg.setdefault(y, []).append((z, indices, influences))
    for side, leg in panels.items():
        other = "R" if side == "L" else "L"
        hip, knee = pivot(side + "_Thigh"), pivot(side + "_Calf")
        opposite = pivot(other + "_Thigh")
        for swing, trail, shin in [(28, -13, 3), (34, -9, 23), (-12, 27, -49)]:
            center = rotate(knee, hip, swing)

            def project(y, row):
                z, indices, influences = row
                calf = rotate((y, z), knee, shin)
                deformed = {
                    side + "_Thigh": rotate((y, z), hip, swing),
                    side + "_Calf": (calf[0] + center[0] - knee[0], calf[1] + center[1] - knee[1]),
                    other + "_Thigh": rotate((y, z), opposite, trail),
                }
                return tuple(sum(w * deformed.get(names[j], (y, z))[i]
                                 for j, w in zip(indices, influences)) for i in (0, 1))

            front, axis = [], []
            for y, row in sorted(leg.items()):
                a, b = project(y, max(row)), project(y, min(row))
                front.append(a)
                axis.append(((a[0] + b[0]) / 2, (a[1] + b[1]) / 2))
            assert len(axis) >= 10, ("missing panels", side)
            for path, limit in ((axis, 0.005), (front, 0.007)):
                y0, z0 = path[0]
                dy, dz = path[-1][0] - y0, path[-1][1] - z0
                bow = max(abs((y - y0) * dz - (z - z0) * dy) for y, z in path) / hypot(dy, dz)
                assert bow < limit, ("curved thigh during stride", side, swing, bow)


def check_tucked_hems(document, binary, primitive, points, boots):
    """The cloth ends inside the collar where the boot already follows the calf."""
    labels = [document["nodes"][i]["name"] for i in document["skins"][0]["joints"]]
    garment = document["meshes"][document["nodes"][boots["node"]]["mesh"]]
    ids = list(positions(document, binary, primitive, "JOINTS_0"))
    weights = list(positions(document, binary, primitive, "WEIGHTS_0"))
    assert len(garment["primitives"]) == 2, "batch both boots, including laces"
    shell = garment["primitives"][0]
    boot = list(positions(document, binary, shell))
    shoe_ids = list(positions(document, binary, shell, "JOINTS_0"))
    shoe_weights = list(positions(document, binary, shell, "WEIGHTS_0"))
    for side, sign in (("R", -1), ("L", 1)):
        leg = labels.index(side + "_Calf")
        hem = min(y for x, y, z in points if x * sign > 0)
        lip = max(y for x, y, z in boot if x * sign > 0)
        assert 0.019 < lip - hem < 0.065, (side, "missing boot overlap", lip, hem)
        for group, joints, factors, top in ((points, ids, weights, True), (boot, shoe_ids, shoe_weights, False)):
            selected = 0
            for (x, y, z), js, ws in zip(group, joints, factors):
                if x * sign <= 0 or not (hem <= y <= lip + (0.008 if top else 0)):
                    continue
                selected += 1
                calf = sum(w for j, w in zip(js, ws) if j == leg)
                assert calf > 0.9999, ("hem sliding against boot", side, y, calf)
            assert selected >= 64, ("missing cuff", selected)
    parts = Counter(round(u / 2) for u, _ in positions(document, binary, garment["primitives"][1], "TEXCOORD_0"))
    assert parts[4] > 170 and parts[5] > 320 and parts[6] > 140, ("sole, braid, eyelets", parts)


def check_trouser_cuffs(document, binary, primitive, points):
    """The turned cuffs follow the shoe and sit higher over the instep."""
    for item in document["extras"]["avatarWardrobe"]["items"]:
        if item["preset"] == "boots":
            return check_tucked_hems(document, binary, primitive, points, item)
    joints = [document["nodes"][i]["name"] for i in document["skins"][0]["joints"]]
    uv = positions(document, binary, primitive, "TEXCOORD_0")
    ids = positions(document, binary, primitive, "JOINTS_0")
    weights = positions(document, binary, primitive, "WEIGHTS_0")
    hems = {"R": [], "L": []}
    for xyz, (_, v), indices, influences in zip(points, uv, ids, weights):
        # Exclude the return inside the shoe and the folds above the hem.
        if not 0.100 <= v <= 0.105:
            continue
        side = "R" if xyz[0] < 0 else "L"
        mix = dict(zip((joints[k] for k in indices), influences))
        assert mix[side + "_Foot"] > 0.55 and mix[side + "_Calf"] > 0.04, ("stiff hem", mix)
        hems[side].append(xyz)
    for side, ring in hems.items():
        assert len(ring) >= 16, ("incomplete trouser cuff", side)
        front, back = (op(ring, key=lambda p: p[2]) for op in (max, min))
        assert 0.012 < front[1] - back[1] < 0.055, ("instep", side, front, back)
        assert front[2] - back[2] > 0.122, ("heel cuts through cuff", side)


def sewn_surface(document, binary, primitive, preset, characteristic):
    normals, ids, weld = {}, [], {}
    points = list(positions(document, binary, primitive))
    ns = list(positions(document, binary, primitive, "NORMAL"))
    assert len(ns) == len(points)
    for position, normal in zip(points, ns):
        # UV islands may meet at the seam. The two sides need the same
        # normal or a moving diagonal highlight appears on the front panel.
        key = tuple(round(v * 1e6) for v in position)
        assert dist(normal, normals.setdefault(key, normal)) < 0.001, (preset, "open normal seam", position)
        ids.append(weld.setdefault(key, len(weld)))
    assert len(weld) < len(points), (preset, "missing seam")
    edges = Counter()
    face_count = 0
    for face_count, triangle in enumerate(triangles(document, binary, primitive), 1):
        a, b, c = (ids[k] for k in triangle)
        assert len({a, b, c}) == 3, (preset, "collapsed triangle")
        for u, v in ((a, b), (b, c), (c, a)):
            edges[tuple(sorted((u, v)))] += 1
        p, q, r = (points[k] for k in triangle)
        x, y, z = (u - v for u, v in zip(q, p))
        dx, dy, dz = (u - v for u, v in zip(r, p))
        cross = (y * dz - z * dy, z * dx - x * dz, x * dy - y * dx)
        assert dist(cross, (0, 0, 0)) > 2e-6, (preset, "sliver under 1 square mm")
        assert sum(sum(x*y for x, y in zip(cross, ns[k])) for k in triangle) > 0, (preset, "inverted panel")
    boundary = Counter(u for pair, n in edges.items() if n == 1 for u in pair)
    assert max(edges.values()) == 2 and set(boundary.values()) == {2}, (preset, "non-manifold edge")
    assert len(weld) - len(edges) + face_count == characteristic, (preset, "torn panel")
    return points


def skirt_panel(document, binary, mesh, item, liner):
    """The turned hem must cover the liner without narrowing into a tube."""
    primitive = mesh["primitives"][item["skirtPrimitive"]]
    shell = sewn_surface(document, binary, primitive, "skirt shell", 0)
    low = min(p[1] for p in shell)
    high = max(p[1] for p in shell)
    cuff = max(abs(x) for x, y, _ in shell if y < low + 0.02)
    belt = max(abs(x) for x, y, _ in shell if y > high - 0.02)
    assert cuff > belt + 0.025, ("missing flare", cuff, belt)
    assert min(y for _, y, _ in liner) >= low + 0.012, "liner exposed below hem"
    assert max(y for _, y, _ in liner) < high, "liner exposed above waistband"


def check_top_lods(document, binary, mesh, primitive, panel, preset):
    # The surface just above the hem folds over the waist in a crouch.
    # Losing the close-fitting part here exposes a large patch of skin.
    scale = document["extras"].get("avatarHeight", 1.7) / 1.7
    hem = min(point[1] for point in panel)
    body = next(p for p in mesh["primitives"] if p.get("extras", {}).get("wardrobeBareBody"))
    skin = [p for p in positions(document, binary, body) if 0.015 < (p[1] - hem) / scale < 0.130]
    close = {i for i, point in enumerate(panel)
             if 0.035 < (point[1] - hem) / scale < 0.110
             and any(dist(point, other) < 0.014 * scale for other in skin)}
    assert close, (preset, "empty test band above hem")
    for indices in lod_triangles(document, binary, mesh, primitive, panel):
        assert close.issubset(indices), (preset, "lost waist contour", len(close.difference(indices)))


def check_top(document, binary, mesh, preset):
    for primitive in mesh["primitives"]:
        if not primitive.get("extras", {}).get("wardrobeAnatomicalFit"):
            continue
        indices = positions(document, binary, primitive, "JOINTS_0")
        weights = positions(document, binary, primitive, "WEIGHTS_0")
        for joints, row in zip(indices, weights):
            assert min(row) >= 0 and abs(sum(row) - 1) < 1e-5, (preset, "top weights", row)
            active = [joint for joint, weight in zip(joints, row) if weight > 1e-6]
            assert len(active) == len(set(active)), (preset, "repeated collar influence", joints, row)
        # Compare centre heights in the same bind space even on scaled rigs.
        panel = list(positions(document, binary, primitive))
        check_top_lods(document, binary, mesh, primitive, panel, preset)
        front = max(y for x, y, z in panel if abs(x) < 0.009 and z > 0)
        back = max(y for x, y, z in panel if abs(x) < 0.009 and z < -0.05)
        assert 0.029 < (back - front) / front < 0.049, (preset, "crew neck at the nape", front, back)
        return True
    return False


def check_neck(document, binary):
    outfit = document["extras"]["avatarWardrobe"]
    entry, = (m for m in outfit["baseMeshes"]
              if document["meshes"][m["mesh"]]["name"].startswith("Head_Neck"))
    original = entry["primitives"][0]
    shown = document["meshes"][entry["mesh"]]["primitives"][0]
    active = shown["attributes"]["POSITION"]
    # AvatarWardrobe switches the neck with the visible upper garment.
    # The warmup set includes four fitted shirts worn with cycling gloves.
    nodes = set(document["scenes"][document.get("scene", 0)]["nodes"])
    top = any(item["slot"] in ("top", "outer") and item["node"] in nodes
              for item in outfit["items"])
    standing = top and entry.get("standingNeckPosition", -1) >= 0
    if outfit.get("bareHands") or any(item["slot"] == "top" and item["node"] in nodes
                                        for item in outfit["items"]):
        assert standing, "Walking outfit lost the fitted neck"
    if not standing:
        assert active == original["attributes"]["POSITION"], "Cycling head changed"
        return False

    assert active == entry["standingNeckPosition"] != original["attributes"]["POSITION"]
    assert shown["indices"] == original["indices"]
    old = list(positions(document, binary, original))
    new = list(positions(document, binary, shown))
    assert len(old) == len(new)
    moved = []
    base_y = min(p[1] for p in old)
    for (x, y, z), (u, v, w) in zip(old, new):
        assert (x, y) == (u, v)
        if z != w:
            assert 0 < w - z < 0.011 and z < 0 and y - base_y < 0.10, "Neck correction outside the nape"
            moved.append(w - z)
    assert moved and max(moved) > 0.009
    return True


def check_winter_fit(document, binary, items):
    """Check the same folded edges at full, medium and far distance."""
    def mesh(item):
        return document["meshes"][document["nodes"][item["node"]]["mesh"]]

    def levels(part, ordinal):
        primitive = part["primitives"][ordinal]
        panel = list(positions(document, binary, primitive))
        yield panel, list(triangles(document, binary, primitive))
        for indices in lod_triangles(document, binary, part, primitive, panel):
            yield panel, list(zip(indices[::3], indices[1::3], indices[2::3]))

    cap = mesh(items["beanie"])
    head = next(m for m in document["meshes"] if m["name"].startswith("Head_Neck"))
    skin = list(positions(document, binary, head["primitives"][0]))
    crown = max(p[1] for p in skin)
    for panel, faces in levels(cap, 0):
        edges = Counter(tuple(sorted((a, b))) for face in faces for a, b in zip(face, face[1:] + face[:1]))
        rim = [edge for edge, count in edges.items() if count == 1]
        assert rim and max(edges.values()) == 2
        # The only free boundary rolls against the scalp, including the temples and nape.
        assert max(dist(panel[a], panel[b]) for a, b in rim) < 0.027, "Long bridge across brim"
        gap = max(min(dist(panel[i], p) for p in skin) for i in {v for e in rim for v in e})
        assert gap < 0.016, ("Knit brim lifted from head", gap)
        rise = max(panel[i][1] for face in faces for i in face) - crown
        assert 0.006 < rise < 0.045, ("Knit cap crown clearance", rise)

    jacket = items["jacket"]
    jeans = mesh(items["jeans"])
    belt = list(positions(document, binary, jeans["primitives"][0]))
    for panel, faces in levels(mesh(jacket), jacket["tailPrimitive"]):
        used = [panel[i] for i in {v for face in faces for v in face}]
        bottom = min(y for _, y, _ in used)
        edge = [p for p in used if p[1] <= bottom + 0.006]
        trousers = [p for p in belt if abs(p[1] - bottom) < 0.015]
        assert trousers and max(y for _, y, _ in belt) - bottom > 0.05, "Jacket misses waistband"
        rear = min(z for _, _, z in trousers) - min(z for _, _, z in edge)
        assert -0.003 < rear < 0.018, ("Jacket back clearance", rear)
        assert any(bottom + 0.02 < y < bottom + 0.065 and hypot(x, z) < 0.105
                   for x, y, z in used), "Lost lining return"


def check(data):
    base = (data / "avatars/RIDER.glb").read_bytes()
    document, start = glb_document(base)
    template = document["extras"]["wardrobeBareBody"]
    assert template.get("coverage") != "upper", "Legs still use the cycling kit"
    template_y = [p[1] for p in positions(document, memoryview(base)[start:], template["primitive"])]
    assert min(template_y) < 0.14 and max(template_y) > 1.25
    tops = set()
    upright = cycling = 0
    counts = {"shorts": 0, "short_skirt": 0}
    winter = 0
    for archive in sorted((data / "wardrobe-warmup").glob("*.rwz")):
        packed = archive.read_bytes()
        magic, _, _, _, _, header, offset, size, tail = PACK.unpack_from(packed)
        assert magic == b"RZWRD001" and offset == start and size == len(base) - start
        raw = zlib.decompress(packed[PACK.size:])
        assert len(raw) == header + tail
        variant, _ = glb_document(raw)
        binary = base[start:] + raw[header:]
        if check_neck(variant, binary):
            upright += 1
        else:
            cycling += 1
        items = {item["preset"]: item for item in variant["extras"]["avatarWardrobe"]["items"]}
        if {"beanie", "jacket", "jeans"} <= items.keys():
            check_winter_fit(variant, binary, items)
            winter += 1
        tank_hem = waist = None
        for item in variant["extras"]["avatarWardrobe"]["items"]:
            preset = item["preset"]
            if preset in ("crop_top", "tank_top", "tshirt", "sweatshirt"):
                mesh = variant["meshes"][variant["nodes"][item["node"]]["mesh"]]
                if check_top(variant, binary, mesh, preset):
                    tops.add(preset)
            if preset == "tank_top":
                mesh = variant["meshes"][variant["nodes"][item["node"]]["mesh"]]
                tank_hem = min(y for p in mesh["primitives"] if not p.get("extras", {}).get("wardrobeBareBody")
                               for _, y, _ in positions(variant, binary, p))
            if preset not in (*counts, "jeans", "trousers"):
                continue
            mesh = variant["meshes"][variant["nodes"][item["node"]]["mesh"]]
            panel = leg_panel(variant, binary, mesh, preset)
            waist = max(y for _, y, _ in panel)
            if preset == "short_skirt":
                skirt_panel(variant, binary, mesh, item, panel)
            if preset not in counts:
                continue
            skin, cloth = [], []
            for primitive in mesh["primitives"]:
                target = skin if primitive.get("extras", {}).get("wardrobeBareBody") else cloth
                if target is skin:
                    for weights in positions(variant, binary, primitive, "WEIGHTS_0"):
                        assert min(weights) >= 0 and abs(sum(weights) - 1) < 1e-5, ("leg weights", weights)
                target.extend(p[1] for p in positions(variant, binary, primitive))
            assert skin and cloth, (archive.name, preset, "anatomical leg or garment missing")
            hem = min(cloth)
            assert min(skin) < 0.14, (archive.name, "missing ankle")
            assert hem < max(skin) <= hem + 0.047, (archive.name, preset, "skin outside cuff overlap", hem, max(skin))
            counts[preset] += 1
        if tank_hem is not None and waist is not None:
            assert tank_hem < waist - 0.01, (archive.name, "gap at belt", tank_hem, waist)
    assert winter, "Missing winter walking outfit"
    print("PASS fitted knit cap and lined jacket at all three distances", winter)
    assert upright and cycling
    print("PASS standing neck and unmodified cycling head", upright, cycling)
    assert tops == {"crop_top", "tank_top", "tshirt", "sweatshirt"}, tops
    print("PASS neckline and unique active weights", sorted(tops))
    assert all(counts.values()), counts
    print("PASS leg panels, shorts profile, anatomical legs, skirt shell, belt and cuff overlap", counts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", nargs="?", type=Path, default=Path(__file__).resolve().parents[1] / "data")
    check(parser.parse_args().data)
