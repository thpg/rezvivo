"""Check the real skin-material hooks before exposure, shadows and tone mapping.

The input lobe deliberately ranges from zero to a very bright reflection.
Keep the broad sky response low on skin, allow a little more on damp skin
and retain the corneal reflection as a positive control.
"""

from pathlib import Path
import re

import moderngl as gl
import numpy as np


def material_hooks(path):
    pas = path.read_text(encoding="utf-8-sig")
    surface = pas.index("'void PLUG_physical_light_surface(")
    start = pas.rindex("'void PLUG_material_metallic_roughness(", 0, surface)
    end = pas.index("'void PLUG_material_occlusion(", start)
    lines = re.findall(r"^\s*'([^']*)'\s*\+\s*#10", pas[start:end], re.M)
    return "\n".join(lines)


VERTEX = """#version 330
void main(){
    gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.);
}
"""
GLOBALS = """#version 330
#define RIDER_PORTRAIT_SHAPE
out vec4 result;
float rsPortrait,rsMoist,rsFilm,rsEye,rsThermal,rsOrbit,raSky;
float rsSkinMark=0.,rsBlush=0.,rsGrain=0.,rsAnimeFace=0.;
vec3 rsSmoothNormal=vec3(0.,0.,1.),rsPosition=vec3(0.,1.62,0.);
"""
PROBE = """
void main(){
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    int zone=pixel.y/9;
    rsPortrait=zone==0?0.:1.;
    rsOrbit=zone==2?1.:0.;
    rsFilm=zone==3?1.:0.;
    rsEye=zone==4?1.:0.;
    rsThermal=zone==5?1.:0.;
    rsMoist=float(pixel.y%9)/8.;
    float brightness[6]=float[6](0.,.001,.02,.1,1.,16.);
    float nl=float(pixel.x%65)/32.-1.;
    vec3 L=vec3(sqrt(max(0.,1.-nl*nl)),0.,nl);
    float m=1.,r=0.;
    vec3 diff=vec3(0.),spec=vec3(brightness[pixel.x/65]),sky=spec;
    PLUG_material_metallic_roughness(m,r);
    PLUG_physical_light_surface(diff,spec,L,rsSmoothNormal,rsSmoothNormal);
    PLUG_rider_environment_surface(diff,sky,vec3(.3),rsSmoothNormal,rsSmoothNormal,vec3(.5));
    result=vec4(m,r,spec.g,sky.g);
}
"""


def check(ctx, hooks):
    width, height = 65 * 6, 9 * 6
    shader = ctx.program(vertex_shader=VERTEX, fragment_shader=GLOBALS + hooks + PROBE)
    vao = ctx.vertex_array(shader, [])
    target = ctx.simple_framebuffer((width, height), components=4, dtype="f4")
    try:
        target.use()
        vao.render(gl.TRIANGLES, vertices=3)
        data = np.frombuffer(target.read(components=4, dtype="f4"), dtype="f4")
        # zone, moisture, incident intensity, cosine to light, output channel
        data = data.reshape(6, 9, 6, 65, 4)
    finally:
        for obj in (target, vao, shader):
            obj.release()

    assert np.isfinite(data).all() and data.min() >= 0
    metal, rough, direct, ambient = np.moveaxis(data, -1, 0)
    assert not metal.any()
    assert not direct[:, :, 0].any() and not ambient[:, :, 0].any()
    assert not direct[:4, :, :, :33].any(), "Backlit skin reflected the sun"
    assert np.all(rough[:4] >= 0.32) and np.all(rough[5] > 0.8)
    assert np.all(np.diff(rough[:4], axis=1) <= 1e-6)
    assert np.all(np.diff(direct[:4], axis=3) >= -1e-6)
    assert np.all(np.diff(direct[:4], axis=1) >= -1e-6)
    assert np.all(np.diff(ambient[:4], axis=1) >= -1e-6)
    assert np.all(ambient[:4, 0] < 0.007) and ambient[:4].max() < 0.013
    assert not ambient[5].any()
    assert (ambient[2, :, 1:] < ambient[1, :, 1:]).all()
    assert direct[:3].max() < 0.12 and direct[3].max() < 0.22
    # Eye must pass the input, even when the ordinary skin response saturates.
    incoming = np.array([0, 0.001, 0.02, 0.1, 1, 16], dtype="f4")[None, :, None]
    assert np.allclose(direct[4], incoming) and np.allclose(ambient[4], incoming)
    assert np.allclose(rough[4], 0.22)
    for i, area in enumerate(("limb", "face")):
        sun = direct[i, :, -1, -1]
        sky = ambient[i, :, -1, -1]
        assert 0.02 < sun[0] < sun[-1] and 0 < sky[0] < sky[-1]
        assert (rough[i, 0] > rough[i, -1]).all()
        print(
            f"{area} dry to damp: direct {sun[0]:.5f} -> {sun[-1]:.5f}, "
            f"sky {sky[0]:.5f} -> {sky[-1]:.5f}"
        )
    print(f"PASS {width * height} skin lighting samples", ctx.info["GL_RENDERER"])


