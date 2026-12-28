"""Check the real material codes through an 8-bit colour target.

The framebuffer alpha must distinguish even faint light sources from the
independent visibility decision for ray-traced reflections.
"""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

import moderngl as gl
import numpy as np


ROOT = Path(__file__).resolve().parents[2]


def literals(path, start="", end=""):
    text = (ROOT / path).read_text(encoding="utf-8-sig")
    if start:
        text = text.split(start, 1)[1]
    if end:
        text = text.split(end, 1)[0]
    return "\n".join(s.replace("''", "'") for s in re.findall(r"^\s*'((?:[^']|'')*)'", text, re.M)) + "\n"


VERT = """#version 330
void main(){gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.);}
"""
SHARED = (literals("Bikeparametric/SceneDaylight.pas", "SCREEN_EMISSION_GLSL =", "RideHours:") +
          literals("Osm3d/shaders/road_screen.glsl.inc"))
BIKE = """
uniform float rz_capture;
vec3 rzEnvironment(vec3 sky){return sky;}
""" + literals("rezvivo-osm-bckl/code/GameBikeReflections.pas", "BikeReflectionShader =", "initialization")
FRAG = SHARED + BIKE + """
out vec4 outPixel;
uniform float metalRange2,metalRough;
void main(){
    float lamp=(gl_FragCoord.x-.5)/4095.;
    float level=mod(floor(gl_FragCoord.x),14.);
    vec4 p=vec4(0.,0.,0.,1.);
    bike_capture(p,vec3(0.,1.,0.),metalRange2,metalRough);
    outPixel=vec4(0.,rzPackRoad(level/13.),p.a,rzPackLight(lamp));
}
"""


def test(ctx):
    n = 4096
    fbo = ctx.simple_framebuffer((n, 1), components=4, dtype="f1")
    fbo.use()
    prog = ctx.program(vertex_shader=VERT, fragment_shader="#version 330\n" + FRAG)
    vao = ctx.vertex_array(prog, [])

    def sample(distance, rough, active=True, opaque=True):
        prog["rz_probe"].value = float(active)
        prog["castle_ScreenEmission"].value = opaque
        prog["metalRange2"].value = distance * distance
        prog["metalRough"].value = rough
        vao.render(gl.TRIANGLES, vertices=3)
        return np.frombuffer(fbo.read(components=4, dtype="f1"), dtype="u1").reshape(n, 4)

    pixels = sample(1, .28)
    light = pixels[:, 3]
    assert light[0] == 255 and light[1:].max() <= 234 and light[-1] == 0
    assert (np.diff(light.astype(float)) <= 0).all()
    assert (pixels[:, 1] == 252 - np.arange(n) % 14).all()
    assert (pixels[:, 2] == 238).all()
    for args, tag in [((1, .86), 255), ((1, .475), 255), ((3, .28), 255),
                      ((1, .28, False), 255), ((1, .28, True, False), 255),
                      ((1.2, .39), 238), ((1.7, .39), 255)]:
        assert (sample(*args)[:, 2] == tag).all(), (args, tag)

    inv = ctx.program(vertex_shader=VERT, fragment_shader="#version 330\n" + SHARED + """
    uniform sampler2D valuesTex;
    out vec4 result;
    void main(){
        float code=texelFetch(valuesTex,ivec2(gl_FragCoord.xy),0).r;
        result=vec4(1.-rzReadShade(code),rzReadRoad(code),float(rzReceiverTag(code)),1.);
    }
    """)
    vao2 = ctx.vertex_array(inv, [])
    data = np.concatenate((light, np.arange(256, dtype="u1")))
    target = ctx.simple_framebuffer((len(data), 1), components=4, dtype="f4")
    tex = ctx.texture((len(data), 1), 1, data.tobytes(), dtype="f1")
    target.use()
    tex.use(0)
    vao2.render(gl.TRIANGLES, vertices=3)
    response = np.frombuffer(target.read(components=4, dtype="f4"), dtype="f4").reshape(-1, 4)
    error = np.max(abs(response[:n, 0] - np.linspace(0, 1, n)))
    assert error < .0024, error
    assert np.max(abs(response[n+239:n+253, 1] - np.linspace(1, 0, 14))) < 1.e-6
    assert abs(response[n+236, 1] - .99) < 1.e-6
    assert np.all(response[:n, 2] == 0)
    assert np.flatnonzero(response[n:, 2]).tolist() == [235, 236, 237, 238]
    assert ctx.error == "GL_NO_ERROR"
    print("PASS 4096 light levels, 14 road levels, 256 codes, close bicycle finishes, max error", round(error, 7))


