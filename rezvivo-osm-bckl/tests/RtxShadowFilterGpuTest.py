"""Run the RTX reconstruction kernel on synthetic coverage, independently of ray tracing."""
from pathlib import Path
import numpy as np
import moderngl as gl


def compile_filter(ctx, folder, shared):
    # Link the same compute code with OpenGL bindings and one specialization.
    source = (folder/'screen_shadow_filter.comp').read_text('utf-8-sig')
    common = (folder/'screen_shadow_common.glsl').read_text('utf-8-sig')
    source = source.replace('#include "screen_shadow_common.glsl"', common)
    source = source.replace('#extension GL_GOOGLE_include_directive : require', '')
    source = source.replace('layout(constant_id=0) const bool sharedFilter=true;',
                            f'const bool sharedFilter={str(shared).lower()};')
    return ctx.compute_shader(source.replace('set=0,', ''))


def draw(ctx, program, rays, depth, incidence, soft=True, reuse=False):
    height, width = depth.shape
    inv = np.eye(4, dtype='f4')
    inv[2,2], inv[3,2], inv[0,0] = -2., -3., width/height
    info = np.zeros((14,4), 'f4')
    info[0,:3] = np.sqrt(1.-incidence**2), 0., incidence
    info[2] = .00463 if soft else 0., 120., 2., 0.
    info[3,3] = float(reuse)
    values = np.vstack([inv,np.eye(4,dtype='f4'),info])
    camera = ctx.buffer(values.tobytes())
    camera.bind_to_storage_buffer(4)
    cached = np.stack([np.full_like(depth,.25),depth],axis=-1)
    textures = []
    for unit, data, channels in [(6,depth,1),(9,rays,2),(10,cached,2)]:
        tex = ctx.texture((width,height), channels, data.tobytes(), dtype='f4')
        tex.use(unit)
        textures.append(tex)
    out = ctx.texture((width,height), 1, dtype='f1')
    out.bind_to_image(7, read=False, write=True)
    program.run((width+7)//8, (height+7)//8, 1)
    ctx.memory_barrier()
    result = np.frombuffer(out.read(alignment=1), 'u1').reshape(height,width)
    for tex in textures+[camera,out]:
        tex.release()
    return result


def check(folder):
    ctx = gl.create_standalone_context(require=460)
    programs = [compile_filter(ctx, folder, flag) for flag in (False, True)]
    # Non-multiple of eight to exercise the last workgroup and its halo.
    h, w = 59, 83
    depth = np.full((h,w), .25, 'f4')
    rays = np.zeros((h,w,2), 'f4')

    def render(incidence, **params):
        a,b = [draw(ctx, p, rays, depth, incidence, **params) for p in programs]
        assert np.array_equal(a,b), 'Shared and direct reads must agree'
        return a/255.

    # A single partial hit should spread out, preserving total coverage.
    rays[:] = (1.,.22)
    rays[29,39,0] = .5
    hole = 1.-render(.009)
    assert hole.max() < .09 and abs(hole.sum()-.5) < .04, (hole.max(),hole.sum())

    # A one-pixel contact must survive for every support, including wide
    # penumbras. There must be no holes on odd or even pixel columns.
    rays[:] = 0.
    for incidence in (.009, .85):
        for radius in (.1, .22, 1.7, 3.8, 11.):
            rays[:,w//2] = (1.,radius)
            line = render(incidence)[h//2]
            assert abs(line.sum()-1.) < .02, (incidence,radius,line)
            assert np.all(np.diff(line[w//2:]) <= 0.), (incidence,radius,line)
            if incidence > .8 and radius < .25:
                assert line.max() > .78, line

    # A noisy wall next to another depth plane. No cross-silhouette bleed.
    rng = np.random.default_rng(42)
    rays[:] = 0.
    rays[:,:w//2,0] = np.where(rng.random((h,w//2))>.2, 1., .5)
    rays[:,:w//2,1] = .22
    depth[:,w//2:] = .78
    wall = render(.009)
    assert wall[:,:w//2].std() < .08 and wall[:,w//2:].max() == 0.
    assert np.max(abs(render(.009,soft=False)-rays[:,:,0])) < .002
    assert np.max(abs(render(.009,reuse=True)-.25)) < .002
    # Clamp both axes of the two-pixel halo, even for a viewport smaller
    # than one workgroup. Check fractional uniform tiles and edge taps.
    for h,w in ((1,1),(3,2),(1,9),(8,7),(9,17)):
        depth=np.full((h,w),.45,'f4')
        rays=np.full((h,w,2),(.375,1.5),'f4')
        assert np.max(abs(render(.4)-.375))<.002
        rays[0,0,0]=1.
        edge=render(.012)
        assert edge[0,0]>.375 and edge.min()>.37
    print('PASS grazing penumbra, contacts, silhouettes and reuse',ctx.info['GL_RENDERER'])
    for p in programs:
        p.release()
    ctx.release()


if __name__ == '__main__':
    check(Path(__file__).resolve().parents[2]/'Osm3d'/'rtx')
