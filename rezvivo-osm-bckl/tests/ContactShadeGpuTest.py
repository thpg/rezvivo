"""Exercise the actual screen-space contact shader with known depth profiles."""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile

import moderngl as gl
import numpy as np


def source():
    f = Path(__file__).resolve().parents[1] / "code/GameContactShade.glsl.inc"
    lines = re.findall(r"^'((?:[^']|'')*)' *\+", f.read_text(encoding="utf-8-sig"), re.M)
    return "\n".join(line.replace("''", "'") for line in lines)


VERT = """
void main(){
    gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.);
}
"""
FRAG = """
uniform highp sampler2D profile;
uniform highp mat4 fx_inverse_projection;
uniform int screen_width,screen_height;
uniform bool actor;
float screen_get_depth_fast(ivec2 p){return texelFetch(profile,p,0).x;}
out vec4 color;
""" + source() + """
void main(){
    ivec2 p=ivec2(gl_FragCoord.xy);
    float d=screen_get_depth_fast(p);
    float z=.09/max(.000001,1.-d);
    color=vec4(fx_contact_shade(p,d,z,actor),0.,0.,1.);
}
"""


def check(ctx, mobile, h):
    # Same driver/float depth format for the 4- and 8-tap paths.
    frag = FRAG.replace("#ifdef GL_ES", "#if " + str(int(mobile)))
    prog = ctx.program(vertex_shader="#version 330\n" + VERT,
                       fragment_shader="#version 330\n" + frag)
    vao = ctx.vertex_array(prog, [])
    size = 49
    mid = size // 2
    tex = ctx.texture((size, size), 1, dtype="f4")
    out = ctx.simple_framebuffer((size, size), components=1, dtype="f4")
    out.use()
    prog["screen_width"] = size
    prog["screen_height"] = h
    prog["actor"] = False
    mat = np.eye(4, dtype="f4")
    mat[1, 1] = .41421356
    mat[2, 3] = -5
    prog["fx_inverse_projection"].write(mat.tobytes())
    tex.use(0)
    y, x = np.indices((size, size), dtype="f4") - mid

    def render(d):
        tex.write(np.ascontiguousarray(d, dtype="f4").tobytes())
        vao.render(gl.TRIANGLES, vertices=3)
        values = np.frombuffer(out.read(components=1, dtype="f4"), dtype="f4").reshape(size, size)
        # Exclude rows where this small 49-pixel texture emulates a larger viewport.
        roi = values[13:-13, 13:-13]
        assert np.isfinite(roi).all() and roi.min() >= 0 and roi.max() <= .21501
        return float(values[mid, mid])

    z = 10.
    base = 1. - .09 / z
    for slope in (0., .000003, .000021, .00017):
        assert render(base + x * slope - y * .21 * slope) < .001
    edge = x > 0
    assert render(np.where(edge, 1., base)) == 0.
    assert render(np.where(edge, 1. - .09 / 2., base)) == 0.
    assert render(np.where(edge, 1. - .09 / 79.9, 1. - .09 / 80.)) == 0.
    assert render(np.where(edge, base, 1. - .09 / 9.94)) == 0.
    shade = render(np.where(edge, 1. - .09 / 9.94, base))
    assert .04 < shade < .20, shade

    # A shallow depth discontinuity on the elbow used to draw a stripe
    # at every edge of the low-poly mesh. A sleeve crossing it must
    # still cast a contact shadow. Use the same geometry for both paths.
    near = .44
    def crease(delta):
        return np.where(edge, 1. - .09 / (near - delta), 1. - .09 / near)
    shallow = render(crease(.00067))
    sleeve = render(crease(.009))
    assert shallow > .01 and sleeve > .08, (shallow, sleeve)
    prog["actor"] = True
    assert render(crease(.00067)) < .001
    assert abs(render(crease(.009)) - sleeve) < .001
    assert abs(render(np.where(edge, 1. - .09 / 9.94, base)) - shade) < .001
    for obj in (tex, out, vao, prog):
        obj.release()
    return shade


def paw_test(ctx):
    """A paw may overlap its own soft body shadow on the same support."""
    f = Path(__file__).resolve().parents[1] / "code/GameLocalLightShadows.glsl.inc"
    source = f.read_text(encoding="utf-8-sig").split("int fx_bike_base", 1)[0]
    lines = re.findall(r"^'((?:[^']|'')*)' *\+", source, re.M)
    code = "\n".join(line.replace("''", "'") for line in lines)
    program = ctx.program(
        vertex_shader="#version 330\n" + VERT,
        fragment_shader="#version 330\n#define FX_CONTACT_LIMIT 3\n#define FX_SHADOW_ROWS 8\n" + code + """
out float shade;
void main(){
    vec2 d=(gl_FragCoord.xy-vec2(64.5))*0.002;
    shade=fx_ground_contact(vec3(d.x,0.,d.y),vec3(0.,1.,0.));
}
""")
    target = ctx.simple_framebuffer((129, 129), components=1, dtype="f4")
    vao = ctx.vertex_array(program, [])
    try:
        target.use()
        program["fx_contact_span"] = (0, 3)
        rows = np.zeros((8, 4), dtype="f4")
        rows[0], rows[1] = -1, 1
        rows[2], rows[3] = [0, 0, 0, .35], [0, 0, 1, -.16]
        rows[4], rows[5] = [0, 0, 0, .068], [0, 0, 1, 0]
        rows[6] = rows[4]
        rows[7] = rows[5]

        def run(pressure):
            rows[5, 3] = pressure
            program["fx_shadow_pose"].write(rows.tobytes())
            vao.render(gl.TRIANGLES, vertices=3)
            return np.frombuffer(target.read(components=1, dtype="f4"), dtype="f4").reshape(129, 129)

        up, middle, down = map(run, [0, .5, 1])
        assert np.isfinite(down).all() and 0 <= down.min() < down.max() < .55
        assert np.allclose(middle, (up + down) / 2)
        assert .15 < up[64, 64] < .17
        assert down[64, 76] - up[64, 76] > .13  # visible just outside a 24 mm paw
        assert down[64, 85] - up[64, 85] > .045
        # The exponential core still has a sub-quantisation tail at 80 mm.
        assert np.max(np.abs(down[64, 104:] - up[64, 104:])) < 1 / 4096
        assert down[85, 64] > down[64, 85]
        rows[7, 3] = 1
        assert np.allclose(down, run(1))  # overlapping feet only once
        print("PASS paw contacts, swing, torso and overlap")
    finally:
        for obj in (target, vao, program):
            obj.release()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--validator", type=Path)
    opt = ap.parse_args()
    if opt.validator:
        with tempfile.TemporaryDirectory() as tmp:
            f = Path(tmp) / "contact.frag"
            f.write_text("#version 300 es\nprecision highp float;precision highp int;\n" + FRAG, encoding="utf-8")
            subprocess.run([str(opt.validator), "-S", "frag", str(f)], check=True)
    with gl.create_standalone_context(require=330) as ctx:
        paw_test(ctx)
        for mobile in (False, True):
            print("4 taps" if mobile else "8 taps",
                  [round(check(ctx, mobile, h), 4) for h in (540, 720, 1066, 1440, 2160)])
        print("PASS flat and sloped planes, contact, sky, dark contours, far cut-off, skin and sleeve", ctx.info["GL_RENDERER"])