def check_tissue_shadows(ctx, path):
    """Compile both real hooks in the same order used by a rider material."""
    skin = path.read_text(encoding="utf-8-sig")
    start = skin.index("'void PLUG_material_occlusion(", skin.index("'void PLUG_rider_environment_surface(", skin.index("rsTissueSpan")))
    hooks = skin[start:skin.index("'void PLUG_physical_light_contribution(", start)]
    hooks = "\n".join(re.findall(r"'([^']*)'\s*\+\s*#10", hooks))
    source = path.with_name("RiderScreenLighting.pas").read_text(encoding="utf-8-sig")
    code = source.split("const RIDER_SCREEN_SUN_GLSL =", 1)[1].split("implementation", 1)[0]
    code = "\n".join(re.findall(r"^\s*'([^']*)'#10", code, re.M))
    code = code.replace("/* PLUG: rider_shadow_diffusion (span) */", "PLUG_rider_shadow_diffusion(span);")
    frag = GLOBALS + "float rsTissueSpan;\n" + hooks + "\n" + code + """
void main(){
    int zone=int(gl_FragCoord.y);
    rsTissueSpan=zone==0?.24:(zone==1?1.2:4.);
    rsEye=zone==3?1.:0.;
    rsThermal=zone==4?1.:0.;
    rsSkinMark=zone==5?-2.4:(zone==6?.68:0.);
    vec4 bounce=vec4(1.);
    PLUG_material_occlusion(bounce);
    result=vec4(bounce.rgb,riderSunVisibility(.25));
}
"""
    width, height = 41, 7
    program = ctx.program(vertex_shader=VERTEX, fragment_shader=frag)
    vao = ctx.vertex_array(program, [])
    target = ctx.simple_framebuffer((width, height), components=4, dtype="f4")
    tex = ctx.texture((width, height), 1, dtype="f4")
    split = width // 2
    try:
        # Keep the direction identical within rows for centred sampling.
        boundary = np.broadcast_to(np.arange(width) >= split, (height, width))
        tex.write(np.ascontiguousarray(boundary, dtype="f4").tobytes())
        tex.filter = gl.NEAREST, gl.NEAREST
        tex.repeat_x = tex.repeat_y = False
        tex.use(0)
        program["riderScreenShadow"] = 0
        program["riderScreenView"] = (0, 0, width, height)
        target.use()

        def run(strength):
            program["riderScreenStrength"] = strength
            vao.render(gl.TRIANGLES, vertices=3)
            return np.frombuffer(target.read(components=4, dtype="f4"), dtype="f4").reshape(height, width, 4)

        assert np.allclose(run(0)[:, :, 3], .77)
        result = run(1)
        assert np.isfinite(result).all() and result.min() >= 0 and result.max() <= 1
        vis = result[:, :, 3]
        assert np.allclose(vis.sum(axis=1), split)
        assert (np.diff(vis) <= 1e-6).all()
        assert np.allclose(vis[[0, 3, 4, 5]], (~boundary)[[0, 3, 4, 5]])
        assert np.allclose(vis[:, :split - 2], 1) and np.allclose(vis[:, split + 2:], 0)
        assert 0 < vis[1, split] < vis[2, split] < .5
        assert np.allclose(result[:6, :, :3], 1)
        rgb = result[-1, 0, :3]
        assert .44 < rgb[2] < rgb[1] < rgb[0] < .66
        print("PASS projected skin shadows, crease and non-skin controls", rgb)
    finally:
        for obj in (tex, target, vao, program):
            obj.release()


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Enable assertions for this test")
    path = Path(__file__).resolve().parents[2] / "Bikeparametric/RiderSkinShader.pas"
    with gl.create_standalone_context(require=330) as context:
        check(context, material_hooks(path))
        check_tissue_shadows(context, path)
