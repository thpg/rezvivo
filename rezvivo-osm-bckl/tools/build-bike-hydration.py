"""Build the detachable REZVIVO water bottle and right-entry cage.

Run with Python and numpy. Models share one local frame. The centre of the
bottle base is (0,0,0), +Y points to the valve and +X toward the frame tube.
The modelling measurements below are millimetres. GLB output is in metres.
"""
from pathlib import Path
import argparse
import json
import struct
import numpy as np


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-10)


def tint(rgb):
    return np.power(np.array([int(rgb[i:i+2],16) for i in (0,2,4)])/255., 2.2)


ICE = tint('69dbea')
TEAL = tint('0795ab')
DARK = tint('172c3c')
GRAPHITE = tint('243d50')
SILVER = tint('c6d5dc')
PALE = tint('f1f8f6')
BLACK = tint('0c1a25')


class Surface:
    def __init__(self, name, transparent=False):
        self.name = name
        self.translucent = transparent
        self.positions, self.colors, self.faces = [], [], []

    def section(self, pts, color):
        offset = len(self.positions)
        self.positions.extend(pts)
        self.colors.extend(np.broadcast_to(color, (len(pts), 3)))
        return np.arange(offset,offset+len(pts))

    def strip(self, a, b):
        for i in range(-1,len(a)-1):
            self.faces.extend(((a[i],a[i+1],b[i+1]), (a[i],b[i+1],b[i])))

    def disk(self, ids, reverse=False):
        if reverse:
            ids = ids[::-1]
        for i in range(1,len(ids)-1):
            self.faces.append((ids[0], ids[i], ids[i+1]))

    def revolve(self, profile, n, bottom=True, top=True, ribbing=0):
        """Profile of (height, radius, colour). Clockwise in the XZ plane."""
        theta = np.arange(n)*(np.pi*2/n)
        rows = []
        for y,r,color in profile:
            rad = np.full(n,float(r))
            cols = np.tile(color, (n,1))
            if ribbing:
                rad[::2] += ribbing
                cols[::2] *= 1.16
            pts = np.stack((rad*np.cos(theta),np.full(n,y),-rad*np.sin(theta)),axis=1)
            rows.append(self.section(pts,cols))
        if bottom:
            self.disk(rows[0],True)
        if top:
            self.disk(rows[-1])
        for a,b in zip(rows,rows[1:]):
            self.strip(a,b)

    def sweep(self, path, color, size, sides=8, up=None, trim=None):
        """Flattened tubing with rounded corners along the support struts."""
        path = np.asarray(path,float)
        if len(path)>2 and sides>4:
            path = np.concatenate((path[:1],np.stack((.75*path[:-1]+.25*path[1:],
                            .25*path[:-1]+.75*path[1:]),axis=1).reshape(-1,3),path[-1:]))
        radii = np.broadcast_to(size,(len(path),2))
        along = unit(np.gradient(path,axis=0))
        guide = np.broadcast_to(up,(len(path),3)) if up is not None else unit(path*[1,0,1])
        v = unit(np.cross(along,guide))
        u = unit(np.cross(v,along))
        theta = np.arange(sides)*np.pi*2/sides + np.pi/sides
        shape = np.stack((np.cos(theta),np.sin(theta)),axis=1)
        shape = np.sign(shape)*abs(shape)**.55
        prev = None
        for i,p in enumerate(path):
            ring = (p+shape[:,0:1]*u[i]*radii[i,0]+shape[:,1:]*v[i]*radii[i,1])
            colors = np.tile(color,(sides,1))
            if trim is not None:
                colors[shape[:,1]>.8] = trim
            row = self.section(ring,colors)
            if prev is None:
                self.disk(row,True)
            else:
                self.strip(prev,row)
            prev = row
        self.disk(prev)

    def decoration(self, points, side, color, radius=37.16):
        # Clip to narrow vertical strips before wrapping. A single flat
        # triangle across an entire letter cuts through the curved shell.
        def half(poly, cut, sign):
            out = []
            for i, p in enumerate(poly):
                q = poly[i-1]
                a, b = sign*(p[0]-cut), sign*(q[0]-cut)
                if a*b < 0:
                    out.append(q+(p-q)*(b/(b-a)))
                if a >= 0:
                    out.append(p)
            return out
        points = np.asarray(points, dtype=float)
        start, end = points[:,0].min(), points[:,0].max()
        cuts = np.linspace(start,end,1+int(np.ceil((end-start)/4.)))
        for x0,x1 in zip(cuts,cuts[1:]):
            poly = half(half(points,x0,1),x1,-1)
            if len(poly)<3:
                continue
            t,h = np.asarray(poly).T
            a = side*t/radius
            pts = np.column_stack((radius*np.sin(a),h,side*radius*np.cos(a)))
            ids = self.section(pts,color)
            self.disk(ids, np.dot(t,np.roll(h,-1)) < np.dot(h,np.roll(t,-1)))

    def arrays(self):
        points = np.array(self.positions)*.001
        tri = np.asarray(self.faces,int)
        a,b,c = (points[t] for t in tri.T)
        cross = np.cross(b-a,c-a)
        if np.linalg.norm(cross,axis=1).min() < 1.e-11:
            raise ValueError('Degenerate face in '+self.name)
        # Angle-weighted normals keep bevels round even at triangulated caps.
        normal = np.zeros_like(points)
        for k in range(3):
            i,j,h = np.roll(tri,-k,axis=1).T
            dot = (unit(points[j]-points[i])*unit(points[h]-points[i])).sum(1)
            np.add.at(normal,i,unit(cross)*np.arccos(np.clip(dot,-1,1))[:,None])
        if np.linalg.norm(normal,axis=1).min()<1.e-4:
            raise ValueError('Invalid normal in '+self.name)
        return points, unit(normal), np.clip(self.colors,0.,1.), tri.ravel()


