"""Render the production water fragment shader and detect crossed wave grids."""
from contextlib import nullcontext
from pathlib import Path
import re
import sys

import moderngl
import numpy as np


SHADER = Path(__file__).resolve().parents[2] / "Osm3d" / "Osm3dWaterShader.pas"
SIZE = 512


def fragment_shader(path):
    source = path.read_text(encoding="utf-8-sig")

    def block(name):
        body = source.split(f"  {name}: AnsiString =", 1)[1].split("#10;", 1)[0]
        parts = re.findall(r"'((?:[^']|'')*)'", body)
        return "\n".join(s.replace("''", "'") for s in parts) + "\n"

    water = block("WATER_NOISE_GLSL") + block("WATER_FRAGMENT_GLSL")
    # Replace the three mesh interpolants with a uniform test plane.
    water = water.replace("flat varying float water_scale;", "uniform float water_scale;")
    water = water.replace("varying float water_mat_id;", "const float water_mat_id=20.;")
    water = water.replace("varying vec2 water_data;", "vec2 water_data;")
    return """#version 330
        uniform vec2 center;
        uniform float stepMetres, rz_available, rz_capture;
        vec4 position_eye_to_world_space(vec4 v) { return v; }
        vec3 rzEnvironment(vec3 sky) { return sky; }
        float rzSunDisc(vec3 ray, vec3 sun) { return 0.; }
        out vec4 result;
    """ + "\n" + water + """
        void main() {
            vec2 p = (gl_FragCoord.xy - 256.) * stepMetres;
            water_data = center + p;
            gWaterToCamera = vec3(-p.x, 5., -p.y);
            vec4 color = vec4(0.);
            PLUG_fragment_modify(color);
            result = rz_surface.w > .55 ? color : rzWaterRequest;
        }
    """


def crossed_power(normals):
    # Directions are unoriented. Count pairs of bands separated by 75..90
    # degrees. A single wind direction, even a diagonal one, scores low.
    slope = normals[:, :, (0, 2)] * 2.0 - 1.0
    slope -= slope.mean(axis=(0, 1))
    window = np.outer(np.hanning(SIZE), np.hanning(SIZE))
    power = sum(abs(np.fft.fft2(component * window)) ** 2 for component in slope.transpose(2, 0, 1))
    frequencies = np.fft.fftfreq(SIZE)
    angle = np.arctan2(frequencies[:, None], frequencies[None, :]) % np.pi
    energy = np.histogram(angle, bins=36, range=(0, np.pi), weights=power)[0]
    assert energy.sum() > 0, "missing water normals"
    energy /= energy.sum()
    return sum(energy @ np.roll(energy, i) for i in range(15, 22))


def check(ctx, path):
    program = ctx.program(vertex_shader="""#version 330
        void main() {
            vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
            gl_Position = vec4(p*2.-1.,0.,1.);
        }""", fragment_shader=fragment_shader(path))
    plane = ctx.vertex_array(program, [])
    target = ctx.simple_framebuffer((SIZE, SIZE), components=4, dtype="f4")
    target.use()
    for name, value in (("wave_size", 1.), ("sea_state", .45), ("water_skip_zero", 1.)):
        program[name].value = value

    def draw(scale, width, time, center, origin=(0., 0.), ice=False):
        hi = np.array(origin, dtype=np.float32)
        lo = np.array(origin, dtype=np.float64) - hi
        program["waterOriginHi"].value = tuple(hi)
        program["waterOriginLo"].value = tuple(lo)
        program["water_scale"].value = scale
        program["stepMetres"].value = width / SIZE
        program["time"].value = time
        program["center"].value = tuple(center)
        program["rz_surface"].value = (1., 1.5, .5, float(ice))
        plane.render(moderngl.TRIANGLES, vertices=3)
        data = np.frombuffer(target.read(components=4, dtype="f4"), np.float32)
        assert np.isfinite(data).all()
        return data.reshape(SIZE, SIZE, 4)

    # At this footprint the actual distance filter suppresses capillary
    # ripples. They must not be able to hide a grid in the long waves.
    for scale in (.0658, 1.):
        scores = []
        for i in range(4):
            normals = draw(scale, 640 * scale, 11.4 + 62 * i, (28 + 868 * i, 237 - 163 * i))
            scores.append(crossed_power(normals))
            assert normals[:, :, (0, 2)].std() > .012, "swell vanished"
        print(f"Scale {scale}, perpendicular power = {np.mean(scores):.5f}")
        assert max(scores) < .04, "a rectangular pattern is visible in the swell"

    origin = np.array([8388414.38056, -4194287.862])
    shift = np.array([435.75, -595.25])
    center = shift * .5
    for scale in (.005, .01, .0658, .1451, 1., None):
        ice = scale is None
        width = 32. if ice else scale * 11.
        args = (scale or 1., width)
        a = draw(*args, 42.32, center, origin, ice)
        b = draw(*args, 42.32, center - shift, origin + shift, ice)
        c = draw(*args, 42.65, center, origin, ice)
        drift = np.sqrt(np.mean((a - b) ** 2))
        motion = np.sqrt(np.mean((a - c) ** 2))
        print(f"Scale {scale or 'ice'}, tile drift = {drift:.6f}, motion = {motion:.6f}")
        assert drift < .001, "surface moved when changing tile origin"
        if ice:
            assert np.array_equal(a, c) and a[:, :, 0].std() > .005, "unstable or missing ice"
        else:
            assert motion > .003, "wave clock has no effect"


if __name__ == "__main__":
    if sys.platform == "win32":
        from McpHarness import GPULock
        lock = GPULock()
    else:
        lock = nullcontext()
    with lock, moderngl.create_standalone_context(require=330) as context:
        check(context, SHADER)
    print("PASS swell directions, tile phase, wave motion and frozen water")
