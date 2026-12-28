"""Exercise the actual ground fragment's packed flags at interpolation boundaries.
Run with Python, ModernGL and numpy. No map data or window is required.
"""
from pathlib import Path
import re

import moderngl
import numpy as np


ROOT = Path(__file__).resolve().parents[2] / "Osm3d"


def glsl(name):
    source = (ROOT / name).read_text(encoding="utf-8-sig")
    return "\n".join(line.replace("''", "'") for line in
                     re.findall(r"^\s*'(.*)'\s*\+\s*#10", source, re.M))


def function(text, signature):
    start = text.index(signature)
    return text[start:text.index("\n}", start) + 2]


def main():
    ground = glsl("Osm3dGroundComposite.pas")
    material = glsl("shaders/road_material.glsl.inc")
    unpaved = glsl("shaders/unpaved_material.glsl.inc")
    # Use the production decode and branch, including the zero-condition case.
    decoder = re.search(r"float roadBits\s*=[^;]+;", ground).group()
    gate = re.search(r"bool unpaved\s*=[^;]+;", ground).group()
    edge = (re.search(r"bool junction=roadBits[^;]+;", ground).group() +
            re.search(r"vergeEdge=rp_unpavedEdge\([^;]+;", ground).group())
    assert "rp_unpavedCoverage(vRoadCoord,vergeEdge," in ground
    assert not re.search(r"vRoadStyle\.z\s*(?:[<>]|/\s*(?:256|512))", ground)
    ctx = moderngl.create_standalone_context(require=330)
    vertex = """#version 330
        out float err;
        void main() {
            vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
            float w=gl_VertexID==0?0.31:1.75;
            gl_Position=vec4((2.*p-1.)*w,0.,w);
            err=gl_VertexID==0?-0.00031:0.00031;
        }"""
    fragment = "\n".join([
        "#version 330",
        function(material, "vec3 rp_stoneKey("),
        function(material, "vec3 rp_gritGradient("),
        function(unpaved, "float rp_unpavedEdge("),
        function(unpaved, "float rp_unpavedCoverage("),
        """in float err;
        uniform float word, delta;
        out vec4 result;
        void main(){
            float d=(gl_FragCoord.x-0.5)/256.;
            vec4 vRoadStyle=vec4(0.,1.,word+delta+err,0.);
            bool proceduralRoad=true;""",
        decoder, gate,
        """ vec4 vRoadCoord=vec4(0.,1.75-d,3.5,1.);
            // The binder initializes a junction without a land contact
            // to 16 metres. Its UVs alone can never expose grass.
            vec4 vDirtReach=vec4((word==512. || word>=1536.) ? 16. : 0.);
            float vergeEdge;""",
        edge,
        """ float cov=rp_unpavedCoverage(vRoadCoord,vergeEdge,vec2(23.1,-8.7),0.012);
            result=vec4(roadBits,unpaved?1.:0.,cov,vRoadStyle.z);
        }"""])
    program = ctx.program(vertex_shader=vertex, fragment_shader=fragment)
    vao = ctx.vertex_array(program, [])
    fb = ctx.simple_framebuffer((257, 16), components=4, dtype="f4")
    fb.use()
    for word in (0, 256, 512, 1024, 1040, 1104, 1536, 1552):
        program["word"] = word
        reference = None
        for delta in (-0.0007, 0.0007, 0.0):
            program["delta"] = delta
            vao.render(vertices=3)
            rgba = np.frombuffer(fb.read(components=4, dtype="f4"),
                                 dtype="f4").reshape(16, 257, 4)
            assert np.all(rgba[:, :, 0] == word)
            assert np.all(rgba[:, :, 1] == (word >= 1024))
            if delta < 0:
                assert rgba[:, :, 3].max() < word
            elif delta > 0:
                assert rgba[:, :, 3].min() > word
            coverage = rgba[:, :, 2]
            if reference is not None:
                np.testing.assert_array_equal(reference, coverage)
            reference = coverage
            if word & 512:
                assert np.all(coverage == 1)
            else:
                assert np.all(coverage[:, 0] == 0) and np.all(coverage[:, -1] == 1)
                assert np.all(np.diff(coverage, axis=1) >= 0)
                assert np.any((coverage > 0) & (coverage < 1))
    print("PASS packed ground flags and continuous dirt coverage, 8 words x 3 perturbations")


    # A branch whose only two end points are on opposite banks. Vary the
    # bank material at the same time and use a large registered page id.
    start = ground.index("vDirtReach=vec4(0.);")
    unpack = ground[start:ground.index("vGroundMaterialId = materialId;", start)]
    vs = """#version 330
        out vec4 vDirtReach;
        out vec4 vRoadStyle;
        void main(){
            float side=float(gl_VertexID&1);
            vec2 p=vec2(side,float(gl_VertexID>>1));
            gl_Position=vec4(p*2.-1.,0.,1.);
            vec4 roadCoord=vec4(0.,6.,6.5,14953.25);
            vec2 banks=mix(vec2(0.,3.5),vec2(3.5,0.),side);
            vec4 roadStyle=vec4(vec2(1.+side)+banks/64.,1024.,0.);
            float materialId=31.;
            vec4 vRoadCoord=roadCoord;
            vRoadStyle=roadStyle;
        """ + unpack + "\n}"
    fs = "\n".join([
        "#version 330",
        function(material, "vec3 rp_stoneKey("),
        function(material, "vec3 rp_gritGradient("),
        function(unpaved, "float rp_unpavedEdge("),
        function(unpaved, "float rp_unpavedCoverage("),
        """in vec4 vDirtReach;
        in vec4 vRoadStyle;
        out vec4 result;
        void main(){
            vec4 vRoadCoord=vec4(0.,6.,6.5,14953.25);
            float vergeEdge;""",
        decoder, edge,
        """float cov=rp_unpavedCoverage(vRoadCoord,vergeEdge,vec2(23.1,-8.7),0.012);
           result=vec4(vergeEdge,cov,vRoadStyle.x,vDirtReach.z);
        }"""])
    branch = ctx.program(vertex_shader=vs, fragment_shader=fs)
    ctx.vertex_array(branch, []).render(mode=moderngl.TRIANGLE_STRIP, vertices=4)
    values = np.frombuffer(fb.read(components=4, dtype="f4"), dtype="f4").reshape(16, 257, 4)
    x = (np.arange(257) + .5) / 257
    np.testing.assert_allclose(values[0, :, 0], np.minimum(x, 1-x)*3.5, atol=1e-5)
    np.testing.assert_allclose(values[0, :, 2], 1+x, atol=1e-5)
    assert np.all(values[:, [0, -1], 1] == 0) and np.all(values[:, 60:-60, 1] == 1)
    assert np.all(np.abs(values[:, :, 3]-.25) < 1e-6)
    print("PASS opposite dirt banks, continuous branch, land codes and profile weight")

    # In a polygonal junction, UV distance to a strip is meaningless.
    # Vary that distance by metres while keeping the same welded banks.
    for transverse, shift in ((0., 1), (1.65, 512), (5.2, 1)):
        uv = f"0.,{transverse},6.5,"
        jvs = vs.replace("1024.", "1536.").replace("0.,6.,6.5,", uv)
        jvs = jvs.replace("vec2(1.+side)+banks/64.",
                          f"vec2(1.+side)*262144.+(511.-banks*32.)*{shift}.")
        jfs = fs.replace("0.,6.,6.5,", uv)
        patch = ctx.program(vertex_shader=jvs, fragment_shader=jfs)
        ctx.vertex_array(patch, []).render(mode=moderngl.TRIANGLE_STRIP, vertices=4)
        pixels = np.frombuffer(fb.read(components=4, dtype="f4"), dtype="f4").reshape(16, 257, 4)
        np.testing.assert_allclose(pixels[..., :3], values[..., :3], atol=1e-5)
        if shift == 1:
            assert np.all(pixels[..., 3] > 15.9)
        else:
            np.testing.assert_allclose(pixels[0, :, 3], 3.5*x, atol=1e-5)
    print("PASS junction shoulders follow terrain contacts independently of road UVs")

    # A cut through the shoulder must stop a metre inside the nominal
    # ribbon. Only the marked end has actual gravel touching the road.
    cut_vs = vs.replace("6.,6.5,14953.25", ".70,3.5,14953.25").replace(
        "mix(vec2(0.,3.5),vec2(3.5,0.),side)", "vec2(side-1.,0.)")
    cut_fs = fs.replace("6.,6.5,14953.25", ".70,3.5,14953.25")
    cut = ctx.program(vertex_shader=cut_vs, fragment_shader=cut_fs)
    ctx.vertex_array(cut, []).render(mode=moderngl.TRIANGLE_STRIP, vertices=4)
    values = np.frombuffer(fb.read(components=4, dtype="f4"), dtype="f4").reshape(16, 257, 4)
    np.testing.assert_allclose(values[0, :, 0], x * 1.05, atol=1e-5)
    np.testing.assert_allclose(values[0, :, 2], 1+x, atol=1e-5)
    assert np.all(values[:, 0, 1] == 0) and np.all(values[:, -1, 1] == 1)
    print("PASS shortened gravel shoulder and ordinary interior")


if __name__ == "__main__":
    main()