def save(path, name, parts, extras):
    doc = dict(asset=dict(version='2.0', generator='REZVIVO bike accessories'),
        scene=0, scenes=[dict(nodes=[0])], nodes=[dict(name=name,mesh=0)],
        materials=[], meshes=[dict(name=name,primitives=[],extras=extras)],
        accessors=[], bufferViews=[],buffers=[])
    blob = bytearray()

    def attr(arr, ctype, form, target, bounds=False):
        data = np.asarray(arr,'<f4' if ctype==5126 else '<u2')
        ix = len(doc['bufferViews'])
        doc['bufferViews'].append(dict(buffer=0,byteOffset=len(blob),
            byteLength=data.nbytes,target=target))
        blob.extend(data.tobytes())
        blob.extend(bytes((-len(blob))%4))
        acc = dict(bufferView=ix,componentType=ctype,type=form,count=len(arr))
        if bounds:
            acc.update(min=data.min(0).tolist(),max=data.max(0).tolist())
        doc['accessors'].append(acc)
        return len(doc['accessors'])-1
    for part in parts:
        pos,nrm,col,indices = part.arrays()
        assert len(pos)<65536
        m = dict(name=part.name,pbrMetallicRoughness=dict(
            metallicFactor=.02 if part.translucent else .13,
            roughnessFactor=.31 if part.translucent else .48))
        if part.translucent:
            m.update(alphaMode='BLEND',doubleSided=False)
            m['pbrMetallicRoughness']['baseColorFactor']=[1.,1.,1.,.62]
        verts = dict(POSITION=attr(pos,5126,'VEC3',34962,True),
            NORMAL=attr(nrm,5126,'VEC3',34962),COLOR_0=attr(col,5126,'VEC3',34962))
        doc['meshes'][0]['primitives'].append(dict(attributes=verts,
            indices=attr(indices,5123,'SCALAR',34963),material=len(doc['materials'])))
        doc['materials'].append(m)
    doc['buffers'].append(dict(byteLength=len(blob)))
    meta = json.dumps(doc,separators=(',',':')).encode('utf-8')
    meta += b' '*((-len(meta))%4)
    path.write_bytes(struct.pack('<4sIIII',b'glTF',2,28+len(meta)+len(blob),len(meta),0x4e4f534a)+
        meta+struct.pack('<II',len(blob),0x004e4942)+blob)
    print(path.name,len(blob),'bytes',sum(len(p.faces) for p in parts),'triangles')


def bottle(path, low):
    shell = Surface('Frosted turquoise plastic',True)
    hard = Surface('Valve and grip')
    water,clear,bottom = map(tint,['55b6cf','bce8eb','358eae'])
    if low:
        shell.revolve([(0,33,bottom),(6,37,water),(91,37,water),(111,31,clear),
                       (137,34,clear),(146,31,clear)],10)
        hard.revolve([(145,34,DARK),(154,34,GRAPHITE),(160,13,DARK),
                      (185,8,TEAL)],10)
    else:
        shell.revolve([
            (0,30,bottom),(1,34,TEAL),(3,36,water),(6,36.8,bottom),(9,37,water),
            (17,37,water),(19,36.4,water),(21,37,water),
            (86,37,water),(92,36.8,clear),(98,35,clear),
            (104,31.7,water),(109,31,clear),(118,31.4,clear),
            (125,33,clear),(130,35,clear),(135,35.6,water),(142,34,clear),
            (147,30,clear)],32)
        hard.revolve([(143,32.8,BLACK),(144,34.4,GRAPHITE),(145.7,34.4,DARK),
                      (146.1,34.6,TEAL),(148.3,34.6,ICE),(149,34.5,DARK),
                      (150,34.2,DARK)],32,top=False)
        hard.revolve([(149.6,34.1,DARK),(153.7,33.9,GRAPHITE)],64,False,False,.55)
        hard.revolve([(153.4,34,GRAPHITE),(154,34.3,DARK),(155,33.0,DARK),
                       (156.2,29,GRAPHITE),(157.6,23,DARK),(160.5,15,DARK),
                       (164,12,GRAPHITE),(166,12,BLACK),(167,10,TEAL)],
                      32,False,False)
        hard.revolve([(166,9,BLACK),(167,9.5,ICE),(177,7.8,TEAL),
                       (178,8.5,BLACK),(179,10,BLACK),(183,10,GRAPHITE),
                       (185,8.8,DARK),(185,5,BLACK),(182,4.5,BLACK)],20,False)
        # Grip ribs and a two-colour monogram on both sides.
        for h in (108,113,118):
            r = 31.7+.3*(h==118)
            hard.revolve([(h-.65,r-.65,TEAL),(h-.15,r,ICE),(h+.65,r-.45,TEAL)],24,False,False)
        for side in (-1,1):
            hard.decoration([(-16,77),(-8,77),(0,56),(-4,46)],side,DARK)
            hard.decoration([(-3,46),(1,56),(11,77),(19,77),(5,46)],side,PALE)
            hard.decoration([(1,77),(8,77),(0,60),(-3,68)],side,TEAL)
            for i,h in enumerate(range(28,85,7)):
                w = 9 if i%2==0 else 5
                hard.decoration([(-37,h),(-37+w,h),(-37+w,h+1.3),(-37,h+1.3)],side,PALE)
    save(path,'Water bottle',[hard,shell],dict(axis='+Y',valve_m=[0,.185,0],diameter_m=.074))