def test_room_lights(ctx):
    """The same flat face seed must switch the same rooms on in raster and rays."""
    raster = (ROOT / "Osm3d/shaders/building_material.glsl").read_text(encoding="utf-8-sig")
    trace = (ROOT / "Osm3d/rtx/reflection.comp").read_text(encoding="utf-8-sig")

    def routine(text, signature):
        start = text.index(signature)
        end = text.index("\n}", start) + 2
        return text[start:end] + "\n"

    assert routine(trace, "float bldHash(") == routine(raster, "float bldHash(")
    src = "#version 330\nuniform vec4 rz_daylight;\n" + routine(raster, "float bldHash(")
    for signature in ("vec4 homeLight(", "vec4 officeLight("):
        assert routine(trace, signature) == routine(raster, signature)
        src += routine(raster, signature)
    src += routine(raster, "vec3 roomLight(")
    src += re.search(r"struct SurfaceUV \{[^}]+\};", trace).group() + "\n"
    src += routine(trace, "vec3 reflectedRooms(")
    src += """
    uniform float flags, rayLength, useBit;
    uniform vec2 phase;
    out vec4 pixel;
    void main() {
        vec2 cell = floor(gl_FragCoord.xy);
        float face = mod(flags,65536.);
        vec2 id = cell+vec2(mod(face,251.),floor(face/251.));
        // The red component of the domestic lamp is unity, so the
        // display red contains only occupancy and daylight. Square
        // the tint independently, leaving the measured power intact.
        vec3 display = roomLight(id,vec3(0.),1.)/.64;
        vec3 reference = display*display/max(1e-8,display.r);
        if(useBit>0.) {
            vec4 source=officeLight(id-cell+vec2(floor(cell.x/3.),cell.y),rz_daylight.z);
            reference=source.rgb*source.rgb*source.w*.76;
        }
        SurfaceUV u=SurfaceUV(vec4(0.),vec4(0.,2.,0.,flags),vec4(0.,4.,1050.+useBit,6.));
        vec3 traced = reflectedRooms(u,cell+phase,4,rz_daylight.z,rayLength);
        pixel=vec4(traced,max(max(abs(traced.r-reference.r),abs(traced.g-reference.g)),abs(traced.b-reference.b)));
    }
    """
    prog = ctx.program(vertex_shader=VERT, fragment_shader=src)
    vao = ctx.vertex_array(prog, [])
    target = ctx.simple_framebuffer((64, 24), components=4, dtype="f4")
    target.use()

    def sample(lamps=1., flags=137901., phase=(.5, .5), ray_length=10., office=False):
        prog["useBit"].value = 2097152. if office else 0.
        prog["rz_daylight"].value = (0., 0., lamps, 0.)
        prog["flags"].value = flags
        prog["phase"].value = phase
        prog["rayLength"].value = ray_length
        vao.render(gl.TRIANGLES, vertices=3)
        return np.frombuffer(target.read(components=4, dtype="f4"), dtype="f4").reshape(-1, 4)

    lit = sample()
    assert lit[:, 3].max() < 1e-4 and sample(.47)[:, 3].max() < 1e-4
    assert .35 < np.mean(lit[:, 0] > .2) < .80
    assert np.mean(abs(lit[:, 0] - sample(flags=137909.)[:, 0])) > .3
    assert not sample(lamps=0.).any()
    assert not sample(flags=-1.)[:, :3].any() and not sample(flags=68123.)[:, :3].any()
    assert not sample(phase=(.09, .32))[:, :3].any()
    far = sample(ray_length=410.)[:, 0]
    assert 0. < far.mean() < .6*lit[:, 0].mean()
    assert np.all(far <= lit[:, 0]+.0001)
    assert ctx.error == "GL_NO_ERROR"
    assert not sample(office=True, lamps=0.).any()
    office = sample(office=True, phase=(.205, .42))
    assert office[:, 3].max() < 1e-4 and sample(.47, office=True)[:, 3].max() < 1e-4
    assert not sample(phase=(.205, .42))[:, :3].any()
    light = office.reshape(24,64,4)[:,:63,0]
    assert .12 < np.mean(light>.1) < .44
    assert np.max(np.ptp(light.reshape(-1,3),axis=1)) < .0001
    assert np.mean(abs(light[:,::3]-light[:,::3].mean(axis=1,keepdims=True)))>.05
    assert ctx.error == "GL_NO_ERROR"
    print("PASS 1536 domestic and 1536 office rooms, dusk/night occupancy and linear tint, grouped circuits, wall/skirts, distance filter")
    vao.release()
    prog.release()
    target.release()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--validator", type=Path)
    opt = ap.parse_args()
    if opt.validator:
        with tempfile.TemporaryDirectory() as tmp:
            f = Path(tmp) / "material.frag"
            f.write_text("#version 300 es\nprecision highp float;precision highp int;\n" + FRAG,
                         encoding="utf-8")
            subprocess.run([str(opt.validator), "-S", "frag", str(f)], check=True)
    with gl.create_standalone_context(require=330) as ctx:
        test(ctx)
        test_room_lights(ctx)
