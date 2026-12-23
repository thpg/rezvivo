#ifndef RZ_MATERIAL_ID_ATTRIBUTE
#define RZ_MATERIAL_ID_ATTRIBUTE
attribute float materialId;
#endif
attribute vec2 bldUV;
attribute vec3 bldNormal;
attribute vec4 bldInfo;
uniform mat4 castle_ModelMatrix;
uniform vec3 gc_rider_camera;
varying vec3 vBldShadowPosition;
varying float vBldMatId;
varying vec2 vBldUV;
varying vec3 vBldNormalOS;
varying vec2 vBldMetric;
varying vec2 vBldSnowXZ;
// Height shares a flat slot with the two per-face keys. Interpolating
// footing and eave independently used to switch trim at exact floor limits.
flat varying vec4 vBldSeed;

void PLUG_vertex_object_space(const in vec4 vertex_object,
                              const in vec3 normal_object)
{
    vBldMatId = materialId;
    vBldUV = bldUV;
    vBldNormalOS = bldNormal;
    vBldSnowXZ = mod(castle_ModelMatrix[3].xz,4096.0)+(mat3(castle_ModelMatrix)*vertex_object.xyz).xz;
    vBldMetric = bldInfo.xy;
    vBldSeed = vec4(bldInfo.zw, floor((bldInfo.x+bldInfo.y)*100.0+0.5)*0.01,0.);
    if (bldInfo.w < -1.5) {
        float height = floor(bldInfo.y/512.)*.01;
        vBldMetric.y = height-bldInfo.x;
        vBldSeed = vec4(bldInfo.z,393216.+mod(bldInfo.y,512.),height,-1.-bldInfo.w);
    }
    // Exact RGB24 + bounded surface payload in baked architectural meshes.
    // Flat transport avoids interpolation of packed integers at long range.
    if (bldUV.y <= -1000000.0) {
        vBldSeed = vec4(bldUV,bldInfo.w,0.);
        // Packed colour travels flat; the unused atlas UV carries the same
        // house identity and height on every authored component.
        vBldUV = bldInfo.zw;
    }
    // Subtract before interpolation; never reconstruct distant geometry by
    // undoing the camera rotation in the fragment shader.
    vBldShadowPosition = (castle_ModelMatrix * vertex_object).xyz - gc_rider_camera;
}
