#!/usr/bin/env python3
"""Offline regression of the production OSM generator. Python 3.9+, stdlib.

Generate into a fresh directory from a private cache with OSM and DEM data:
    python GeneratedInterchangeTests.py new-dir --generate GeneratedBridgeTileTests.exe --cache scratch-cache
Run on that output again:
    python GeneratedInterchangeTests.py new-dir
Specify tile groups as positional names to run a subset. The additional
valencia group needs a separate local OSM/DEM extract. IDs and thresholds
refer to the Dec 2026 OSM extract. Review the fixture on source data changes.
"""
import argparse
import collections
import math
import os
from pathlib import Path
import struct
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Osm3d" / "cache-tools"))
import tile_cache as tc

TILES = {"karpinsk": [(5462, 2390), (5462, 2389)], "serov": [(5475, 2396)],
         "tal": [(4946, 2559)], "central": [(4952, 2561)], "east": [(4954, 2561)],
         "tyumen": [(5586, 2504)], "petersburg": [(4786, 2381)],
         "valencia": [(4087, 3117), (4087, 3118)]}
DEFAULT_GROUPS = [group for group in TILES if group != "valencia"]
CANAL_CARRIAGEWAYS = (662012244, 662012245)
CANAL_WALKS = (109561560, 128638215)
BANK_PATHS = (372394925, 416987990, 115466335)
CANAL_BANK = (23413059, 1169557038, 662012246, 45444465)
GARAGE, GARAGE_APRON, THROUGH_STREET, UPPER_STREET = 263242146, 263242135, 134585069, 166557200
ARCH_DRIVES = (681974588, 681974585)
ARCH_STREET = 1348322419
ZEBRAS = (1042178389, 915960586)
QUAY_LINK = 915960585
RAIL_EXITS = [(78326939, 251617386, 1207032782), (734502628, 734502629, 734502677),
              (734502634, 734502633, 734502677)]
LINKS = {
    "tal": (16391743, 156283353, 156283355, 156283356, 1269029075, 1269029087),
    "tyumen": (22730526, 22730530, 41378944),
    "valencia": (180552766,),
}
RINGS = {
    "serov": [[38572580, 1326462324, 1326462325, 1326462326]],
    "tal": [[993878117, 1463779097, 1463779098, 1463779099, 1463779100, 1463779101],
            [23254609, 429392816, 429392817, 429392818, 429392819, 429392820,
             624227661, 1547426450, 1547426452]],
    "central": [[1547406835], [25056471, 1531395218, 1531395803, 1531396223]],
    "east": [[757033745, 1531625501, 1531625502, 1531626786, 1532845409, 1532845410],
             [879830344, 879842544], [1377750972], [1330836994, 1330836995, 1330836996, 1330837000]]
}
# Directed general-traffic approaches in the reference OSM extract. Do not
# silently lose a tangential entry, even if a different ring is in the halo.
ENTRIES = {
    "serov": (841779344, 841779347, 841779350, 840934248),
    "tal": (52258002, 717603283, 993878113, 993878116, 1183700493,
            624227643, 429392825, 1157846800, 1092717621),
    "central": (25027131, 157320135, 319712497, 508704213, 593903941, 1547406831),
    "east": (27928475, 239300985, 824290421, 915596767, 915596768,
             1158827088, 1158827089, 1243031270),
}
TUNNELS = ((551694470, 551694474), (551694472, 551694473))
TUNNEL_APPROACHES = (237299238, 240691032, 243255895)
THROUGH = (23426912, 1348488931)
INBOUND = 828172085
WALK_SLOPE, WALK_END = 109561565, 110887742
WALK_JOIN = (109459215, 406001075, 406001077)
STAIRS = 1425843375
RETAINING = (1330375801, 1330375804)
RETURNS = (131591152, 1028114650)
BORE = 73508094
FLYOVER = 365284225
UNDER = (17151046, 156283405, 458532614)
BRIDGES = {295383894: (25, 6.0), 295383893: (30, 8.5)}
RAMPS = (38497471, 136452128)
ROAD = {24, 25, 26, 27}
RAIL = 30
ROAD_LANDING_OWNER = -(1 << 63) + 75


def check(ok, message):
    if not ok:
        raise AssertionError(message)


def verify_traffic_format():
    def read(flags):
        return tc.decode("TRAF", struct.pack("<I", 1) + tc.TRAFFIC.pack(
            -101, 2, flags, 0, 1, 0, 15, 22, 23))["records"][0][2]
    check(read(0x7FFFF) == 0x7FFFF, "missing priority or give-way flag")
    try:
        read(1 << 19)
    except ValueError:
        return
    raise AssertionError("unknown traffic bit accepted")


def layer(tile, kind):
    return tc.decode(kind, tile.raw(next(e for e in tile.entries if e["kind"] == kind)))


