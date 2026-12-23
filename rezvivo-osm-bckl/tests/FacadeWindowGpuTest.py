"""Off-screen checks of the assembled facade shader on a real OpenGL context."""
from pathlib import Path
import numpy as np
import moderngl as gl
import sys
import argparse
import tempfile
import subprocess


class Wall:
    def __init__(self, src, size=448):
        self.size = size
        self.ctx = c = gl.create_standalone_context(require=330)
        self.fb = c.simple_framebuffer((size,size),components=4,dtype='f4')
        self.fb.use()
        vs = (src / 'material-composite.vert').read_text('utf-8-sig')
        vs = vs.split('attribute vec3 testPosition;')[0] + """
varying vec2 world;
uniform vec2 pixelSize;
uniform float testOffset, testPerspective;
void main(){
    vec2 p=vec2(2.*float((gl_VertexID << 1) & 2)-1.,2.*float(gl_VertexID & 2)-1.);
    world=p*.5*pixelSize+vec2(testOffset*pixelSize.x,0.);
    PLUG_vertex_object_space(vec4(world,0.,1.),vec3(0.,0.,1.));
    gl_Position=vec4(p,0.,1.)/(1.-testPerspective*(p.x+.41*p.y));
}
"""
        fs = (src / 'material-composite.frag').read_text('utf-8-sig')
        fs = fs.rsplit('void main()',1)[0] + """
varying vec2 world;
uniform vec3 testEye;
uniform int testMode;
void main(){
    bldEvaluate(testEye-vec3(world,0.));
    if(testMode==0) gl_FragColor=rzBldRequest;
    if(testMode==1) gl_FragColor=vec4(bldEnvironment,bldWindowLight.r);
    if(testMode==2) gl_FragColor=vec4(bldAlbedo,bldCavity);
    if(testMode==3) gl_FragColor=vec4(bldNormal,bldRoughness);
    if(testMode==4) gl_FragColor=vec4(bldReflectedGlass(vec3(.17,.18,.19)),1.);
}
"""
        # CGE similarly translates GLSL varying qualifiers for a modern context.
        vs = vs.replace('varying ', 'out ').replace('attribute ', 'in ')
        fs = fs.replace('varying ', 'in ')
        self.p = p = c.program(vertex_shader=vs,fragment_shader=fs)
        self.buf = c.buffer(reserve=3*10*4)
        self.mesh = c.vertex_array(p,[(self.buf,'1f 2f 3f 4f','materialId','bldUV','bldNormal','bldInfo')])
        self.textures = []
        # The same flat colour and deliberately non-flat normals everywhere.
        # Frame and glass must no longer carry the masonry normal through them.
        for n,(name,texel) in enumerate([('u_bld_atlas',[210,198,177,255]),
                ('u_bld_normal_atlas',[173,136,250,255]), ('u_bld_mask_atlas',[179]*4),
                ('u_bld_glow_atlas',[0]*4), ('rz_reflection',[0,0,0,0])]):
            if name in p:
                t = c.texture((1,1),4,bytes(texel))
                self.textures.append(t)
                t.use(n)
                p[name].value = n
        for key,val in {'pixelSize':(3.2,3.0),'u_bld_grid_cols':1,'u_bld_grid_rows':1,
                         'u_bld_reflect_strength':1.,'u_bld_window_tilt':.006,
                         'u_sky_zenith':(.42,.52,.78),'u_sky_horizon':(.70,.80,.85),
                         'u_sky_ground':(.28,.29,.26),'gc_SunDirToward':(.0,.8,.6)}.items():
            if key in p:
                p[key].value = val
        if 'castle_ModelMatrix' in p:
            p['castle_ModelMatrix'].write(np.eye(4,dtype='f4').tobytes())
        p['u_bld_fallback_rgb'].write(np.tile(np.array([.56,.54,.51],dtype='f4'),16).tobytes())
        p['u_bld_window_patterns'].write(np.tile(np.array([2.,2.,0.,0.],dtype='f4'),8).tobytes())

    def draw(self,mode=0,turn=0.,height=0.,distance=7.,night=0.,capture=False,
             seed=15345.,key=196128.,base=0.,step=3.,v=1.,material=4,offset=0.,storey=0.):
        p = self.p
        p['testOffset'].value = offset/self.size
        p['testMode'].value = mode
        p['testEye'].value = (turn,height,distance)
        p['rz_daylight'].value = (0.,0.,night,0.)
        p['rz_capture'].value = float(capture)
        attrs = np.asarray([[material,x+offset/self.size,storey+v*y,0.,0.,1.,base+step*y,9.-base-step*y,seed,key]
                            for x,y in ((0,0),(2,0),(0,2))],dtype='f4')
        self.buf.write(attrs.tobytes())
        self.fb.clear(0,0,0,0)
        self.mesh.render(vertices=3)
        result = np.frombuffer(self.fb.read(components=4,dtype='f4'),dtype='f4').reshape(self.size,self.size,4)
        assert np.isfinite(result).all()
        return result


