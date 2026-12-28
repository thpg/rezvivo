"""GPU checks for the shipped road atlas and its world-space shader functions."""
from pathlib import Path
import re

import moderngl
import numpy as np
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
SHADERS = GAME.parent / 'Osm3d/shaders'
ATLAS = GAME / 'data/Osm3d/resources/textures/surfaces/roadside_atlas.png'


def glsl(name):
    text = (SHADERS / (name + '.glsl.inc')).read_text('utf8')
    return '\n'.join(s.replace("''", "'") for s in re.findall(r"^\s*'(.*)'\s*\+ #10", text, re.M))


def main():
    image = Image.open(ATLAS)
    assert image.size == (2048, 1024) and image.mode == 'RGBA'
    pixels = np.asarray(image)
    assert pixels[:, :1024, 3].min() == 255 and pixels[:768, :, 3].min() == 255
    for i in range(16):
        x, y = 1024 + (i % 8)*128, 768 + (i // 8)*128
        a = pixels[y:y+128, x:x+128, 3]
        assert a[:4].max() == a[-4:].max() == a[:, :4].max() == a[:, -4:].max() == 0
        assert .025 < (a > 127).mean() < .75, i
    # The atlas stores premultiplied sprite colours and a 16 texel wrap gutter.
    assert (pixels[768:, 1024:, :3] <= pixels[768:, 1024:, 3:]).all()
    for offset, height in [(0, 512), (1024, 384)]:
        for row in range(2):
            for col in range(2):
                x, y = offset + col*512, row*height
                tile = pixels[y:y+height, x:x+512]
                assert np.array_equal(tile[:16], tile[-32:-16])
                assert np.array_equal(tile[:, -16:], tile[:, 16:32])
    road = glsl('road_material')
    verge = glsl('ground_unpaved_blend')
    shared = (GAME.parent / 'tree-editor/core/GrassModel.pas').read_text('utf-8-sig')
    block = shared[shared.index("'float gcGrassHash("):shared.index("'vec3 gcGrassSurface(")]
    grass = '\n'.join(re.findall(r"^\s*'(.*)'\s*\+\s*#10", block, re.M))
    code = (grass + '\n' + road[road.index('float rp_hash('):road.index('vec3 rp_noiseGradient(')] +
            road[road.index('vec3 rp_stoneKey('):road.index('float rp_segment(')] +
            road[road.index('float rp_cover('):road.index('float rp_smoothCover(')] +
            road[road.index('vec3 rp_sidewalkCurb('):] + '\n' +
            glsl('roadside_atlas') + '\n' +
            verge[verge.index('float gcVergeNoise('):verge.index('void gcLandTap(')])
    ctx = moderngl.create_standalone_context(require=330)
    prog = ctx.program(vertex_shader="""#version 330
        void main() {vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
                     gl_Position=vec4(p*2.-1.,0.,1.);}""",
        fragment_shader="""#version 330
        uniform vec4 rz_light,rz_scene;
        uniform vec2 origin;
        uniform float pixel;
        uniform int mode;
        vec3 gc_SRGBtoLINEAR(vec3 c){return pow(c,vec3(2.2));}
        out vec4 result;
        """ + code + """
        void main(){
            vec2 p=origin+gl_FragCoord.xy*(1./64.);
            vec2 dx=vec2(pixel,0.),dy=dx.yx;
            if(mode>=34 && mode<=36){
                float across=mode==34 ? pixel : .018;
                float air=gcVergeGrowthFiltered(mod(p,256.),0.,pixel,across);
                float dirt=gcTrailMargin(p,0.,pixel,across,mode==36,0.);
                float inner=gcTrailMargin(p,.034,pixel,across,false,0.);
                result=vec4(air,dirt,inner,gcVergeGrowthFiltered(mod(p,256.),-.04,pixel,across));
            }else if(mode==32 || mode==33){
                vec2 block=origin+gl_FragCoord.xy*(1./512.);
                vec2 axis=mode==32 ? vec2(0.,1.) : vec2(-44.,47.)/64.;
                result=vec4(gcRoadSetts(block,axis,pixel),1.);
            }else if(mode>=26) {
                bool second=(mode==27 || mode==30);
                vec2 at=second ? p.yx+vec2(105.,21.) : p;
                vec4 relief=vec4(.1,.7,.5,.3);
                result=second ? vec4(.19,.21,.23,.84) : vec4(.3,.3,.3,.87);
                float blend=mode==28 ? 0. : ((mode==29 || mode==30) ? .5 : 1.);
                raJoin(at,second ? dy : dx,second ? dx : dy,
                       second ? 5. : 32.,pixel,blend,p,dx,dy,result,relief);
                if(mode==31)result=relief;
            }else if(mode==23 || mode==24) {
                // A grazing ray sees a long ribbon. Preserve the edge
                // while filtering out sand, grass tips and loose grit.
                float across=mode==23 ? .043 : pixel;
                float coverage=gcBankCoverage(pixel,across);
                float blend=0.;vec3 c=vec3(.1);float rough=.8;
                gcRoadVerge(p,dx,dy,.024,pixel,coverage,false,true,false,
                            vec2(100.,0.),vec3(.6,.8,0.),blend,c,rough);
                result=vec4(c,coverage);
            }else if(mode==25){
                result=vec4(.3,.3,.3,.87);
                raAsphalt(p,vec2(0.,.044),vec2(pixel,0.),32.,pixel*.5,result);
            }else if(mode==0)result=gcRoadScatter(p,dx,dy,pixel,1.);
            else if(mode==1){
                result=vec4(.3,.3,.3,.87);
                raAsphalt(p,dx,dy,32.,pixel,result);
            }else if(mode==22){
                vec2 block=origin+gl_FragCoord.xy*(1./512.);
                result=vec4(gcPathPavers(block,pixel,100.),1.);
            }else if(mode>=19 && mode<=21){
                float at=gl_FragCoord.y*.001;
                vec3 rgb=gcTrailSurface(vec3(.4),p,dx,dy,pixel,mode==19 ? 1.:2.,
                    vec3(0.,at-.25,1.3),0.);
                result=vec4(rgb,gcTrailMargin(p,at,pixel,pixel,mode==21,4.));
            }else if(mode>=9){
                float at=gl_FragCoord.y*.001;
                vec2 wall=vec2(0.);
                vec4 edges=vec4(0.);
                if(mode==11) wall=vec2(at,1.);
                if(mode==12) edges=vec4(at,0.,2./64.,0.);
                if(mode==13) edges=vec4(0.,at,0.,12./64.);
                if(mode==14) wall=vec2(-at,1.);
                if(mode==15) edges=vec4(0.,at,0.,2./64.);
                if(mode==16 || mode==17){
                    result=vec4(gcPavingSnow(p,pixel,mode==16 ? at : 100.,.5),1.);
                    return;
                }
                if(mode==18){
                    float crack=gcPavingFracture(p,pixel,.5,0.,0.);
                    result=vec4(vec3(crack),1.);
                    return;
                }
                vec3 contact=gcPavingContact(wall,edges);
                result=vec4(gcPavedArea(vec3(mode==10 ? step(512.,gl_FragCoord.x) : .50),p,p,pixel,contact),1.);
            }else if(mode==8){
                float drift=gcVergeNoise(p,1.,373u);
                result=vec4(gcWalkRim(vec3(.29),p,gl_FragCoord.y*.001,dx,dy,pixel,drift),1.);
            }else if(mode==7){
                vec3 block;
                vec3 strip=rp_sidewalkCurb(p.x,gl_FragCoord.y*.0005,vec2(pixel),block);
                result=vec4(block,strip.x);
            }else if(mode>=4){
                float grit=gcVergeNoise(p,16.,661u);
                vec2 bed=vec2(mode==6 ? .24 : .008,mode==5 ? 0. : 1.);
                result=vec4(gcVergeBed(vec3(.39,.363,.321),p,pixel,bed,vec3(.6,.8,0.),grit),1.);
            }else{
                float blend=0.;vec3 c=vec3(.1);float rough=.8;
                gcRoadVerge(p,dx,dy,mode==2 ? .12 : 1.1,pixel,gcBankCoverage(pixel,pixel),false,true,false,
                            vec2(100.,0.),vec3(.6,.8,0.),blend,c,rough);
                result=vec4(c,blend);
            }
        }""")
    texture = ctx.texture(image.size, 4, pixels[::-1].tobytes())
    texture.build_mipmaps()
    texture.use(0)
    prog['gc_roadside_atlas'].value = 0
    quad = ctx.vertex_array(prog, [])
    fb = ctx.simple_framebuffer((1024, 512), components=4, dtype='f4')
    fb.use()

    def draw(season=.25, snow=0., mode=0, origin=(0., 0.), step=1/64):
        prog['rz_scene'].value = (1., 1., 1., snow)
        prog['rz_light'].value = (1., 1., 1., season)
        prog['origin'].value = origin
        prog['mode'].value = mode
        prog['pixel'].value = step
        quad.render(vertices=3)
        a = np.frombuffer(fb.read(components=4, dtype='f4'), np.float32).reshape(512, 1024, 4)
        assert np.isfinite(a).all()
        return a

    # Opposite directions and different owners must meet in one common
    # surface. Away from the join the directional material is unchanged.
    for scale in (.006, .04, .35):
        apron = draw(mode=26, step=scale)
        assert np.allclose(apron, draw(mode=27, step=scale), atol=2e-6)
        assert np.allclose(draw(mode=31, step=scale), [.5, .5, 1., 0.])
        ribbon = draw(mode=1, step=scale)
        # Constant and variable seed variants can round a bilinear
        # texture coordinate differently. Bound both the mean error
        # and the worst pixel to a fraction of one display level.
        for mode, expected in ((28, ribbon), (29, (ribbon+apron)*.5)):
            delta = np.abs(draw(mode=mode, step=scale)-expected)
            assert delta.mean() < 1e-5 and delta.max() < .25/255, (scale, mode, delta.max())
        assert np.mean(np.abs(draw(mode=30, step=scale)-apron)) > .003
    spring, summer, autumn, winter = draw(0.), draw(), draw(.5), draw(.75, 1.)
    cover = [float(i[..., 3].mean()) for i in (spring, summer, autumn, winter)]
    assert 0 < cover[0] < cover[2] and 0 < 2*cover[1] < cover[2] and cover[3] == 0, cover
    assert not np.array_equal(spring, summer)
    assert np.array_equal(autumn, draw(.5, origin=(4096., -4096.)))
    assert np.array_equal(autumn[:, 128:], draw(.5, origin=(2., 0.))[:, :-128])
    assert draw(.5, step=.12)[..., 3].max() == 0
    assert np.allclose(draw(mode=3), [.1, .1, .1, 0.])
    assert draw(mode=2)[..., :3].std() > .005
    assert draw(mode=1)[..., 0].std() > .004
    edge = draw(mode=23, step=.72)
    assert np.min(edge[..., 3])>.99 and edge[..., 0].std()>.003
    assert np.array_equal(edge,draw(mode=23,step=.72,origin=(4096.,-4096.)))
    assert np.allclose(draw(mode=24,step=.72),[.1,.1,.1,0.])
    assert np.allclose(draw(mode=23,step=5.),[.1,.1,.1,0.])
    # Different footprint lengths along a strip must not re-randomize it.
    film = draw(mode=25,step=.72)
    assert film[..., 0].std()>.002
    assert np.max(abs(film-draw(mode=25,step=.73)))<.0005
    assert np.allclose(draw(mode=25,step=4.),[.3,.3,.3,.87])
    print("PASS asphalt direction, shared road joins, relief and blend at three scales")
    print("PASS long and wide footprints on verge, paving bands and world wrap")
    lip = draw(mode=4, step=.001)
    open_ground = draw(mode=5, step=.001)
    behind = draw(mode=6, step=.001)
    assert np.array_equal(lip, draw(mode=4, step=.001, origin=(4096., -4096.)))
    assert np.array_equal(lip[:, 128:], draw(mode=4, step=.001, origin=(2., 0.))[:, :-128])
    assert lip[..., 0].mean() < .72*open_ground[..., 0].mean()
    assert lip[..., 0].mean() < behind[..., 0].mean()
    assert open_ground[..., 0].std() > .025
    assert np.allclose(draw(mode=5, step=.18), draw(mode=4, step=.18))
    # Half-brick offset is continuous across the wrap and fades with distance.
    for mode in (32, 33):
        setts = draw(mode=mode, step=1/512)[..., :3]
        assert np.isfinite(setts).all() and .16 < setts.mean() < .36
        assert np.abs(setts-draw(mode=mode, step=1/512,
                                 origin=(-4096.,4096.))[..., :3]).max() < .00004
        assert setts.std() > .019
        assert draw(mode=mode, step=.08)[..., :3].std() < .65*setts.std()
    print("PASS street setts, transverse courses, rotated world wrap and distance filter")
    blocks = draw(mode=22, step=1/512)[..., :3]
    assert np.abs(blocks-draw(mode=22, step=1/512, origin=(4096., -4096.))[..., :3]).max() < .00004
    for row in range(8):
        middle = blocks[64*row+12:64*row+52]
        seam, center = (0, 51) if row % 2 == 0 else (51, 0)
        assert middle[:, seam].mean() < middle[:, center].mean()-.035
    assert draw(mode=22, step=.08)[..., :3].std() < .65*blocks.std()

    paved = draw(mode=9, step=.008)
    assert np.abs(paved-draw(mode=9, step=.008, origin=(4096.,4096.))).max() < .00004
    coat = paved[:,:,:3]
    assert .23 < coat.mean() < .31 and .12 < coat.min() and coat.max() < .415
    assert coat.std() > .019
    extreme = draw(mode=10, step=.002)[:,:,:3]
    assert .12 < extreme.min() and extreme.max() < .415
    assert np.abs(draw(mode=9, step=.60)[:,:,:3]-[.259,.249,.23]).max() < .00001
    # Independently supplied wall and grass edges, on either side, old tiles
    # without metadata, negative signed distances and the snow fade.
    plain = draw(mode=9, step=.002)
    wall, grass, gravel, inside, opposite = [draw(mode=i, step=.002) for i in range(11,16)]
    assert np.allclose(opposite, grass)
    assert np.allclose(grass[187:], plain[187:])
    assert np.allclose(wall[367:], plain[367:])
    assert np.allclose(draw(mode=12, step=.002, snow=1.), plain)
    assert np.allclose(draw(mode=11, step=.002, snow=1.), plain)
    assert np.allclose(draw(mode=11, step=.28), draw(mode=9, step=.28))
    assert np.max(np.abs(wall-draw(mode=11, step=.002, origin=(4096., -4096.)))) < .00004
    for sample in (wall, grass, gravel, inside):
        assert sample[..., :3].min() > .018
        assert sample[:12,:,:3].mean() < .83*plain[:12,:,:3].mean()
    assert grass[:14,:,0].mean() < gravel[:14,:,0].mean()*.89
    assert np.mean(abs(wall[0]-inside[0])) < .001
    # A fracture changes direction, yet both sides of a rebased tile
    # must choose the same strip. Test the narrowest footprint as well.
    cracks = draw(mode=18, step=.001)
    ink = cracks[..., 0]
    assert 0.0003 < (ink > .2).mean() < .02 and ink.max() < .59
    for origin in ((4096., -4096.), (-4096., 4096.)):
        assert np.array_equal(cracks, draw(mode=18, step=.001, origin=origin))
    assert np.array_equal(cracks[:,128:], draw(mode=18, step=.001, origin=(2., 0.))[:,:-128])
    near = draw(mode=9, step=.002)
    assert np.allclose(near, draw(mode=9, step=.002, origin=(-4096., 4096.)))
    assert np.array_equal(near[:,128:], draw(mode=9, step=.002, origin=(2., 0.))[:,:-128])
    # Shadow on new snow is independent of the hidden dry deposits.
    pile = draw(mode=16, step=.003, snow=1.)
    assert np.allclose(pile, draw(mode=16, step=.003, snow=1., origin=(4096., -4096.)))
    assert np.allclose(pile[420:], 1.) and np.allclose(draw(mode=17), 1.)
    assert np.allclose(draw(mode=16, step=.26, snow=1.), 1.)
    assert .40 < pile[:8, :, 0].mean() < .57
    assert np.all(pile[:75, :, 2] > pile[:75, :, 0])
    assert np.all(pile[:40, :, :3].mean((0, 1)) < pile[140:180, :, :3].mean((0, 1)))
    print('PASS paving cracks, apron phase and snow at wall',
          round(float((ink>.2).mean()),6),np.round(pile[:8,:,:3].mean((0,1)),4))
    rim = draw(mode=8, step=.002)
    assert np.max(np.abs(rim[:,:128]-draw(mode=8, step=.002, origin=(4096.,4096.))[:,:128])) < .00004
    assert np.allclose(draw(mode=8, step=.002, snow=1.)[:, :, :3], .29)
    assert np.allclose(draw(mode=8, step=.108)[:, :, :3], .29)
    assert np.allclose(rim[310:, :, :3], .29)
    assert rim[90:108, :, :3].mean() < .235 and rim[:18, :, :3].std() > .019
    kerb = draw(mode=7, step=.001)
    assert np.array_equal(kerb[:, 128:], draw(mode=7, step=.001, origin=(2., 0.))[:, :-128])
    assert kerb[:190, :, 3].min() == 1 and kerb[210:, :, 3].max() == 0
    stone = kerb[50:140, :, :3]
    assert .24 < stone.mean() < .43 and stone.std() > .019
    assert kerb[:15, :, :3].mean() < .82 * stone.mean()
    assert kerb[178:198, :, :3].mean() < .93 * stone.mean()
    assert np.abs(np.diff(kerb[50:140, :, 0], axis=1)).mean() > .009
    # Tread colour, season exclusion, stable camera and a bounded grass fringe.
    for mode in (19, 20):
        trail = draw(mode=mode, step=.002)
        assert np.allclose(trail[:, 128:], draw(mode=mode, step=.002, origin=(2., 0.))[:, :-128])
        assert np.allclose(trail, draw(mode=mode, step=.002, origin=(4096., -4096.)), atol=.0001)
        assert np.allclose(draw(mode=mode, step=.16)[..., :3], .4)
        assert np.allclose(draw(mode=mode, step=.002, snow=1.)[..., :3], .4)
        assert trail[..., :3].std() > .022 and trail[..., :3].min() > .245
        assert trail[:8, :, 3].max() > .05 and np.all(trail[290:, :, 3] == 0)
    # The same world sample must meet at zero for any view angle.
    # Do not stop a tuft on the shared edge or seed a second stripe.
    for mode in (34, 35, 36):
        for pixel in (.002, .058, .16, .37, .82):
            growth = draw(mode=mode, step=pixel, origin=(-15., 248.))
            np.testing.assert_allclose(growth[..., 0], growth[..., 1], atol=1e-6)
            assert np.all(growth[..., 2] <= growth[..., 1] + 1e-6)
            assert np.all(growth[..., 3] == 0)  # raised kerb
            if pixel < .01:
                assert growth[..., 1].max() > .25 and growth[..., 2].max() > .12
                assert (growth[..., 1] == 0).mean() > .5
    print("PASS signed dirt / field profile, grazing angles and raised kerbs")
    for pixel in (.002, .046, .148, .22):
        fringe = draw(mode=21, step=pixel)[..., 3]
        assert np.all(fringe[:2] == 1.) and np.all(fringe[290:] == 0.)
        assert np.all((fringe >= 0.) & (fringe <= 1.))
        assert fringe[38:62].std() > .04
    print("PASS footpath edge, continuous turf at four distances")
    assert ctx.error == 'GL_NO_ERROR'
    print('PASS atlas, seasonal coverage, phase wrap, moving camera, distance cutoff, clear lane', cover)


if __name__ == '__main__':
    main()