class Survey:
    def __init__(self, names, targets):
        self.segments = collections.defaultdict(list)
        self.cells = collections.defaultdict(list)
        self.cells_needed = set()
        self.cables = []
        self.rows = collections.defaultdict(list)
        self.stops = []
        self.signs = collections.defaultdict(list)
        self.bars = collections.defaultdict(list)
        self.context_cells = set()
        tiles = []
        origin = None
        seen = set()
        for name in names:
            tile = tc.Tile(name)
            meta = layer(tile, "META")
            lat, lon = meta["origin"]
            if origin is None:
                origin = lat, lon, meta["gen"]
            check(origin[2] == meta["gen"], "mixed generator revisions")
            band = math.exp((math.floor(math.log(math.cos(math.radians(origin[0]))) * 100) + .5) / 100)
            dx = -math.radians(lon - origin[1]) * 6371000 * band
            dz = math.radians(lat - origin[0]) * 6371000
            tiles.append((tile, dx, dz))
            if STAIRS in targets:
                self.context_cells.update(self.box([-668,-620],[-81,-36],2))
                self.context_cells.update(self.box([-111,-100],[-695,-684],2))
                self.cells_needed.update(self.context_cells)
                pois = layer(tile, "POIS")
                for k, x, y, z, angle in pois['records']:
                    kind = pois['kinds'][k]
                    if kind in ('pkxBusStop', 'pkxStopPost'):
                        self.stops.append((kind, x+dx, y, z+dz, angle))
                        if abs(x+dx+674)<29 and abs(z+dz+82)<19:
                            cells = set(self.box([x+dx], [z+dz], 2))
                            self.cells_needed.update(cells)
                            self.context_cells.update(cells)
            road = layer(tile, "ROAD")
            traffic = layer(tile, "TRAF")["records"]
            check(len(road["records"]) == len(traffic), "road and traffic counts differ")
            points = road["points_xz"]
            for row, t in zip(road["records"], traffic):
                p, q, width, owner, bridge = row[:5]
                if owner not in targets or (owner, *t[:2]) in seen:
                    continue
                seen.add((owner, *t[:2]))
                a = (points[2*p] + dx, points[2*p+1] + dz)
                b = (points[2*q] + dx, points[2*q+1] + dz)
                self.segments[owner].append((a, b, width, bridge, t))
                covered = set(self.box([a[0], b[0]], [a[1], b[1]], width))
                self.cells_needed.update(covered)
                if owner in (BORE, GARAGE, *BANK_PATHS, *ARCH_DRIVES, *ZEBRAS, QUAY_LINK, *CANAL_CARRIAGEWAYS, *CANAL_WALKS, WALK_SLOPE, WALK_END, WALK_JOIN[2], STAIRS, 993878116, 993878113):
                    self.context_cells.update(self.box([a[0], b[0]], [a[1], b[1]], max(5, width)))
        check(set(self.segments) == set(targets), f"missing ways {set(targets) - set(self.segments)}")
        if self.context_cells:
            self.context_bounds = tuple((min(d)*12, (max(d)+1)*12) for d in zip(*self.context_cells))
        for tile, dx, dz in tiles:
            for ent in tile.entries:
                if ent["kind"] != "MESH":
                    continue
                raw = tile.raw(ent)
                name = tc.Payload(raw).string()
                if name == "plates" and STAIRS in targets:
                    m = tc.decode("MESH", raw)
                    stream = m["position_normal"]
                    for n, owner in enumerate(m["osm_ids"]):
                        if owner in (479839309, 1186349957):
                            k = (m["pool_indices"][n] if m["pool_indices"] else n)*6
                            self.signs[owner].append((stream[k]+dx, stream[k+1], stream[k+2]+dz))
                if (name.startswith("composite") or (name.startswith("road_furniture") and (295383893 in targets or any(w in targets for ws in ENTRIES.values() for w in ws)))
                        or (name.startswith(("fence", "wall")) and (BORE in targets or WALK_JOIN[2] in targets))):
                    self.index(tc.decode("MESH", raw), dx, dz, name)

    @staticmethod
    def box(xs, zs, margin=0):
        for i in range(math.floor((min(xs)-margin)/12), math.floor((max(xs)+margin)/12)+1):
            for j in range(math.floor((min(zs)-margin)/12), math.floor((max(zs)+margin)/12)+1):
                yield i, j

    def index(self, m, dx, dz, name):
        v, pool = m["position_normal"], m["pool_indices"]
        mats, owners, idx = m["material_ids"], m["osm_ids"], m["indices"]

        def position(k):
            i = (pool[k] if pool else k) * 6
            return v[i]+dx, v[i+1], v[i+2]+dz

        fence = name.startswith("fence")
        wall = name.startswith("wall")
        furniture = name.startswith("road_furniture")
        for i in range(0, len(idx), 3):
            start = idx[i]
            if furniture:
                if owners and owners[start] in ZEBRAS and -2.00001 <= m["uv"][start*2] <= -.99999:
                    self.bars[owners[start]].append([position(q) for q in idx[i:i+3]])
                elif owners and owners[start] == 32845588:
                    self.cables.append([position(q) for q in idx[i:i+3]])
                elif owners and -2 < m["uv"][start*2] < -1:
                    keys = sorted(idx[i:i+3], key=lambda q: m["uv"][2*q])
                    if all(abs(m["uv"][q*2]-u)<.001 for q,u in zip(keys,(-1.99,-1.5,-1.01))):
                        self.rows[owners[start]].append([position(q) for q in keys])
                continue
            mat = -1 if fence else -2 if wall else mats[start]
            cells = self.cells_needed if mat == RAIL or mat in ROAD else self.context_cells
            if not cells:
                continue
            if cells is self.context_cells:
                # A wall can span the whole bore with all vertices outside.
                x0, _, z0 = position(start)
                (left, right), (near, far) = self.context_bounds
                if x0 < left or x0 > right or z0 < near or z0 > far:
                    x1, _, z1 = position(idx[i+1])
                    x2, _, z2 = position(idx[i+2])
                    if (max(x0, x1, x2) < left or min(x0, x1, x2) > right or
                            max(z0, z1, z2) < near or min(z0, z1, z2) > far):
                        continue
            pts = [position(q) for q in idx[i:i+3]]
            for key in self.box([r[0] for r in pts], [r[2] for r in pts]):
                if key in cells:
                    self.cells[key].append((pts, mat, owners[start] if owners else 0))

    def splitters(self):
        # Trace the actual shared 3-D boundary. A filled polygon with a
        # detached edge or a coincident overlay must fail this check.
        links = collections.defaultdict(list)
        finished = {}
        pavement = {}
        seen = set()
        for items in self.cells.values():
            for tri, mat, way in items:
                key = id(tri)
                if key in seen:
                    continue
                seen.add(key)
                if mat in ROAD:
                    pavement[key] = way
                elif mat in (1, 12) and not way:
                    finished[key] = (tri, mat)
                else:
                    continue
                for a, b in zip(tri, tri[1:] + tri[:1]):
                    links[tuple(sorted((a, b)))].append(key)
        for way, top, size, x, z in [(993878116, 12, 3.23, 1258.46, -308.39),
                                     (993878113, 1, 29.04, 1270.07, -273.93)]:
            # One interior probe per surveyed island. Sidewalks on the
            # opposite edge of the same approach share its material.
            candidates = set()
            for key, (tri, mat) in finished.items():
                if mat != top:
                    continue
                ds = [(a[0]-x)*(b[2]-z)-(a[2]-z)*(b[0]-x)
                      for a, b in zip(tri, tri[1:] + tri[:1])]
                if min(ds) >= 0 or max(ds) <= 0:
                    candidates.add(key)
            check(candidates, f"missing island beside {way}")
            queue = list(candidates)
            visited = set()
            boundary = collections.Counter()
            adjacent = set()
            area = 0.
            while queue:
                key = queue.pop()
                if key in visited:
                    continue
                visited.add(key)
                pts, surface = finished[key]
                check(surface == top, f"mixed island finish beside {way}")
                for a, b in zip(pts, pts[1:] + pts[:1]):
                    users = links[tuple(sorted((a, b)))]
                    check(len(users) == 2, f"island edge with {len(users)} faces beside {way}")
                    other = users[0] if users[1] == key else users[1]
                    if other in pavement:
                        adjacent.add(pavement[other])
                        boundary.update([a, b])
                    else:
                        queue.append(other)
                a, b, c = pts
                twice = (b[2]-a[2])*(c[0]-a[0]) - (c[2]-a[2])*(b[0]-a[0])
                check(abs(twice) > 1e-8, f"degenerate island face beside {way}")
                area += abs(twice)*.5
            check(way in adjacent and set(RINGS["tal"][0]).intersection(adjacent),
                  f"island detached from the roundabout beside {way}")
            check(abs(area-size) < .24, f"island footprint {way}: {area:.3f}")
            check(len(boundary) >= 20 and set(boundary.values()) == {2}, f"open or sharp island beside {way}")
            print(f"PASS splitter {way}, {len(boundary)} curb spans, {area:.2f} square metres")

    def facets(self, group, ways):
        # A regular grid of sample points alone misses needles at joins.
        # Check the slope of each triangle's actual plane in the final mesh.
        seen, worst, count = set(), (0.,0), 0
        for items in self.cells.values():
            for pts, mat, owner in items:
                if mat not in ROAD or owner not in ways:
                    continue
                key = tuple(pts)
                if key in seen:
                    continue
                seen.add(key)
                (x,y,z), (a,b,c), (u,v,w) = pts
                ax,ay,az = a-x,b-y,c-z
                bx,by,bz = u-x,v-y,w-z
                area = abs(ax*bz-az*bx)
                if area < 1.e-9:
                    continue
                grade = math.hypot(ay*bz-az*by, ax*by-ay*bx)/area
                worst = max(worst,(grade,owner))
                count += 1
        check(count > 100, f"{group} incomplete motor surface")
        check(worst[0]<.26, f"{group} steep facet on {worst[1]}, {worst[0]:.2%}")
        print(f"PASS facets {group}, {count} triangles, maximum grade {worst[0]:.2%}, way {worst[1]}")

    def heights(self, x, z):
        hits = []
        for ((u, h, v), (a, y, b), (c, w, d)), mat, owner in self.cells[math.floor(x/12), math.floor(z/12)]:
            det = (a-u)*(d-v) - (b-v)*(c-u)
            if abs(det) < 1e-8:
                continue
            s = ((x-u)*(d-v)-(z-v)*(c-u))/det
            t = ((a-u)*(z-v)-(b-v)*(x-u))/det
            if min(s, t, 1-s-t) >= -1e-6:
                hits.append((h+s*(y-h)+t*(w-h), mat, owner))
        return hits

    def sample(self, way, lateral, step=.5):
        for (x, z), (a, b), width, deck, traffic in self.segments[way]:
            dx, dz = a-x, b-z
            length = math.hypot(dx, dz)
            check(length > .005, f"{way} degenerate segment")
            n = int(length/step)+1
            prev = None
            for i in range(n+1):
                f = i/n
                px = x+dx*f-lateral*width*dz/length
                pz = z+dz*f+lateral*width*dx/length
                hits = self.heights(px, pz)
                line = traffic[7]+f*(traffic[8]-traffic[7])
                road = [(h, m) for h, m, owner in hits if (m in ROAD or m == RAIL)
                        and (not deck or owner == way)]
                # The seam of two quantized surfaces may differ by one float ulp.
                if not road and deck and i in (0, n):
                    road = [(h, m) for h, m, _ in hits if m in ROAD]
                check(road, f"{way} missing surface at {px:.3f}, {pz:.3f}")
                h, mat = min(road, key=lambda pair: abs(pair[0]-line))
                check(abs(h-line) < .25, f"{way} traffic height error {h-line:.3f} m")
                grade = 0 if prev is None else abs(h-prev)*n/length
                yield grade, mat, h, hits
                prev = h

    def through(self):
        main, ramp = THROUGH

        def endpoints(way):
            nodes = collections.defaultdict(list)
            for a, b, _, deck, t in self.segments[way]:
                check(deck, f"{way} missing elevated segment")
                for i, p in enumerate((a, b)):
                    nodes[t[i]].append((*p, t[7+i]))
            return nodes

        m, r = endpoints(main), endpoints(ramp)
        shared = m.keys() & r.keys()
        check(len(shared) == 1, "expected a single side entry on the deck")
        node, = shared
        check(len(m[node]) == 2 and len(r[node]) == 1, f"{node} must be interior to {main}")
        x, z, h = r[node][0]
        for a, b, y in m[node]:
            check(math.dist((a, b, y), (x, z, h)) < .015, f"{node} step {y-h:.3f} m")
        deck = [y for y, mat, owner in self.heights(x, z) if owner in THROUGH and mat in ROAD]
        check(deck and all(abs(y-h) < .02 for y in deck), f"{node} road at mismatched level")
        print(f"PASS through node {node} branches={len(m[node])+len(r[node])} height={h:.3f} m")

        approach = {q for _, _, _, _, t in self.segments[INBOUND] for q in t[:2]}
        check(len(approach & r.keys()) == 1, "slip lane lost its approach")
        samples = list(self.sample(INBOUND, 0, .32))
        steepest = max(i[0] for i in samples)
        check(steepest < .15, f"abrupt join at slip lane {steepest:.2%}")
        for way in RETURNS:
            for a, b, _, _, t in self.segments[way]:
                check(abs(t[7]-t[8]) < .10*math.dist(a, b), f"excessive cross-slope propagated to {way}")
        print(f"PASS slope of inbound slip lane {steepest:.2%}, {len(samples)} samples and two adjacent approaches")

    def sidewalk(self):
        # Both mapped platforms on the bridge specify shelter=no. Their
        # names and posts belong on the elevated sidewalk, not on the
        # stairs or the sloping grass below it.
        for center, owner, post in [((-657.09, -74.58), 109459215, 479839309),
                                    ((-693.03, -89.50), 406001082, 1186349957)]:
            candidates = [s for s in self.stops if math.dist((s[1],s[3]), center)<4]
            check(len(candidates)==1, f"missing or duplicate stop by {center}")
            kind,x,y,z,angle = candidates[0]
            check(kind=='pkxStopPost', f"unwanted shelter by {center}")
            s,c = math.sin(angle),math.cos(angle)
            for across in (-.14, 0, .14):
                support = self.heights(x+c*across,z-s*across)
                check(any(m==28 and n==owner and abs(h-y)<.018 for h,m,n in support),
                      f"stop {center} detached from elevated walk")
            curb = self.heights(x+s*.88,z+c*.88)
            check(any(m in ROAD and .04<y-h<.28 for h,m,n in curb),
                  f"stop not facing its lane {center}")
            glyphs = self.signs[post]
            check(len(glyphs)>4, f"unlabelled post {post}")
            for gx,gy,gz in glyphs:
                offset = (gx-x)*s + (gz-z)*c
                across = (gx-x)*c - (gz-z)*s
                check(.063 < offset < .10 and 2.15 < gy-y < 2.53 and abs(across)<.646,
                      f"name outside the board for {post}")
            print(f"PASS exposed platform by {owner}, labelled post on walk at {y:.2f} m")
        # The ground footway returns along the outside of an elevated
        # sidewalk. Sample only the lower walking surface and its verge.
        lo, hi = max(((a, b) for a, b, _, _, _ in self.segments[WALK_SLOPE]),
                     key=lambda pair: math.dist(*pair))
        length = math.dist(lo, hi)
        dx, dz = (hi[0]-lo[0])/length, (hi[1]-lo[1])/length
        peak = 0
        count = 0
        for step in range(30, 68):
            prev = None
            for i in range(-15, 21):
                u = i * .2
                x, z = lo[0]+step*dx+u*dz, lo[1]+step*dz-u*dx
                heights = [y for y, m, way in self.heights(x, z)
                           if way == WALK_SLOPE or (way == 0 and m >= 0)]
                check(heights, f"missing verge at {x:.2f} {z:.2f}")
                h = min(heights)
                if prev is not None:
                    peak = max(peak, abs(prev-h))
                prev = h
                count += 1
        check(peak < .24, f"stepped verge {peak:.3f} m over .20 m")
        print(f"PASS footway and bank, {count} samples, worst change over .20 m {peak:.3f} m")
        side, = self.segments[WALK_END]
        x, z = side[1]
        landing = [y for y, m, owner in self.heights(x, z) if owner == WALK_END and m == 28]
        check(landing and min(abs(y-side[4][8]) for y in landing)<.03,
              f"sidewalk stopped before mapped landing {WALK_END}")

        # A landing onto a named raised walk, from the top of a stair.
        # The three ways share the OSM node, but the road edge is curved
        # and the opening is offset from the old pedestrian centre line.
        elevated, continuation, spur = WALK_JOIN
        nodes = [set(node for *_, t in self.segments[way] for node in t[:2])
                 for way in WALK_JOIN]
        node, = set.intersection(*nodes)
        a, b, width, deck, t = next(s for s in self.segments[spur] if node in s[-1][:2])
        if t[1] == node:
            a, b = b, a
        l = math.dist(a, b)
        dx, dz = (b[0]-a[0])/l, (b[1]-a[1])/l
        steps = []
        for off in (-.35, 0, .35):
            previous = None
            for i in range(25):
                x = a[0]+i*.05*dx+off*width*dz
                z = a[1]+i*.05*dz-off*width*dx
                h = [y for y, m, way in self.heights(x, z) if m == 28 and way in WALK_JOIN]
                check(h, f"missing side walk at {x:.2f} {z:.2f}")
                if previous is not None:
                    steps.append(abs(max(h)-previous))
                previous = max(h)
        check(max(steps)<.09, f"step at walk entrance {max(steps):.3f} m")
        self.passage(spur, 1.90, barriers=True)
        print(f"PASS walk gate {spur}, peak change over .05 m {max(steps):.3f} m")

        # The DEM is nearly flat under the stair. Count distinct treads
        # on the raised flight, including the first rise from its landing.
        a, b, _, _, t = self.segments[STAIRS][0]
        dx, dz = b[0]-a[0], b[1]-a[1]
        # The recorded road height at the first node can be the top
        # of the first tread. Include the first riser from the base here.
        prev = min(y for y, m, way in self.heights(*a) if m == 28 and way == STAIRS)
        height = t[8]-prev
        check(height > 2.5, "unresolved OSM stair levels")
        levels = []
        for i in range(500):
            f = (i+.5)/500
            h = [y for y, m, way in self.heights(a[0]+f*dx, a[1]+f*dz)
                 if m == 28 and way == STAIRS]
            check(h, f"uncovered stair at {f:.3f}")
            delta = max(h)-prev
            if abs(delta)>.001:
                levels.append(delta)
            prev = max(h)
        check(abs(prev-t[8])<.03, "missing top landing")
        check(levels and min(levels)>.04 and max(levels)<.235,
              f"stair rise outside limits {levels[:5]}")
        print(f"PASS stair {STAIRS}, {len(levels)} rises over {height:.2f} m, "
              f"maximum {max(levels):.3f} m")

        # Sample the actual bottom of the stone section, including the
        # point halfway down the cut where no original node was present.
        seen = set()
        gaps = []
        for cell in self.cells.values():
            for pts, mat, way in cell:
                if mat != -1 or way not in RETAINING:
                    continue
                check(way != RETAINING[1], "indoor barrier built above underpass")
                a, b, top = pts
                if b[::2] != top[::2] or b[1] >= top[1] or (a, b) in seen:
                    continue
                seen.add((a, b))
                for i in range(41):
                    x, y, z = (u+(v-u)*i/40 for u, v in zip(a, b))
                    ground = [h for h, material, _ in self.heights(x, z) if material >= 0]
                    if ground:
                        gaps.append(y-min(ground))
        check(gaps and max(gaps)<.06, f"gap under stone wall {max(gaps, default=-1):.3f} m")
        print(f"PASS retaining wall {len(gaps)} samples, gap {max(0.,max(gaps)):.3f} m")

    def entries(self, group):
        count, samples = 0, 0
        low, high = 1., -1.
        check(set(self.rows)==set(ENTRIES[group]), f"{group} unexpected yield line owners {set(self.rows)^set(ENTRIES[group])}")
        for owner, row in self.rows.items():
            check(len(row)>=3, f"{owner} incomplete yield line")
            count += len(row)
            centres = []
            for a, tip, b in row:
                x, z = (a[0]+b[0])/2, (a[2]+b[2])/2
                centres.append((x,z))
                dx, dz = x-tip[0], z-tip[2]
                check(.605<math.hypot(dx,dz)<.615 and .40<math.dist(a,b)<.51, f"{owner} malformed yield mark")
                # The front of a tooth faces the legal direction of travel.
                ok = False
                for u,v,width,bridge,t in self.segments[owner]:
                    sx,sz = v[0]-u[0], v[1]-u[1]
                    length = math.hypot(sx,sz)
                    if length<.01:
                        continue
                    along = ((x-u[0])*sx+(z-u[1])*sz)/length
                    side = ((z-u[1])*sx-(x-u[0])*sz)/length
                    dot = (dx*sx+dz*sz)/length
                    if -.1<along<length+.1 and abs(side)<width/2 and abs(dot)>.60:
                        if (t[2] & (4 if dot>0 else 8)) and not bridge:
                            if t[2]&12 != 12 or side*dot*(-1 if t[2]&16 else 1)>0:
                                ok = True
                check(ok, f"{owner} yield mark on wrong lane")
                # Different pitch from the generator (1/12), including edges.
                for weights in ((i, j, 16-i-j) for i in range(17) for j in range(17-i)):
                    x,y,z = [sum(w*q[j] for w,q in zip(weights,(a,tip,b)))/sum(weights) for j in (0,1,2)]
                    hits = [y-h for h,m,n in self.heights(x,z) if m in ROAD]
                    check(hits, f"{owner} paint off road")
                    delta = min((d for d in hits if d > -.5), default=-1.)
                    low, high = min(low,delta),max(high,delta)
                    check(.0006<delta<.0046, f"{owner} paint clearance {delta} at {x},{z}")
                    samples += 1
            for center in centres:
                distance = min(math.dist(center,other) for other in centres if other is not center)
                check(.645<distance<.92, f"{owner} duplicated or disconnected yield marks")
        print(f"PASS entries {group}, {len(self.rows)} approaches {count} triangles {samples} samples, lift {low*1000:.2f}..{high*1000:.2f} mm")

    def ring(self, ids):
        entry, leave = collections.Counter(), collections.Counter()
        successor = {}
        for way in ids:
            for _, _, _, _, t in self.segments[way]:
                flags = t[2]
                check(flags & 2048 and flags & 12 in (4, 8), f"{way} roundabout direction")
                a, b = t[:2] if flags & 4 else t[1::-1]
                entry[a] += 1
                leave[b] += 1
                successor[a] = b
        check(entry == leave and set(entry.values()) == {1}, f"{ids[0]} broken circulation")
        node = next(iter(successor))
        visited = set()
        while node not in visited:
            visited.add(node)
            node = successor[node]
        check(len(visited) == len(successor), f"{ids[0]} disjoint cycles")
        samples = [v for way in ids for k in (-.35, 0, .35) for v in self.sample(way, k)]
        peak = max(v[0] for v in samples)
        rail = sum(v[1] == RAIL for v in samples)
        check(peak < .10, f"{ids[0]} abrupt grade {peak:.1%}")
        if 429392816 in ids or 1547406835 in ids:
            check(rail > 0, f"{ids[0]} missing tram rails")
        print(f"PASS ring {ids[0]} ways={len(ids)} samples={len(samples)} rail={rail} grade={peak:.2%}")

    def bank_grade(self, way, center, radius, fractions, limit):
        worst, samples = 0, 0
        for (x, z), (a, b), width, _, traffic in self.segments[way]:
            dx, dz = a-x, b-z
            length = math.hypot(dx, dz)
            steps = max(1, math.ceil(length/.25))
            for fraction in fractions:
                previous = None
                for i in range(steps+1):
                    f = i/steps
                    px, pz = x+f*dx-fraction*width*dz/length, z+f*dz+fraction*width*dx/length
                    if math.hypot(px-center[0], pz-center[1]) > radius:
                        continue
                    line = traffic[7]+f*(traffic[8]-traffic[7])
                    road = [h for h, mat, owner in self.heights(px, pz)
                            if owner > 0 and (mat in ROAD or mat == RAIL)]
                    check(road, f"{way} missing surface at {px:.3f}, {pz:.3f}")
                    y = min(road, key=lambda h: abs(h-line))
                    check(abs(y-line)<.25, f"{way} height error {y-line:.3f} at {px:.3f}, {pz:.3f}")
                    if previous is not None:
                        worst = max(worst, abs(y-previous)*steps/length)
                    previous = y
                    samples += 1
        check(samples>30 and worst<limit, f"{way} {samples} samples, grade {worst:.2%}")
        return worst, samples

    def tram_bridge(self):
        # The mapped outline contains two opposed motor ways, two tram axes
        # and both sidewalks. The skewed bank also cuts across the tram rails.
        x, z = 241.4734, 596.9668
        dx, dz = 269.9709-x, 566.3826-z
        length = math.hypot(dx, dz)
        ux, uz = dx/length, dz/length
        n = 0
        for row in range(1, 84):
            d = row*length/84
            rails = set()
            for col in range(-229, 230):
                side = col*.04
                px, pz = x+d*ux+side*uz, z+d*uz-side*ux
                hits = self.heights(px,pz)
                deck = [(y, owner) for y, m, owner in hits if owner in (*CANAL_CARRIAGEWAYS, *CANAL_WALKS)]
                check(deck, f"open tram median or missing sidewalk at {px:.3f}, {pz:.3f}")
                if abs(side)<6.5:
                    check(any(owner in CANAL_CARRIAGEWAYS for y, owner in deck), "sidewalk intrudes on lanes")
                for y, m, owner in hits:
                    if m == RAIL and owner in (123457157,123457159):
                        check(.009 < y-deck[0][0] < .015, f"rail head offset {y-deck[0][0]:.4f}")
                        rails.add((owner, abs(side)>1.9))
                n += 1
            check(len(rails)==4, f"row {row}: {len(rails)} of four rail heads")
        # A complete deck can still have a transverse trench at the very
        # first road, footway or track section on land. Probe both banks
        # and both sides of each visible rail strip within its head band.
        aprons = heads = 0
        for sign, start, level, tracks in ((-1, 0, 122.715, (-2.575, -.99, .78, 2.365)),
                                            (1, length, 125.01, (-2.63, -1.04, 1.455, 3.04))):
            for d in (.015, .075, .15, .25, .35, .45, .5, .75, 1, 1.25, 1.5, 1.75, 2):
                cx, cz = x+(start+sign*d)*ux, z+(start+sign*d)*uz
                for side in (0, 1.1, 2.65, 4.35, 5.75, 7.15, 8.35, 9.05):
                    for k in (-side, side) if side else (0,):
                        hits = self.heights(cx+k*uz, cz-k*ux)
                        check(any((m in ROAD or m in (12, 28, RAIL)) and abs(h-level)<.28
                                  for h, m, _ in hits), f"missing bank {sign} at {d}, {k}")
                        aprons += 1
                if d <= .75:
                    for side in tracks:
                        for k in (side-.03, side, side+.03):
                            hits = self.heights(cx+k*uz, cz-k*ux)
                            check(any(m == RAIL and owner>0 and abs(h-level)<.10
                                      for h, m, owner in hits), f"broken rail {sign} at {d}, {k}")
                            heads += 1
        # Outside the deck, the two trimmed approach strips overlap a
        # junction fan. Reversed winding used to subtract the road under
        # the four tracks even when both ends of each rail were present.
        median = 0
        for along in range(40, 61):
            for lateral in range(-10, 11):
                px = x+(length+along*.1)*ux+lateral*.1*uz
                pz = z+(length+along*.1)*uz-lateral*.1*ux
                check(any((m in ROAD or m == RAIL) and abs(h-125.1) < .35
                          for h,m,_ in self.heights(px,pz)), f"tram median gap {px:.3f}, {pz:.3f}")
                median += 1
        print(f"PASS tram landings {aprons} apron, {heads} rail and {median} median probes")
        checks = [self.bank_grade(w, (256,582), 38, (-.44,-.35,0,.35,.44), .10)
                  for w in CANAL_CARRIAGEWAYS]
        sides = [self.bank_grade(w, (275.7,560.1) if w != 45444465 else (244,601), 39,
                                 (-.35,0,.35), .15) for w in CANAL_BANK]
        print(f"PASS tram bridge {n} deck points, {sum(c for g,c in checks+sides)} lane points, "
              f"max grade {max(g for g,c in checks):.2%}, approaches {max(g for g,c in sides):.2%}")

    def driveway(self):
        grade, count = self.bank_grade(THROUGH_STREET, (-104.15,964.20), 39,
                                     (-.4,-.2,0,.2,.4), .06)
        self.bank_grade(GARAGE_APRON, (-94.87,970.93), 14, (-.35,0,.35), .25)
        self.bank_grade(UPPER_STREET, (-77,969), 39, (0,), .18)
        runs = [r for r in self.segments[GARAGE] if min(math.hypot(a+94.87,b-970.93)
                                                       for a,b in r[:2]) < .2]
        check(len(runs)==1, "garage entrance lost")
        meters = self.passage(GARAGE, 1.75, runs=runs)
        check(meters>12, "garage cut too short")
        print(f"PASS garage, entrance {meters:.1f} m, {count} through road samples, max grade {grade:.2%}")

    def embankment(self):
        for way in ARCH_DRIVES:
            for a, b, _, deck, t in self.segments[way]:
                check(not deck and not t[3] and not (t[2] & 1024), f"{way} classified underground")
                check(min(t[7:9])>125 and abs(t[8]-t[7])<.55, f"{way} trench at building")
            self.bank_grade(way, (-38, -193), 65, (-.35, 0, .35), .09)
            length = self.passage(way, 2.45, barriers=True)
            check(length>12, f"{way} missing drive under building")
        grade, count = self.bank_grade(ARCH_STREET, (-36, -200), 40, (-.35, 0, .35), .065)
        print(f"PASS two through-drives, {count} embankment samples, peak grade {grade:.2%}")
        for way in (QUAY_LINK, ZEBRAS[0]):
            for a, b, _, _, t in self.segments[way]:
                check(min(t[7:9])>125 and abs(t[8]-t[7])<.33, f"{way} deep pedestrian landing")
        # Narrow triangles crossing a change of camber cannot be checked
        # at the corners alone. Sample interior points of every paint face.
        for way in ZEBRAS:
            gaps, area = [], 0
            for (x,y,z), (a,b,c), (u,v,w) in self.bars[way]:
                area += .5*abs((a-x)*(w-z)-(c-z)*(u-x))
                for i in range(1,8):
                    for j in range(1,8-i):
                        px,pz = x+((a-x)*i+(u-x)*j)/8, z+((c-z)*i+(w-z)*j)/8
                        h = y+((b-y)*i+(v-y)*j)/8
                        surfaces = [e for e,m,_ in self.heights(px,pz)
                                    if (m in ROAD or m in (12,13,14,16,17,18,19,28,29)) and abs(h-e)<1]
                        check(surfaces, f"{way} stripe without pavement")
                        gaps.append((h-max(surfaces))*1000)
            check(gaps and min(gaps)>1.65 and max(gaps)<3.35, f"{way} broken paint")
            if way==ZEBRAS[0]:
                check(abs(area-6)<.01, "three complete white stripes")
            else:
                check(area>13, "lost paint along quay")
            print(f"PASS zebra {way} {area:.3f} m2 over {len(gaps)} points, lift "
                  f"{min(gaps):.2f}..{max(gaps):.2f} mm")

    def rail_exits(self):
        # Crossing falls on the last metres of surface road, just beyond
        # the end node of a rail bridge. Test a strip through the overlap.
        for ramp, deck, overhead in RAIL_EXITS:
            joints = {t[j] for *_, t in self.segments[deck] for j in (0, 1)}
            abutment = [(x, z) for a, b, _, _, t in self.segments[ramp]
                        for i, (x, z) in enumerate((a, b)) if t[i] in joints and t[i] > 0]
            check(len(abutment) == 1, f"{ramp} missing rail abutment")
            (cx, cz), = abutment
            gaps = []
            peak = deviation = 0
            for (x, z), (a, b), width, bridge, t in self.segments[ramp]:
                length = math.hypot(a-x, b-z)
                check(length > .005 and not bridge, f"{ramp} approach")
                n = math.ceil(length/.25)
                for lateral in (0, -.35, .35):
                    prev = None
                    for i in range(n+1):
                        f = i/n
                        px = x+(a-x)*f - lateral*width*(b-z)/length
                        pz = z+(b-z)*f + lateral*width*(a-x)/length
                        if math.hypot(px-cx, pz-cz) > 39:
                            continue
                        line = t[7] + f*(t[8]-t[7])
                        hits = self.heights(px, pz)
                        low = [h for h, m, w in hits if m in ROAD and w != overhead]
                        check(low, f"{ramp} no road below flyover at {px:.2f},{pz:.2f}")
                        h = min(low, key=lambda a: abs(a-line))
                        if prev is not None:
                            peak = max(peak, abs(prev-h)*n/length)
                        prev = h
                        deviation = max(deviation, abs(h-line))
                        gaps.extend(y-h for y, m, w in hits if w == overhead and m in ROAD)
            check(len(gaps) >= 30 and min(gaps) >= 6.1, f"{ramp} clearance under {overhead}")
            check(peak < .115 and deviation < .25, f"{ramp} grade {peak:.1%}, deviation {deviation:.3f}")
            print(f"PASS rail exit {ramp} under {overhead} samples={len(gaps)} "
                  f"gap={min(gaps):.3f} m grade={peak:.2%} traffic={deviation:.3f} m")

    def levels(self):
        # Intersection of the axes, independent of how each deck was split.
        for way in UNDER:
            gaps = []
            for (x, z), (a, b), _, _, top in self.segments[FLYOVER]:
                for (u, v), (c, d), _, _, lower in self.segments[way]:
                    det = (a-x)*(d-v)-(b-z)*(c-u)
                    if abs(det) < 1e-8:
                        continue
                    s = ((u-x)*(d-v)-(v-z)*(c-u))/det
                    t = ((u-x)*(b-z)-(v-z)*(a-x))/det
                    if min(s, t, 1-s, 1-t) < -1e-6:
                        continue
                    check(top[3] > lower[3], f"{way} layer order")
                    hits = self.heights(x+s*(a-x), z+s*(b-z))
                    gaps.extend(y-h for y, _, i in hits for h, _, j in hits if i == FLYOVER and j == way)
            check(gaps and min(gaps) >= 6., f"{way} missing or overlapping decks {gaps}")
            print(f"PASS stacked {FLYOVER}/{way} surface gap={min(gaps):.3f} m")

    def ramps(self, ways, laterals=(0,)):
        for way in ways:
            path = [v for k in laterals for v in self.sample(way, k)]
            peak = max(v[0] for v in path)
            check(peak < .105, f"{way} ramp grade {peak:.2%}")
            print(f"PASS ramp {way} samples={len(path)} grade={peak:.2%}")

    def subway(self):
        # XZ surveyed centre lines in the central fixture. Indoor ways
        # are not streets, so they have no motor traffic segments.
        section = {
            109459219: [(-639.90625,-56.65625),(-651.125,-65.75),(-651.6875,-66.203125)],
            109459217: [(-639.90625,-56.65625),(-639.515625,-56.34375),(-641.640625,-53.703125)],
            1330375800: [(-639.90625,-56.65625),(-637.125,-60.09375)],
            1330375793: [(-649.3125,-67.984375),(-651.125,-65.75)],
            1330375794: [(-651.6875,-66.203125),(-654.953125,-62.171875)]
        }
        exits = {
            110887784: [(-649.3125,-67.984375),(-645.4375,-72.765625),(-650.296875,-76.71875)],
            109459214: [(-654.953125,-62.171875),(-663.328125,-51.65625),
                        (-665.203125,-53.15625),(-651.65625,-69.890625)],
            1330375795: [(-641.640625,-53.703125),(-652.140625,-40.734375)],
            1330375796: [(-637.125,-60.09375),(-624.50,-75.6875)]
        }
        split = {
            143478390: [(-110.375,-685.390625),(-107.171875,-688.453125)],
            827872028: [(-107.171875,-688.453125),(-105.125,-690.40625)],
            827872027: [(-105.125,-690.40625),(-101.25,-694.09375)]
        }
        count = 0
        lowest = 5
        length = 0
        for way, line in {**section, **exits, **split}.items():
            heights = []
            for (x,z), (a,b) in zip(line,line[1:]):
                d = math.hypot(a-x,b-z)
                ux, uz = (a-x)/d, (b-z)/d
                steps = math.ceil(d/.084)
                crossings = []
                for i in range(steps+1):
                    s = .025+(d-.05)*i/steps
                    for k in (-.41, 0, .41):
                        px,pz = x+ux*s-uz*k, z+uz*s+ux*k
                        hits = self.heights(px,pz)
                        # Mitred portal section can be skew to its OSM
                        # axis. In the first 20 cm the landing is shared
                        # with the adjoining indoor floor.
                        portal = way in exits and (x,z)==line[0] and s<.20
                        floor = [y for y,m,n in hits if m==28 and
                                 (n==way or (way in section or portal) and n in section)]
                        check(floor, f"missing passage {way} at {px:.2f},{pz:.2f} {hits[:3]}")
                        h = min(floor)
                        gap = min((y-h for y,m,n in hits if y>h+.20), default=100)
                        check(gap>=2.0, f"{way} headroom {gap:.2f} at {px:.2f},{pz:.2f}")
                        if way in section:
                            lowest=min(lowest,gap)
                            check(2.40<gap<2.77,f"{way} missing vault at {px:.2f},{pz:.2f}, {gap}")
                        if k == 0:
                            crossings.append(h)
                            heights.append(h)
                        count += 1
                if way in section:
                    profile = [0,0,0,-1,0,0,0,crossings[0],crossings[-1]]
                    length += self.passage(way,2.0, runs=[((x,z),(a,b),1.52,True,profile)])
            delta = [y-x for x,y in zip(heights,heights[1:])]
            check(max(map(abs,delta))<.215, f"break in {way} {min(delta):.3f}..{max(delta):.3f}")
            if way in split:
                rises = [v for v in delta if v>.035]
                if way==827872028:
                    check(max(heights)-min(heights)<.015, "slanted landing")
                else:
                    check(len(rises)==13 and max(rises)-min(rises)<.008,
                          f"{way} expected 13 regular steps, got {rises}")
            if way in exits:
                check(heights[-1]-heights[0]>2.5, f"{way} does not reach pavement")
        # Two nearly opposed passageways meet a little off axis.
        # If the inner mitre passes its neighbour the surface doubles
        # back across itself. Rays must hit only one floor elevation.
        for cx,cz in [(-651.40,-65.98),(-639.71,-56.51)]:
            for j in range(-23,24):
                for i in range(-23,24):
                    floor = [y for y,m,n in self.heights(cx+i*.045,cz+j*.045)
                             if m==28 and n in section]
                    if abs(j)+abs(i)<13:
                        check(floor, "hole at underground junction")
                    if floor:
                        check(max(floor)-min(floor)<.004,
                              f"folded floor below {cx},{cz} {floor}")
        # Road, entrance and footway meet within one metre here.
        # The old mesh dropped a metre from one side of the ramp to
        # the other. Sample the full usable width on both sides of
        # the joint, including the street pavement beyond the cut.
        (x,z),(a,b) = exits[1330375796]
        d = math.hypot(a-x,b-z)
        ux, uz = (a-x)/d, (b-z)/d
        fall = []
        last = None
        for i in range(-10,51):
            depths = []
            for v in (-.68,0,.94):
                px,pz = a+ux*(i*.05+.02)-uz*v, b+uz*(i*.05+.02)+ux*v
                foot = [y for y,m,n in self.heights(px,pz) if m==28]
                check(foot, f"ramp pavement missing {px},{pz}")
                depths.append(max(foot))
            fall.append(max(depths)-min(depths))
            if last:
                check(max(abs(h-k) for h,k in zip(last,depths)) < .07,
                      f"step at street exit {i} {depths}")
            last = depths
        check(max(fall)<.10, f"tilted sidewalk at ramp exit {max(fall):.3f} m")
        print(f"PASS landing, {len(fall)} transverse sections, "
              f"max fall over 1.62 m = {max(fall):.3f} m")
        print(f"PASS subway, four exits, {length:.1f} m covered, "
              f"clearance {lowest:.2f} m, 13 + 13 steps and level landing, {count} samples")

    def passage(self, way, height, barriers=False, runs=None):
        # Vertical probes alone cannot detect zero-thickness fences.
        # Intersect every triangle with an inset travelling prism, including
        # the last few metres where the lining overlaps the approach.
        def clip(poly, axis, sign, offset):
            if not poly:
                return []
            result = []
            a = poly[-1]
            da = sign*a[axis]+offset
            for b in poly:
                db = sign*b[axis]+offset
                if (da < 0) != (db < 0):
                    result.append(tuple(u+(v-u)*da/(da-db) for u, v in zip(a, b)))
                if db >= 0:
                    result.append(b)
                a, da = b, db
            return result

        length = 0
        if runs is None:
            runs = self.segments[way]
        for (x, z), (a, b), width, deck, t in runs:
            d = math.hypot(a-x, b-z)
            ux, uz = (a-x)/d, (b-z)/d
            length += d
            if not barriers:
                check(deck and t[3] < 0, "missing tunnel segment")
            half = width*.5-.34
            for key in self.box([x, a], [z, b], width):
                for pts, mat, owner in self.cells[key]:
                    if (owner == way and mat in ROAD) or (barriers and mat >= 0):
                        continue
                    poly = []
                    for px, py, pz in pts:
                        s = (px-x)*ux+(pz-z)*uz
                        h = py-t[7]-(t[8]-t[7])*s/d
                        poly.append((s, (px-x)*uz-(pz-z)*ux, h))
                    for axis, sign, limit in ((0, 1, -.02), (0, -1, d-.02), (1, 1, half),
                                              (1, -1, half), (2, 1, -.25), (2, -1, height)):
                        poly = clip(poly, axis, sign, limit)
                        if not poly:
                            break
                    check(not poly, f"{way} obstructed by {owner} material={mat} at {poly[:1]}")
        return length

    def clearance(self):
        length = self.passage(BORE, 4.8)
        count = sum(1 for k in (-.4, 0, .4) for _ in self.sample(BORE, k))
        print(f"PASS tunnel {BORE} clear height 4.80 m over {length:.1f} m, road samples={count}")

    def bank_paths(self):
        # The public sidewalk shares the river bridge. Its first short
        # section meets two narrower ways that must inherit its grade.
        _, approach, branch = BANK_PATHS
        join = 4176343929
        worst = samples = 0
        for (x,z),(a,b),width,_,t in self.segments[approach]+self.segments[branch]:
            if join not in t[:2]:
                continue
            if join == t[0]:
                x,z,a,b = a,b,x,z
            length = math.hypot(a-x,b-z)
            ux,uz = (a-x)/length,(b-z)/length
            count = int(min(length,4)*10)
            for k in (-.26,0,.26):
                prev = None
                for i in range(count):
                    px,pz = a-i*.1*ux+k*width*uz, b-i*.1*uz-k*width*ux
                    levels = [y for y,m,owner in self.heights(px,pz) if m == 28 or
                              (m == 12 and owner == ROAD_LANDING_OWNER)]
                    check(levels, f"missing sidewalk {px:.3f}, {pz:.3f}")
                    h = max(levels)
                    if prev is not None:
                        worst = max(worst, abs(h-prev)*10)
                    samples += 1
                    prev = h
        check(samples>250 and worst<.18, f"bank paths {samples} samples, grade {worst:.2%}")
        # A vertical curb can be missing even when every vertical
        # ground probe hits pavement. Cast horizontally through the
        # taper at several heights, just beyond the end of the deck.
        rays = 0
        for i in range(1,10):
            t = i*.1
            x = 70.370 + (71.449-70.370)*t
            for y in (21.08,21.125,21.16):
                py = y + (21.006-y)*t
                hit = False
                for pts,m,owner in self.cells[math.floor(x/12),math.floor(-1177/12)]:
                    if m != 12 or owner != approach:
                        continue
                    (u,h,z),(a,b,v),(c,d,w) = pts
                    det = (a-u)*(d-h)-(b-h)*(c-u)
                    if abs(det)<1e-8:
                        continue
                    s = ((x-u)*(d-h)-(py-h)*(c-u))/det
                    r = ((a-u)*(py-h)-(b-h)*(x-u))/det
                    if min(s,r,1-s-r)>=-1e-5 and abs(z+s*(v-z)+r*(w-z)+1177)<.3:
                        hit = True
                        break
                check(hit, f"open bank curb at {x:.3f}, y={py:.3f}")
                rays += 1
        # At a skewed fork the asphalt and paving stones may meet once
        # on each transect. A material that changes and changes back
        # inside the landing reveals a triangular fragment of the fan.
        transitions = 0
        for row in range(14):
            previous = changes = 0
            for col in range(33):
                x,z = 71.0+col*.05, -1172.5+row*.1
                hits = [(h,owner) for h,m,owner in self.heights(x,z) if m == 28]
                check(hits, f"paving gap at {x:.2f},{z:.2f}")
                owner = max(hits)[1]
                check(owner in (approach,branch), f"unexpected bank path {owner}")
                if previous and previous != owner:
                    changes += 1
                previous = owner
            check(changes<=1, f"fragmented paving at z={z:.2f}, changes={changes}")
            transitions += changes
        check(transitions>=2, "paving boundary missing")
        print(f"PASS bridge sidewalk {samples} points, steepest 10 cm sample {worst:.2%}, "
              f"{rays} curb rays, 462 material probes")

    def tunnel(self):
        for first, second in TUNNELS:
            ends = {}
            for way in (first, second):
                path = list(self.sample(way, 0))
                check(max(v[0] for v in path) < .10, f"{way} abrupt change inside tunnel")
                ends[way] = {}
                for _, _, _, deck, t in self.segments[way]:
                    check(deck and t[3] < 0 and t[2] & 4096, f"{way} missing tunnel level")
                    ends[way][t[0]] = t[7]
                    ends[way][t[1]] = t[8]
            joint, = set(ends[first]) & set(ends[second])
            check(abs(ends[first][joint]-ends[second][joint]) < .01, f"{first} height mismatch in bore")
            print(f"PASS tunnel {first}/{second} shared node {joint}")
        for way in TUNNEL_APPROACHES:
            path = list(self.sample(way, 0))
            peak = max(q[0] for q in path)
            check(peak < .17, f"{way} tunnel approach has a step {peak:.2%}")
            print(f"PASS approach {way} samples={len(path)} grade={peak:.2%}")

    def interchange(self):
        self.ramps(RAMPS)
        for way, (material, minimum) in BRIDGES.items():
            gaps = []
            for n in range(-9, 10):
                for _, _, deck, hits in self.sample(way, .05*n, .3):
                    gaps.extend(deck-h for h, m, owner in hits if m == material and owner != way)
            check(len(gaps) > 40 and min(gaps) >= minimum, f"{way} lower clearance {min(gaps, default=None)}")
            print(f"PASS deck {way} samples={len(gaps)} surface gap={min(gaps):.3f} m")
        (x, z), (a, b), *_ = self.segments[295383893][0]
        axis = (x+a)*.5
        spans = [t for t in self.cables if min(p[0] for p in t) < axis < max(p[0] for p in t)
                 and abs(sum(p[2] for p in t)/3-(z+b)*.5) < 5]
        check(spans, "no contact line below road bridge")
        for tri in spans:
            for p, q in zip(tri, tri[1:]+tri[:1]):
                if (p[0]-axis)*(q[0]-axis) >= 0:
                    continue
                f = (axis-p[0])/(q[0]-p[0])
                y, north = p[1]+(q[1]-p[1])*f, p[2]+(q[2]-p[2])*f
                hits = self.heights(axis, north)
                track = next(h for h, m, _ in hits if m == RAIL)
                deck = next(h for h, _, owner in hits if owner == 295383893)
                check(track+5.25 < y < deck-1.10, "wire outside usable space under bridge")
        print("PASS contact line")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("groups", nargs="*")
    parser.add_argument("--generate", type=Path)
    parser.add_argument("--cache", type=Path)
    args = parser.parse_args()
    groups = args.groups or DEFAULT_GROUPS
    if set(groups)-TILES.keys() or bool(args.generate) != bool(args.cache):
        parser.error("Choose groups from " + ", ".join(TILES) + ". Use --generate and --cache together.")
    verify_traffic_format()
    if args.generate:
        if not args.cache.is_dir() or not args.generate.is_file():
            parser.error("Provide a generator executable and an existing private cache")
        args.directory.mkdir(parents=True, exist_ok=False)
    for group in groups:
        files = []
        for x, y in TILES[group]:
            file = args.directory / f"{x}-{y}.o3dt"
            if args.generate:
                env = dict(os.environ, REZVIVO_OFFLINE="1", REZVIVO_TEST_NO_UPLOAD="1",
                           REZVIVO_TEST_NO_HARDWARE="1",
                           REZVIVO_TILE_KNOWLEDGE_ROOT=str((args.directory / "probe-data").resolve()))
                subprocess.run([str(args.generate.resolve()), "--generate", str(args.cache.resolve()),
                                str(x), str(y), str(file.resolve())], check=True, env=env)
            files.append(file)
        if group == "karpinsk":
            probe = Survey(files, list(BRIDGES)+list(RAMPS)+[136452129])
            probe.interchange()
            probe.facets(group, {*RAMPS, 136452129})
        elif group == "petersburg":
            targets = [w for pair in TUNNELS for w in pair] + list(TUNNEL_APPROACHES)
            probe = Survey(files, targets + list(BANK_PATHS))
            probe.tunnel()
            probe.bank_paths()
        else:
            targets = [way for ring in RINGS.get(group, ()) for way in ring]
            targets.extend(LINKS.get(group, ()))
            targets.extend(ENTRIES.get(group, ()))
            if group == "tal":
                targets.extend([FLYOVER, BORE, *UNDER])
            if group == "central":
                targets.extend((*CANAL_CARRIAGEWAYS, *CANAL_WALKS, *CANAL_BANK,
                                GARAGE, GARAGE_APRON, THROUGH_STREET, UPPER_STREET,
                                *ARCH_DRIVES, ARCH_STREET, QUAY_LINK, *ZEBRAS))
                targets.extend((*THROUGH, INBOUND, *RETURNS, WALK_SLOPE, WALK_END, *WALK_JOIN, STAIRS))
            if group == "east":
                targets.extend(way for pair in RAIL_EXITS for way in pair)
            probe = Survey(files, targets)
            if group == "east":
                probe.rail_exits()
            if group == "central":
                probe.through()
                probe.sidewalk()
                probe.subway()
                probe.tram_bridge()
                probe.driveway()
                probe.embankment()
            if group == "tal":
                probe.splitters()
                probe.levels()
                probe.clearance()
            if group in LINKS:
                lateral = (-.35, 0, .35) if group == "valencia" else (0,)
                probe.ramps(LINKS[group], lateral)
            if group in ENTRIES:
                probe.entries(group)
                probe.facets(group, {q for ring in RINGS[group] for q in ring} | set(ENTRIES[group]))
            for ring in RINGS.get(group, ()):
                probe.ring(ring)


if __name__ == "__main__":
    main()
