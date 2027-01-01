{ Generated from building_material.glsl by tools/embed_building_shaders.py. }
  '// Shared surface evaluation for native CGE shadows and the composite sun path.' + #10 +
  '// All random coordinates are building local; no frame/time or world-position hash.' + #10 +
  '#define U_BLD_MAT_COUNT 16' + #10 +
  'uniform sampler2D u_bld_atlas;' + #10 +
  'uniform sampler2D u_bld_normal_atlas;' + #10 +
  'uniform sampler2D u_bld_mask_atlas;' + #10 +
  'uniform sampler2D u_bld_glow_atlas;' + #10 +
  'uniform int u_bld_grid_cols;' + #10 +
  'uniform int u_bld_grid_rows;' + #10 +
  'uniform float u_bld_cell_inset;' + #10 +
  'uniform vec3 u_bld_fallback_rgb[U_BLD_MAT_COUNT];' + #10 +
  'uniform float u_bld_metallic[U_BLD_MAT_COUNT];' + #10 +
  'uniform float u_bld_tint_amount[U_BLD_MAT_COUNT];' + #10 +
  'uniform vec3 u_bld_photo_tints[32];' + #10 +
  'uniform vec4 u_bld_window_patterns[8];' + #10 +
  '#ifndef GC_SUN_DIR_UNIFORM' + #10 +
  '#define GC_SUN_DIR_UNIFORM' + #10 +
  'uniform vec3 gc_SunDirToward;' + #10 +
  '#endif' + #10 +
  'uniform vec3 u_sky_zenith;' + #10 +
  'uniform vec3 u_sky_horizon;' + #10 +
  'uniform vec3 u_sky_ground;' + #10 +
  'uniform float u_bld_reflect_strength;' + #10 +
  'uniform float u_bld_window_tilt;' + #10 +
  'varying float vBldMatId;' + #10 +
  'varying vec2 vBldUV;' + #10 +
  'varying vec3 vBldNormalOS;' + #10 +
  'varying vec3 vBldShadowPosition;' + #10 +
  'varying vec2 vBldMetric;' + #10 +
  'varying vec3 vBldProjection;' + #10 +
  'uniform sampler2D u_bld_facade_sheet;' + #10 +
  'varying vec2 vBldSnowXZ;' + #10 +
  '// Height shares a flat slot with the two per-face keys. Interpolating' + #10 +
  '// footing and eave independently used to switch trim at exact floor limits.' + #10 +
  'flat varying vec4 vBldSeed;' + #10 +
  'vec4 position_eye_to_world_space(vec4 p);' + #10 +
  'vec3 direction_world_to_eye_space(vec3 d);' + #10 +
  'vec3 direction_eye_to_world_space(vec3 d);' + #10 +
  '' + #10 +
  'vec3 bldAlbedo=vec3(0), bldNormal=vec3(0,1,0), bldView=vec3(0,0,1), bldEnvironment=vec3(0);' + #10 +
  'vec3 bldSceneLinear=vec3(0); bool bldSceneValid=false;' + #10 +
  'float bldRoughness=1.0, bldMetallic=0.0, bldCavity=1.0;' + #10 +
  'vec4 rzBldRequest=vec4(0);' + #10 +
  'uniform float rz_probe;' + #10 +
  'float bldEyeDistance2=0.;' + #10 +
  '' + #10 +
  'uniform vec4 rz_daylight;' + #10 +
  'uniform bool castle_ScreenEmission;' + #10 +
  'vec3 bldWindowLight=vec3(0.), bldEntryLight=vec3(0.);' + #10 +
  'float bldHash(vec2 p)' + #10 +
  '{' + #10 +
  '    vec3 h = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));' + #10 +
  '    h += dot(h, h.yzx + 33.33);' + #10 +
  '    return fract((h.x + h.y) * h.z);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Value and analytic spatial derivative of the same cubic value noise.' + #10 +
  '// Scalar callers discard the two slope components.' + #10 +
  'vec3 bldNoiseSlope(vec2 p)' + #10 +
  '{' + #10 +
  '    vec2 i=floor(p),f=fract(p);' + #10 +
  '    vec2 w=f*f*(3.-2.*f),dw=6.*f*(1.-f);' + #10 +
  '    float a=bldHash(i),b=bldHash(i+vec2(1,0));' + #10 +
  '    float c=bldHash(i+vec2(0,1)),d=bldHash(i+vec2(1,1));' + #10 +
  '    float low=mix(a,b,w.x),high=mix(c,d,w.x);' + #10 +
  '    return vec3(mix(low,high,w.y),dw*vec2(mix(b-a,d-c,w.y),high-low));' + #10 +
  '}' + #10 +
  '' + #10 +
  'float bldNoise(vec2 p)' + #10 +
  '{' + #10 +
  '    return bldNoiseSlope(p).x;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Smooth threshold and derivative with respect to the input value.' + #10 +
  'vec2 bldThreshold(float lo,float hi,float value)' + #10 +
  '{' + #10 +
  '    float t=clamp((value-lo)/(hi-lo),0.,1.);' + #10 +
  '    return vec2(t*t*(3.-2.*t),6.*t*(1.-t)/(hi-lo));' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec3 bldFrameColor(float seed)' + #10 +
  '{' + #10 +
  '    // Matches BuildingFrameColor; near geometry and painted atlas frames agree.' + #10 +
  '    float kind = mod(floor(seed + 0.5), 5.0);' + #10 +
  '    if (kind < 0.5) return vec3(0.22, 0.19, 0.16);' + #10 +
  '    if (kind < 1.5) return vec3(0.34, 0.36, 0.36);' + #10 +
  '    return vec3(0.76, 0.75, 0.70);' + #10 +
  '}' + #10 +
  '' + #10 +
  'float bldAge(vec2 seed)' + #10 +
  '{' + #10 +
  '    return mix(0.06,0.80,bldHash(seed+3.1))*' + #10 +
  '           mix(0.45,1.0,smoothstep(0.18,0.65,bldHash(seed+7.3)));' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Contact weathering is shared by atlas facades and photo-authored geometry.' + #10 +
  '// It follows ground and roof height rather than arbitrary texture rectangles.' + #10 +
  'vec3 bldWallContact(float footing,float eave,float macro)' + #10 +
  '{' + #10 +
  '    return vec3(1.0-smoothstep(0.08,0.7+macro*0.65,footing),' + #10 +
  '        (1.0-smoothstep(0.12,1.6,footing))*smoothstep(0.33,0.77,macro),' + #10 +
  '        1.0-smoothstep(0.08,0.46,eave));' + #10 +
  '}' + #10 +
  '' + #10 +
  'float bldRectangle(vec2 p, vec2 lo, vec2 hi, vec2 aa)' + #10 +
  '{' + #10 +
  '    vec2 a = smoothstep(lo-aa, lo+aa, p) * (1.0-smoothstep(hi-aa, hi+aa, p));' + #10 +
  '    return a.x*a.y;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// A small sill plant. All distances are on a plane inside the room.' + #10 +
  '// Its silhouette filters out along with the folds, including on oblique views.' + #10 +
  'float bldPlanter(inout vec3 room,vec2 p,vec2 aa,float seed,float detail) {' + #10 +
  '    float typeKey=bldHash(vec2(seed,83.5));' + #10 +
  '    float pixel=max(aa.x,aa.y);' + #10 +
  '    float fade=(1.-smoothstep(.010,.034,pixel))*detail;' + #10 +
  '    if(typeKey<.72 || p.y>.43 || fade<.001) return 1.;' + #10 +
  '    float scale=.72+.48*bldHash(vec2(seed,46.6));' + #10 +
  '    vec2 q=(p-vec2(.17+.66*bldHash(vec2(seed,7.3)),.008))/scale;' + #10 +
  '    if(abs(q.x)>.216 || q.y>.362 || q.y<-.028) return 1.;' + #10 +
  '    float w=clamp(pixel*.6,.001,.02)/scale;' + #10 +
  '    float pot=1.-smoothstep(-w,w,max(abs(q.x)-.048-.13*q.y,abs(q.y-.046)-.046));' + #10 +
  '    float rim=1.-smoothstep(-w,w,max(abs(q.x)-.065,abs(q.y-.084)-.011));' + #10 +
  '    float clay=.69+.31*smoothstep(-.046,.044,q.x);' + #10 +
  '    vec3 terra=mix(vec3(.16,.063,.026),vec3(.18,.157,.129),step(.88,typeKey));' + #10 +
  '    vec3 plantColor=terra*(clay+.24*rim);' + #10 +
  '    vec2 a=q-vec2(0.,.086);' + #10 +
  '    float crown=0.,tone=0.;' + #10 +
  '    // Strips of different lengths bent down by the weight of the leaf tip.' + #10 +
  '    for(int j=0;j<7;j++){' + #10 +
  '        float f=float(j)-3.;' + #10 +
  '        float k=fract(typeKey*37.+float(j)*.61803);' + #10 +
  '        vec2 axis=vec2(f*.053,.22-.012*f*f)*(.76+.31*k);' + #10 +
  '        vec2 leaf=a;' + #10 +
  '        leaf.y+=leaf.x*leaf.x*(1.9+1.6*k);' + #10 +
  '        float h=clamp(dot(leaf,axis)/dot(axis,axis),0.,1.);' + #10 +
  '        float radius=.002+.022*smoothstep(.04,.51,h)*(1.-smoothstep(.63,1.,h));' + #10 +
  '        float blade=1.-smoothstep(radius-w,radius+w,length(leaf-axis*h));' + #10 +
  '        crown=max(crown,blade);' + #10 +
  '        tone=max(tone,blade*(.27+.94*k)*(.55+.55*h));' + #10 +
  '    }' + #10 +
  '    float alpha=max(max(pot,rim),crown)*fade;' + #10 +
  '    plantColor=mix(plantColor,vec3(.061,.108,.028)*tone,crown);' + #10 +
  '    room=mix(room,plantColor,alpha);' + #10 +
  '    return 1.-.84*alpha;' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec3 bldRoom(vec2 p,vec3 ray,float roomSeed,float detail,vec2 aa,out float transmission)' + #10 +
  '{' + #10 +
  '    transmission=1.;' + #10 +
  '    float warm = bldHash(vec2(roomSeed, 13.7));' + #10 +
  '    // A window seen from a distance integrates transmitted daylight over' + #10 +
  '    // the whole pane. Keep its lighting independent of the last texel hit.' + #10 +
  '    vec3 wall=mix(vec3(.032,.050,.064),vec3(.078,.059,.044),warm);' + #10 +
  '    float gather=bldHash(vec2(roomSeed,8.1));' + #10 +
  '    float cloth=bldHash(vec2(roomSeed,1.1));' + #10 +
  '    float width=mix(.071,.497,gather*gather);' + #10 +
  '    float offset=(bldHash(vec2(roomSeed,3.8))-.5)*min(width,.5-width)*1.61;' + #10 +
  '    vec2 openingWidth=clamp(vec2(width+offset,width-offset),.046,.765);' + #10 +
  '    float blind=step(.73,cloth);' + #10 +
  '    float bottom=mix(.12,.79,warm);' + #10 +
  '    vec3 fabric=mix(vec3(.13,.17,.19),vec3(.24,.215,.165),warm);' + #10 +
  '    fabric*=.72+.65*cloth;' + #10 +
  '    float covered=blind*(1.-bottom);' + #10 +
  '    float coverage=mix(min(.98,.89*(openingWidth.x+openingWidth.y)),1.,covered);' + #10 +
  '    vec3 average=mix(wall*.69,fabric,coverage);' + #10 +
  '    // Do not intersect rooms once parallax is subpixel or beyond its distance LOD.' + #10 +
  '    if (detail<=0.001) return average;' + #10 +
  '    // Ray/box intersection behind the window. Distance is in window widths;' + #10 +
  '    // the ceiling, side walls and back wall therefore have real view parallax.' + #10 +
  '    vec3 origin = vec3(p, 0.0);' + #10 +
  '    ray.z = -max(0.08, abs(ray.z));' + #10 +
  '    vec3 safeRay = (step(vec3(0.),ray)*2.-1.)*max(abs(ray),vec3(.00001));' + #10 +
  '    vec3 nearT = (vec3(0,0,-1.7)-origin)/safeRay;' + #10 +
  '    vec3 farT  = (vec3(1,1, 0.0)-origin)/safeRay;' + #10 +
  '    vec3 exitT = max(nearT, farT);' + #10 +
  '    float t = min(exitT.x, min(exitT.y, exitT.z));' + #10 +
  '    vec3 hit = origin + ray * max(0.0,t);' + #10 +
  '    float side = step(exitT.x, min(exitT.y,exitT.z));' + #10 +
  '    float horizontal = step(exitT.y, min(exitT.x,exitT.z));' + #10 +
  '    vec3 room = wall * mix(0.52,1.0,1.0-side*0.5-horizontal*0.3);' + #10 +
  '    room *= mix(0.55,1.0,smoothstep(-1.7,-0.05,hit.z));' + #10 +
  '    // A few broad shapes survive cycling-camera distance without tiny furniture.' + #10 +
  '    float furnishing = smoothstep(0.12,0.16,hit.x)*' + #10 +
  '        (1.0-smoothstep(0.69,0.75,hit.x))*(1.0-smoothstep(0.22,0.30,hit.y));' + #10 +
  '    room *= 1.0-furnishing*0.40;' + #10 +
  '    // A roller shade runs just behind the glass. Side curtains and objects' + #10 +
  '    // on the sill are on separate planes, each with a small depth parallax.' + #10 +
  '    vec2 slope=ray.xy/(-ray.z);' + #10 +
  '    vec2 clothUV=p+slope*.145;' + #10 +
  '    vec2 fold=vec2(clothUV.x,1.-clothUV.x);' + #10 +
  '    float lift=clothUV.y-.48;' + #10 +
  '    float gatherCurve=.92+.29*lift*lift;' + #10 +
  '    vec2 edge=fold-openingWidth*gatherCurve;' + #10 +
  '    float dx=max(.003,aa.x*.68);' + #10 +
  '    float dy=max(.003,aa.y*.68);' + #10 +
  '    float curtain=1.-smoothstep(-dx,dx,min(edge.x,edge.y));' + #10 +
  '    float hem=p.y+.043*slope.y-bottom;' + #10 +
  '    float shade=blind*smoothstep(-dy,dy,hem);' + #10 +
  '    float d=min(fold.x,fold.y);' + #10 +
  '    float bend=lift*lift*(.37+min(gather,.59));' + #10 +
  '    float rib=d*(11.+6.*warm)+cloth+bend;' + #10 +
  '    float roundFold=sin(rib*6.2831853);' + #10 +
  '    float pleat=mix(1.,1.+.139*roundFold-.058*sin(rib*12.56637+cloth),' + #10 +
  '                    (1.-smoothstep(.011,.043,aa.x))*detail);' + #10 +
  '    // Gathered cloth catches less daylight next to the window return.' + #10 +
  '    float lit=.63+.34*smoothstep(-.015,.15,d)+.083*warm;' + #10 +
  '    vec3 nearRoom=mix(room,fabric*(pleat*lit),curtain*.86);' + #10 +
  '    transmission=bldPlanter(nearRoom,p+slope*.078,aa,roomSeed,detail);' + #10 +
  '    float seam=(1.-smoothstep(.002,.006+dy,abs(hem-.016)))*min(1.,.009/dy);' + #10 +
  '    float roll=(1.-.13*seam)*(.88+.21*clamp(hem,0.,1.));' + #10 +
  '    nearRoom=mix(nearRoom,fabric*roll,shade);' + #10 +
  '    transmission=mix(transmission,1.,shade)*(1.-.23*curtain-.13*shade);' + #10 +
  '    float reveal=smoothstep(0.,.085,min(min(p.x,1.-p.x),min(p.y,1.-p.y)));' + #10 +
  '    nearRoom*=.69+.34*reveal;' + #10 +
  '    transmission=mix(1.,transmission*(.80+.20*reveal),detail);' + #10 +
  '    // Fade geometry perception, not the mean luminance of the whole window.' + #10 +
  '    return mix(average,nearRoom,detail);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// The single-bounce target has half the width and height of the screen.' + #10 +
  '// Integrate the narrow reflection lobe at the existing resolution. A slim' + #10 +
  '// cornice may cover only one sample. The current ray owns coverage, so' + #10 +
  '// neither an empty pane nor its frame can borrow a neighbouring hit.' + #10 +
  'vec3 bldReflectedGlass(vec3 sky) {' + #10 +
  '#if defined(GL_ES) || __VERSION__ < 130' + #10 +
  '    return rzEnvironment(sky);' + #10 +
  '#else' + #10 +
  '    if(rz_available<.5 || rz_capture>.5) return sky;' + #10 +
  '    float weight=rz_probe>.5 ? 1.-smoothstep(1444.,2304.,bldEyeDistance2) : 1.;' + #10 +
  '    if(weight<=0.) return sky;' + #10 +
  '    vec2 uv=(gl_FragCoord.xy-rz_view.xy)/rz_view.zw;' + #10 +
  '    if(any(lessThan(uv,vec2(0))) || any(greaterThan(uv,vec2(1))))return sky;' + #10 +
  '    vec2 texel=1./vec2(textureSize(rz_reflection,0));' + #10 +
  '    vec2 lo=.5*texel,hi=vec2(1.)-lo;' + #10 +
  '    vec4 c=texture2D(rz_reflection,clamp(uv,lo,hi));' + #10 +
  '    if(c.a<=.001) return sky;' + #10 +
  '    vec2 d=texel*.76;' + #10 +
  '    vec4 n=texture2D(rz_reflection,clamp(uv+d,lo,hi))+' + #10 +
  '           texture2D(rz_reflection,clamp(uv-d,lo,hi));' + #10 +
  '    d.y=-d.y;' + #10 +
  '    n+=texture2D(rz_reflection,clamp(uv+d,lo,hi))+' + #10 +
  '       texture2D(rz_reflection,clamp(uv-d,lo,hi));' + #10 +
  '    // The target stores premultiplied hit radiance. Normalise by coverage' + #10 +
  '    // before applying the glass response, including partial pixels.' + #10 +
  '    vec3 hit=(n.rgb+c.rgb)/max(n.a+c.a,.001);' + #10 +
  '    return mix(sky,hit,c.a*weight);' + #10 +
  '#endif' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Both atlas openings and real panes use the same dielectric response.' + #10 +
  '// Two air/glass interfaces reflect even at normal incidence. The smooth' + #10 +
  '// lower hemisphere represents unresolved light from ground and neighbours.' + #10 +
  '// Where RTX has a hit its radiance still replaces the sky estimate.' + #10 +
  'vec3 bldGlazing(vec3 viewDir,vec3 n,vec3 interior,float coating) {' + #10 +
  '    vec3 r=reflect(-viewDir,n);' + #10 +
  '    // Wide, world-locked lobes approximate the sky and the darker,' + #10 +
  '    // built-up part of the horizon when a ray misses the reflection buffer.' + #10 +
  '    // They never depend on the window index, wall LOD or camera position.' + #10 +
  '    float skyline=bldNoise(r.xz*6.25+vec2(.17,4.7));' + #10 +
  '    float roof=.035+.198*skyline;' + #10 +
  '    float horizon=smoothstep(roof-.13,roof+.12,r.y);' + #10 +
  '    vec3 lower=mix(u_sky_ground,vec3(.265,.293,.255),.54);' + #10 +
  '    lower*=.70+.50*skyline;' + #10 +
  '    vec3 sky=mix(lower,u_sky_horizon,horizon);' + #10 +
  '    sky=mix(sky,u_sky_zenith,smoothstep(.12,.79,r.y));' + #10 +
  '    float vapour=bldNoise(r.xz*4.6+r.y*vec2(2.3,6.7));' + #10 +
  '    sky+=horizon*smoothstep(.39,.81,vapour)*vec3(.136,.117,.086);' + #10 +
  '    float bright=clamp(dot(r,gc_SunDirToward)*.6+.4,0.,1.);' + #10 +
  '    sky*=mix(.85,1.14,bright)*mix(.92,1.08,coating);' + #10 +
  '    vec3 env=bldReflectedGlass(gc_SRGBtoLINEAR(sky));' + #10 +
  '    float grazing=1.-clamp(dot(viewDir,n),0.,1.);' + #10 +
  '    float f=mix(mix(.073,.122,coating),1.,grazing*grazing*grazing*grazing*grazing);' + #10 +
  '    return env*(u_bld_reflect_strength*f)+interior*(1.-f);' + #10 +
  '}' + #10 +
  '// RGB is the display tint. W is the separately filtered power.' + #10 +
  'vec4 officeLight(vec2 id,float lamps){' + #10 +
  '    float occupancy=bldHash(id+vec2(8.43,2.77));' + #10 +
  '    float on=smoothstep(.98-.30*lamps,1.03-.30*lamps,occupancy);' + #10 +
  '    vec3 lamp=mix(vec3(.925,.93,.896),vec3(.975,.87,.705),bldHash(id+4.7));' + #10 +
  '    return vec4(lamp,on*lamps);' + #10 +
  '}' + #10 +
  'vec4 homeLight(vec2 id,float lamps){' + #10 +
  '    float occupant=bldHash(id+vec2(8.31,2.77));' + #10 +
  '    float on=smoothstep(.93-.56*lamps,.98-.56*lamps,occupant);' + #10 +
  '    vec3 lamp=mix(vec3(1.,.59,.24),vec3(1.,.88,.64),bldHash(id+4.7));' + #10 +
  '    return vec4(lamp,on*lamps);' + #10 +
  '}' + #10 +
  'vec3 roomLight(vec2 id,vec3 interior,float pane){' + #10 +
  '    vec4 lamp=homeLight(id,rz_daylight.z);' + #10 +
  '    return lamp.rgb*lamp.w*pane*(.64+.32*clamp(dot(interior,vec3(.6,1.4,.4)),0.,1.));' + #10 +
  '}' + #10 +
  '// Only upward-facing opaque surfaces retain snow. Facades and glass keep their finish.' + #10 +
  'float bldSnowPixel=0.0,bldSpark=0.0;' + #10 +
  'float bldRoofSpread=0.;' + #10 +
  'void bldSnow(inout vec3 paint,float up)' + #10 +
  '{' + #10 +
  '    float cover=rz_scene.w*smoothstep(.26,.83,up);' + #10 +
  '    float grain=dot(paint,vec3(.21,.72,.07));' + #10 +
  '    paint=mix(paint,vec3(.86,.90,.94)*(.94+.08*grain),cover);' + #10 +
  '    bldRoughness=mix(bldRoughness,.94,cover);' + #10 +
  '    bldMetallic*=1.-cover;' + #10 +
  '    bldRoofSpread*=1.-cover;' + #10 +
  '    if(cover<=.04 || bldSnowPixel>=.45)return;' + #10 +
  '    vec3 base=normalize(vBldNormalOS);' + #10 +
  '    vec3 n=snowNormal(base,snowRelief(vBldSnowXZ,bldSnowPixel,0.,false,snowDriftField(vBldSnowXZ)).xy);' + #10 +
  '    bldNormal=normalize(mix(bldNormal,n,cover));' + #10 +
  '    vec3 light=normalize(gc_SunDirToward);' + #10 +
  '    float daylight=(1.-smoothstep(.01,.14,rz_daylight.y))*smoothstep(.055,.19,light.y);' + #10 +
  '    bldSpark=cover*snowGlint(vBldSnowXZ,bldSnowPixel,n,light,bldView,daylight);' + #10 +
  '}' + #10 +
  '// Integrate a stripe over a quadratic B-spline with one-pixel knot spacing.' + #10 +
  '// Both edges contribute even below one pixel. Their difference preserves' + #10 +
  '// the projected area as the joint moves between adjacent sample centres.' + #10 +
  'float bldJoint(float distanceToLine,float halfWidth,float pixel)' + #10 +
  '{' + #10 +
  '    vec2 x=(vec2(halfWidth,-halfWidth)-distanceToLine)/pixel;' + #10 +
  '    vec2 a=min(abs(x),vec2(1.5));' + #10 +
  '    vec2 tail=1.5-a;' + #10 +
  '    vec2 area=mix(a*(.75-a*a/3.),.5-tail*tail*tail/6.,step(vec2(.5),a));' + #10 +
  '    area*=sign(x);' + #10 +
  '    return area.x-area.y;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Finish for tall rendered masonry. Measurements come from the same' + #10 +
  '// object-space datum as the paint. A joint keeps its physical thickness' + #10 +
  '// when it becomes smaller than a pixel, then fades before the far LOD.' + #10 +
  'float bldWallFinish(vec2 m, vec2 footprint, vec2 seed, float weather, float height)' + #10 +
  '{' + #10 +
  '    vec2 span=vec2(3.2+1.6*bldHash(seed+4.0),3.02);' + #10 +
  '    vec2 s=vec2(m.x+.37*span.x,height-m.y-.39);' + #10 +
  '    vec2 pix=max(footprint,vec2(.004));' + #10 +
  '    float detail=1.-smoothstep(.25,1.3,max(pix.x,pix.y));' + #10 +
  '    vec2 d=abs(fract(s/span+.5)-.5)*span;' + #10 +
  '    float joint=max(bldJoint(d.x,.016,pix.x),bldJoint(d.y,.022,pix.y));' + #10 +
  '    float panel=(bldHash(floor(s/span)+seed)-.5)*' + #10 +
  '        smoothstep(0.,1.,min(d.x/pix.x,d.y/pix.y));' + #10 +
  '    float runoff=bldNoise(vec2(m.x*1.1,m.y*.13)+seed);' + #10 +
  '    float cap=1.-smoothstep(0.,3.7,max(.0,height-m.y));' + #10 +
  '    float wash=(runoff-.5)*(.038+.15*cap)-.085*cap;' + #10 +
  '    float finish=(weather-.5)*.094+(wash+.061*panel-.225*joint)*detail;' + #10 +
  '    return 1.+(finish-.031)*smoothstep(12.,21.,height);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Frequency in noise cells per screen pixel. Suppress only the octave' + #10 +
  '// that is no longer resolved, leaving broad stains and paint intact.' + #10 +
  'float bldNoiseBand(float cells) {' + #10 +
  '    return 1.-smoothstep(.20,1.,cells);' + #10 +
  '}' + #10 +
  '' + #10 +
  'float bldRenderCoat(vec2 m,vec2 seed,vec2 pix,float age) {' + #10 +
  '    float px=max(pix.x,pix.y);' + #10 +
  '    float detail=1.-smoothstep(.067,.27,px);' + #10 +
  '    if(detail<.001) return 1.;' + #10 +
  '    float runoff=bldNoise(m*vec2(1.47,.37)+seed)-.5;' + #10 +
  '    float grit=0.,grain=0.;' + #10 +
  '    float mid=bldNoiseBand(px*7.9);' + #10 +
  '    float fine=bldNoiseBand(px*80.);' + #10 +
  '    if(mid>0.) grit=(bldNoise(m*7.9+seed)-.5)*mid;' + #10 +
  '    if(fine>0.) grain=(bldNoise(m*mat2(64.,48.,-48.,64.)+seed)-.5)*fine;' + #10 +
  '    return 1.+detail*(runoff*(.079+.12*age)+grit*.107+grain*.092);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// The course count comes from the existing brick atlas. Use its own shade' + #10 +
  '// as mortar coverage so a second seam can never cut through an atlas brick.' + #10 +
  'vec3 bldBrick(vec3 coat,vec2 uv,vec2 aa,vec2 seed,float lightness,float age) {' + #10 +
  '    vec2 grid=uv*vec2(10.,32.);' + #10 +
  '    grid.x+=.5*mod(floor(grid.y),2.);' + #10 +
  '    vec2 pix=aa*vec2(10.,32.);' + #10 +
  '    float detail=1.-smoothstep(.34,1.52,max(pix.x,pix.y));' + #10 +
  '    float face=smoothstep(.49,.79,lightness);' + #10 +
  '    float fall=.876-.041*age;' + #10 +
  '    if(detail<.001) return coat*fall;' + #10 +
  '    // A pigment batch belongs to the brick face. Its discontinuity' + #10 +
  '    // must not cross a mortar joint within a single screen pixel.' + #10 +
  '    vec2 inside=smoothstep(vec2(0.),pix,.5-abs(fract(grid)-.5));' + #10 +
  '    float batch=(bldHash(floor(grid)+seed)-.5)*inside.x*inside.y;' + #10 +
  '    float grit=0.,grain=0.;' + #10 +
  '    float mid=bldNoiseBand(max(aa.x*47.,aa.y*39.));' + #10 +
  '    float fine=bldNoiseBand(max(aa.x,aa.y)*335.);' + #10 +
  '    if(mid>0.) grit=(bldNoise(uv*vec2(47.,39.)+seed)-.5)*mid;' + #10 +
  '    if(fine>0.) grain=(bldNoise(uv*mat2(287.,173.,-173.,287.)+seed)-.5)*fine;' + #10 +
  '    float value=fall+detail*(face*batch*.137+.168*grit+.151*grain);' + #10 +
  '    vec3 clay=coat*value;' + #10 +
  '    // The recessed mineral joint picks up less of the brick pigment.' + #10 +
  '    vec3 joint=vec3(dot(coat,vec3(.29,.57,.14)))*vec3(.91,.891,.848);' + #10 +
  '    return mix(clay,joint,(1.-face)*detail*.82);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// The below-grade extension has its own UV height (sometimes clamped).' + #10 +
  '// Give its washed concrete a bonded joint, a top lip and splash at its base.' + #10 +
  '// Windowless outbuildings. Exact wall span, all dimensions in metres.' + #10 +
  '// The vertex flag for a doorway requires a support surface on this side.' + #10 +
  'vec3 bldUtility(vec3 coat,vec2 p,vec2 px,float height,vec2 seed,float code,float age)' + #10 +
  '{' + #10 +
  '    float span=floor((code-65536.)/16.)/32.;' + #10 +
  '    float style=mod(code,4.);' + #10 +
  '    bool gate=style>=2.;' + #10 +
  '    bool metal=mod(code,16.)>=8.;' + #10 +
  '    bool access=mod(code,8.)>=4.;' + #10 +
  '    float closeUp=1.-smoothstep(.11,.40,max(px.x,px.y));' + #10 +
  '    float material=bldHash(seed+vec2(2.4,8.2));' + #10 +
  '    float cap=height-p.y;' + #10 +
  '    float corner=min(p.x,span-p.x);' + #10 +
  '    vec3 graphite=mix(vec3(.21,.24,.25),coat*.62,.38);' + #10 +
  '    float roll=1.-smoothstep(.05,.24,cap);' + #10 +
  '    float ox=bldNoise(vec2(p.x*2.,p.y*.24)+seed);' + #10 +
  '    bool siding=style<.5 && metal;' + #10 +
  '    float runoff=siding ? .19+.68*(1.-smoothstep(.2,2.4,cap)) : 1.;' + #10 +
  '    coat*=mix(1.,bldRenderCoat(p,seed,px,age),siding ? .49 : 1.);' + #10 +
  '    coat*=(1.-.13*roll-(.5-ox)*(.04+.13*age)*closeUp*runoff);' + #10 +
  '    float wet=1.-smoothstep(-.05,.69,p.y+.21*(ox-.5));' + #10 +
  '    coat*=1.-wet*(.074+.15*age);' + #10 +
  '    if(siding) {' + #10 +
  '        // Lap siding on a service wall. Courses run continuously from' + #10 +
  '        // the eave and meet at upright strips. Fade the narrow laps' + #10 +
  '        // before the pixel footprint covers several rows.' + #10 +
  '        float width=span/max(1.,floor(span/3.77+.5));' + #10 +
  '        float dx=(fract(p.x/width+.5)-.5)*width;' + #10 +
  '        float strip=bldJoint(dx,.043,px.x);' + #10 +
  '        float ridge=bldJoint(dx+.036,.013,px.x);' + #10 +
  '        float groove=bldJoint(dx-.053,.014,px.x);' + #10 +
  '        float bay=bldHash(seed+floor(p.x/width))-.5;' + #10 +
  '        float base=1.-smoothstep(.41-px.y,.46+px.y,p.y);' + #10 +
  '        float reveal=bldJoint(p.y-.468,.032,px.y);' + #10 +
  '        float y=(fract((cap-.17)/.228+.5)-.5)*.228;' + #10 +
  '        float band=1.-smoothstep(.051,.158,px.y);' + #10 +
  '        float shade=bldJoint(y-.012,.012,px.y);' + #10 +
  '        float edge=bldJoint(y+.009,.008,px.y);' + #10 +
  '        float lap=(.105*edge-.235*shade+.044*y/.228)*band;' + #10 +
  '        coat*=.912+(.056*bay-.17*strip+.105*ridge-.245*groove)*' + #10 +
  '            (1.-smoothstep(.31,1.42,px.x))+lap*(1.-strip);' + #10 +
  '        coat=mix(coat,graphite*(1.+.11*ox),base*.74);' + #10 +
  '        coat*=1.-.24*reveal;' + #10 +
  '    } else if(metal) {' + #10 +
  '        float rib=abs(fract(p.x/.171)-.5)*.171;' + #10 +
  '        float crease=bldJoint(rib,.023,px.x);' + #10 +
  '        float glint=bldJoint(rib-.024,.008,px.x);' + #10 +
  '        coat*=1.+(.16*glint-.19*crease)*closeUp;' + #10 +
  '    } else if(material>.53) {' + #10 +
  '        vec2 brickSize=vec2(.269,.089);' + #10 +
  '        vec2 cell=p/brickSize;' + #10 +
  '        cell.x+=.5*mod(floor(cell.y),2.);' + #10 +
  '        vec2 face=(.5-abs(fract(cell)-.5))*brickSize;' + #10 +
  '        float sharp=1.-smoothstep(.025,.092,max(px.x,px.y));' + #10 +
  '        float joint=max(bldJoint(face.x,.005,px.x),bldJoint(face.y,.005,px.y));' + #10 +
  '        float batch=bldHash(floor(cell)+seed);' + #10 +
  '        coat*=1.+((batch-.5)*.135-.21*joint)*sharp;' + #10 +
  '        coat+=vec3(.024)*joint*sharp;' + #10 +
  '    } else {' + #10 +
  '        vec2 size=vec2(span/max(1.,floor(span/3.15+.5)),1.54);' + #10 +
  '        vec2 q=vec2(p.x,cap-.32)/size;' + #10 +
  '        vec2 edges=abs(fract(q+.5)-.5)*size;' + #10 +
  '        float crack=max(bldJoint(edges.x,.012,px.x),bldJoint(edges.y,.013,px.y));' + #10 +
  '        float lip=bldJoint(edges.y-.022,.01,px.y);' + #10 +
  '        float panel=bldHash(floor(q)+seed)-.5;' + #10 +
  '        coat*=1.+(.06*panel-.31*crack+.067*lip)*closeUp;' + #10 +
  '    }' + #10 +
  '    float drip=bldJoint(cap-.048,.046,px.y);' + #10 +
  '    float bead=bldJoint(cap-.075,.009,px.y);' + #10 +
  '    float cornerTrim=bldJoint(corner,.092,px.x);' + #10 +
  '    coat=mix(coat,coat*.81+.028,cornerTrim);' + #10 +
  '    coat=mix(coat,graphite*(1.+.42*bead),drip);' + #10 +
  '' + #10 +
  '    float n=style>2.5 ? max(1.,floor(span/3.38+.5)) : 1.;' + #10 +
  '    float pitch=span/n;' + #10 +
  '    float gateWidth=gate ? min(1.47,pitch*.5-.18) : .75;' + #10 +
  '    float gateHeight=min(height-.20,gate ? 2.45 : 2.13);' + #10 +
  '    vec2 h=px*.67;' + #10 +
  '    if(access) {' + #10 +
  '        vec2 pos=vec2((fract(p.x/pitch)-.5)*pitch,p.y);' + #10 +
  '        float dx=abs(pos.x);' + #10 +
  '        vec2 clearance=vec2(gateWidth-dx,gateHeight-p.y);' + #10 +
  '        vec2 frame=smoothstep(-h,h,clearance);' + #10 +
  '        vec2 inside=smoothstep(vec2(.072)-h,vec2(.072)+h,clearance);' + #10 +
  '        float outer=frame.x*frame.y;' + #10 +
  '        float panel=inside.x*inside.y;' + #10 +
  '        float recess=1.-smoothstep(.066,.155,min(clearance.x,clearance.y));' + #10 +
  '        float variation=bldHash(vec2(floor(p.x/pitch),12.)+seed);' + #10 +
  '        vec3 steel=mix(vec3(.315,.349,.35),coat*.67,.51);' + #10 +
  '        steel*=.85+variation*.29;' + #10 +
  '        float seam=bldJoint(dx,.013,px.x);' + #10 +
  '        float flange=bldJoint(dx-.042,.025,px.x);' + #10 +
  '        float hinge=bldJoint(dx-(gateWidth-.097),.021,px.x)*' + #10 +
  '            max(bldJoint(p.y-.38,.086,px.y),bldJoint(p.y-(gateHeight-.42),.086,px.y));' + #10 +
  '        float bolt=bldRectangle(pos,vec2(.084,.885),vec2(.165,1.082),h);' + #10 +
  '        float handle=bldRectangle(pos,vec2(.098,1.014),vec2(.27,1.043),h);' + #10 +
  '        float kicker=bldJoint(p.y-.181,.018,px.y);' + #10 +
  '        float centre=1.-smoothstep(.05,.16,dx);' + #10 +
  '        steel*=1.-.31*recess-.14*wet-.23*centre-.16*kicker;' + #10 +
  '        if(gate) {' + #10 +
  '            float groove=abs(fract(pos.x/.089)-.5)*.089;' + #10 +
  '            steel*=1.-.16*bldJoint(groove,.008,px.x)*closeUp;' + #10 +
  '        }' + #10 +
  '        steel*=1.-.78*seam+.22*flange+.34*hinge-.48*bolt;' + #10 +
  '        steel+=vec3(.44,.42,.38)*handle;' + #10 +
  '        vec3 cavity=mix(graphite*.44,steel,panel);' + #10 +
  '        coat=mix(coat,cavity,outer);' + #10 +
  '    }' + #10 +
  '    // A louvred extractor above a door or high on a blank side.' + #10 +
  '    if(span>2.5 && (!access || height>gateHeight+.89)) {' + #10 +
  '        float vents=max(1.,floor(span/(access ? 7.3 : 5.3)+.45));' + #10 +
  '        float offset=access ? 0. : (.5-material)*min(.86,.24*span/vents);' + #10 +
  '        vec2 pos=vec2((fract(p.x/span*vents)-.5)*span/vents-offset,cap-.59);' + #10 +
  '        vec2 support=vec2(.34+.22*material,.168+.093*material)-abs(pos);' + #10 +
  '        vec2 rim=smoothstep(-h,h,support);' + #10 +
  '        vec2 pane=smoothstep(vec2(.05)-h,vec2(.05)+h,support);' + #10 +
  '        float grille=abs(fract((pos.y+.193)/.064)-.5)*.064;' + #10 +
  '        float slat=bldJoint(grille,.015,px.y);' + #10 +
  '        vec3 vane=graphite*mix(.68,.30+.88*slat,1.-smoothstep(.025,.09,px.y));' + #10 +
  '        coat=mix(coat,mix(graphite*1.22,vane,pane.x*pane.y),rim.x*rim.y);' + #10 +
  '    }' + #10 +
  '    return coat;' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec3 bldPlinth(vec3 c,vec2 m,vec2 pix,float aboveBase,vec2 seed,float age) {' + #10 +
  '    float px=max(pix.x,pix.y);' + #10 +
  '    float show=1.-smoothstep(.15,.83,px);' + #10 +
  '    float wash=bldNoise(m*vec2(.91,.44)+seed);' + #10 +
  '    vec3 base=mix(c,vec3(.318,.306,.284),.51)*(.839+.13*wash);' + #10 +
  '    if(show<.001) return base;' + #10 +
  '    vec2 pitch=vec2(1.15+.53*bldHash(seed+4.1),.519);' + #10 +
  '    vec2 region=m/pitch;' + #10 +
  '    region.x+=bldHash(seed+6.6);' + #10 +
  '    vec2 d=(fract(region+.5)-.5)*pitch;' + #10 +
  '    vec2 w=max(.005*vec2(1.),.61*pix);' + #10 +
  '    float edge=max(bldJoint(abs(d.x),.008,pix.x),bldJoint(abs(d.y),.008,pix.y));' + #10 +
  '    float mineral=.5,flake=.5,grain=0.;' + #10 +
  '    float coarse=bldNoiseBand(px*4.15),mediumBand=bldNoiseBand(px*17.);' + #10 +
  '    float fine=bldNoiseBand(px*101.);' + #10 +
  '    if(coarse>0.)mineral+=(bldNoise(m*4.15+seed*3.)-.5)*coarse;' + #10 +
  '    if(mediumBand>0.)flake+=(bldNoise(m*17.+seed*2.1)-.5)*mediumBand;' + #10 +
  '    if(fine>0.)grain=(bldNoise(m*mat2(83.,57.,-57.,83.)+seed)-.5)*fine;' + #10 +
  '    float piece=(bldHash(seed+floor(region))-.5)*smoothstep(0.,1.,min(abs(d.x)/w.x,abs(d.y)/w.y));' + #10 +
  '    float splash=1.-smoothstep(.038,.88+wash,aboveBase);' + #10 +
  '    float top=1.-smoothstep(.008,.088,-m.y);' + #10 +
  '    float rough=(mineral-.5)*.078+(flake-.5)*.073+grain*.116;' + #10 +
  '    // Resolve the crust boundary with the larger mineral patches. The' + #10 +
  '    // finest grain modulates roughness without switching the whole crust.' + #10 +
  '    float crust=.55*mineral+.45*flake+age*.085;' + #10 +
  '    float width=min(.10,px*3.);' + #10 +
  '    float patina=splash*smoothstep(.70-width,.886+width,crust+grain*.43*fine*fine);' + #10 +
  '    // Wear the exposed side of a joint and light its shallow bevel.' + #10 +
  '    vec2 rim=abs(d)-.014;' + #10 +
  '    vec2 bevel=(1.-smoothstep(vec2(0),w+.004,abs(rim)))*min(vec2(1.),.006/w);' + #10 +
  '    float bevelLight=bevel.x*sign(d.x)*.034+bevel.y*sign(-d.y)*.081;' + #10 +
  '    vec3 slab=base*(1.-edge*.263+.076*piece+rough-top*.28+bevelLight);' + #10 +
  '    slab*=mix(vec3(1.),vec3(.79,.81,.70),splash*(.4+age*.68));' + #10 +
  '    slab=mix(slab,vec3(.49,.459,.386)*(1.+rough),patina*.61);' + #10 +
  '    return mix(base,slab,show);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Bituminous sheet on a flat deck. Its joints are in metres, with offsets' + #10 +
  '// between adjacent rolls. Suppress subpixel relief at grazing angles.' + #10 +
  'vec3 bldDeck(vec2 m,vec2 pixel,vec2 seed,float finish,float macro,float fine,int matId,inout vec3 ns)' + #10 +
  '{' + #10 +
  '    vec2 span=vec2(6.7+3.1*finish,1.05+.14*bldHash(seed+4.3));' + #10 +
  '    vec2 p=m/span;' + #10 +
  '    p.x+=bldHash(vec2(floor(p.y),seed.x))*2.4;' + #10 +
  '    vec2 d=abs(fract(p+.5)-.5)*span;' + #10 +
  '    vec2 w=max(pixel*.60,vec2(.004));' + #10 +
  '    float detail=1.-smoothstep(.26,1.24,max(pixel.x,pixel.y));' + #10 +
  '    vec2 pix=max(pixel,vec2(.004));' + #10 +
  '    float joint=max(bldJoint(d.x,.019,pix.x),bldJoint(d.y,.019,pix.y));' + #10 +
  '    float panel=(bldHash(floor(p)+seed)-.5)*smoothstep(0.,1.,min(d.x/w.x,d.y/w.y));' + #10 +
  '    // Coarse water stains remain legible above the building. Filter' + #10 +
  '    // mineral aggregate and bonding strips by their own metric footprint.' + #10 +
  '    float px=max(pix.x,pix.y);' + #10 +
  '    float tone=1.+(macro-.5)*.29+(fine-.5)*.134;' + #10 +
  '    float aggregate=bldNoiseBand(px*9.);' + #10 +
  '    float dust=bldNoiseBand(px*54.);' + #10 +
  '    if(aggregate>0.) {' + #10 +
  '        vec3 grit=bldNoiseSlope(m*mat2(7.2,5.4,-5.4,7.2)+seed);' + #10 +
  '        tone+=.155*aggregate*(grit.x-.5);' + #10 +
  '        ns.xy+=.027*aggregate*grit.yz;' + #10 +
  '    }' + #10 +
  '    if(dust>0.)tone+=.242*dust*(bldNoise(m*mat2(43.2,-32.4,32.4,43.2)+seed)-.5);' + #10 +
  '    if(detail>0.) {' + #10 +
  '        float film=(bldNoise(m*vec2(1.05,3.83)+seed+6.6)-.5)*bldNoiseBand(px*3.83);' + #10 +
  '        float wash=smoothstep(.43,.88,macro+.27*film-.17*fine);' + #10 +
  '        float edge=min(d.x,d.y);' + #10 +
  '        float tar=1.-smoothstep(.017,.077+pix.y,d.y);' + #10 +
  '        float overlap=bldJoint(d.y-.049,.009,pix.y);' + #10 +
  '        float along=fract(p.x);' + #10 +
  '        float repair=bldHash(floor(p)+seed+3.1);' + #10 +
  '        vec2 delta=abs(vec2((along-.23-.50*repair)*span.x,(fract(p.y)-.49)*span.y));' + #10 +
  '        vec2 patchEdge=vec2(.31+.35*finish,.29)-delta;' + #10 +
  '        float seal=min(patchEdge.x,patchEdge.y)+.018*film;' + #10 +
  '        float mended=smoothstep(-px,px,seal)*step(.855,repair)*' + #10 +
  '                     smoothstep(.008,.11,edge)*(1.-smoothstep(.08,.38,px));' + #10 +
  '        tone+=detail*(.097*panel-.223*joint+.064*overlap+.136*film-.18*wash' + #10 +
  '                   -.22*mended-.095*tar*(1.+film)*(1.-smoothstep(.08,.34,pix.y)));' + #10 +
  '        ns.y+=.078*overlap*(1.-smoothstep(.023,.12,pix.y));' + #10 +
  '    }' + #10 +
  '    vec3 sheet=mix(vec3(.166,.174,.183),vec3(.274,.268,.252),finish);' + #10 +
  '    // Flat decks with an explicit light or terracotta finish are not' + #10 +
  '    // unweathered white polygons. Keep their palette, vary the coating' + #10 +
  '    // less than the dark bitumen, and preserve the lap and seal profile.' + #10 +
  '    if(matId==8 || matId==9) {' + #10 +
  '        sheet=u_bld_fallback_rgb[matId]*mix(.77,.85,finish);' + #10 +
  '        tone=mix(1.,tone,.81);' + #10 +
  '    }' + #10 +
  '    return sheet*tone;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Filter a repeated strip with a continuous pixel kernel. The second' + #10 +
  '// edge matters even inside a thin bar, and a footprint crossing the' + #10 +
  '// seam sees the next bay. Once unresolved only its area survives.' + #10 +
  'float bldPanelCoverage(float pos, float halfPixel, float lo, float hi) {' + #10 +
  '    float w=.5*max(0.,hi-lo);' + #10 +
  '    float d=abs(fract(pos-.5*(lo+hi)+.5)-.5);' + #10 +
  '    float s=clamp(halfPixel*1.89,.0005,.50);' + #10 +
  '    vec3 e=smoothstep(vec3(-s),vec3(s),vec3(w-d,-w-d,w+d-1.));' + #10 +
  '    return mix(e.x-e.y+e.z,2.*w,smoothstep(.15,.43,halfPixel));' + #10 +
  '}' + #10 +
  '' + #10 +
  'float bldBay(vec2 p,vec2 lo,vec2 hi,vec2 aa) {' + #10 +
  '    return bldPanelCoverage(p.x,.5*aa.x,lo.x,hi.x) *' + #10 +
  '           bldPanelCoverage(p.y,.5*aa.y,lo.y,hi.y);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Large authored elevations. One independent quad for a row of arches, a' + #10 +
  '// full tower face, etc. Direct and reflected views use the same pane mask.' + #10 +
  'void bldPanel(vec3 paint, float style, vec3 N, bool capture) {' + #10 +
  '    vec2 p = vBldMetric;' + #10 +
  '    vec2 aa = clamp(fwidth(p)*.5,vec2(.0005),vec2(4.));' + #10 +
  '    vec2 f = fract(p);' + #10 +
  '    vec2 dist = abs(f-.5);' + #10 +
  '    float footprint = max(aa.x,aa.y);' + #10 +
  '    float detail = 1.-smoothstep(.055,.27,footprint);' + #10 +
  '    bldMetallic = 0.;' + #10 +
  '    bldRoughness = .78;' + #10 +
  '    if (style==21. || style==22.) {' + #10 +
  '        if (capture) return;' + #10 +
  '        // Narrow floodlights on the deck illuminate a span from below.' + #10 +
  '        // On repeated panels the light is stronger near a mounting joint.' + #10 +
  '        // Average the band when the fixture spacing becomes subpixel.' + #10 +
  '        float endWash=mix(.38, smoothstep(.08,.50,dist.x),detail);' + #10 +
  '        float falloff=(.62+.26*endWash)*(.88-.24*N.y);' + #10 +
  '        vec3 gel=style==21. ? vec3(1.,.817,.547) : vec3(.816,.926,1.);' + #10 +
  '        bldAlbedo=gc_SRGBtoLINEAR(paint);' + #10 +
  '        bldRoughness=.63;' + #10 +
  '        bldCavity=1.;' + #10 +
  '        bldEntryLight=paint*gel*falloff*rz_daylight.z;' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    if (style < 7.5 || style>=19.) {' + #10 +
  '        if (capture) return;' + #10 +
  '        // Lining follows the deck. Masonry courses on vertical cladding' + #10 +
  '        // are level even where the open ramp falls away from them.' + #10 +
  '        float tile = bldPanelCoverage(p.x,aa.x,.006,.994);' + #10 +
  '        float course = bldPanelCoverage(p.y,aa.y,.016,.984);' + #10 +
  '        float grout = tile*course;' + #10 +
  '        bldCavity = .81+.19*grout;' + #10 +
  '        paint *= .73+.27*grout;' + #10 +
  '        if (style==19.) {' + #10 +
  '            bldAlbedo=gc_SRGBtoLINEAR(paint);' + #10 +
  '        } else {' + #10 +
  '            // Light in a covered cell is mostly from the fixed luminaires.' + #10 +
  '            // Cap the direct sun contribution even on shadowless devices.' + #10 +
  '            float wash=mix(.50,smoothstep(.015,.94,f.y),detail);' + #10 +
  '            float light=.49+.291*wash+.059*cos(6.2831853*f.x)*detail;' + #10 +
  '            if (style==20.) light=.55+.095*cos(6.2831853*f.x)*detail;' + #10 +
  '            vec3 lining=gc_SRGBtoLINEAR(paint);' + #10 +
  '            bldEnvironment=lining*vec3(.281,.218,.153)*light;' + #10 +
  '            bldAlbedo=lining*.012;' + #10 +
  '            bldEntryLight=paint*vec3(.86,.80,.71)*light;' + #10 +
  '        }' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    bool slot = style==18.;' + #10 +
  '    bool arcade = style==10. || slot;' + #10 +
  '    bool shop = style==16.;' + #10 +
  '    bool base = style==17.;' + #10 +
  '    bool stone = style==9. || arcade || style==11. || base || shop;' + #10 +
  '    bool tower = style==11. || style==15.;' + #10 +
  '    bool homes = style==14.;' + #10 +
  '    bool ribbon = style==12.;' + #10 +
  '    bool curtain = style==13.;' + #10 +
  '    float halfWidth = arcade ? .361 : (tower ? .268 : (stone ? .235 :' + #10 +
  '                      (homes ? .338 : (ribbon ? .479 : .466))));' + #10 +
  '    float lo = arcade ? .07 : (stone ? .192 : (homes ? .19 :' + #10 +
  '               (ribbon ? .275 : .075)));' + #10 +
  '    float hi = arcade ? .91 : (stone ? .834 : (homes ? .806 :' + #10 +
  '               (ribbon ? .872 : .95)));' + #10 +
  '    if (shop) { halfWidth=.408; lo=.093; hi=.765; }' + #10 +
  '    if (base) { halfWidth=.276; lo=.158; hi=.754; }' + #10 +
  '    if (slot) { halfWidth=.143; lo=.224; }' + #10 +
  '    if (arcade) {' + #10 +
  '        float arc = sqrt(max(0.,1.-pow(min(1.,dist.x/halfWidth),2.)));' + #10 +
  '        hi = slot ? mix(.70,.606+.115*arc,detail) : mix(.858,.63+.28*arc,detail);' + #10 +
  '    }' + #10 +
  '    float winX = bldPanelCoverage(p.x,aa.x,.5-halfWidth,.5+halfWidth);' + #10 +
  '    float winY = bldPanelCoverage(p.y,aa.y,lo,hi);' + #10 +
  '    float opening = winX*winY;' + #10 +
  '    float glass = opening;' + #10 +
  '    if (!curtain) {' + #10 +
  '        float mullion = bldPanelCoverage(p.x,aa.x,.488,.512);' + #10 +
  '        float transom = bldPanelCoverage(p.y,aa.y,.649,.673);' + #10 +
  '        if (shop) {' + #10 +
  '            mullion=bldPanelCoverage(p.x*3.,aa.x*3.,.446,.554)*winX;' + #10 +
  '            transom=bldPanelCoverage(p.y,aa.y,.548,.579);' + #10 +
  '        }' + #10 +
  '        // Mullions lie *inside* the opening. Integrate their area once.' + #10 +
  '        glass = max(0.,winX-.86*mullion)*max(0.,winY-.78*transom);' + #10 +
  '    }' + #10 +
  '    if (slot) glass=0.;' + #10 +
  '    rzBldRequest = vec4(N*.5+.5,glass);' + #10 +
  '    if (capture) return;' + #10 +
  '    float trim = bldPanelCoverage(p.x,aa.x,max(0.,.454-halfWidth),min(1.,.546+halfWidth))*' + #10 +
  '                 bldPanelCoverage(p.y,aa.y,max(0.,lo-.048),min(1.,hi+.046));' + #10 +
  '    float ledge = bldPanelCoverage(p.y,aa.y,.935,.994);' + #10 +
  '    float recess = bldPanelCoverage(p.x,aa.x,.191,.809);' + #10 +
  '    float shade = 1.;' + #10 +
  '    if (stone || homes) {' + #10 +
  '        shade += .155*(trim-opening)-.128*ledge;' + #10 +
  '        if (tower) shade -= .395*recess;' + #10 +
  '        if (arcade || base || shop) {' + #10 +
  '            shade -= .205*bldPanelCoverage(p.y*7.,aa.y*7.,.015,.087);' + #10 +
  '            shade -= .128*bldPanelCoverage(p.y,aa.y,0.,.115);' + #10 +
  '        }' + #10 +
  '        if (shop) {' + #10 +
  '            shade -= .32*bldPanelCoverage(p.y,aa.y,.771,.928)*winX;' + #10 +
  '            shade += .20*bldPanelCoverage(p.y,aa.y,.907,.942);' + #10 +
  '        }' + #10 +
  '        if (base) shade+=.12*bldPanelCoverage(p.y,aa.y,.785,.822)*trim;' + #10 +
  '    } else {' + #10 +
  '        shade *= .81+.16*winX-.31*ledge;' + #10 +
  '        if (tower) shade -= .30*recess;' + #10 +
  '    }' + #10 +
  '    // A projecting cornice, recessed reveals and the cast band under a' + #10 +
  '    // sill stay at the same storey in both triangles, also in reflections.' + #10 +
  '    float fromCap=max(0.,vBldSeed.w-p.y);' + #10 +
  '    shade*=.78+.22*smoothstep(-aa.y,.115+aa.y,fromCap);' + #10 +
  '    float reveal=1.;' + #10 +
  '    if (stone || homes) {' + #10 +
  '        float head=bldPanelCoverage(p.y,aa.y,hi-.099,hi);' + #10 +
  '        float jamb=bldPanelCoverage(p.x,aa.x,.5-halfWidth,.5-halfWidth+.055);' + #10 +
  '        reveal-=.31*head+.19*jamb;' + #10 +
  '        float sill=bldPanelCoverage(p.y,aa.y,lo-.058,lo-.009);' + #10 +
  '        float under=bldPanelCoverage(p.y,aa.y,max(.001,lo-.13),lo-.058);' + #10 +
  '        shade+=winX*(.177*sill-.215*under);' + #10 +
  '    }' + #10 +
  '    float house=floor(vBldSeed.z+.5);' + #10 +
  '    vec2 key = floor(p)+vec2(mod(house,191.),mod(floor(house/191.),173.));' + #10 +
  '    if(vBldMatId< -24.5 && abs(vBldProjection.z)>.1)key=floor(vBldUV/vBldProjection.z);' + #10 +
  '    float variation = mix(.5,bldHash(key),detail);' + #10 +
  '    vec3 frame=stone ? vec3(.48,.45,.39) : vec3(.29,.335,.37);' + #10 +
  '    vec3 wallPaint=paint*shade;' + #10 +
  '    // In the near field the plaster is porous. Let drainage from the' + #10 +
  '    // corners of each sill interrupt broad changes in the wall coating.' + #10 +
  '    // Use the facade''s coordinates so both triangles share every mark.' + #10 +
  '    float nearPanel=(1.-smoothstep(.017,.054,footprint))*' + #10 +
  '        (1.-smoothstep(3249.,9604.,bldEyeDistance2));' + #10 +
  '    if(nearPanel>.001 && (stone || homes)){' + #10 +
  '        vec2 shift=vec2(mod(house,29.),mod(house,61.));' + #10 +
  '        float patchy=bldNoise(p*vec2(.94,.49)+shift)-.5;' + #10 +
  '        float grain=(bldNoise(p*vec2(14.,21.)+shift)-.5)*(1.-smoothstep(.007,.03,footprint));' + #10 +
  '        float edgeDist=abs(dist.x-halfWidth+.026*grain);' + #10 +
  '        float drained=(1.-smoothstep(.006,.065+aa.x,edgeDist))*' + #10 +
  '                      (1.-smoothstep(.065,.31,lo-f.y))*step(f.y,lo);' + #10 +
  '        float wear=.106*patchy+.078*grain-.109*drained;' + #10 +
  '        wallPaint*=1.+nearPanel*wear;' + #10 +
  '    }' + #10 +
  '    paint=mix(wallPaint,frame*reveal,opening);' + #10 +
  '    if (slot) {' + #10 +
  '        // Deep blind niches are not luminous or reflective windows.' + #10 +
  '        float bars=bldPanelCoverage(3.*p.x,3.*aa.x,.435,.565);' + #10 +
  '        paint=mix(paint,vec3(.175,.161,.14)+.087*bars,opening);' + #10 +
  '    }' + #10 +
  '    bldCavity = 1.-.24*opening;' + #10 +
  '    bldRoughness = mix(.79,.165,glass);' + #10 +
  '    vec3 paneTint = stone || homes ? vec3(.052,.063,.078) : vec3(.061,.108,.141);' + #10 +
  '    vec3 room=paneTint*(.12+1.23*variation);' + #10 +
  '    float blind=smoothstep(.67,.94,variation);' + #10 +
  '    float blindBottom=.27+.54*fract(variation*8.01);' + #10 +
  '    float slat=smoothstep(blindBottom-aa.y,blindBottom+aa.y,f.y);' + #10 +
  '    room+=vec3(.184,.143,.091)*blind*slat*detail;' + #10 +
  '    if (shop) room+=vec3(.043,.029,.018)*variation;' + #10 +
  '    float transmission=1.;' + #10 +
  '    if(nearPanel>.001 && glass>.001 && !slot && abs(N.y)<.72){' + #10 +
  '        // Use the same apartment as individual panes and atlas windows.' + #10 +
  '        // Cell-local UV and one identity per opening keep two sashes in' + #10 +
  '        // the same room. All sub-pixel openings keep the integrated path.' + #10 +
  '        vec2 span=vec2(2.*halfWidth,max(.1,hi-lo));' + #10 +
  '        vec2 pane=clamp((f-vec2(.5-halfWidth,lo))/span,0.,1.);' + #10 +
  '        vec3 right=normalize(vec3(N.z,0.,-N.x));' + #10 +
  '        vec3 ray=vec3(-dot(bldView,right),-bldView.y,-dot(bldView,N));' + #10 +
  '        vec2 pa=aa/span;' + #10 +
  '        float facing=max(.075,abs(ray.z));' + #10 +
  '        vec2 slope=ray.xy/facing;' + #10 +
  '        float top=1.-smoothstep(.021,.16+pa.y,1.-pane.y);' + #10 +
  '        float side=1.-smoothstep(.008,.11+pa.x,min(pane.x,1.-pane.x));' + #10 +
  '        float bottom=1.-smoothstep(.012,.065+pa.y,pane.y);' + #10 +
  '        float contact=(1.-.33*top)*(1.-.21*side)*(1.-.11*bottom);' + #10 +
  '        vec3 interior;' + #10 +
  '        if((stone || homes) && !shop && !arcade){' + #10 +
  '            ray.xy/=max(vec2(.55),span*vec2(2.8,3.2));' + #10 +
  '            float windowSeed=bldHash(key+vec2(.127,18.3))*233.;' + #10 +
  '            interior=bldRoom(pane,ray,windowSeed,nearPanel,pa*2.,transmission);' + #10 +
  '            interior*=.66+.48*variation;' + #10 +
  '        }else{' + #10 +
  '            // A recessed transom, roller shade and deeper ceiling. Close' + #10 +
  '            // bays of a shop have shelves below the reflected skyline.' + #10 +
  '            vec2 back=pane+slope*.31;' + #10 +
  '            float skyward=smoothstep(.63,.91,back.y);' + #10 +
  '            float narrow=1.-smoothstep(.005,.028,pa.y);' + #10 +
  '            float strip=sin((pane.y+slope.y*.04)*87.+8.*variation);' + #10 +
  '            float openShade=blind*smoothstep(blindBottom-pa.y,blindBottom+pa.y,pane.y+slope.y*.04);' + #10 +
  '            interior=paneTint*(.21+.53*variation+.49*skyward);' + #10 +
  '            if(shop){' + #10 +
  '                float backwall=smoothstep(.22,.62,back.y)*(1.-smoothstep(.45,.87,back.y));' + #10 +
  '                float row=.6+.4*bldNoise(vec2(back.x*9.,floor(back.y*6.))+key);' + #10 +
  '                interior+=vec3(.137,.091,.058)*row*backwall;' + #10 +
  '            }' + #10 +
  '            interior=mix(interior,vec3(.193,.179,.154)*(.92+.079*strip*narrow),openShade);' + #10 +
  '            transmission=1.-.24*openShade;' + #10 +
  '        }' + #10 +
  '        room=mix(room,interior*contact,nearPanel);' + #10 +
  '        reveal*=mix(1.,.79+.21*contact,nearPanel);' + #10 +
  '        transmission=mix(1.,transmission*contact,nearPanel);' + #10 +
  '    }' + #10 +
  '    float sky=stone || homes ? 1.02 : 1.45;' + #10 +
  '    bldEnvironment=glass*reveal*sky*bldGlazing(bldView,N,room,.32+.59*variation);' + #10 +
  '    // A subpixel sample covers wall, sash and glass side by side.' + #10 +
  '    // Avoid applying the silhouette to the same edge twice.' + #10 +
  '    bldAlbedo=gc_SRGBtoLINEAR(min(vec3(1.),paint))*(1.-glass*.975);' + #10 +
  '    if(!slot) {' + #10 +
  '        vec3 wallColor=gc_SRGBtoLINEAR(clamp(wallPaint,vec3(0.),vec3(1.)));' + #10 +
  '        vec3 sashColor=gc_SRGBtoLINEAR(frame*reveal);' + #10 +
  '        vec3 integrated=wallColor*(1.-opening)+sashColor*(opening-.975*glass);' + #10 +
  '        bldAlbedo=mix(bldAlbedo,integrated,.37*smoothstep(.024,.131,footprint));' + #10 +
  '    }' + #10 +
  '    if (rz_daylight.z>.001) {' + #10 +
  '        vec4 lamp = (homes || style==9.) ? homeLight(key,rz_daylight.z) : officeLight(key,rz_daylight.z);' + #10 +
  '        vec3 lit = mix(vec3(.21,.17,.13)*rz_daylight.z,lamp.rgb*lamp.w,detail);' + #10 +
  '        bldWindowLight = lit*glass*(.82*transmission);' + #10 +
  '    }' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldClose(const vec3 toCamera)' + #10 +
  '{' + #10 +
  '#ifdef RZ_LEGACY_BUILDING_CAPTURE' + #10 +
  '    bool capture = false;' + #10 +
  '#else' + #10 +
  '    bool capture = rz_capture > .5;' + #10 +
  '#endif' + #10 +
  '    bldEyeDistance2=dot(toCamera,toCamera);' + #10 +
  '    // Keep the correct opaque depth outside the glass range without' + #10 +
  '    // evaluating rooms, mullions and window masks in the capture pass.' + #10 +
  '    if(capture && rz_probe>.5 && bldEyeDistance2>=2304.) {' + #10 +
  '        bldNormal=normalize(vBldNormalOS);' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    if(rz_scene.w>0. && !capture)bldSnowPixel=max(length(dFdx(vBldSnowXZ)),length(dFdy(vBldSnowXZ)));' + #10 +
  '    if (vBldSeed.y <= -1000000.0) {' + #10 +
  '        // Authored components share this material and all its shadow/reflection' + #10 +
  '        // hooks. No atlas lookups and no procedural windows painted over them.' + #10 +
  '        float rgb=floor(vBldSeed.x+0.25);' + #10 +
  '        vec3 paint=vec3(floor(rgb/65536.0),mod(floor(rgb/256.0),256.0),mod(rgb,256.0))/255.0;' + #10 +
  '        float surfaceBits=floor(-vBldSeed.y-1000000.0+0.25);' + #10 +
  '        float surface=floor(surfaceBits/65536.0);' + #10 +
  '        bldRoughness=max(0.05,mod(surfaceBits,256.0)/255.0);' + #10 +
  '        bldMetallic=mod(floor(surfaceBits/256.0),256.0)/255.0;' + #10 +
  '        bldView=normalize(toCamera);' + #10 +
  '        vec3 N=normalize(vBldNormalOS);' + #10 +
  '        if (dot(N,bldView)<0.0) N=-N;' + #10 +
  '        bldNormal=N;bldCavity=1.0;bldEnvironment=vec3(0);' + #10 +
  '        if (surface==7. || (surface>=9. && surface<=22.)) {' + #10 +
  '            bldPanel(paint,surface,N,capture);' + #10 +
  '            return;' + #10 +
  '        }' + #10 +
  '        if (surface==8. && !capture) bldEntryLight=paint;' + #10 +
  '        if (capture) {' + #10 +
  '            if ((surface>0.5 && surface<1.5) || (surface>3.5 && surface<4.5))' + #10 +
  '                rzBldRequest=vec4(N*.5+.5,1.0);' + #10 +
  '            return; // opaque geometry still writes its exact depth' + #10 +
  '        }' + #10 +
  '        if(surface>4.5 && surface<5.5) bldEntryLight=vec3(1.,.85,.56)*rz_daylight.z;' + #10 +
  '        if (surface<0.5) {' + #10 +
  '            // This is an integer identity carried in an otherwise continuous' + #10 +
  '            // UV varying. Perspective interpolation can perturb a constant by' + #10 +
  '            // a few ulps; feeding those into the hash makes panes/walls sparkle.' + #10 +
  '            float identity=mod(floor(vBldSeed.w+0.5),65536.0);' + #10 +
  '            vec2 seed=vec2(mod(identity,251.0),floor(identity/251.0));' + #10 +
  '            float weather=bldNoise(vBldMetric*.21+seed);' + #10 +
  '            float age=bldAge(seed);' + #10 +
  '            float wall=1.0-smoothstep(.25,.65,abs(N.y));' + #10 +
  '            // Smooth metal/glass frames retain their finish. Rough painted' + #10 +
  '            // walls receive the same base/eave ageing as generated facades.' + #10 +
  '            float coating=wall*smoothstep(.45,.75,bldRoughness)*(1.0-bldMetallic);' + #10 +
  '            vec3 contact=bldWallContact(max(0.0,vBldMetric.y),' + #10 +
  '                max(0.0,vBldSeed.z-vBldMetric.y),weather);' + #10 +
  '            float dirt=dot(contact,vec3(.22,.16,.13))*age*coating;' + #10 +
  '            paint*=1.0+(weather-.5)*.16*age*coating-dirt;' + #10 +
  '            if(bldRoughness>.70 && bldMetallic<.25) {' + #10 +
  '                if(vBldSeed.z>12.)' + #10 +
  '                    paint*=mix(1.,bldWallFinish(vBldMetric,fwidth(vBldMetric),seed,weather,vBldSeed.z),coating);' + #10 +
  '                paint*=mix(1.,bldRenderCoat(vBldMetric,seed,fwidth(vBldMetric),age)*.963,coating);' + #10 +
  '            }' + #10 +
  '            paint=mix(paint,paint*vec3(.92,.94,.85),contact.y*age*.26*coating);' + #10 +
  '            bldRoughness=min(1.0,bldRoughness+dirt*.5);' + #10 +
  '            bldCavity=1.0-(contact.z*.12+contact.x*.07)*coating;' + #10 +
  '        }' + #10 +
  '        if (surface>1.5 && surface<2.5) {' + #10 +
  '            // Horizontal timber siding for authored walls, with the same PBR,' + #10 +
  '            // shadow and reflection path as the other architectural surfaces.' + #10 +
  '            float row=vBldMetric.y/0.16;' + #10 +
  '            float aa=max(fwidth(row),0.002);' + #10 +
  '            float seam=1.0-smoothstep(0.015,0.045+aa,min(fract(row),1.0-fract(row)));' + #10 +
  '            seam*=1.0-smoothstep(0.35,1.0,aa);' + #10 +
  '            float grain=bldNoise(vBldMetric*vec2(.8,22.0));' + #10 +
  '            paint*=0.94+0.10*grain-0.24*seam;' + #10 +
  '            bldCavity=1.0-0.16*seam;' + #10 +
  '        }' + #10 +
  '        if (surface>2.5 && surface<3.5) {' + #10 +
  '            // Photo-authored openings retain brickwork on the remaining wall.' + #10 +
  '            // Metric running bond; derivatives remove subpixel mortar shimmer.' + #10 +
  '            vec2 cell=vBldMetric/vec2(.26,.075);' + #10 +
  '            cell.x+=mod(floor(cell.y),2.0)*.5;' + #10 +
  '            vec2 edge=min(fract(cell),1.0-fract(cell));' + #10 +
  '            vec2 aa=max(fwidth(cell),vec2(.001));' + #10 +
  '            vec2 brick=smoothstep(vec2(.017,.047)-aa,vec2(.017,.047)+aa,edge);' + #10 +
  '            float detail=1.0-smoothstep(.2,.8,max(aa.x,aa.y));' + #10 +
  '            float mortar=(1.0-brick.x*brick.y)*detail;' + #10 +
  '            float variation=(bldHash(floor(cell))-.5)*.18*detail;' + #10 +
  '            paint=mix(paint*(1.0+variation),paint*.62+vec3(.13),mortar*.72);' + #10 +
  '            bldCavity=1.0-.20*mortar;' + #10 +
  '        }' + #10 +
  '        if(surface>5.5 && surface<6.5 && abs(N.y)<.45){' + #10 +
  '            // Weathered metal flashing and shadowed louvres on a flue.' + #10 +
  '            // Y is measured from the eave rather than the terrain.' + #10 +
  '            float y=vBldMetric.y-vBldSeed.z;' + #10 +
  '            vec2 px=max(fwidth(vBldMetric),vec2(.002));' + #10 +
  '            float closeUp=1.-smoothstep(.045,.17,max(px.x,px.y));' + #10 +
  '            float flash=1.-smoothstep(.10,.18+px.y,y);' + #10 +
  '            float grille=smoothstep(.22,.27+px.y,y)*smoothstep(.55,.74,bldRoughness);' + #10 +
  '            float gaps=abs(fract(y/.067+.5)-.5)*.067;' + #10 +
  '            float slat=1.-smoothstep(.008-px.y*.6,.008+px.y*.6,gaps);' + #10 +
  '            float seam=abs(fract(vBldMetric.x*1.35+.5)-.5);' + #10 +
  '            float fold=1.-smoothstep(.012,.012+px.x*1.5,seam);' + #10 +
  '            paint*=1.-.39*flash-(.13+(slat-.24)*.29*closeUp)*grille-.19*fold*closeUp;' + #10 +
  '            bldCavity-=flash*.20;' + #10 +
  '        }' + #10 +
  '        if(rz_scene.w>0. && (surface<.5 || (surface>1.5 && surface<3.5) || (surface>5.5 && surface<6.5)))' + #10 +
  '            bldSnow(paint,normalize(vBldNormalOS).y);' + #10 +
  '        bldAlbedo=gc_SRGBtoLINEAR(paint);' + #10 +
  '        if ((surface>0.5 && surface<1.5) || (surface>3.5 && surface<4.5)) {' + #10 +
  '            float paneId=floor(vBldSeed.w+.5);' + #10 +
  '            rzBldRequest=vec4(N*.5+.5,1.0);' + #10 +
  '            // Opaque recessed pane: no alpha sorting, no sky leaking through' + #10 +
  '            // the shell. Reflection uses the same RTX request as atlas glass.' + #10 +
  '            vec3 interior=gc_SRGBtoLINEAR(paint)*.20;' + #10 +
  '            float transmission=1.;' + #10 +
  '            if(surface<1.5 && abs(N.y)<.65 && vBldUV.y>.001){' + #10 +
  '                // Authored panes used to bypass the common window material.' + #10 +
  '                // Their existing attribute now holds pane-local UV/aspect,' + #10 +
  '                // so the same flat window treatment follows real openings.' + #10 +
  '                vec3 T=normalize(vec3(N.z,0,-N.x));' + #10 +
  '                vec3 ray=vec3(-dot(bldView,T)/vBldUV.y,-bldView.y,-dot(bldView,N));' + #10 +
  '                float detail=1.0-smoothstep(25.0,60.0,length(toCamera));' + #10 +
  '                interior=bldRoom(clamp(vBldMetric,vec2(0),vec2(1)),ray,' + #10 +
  '                    bldHash(vec2(paneId,13.7))*233.0,detail,' + #10 +
  '                    max(fwidth(vBldMetric),vec2(.001)),transmission);' + #10 +
  '            }' + #10 +
  '            if(surface<1.5 && abs(N.y)<.65) bldWindowLight=roomLight(vec2(paneId,13.7),interior,transmission);' + #10 +
  '            bldEnvironment=bldGlazing(bldView,N,interior,bldHash(vec2(paneId,5.3)));' + #10 +
  '            bldAlbedo*=.035;bldMetallic=0.0;' + #10 +
  '        }' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    int matId = int(clamp(floor(vBldMatId+0.5),0.0,15.0));' + #10 +
  '    bool wall = matId < 6 || matId >= 12;' + #10 +
  '    if (capture && !wall) { bldNormal=normalize(vBldNormalOS); return; }' + #10 +
  '    float houseSeed = mod(vBldSeed.x,65536.0);' + #10 +
  '    int photoTint = int(mod(floor(vBldSeed.x/65536.0),32.0));' + #10 +
  '    bool house = houseSeed > 0.5;' + #10 +
  '    bool facade = wall && vBldSeed.y >= 131072.0;' + #10 +
  '    bool entrance = facade && mod(floor(vBldSeed.y/65536.0),2.0)>0.5;' + #10 +
  '    bool authored = facade && mod(floor(vBldSeed.y/262144.0),2.0)>.5;' + #10 +
  '    float doorBay = floor(vBldSeed.y/524288.0);' + #10 +
  '    vec2 paneLo = (matId==1 || matId==4) ? vec2(0.3203125,0.2109375) : vec2(0.30859375,0.224609375);' + #10 +
  '    vec2 paneHi = (matId==1 || matId==4) ? vec2(0.6796875,0.787109375) : vec2(0.693359375,0.77734375);' + #10 +
  '    bool service=wall && vBldSeed.y>=65536. && !facade;' + #10 +
  '    vec2 baseUV = vec2(vBldUV.x,service ? 0. : vBldUV.y);' + #10 +
  '    // Keep facade sections anchored to complete bays. The layout is also' + #10 +
  '    // consumed by automatic 3-D balcony trim in Osm3dBuildingFacade.' + #10 +
  '    float spacing=5.+mod(floor(houseSeed/4.),4.);' + #10 +
  '    float centre=entrance ? doorBay : 2.+mod(floor(houseSeed/11.),3.);' + #10 +
  '    float slot=mod(floor(baseUV.x)-centre,spacing);' + #10 +
  '    bool office=facade && !authored && vBldSeed.x>=2097152.;' + #10 +
  '    bool autoFacade=facade && !authored && (office || matId!=1);' + #10 +
  '    // The mask belongs to the emitted slabs. An omitted or cropped balcony' + #10 +
  '    // must keep its regular window, including on an otherwise identical bay.' + #10 +
  '    bool balconyExit=false;' + #10 +
  '    if (vBldSeed.w>.5 && baseUV.y>=1. && baseUV.y<24.)' + #10 +
  '        balconyExit=mod(floor(vBldSeed.w*exp2(1.-floor(baseUV.y))),2.)>.5;' + #10 +
  '    bool stair=autoFacade && !office && vBldSeed.z>=8.4 && slot<.5;' + #10 +
  '    bool upperBay=baseUV.y>=1.;' + #10 +
  '    bool glazed=autoFacade && !office && vBldSeed.z>=14. && upperBay &&' + #10 +
  '        (slot==2. || (vBldSeed.z>=21. && spacing>=7. && slot==3.));' + #10 +
  '    bool lobby=office && entrance && !upperBay && floor(baseUV.x)==doorBay;' + #10 +
  '    if(lobby) { paneLo=vec2(.197,.12);paneHi=vec2(.803,.810); }' + #10 +
  '    else if(office && !upperBay) { paneLo=vec2(.112,.113);paneHi=vec2(.888,.835); }' + #10 +
  '    else if(office) { paneLo=vec2(.137,.212);paneHi=vec2(.863,.822); }' + #10 +
  '    else if(balconyExit) { paneLo=vec2(.246,.066);paneHi=vec2(.754,.798); }' + #10 +
  '    else if(glazed) { paneLo=vec2(.124,.205);paneHi=vec2(.876,.830); }' + #10 +
  '    else if(stair && upperBay) { paneLo=vec2(.238,.151);paneHi=vec2(.762,.843); }' + #10 +
  '    vec2 du1 = dFdx(baseUV), du2 = dFdy(baseUV);' + #10 +
  '    // Use the entire negative interval. Leaving even the last millimetre' + #10 +
  '    // on the windowed atlas draws white dashes along a sloping foundation.' + #10 +
  '    // UV.v is deliberately collapsed to zero on blind walls. Repeating' + #10 +
  '    // the atlas border across a multi-storey surface creates vertical bars.' + #10 +
  '    bool skirt=vBldSeed.y== -1. || vBldMetric.x<0.;' + #10 +
  '    bool solidWall=wall && house && !facade && (skirt ||' + #10 +
  '        (abs(baseUV.y)<.000001 && abs(du1.y)+abs(du2.y)<.000001));' + #10 +
  '    bool plainDeck=!wall && house && vBldNormalOS.y>.9998;' + #10 +
  '    vec2 aa = max(abs(du1)+abs(du2),vec2(0.001));' + #10 +
  '    float windowPixels = 1.0/max(max(aa.x,aa.y),0.0001);' + #10 +
  '    float detail = smoothstep(6.0,26.0,windowPixels)*' + #10 +
  '                   (1.0-smoothstep(100.0,155.0,length(toCamera)));' + #10 +
  '    vec2 grid = vec2(float(u_bld_grid_cols),float(u_bld_grid_rows));' + #10 +
  '    vec2 cell = vec2(float(matId-matId/u_bld_grid_cols*u_bld_grid_cols),' + #10 +
  '                     float(matId/u_bld_grid_cols));' + #10 +
  '    vec2 uv = fract(baseUV);' + #10 +
  '    float inner = 1.0-2.0*u_bld_cell_inset;' + #10 +
  '    vec2 atlasUV = (cell+u_bld_cell_inset+uv*inner)/grid;' + #10 +
  '    vec2 dx = du1*inner/grid, dy = du2*inner/grid;' + #10 +
  '    vec3 color=vec3(0), ns=vec3(0,0,1);' + #10 +
  '    if (!capture && !plainDeck && !solidWall) {' + #10 +
  '        // Filter colour and relief in texels using the unwrapped UV gradients.' + #10 +
  '        // Leave close views and opening masks at their original resolution.' + #10 +
  '        vec2 tileSize=vec2(textureSize(u_bld_normal_atlas,0))/grid;' + #10 +
  '        vec2 texels=aa*inner*tileSize;' + #10 +
  '        float band=smoothstep(.70,2.1,max(texels.x,texels.y));' + #10 +
  '' + #10 +
  '        // Spend only the margin to this cell''s outer edge, including its' + #10 +
  '        // replicated border. Never widen into a different atlas material.' + #10 +
  '        vec2 margin=(min(uv,1.-uv)*inner+u_bld_cell_inset)/(aa*inner);' + #10 +
  '        float limit=max(1.,min(margin.x,margin.y));' + #10 +
  '        float paint=wall && (!facade || authored) ? 1. :' + #10 +
  '                    (wall && matId!=4 ? 1.38 : 1.62);' + #10 +
  '        float diffuseFilter=min(limit,mix(1.,paint,band));' + #10 +
  '        float reliefFilter=min(limit,mix(1.,1.72,band));' + #10 +
  '        color=textureGrad(u_bld_atlas,atlasUV,dx*diffuseFilter,dy*diffuseFilter).rgb;' + #10 +
  '        vec2 ndx=dx*reliefFilter,ndy=dy*reliefFilter;' + #10 +
  '        ns=textureGrad(u_bld_normal_atlas,atlasUV,ndx,ndy).rgb*2.-1.;' + #10 +
  '        bldRoughness=clamp(textureGrad(u_bld_mask_atlas,atlasUV,ndx,ndy).r,.08,1.);' + #10 +
  '' + #10 +
  '        // A shorter averaged normal records unresolved slopes in a roof' + #10 +
  '        // pixel. Save their spread before normalization discards it.' + #10 +
  '        if (!wall) bldRoofSpread=.42*band*sqrt(max(0.,1.-dot(ns,ns)));' + #10 +
  '    }' + #10 +
  '    float lightness=dot(color,vec3(.299,.587,.114));' + #10 +
  '    // Generated windows use the pattern atlas below. Do not sample the old' + #10 +
  '    // glass mask only to overwrite it; roofs have no glass in either path.' + #10 +
  '    float glass = 0.0;' + #10 +
  '    if (wall && !solidWall && (!facade || authored)) glass=textureGrad(u_bld_glow_atlas,atlasUV,dx,dy).r;' + #10 +
  '    if (!capture) {' + #10 +
  '        if (solidWall) {' + #10 +
  '            color=matId>=12 ? vec3(.71) : u_bld_fallback_rgb[matId]*.68;' + #10 +
  '            bldRoughness=.86;' + #10 +
  '        } else if (plainDeck) bldRoughness=.88;' + #10 +
  '    }' + #10 +
  '    bldMetallic = clamp(u_bld_metallic[matId],0.0,1.0);' + #10 +
  '    bldCavity = 1.0;' + #10 +
  '    bldEnvironment = vec3(0);' + #10 +
  '' + #10 +
  '    vec3 dp1 = -dFdx(toCamera), dp2 = -dFdy(toCamera);' + #10 +
  '    vec3 N = normalize(vBldNormalOS);' + #10 +
  '    float determinant = du1.x*du2.y-du1.y*du2.x;' + #10 +
  '    float invDet = (determinant < 0.0 ? -1.0 : 1.0)/max(abs(determinant),1e-12);' + #10 +
  '    vec3 rawT = (dp1*du2.y-dp2*du1.y)*invDet;' + #10 +
  '    vec3 rawB = (dp2*du1.x-dp1*du2.x)*invDet;' + #10 +
  '    vec3 fallbackT = cross(abs(N.y)<0.9 ? vec3(0,1,0) : vec3(0,0,1),N);' + #10 +
  '    vec3 projectedT = rawT-N*dot(N,rawT);' + #10 +
  '    vec3 T = normalize(dot(projectedT,projectedT)>1e-12 ? projectedT : fallbackT);' + #10 +
  '    vec3 B = normalize(cross(N,T));' + #10 +
  '    if (dot(B,rawB)<0.0) B=-B;' + #10 +
  '    float moduleWidth=service ? 1. :' + #10 +
  '        (abs(determinant)<1e-12 ? 3.2 : clamp(length(rawT),.8,8.));' + #10 +
  '    vec2 moduleSize=vec2(moduleWidth,clamp(length(rawB),.8,8.));' + #10 +
  '    vec3 V=normalize(toCamera);' + #10 +
  '    vec2 panePoint=(uv-paneLo)/(paneHi-paneLo);' + #10 +
  '    float surround=0.;' + #10 +
  '    float frameTone=1.;' + #10 +
  '    float revealShadow=0.;' + #10 +
  '    // Parametric opening atlas: one coherent frame pattern per house, also' + #10 +
  '    // used by the prepared geometry catalogue. No extra texture fetch/draw.' + #10 +
  '    // Replace the OLD painted dividers and their normal map completely;' + #10 +
  '    // overlaying a new pattern would leave two incompatible window systems.' + #10 +
  '    if (facade && (!authored || balconyExit)) {' + #10 +
  '        float patternId=mod(floor(houseSeed+0.5),8.0);' + #10 +
  '        if (matId==1) patternId=3.0+mod(floor(houseSeed+0.5),4.0);' + #10 +
  '        vec4 pattern=u_bld_window_patterns[int(patternId)];' + #10 +
  '        if(office)pattern=vec4(upperBay ? 1. : 2.,0.,upperBay ? .72 : .75,0.);' + #10 +
  '        else if(balconyExit)pattern=vec4(1.,0.,.76,0.);' + #10 +
  '        else if(glazed)pattern=vec4(3.,0.,.77,0.);' + #10 +
  '        else if(stair && upperBay)pattern=vec4(1.,1.,0.,0.);' + #10 +
  '        vec2 paneSize=paneHi-paneLo;' + #10 +
  '        vec2 pa=aa/paneSize;' + #10 +
  '        vec2 paneM=max(moduleSize*paneSize,vec2(.15));' + #10 +
  '        float nearPane=smoothstep(14.,42.,windowPixels)*detail;' + #10 +
  '        // The hole is on the outside wall. Intersect the plane of the sash' + #10 +
  '        // inside that fixed hole for both the reflection pass and the colour pass.' + #10 +
  '        float revealDepth=glazed ? .084 : (stair ? .192 : .145);' + #10 +
  '        vec2 shift=-vec2(dot(T,V),dot(B,V))*(revealDepth*nearPane/max(.22,abs(dot(V,N))));' + #10 +
  '        panePoint+=shift/paneM;' + #10 +
  '        vec2 p=panePoint;' + #10 +
  '        float innerPane=bldRectangle(p,vec2(0.),vec2(1.),pa);' + #10 +
  '        float opening=bldBay(uv,paneLo,paneHi,aa);' + #10 +
  '        vec2 halfBar=vec2(.022)/paneM;' + #10 +
  '        vec2 edge=min(p,1.-p);' + #10 +
  '        vec2 gasket=1.-smoothstep(vec2(.034)/paneM-pa,vec2(.034)/paneM+pa,edge);' + #10 +
  '        float bars=0.0;' + #10 +
  '        if(pattern.x>.5){' + #10 +
  '            float cells=pattern.x+1.0;' + #10 +
  '            float d=abs(fract(p.x*cells+.5)-.5)/cells;' + #10 +
  '            bars=max(bars,bldJoint(d,halfBar.x,pa.x));' + #10 +
  '        }' + #10 +
  '        if(pattern.y>.5){' + #10 +
  '            float cells=pattern.y+1.0;' + #10 +
  '            float d=abs(fract(p.y*cells+.5)-.5)/cells;' + #10 +
  '            bars=max(bars,bldJoint(d,halfBar.y,pa.y));' + #10 +
  '        }' + #10 +
  '        if(pattern.z>.01)bars=max(bars,bldJoint(abs(p.y-pattern.z),halfBar.y,pa.y));' + #10 +
  '        float lip=max(gasket.x,gasket.y)*nearPane;' + #10 +
  '        // The hole and the sash coincide for distant windows. Multiplying' + #10 +
  '        // their coverages at that distance erases the penumbra twice.' + #10 +
  '        glass=opening*mix(1.,innerPane,nearPane)*(1.-max(bars,lip));' + #10 +
  '        // The frame protects the same area from wear in both passes.' + #10 +
  '        surround=bldBay(uv,paneLo-vec2(.035,.025),paneHi+vec2(.035,.025),aa);' + #10 +
  '        if(!capture) {' + #10 +
  '            // Remove all the old atlas normal map from the frame, including' + #10 +
  '            // the part outside the opening and the wall return.' + #10 +
  '            // The painted atlas and the sash may have different apparent' + #10 +
  '            // widths in the last few mip levels. Soften their contrast before' + #10 +
  '            // the building resolves to a few pixels per storey.' + #10 +
  '            float distant=1.-smoothstep(4.,17.,windowPixels);' + #10 +
  '            vec3 trim=mix(office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed),vec3(.562,.566,.552),distant*.48);' + #10 +
  '            color=mix(color,trim,surround);' + #10 +
  '            ns=mix(ns,vec3(0,0,1),surround);' + #10 +
  '            bldRoughness=mix(bldRoughness,.64,surround);' + #10 +
  '            float top=smoothstep(1.-pa.y,1.+pa.y,p.y);' + #10 +
  '            float low=1.-smoothstep(-pa.y,pa.y,p.y);' + #10 +
  '            float reveal=mix(.59-.24*top+.39*low,.84-.36*lip,innerPane);' + #10 +
  '            vec2 rim=min(uv-paneLo,paneHi-uv)*moduleSize;' + #10 +
  '            vec2 pix=aa*moduleSize;' + #10 +
  '            float recess=1.-smoothstep(-.037,.006+max(pix.x,pix.y),-min(rim.x,rim.y));' + #10 +
  '            float under=1.-smoothstep(-.05,.001,min(rim.x,rim.y));' + #10 +
  '            float outer=mix(.89,.70,recess*under);' + #10 +
  '            // Horizontal flashing and the narrow contact below it.' + #10 +
  '            vec2 margin=vec2(.035,.025)*moduleSize;' + #10 +
  '            float sillWidth=1.-smoothstep(margin.x+.018-pix.x,margin.x+.018+pix.x,-rim.x);' + #10 +
  '            float down=(paneLo.y-uv.y)*moduleSize.y;' + #10 +
  '            float sill=smoothstep(margin.y-.045-pix.y,margin.y-.045+pix.y,down);' + #10 +
  '            float seam=down-margin.y;' + #10 +
  '            float contact=smoothstep(-pix.y,pix.y,seam)*(1.-smoothstep(.007,.088+pix.y,seam));' + #10 +
  '            // Intersect a sun ray from the recessed sash with the exterior' + #10 +
  '            // opening. Backlit walls get ambient occlusion only. The projected' + #10 +
  '            // sill below the opening is independent of the view parallax.' + #10 +
  '            vec3 sun=gc_SunDirToward;' + #10 +
  '            float facing=dot(N,sun)*sign(dot(N,V));' + #10 +
  '            float sunlit=smoothstep(.058,.37,facing)*smoothstep(.032,.21,sun.y)*' + #10 +
  '                         (1.-smoothstep(.012,.19,rz_daylight.y))*nearPane;' + #10 +
  '            vec2 slope=vec2(dot(T,sun),dot(B,sun))/max(.24,facing);' + #10 +
  '            vec2 outside=p+slope*(revealDepth/paneM);' + #10 +
  '            float through=bldRectangle(outside,vec2(0.),vec2(1.),pa+vec2(.023)/paneM);' + #10 +
  '            revealShadow=sunlit*(1.-through);' + #10 +
  '            float side=sign(p.x-.5)*slope.x;' + #10 +
  '            float returnTone=clamp(.24*side,-.23,.23)*sunlit*(1.-innerPane)*(1.-top-low);' + #10 +
  '            reveal-=returnTone;' + #10 +
  '            frameTone=mix(1.,mix(outer+.16*sill,reveal,opening),nearPane);' + #10 +
  '            frameTone*=1.-.32*revealShadow*opening*innerPane;' + #10 +
  '            float flight=clamp(seam/max(.14,slope.y),0.,.078);' + #10 +
  '            float endDist=abs((uv.x-.5*(paneLo.x+paneHi.x))*moduleSize.x+flight*slope.x);' + #10 +
  '            float width=.5*paneM.x+margin.x+.019;' + #10 +
  '            float castMask=(1.-smoothstep(width-.018-pix.x,width+.018+pix.x,endDist))*' + #10 +
  '                smoothstep(-pix.y,pix.y,seam)*(1.-smoothstep(-.012-pix.y,.023+pix.y,seam-.078*slope.y));' + #10 +
  '            color*=1.-max(.41*sillWidth*contact*nearPane,.36*castMask*sunlit);' + #10 +
  '            bldCavity*=1.-(.19*sillWidth*contact+.11*opening*(1.-innerPane))*nearPane;' + #10 +
  '        }' + #10 +
  '    }' + #10 +
  '    bldView = V;' + #10 +
  '    if (dot(N,V)<0.0) { N=-N; B=-B; }' + #10 +
  '' + #10 +
  '    vec2 seed = vec2(mod(houseSeed,251.0),floor(houseSeed/251.0));' + #10 +
  '    float age = house ? bldAge(seed) : 0.0;' + #10 +
  '    vec2 metric = wall ? vec2(baseUV.x*moduleWidth,vBldMetric.x) : vBldMetric;' + #10 +
  '    // moduleWidth already contains derivatives. Treat the physical grid' + #10 +
  '    // spacing as constant on a face when estimating a pixel footprint.' + #10 +
  '    vec2 metricPixel=vec2(aa.x*moduleWidth,fwidth(vBldMetric.x));' + #10 +
  '    float facadeIdentity = mod(vBldSeed.y,65536.0);' + #10 +
  '    vec2 faceSeed = vec2(mod(facadeIdentity,251.0),floor(facadeIdentity/251.0));' + #10 +
  '    // Give each bay the same continuous weather field. Reconstructing its' + #10 +
  '    // horizontal coordinate from a screen-space width made wear patterns' + #10 +
  '    // drift at oblique angles. Convert just the slope back to metres below.' + #10 +
  '    // Service wall U is already a distance in metres. Treating every' + #10 +
  '    // metre as an entire window bay stretched the dirt into stripes.' + #10 +
  '    float bayScale=service ? 1. : 4.;' + #10 +
  '    vec2 weather=wall ? vec2(baseUV.x*bayScale,vBldMetric.x) : metric;' + #10 +
  '    vec2 weatherUV = weather*0.21 + seed + faceSeed*0.11;' + #10 +
  '    vec3 wash=bldNoiseSlope(weatherUV);' + #10 +
  '    vec3 speck=bldNoiseSlope(weatherUV*3.2+6.7);' + #10 +
  '    float macro=wash.x,fine=speck.x;' + #10 +
  '    vec2 washSlope=wash.yz*.21,speckSlope=speck.yz*(.21*3.2);' + #10 +
  '    if (wall) {' + #10 +
  '        // Skirts in existing caches have clamped/constant UVs. Bring the new' + #10 +
  '        // weather layer to the same value at the physical wall/skirt boundary,' + #10 +
  '        // without changing their atlas UVs or introducing a horizontal seam.' + #10 +
  '        vec2 fade=bldThreshold(0.,.70,vBldMetric.x);' + #10 +
  '        washSlope=washSlope*fade.x+vec2(0.,(macro-.5)*fade.y);' + #10 +
  '        speckSlope=speckSlope*fade.x+vec2(0.,(fine-.5)*fade.y);' + #10 +
  '        macro=mix(.5,macro,fade.x);' + #10 +
  '        fine=mix(.5,fine,fade.x);' + #10 +
  '    }' + #10 +
  '    float nonGlass = 1.0-glass;' + #10 +
  '    if (!capture) {' + #10 +
  '    color *= mix(vec3(1),u_bld_fallback_rgb[matId],u_bld_tint_amount[matId]);' + #10 +
  '    if (wall && photoTint>0) {' + #10 +
  '        // Colour and material are independent. Preserve the material''s relief' + #10 +
  '        // and tonal variation; leave glass and the window frames unchanged.' + #10 +
  '        vec2 inside = smoothstep(paneLo-0.035-aa,paneLo-0.035+aa,uv)*' + #10 +
  '                      (1.0-smoothstep(paneHi+0.035-aa,paneHi+0.035+aa,uv));' + #10 +
  '        float paint=solidWall ? 1. : nonGlass*(1.-inside.x*inside.y);' + #10 +
  '        float tone = clamp(dot(color,vec3(0.2126,0.7152,0.0722))/0.72,0.35,1.3);' + #10 +
  '        color = mix(color,u_bld_photo_tints[photoTint]*tone,paint);' + #10 +
  '    }' + #10 +
  '    if (house) {' + #10 +
  '        // Paint batches differ subtly between houses. Never dirty every wall equally.' + #10 +
  '        vec3 tint = mix(vec3(0.91,0.94,0.98),vec3(1.02,0.99,0.94),bldHash(seed+1.7));' + #10 +
  '        color *= mix(vec3(1),tint,nonGlass);' + #10 +
  '        color *= 1.0+(macro-0.5)*0.16*age*nonGlass;' + #10 +
  '    }' + #10 +
  '    } // color-only tint/age; common normal/mask remains below' + #10 +
  '    vec2 worldPixel=max(vec2(.003),vec2(abs(dp1.x)+abs(dp2.x)+abs(dp1.z)+abs(dp2.z),abs(dp1.y)+abs(dp2.y)));' + #10 +
  '    if (wall && house) {' + #10 +
  '        float footing = max(0.0,vBldMetric.x);' + #10 +
  '        float eave = max(0.0,vBldMetric.y);' + #10 +
  '        float buildingHeight = vBldSeed.z;' + #10 +
  '        if (!capture) {' + #10 +
  '        if (solidWall) {' + #10 +
  '            if (skirt) {' + #10 +
  '                // Project along the wall. A metre never changes length when' + #10 +
  '                // the camera moves, even with a collapsed UV on the skirt.' + #10 +
  '                vec2 m=vec2(dot(vBldSnowXZ,vec2(N.z,-N.x)),vBldMetric.x);' + #10 +
  '                color=bldPlinth(color,m,worldPixel,max(0.,baseUV.y*length(rawB)),seed,age);' + #10 +
  '            } else {' + #10 +
  '                if(service)' + #10 +
  '                    color=bldUtility(color,vec2(baseUV.x,footing),worldPixel,' + #10 +
  '                        buildingHeight,seed,vBldSeed.y,age);' + #10 +
  '                else {' + #10 +
  '                    color*=bldWallFinish(metric,metricPixel,seed,macro,buildingHeight);' + #10 +
  '                    color*=bldRenderCoat(metric,seed,worldPixel,age);' + #10 +
  '                }' + #10 +
  '            }' + #10 +
  '        } else if (facade && !authored) {' + #10 +
  '            if(matId==4)' + #10 +
  '                color=mix(color,bldBrick(color,baseUV,aa,seed,lightness,age),1.-surround);' + #10 +
  '            if(matId==0 || matId==2 || matId>=12) {' + #10 +
  '                vec2 m=vec2(dot(vBldSnowXZ,vec2(N.z,-N.x)),vBldMetric.x);' + #10 +
  '                color*=mix(1.,bldRenderCoat(m,seed,worldPixel,age),1.-surround);' + #10 +
  '            }' + #10 +
  '        }' + #10 +
  '        float family = mod(floor(houseSeed+0.5),4.0);' + #10 +
  '        if (facade && !authored) {' + #10 +
  '            // A house-wide construction system, rather than independent' + #10 +
  '            // random marks on each window. All lines filter in screen space.' + #10 +
  '            float rowEdge = min(uv.y,1.0-uv.y);' + #10 +
  '            float belt = bldJoint(rowEdge,.025,aa.y);' + #10 +
  '            float base = 1.0-smoothstep(0.65,0.78,footing);' + #10 +
  '            color *= 1.0-base*0.16*nonGlass;' + #10 +
  '            if (family<0.5 && buildingHeight>6.0) {' + #10 +
  '                float lowerStorey=1.0-smoothstep(length(rawB)-0.1,length(rawB)+0.1,footing);' + #10 +
  '                float joint=abs(fract(footing/0.42+0.5)-0.5)*0.42;' + #10 +
  '                float jointAA=max(fwidth(footing),0.004);' + #10 +
  '                float groove=bldJoint(joint,.012,jointAA);' + #10 +
  '                color*=1.0-(0.10+groove*0.18)*lowerStorey*nonGlass;' + #10 +
  '                color=mix(color,color*0.8+vec3(0.13,0.12,0.10),belt*nonGlass*0.75);' + #10 +
  '            } else if (family<1.5 && buildingHeight>12.0) {' + #10 +
  '                float spandrel=1.0-smoothstep(0.13-aa.y,0.13+aa.y,rowEdge);' + #10 +
  '                color*=mix(vec3(1),vec3(0.75,0.80,0.85),spandrel*nonGlass);' + #10 +
  '            } else if (family<2.5 && buildingHeight>8.0) {' + #10 +
  '                float panelEdge=min(fract(baseUV.x*0.5),1.0-fract(baseUV.x*0.5))*2.0;' + #10 +
  '                float joint=bldJoint(panelEdge,.008,aa.x);' + #10 +
  '                color*=1.0-(joint*0.18+belt*0.14)*nonGlass;' + #10 +
  '            } else if (buildingHeight>6.0) {' + #10 +
  '                color=mix(color,color*0.82+vec3(0.12,0.115,0.10),belt*nonGlass);' + #10 +
  '            }' + #10 +
  '        }' + #10 +
  '        vec3 contact=bldWallContact(footing,eave,macro);' + #10 +
  '        float splash = contact.x, damp = contact.y, underEave = contact.z;' + #10 +
  '        float streak = 0.0;' + #10 +
  '        if (facade) {' + #10 +
  '            vec2 cellId = floor(baseUV);' + #10 +
  '            // The source sill can belong to the floor above this fragment.' + #10 +
  '            // Keep its random identity when a streak crosses a floor UV seam.' + #10 +
  '            vec2 runoffCell = cellId+vec2(0.0,uv.y>paneLo.y ? 1.0 : 0.0);' + #10 +
  '            float paneSeed = bldHash(runoffCell+faceSeed);' + #10 +
  '            // Runoff starts at sill corners and follows gravity across the floor seam.' + #10 +
  '            float below = fract(paneLo.y-uv.y);' + #10 +
  '            bool leftCorner = abs(uv.x-paneLo.x)<abs(uv.x-paneHi.x);' + #10 +
  '            float cornerSeed = bldHash(runoffCell+faceSeed+(leftCorner ? vec2(7.3,2.1) : vec2(3.7,9.4)));' + #10 +
  '            float cornerDistance = min(abs(uv.x-paneLo.x),abs(uv.x-paneHi.x))*moduleWidth;' + #10 +
  '            float streakWidth = 0.045+0.035*fine;' + #10 +
  '            streak = (1.0-smoothstep(streakWidth,streakWidth+max(aa.x*moduleWidth,0.06),cornerDistance))*' + #10 +
  '                     (1.0-smoothstep(0.02,mix(0.12,0.48,paneSeed),below))*' + #10 +
  '                     smoothstep(0.43,0.84,cornerSeed)*mix(0.45,1.0,fine)*smoothstep(0.02,0.25,footing);' + #10 +
  '            // Above the last sill there is no imaginary next floor to leak from.' + #10 +
  '            if (vBldMetric.y < length(rawB)*(1.0-paneLo.y) && uv.y>paneLo.y) streak=0.0;' + #10 +
  '            // The entrance replaces this window and has no sill to leak from.' + #10 +
  '            if (entrance && runoffCell.x==doorBay && runoffCell.y==0.0) streak=0.0;' + #10 +
  '            // Per-pane frame paint. Derivative smoothing avoids thin-line shimmer.' + #10 +
  '            float frame=(authored && !balconyExit ?' + #10 +
  '                bldBay(uv,paneLo-vec2(.035,.025),paneHi+vec2(.035,.025),aa) : surround)*nonGlass;' + #10 +
  '            vec3 sash=(office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed))*frameTone;' + #10 +
  '            float trimWeight=mix(.42,1.,smoothstep(4.,18.,windowPixels));' + #10 +
  '            color=mix(color,sash,frame*trimWeight);' + #10 +
  '            float edge = min(min(uv.x-paneLo.x,paneHi.x-uv.x),' + #10 +
  '                             min(uv.y-paneLo.y,paneHi.y-uv.y));' + #10 +
  '            bldCavity *= 1.0-0.28*(1.0-smoothstep(0.0,0.055,edge))*glass;' + #10 +
  '        }' + #10 +
  '        if(autoFacade && buildingHeight>6.) {' + #10 +
  '            // Broad construction cues survive the loss of subpixel' + #10 +
  '            // mullions. Joints inside the panel are filtered in wall UV.' + #10 +
  '            float paint=nonGlass*(1.-surround);' + #10 +
  '            float cap=1.-smoothstep(.24,.58,eave);' + #10 +
  '            float base=1.-smoothstep(.63,.90,footing);' + #10 +
  '            float top=1.-smoothstep(2.40,3.10,eave);' + #10 +
  '            color*=1.-paint*(.10*cap+.11*base+.049*top);' + #10 +
  '            float strip=abs(uv.x-.5);' + #10 +
  '            if(office) {' + #10 +
  '                // Darker, continuous stone facing below the first spandrel.' + #10 +
  '                float course=1.-smoothstep(.88-aa.y,.93+aa.y,baseUV.y);' + #10 +
  '                vec3 tile=mix(vec3(.39,.415,.43),vec3(.59,.57,.53),fine);' + #10 +
  '                color=mix(color,tile*(.82+.24*macro),.64*course*paint);' + #10 +
  '                float band=bldJoint(uv.y-.938,.024,aa.y);' + #10 +
  '                float joint=bldJoint(min(uv.x,1.-uv.x),.006,aa.x);' + #10 +
  '                color*=1.-(.18*band+.12*joint)*paint;' + #10 +
  '            }' + #10 +
  '            if(stair){' + #10 +
  '                float band=1.-smoothstep(.374-aa.x,.374+aa.x,strip);' + #10 +
  '                float join=bldJoint(abs(strip-.391),.012,aa.x);' + #10 +
  '                vec3 core=family<1.5 ? vec3(.71,.74,.78) : vec3(.79,.74,.68);' + #10 +
  '                color*=mix(vec3(1.),core,band*paint)*(1.-.26*join*paint);' + #10 +
  '                bldCavity*=1.-.108*band;' + #10 +
  '            }' + #10 +
  '            if(glazed){' + #10 +
  '                float topShadow=smoothstep(.71-aa.y,.955+aa.y,uv.y);' + #10 +
  '                float recess=1.-smoothstep(.415-aa.x,.415+aa.x,strip);' + #10 +
  '                float outline=bldJoint(abs(strip-.421),.015,aa.x);' + #10 +
  '                float lintel=bldJoint(uv.y-.938,.026,aa.y);' + #10 +
  '                vec3 reveal=mix(vec3(.58,.59,.56),vec3(.39,.415,.445),step(1.5,family));' + #10 +
  '                vec3 sill=mix(vec3(.50,.53,.52),vec3(.63,.60,.54),step(1.5,family));' + #10 +
  '                color=mix(color,reveal,recess*paint*.61);' + #10 +
  '                color=mix(color,sill,lintel*recess);' + #10 +
  '                color*=1.-(.25*outline+.20*topShadow)*nonGlass;' + #10 +
  '                bldCavity*=1.-recess*(.16+.38*topShadow);' + #10 +
  '            }' + #10 +
  '            // The first storey bears the weathering of the pavement and' + #10 +
  '            // the underside of projecting floor slabs.' + #10 +
  '            float floorLine=abs(baseUV.y-1.);' + #10 +
  '            float first=1.-smoothstep(.935-aa.y,1.+aa.y,baseUV.y);' + #10 +
  '            float edge=bldJoint(floorLine,.023,aa.y);' + #10 +
  '            color*=1.-(.082*first+.174*edge)*paint;' + #10 +
  '        }' + #10 +
  '        float dirt = clamp((splash*0.22+damp*0.16+underEave*0.13+streak*0.26)*age,0.0,0.40)*nonGlass;' + #10 +
  '        color *= 1.0-dirt;' + #10 +
  '        if(autoFacade && detail>.001) {' + #10 +
  '            // Different drying rates in the lower coat. Anchor the varying' + #10 +
  '            // water line to the foundation, independent of screen derivatives.' + #10 +
  '            float exposed=detail*nonGlass*(1.-surround)*smoothstep(.025,.16,footing);' + #10 +
  '            float run=1.-smoothstep(.075,.31+.29*macro+.23*fine,footing);' + #10 +
  '            float heel=exposed*run*(.044+.19*age);' + #10 +
  '            vec3 deposit=mix(vec3(.86,.82,.95),vec3(.69,.86,1.12),fine);' + #10 +
  '            color*=1.-deposit*heel;' + #10 +
  '            bldCavity*=1.-.31*heel;' + #10 +
  '        }' + #10 +
  '        color = mix(color,color*vec3(0.92,0.94,0.85),damp*age*0.26*nonGlass);' + #10 +
  '        // Old plaster fades and loses its coating locally, with a roughness change.' + #10 +
  '        bool plaster = matId==0 || matId==2 || matId>=12;' + #10 +
  '        float plasterPatch = smoothstep(0.64,0.82,macro)*age*nonGlass;' + #10 +
  '        if (plaster) color = mix(color,color*0.92+vec3(0.055,0.050,0.044),plasterPatch*0.38);' + #10 +
  '        bldRoughness = clamp(bldRoughness+dirt*0.5+plasterPatch*0.09-damp*age*0.09,0.18,1.0);' + #10 +
  '        bldCavity *= 1.0-underEave*0.12-splash*0.07;' + #10 +
  '        }' + #10 +
  '        // A second screen derivative of the recovered module width is' + #10 +
  '        // undefined. Differentiate the two wear masks in wall space and' + #10 +
  '        // keep the surrounding plaster relief off the glass and frames.' + #10 +
  '        vec2 patchMask=bldThreshold(.50,.75,macro);' + #10 +
  '        vec2 flakeMask=bldThreshold(.66,.78,fine);' + #10 +
  '        vec2 slope=washSlope*(patchMask.y*flakeMask.x)+speckSlope*(flakeMask.y*patchMask.x);' + #10 +
  '        slope.x*=bayScale/moduleWidth;' + #10 +
  '        float depth=(matId==0 || matId==2 || matId>=12) ? .012 : .003;' + #10 +
  '        N=normalize(N+(T*slope.x+B*slope.y)*(depth*age*detail*nonGlass*(1.-surround)));' + #10 +
  '        if (entrance) {' + #10 +
  '            // Replace a complete ground-floor window, from footing to its lintel.' + #10 +
  '            // These physical bounds also drive DoorBounds and the near geometry.' + #10 +
  '            float doorCenter = (doorBay+0.5)*moduleWidth;' + #10 +
  '            float halfWidth = max(1.10,(paneHi.x-paneLo.x+0.07)*moduleWidth)*0.5;' + #10 +
  '            float doorHeight = min(vBldSeed.z-0.30,' + #10 +
  '                                   max(2.30,(paneHi.y+0.025)*length(rawB)));' + #10 +
  '            vec2 doorUV = vec2(metric.x-doorCenter,footing);' + #10 +
  '            vec2 doorAA = max(metricPixel,vec2(.01));' + #10 +
  '            float door = bldRectangle(doorUV,vec2(-halfWidth,0),vec2(halfWidth,doorHeight),doorAA);' + #10 +
  '            float innerDoor = bldRectangle(doorUV,vec2(-halfWidth+0.065,0.045),' + #10 +
  '                                                vec2(halfWidth-0.065,doorHeight-0.065),doorAA);' + #10 +
  '            glass *= 1.0-door;' + #10 +
  '            if (!capture) {' + #10 +
  '            // On a pair of leaves the pulls meet at the centre, with a' + #10 +
  '            // common lock height in metres regardless of the storey height.' + #10 +
  '            bool paired = halfWidth>.80;' + #10 +
  '            float leafWidth=paired ? halfWidth : 2.*halfWidth;' + #10 +
  '            vec2 leaf=vec2(paired ? halfWidth-abs(doorUV.x) : doorUV.x+halfWidth,doorUV.y);' + #10 +
  '            vec2 panelUV=leaf/vec2(leafWidth,doorHeight);' + #10 +
  '            vec2 panelAA=doorAA/vec2(leafWidth,doorHeight);' + #10 +
  '            float panel=bldRectangle(panelUV,vec2(.141,.092),vec2(.859,.419),panelAA);' + #10 +
  '            float glassDoor=office ? bldRectangle(leaf,vec2(.124,.204),vec2(leafWidth-.089,doorHeight-.132),doorAA)' + #10 +
  '                : bldRectangle(panelUV,vec2(.155,.536),vec2(.845,.914),panelAA);' + #10 +
  '            vec3 paint=mix(vec3(.29,.32,.315),bldFrameColor(houseSeed),.52);' + #10 +
  '            vec3 casing=paint*.59;' + #10 +
  '            vec3 doorTint=mix(vec3(.16,.211,.228),vec3(.385,.452,.48),' + #10 +
  '                              smoothstep(.49,.94,panelUV.y));' + #10 +
  '            if (innerDoor>0.0 && detail>0.0) {' + #10 +
  '                float groove=bldRectangle(panelUV,vec2(.12,.078),vec2(.88,.431),panelAA)-panel;' + #10 +
  '                float trim=bldRectangle(panelUV,vec2(.134,.525),vec2(.866,.925),panelAA)-glassDoor;' + #10 +
  '                float rain=smoothstep(.02,.24,footing);' + #10 +
  '                float quiet=bldNoise(leaf*vec2(19.,5.)+houseSeed*.007);' + #10 +
  '                paint*=.885+.125*quiet+.065*panel-.37*groove-.58*trim;' + #10 +
  '                paint*=.87+.13*rain;' + #10 +
  '                paint+=vec3(.065)*bldRectangle(panelUV,vec2(.14,.08),vec2(.86,.088),panelAA);' + #10 +
  '                if (paired) paint*=.48+.52*smoothstep(-.005,doorAA.x+.016,abs(doorUV.x));' + #10 +
  '                float shield=bldRectangle(leaf,vec2(.092,.055),vec2(leafWidth-.062,.19),doorAA);' + #10 +
  '                paint=mix(paint,vec3(.43,.438,.424)*(.80+.15*rain+.11*quiet),shield);' + #10 +
  '                vec2 pull=leaf-vec2(leafWidth-.128,1.052);' + #10 +
  '                vec2 aa=max(vec2(.002),metricPixel*.64);' + #10 +
  '                float plate=bldRectangle(pull,vec2(-.037,-.13),vec2(.037,.045),aa);' + #10 +
  '                float shadow=bldRectangle(pull,vec2(-.148,-.045),vec2(.015,.006),aa);' + #10 +
  '                float pin=1.-smoothstep(.007,.012+aa.x,length(pull+vec2(0.,.081)));' + #10 +
  '                float bar=bldRectangle(pull,vec2(-.132,-.015),vec2(.019,.016),aa);' + #10 +
  '                paint=mix(paint,vec3(.405,.41,.42)*(.98+.23*quiet),plate);' + #10 +
  '                paint*=1.-.56*shadow-.72*pin;' + #10 +
  '                paint=mix(paint,vec3(.71,.727,.73)*(.91+.31*smoothstep(-.009,.013,pull.y)),bar*detail);' + #10 +
  '                if(office) {' + #10 +
  '                    // Metal stiles and pulls measured from the threshold,' + #10 +
  '                    // with a fixed transom instead of an oversized leaf.' + #10 +
  '                    paint=vec3(.245,.276,.285)*(.88+.15*quiet+.13*rain);' + #10 +
  '                    vec2 offset=leaf-vec2(leafWidth-.173,1.08);' + #10 +
  '                    float handle=bldRectangle(offset,vec2(-.021,-.326),vec2(.021,.326),aa);' + #10 +
  '                    float rail=bldRectangle(leaf,vec2(.068,.92),vec2(leafWidth-.057,1.015),doorAA);' + #10 +
  '                    doorTint=mix(vec3(.114,.162,.178),vec3(.37,.45,.48),' + #10 +
  '                        smoothstep(.33,1.06,panelUV.y+.11*dot(V,T)));' + #10 +
  '                    doorTint=mix(doorTint,vec3(.29,.326,.334),rail);' + #10 +
  '                    doorTint=mix(doorTint,vec3(.66,.68,.685)*' + #10 +
  '                        (.86+.27*smoothstep(-.012,.013,offset.x)),handle);' + #10 +
  '                    glassDoor*=1.-max(rail,handle);' + #10 +
  '                    paint=mix(paint,doorTint,max(rail,handle));' + #10 +
  '                }' + #10 +
  '                float transom=office ? 2.21 : doorHeight*.791;' + #10 +
  '                float mullion=bldRectangle(leaf,vec2(.08,transom),vec2(leafWidth-.08,transom+.043),doorAA);' + #10 +
  '                doorTint=mix(doorTint,paint*.58,mullion);' + #10 +
  '                glassDoor*=1.-mullion;' + #10 +
  '            }' + #10 +
  '            paint=mix(paint,doorTint,glassDoor);' + #10 +
  '            color=mix(color,casing,door);' + #10 +
  '            color = mix(color,paint,innerDoor);' + #10 +
  '            // Wall-mounted porch light beside the jamb, below the canopy.' + #10 +
  '            vec2 lp=doorUV-vec2(halfWidth+.20,doorHeight-.18);' + #10 +
  '            float housing=bldRectangle(lp,vec2(-.123,-.155),vec2(.123,.155),doorAA);' + #10 +
  '            float diffuser=bldRectangle(lp,vec2(-.092,-.115),vec2(.092,.102),doorAA);' + #10 +
  '            color=mix(color,vec3(.10,.12,.13),housing);' + #10 +
  '            color=mix(color,vec3(.69,.70,.64),diffuser);' + #10 +
  '            float canopy=bldRectangle(doorUV,vec2(-halfWidth-.29,doorHeight+.044),' + #10 +
  '                                      vec2(halfWidth+.29,doorHeight+.19),doorAA);' + #10 +
  '            float shade=bldRectangle(doorUV,vec2(-halfWidth-.24,doorHeight-.55),' + #10 +
  '                                      vec2(halfWidth+.25,doorHeight+.053),doorAA);' + #10 +
  '            color=mix(color,vec3(.258,.268,.266),canopy);' + #10 +
  '            color*=1.-.33*shade*smoothstep(doorHeight-.52,doorHeight+.04,footing);' + #10 +
  '            bldEntryLight=(vec3(1.,.85,.56)*diffuser+' + #10 +
  '                (office ? vec3(.46,.456,.397) : vec3(.45,.365,.238))*glassDoor*innerDoor)*rz_daylight.z;' + #10 +
  '            // Remove the old pane''s reflection and mullion normals as well as' + #10 +
  '            // its color; otherwise the window remains visible through the door.' + #10 +
  '            ns = mix(ns,vec3(0,0,1),door);' + #10 +
  '            bldRoughness = mix(bldRoughness,0.63,door);' + #10 +
  '            bldMetallic *= 1.0-door;' + #10 +
  '            bldCavity = mix(bldCavity,0.90+0.08*panel,door);' + #10 +
  '            }' + #10 +
  '        }' + #10 +
  '    } else if (!wall && house && !capture) {' + #10 +
  '        // The default roof atlas was almost white under noon exposure.' + #10 +
  '        // Keep authored coloured/white roofs; neutral roofs get realistic' + #10 +
  '        // mineral/metal reflectance with one stable finish per building.' + #10 +
  '        float finish=bldHash(seed+vec2(17.1,8.3));' + #10 +
  '        if (plainDeck && vBldSeed.x>=2097152.) {' + #10 +
  '            // Narrow folded sheets on low service buildings. Metric roof' + #10 +
  '            // coordinates keep seams continuous across the triangle diagonal.' + #10 +
  '            vec2 p=baseUV*4.;' + #10 +
  '            vec2 px=(abs(du1)+abs(du2))*4.;' + #10 +
  '            float across=abs(fract(p.x/.554+.5)-.5)*.554;' + #10 +
  '            float seam=bldJoint(across,.017,px.x);' + #10 +
  '            float lit=bldJoint(across-.017,.009,px.x);' + #10 +
  '            float sharp=1.-smoothstep(.055,.38,px.x);' + #10 +
  '            color=mix(vec3(.269,.296,.32),vec3(.54,.56,.565),finish);' + #10 +
  '            color*=.93+macro*.08+fine*.057+(.178*lit-.39*seam)*sharp;' + #10 +
  '            ns=vec3(0.,0.,1.);bldRoughness=.69;bldMetallic=.29;' + #10 +
  '        } else if (plainDeck) {' + #10 +
  '            color=bldDeck(baseUV*4.,(abs(du1)+abs(du2))*4.,seed,finish,macro,fine,matId,ns);' + #10 +
  '            bldMetallic=0.;' + #10 +
  '        }' + #10 +
  '        else if (matId==6) color*=mix(vec3(0.31,0.35,0.39),vec3(0.52,0.49,0.44),finish);' + #10 +
  '        else if (matId==7 || matId==10) color*=mix(0.68,0.84,finish);' + #10 +
  '        else if (matId==11) color*=mix(vec3(0.39,0.40,0.42),vec3(0.57,0.52,0.45),finish);' + #10 +
  '        // Broad roof patina, aligned with the roof''s own planar coordinates.' + #10 +
  '        float patina = smoothstep(0.40,0.79,macro)*age;' + #10 +
  '        color *= 1.0-patina*0.17;' + #10 +
  '        if (matId==7) color = mix(color,vec3(0.31,0.25,0.20),patina*0.20);' + #10 +
  '        bldRoughness = clamp(bldRoughness+patina*0.13,0.1,1.0);' + #10 +
  '    }' + #10 +
  '' + #10 +
  '    bldNormal=N;' + #10 +
  '    if (!capture) {' + #10 +
  '        bldNormal = normalize(T*ns.x+B*ns.y+N*max(0.1,ns.z));' + #10 +
  '        if(!wall && rz_scene.w>0.)bldSnow(color,normalize(vBldNormalOS).y);' + #10 +
  '        bldAlbedo = gc_SRGBtoLINEAR(clamp(color,vec3(0.01),vec3(1)));' + #10 +
  '    }' + #10 +
  '    if (glass>0.01) {' + #10 +
  '        vec2 cellId = floor(baseUV)+faceSeed;' + #10 +
  '        vec2 tilt = vec2(bldHash(cellId+5.3),bldHash(cellId+9.2))*2.0-1.0;' + #10 +
  '        vec3 glassN = normalize(N+(T*tilt.x+B*tilt.y)*u_bld_window_tilt);' + #10 +
  '        rzBldRequest=vec4(glassN*.5+.5,glass);' + #10 +
  '        if (capture) return;' + #10 +
  '        float roomSeed = bldHash(cellId)*233.0;' + #10 +
  '        bldNormal = normalize(mix(bldNormal,glassN,glass));' + #10 +
  '        vec2 pane=clamp(panePoint,vec2(0.),vec2(1.));' + #10 +
  '        vec3 ray = vec3(-dot(V,T),-dot(V,B),-dot(V,N));' + #10 +
  '        // Correct the ray for the non-square window (metres, not square UVs).' + #10 +
  '        ray.xy /= max(vec2(moduleWidth,length(rawB))*(paneHi-paneLo),vec2(0.1));' + #10 +
  '        float transmission;' + #10 +
  '        vec3 room;' + #10 +
  '        if(office) {' + #10 +
  '            // Roller shades and a ceiling grid visible through the glazing.' + #10 +
  '            // One electrical circuit often supplies several neighbouring bays.' + #10 +
  '            vec2 circuit=vec2(floor(floor(baseUV.x)/3.),floor(baseUV.y))+faceSeed;' + #10 +
  '            float shade=bldHash(cellId+31.);' + #10 +
  '            vec2 pa=aa/(paneHi-paneLo);' + #10 +
  '            vec2 back=pane+ray.xy*(.27/max(.24,-ray.z));' + #10 +
  '            float blind=smoothstep(.22+.89*shade-pa.y,.22+.89*shade+pa.y,pane.y);' + #10 +
  '            float stripe=bldJoint(abs(fract(pane.y*26.+.5)-.5)/26.,.005,pa.y);' + #10 +
  '            float panel=bldRectangle(fract(back*vec2(1.47,1.)),' + #10 +
  '                vec2(.11,.724),vec2(.82,.803),pa*1.7);' + #10 +
  '            room=mix(vec3(.065,.098,.116),vec3(.169,.192,.204),smoothstep(.56,.85,back.y));' + #10 +
  '            room=mix(room,vec3(.31,.34,.337)*(.88+.11*shade-.11*stripe*detail),blind);' + #10 +
  '            vec4 source=officeLight(circuit,rz_daylight.z);' + #10 +
  '            bldWindowLight=source.rgb*source.w*glass*(.76-.26*blind+.23*panel*(1.-blind)*detail);' + #10 +
  '        } else {' + #10 +
  '        room=bldRoom(pane,ray,roomSeed,detail,aa/(paneHi-paneLo),transmission);' + #10 +
  '        if(stair && upperBay) {' + #10 +
  '            // Shared stairwells have diffuse glazing and one light circuit.' + #10 +
  '            float hall=.56+.25*bldHash(faceSeed+vec2(floor(baseUV.x),.4));' + #10 +
  '            room=mix(room,vec3(.122,.149,.158),.6);' + #10 +
  '            bldWindowLight=vec3(.82,.786,.65)*glass*hall*rz_daylight.z;' + #10 +
  '        } else {' + #10 +
  '            bldWindowLight=roomLight(cellId,room,glass*transmission);' + #10 +
  '            if(glazed)bldWindowLight*=.79;' + #10 +
  '        }' + #10 +
  '        }' + #10 +
  '        float glazeShade=1.;' + #10 +
  '        if(autoFacade) {' + #10 +
  '            // The deep upper and lateral returns cast a short soft shade' + #10 +
  '            // on the glass, tied to the opening rather than the camera.' + #10 +
  '            float lip=1.-smoothstep(.018,.19+aa.y,1.-pane.y);' + #10 +
  '            float side=1.-smoothstep(.012,.114+aa.x,min(pane.x,1.-pane.x));' + #10 +
  '            float resolved=smoothstep(4.,24.,windowPixels);' + #10 +
  '            glazeShade-=resolved*(.32*lip+.13*side);' + #10 +
  '            // The sun reaches only part of the room. Keep the environment' + #10 +
  '            // reflection intact where the recess blocks direct illumination.' + #10 +
  '            room*=1.-.47*revealShadow;' + #10 +
  '            // Each room has a distinct light source. Resolve its falloff on' + #10 +
  '            // the blind and curtain, without brightening mullions or unlit glass.' + #10 +
  '            vec2 bulb=vec2(.5+.26*tilt.y,.69+.13*tilt.x);' + #10 +
  '            vec2 offset=(pane-bulb)*vec2(.98,1.09);' + #10 +
  '            float field=1./(1.+2.8*dot(offset,offset));' + #10 +
  '            float glow=(.70+.48*field)*(1.-.19*lip-.14*side);' + #10 +
  '            bldWindowLight=min(vec3(glass),bldWindowLight*mix(1.,glow,resolved));' + #10 +
  '        }' + #10 +
  '        bldEnvironment=glass*glazeShade*bldGlazing(V,glassN,room*bldCavity,tilt.x*.5+.5);' + #10 +
  '        bldAlbedo *= 1.0-glass*0.97;' + #10 +
  '        bldRoughness = mix(bldRoughness,0.16,glass);' + #10 +
  '        bldMetallic *= 1.0-glass;' + #10 +
  '    }' + #10 +
  '}' + #10 +
  '' + #10 +
  '// The per-tile sheet holds measured elevations and a small set of repeated' + #10 +
  '// architectural bays. Derivatives come from the continuous wall, before' + #10 +
  '// wrapping. Clamp to the gutters, including at a grazing view of a corner.' + #10 +
  'vec4 bldSheet(vec2 at, vec2 dx, vec2 dy) {' + #10 +
  '    vec2 inv=1.0/vec2(textureSize(u_bld_facade_sheet,0));' + #10 +
  '    float m2=max(dot(dx,dx),dot(dy,dy));' + #10 +
  '    float k=min(1.,7.75*inversesqrt(max(.00001,m2)));' + #10 +
  '    return textureGrad(u_bld_facade_sheet,at*inv,dx*(k*inv),dy*(k*inv));' + #10 +
  '}' + #10 +
  'vec4 bldBaySample(float style,vec2 p,vec2 dx,vec2 dy) {' + #10 +
  '    vec2 start=vec2(mod(style,4.),floor(style*.25))*64.+16.;' + #10 +
  '    // Continuous gradients give one anisotropic lookup even across a' + #10 +
  '    // wrap. At a grazing view several adjoining windows share a pixel,' + #10 +
  '    // while storeys still cover different rows on the screen.' + #10 +
  '    vec2 span=abs(dx)+abs(dy);' + #10 +
  '    vec2 at=start+fract(p)*32.;' + #10 +
  '    vec4 value=bldSheet(at,dx*46.,dy*46.);' + #10 +
  '    if(max(span.x,span.y)<.135)return value;' + #10 +
  '    vec2 inv=1./vec2(textureSize(u_bld_facade_sheet,0));' + #10 +
  '    if(span.x>.135) {' + #10 +
  '        float w=smoothstep(.135,.52,span.x);' + #10 +
  '        float lod=clamp(log2(max(1.,span.y*36.)),0.,2.);' + #10 +
  '        vec4 row=textureLod(u_bld_facade_sheet,vec2(start.x-14.,at.y)*inv,lod);' + #10 +
  '        value=mix(value,row,w);' + #10 +
  '    }' + #10 +
  '    float flatness=smoothstep(.15,.55,span.y)*smoothstep(.085,.29,span.x);' + #10 +
  '    if(flatness>0.) {' + #10 +
  '        vec4 mean=textureLod(u_bld_facade_sheet,(start+16.)*inv,5.);' + #10 +
  '        value=mix(value,mean,flatness);' + #10 +
  '    }' + #10 +
  '    return value;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Keep the near shader for the actual rooms. Once they are too small to' + #10 +
  '// resolve, use the premultiplied coat and continuous coverage of the pane.' + #10 +
  '// The pane ID still belongs to the original glass and follows the same' + #10 +
  '// lighting schedule as it did in the close-up.' + #10 +
  'vec3 bldOfficeRadiance(vec2 key) {' + #10 +
  '    vec4 lamp=officeLight(key,rz_daylight.z);' + #10 +
  '    return lamp.rgb*lamp.w;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Filter the room selection as well as the glazing. A footprint straddling' + #10 +
  '// a bay boundary must not switch the full pixel to another occupant.' + #10 +
  'vec3 bldStripLight(vec2 room,vec2 span) {' + #10 +
  '    vec3 mean=vec3(.21,.17,.13)*rz_daylight.z;' + #10 +
  '    float width=max(span.x,span.y);' + #10 +
  '    if(width>=.35)return mean;' + #10 +
  '    vec2 k=floor(room), side=fract(room)-.5;' + #10 +
  '    vec2 w=max(vec2(0.),.5-(.5-abs(side))/max(span,vec2(.0001)));' + #10 +
  '    vec2 stepX=vec2(sign(side.x),0.);' + #10 +
  '    vec3 row=bldOfficeRadiance(k);' + #10 +
  '    if(w.x>0.)row=mix(row,bldOfficeRadiance(k+stepX),w.x);' + #10 +
  '    if(w.y>0.) {' + #10 +
  '        k.y+=sign(side.y);' + #10 +
  '        vec3 nextRow=bldOfficeRadiance(k);' + #10 +
  '        if(w.x>0.)nextRow=mix(nextRow,bldOfficeRadiance(k+stepX),w.x);' + #10 +
  '        row=mix(row,nextRow,w.y);' + #10 +
  '    }' + #10 +
  '    return mix(row,mean,smoothstep(.096,.35,width));' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldProjected(vec3 n,float surface,float fade,vec2 uv,vec2 dx,vec2 dy) {' + #10 +
  '    bool layered=vBldMatId< -24.5;' + #10 +
  '    float filterWidth=layered ? 1.12 : 1.56;' + #10 +
  '    vec4 tex=bldSheet(uv,dx*filterWidth,dy*filterWidth);' + #10 +
  '    float glass=tex.a;' + #10 +
  '    vec3 interior=vec3(.048,.051,.056);' + #10 +
  '    vec3 glow=vec3(0.);' + #10 +
  '    if(layered) {' + #10 +
  '        interior=vec3(.061,.108,.141)*.735;' + #10 +
  '        if(rz_daylight.z>.001) {' + #10 +
  '            vec2 bay=vBldUV/vBldProjection.z;' + #10 +
  '            vec2 footprint=fwidth(bay);' + #10 +
  '            if(glass>0.)glow=bldStripLight(bay,footprint)*glass*.82;' + #10 +
  '        }' + #10 +
  '    } else if(rz_daylight.z>.001 && surface==1.)' + #10 +
  '        glow=roomLight(vec2(floor(vBldSeed.w+.5),13.7),interior,glass);' + #10 +
  '    vec3 env=bldGlazing(bldView,n,interior,.5);' + #10 +
  '    bldWindowLight=mix(bldWindowLight,glow,fade);' + #10 +
  '    if(layered)env*=1.45;' + #10 +
  '    bldAlbedo=mix(bldAlbedo,tex.rgb*(layered ? .905-.70*glass*(1.-glass) : .958),fade);' + #10 +
  '    bldEnvironment=mix(bldEnvironment,env*glass,fade);' + #10 +
  '    bldMetallic*=1.-fade;' + #10 +
  '    bldRoughness=mix(bldRoughness,mix(.8,.19,glass),fade);' + #10 +
  '    bldCavity=mix(bldCavity,1.-.08*glass,fade);' + #10 +
  '    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),fade);' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldDistantPanel(vec3 paint,float style,vec3 n,vec2 p,vec2 dx,vec2 dy,float blend) {' + #10 +
  '    vec4 tex=bldBaySample(style-9.,p,dx,dy);' + #10 +
  '    bool stone=style<12. || style>=16.;' + #10 +
  '    bool homes=style==14.;' + #10 +
  '    vec3 frame=stone ? vec3(.48,.45,.39) : vec3(.29,.335,.37);' + #10 +
  '    if(style==18.)frame=vec3(.19,.178,.155);' + #10 +
  '    vec3 coat=gc_SRGBtoLINEAR(paint)*tex.r*2.+gc_SRGBtoLINEAR(frame)*tex.g;' + #10 +
  '    float glass=tex.b;' + #10 +
  '    vec2 key=floor(p)+vec2(mod(vBldSeed.z,191.),mod(floor(vBldSeed.z/191.),173.));' + #10 +
  '    float resolved=1.-smoothstep(.096,.35,max(abs(dx.x)+abs(dy.x),abs(dx.y)+abs(dy.y)));' + #10 +
  '    float variation=mix(.5,bldHash(key),resolved);' + #10 +
  '    vec3 room=(stone || homes ? vec3(.052,.063,.078) : vec3(.061,.108,.141))*(.12+1.23*variation);' + #10 +
  '    vec3 sky=bldGlazing(bldView,n,room,.32+.59*variation)*(stone || homes ? 1.02 : 1.45);' + #10 +
  '    vec3 glow=vec3(0.);' + #10 +
  '    if(rz_daylight.z>.001 && glass>0.) {' + #10 +
  '        vec4 lamp=(homes || style==9.) ? homeLight(key,rz_daylight.z) : officeLight(key,rz_daylight.z);' + #10 +
  '        glow=mix(vec3(.21,.17,.13)*rz_daylight.z,lamp.rgb*lamp.w,resolved)*glass*.82;' + #10 +
  '    }' + #10 +
  '    bldWindowLight=mix(bldWindowLight,glow,blend);' + #10 +
  '    // A partially resolved opening includes the shadow of its reveal.' + #10 +
  '    // Avoid a pale fringe where the pane and light wall share one pixel.' + #10 +
  '    float reveal=glass*(1.-glass);' + #10 +
  '    bldAlbedo=mix(bldAlbedo,coat*(.905-.70*reveal),blend);' + #10 +
  '    bldEnvironment=mix(bldEnvironment,sky*tex.a,blend);' + #10 +
  '    bldCavity=mix(bldCavity,1.-.24*glass,blend);' + #10 +
  '    bldRoughness=mix(bldRoughness,mix(.79,.165,glass),blend);' + #10 +
  '    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),blend);' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldDistantBay(vec3 toCamera,vec2 p,vec2 dx,vec2 dy,int matId,int photoTint,' + #10 +
  '                   float houseSeed,float style,bool office,float fade) {' + #10 +
  '    vec4 tex=bldBaySample(style,p,dx,dy);' + #10 +
  '    vec3 v=normalize(toCamera);' + #10 +
  '    vec3 n=normalize(vBldNormalOS);' + #10 +
  '    if(dot(n,v)<0.)n=-n;' + #10 +
  '    vec2 grid=vec2(float(u_bld_grid_cols),float(u_bld_grid_rows));' + #10 +
  '    vec2 cell=vec2(float(matId-matId/u_bld_grid_cols*u_bld_grid_cols),' + #10 +
  '                   float(matId/u_bld_grid_cols));' + #10 +
  '    // Sample only the painted jamb, excluding the atlas window itself.' + #10 +
  '    vec2 uv=vec2(.144,.18+.64*fract(p.y));' + #10 +
  '    vec2 unit=(1.-2.*u_bld_cell_inset)/grid;' + #10 +
  '    vec3 wall=textureGrad(u_bld_atlas,(cell+u_bld_cell_inset)/grid+uv*unit,' + #10 +
  '                            vec2(.093,0.)*unit,vec2(0.,.122)*unit).rgb;' + #10 +
  '    wall*=mix(vec3(1),u_bld_fallback_rgb[matId],u_bld_tint_amount[matId]);' + #10 +
  '    if(photoTint>0)wall=u_bld_photo_tints[photoTint]*clamp(dot(wall,vec3(.2126,.7152,.0722))/.72,.35,1.3);' + #10 +
  '    vec2 seed=vec2(mod(houseSeed,251.),floor(houseSeed/251.));' + #10 +
  '    wall*=mix(vec3(.91,.94,.98),vec3(1.02,.99,.94),bldHash(seed+1.7));' + #10 +
  '    float glass=tex.b;' + #10 +
  '    vec3 frame=office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed);' + #10 +
  '    vec3 paint=gc_SRGBtoLINEAR(clamp(wall,vec3(0.),vec3(1.)))*tex.r*2.+gc_SRGBtoLINEAR(frame)*tex.g;' + #10 +
  '    // Match the near material''s construction family at the same floor' + #10 +
  '    // boundaries. This paint covers wall only, never the glazing.' + #10 +
  '    float family=mod(floor(houseSeed+.5),4.);' + #10 +
  '    if(family==1. && vBldSeed.z>12.) {' + #10 +
  '        float strip=bldPanelCoverage(p.y,.5*(abs(dx.y)+abs(dy.y)),-.13,.13);' + #10 +
  '        paint*=mix(vec3(1.),vec3(.75,.80,.85),strip);' + #10 +
  '    } else if(family==2. && vBldSeed.z>8.) {' + #10 +
  '        paint*=1.-.14*bldPanelCoverage(p.y,.5*(abs(dx.y)+abs(dy.y)),-.025,.025);' + #10 +
  '    }' + #10 +
  '    float f=mod(vBldSeed.y,65536.);' + #10 +
  '    vec2 key=vec2(mod(f,251.),floor(f/251.));' + #10 +
  '    vec2 id=floor(p)+key;' + #10 +
  '    float resolved=1.-smoothstep(.14,.43,max(abs(dx.x)+abs(dy.x),abs(dx.y)+abs(dy.y)));' + #10 +
  '    float variation=mix(.5,bldHash(id),resolved);' + #10 +
  '    vec3 room=(office ? vec3(.065,.092,.112) : vec3(.055,.058,.061))*(.45+variation);' + #10 +
  '    vec3 glow=vec3(0.);' + #10 +
  '    if(rz_daylight.z>.001 && glass>0.) {' + #10 +
  '        if(office) {' + #10 +
  '            vec4 source=officeLight(vec2(floor(p.x/3.),floor(p.y))+key,rz_daylight.z);' + #10 +
  '            glow=source.rgb*source.w*.6;' + #10 +
  '        } else if(style==14.) glow=vec3(.56,.51,.43)*rz_daylight.z;' + #10 +
  '        else glow=roomLight(id,room,1.);' + #10 +
  '        glow=glass*mix(vec3(.21,.17,.13)*rz_daylight.z,glow,resolved);' + #10 +
  '    }' + #10 +
  '    bldView=v;' + #10 +
  '    bldNormal=mix(bldNormal,n,fade);' + #10 +
  '    bldAlbedo=mix(bldAlbedo,paint*(.865-.41*glass*(1.-glass)),fade);' + #10 +
  '    bldEnvironment=mix(bldEnvironment,.91*tex.a*bldGlazing(v,n,room,.45),fade);' + #10 +
  '    bldWindowLight=mix(bldWindowLight,glow,fade);' + #10 +
  '    bldCavity=mix(bldCavity,1.-.18*glass,fade);' + #10 +
  '    bldRoughness=mix(bldRoughness,mix(.81,.16,glass),fade);' + #10 +
  '    bldMetallic*=1.-fade;' + #10 +
  '    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),fade);' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldEvaluate(const vec3 toCamera) {' + #10 +
  '    bldEyeDistance2=dot(toCamera,toCamera);' + #10 +
  '    float d=sqrt(bldEyeDistance2);' + #10 +
  '    // Keep a single near-material call site even on inlining-only drivers.' + #10 +
  '    // Roofs, blank walls, tunnels, signs and bridge lamps never use a bay.' + #10 +
  '    bool authored=vBldSeed.y<=-1000000.;' + #10 +
  '    float surface=floor((-vBldSeed.y-1000000.+.25)/65536.);' + #10 +
  '    bool sheet=authored && abs(vBldProjection.z)>.1;' + #10 +
  '    bool panel=authored && surface>=9. && surface<=18.;' + #10 +
  '    int matId=int(clamp(floor(vBldMatId+.5),0.,15.));' + #10 +
  '    bool ordinary=(matId<6 || matId>=12) && vBldSeed.y>=131072.' + #10 +
  '        && mod(floor(vBldSeed.y/262144.),2.)<.5;' + #10 +
  '    bool entry=mod(floor(vBldSeed.y/65536.),2.)>.5;' + #10 +
  '    vec2 p=vBldUV;' + #10 +
  '    vec2 metric=sheet ? vBldProjection.xy/vBldProjection.z : (panel ? vBldMetric : p);' + #10 +
  '    vec2 dx=dFdx(metric),dy=dFdy(metric);' + #10 +
  '    float fade=0.;' + #10 +
  '    if(rz_capture<.5) {' + #10 +
  '        if(sheet)fade=smoothstep(54.,88.,d);' + #10 +
  '        else if(panel)fade=smoothstep(92.,143.,d);' + #10 +
  '        else if(ordinary && p.y>=0. && !(entry && p.y<1. && floor(p.x)==floor(vBldSeed.y/524288.)))' + #10 +
  '            fade=smoothstep(115.,175.,d);' + #10 +
  '    }' + #10 +
  '    if(fade<1.)bldClose(toCamera);' + #10 +
  '    if(fade<=0.)return;' + #10 +
  '    if(authored) {' + #10 +
  '        bldView=normalize(toCamera);' + #10 +
  '        vec3 n=normalize(vBldNormalOS);' + #10 +
  '        if(dot(n,bldView)<0.)n=-n;' + #10 +
  '        bldNormal=n;' + #10 +
  '        if(sheet) {' + #10 +
  '            bldProjected(n,surface,fade,metric,dx,dy);' + #10 +
  '        } else {' + #10 +
  '            float rgb=floor(vBldSeed.x+.25);' + #10 +
  '            vec3 paint=vec3(floor(rgb/65536.),mod(floor(rgb/256.),256.),mod(rgb,256.))/255.;' + #10 +
  '            bldDistantPanel(paint,surface,n,vBldMetric,dx,dy,fade);' + #10 +
  '        }' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    float house=mod(vBldSeed.x,65536.);' + #10 +
  '    int tint=int(mod(floor(vBldSeed.x/65536.),32.));' + #10 +
  '    float spacing=5.+mod(floor(house/4.),4.);' + #10 +
  '    float centre=entry ? floor(vBldSeed.y/524288.) : 2.+mod(floor(house/11.),3.);' + #10 +
  '    float slot=mod(floor(p.x)-centre,spacing);' + #10 +
  '    bool office=vBldSeed.x>=2097152.;' + #10 +
  '    float style=matId==1 || matId==4 ? 11. : 10.;' + #10 +
  '    if(office)style=p.y>=1. ? 12. : 15.;' + #10 +
  '    else if(matId!=1 && p.y>=1.) {' + #10 +
  '        if(vBldSeed.z>=8.4 && slot<.5)style=14.;' + #10 +
  '        if(vBldSeed.z>=14. && (slot==2. || (vBldSeed.z>=21. && spacing>=7. && slot==3.)))style=13.;' + #10 +
  '    }' + #10 +
  '    bldDistantBay(toCamera,p,dx,dy,matId,tint,house,style,office,fade);' + #10 +
  '}' + #10 +
  '' + #10 +
  'void PLUG_fragment_end(inout vec4 color) {' + #10 +
  '    if(bldSceneValid)color.rgb=rzSceneDisplay(bldSceneLinear);' + #10 +
  '    color.rgb=mix(color.rgb,max(color.rgb,bldWindowLight),smoothstep(.02,.3,bldWindowLight.r));' + #10 +
  '    color.rgb=max(color.rgb,bldEntryLight);' + #10 +
  '    if (rz_capture>.5) { color=rzBldRequest; return; }' + #10 +
  '    if (castle_ScreenEmission) {' + #10 +
  '        float lamp=max(bldEntryLight.r,bldWindowLight.r*smoothstep(.02,.3,bldWindowLight.r));' + #10 +
  '        color.a=rzPackLight(lamp/max(color.r,.001));' + #10 +
  '        // Only actual glass reports a receiver. Leave lit rooms, frames' + #10 +
  '        // and walls intact. The screen probe never reads the capture pass.' + #10 +
  '        if(rz_probe>.5 && lamp<.0001 && rzBldRequest.a>.55 && bldEyeDistance2<2304.)' + #10 +
  '            color.a=(bldEyeDistance2<289. ? 238. : 237.)/255.;' + #10 +
  '    }' + #10 +
  '}' + #10 +
  '' + #10 +
  'void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)' + #10 +
  '{' + #10 +
  '    vec3 toCamera = position_eye_to_world_space(vec4(-vertex_eye.xyz,0.0)).xyz;' + #10 +
  '    bldEvaluate(toCamera);' + #10 +
  '#ifndef BLD_NATIVE_LIGHTING' + #10 +
  '    gc_riderPosition = position_eye_to_world_space(vertex_eye).xyz;' + #10 +
  '    gc_riderRelativePosition = vBldShadowPosition + normalize(vBldNormalOS)*0.025;' + #10 +
  '#endif' + #10 +
  '    normal_eye = normalize(direction_world_to_eye_space(bldNormal));' + #10 +
  '}' + #10 +
  '' + #10 +
  '' + #10 +
  'void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal)' + #10 +
  '{' + #10 +
  '#ifndef RZ_LEGACY_BUILDING_CAPTURE' + #10 +
  '    if(rz_capture>.5){fragment_color=rzBldRequest;return;}' + #10 +
  '#endif' + #10 +
  '#ifdef BLD_NATIVE_LIGHTING' + #10 +
  '    fragment_color.rgb *= bldAlbedo;' + #10 +
  '#else' + #10 +
  '    vec3 N = bldNormal, V = bldView, L = normalize(gc_SunDirToward);' + #10 +
  '    vec3 H = normalize(L+V);' + #10 +
  '    float cosine=dot(N,L);' + #10 +
  '    float nl=max(cosine,0.),nv=max(dot(N,V),.001);' + #10 +
  '    // Mean positive cosine over a symmetric interval of unresolved roof' + #10 +
  '    // slopes. A narrow tile ridge can still catch light at the terminator.' + #10 +
  '    if (bldRoofSpread>0.) {' + #10 +
  '        float overlap=max(0.,bldRoofSpread-abs(cosine));' + #10 +
  '        nl+=.25*overlap*overlap/bldRoofSpread;' + #10 +
  '    }' + #10 +
  '    float nh = max(dot(N,H),0.0), vh = max(dot(V,H),0.0);' + #10 +
  '    float alpha = bldRoughness*bldRoughness;' + #10 +
  '    vec3 f0 = mix(vec3(0.04),bldAlbedo,bldMetallic);' + #10 +
  '    vec3 F = specularReflection(f0,vec3(1.0),vh);' + #10 +
  '    vec3 diffuse = bldAlbedo*(1.0-bldMetallic)/3.141592653589793;' + #10 +
  '    vec3 specular = F*visibilityOcclusion(alpha,nl,nv)*microfacetDistribution(alpha,nh);' + #10 +
  '    vec3 sun = ((vec3(1)-F)*diffuse+specular+vec3(bldSpark*.9))*nl*vec3(1.0,0.97,0.92)*8.0;' + #10 +
  '    // The shared world atlas blocks sunlight, not skylight or room emission.' + #10 +
  '    sun *= 1.0-clamp(gc_sampleRiderShadow(),0.0,1.0);' + #10 +
  '    vec3 hemi = mix(vec3(0.31,0.29,0.25),vec3(0.49,0.55,0.63),N.y*0.5+0.5);' + #10 +
  '    vec3 indirect = bldAlbedo*(1.0-bldMetallic)*hemi*bldCavity;' + #10 +
  '    vec3 linearColor = (sun+indirect+bldEnvironment)*2.0;' + #10 +
  '    if(rz_scene.x>.5){' + #10 +
  '        bldSceneLinear=sun*(rzSceneSun()/(vec3(1,.97,.92)*8.0))+' + #10 +
  '            bldAlbedo*(1.-bldMetallic)*rzSceneSky(N)*bldCavity+bldEnvironment;' + #10 +
  '        bldSceneValid=true;' + #10 +
  '    }' + #10 +
  '    fragment_color.rgb = gc_LINEARtoSRGB(linearColor/(linearColor+vec3(1)));' + #10 +
  '#endif' + #10 +
  '    fragment_color.a = 1.0;' + #10 +
  '}' + #10
