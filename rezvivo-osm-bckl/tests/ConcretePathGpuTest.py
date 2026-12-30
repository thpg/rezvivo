"""Measure joints, tonal variation, casting texture and filtering of concrete."""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile
import moderngl
import numpy as np


def road_source():
    root = Path(__file__).resolve().parents[2]
    text = (root / 'Osm3d/shaders/road_material.glsl.inc').read_text('utf-8-sig')
    material = (root / 'Osm3d/Osm3dRoadMaterial.pas').read_text('utf-8-sig')
    surface = (root / 'Osm3d/Osm3dRoadSurface.pas').read_text('utf-8-sig')
    lanes = int(re.search(r'ROAD_MAX_LANES\s*=\s*(\d+)', surface).group(1))
    rows = int(re.search(r'LayoutsPerRow\s*=\s*(\d+)', material).group(1))
    # Same packed profile texture as RoadMaterialGLSL, including both edges.
    layout = (f'#define RP_LAYOUT_COLUMNS {1 + (lanes + 4) // 4}\n'
              f'#define RP_LAYOUTS_PER_ROW {rows}\n')
    return layout + '\n'.join(s.replace("''","'") for s in re.findall(r"^\s*'(.*)'\s*\+ #10", text, re.M))


def check_gles(validator):
    # Some desktop drivers accept reserved identifiers even in ES mode.
    # Compile the actual material under the mobile language rules too.
    source = """#version 300 es
precision highp float;
precision highp int;
out vec4 outColor;
""" + road_source() + """
void main(){
    vec3 relief;
    vec2 g;
    rp_concreteGradient(gl_FragCoord.xy,17.,.02,vec3(3.,0.,0.),0.,outColor,relief,g);
    vec4 n=vec4(.5+.5*rp_gradientNormal(g),1.-relief.y,.5);
    rp_finish(gl_FragCoord.xy,3.,vec4(0.,0.,138.,17.),vec2(.02),vec4(0.),vec2(0.),outColor,n);
}
"""
    with tempfile.TemporaryDirectory(prefix='rezvivo-concrete-') as tmp:
        frag = Path(tmp) / 'concrete.frag'
        frag.write_text(source, encoding='utf-8')
        subprocess.run([str(validator),str(frag)], check=True)
        mobile = source.replace('#version 300 es', '#version 300 es\n#define RZ_MOBILE_GROUND 1')
        frag.write_text(mobile, encoding='utf-8')
        subprocess.run([str(validator),str(frag)], check=True)
    print('PASS concrete paths GLSL ES 3.00')


def sample_material(ctx):
    stages = ctx.program(vertex_shader="""#version 330
        void main() {
            vec2 q=vec2(2*(gl_VertexID%2),gl_VertexID&2);
            gl_Position=vec4(2.*q-1.,0.,1.);
        }""",fragment_shader="""#version 330
        uniform vec2 at;
        uniform float stepM,pixelM,across,lanes,key;
        uniform int surface;
        out vec4 result;
        """+road_source()+"""
        void main() {
            vec2 p=at+stepM*gl_FragCoord.xy, g;
            vec3 relief;
            vec4 cement;
            rp_concreteGradient(p,key,pixelM,vec3(across,0.,lanes),0.,cement,relief,g);
            vec4 n=vec4(.5+.5*rp_gradientNormal(g),1.-relief.y,.5);
            if(surface>0)
                rp_finish(p,across,vec4(0.,0.,138.,key),vec2(pixelM),vec4(0.),vec2(0.),cement,n);
            result=vec4(cement.r,n.xy,n.z);
        }""")
    plane = ctx.vertex_array(stages, [])
    fb = ctx.simple_framebuffer((768, 384), components=4, dtype='f4')
    fb.use()

    def draw(at=(0., -.75), size=1/256, pixel=None, width=3.0, lanes=0., seed=901., finish=1):
        for name, value in dict(at=at, stepM=size, pixelM=pixel or size, across=width,
                                lanes=lanes, key=seed, surface=finish).items():
            stages[name].value = value
        plane.render(vertices=3)
        data = np.frombuffer(fb.read(components=4, dtype='f4'), np.float32).reshape(384, 768, 4)
        assert np.isfinite(data).all() and ctx.error == 'GL_NO_ERROR'
        return data

    return draw


def check_material(draw):
    for seed in (901., 335., 28041., 87., 8.):
        slab = draw(seed=seed)
        mid = slab[190:194, :, 0].mean()
        interior = slab[48:148, :, 0]
        joints = np.mean(slab[:, :, 3], axis=0)
        valid = np.where(joints[12:-12]<.92)[0]+12
        gaps = np.split(valid, np.where(np.diff(valid)>1)[0]+1)
        high = np.mean(np.abs(np.diff(interior, axis=1)))
        blur = draw(seed=seed, pixel=.12)[48:148, :, 0]
        low = np.mean(np.abs(np.diff(blur, axis=1)))
        assert mid < .80*interior.mean(), 'longitudinal joint'
        assert .215 < interior.mean() < .345 and .017 < interior.std() < .051
        assert 1 <= len(gaps) <= 4 and len(valid)>2, 'cross joints'
        assert .006 < high < .014 and low < high*.12, 'cement filtering'
        assert np.mean(np.abs(np.diff(blur, axis=0))) < .004
        assert np.quantile(slab[:, :, :3], .995) < .96
    # Narrow paths have one slab. A concrete road keeps its longer pour.
    for width, lanes in [(1.2, 0), (2.2, 0), (3.4, 1)]:
        row=draw(width=width, lanes=lanes)
        assert abs(row[190:194, :, 0].mean()-row[48:148, :, 0].mean()) < .057
    motor=draw(width=6.2,lanes=2)
    assert motor[48:148, :, 0].mean() > .405
    assert motor[190:194, :, 0].mean() < .39
    a = draw()
    b = draw(at=(1.,-.75))
    # Camera displacement of one metre, same points in the overlapping area.
    assert np.max(np.abs(a[:,256:]-b[:,:-256])) < .00015
    far=draw(pixel=.32)
    assert np.max(np.abs(far-draw(pixel=.32,finish=0))) < .0002
    print('PASS concrete paths, slabs, pinholes, moving camera, distance filter and road')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--validator', type=Path, help='glslangValidator or glslang')
    args = parser.parse_args()
    if args.validator:
        check_gles(args.validator)
    check_material(sample_material(moderngl.create_standalone_context(require=330)))
