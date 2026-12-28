"""Verify the shipped Lighthouse Island or an output of bake_lighthouse.py.

Run with Python, numpy, Pillow and shapely 2. Use --world to inspect an offline
build directory. The boat is a separate, unchanged asset in the game.
"""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import struct
import xml.etree.ElementTree as ET

import numpy as np
import shapely
from PIL import Image


def check_spray(png, cutoff):
    """Check silhouettes even when the fragment samples a coarser mip."""
    with Image.open(BytesIO(png)) as image:
        a = np.asarray(image.getchannel('A'), dtype=np.float32) / 255
    h, w = a.shape
    assert min(h, w) >= 64
    # A fully minified mask must not turn into a solid quad.
    assert a.mean() < cutoff - .02
    while min(h, w) >= 8:
        y, x = np.ogrid[:h, :w]
        radius_sq = ((x+.5)*2/w-1)**2 + ((y+.5)*2/h-1)**2
        visible = a >= cutoff
        assert not visible[radius_sq >= 1].any(), ('square spray corners', w)
        assert not visible[[0, -1], :].any() and not visible[:, [0, -1]].any(), ('clipped tips', w)
        assert visible[radius_sq < .35**2].mean() > .90, ('missing spray core', w)
        assert .28 < visible.mean() < .72, ('spray coverage', w)
        h, w = h//2, w//2
        a = a.reshape(h, 2, w, 2).mean(axis=(1, 3))


def check_blossoms(pos, indices):
    """The stems must meet every corolla after glTF float quantization."""
    faces = indices.reshape(-1, 3)
    tips, roots, k = [], [], 0
    while k < len(faces):
        # Two strips and individual leaves precede a cyclic fan.
        first = k+6
        centre = faces[first, 0]
        tip = pos[centre]
        k = first
        while k < len(faces) and faces[k, 0] == centre:
            k += 1
        rim = faces[first:k]
        assert 10 <= len(rim) <= 16 and (rim[:, 2] == np.roll(rim[:, 1], -1)).all()
        reach = np.linalg.norm(pos[rim[:, 1]]-tip, axis=1)
        assert reach.min() >= .005 and reach.max() - reach.min() > .005
        for start in [first-6, first-3]:
            a, b, d = pos[faces[start]]
            c = pos[faces[start+1, 2]]
            foot = (a+b)*.5
            assert np.linalg.norm((c+d)*.5-tip) < .00013
            assert tip[1]-foot[1] > .16 and .003 < np.linalg.norm(c-d) < .008
            collar = pos[faces[start+2, 0]]
            axis = tip-foot
            t = np.dot(collar-foot, axis)/np.dot(axis, axis)
            assert .17 < t < .76 and np.linalg.norm(collar-foot-axis*t) < .00013
        tips.append(tip)
        # Recover ground contact. Each stem starts 11 mm under its root.
        roots.append(foot+axis*(.011/np.linalg.norm(axis)))
    assert len(roots) > 900
    for points, gap, dims in ((roots, .0738, [0, 2]), (tips, .089, [0, 1, 2])):
        coords = np.array(points)[:, dims]
        for i in range(1, len(coords)):
            assert np.min(np.linalg.norm(coords[:i]-coords[i], axis=1)) >= gap
    return len(roots)


