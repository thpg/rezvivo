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
varying vec3 vBldProjection;
#ifndef GL_ES
uniform mat4 castle_ModelViewMatrix;
#endif
uniform vec4 u_bld_planes[24];
uniform vec4 u_bld_mapping[24];
uniform vec4 u_bld_rooms[24];
varying vec2 vBldSnowXZ;
// Height shares a flat slot with the two per-face keys. Interpolating
// footing and eave independently used to switch trim at exact floor limits.
flat varying vec4 vBldSeed;

void PLUG_vertex_object_space(const in vec4 vertex_object,
                              const in vec3 normal_object)
{
    vec3 world = (castle_ModelMatrix * vertex_object).xyz;
    vBldMatId = materialId;
    vBldUV = bldUV;
    vBldNormalOS = bldNormal;
    vBldProjection=vec3(0.);
    vec2 rooms=vec2(0.);
    if(materialId<0.) {
        int id=int(clamp(-materialId-1.,0.,23.));
        vec4 plane=u_bld_planes[id],grid=u_bld_mapping[id];
        vec3 n=vec3(plane.x,0.,plane.y);
        vec3 t=vec3(plane.y,0.,-plane.x);
        vec3 eye=(castle_ModelViewMatrix*vertex_object).xyz;
        // Tiles are translated rigidly. Interpolate the homogeneous
        // intersection with the *wall*, including over recessed glass,
        // frame sides and sill tops. All fragments on a ray agree.
        vec3 ray=eye*mat3(castle_ModelViewMatrix);
        float den=dot(ray,n);
        float depth=plane.z-dot(vertex_object.xyz,n);
        vec2 st=vec2(dot(t,vertex_object.xyz),vertex_object.y)*grid.xy+grid.zw;
        vec2 correction=vec2(dot(t,ray),ray.y)*grid.xy*depth;
        // A curtain wall follows the chord coordinates on its real
        // geometry. Projecting it on a flat wall would make the ribs
        // slide across the glass as the camera passes the building.
        vBldProjection=plane.w<0. ? vec3(st,1.) : vec3(st*den+correction,den);
        if(plane.w!=0.) {
            vec4 r=u_bld_rooms[id];
            vec2 wall=vec2(dot(t,vertex_object.xyz),vertex_object.y);
            // The plane and its glass cover share a room index at any
            // viewing angle. Reuse the pane UV slot for the full strip.
            float house=floor(bldInfo.z+.5);
            vec2 room=(wall-r.zw)*r.xy+vec2(mod(house,191.),mod(floor(house/191.),173.));
            // The same building can contain several identically sized wings.
            room+=mod(floor(vec2(r.z,plane.z)*.125),127.);
            if(plane.w>0.)
                room=room*den+vec2(dot(t,ray),ray.y)*depth*r.xy;
            rooms=room;
            vBldMatId=-32.;
        }
        // Both sides of the trim are visible. Choose the closest
        // orientation to avoid a zero vector midway through the blend.
        if(dot(n,bldNormal)<0.)n=-n;
        if(plane.w>=0.)
            vBldNormalOS=mix(bldNormal,n,smoothstep(54.,88.,length(eye)));
    }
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
        vBldSeed = vec4(bldUV,bldInfo.w,bldInfo.z);
        // Keep the house or pane id flat too. Even a sub-integer drift
        // inside a triangle becomes flashing pixels after hashing.
        vBldUV = bldInfo.zw;
        // PanelUV: do not interpolate the packed word. The high two bits
        // select a grid corner, the low two fields set integral repeats.
        float bits = -bldUV.y - 1000000.0;
        float kind = floor(bits / 65536.0);
        if (kind == 7.0 || (kind >= 9.0 && kind <= 22.0)) {
            float corner = floor(mod(bits,65536.0)/16384.0);
            float grid = mod(bits,16384.0);
            vBldMetric = vec2(mod(corner,2.),floor(corner*.5)) *
                         vec2(mod(grid,128.),floor(grid/128.));
            vBldSeed.y += corner*16384.0;
            vBldSeed.z = bldInfo.z;
            vBldSeed.w = floor(grid/128.);
            // Dressed open cuts use horizontal courses. The tops of the
            // panels may slope, and adjacent panels may differ in height.
            if (kind==19. && abs(bldNormal.y)<.2) vBldMetric.y=world.y*1.04;
        }
    }
    // Authored grid/paint uses neither the unpainted wall palette
    // nor the UV slot reserved for recessed individual panes.
    if(vBldMatId< -24.5)vBldUV=rooms;
    // Subtract before interpolation; never reconstruct distant geometry by
    // undoing the camera rotation in the fragment shader.
    vBldShadowPosition = world - gc_rider_camera;
}
