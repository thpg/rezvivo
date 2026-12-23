"""CPU-only GLSL link checks. No OpenGL context, game launch or GPU work."""
from pathlib import Path
import argparse
import re
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--validator', required=True, type=Path)
parser.add_argument('--output', required=True, type=Path)
args = parser.parse_args()
osm = Path(__file__).resolve().parents[2] / 'Osm3d'
subprocess.run(['python', str(osm/'tools/embed_building_shaders.py'), '--check'], check=True)
lib = (osm/'Osm3dGlslLib.pas').read_text(encoding='utf-8-sig')
lib = lib.split('GLSL_PBR_HELPERS =', 1)[1].split('GLSL_COTANGENT_FRAME', 1)[0]
helpers = '\n'.join(m.group(1).replace("''", "'")
                    for m in re.finditer(r"^\s*'((?:[^']|'')*)'", lib, re.M))
args.output.mkdir(parents=True, exist_ok=True)
shadow_source = (osm/'Osm3dRiderShadow.pas').read_text(encoding='utf-8-sig')
shadow_source = shadow_source.split('RIDER_SHADOW_GLSL =', 1)[1].split('\nimplementation', 1)[0]
shadow_source = '\n'.join(m.group(1).replace("''", "'")
                         for m in re.finditer(r"^\s*'((?:[^']|'')*)'", shadow_source, re.M))
shadow_source = '#define GC_SURFACE_RECEIVER\n' + shadow_source.replace('PLUG_fragment_modify', 'bld_unusedGroundTint')
eye = '''
vec4 position_eye_to_world_space(vec4 p) {return p;}
vec3 direction_world_to_eye_space(vec3 d) {return d;}
vec3 direction_eye_to_world_space(vec3 d) {return d;}
'''
# Mirror the libraries prepended by Osm3dBuildingComposite. Validation
# should compile the production helpers, including the actual RTX fallback.
rtx = (osm/'Osm3dRtxMaterials.pas').read_text(encoding='utf-8-sig')
rtx = rtx.split('const RTX_MATERIAL_GLSL =', 1)[1].split('\nimplementation', 1)[0]
rtx = '\n'.join(m.group(1).replace("''", "'")
                for m in re.finditer(r"^\s*'((?:[^']|''] )*)'", rtx, re.M))
lighting = (osm/'shaders/scene_lighting.glsl').read_text(encoding='utf-8')
emission = (osm.parent/'Bikeparametric/SceneDaylight.pas').read_text(encoding='utf-8-sig')
emission = emission.split('SCREEN_EMISSION_GLSL =', 1)[1].split('RideHours:', 1)[0]
lighting += '\n'.join(re.findall(r"^\s*'([^']*)'#10", emission, re.M)) + '\n'
snow = (osm/'shaders/snow_surface.glsl').read_text(encoding='utf-8')
for kind in ('material', 'detail'):
    vertex = (osm/f'shaders/building_{kind}.vs.glsl').read_text()
    fragment = (osm/f'shaders/building_{kind}.glsl').read_text()
    for native, shadow in ((False, False), (False, True), (True, False)):
        name = f'{kind}-' + ('native' if native else 'shadow' if shadow else 'composite')
        defines = '#version 330 compatibility\n#define PI 3.141592653589793\n'
        if native:
            defines += '#define BLD_NATIVE_LIGHTING\n'
        else:
            if shadow:
                defines += '#define GC_RIDER_SHADOW\n#define GC_RIDER_ATLAS\n'
        vs = defines + vertex + '''
attribute vec3 testPosition;
void main() {
    vec4 p=vec4(testPosition,1.0); vec3 n=vec3(0,0,1);
'''
        if kind == 'detail':
            vs += 'PLUG_vertex_object_space_change(p,n);\n'
        vs += 'PLUG_vertex_object_space(p,n); gl_Position=p; }\n'
        libraries = [rtx] if kind == 'material' else []
        if not native:
            libraries.append(shadow_source)
        libraries.append(lighting)
        if kind == 'material':
            libraries.append(snow)
        source = '\n'.join([*libraries, helpers, fragment])
        if native:
            source += (osm/f'shaders/building_{kind}.native.glsl').read_text()
        fs = defines + source + eye + '''
void main() {
    vec4 color=vec4(1); vec3 n=vec3(0,0,1);
    PLUG_fragment_eye_space(vec4(1,2,-20,1),n);
    PLUG_main_texture_apply(color,n);
'''
        if native:
            fs += 'float m=0.0, r=0.5; PLUG_material_metallic_roughness(m,r); color.rgb*=r+m;\n'
            if kind == 'material':
                fs += 'vec3 emission=vec3(0); PLUG_material_emissive(emission); color.rgb+=emission;\n'
                fs += 'float scale=1.0; PLUG_light_scale(scale,n,vec3(0,1,0)); color.rgb*=scale;\n'
        fs += 'gl_FragColor=color; }\n'
        vp, fp = args.output/f'{name}.vert', args.output/f'{name}.frag'
        vp.write_text(vs, encoding='utf-8')
        fp.write_text(fs, encoding='utf-8')
        run = subprocess.run([str(args.validator), '-l', str(vp), str(fp)],
                             capture_output=True, text=True)
        (args.output/f'{name}.log').write_text(run.stdout+run.stderr, encoding='utf-8')
        if run.returncode:
            raise SystemExit(run.stdout+run.stderr)
        print(f'PASS: {name} GLSL compile + vertex/fragment link')