def model(file, details=None):
    """Read the embedded, non-interleaved accessors emitted by cape_mesh."""
    data = file.read_bytes()
    magic, version, length, size, kind = struct.unpack_from('<4sIII4s', data)
    assert (magic, version, length, kind) == (b'glTF', 2, len(data), b'JSON')
    doc = json.loads(data[20:20+size])
    count, kind = struct.unpack_from('<I4s', data, 20+size)
    assert kind == b'BIN\0' and size+28+count == length
    assert len(doc['buffers']) == 1 and 'uri' not in doc['buffers'][0]
    for v in doc['bufferViews']:
        assert 0 <= v['byteOffset'] < v['byteOffset']+v['byteLength'] <= count
    for image in doc.get('images', []):
        v = doc['bufferViews'][image['bufferView']]
        off = size+28+v['byteOffset']
        assert image['mimeType'] == 'image/png' and data[off:off+8] == b'\x89PNG\r\n\x1a\n'

    def read(index):
        a = doc['accessors'][index]
        view = doc['bufferViews'][a['bufferView']]
        dtype = np.dtype({5126: '<f4', 5125: '<u4', 5123: '<u2'}[a['componentType']])
        dim = dict(VEC3=3, VEC2=2, SCALAR=1)[a['type']]
        assert 'byteStride' not in view and a.get('byteOffset', 0) == 0
        assert view['byteLength'] == a['count']*dtype.itemsize*dim
        vertex = np.frombuffer(data, dtype, a['count']*dim, size+28+view['byteOffset'])
        assert np.isfinite(vertex).all()
        return vertex.reshape((-1, dim))

    parts, faces = {}, 0
    tested_masks = set()
    for mesh in doc['meshes']:
        primitive, = mesh['primitives']
        material = doc['materials'][primitive['material']]['name']
        attributes = {k: read(i) for k, i in primitive['attributes'].items()}
        if material in ('cape_pine_spray', 'cape_thicket_spray'):
            m = doc['materials'][primitive['material']]
            assert m['alphaMode'] == 'MASK' and 'TEXCOORD_0' in attributes
            # The two faces of a shoot use the same upper-hemisphere normal.
            assert m.get('doubleSided') and np.all(attributes['NORMAL'][:, 1] > 0)
            # All silhouette edges must lie within the texture mask.
            uv = attributes['TEXCOORD_0']
            assert np.all((uv >= 0) & (uv <= 1))
            assert np.all(np.max(abs(uv - .5), axis=1) > .49)
            tex = m['pbrMetallicRoughness']['baseColorTexture']['index']
            index = doc['textures'][tex]['source']
            cutoff = m.get('alphaCutoff', .5)
            if (index, cutoff) not in tested_masks:
                v = doc['bufferViews'][doc['images'][index]['bufferView']]
                start = size+28+v['byteOffset']
                check_spray(data[start:start+v['byteLength']], cutoff)
                tested_masks.add((index, cutoff))
        pos = attributes['POSITION']
        assert all(len(pos) == len(a) for a in attributes.values())
        assert np.max(abs(np.linalg.norm(attributes['NORMAL'], axis=1)-1)) < .001
        assert np.min(attributes['COLOR_0']) >= 0
        index = read(primitive['indices'])
        assert primitive['mode'] == 4 and len(index) % 3 == 0 and index.max() < len(pos)
        assert material not in parts and material == mesh['name']
        if details is not None and material == 'cape_wildflowers':
            details['flowers'] = check_blossoms(pos, index)
        parts[material] = pos
        faces += len(index)//3
    return parts, faces


def terrain(scene, world):
    # Check the final serialized file, including its precision, road welding
    # and intersections with the pier. Ignore down-facing box undersides.
    surfaces = []
    for shape in scene.iter('Shape'):
        if not world['meshes'][shape.attrib['o3dName']]['walkable']:
            continue
        mesh = shape.find('IndexedFaceSet')
        xyz = np.fromstring(mesh.find('Coordinate').get('point'), sep=' ').reshape((-1, 3))
        indices = np.fromstring(mesh.get('coordIndex'), dtype=int, sep=' ').reshape((-1, 4))
        assert np.all(indices[:, 3] == -1)
        assert (indices[:, :3] >= 0).all() and indices.max() < len(xyz)
        surfaces.append(xyz[indices[:, :3]])
    triangles = np.concatenate(surfaces)
    normal = np.cross(triangles[:, 1]-triangles[:, 0], triangles[:, 2]-triangles[:, 0])
    faces = triangles[normal[:, 1] > 1e-9]
    normals = normal[normal[:, 1] > 1e-9]
    index = shapely.STRtree(shapely.polygons(faces[:, :, [0, 2]]))

    def height(pos):
        i, j = index.query(shapely.points(pos), predicate='intersects')
        base, n = faces[j, 0], normals[j]
        y = base[:, 1]-np.sum(n[:, [0, 2]]*(pos[i]-base[:, [0, 2]]), axis=1)/n[:, 1]
        top = np.full(len(pos), -np.inf)
        np.maximum.at(top, i, y)
        assert np.isfinite(top).all(), ('gaps', pos[~np.isfinite(top)][:4])
        return top

    return height


