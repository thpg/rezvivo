"""Exercise the actual jersey yarn filter on either side of a wrapped panel."""
from pathlib import Path
import re

import moderngl as gl
import numpy as np


def knit():
    code = (Path(__file__).resolve().parents[2] /
            'Bikeparametric/RiderFabricShader.pas').read_text(encoding='utf-8-sig')
    a = code.index("'vec2 rfKnit(")
    b = code.index('{$I RiderKitFolds.glsl.inc}', a)
    return '\n'.join(re.findall(r"'([^']*)'\s*\+\s*#10", code[a:b]))


VERT = """#version 330
void main(){
    gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.);
}
"""
FRAG = """#version 330
out vec4 result;
float rfDetail,rfMeso;
uniform vec4 rfProfile;
uniform vec2 increment, origin;
uniform bool sleeve, wrap;
""" + knit() + """
void main(){
    vec2 chart=origin+(gl_FragCoord.xy-vec2(31.,31.))*increment;
    if(wrap) chart.x=fract(chart.x);
    vec2 dh=rfKnit(vec3(.12,1.33,-.105),chart,sleeve);
    result=vec4(rfDetail,rfMeso,dh/rfProfile.y);
}
"""


def check(ctx):
    prog = ctx.program(vertex_shader=VERT, fragment_shader=FRAG)
    vao = ctx.vertex_array(prog, [])
    target = ctx.simple_framebuffer((64, 64), components=4, dtype='f4')
    target.use()
    worst = 0.
    for sleeve, pitch, kind in [(False, .0011, 0), (False, .0015, 1),
                                 (True, .0018, 2)]:
        prog['rfProfile'] = (pitch, .000028, .65, kind)
        prog['sleeve'] = sleeve
        count = 2 * round((.28 if sleeve else .9) / (2 * pitch))
        length = (.3 if sleeve else .48) / pitch

        def image(x, y, wrap=True, du=0., dv=0.):
            prog['increment'] = (x/count, y/length)
            prog['origin'] = (du/count, .43+dv/length)
            prog['wrap'] = wrap
            vao.render(vertices=3)
            pixels = np.frombuffer(target.read(components=4, dtype='f4'), dtype='f4')
            assert np.isfinite(pixels).all()
            return pixels.reshape(64, 64, 4)

        # The meridian intersects the middle of a derivative quad.
        # Only the parameterization differs between the two runs.
        for x in [.015, .125, -.18, .38, .52, .81, 1.22]:
            for y in [.08, -.04, 1.43]:
                raw = image(x, y, False)
                err = np.abs(image(x, y)-raw).max()
                worst = max(worst, err)
                assert err < .004, (sleeve, pitch, x, y, err)
        # A visible fine knit, then grouped yarn only, then no unresolved grain.
        close = image(.1, .1)
        assert np.min(np.std(close, axis=(0, 1))) > .025
        middle = image(.58, .54)
        assert np.max(np.abs(middle[:, :, 0])) < 1e-5
        assert np.std(middle[:, :, 1]) > .05
        for sign in (-1., 1.):
            for shift in np.linspace(-.75, .75, 7):
                far = image(1.27*sign, 1.53, du=shift, dv=-shift)
                assert np.max(np.abs(far)) < 1e-5
        grazing = image(2., .1)
        assert np.max(np.abs(grazing[:, :, 2])) < 1e-5
        assert np.std(grazing[:, :, 3]) > .025
    print('PASS jersey knit, mesh, sleeve. Maximum wrap error %.6g' % worst)


if __name__ == '__main__':
    with gl.create_standalone_context(require=330) as context:
        check(context)
