"""Verify the shipped Lighthouse Island or an output of bake_lighthouse.py.

Run with Python, numpy and shapely 2. Use --world to inspect an offline
build directory. The boat is a separate, unchanged asset in the game.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import xml.etree.ElementTree as ET

import numpy as np
import shapely


def model(file):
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
    for mesh in doc['meshes']:
        primitive, = mesh['primitives']
        material = doc['materials'][primitive['material']]['name']
        attributes = {k: read(i) for k, i in primitive['attributes'].items()}
        pos = attributes['POSITION']
        assert all(len(pos) == len(a) for a in attributes.values())
        assert np.max(abs(np.linalg.norm(attributes['NORMAL'], axis=1)-1)) < .001
        assert np.min(attributes['COLOR_0']) >= 0
        index = read(primitive['indices'])
        assert primitive['mode'] == 4 and len(index) % 3 == 0 and index.max() < len(pos)
        assert material not in parts and material == mesh['name']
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


def check(path):
    world = json.loads((path/'world.json').read_text('utf-8-sig'))
    tile, = world['tiles']
    data = (path/tile['file']).read_bytes()
    assert tile['sha256'] == hashlib.sha256(data).hexdigest()
    scene = ET.fromstring(data)
    placements = {node.get('file'): node.get('v') for node in scene.iter('O3DModel')}
    assert placements['models/lighthouse.glb'].startswith('509 77 35 ')
    assert placements['models/cape.glb'] == '0 0 0 0 1 0 0 1 1 1'
    assert 'models/fishing-boat.glb' in placements
    station, tower_faces = model(path/'models/lighthouse.glb')
    coast, coast_faces = model(path/'models/cape.glb')
    assert set(station) == set('lighthouse_'+k for k in ('enamel', 'window', 'iron', 'lamp'))
    assert set(coast) == set('cape_'+k for k in ('rock', 'wall', 'pine_bark', 'pine_needles',
                                                'pine_spray', 'thicket', 'thicket_spray', 'wildflowers'))
    assert tower_faces < 20000 and coast_faces < 350000
    assert station['lighthouse_lamp'][:, 1].min() > 13
    route = world['route']
    plan = json.loads((path/'route-plan.json').read_text('utf8'))
    assert route['points'] == plan['route'] and route['closed']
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
    return dict(id=world['id'], revision=world['revision'], route_m=route['length_m'],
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