def surf_line(scene, world):
    """Intersect the actual sand triangles with the ocean, including the abutment."""
    if world["revision"] < 3:
        return None
    def shape(name):
        return next(x for x in scene.iter("Shape") if x.get("o3dName") == name).find("IndexedFaceSet")

    def coords(mesh):
        return np.fromstring(mesh.find("Coordinate").get("point"), sep=" ").reshape((-1, 3))

    assert "pier_course" not in world["meshes"]
    level = coords(shape("ocean"))[0, 1]
    sand = shape("beach_sand")
    ids = np.fromstring(sand.get("coordIndex"), dtype=int, sep=" ").reshape((-1, 4))
    a = coords(sand)[ids[:, :3]]
    b = np.roll(a, 1, axis=1)
    rows, edges = np.nonzero((a[:, :, 1] < level) != (b[:, :, 1] < level))
    start = a[rows, edges]
    delta = b[rows, edges] - start
    points = start + delta * ((level - start[:, 1])/delta[:, 1])[:, None]
    segments = points[:, [0, 2]].reshape((-1, 2, 2))
    line = shapely.line_merge(shapely.multilinestrings(np.round(segments, 5)))
    assert line.geom_type == "LineString" and line.is_ring, "beach interrupted or self-intersecting"
    assert 3000 < line.length < 3400
    count = int(round(2*line.length))
    samples = shapely.line_interpolate_point(line, np.arange(count)*line.length/count)
    xy = shapely.get_coordinates(samples)
    headings = np.roll(xy, -2, axis=0) - xy
    lengths = np.linalg.norm(headings, axis=1)
    assert lengths.min() > .96
    headings /= lengths[:, None]
    cosine = np.sum(headings*np.roll(headings, 2, axis=0), axis=1)
    angle = np.degrees(np.arccos(np.clip(cosine, -1, 1)))
    assert angle.max() < 18 and np.percentile(angle, 99) < 9, (angle.max(), xy[angle.argmax()])
    return dict(length_m=round(line.length, 2), samples=count, max_turn_deg=round(angle.max(), 2),
                p99_turn_deg=round(np.percentile(angle, 99), 2))


def deck_geometry(scene, world):
    """Check all boards in the output, including areas outside the GPX course."""
    if world["revision"] < 3:
        return None  # The legacy design used individual boxes and a contact slab.
    assert not world["meshes"]["pier_underdeck"]["walkable"]
    spans = {}
    count = 0
    for shape in scene.iter("Shape"):
        name = shape.get("o3dName")
        if not name.startswith("pier_deck_"):
            continue
        assert world["meshes"][name]["walkable"]
        mesh = shape.find("IndexedFaceSet")
        xyz = np.fromstring(mesh.find("Coordinate").get("point"), sep=" ").reshape((-1, 3))
        idx = np.fromstring(mesh.get("coordIndex"), dtype=int, sep=" ").reshape((-1, 4))
        assert np.allclose(xyz[:, 1], 2.65)
        # One pair of upward-facing triangles, with independent vertices
        # along every UV cut. This also protects the runtime seam filter.
        assert len(idx) % 2 == 0
        assert len(np.unique(idx[:, :3])) == len(idx)*2
        tri = xyz[idx[:, :3]]
        up = np.cross(tri[:, 1]-tri[:, 0], tri[:, 2]-tri[:, 0])[:, 1]
        assert (up > 0).all()
        lo, hi = tri.min(axis=1), tri.max(axis=1)
        assert np.all(lo[::2] == lo[1::2]) and np.all(hi[::2] == hi[1::2])
        assert np.allclose(up, (hi[:, 0]-lo[:, 0])*(hi[:, 2]-lo[:, 2]))
        for (x0, _, z0), (x1, _, z1) in zip(lo[::2], hi[::2]):
            spans.setdefault((x0, x1), []).append((z0, z1, name))
            count += 1
    assert 500 < len(spans) < 900 and 2700 < count < 5200
    # Cover the full T-shaped pier exactly once. The joints must be above a
    # joist, with two to five spans per board and staggered cuts in the next row.
    prev_x = -676
    prev_joints, overlap, joints = set(), 0, 0
    for (x0, x1), pieces in sorted(spans.items()):
        assert x0 == prev_x and .129 < x1-x0 < .261
        half = 17 if x0 < -634 else 9
        pitch = 2*half/np.ceil(2*half/1.1)
        z = -99-half
        cuts = set()
        for start, end, _ in sorted(pieces):
            assert start == z, ('open or overlapping deck', x0, z, start)
            interval = (end-start)/pitch
            assert round(interval) in (2, 3, 4, 5) and abs(interval-round(interval)) < 2e-6
            z = end
            if end != -99+half:
                cuts.add(end)
        assert z == -99+half
        overlap += len(cuts & prev_joints)
        joints += len(cuts)
        prev_x, prev_joints = x1, cuts
    assert prev_x == -522 and overlap < .04*joints, (overlap, joints)
    return dict(rows=len(spans), boards=count, internal_joints=joints, adjacent_joints=overlap)