def check(src):
    w = Wall(src)
    width = w.size
    centres = []
    coverage = []
    for x in (-7.,0.,7.):
        # The primary pass and the reflection capture have to agree even
        # at a grazing angle where one jamb hides part of the window.
        primary = w.draw(turn=x)
        capture = w.draw(turn=x,capture=True)
        assert np.max(abs(primary-capture)) < 1e-4
        a = primary[...,3]
        assert a.min() >= 0. and a.max() <= 1. and .11 < a.mean() < .19
        centres.append(np.average(np.arange(width)+.5,weights=a.sum(0))/width)
        coverage.append(float(a.mean()))
    assert .46 < centres[0] < .488 and .512 < centres[2] < .54, centres
    assert abs(centres[1]-.5) < .001 and abs(centres[0]+centres[2]-1.) < .001
    assert max(coverage[0],coverage[2]) < coverage[1]-.005
    print('PASS capture, recessed sash and reduced area at 45 degrees',
          np.round(centres,4),np.round(coverage,4))
    # A horizontal wall perturbation stays on the wall. It should not be
    # read back where the original texture was overwritten by a wide frame.
    nx = w.draw(3)[...,0]
    assert np.abs(nx[130:310,130:142]).max() < .001
    assert np.abs(nx[130:310,90:112]).min() > .1
    assert w.draw(0,key=196608.+51)[...,3].max() < .001
    print('PASS frame normals and opaque entrance')
    day = w.draw(1)
    assert day[...,3].max() == 0.
    assert np.min(day[:,:,:3]) >= 0. and np.max(day[:,:,:3]) < .85
    heights = []
    for i in range(12):
        room = w.draw(1,night=1.,key=131072.+i)
        mask = w.draw(0,key=131072.+i)[...,3]
        assert np.all(room[...,3] <= mask+.0001)
        heights.append(room[...,3].max())
    assert min(heights) == 0. and .5 < max(heights) <= 1.
    assert np.max(abs(w.draw(1)-day)) < 1e-5
    print('PASS daylight, lit and dark rooms, no emission outside glass')
    # Half-resolution reflection over a synthetic bright sky and a dark
    # one-texel cornice. An empty centre must never acquire a second pane.
    c, p = w.ctx, w.p
    s = width//2
    tex = c.texture((s,s),4,dtype='f4')
    tex.filter = gl.LINEAR,gl.LINEAR
    tex.use(5)
    p['rz_reflection'].value=5
    p['rz_view'].value=(0.,0.,float(width),float(width))
    p['rz_available'].value=1.
    hit=np.full((s,s,4),[.8,.7,.6,1.],dtype='f4')
    hit[s//2,:,:3]=0.
    hit[:,:30,:]=0.
    tex.write(hit.tobytes())
    sky=[.17,.18,.19]
    filtered=w.draw(4)[...,:3]
    assert np.allclose(filtered[:,:59],sky)
    assert np.allclose(filtered[12:22,80:101],[.8,.7,.6])
    assert .41 < filtered[width//2,120,0] < .67
    assert np.allclose(w.draw(4,capture=True)[...,:3],sky)
    p['rz_available'].value=0.
    assert np.allclose(w.draw(4)[...,:3],sky)
    print('PASS half-resolution glass, missing hits, disabled and capture paths')
    # Both a normal foundation and a fully collapsed UV occur in tile data.
    for span in (0.,.18):
        settings = dict(key=0.,base=-3.,v=span)
        foundation = w.draw(2,**settings)[...,:3]
        assert w.draw(0,**settings)[...,3].max() == 0.
        assert w.draw(1,night=1.,**settings).max() == 0.
        assert .006 < foundation.mean() < .27
        assert np.std(foundation[94:380,:,0],axis=1).mean() > .002
        # No visible sliding from derivative-reconstructed metric lengths.
        other = w.draw(2,turn=.015625,**settings)[...,:3]
        assert np.max(abs(foundation-other)) < .001
    print('PASS plinth with clamped and zero UV spans on',w.ctx.info['GL_RENDERER'])


def check_motion(src):
    """Shift the material by half a pixel on a plane without window edges."""
    w = Wall(src, size=320)
    w.p['u_bld_cell_inset'].value = 8/512

    def phase(mode, material, width=3.2, height=3.):
        w.p['pixelSize'].value = width, height
        # The crop is inside solid paint and clear of frames, belts and sills.
        # Sample the second storey both in metres and in facade UV.
        # Row zero carries the darker street-level finish.
        a, b = [w.draw(mode, material=material, base=3., step=height,
                       storey=1. if material >= 12 or material < 6 else 0.,
                       offset=shift)[54:270,15:68,0] for shift in (0., .5)]
        residual = (a[:,:-1]+a[:,1:])*.5 - b[:,:-1]
        return residual.std(), a.std(), np.diff(a,axis=1).std(), a.mean()

    coat = phase(2, 13)
    close = phase(2, 13, 1., 1.)
    brick = phase(2, 4)
    # Bound the interpolation error without allowing a flat replacement.
    assert coat[0] < .003 and .030 < coat[1] < .055 and .61 < coat[3] < .71, coat
    assert close[2] > .008 and close[2] > coat[2]*1.3, (close, coat)
    assert brick[0] < .0075 and brick[1] > .04, brick

    # A grain smaller than one pixel must not switch a whole mineral patch
    # on the foundation. Both ordinary and collapsed skirt UVs occur.
    w.p['pixelSize'].value = 2.56, .51
    for v in (0., .15):
        a,b = [w.draw(2,material=13,key=0.,seed=34447.,base=-.51,step=.51,
                      v=v,offset=x)[18:-18,16:-16,0] for x in (0.,.5)]
        residual = (a[:,:-1]+a[:,1:])*.5-b[:,:-1]
        assert residual.std()<.0014 and a.std()>.008, (v,residual.std(),a.std())
    print('PASS stable mineral patches with both foundation UV layouts')

    # At centimetre range the UV spacing is only a few tens of ulps.
    # Perspective across both axes exposes a second derivative of that
    # spacing as a false bump, even with a constant material normal.
    p=w.p
    span=.022
    p['pixelSize'].value=span,span
    p['testOffset'].value=0.
    p['testPerspective'].value=.24
    p['testMode'].value=3
    p['testEye'].value=(-.034,.001,.074)
    attrs=np.array([[13,2.994+x*span/4.019,.334+y*span/4.,0.,0.,1.,
                     1.336+y*span,6.664-y*span,12219.,146051.]
                    for x,y in ((0.,0.),(2.,0.),(0.,2.))],dtype='f4')
    w.buf.write(attrs.tobytes())
    w.mesh.render(vertices=3)
    patch=np.frombuffer(w.fb.read(components=4,dtype='f4'),dtype='f4').reshape(w.size,w.size,4)
    for axis in (0,1):
        noise=np.diff(patch[:,:,:3],axis=axis).std()
        assert noise<.012, (axis,noise)
    assert patch[:,:,2].min()>.89 and .30<patch[:,:,0].mean()<.40
    p['testPerspective'].value=0.
    print('PASS stable relief on a close perspective wall')

    # Superpose narrow ribs and a broad corrugation on a normal map.
    # Both the wall and a pitched roof should retain the broad component.
    x = np.arange(512, dtype='f4')
    slope = .55*np.sin(2*np.pi*x/4) + .26*np.sin(2*np.pi*x/48)
    normals = np.stack((slope,np.zeros_like(x),np.sqrt(1.-slope*slope)),axis=1)
    data = np.tile(normals*.5+.5, (512,1,1)).astype('f4')
    tex = w.ctx.texture((512,512), 3, data.tobytes(), dtype='f4')
    tex.build_mipmaps()
    tex.filter = gl.LINEAR_MIPMAP_LINEAR, gl.LINEAR
    tex.use(w.p['u_bld_normal_atlas'].value)
    for material in (13, 6):
        relief = phase(3, material)
        assert relief[0] < .12 and relief[1] > .16, (material, relief)
    print('PASS half-pixel motion of plaster, brick and pitched roof', w.ctx.info['GL_RENDERER'])
    tex.release()
    w.ctx.release()


def check_deck(src):
    '''Render a flat roof through the production material at subpixel offsets.'''
    w = Wall(src, size=384)
    w.p['testEye'].value = (.1, 4., 7.)
    w.p['rz_capture'].value = 0.
    w.p['rz_daylight'].value = (0., 0., 0., 0.)

    def draw(span, shift, mode, material=7):
        w.p['testMode'].value = mode
        w.p['testOffset'].value = shift / w.size
        w.p['pixelSize'].value = (span, span)
        verts = []
        for x, y in ((0, 0), (2, 0), (0, 2)):
            u, v = (x + shift/w.size) * span, y * span
            verts.append([material, u/4., v/4., 0., 1., 0., u, v, 15345., 0.])
        w.buf.write(np.array(verts, dtype='f4').tobytes())
        w.mesh.render(vertices=3)
        return np.frombuffer(w.fb.read(components=4, dtype='f4'), dtype='f4').reshape(w.size, w.size, 4)

    for span in (2., 12., 56., 220.):
        a, b = [draw(span, t, 2)[:, :, :3] for t in (0., .5)]
        n = draw(span, 0., 3)[:, :, :3]
        assert np.isfinite(a).all() and np.isfinite(b).all() and np.isfinite(n).all()
        intensity = float(a.mean())
        residual = np.abs(b[:, :-1] - .5*(a[:, :-1]+a[:, 1:]))
        rel = float(np.sqrt((residual**2).mean())/intensity)
        contrast = float(a[:,:,0].std()/intensity)
        slope = float(n[:,:,[0,2]].std())
        assert .006 < intensity < .12 and rel < .025, (span, intensity, rel)
        if span <= 12.:
            assert .09 < contrast < .38 and .001 < slope < .062, (span, contrast, slope)
        else:
            assert slope < .002, (span, slope)
        print('PASS flat deck', span, 'mean, motion, contrast, slope', np.round([intensity, rel, contrast, slope], 6))
    palette = np.tile(np.array([.56, .54, .51], dtype='f4'), (16, 1))
    palette[8], palette[9] = (.55, .30, .25), (.85, .82, .78)
    w.p['u_bld_fallback_rgb'].write(palette.tobytes())
    for material in (8, 9):
        for span in (2., 12., 56., 220.):
            a, b = [draw(span, t, 2, material)[:, :, :3] for t in (0., .5)]
            mean = a.mean(axis=(0, 1), dtype=np.float64)
            rel = np.sqrt(((b[:, :-1] - .5*(a[:, :-1]+a[:, 1:]))**2).mean())/mean.mean()
            assert np.isfinite(a).all() and rel < .025, (material, span, rel)
            assert .04 < a[:, :, 0].std()/mean[0] < .38
            if material == 9:
                assert .20 < mean[0] < .70 and .7 < mean[2]/mean[0] < 1.
            else:
                assert .06 < mean[0] < .33 and mean[2]/mean[0] < .34
    print('PASS light and terracotta deck tint, filtered wear, four distances')
    w.ctx.release()


def check_joint(src):
    # A vertical panel joint crosses a pixel in eight increments. Measure
    # the integrated darkening relative to the adjacent plain wall.
    w = Wall(src, size=96)
    p = w.p
    p['u_bld_cell_inset'].value = 8/512
    p['testMode'].value = 2
    p['testEye'].value = (0.,0.,48.)
    p['rz_daylight'].value = (0.,0.,0.,0.)
    p['rz_capture'].value = 0.
    for pixels in (32,64,128):
        p['pixelSize'].value = w.size*4./pixels, 3.
        area = []
        for shift in np.arange(8)/8.:
            p['testOffset'].value = shift/w.size
            attrs = np.asarray([[1,2.+((x-.5)*w.size+shift)/pixels,y,0.,0.,1.,
                                 3.+3.*y,9.-3.*y,2.,151168.]
                                for x,y in ((0.,0.),(2.,0.),(0.,2.))],dtype='f4')
            w.buf.write(attrs.tobytes())
            w.mesh.render(vertices=3)
            frame = np.frombuffer(w.fb.read(components=4,dtype='f4'),dtype='f4')
            line = frame.reshape(w.size,w.size,4)[20:76,42:54,1].mean(axis=0)
            baseline = (line[:2].mean()+line[-2:].mean())*.5
            area.append(np.sum(1.-line[2:-2]/baseline))
        # A vanishing joint would also be stable. Its integrated contrast
        # must scale with the projected width of a bay.
        assert .0045*pixels < np.mean(area) < .0075*pixels, (pixels,area)
        assert np.ptp(area) < .03*np.mean(area), (pixels,area)
    print('PASS stable subpixel panel joints at three distances')
    w.ctx.release()


def check_drain(src):
    c=gl.create_standalone_context(require=330)
    fb=c.simple_framebuffer((8,1024),components=4,dtype='f4')
    fb.use()
    for kind in ('composite','shadow','native'):
        vs="""#version 330 compatibility
uniform vec2 axis;
varying vec4 vBldDetailColor;
varying vec3 vBldDetailNormal;
varying vec3 vBldShadowPosition;
void main(){
    vec2 p=vec2(2.*float((gl_VertexID << 1) & 2)-1.,2.*float(gl_VertexID & 2)-1.);
    gl_Position=vec4(p,0.,1.);
    vBldDetailColor=vec4(.34,.31,.29,axis.x+(p.y*.5+.5)*axis.y);
    if(abs(axis.x-1.5)<.01)
        vBldDetailColor=vec4(.5,p.y*.5+.5,0.,1.5);
    vBldDetailNormal=vec3(0,0,1);
    vBldShadowPosition=vec3(0.);
}
"""
        fs=(src/('detail-'+kind+'.frag')).read_text('utf-8-sig')
        assert 'void main()' in fs
        fs=fs.split('void main()')[0]+"""
void main(){
    vec4 color=vec4(1);vec3 n=vec3(0,0,1);
    PLUG_fragment_eye_space(vec4(1,2,-20,1),n);
    PLUG_main_texture_apply(color,n);
    PLUG_fragment_end(color);
"""
        if kind=='native':
            fs+="""
    float m=0.,r=0.;
    PLUG_material_metallic_roughness(m,r);
    color.a=r;
"""
        fs+="gl_FragColor=color;}\n"
        p=c.program(vertex_shader=vs,fragment_shader=fs)
        va=c.vertex_array(p,[])
        for name,val in {'rz_light':(1.05,.42,.14,.23),'rz_scene':(1,0,1,0),
                         'gc_SunDirToward':(.23,.91,-.28),'rz_daylight':(0,0,1,0)}.items():
            if name in p: p[name].value=val
        def draw(start,span):
            p['axis'].value=(start,span)
            va.render(gl.TRIANGLES,vertices=3)
            result=np.frombuffer(fb.read(components=4,dtype='f4'),dtype='f4').reshape(1024,8,4)[:,3]
            assert np.isfinite(result).all() and (result>=0.).all() and (result<=1.).all()
            return result
        near=draw(2,1.024)
        second=draw(3.94,1.024)
        shallow=draw(2,128)
        lamp=draw(-.42,0)
        normal=draw(.56,0)
        mouth=draw(1.5,0)
        assert np.mean(mouth[940:959,0]) > np.mean(mouth[420:610,0])+.04
        assert np.mean(mouth[925:934,0]) < np.mean(mouth[940:959,0])*.65
        if kind == 'native':
            assert np.max(abs(mouth[:,3]-.86)) < .00001
        # The same two fastener edges repeat at the next mounting height.
        # The bend socket belongs to the lower end only. Wear varies along it.
        for patch in (near, second):
            assert patch[406:410,0].mean() < .72*patch[420:437,0].mean()
        assert near[268:271,0].mean() < .75*second[268:271,0].mean()
        assert abs(near[350:425,0].mean()-second[350:425,0].mean()) < .012
        assert np.std(shallow[8:,0]) < .16*np.std(near[350:425,0])
        assert np.max(abs(lamp[0,:3]-(1.,.85,.56))) < .00001
        if kind == 'native':
            assert np.max(abs(near[:,3]-.49)) < .00001
            assert np.max(abs(lamp[:,3]-.42)) < .00001
            assert np.max(abs(normal[:,3]-.56)) < .00001
        va.release()
        p.release()
    print('PASS filtered collars, outlet, socket, lamp and roughness in all three material paths on',c.info['GL_RENDERER'])
    fb.release()
    c.release()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--validator',required=True,type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='rezvivo-facade-') as tmp:
        subprocess.run([sys.executable,str(Path(__file__).with_name('check_building_shaders.py')),
                        '--validator',str(args.validator),'--output',tmp],check=True)
        check(Path(tmp))
        check_motion(Path(tmp))
        check_deck(Path(tmp))
        check_joint(Path(tmp))
        check_drain(Path(tmp))