def cage(path, low):
    p = Surface('Graphite cage')
    sides = 4 if low else 8
    # Move the mounting rail 32 mm down relative to the bottle floor.
    # This leaves room for the little finger below the neck. As in
    # BikeHydration.pas, the bosses enter the tube by 1.5 mm.
    plane = 37 + 14.5 + 1.5
    bolts = (20 - 32, 84 - 32)
    p.sweep([[46.5,-19,0],[46.5,60,0]],GRAPHITE,(2.75,10),sides,up=[1,0,0])
    p.sweep([[46.5,14,0],[46,1,0],[39,-3.1,0],[12,-3.1,0],[-13,-3.1,0],
             [-38,-3.1,0],[-42,7,0],[-41,14,0]],DARK,(10,3.2),sides,up=[0,0,1])
    # Support the full height of the rail without obstructing the
    # fasteners or the right-hand opening.
    p.sweep([[46,44,0],[40.5,37,0],[40.5,21,0],[46,16,0]],
            GRAPHITE,(7,2.7),sides,up=[0,0,1],trim=TEAL)
    p.sweep([[46,10,0],[41,9,6],[39,6,16],[35,4,24],[28,2,31],[22,1,36]],
            GRAPHITE,(3.2,3.8),sides,trim=TEAL)
    if low:
        p.sweep([[46,10,0],[41,10,-8],[30,20,-30],[-1,27,-43],[-35,44,-22],
                 [-41,64,-2],[-39,100,-6],[-34,108,-1]],DARK,(3.4,6),4)
        p.sweep([[-41,11,0],[-41,65,-2]],DARK,(3,6),4)
    else:
        p.sweep([[46,9,-4],[42,9,-6],[39,12,-16],[29,17,-31],[9,21,-40],
                 [-10,26,-40],[-29,36,-30],[-39,49,-16],[-41,60,-4],
                 [-41,80,2],[-42,95,6],[-37.6,108,5],[-34.6,112,3]],
                 GRAPHITE,(2.9,6.6),sides,trim=TEAL)
        p.sweep([[41,31,-5],[37,34,-21],[21.5,37,-36],[3,40,-42],
                 [-16,46,-38],[-36,54,-22],[-41,60,-4]],DARK,(3.1,5.5),sides)
        p.sweep([[-41,11,0],[-41,29,-2],[-41,52,-3],[-41,70,-1]],
                 DARK,(2.9,5.5),sides)
        p.sweep([[-41,66,2],[-41,85,5],[-41,99,9],[-37.5,110,7]],
                 TEAL,(2.65,3.8),sides,trim=ICE)
    # Keep both bosses at the low detail level so the rail still sits
    # on the tube. Only the socket relief disappears with distance.
    for y in bolts:
        p.sweep([[48,y,0],[plane,y,0]],DARK,(7.3,7.3),4 if low else 10,up=[0,1,0])
        if not low:
            p.sweep([[44.5,y,0],[42,y,0]],SILVER,(5,5),12,up=[0,1,0])
            p.sweep([[42.2,y,0],[41.7,y,0]],BLACK,(2,2),6,up=[0,1,0])
    save(path,'Right-entry bottle cage',[p],dict(mount_plane_x_m=plane/1000,
        mounting_holes_m=[[plane/1000,y/1000,0] for y in bolts],entry='+Z'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    target=parser.parse_args().output
    target.mkdir(parents=True,exist_ok=True)
    for coarse in (False,True):
        suffix='-low.glb' if coarse else '.glb'
        bottle(target/('water-bottle'+suffix),coarse)
        cage(target/('bottle-cage'+suffix),coarse)