def check(path):
    world = json.loads((path/'world.json').read_text('utf-8-sig'))
    tile, = world['tiles']
    data = (path/tile['file']).read_bytes()
    assert tile['sha256'] == hashlib.sha256(data).hexdigest()
    scene = ET.fromstring(data)
    pier = deck_geometry(scene, world)
    coast_line = surf_line(scene, world)
    placements = {node.get('file'): node.get('v') for node in scene.iter('O3DModel')}
    assert placements['models/lighthouse.glb'].startswith('509 77 35 ')
    assert placements['models/cape.glb'] == '0 0 0 0 1 0 0 1 1 1'
    assert 'models/fishing-boat.glb' in placements
    station, tower_faces = model(path/'models/lighthouse.glb')
    details = {}
    coast, coast_faces = model(path/'models/cape.glb', details if world['revision'] >= 3 else None)
    assert set(station) == set('lighthouse_'+k for k in ('enamel', 'window', 'iron', 'lamp'))
    assert set(coast) == set('cape_'+k for k in ('rock', 'wall', 'pine_bark', 'pine_needles',
                                                'pine_spray', 'thicket', 'thicket_spray', 'wildflowers'))
    assert tower_faces < 20000 and coast_faces < 350000
    assert station['lighthouse_lamp'][:, 1].min() > 13
    route = world['route']
    assert route['closed']
    plan = path/'route-plan.json'
    if plan.is_file():
        assert route['points'] == json.loads(plan.read_text('utf8'))['route']
    else:
        # The installed game ships the route inside world.json only.
        # Compare with the points from the same revision of the plan.
        points = json.dumps(route['points'], separators=(',', ':')).encode()
        assert hashlib.sha256(points).hexdigest() == '15c624c38aea0514198caba8b214bea20eda52b49f01c376202dbf2c9afc6cde'
    assert abs(route['length_m']-5711.49732) < .02
    assert route['points'][0] == route['points'][-1]
    profiles = [v for v in world['road_profiles'] if v['id'] == 72001]
    beach = [v for v in world['road_profiles'] if v['id'] == 72002]
    assert len(beach) == 2 and all(r['surface'][6] == 8 for r in beach)
    road = [s for s in route['sections'] if s['surface'] == 'asphalt']
    assert len(road) == len(profiles)
    for section, profile in zip(road, profiles):
        pts = route['points'][section['first']:section['last']+1]
        assert profile['points'] == [[x, z] for x, y, z in pts]
        assert profile['surface'][5] == 257 and profile['width'] == route['width']

    height = terrain(scene, world)
    p = np.array(route['points'][:-1])
    v = p[:, [0, 2]]
    along = np.roll(v, -1, axis=0)-np.roll(v, 1, axis=0)
    side = along[:, ::-1]*[-1, 1]/np.linalg.norm(along, axis=1)[:, None]
    half = .5*route['width']
    offsets = (.10-half, -1.5, 0, 1.5, half-.10)
    gaps = [np.abs(height(v+offset*side)-p[:, 1]) for offset in offsets]
    peak = float(np.max(gaps))
    assert peak < .05, peak
    # Compare each roadside vertex with its nearest road segment in plan
    # and in elevation. Crowns may overhang, but the riding space is clear.
    segments = np.stack((p, np.roll(p, -1, axis=0)), axis=1)
    index = shapely.STRtree(shapely.linestrings(segments[:, :, [0, 2]]))
    clear = {}
    for key, vertices in coast.items():
        i, j = index.query(shapely.points(vertices[:, [0, 2]]), predicate='dwithin', distance=half+.32)
        a = segments[j, 0]
        along = segments[j, 1]-a
        xz = along[:, [0, 2]]
        t = np.clip(np.sum((vertices[i]-a)[:, [0, 2]]*xz, axis=1)/np.sum(xz*xz, axis=1), 0, 1)
        rel = vertices[i]-(a+t[:, None]*along)
        near = rel[(rel[:, 1] > -.04) & (rel[:, 1] < 2.85)]
        edge = float(np.min(np.linalg.norm(near[:, [0, 2]], axis=1), initial=half+.32)-half)
        clear[key] = round(edge, 4)
        assert edge >= -.02, (key, edge)
    return dict(headland=details, deck=pier, coast=coast_line, id=world['id'], revision=world['revision'], route_m=route['length_m'],
                route_points=len(p)+1, height_samples=sum(map(len, gaps)), max_error_m=peak,
                tower_triangles=tower_faces, coastal_triangles=coast_faces, material_batches=len(coast)+len(station),
                min_clearance_up_to_32cm=clear, tile_sha256=tile['sha256'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--world', type=Path,
                        default=Path(__file__).resolve().parents[1]/'data/dream-worlds/lighthouse-island')
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    result = check(args.world)
    text = json.dumps(result, indent=2)
    if args.report:
        args.report.write_text(text+'\n', encoding='utf8')
    print(text)
    print('PASS Lighthouse Island')
