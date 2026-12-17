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
  'varying vec2 vBldSnowXZ;' + #10 +
  '// Height shares a flat slot with the two per-face keys. Interpolating' + #10 +
  '// footing and eave independently used to switch trim at exact floor limits.' + #10 +
  'flat varying vec3 vBldSeed;' + #10 +
  'vec4 position_eye_to_world_space(vec4 p);' + #10 +
  'vec3 direction_world_to_eye_space(vec3 d);' + #10 +
  'vec3 direction_eye_to_world_space(vec3 d);' + #10 +
  '' + #10 +
  'vec3 bldAlbedo=vec3(0), bldNormal=vec3(0,1,0), bldView=vec3(0,0,1), bldEnvironment=vec3(0);' + #10 +
  'vec3 bldSceneLinear=vec3(0); bool bldSceneValid=false;' + #10 +
  'float bldRoughness=1.0, bldMetallic=0.0, bldCavity=1.0;' + #10 +
  'vec4 rzBldRequest=vec4(0);' + #10 +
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
  '    return mix(sky,hit,c.a);' + #10 +
  '#endif' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Both atlas openings and real panes use the same dielectric response.' + #10 +
  '// Two air/glass interfaces reflect even at normal incidence. The smooth' + #10 +
  '// lower hemisphere represents unresolved light from ground and neighbours.' + #10 +
  '// Where RTX has a hit its radiance still replaces the sky estimate.' + #10 +
  'vec3 bldGlazing(vec3 viewDir,vec3 n,vec3 interior,float coating) {' + #10 +
  '    vec3 r=reflect(-viewDir,n);' + #10 +
  '    // Use the reflected direction to integrate the sky above the horizon.' + #10 +
  '    // Ground bounce remains darker. A real hit still supplies its own radiance.' + #10 +
  '    float horizon=smoothstep(-.071,.103,r.y);' + #10 +
  '    vec3 lower=mix(u_sky_ground,vec3(.31,.345,.276),.45);' + #10 +
  '    vec3 sky=mix(lower,u_sky_horizon,horizon);' + #10 +
  '    sky=mix(sky,u_sky_zenith,smoothstep(.076,.65,r.y));' + #10 +
  '    float bright=clamp(dot(r,gc_SunDirToward)*.6+.4,0.,1.);' + #10 +
  '    sky*=mix(.85,1.14,bright)*mix(.92,1.08,coating);' + #10 +
  '    vec3 env=bldReflectedGlass(gc_SRGBtoLINEAR(sky));' + #10 +
  '    float grazing=1.-clamp(dot(viewDir,n),0.,1.);' + #10 +
  '    float f=mix(mix(.073,.122,coating),1.,grazing*grazing*grazing*grazing*grazing);' + #10 +
  '    return env*(u_bld_reflect_strength*f)+interior*(1.-f);' + #10 +
  '}' + #10 +
  'vec3 roomLight(vec2 id,vec3 interior,float pane){' + #10 +
  '    float occupant=bldHash(id+vec2(8.31,2.77));' + #10 +
  '    float on=smoothstep(.93-0.56*rz_daylight.z,.98-0.56*rz_daylight.z,occupant);' + #10 +
  '    vec3 lamp=mix(vec3(1.,.59,.24),vec3(1.,.88,.64),bldHash(id+4.7));' + #10 +
  '    return lamp*pane*on*rz_daylight.z*(.64+.32*clamp(dot(interior,vec3(.6,1.4,.4)),0.,1.));' + #10 +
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
  'vec3 bldDeck(vec2 m,vec2 pixel,vec2 seed,float finish,float macro,float fine)' + #10 +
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
  '    float repairs=step(.90,bldHash(floor(p)+seed+3.1))*' + #10 +
  '                  smoothstep(.015,.1,min(d.x,d.y))*smoothstep(.15,.55,macro);' + #10 +
  '    float tone=1.+(macro-.5)*.16+(fine-.5)*.075;' + #10 +
  '    tone+=(panel*.056-.225*joint-.085*repairs)*detail;' + #10 +
  '    vec3 sheet=mix(vec3(.166,.174,.183),vec3(.274,.268,.252),finish);' + #10 +
  '    return sheet*tone;' + #10 +
  '}' + #10 +
  '' + #10 +
  'void bldEvaluate(const vec3 toCamera)' + #10 +
  '{' + #10 +
  '#ifdef RZ_LEGACY_BUILDING_CAPTURE' + #10 +
  '    bool capture = false;' + #10 +
  '#else' + #10 +
  '    bool capture = rz_capture > .5;' + #10 +
  '#endif' + #10 +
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
  '            float identity=mod(floor(vBldUV.x+0.5),65536.0);' + #10 +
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
  '            float paneId=floor(vBldUV.x+.5);' + #10 +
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
  '                    bldHash(vec2(floor(vBldUV.x+0.5),13.7))*233.0,detail,' + #10 +
  '                    max(fwidth(vBldMetric),vec2(.001)),transmission);' + #10 +
  '            }' + #10 +
  '            if(surface<1.5 && abs(N.y)<.65) bldWindowLight=roomLight(vec2(floor(vBldUV.x+.5),13.7),interior,transmission);' + #10 +
  '            bldEnvironment=bldGlazing(bldView,N,interior,bldHash(vec2(paneId,5.3)));' + #10 +
  '            bldAlbedo*=.035;bldMetallic=0.0;' + #10 +
  '        }' + #10 +
  '        return;' + #10 +
  '    }' + #10 +
  '    int matId = int(clamp(floor(vBldMatId+0.5),0.0,15.0));' + #10 +
  '    bool wall = matId < 6 || matId >= 12;' + #10 +
  '    if (capture && !wall) { bldNormal=normalize(vBldNormalOS); return; }' + #10 +
  '    float houseSeed = mod(vBldSeed.x,65536.0);' + #10 +
  '    int photoTint = int(clamp(floor(vBldSeed.x/65536.0),0.0,31.0));' + #10 +
  '    bool house = houseSeed > 0.5;' + #10 +
  '    bool facade = wall && vBldSeed.y >= 131072.0;' + #10 +
  '    bool entrance = facade && mod(floor(vBldSeed.y/65536.0),2.0)>0.5;' + #10 +
  '    bool authored = facade && vBldSeed.y >= 262144.0;' + #10 +
  '    vec2 paneLo = (matId==1 || matId==4) ? vec2(0.3203125,0.2109375) : vec2(0.30859375,0.224609375);' + #10 +
  '    vec2 paneHi = (matId==1 || matId==4) ? vec2(0.6796875,0.787109375) : vec2(0.693359375,0.77734375);' + #10 +
  '    vec2 baseUV = vBldUV;' + #10 +
  '    vec2 du1 = dFdx(baseUV), du2 = dFdy(baseUV);' + #10 +
  '    // Use the entire negative interval. Leaving even the last millimetre' + #10 +
  '    // on the windowed atlas draws white dashes along a sloping foundation.' + #10 +
  '    // UV.v is deliberately collapsed to zero on blind walls. Repeating' + #10 +
  '    // the atlas border across a multi-storey surface creates vertical bars.' + #10 +
  '    bool solidWall=wall && house && !facade && (vBldMetric.x<0. ||' + #10 +
  '        (abs(baseUV.y)<.000001 && abs(du1.y)+abs(du2.y)<.000001));' + #10 +
  '    bool plainDeck=!wall && house && (matId==6 || matId==7 || matId==10 || matId==11)' + #10 +
  '        && vBldNormalOS.y>.9998;' + #10 +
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
  '    float moduleWidth=abs(determinant)<1e-12 ? 3.2 : clamp(length(rawT),.8,8.);' + #10 +
  '    vec2 moduleSize=vec2(moduleWidth,clamp(length(rawB),.8,8.));' + #10 +
  '    vec3 V=normalize(toCamera);' + #10 +
  '    vec2 panePoint=(uv-paneLo)/(paneHi-paneLo);' + #10 +
  '    float surround=0.;' + #10 +
  '    float frameTone=1.;' + #10 +
  '    // Parametric opening atlas: one coherent frame pattern per house, also' + #10 +
  '    // used by the prepared geometry catalogue. No extra texture fetch/draw.' + #10 +
  '    // Replace the OLD painted dividers and their normal map completely;' + #10 +
  '    // overlaying a new pattern would leave two incompatible window systems.' + #10 +
  '    if (facade && !authored) {' + #10 +
  '        float patternId=mod(floor(houseSeed+0.5),8.0);' + #10 +
  '        if (matId==1) patternId=3.0+mod(floor(houseSeed+0.5),4.0);' + #10 +
  '        vec4 pattern=u_bld_window_patterns[int(patternId)];' + #10 +
  '        vec2 paneSize=paneHi-paneLo;' + #10 +
  '        vec2 pa=aa/paneSize;' + #10 +
  '        vec2 paneM=max(moduleSize*paneSize,vec2(.15));' + #10 +
  '        float nearPane=smoothstep(14.,42.,windowPixels)*detail;' + #10 +
  '        // The hole is on the outside wall. Intersect the plane of the sash' + #10 +
  '        // inside that fixed hole for both the reflection pass and the colour pass.' + #10 +
  '        vec2 shift=-vec2(dot(T,V),dot(B,V))*(.118*nearPane/max(.22,abs(dot(V,N))));' + #10 +
  '        panePoint+=shift/paneM;' + #10 +
  '        vec2 p=panePoint;' + #10 +
  '        float innerPane=bldRectangle(p,vec2(0.),vec2(1.),pa);' + #10 +
  '        float opening=bldRectangle(uv,paneLo,paneHi,aa);' + #10 +
  '        vec2 halfBar=vec2(.022)/paneM;' + #10 +
  '        vec2 edge=min(p,1.-p);' + #10 +
  '        vec2 gasket=1.-smoothstep(vec2(.034)/paneM-pa,vec2(.034)/paneM+pa,edge);' + #10 +
  '        float bars=0.0;' + #10 +
  '        if(pattern.x>.5){' + #10 +
  '            float cells=pattern.x+1.0;' + #10 +
  '            float d=abs(fract(p.x*cells+.5)-.5)/cells;' + #10 +
  '            bars=max(bars,1.0-smoothstep(halfBar.x-pa.x,halfBar.x+pa.x,d));' + #10 +
  '        }' + #10 +
  '        if(pattern.y>.5){' + #10 +
  '            float cells=pattern.y+1.0;' + #10 +
  '            float d=abs(fract(p.y*cells+.5)-.5)/cells;' + #10 +
  '            bars=max(bars,1.0-smoothstep(halfBar.y-pa.y,halfBar.y+pa.y,d));' + #10 +
  '        }' + #10 +
  '        if(pattern.z>.01) bars=max(bars,1.0-smoothstep(halfBar.y-pa.y,halfBar.y+pa.y,abs(p.y-pattern.z)));' + #10 +
  '        float lip=max(gasket.x,gasket.y)*nearPane;' + #10 +
  '        glass=opening*innerPane*(1.-max(bars,lip));' + #10 +
  '        // The frame protects the same area from wear in both passes.' + #10 +
  '        surround=bldRectangle(uv,paneLo-vec2(.035,.025),paneHi+vec2(.035,.025),aa);' + #10 +
  '        if(!capture) {' + #10 +
  '            // Remove all the old atlas normal map from the frame, including' + #10 +
  '            // the part outside the opening and the wall return.' + #10 +
  '            color=mix(color,bldFrameColor(houseSeed),surround);' + #10 +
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
  '            frameTone=mix(1.,mix(outer+.16*sill,reveal,opening),nearPane);' + #10 +
  '            color*=1.-.41*sillWidth*contact*nearPane;' + #10 +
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
  '    const float bayScale=4.;' + #10 +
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
  '            if (vBldMetric.x<0.) {' + #10 +
  '                // Project along the wall. A metre never changes length when' + #10 +
  '                // the camera moves, even with a collapsed UV on the skirt.' + #10 +
  '                vec2 m=vec2(dot(vBldSnowXZ,vec2(N.z,-N.x)),vBldMetric.x);' + #10 +
  '                color=bldPlinth(color,m,worldPixel,max(0.,baseUV.y*length(rawB)),seed,age);' + #10 +
  '            } else {' + #10 +
  '                color*=bldWallFinish(metric,metricPixel,seed,macro,buildingHeight);' + #10 +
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
  '            if (entrance && runoffCell.x==0.0 && runoffCell.y==0.0) streak=0.0;' + #10 +
  '            // Per-pane frame paint. Derivative smoothing avoids thin-line shimmer.' + #10 +
  '            float frame = bldRectangle(uv,paneLo-vec2(0.035,0.025),paneHi+vec2(0.035,0.025),aa)*nonGlass;' + #10 +
  '            color=mix(color,bldFrameColor(houseSeed)*frameTone,frame);' + #10 +
  '            float edge = min(min(uv.x-paneLo.x,paneHi.x-uv.x),' + #10 +
  '                             min(uv.y-paneLo.y,paneHi.y-uv.y));' + #10 +
  '            bldCavity *= 1.0-0.28*(1.0-smoothstep(0.0,0.055,edge))*glass;' + #10 +
  '        }' + #10 +
  '        float dirt = clamp((splash*0.22+damp*0.16+underEave*0.13+streak*0.26)*age,0.0,0.40)*nonGlass;' + #10 +
  '        color *= 1.0-dirt;' + #10 +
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
  '            float doorCenter = (paneLo.x+paneHi.x)*0.5*moduleWidth;' + #10 +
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
  '            vec2 panelUV = vec2((doorUV.x+halfWidth)/(2.0*halfWidth),doorUV.y/doorHeight);' + #10 +
  '            vec2 panelAA = doorAA/vec2(2.0*halfWidth,doorHeight);' + #10 +
  '            float leaves = halfWidth>0.80 ? 2.0 : 1.0;' + #10 +
  '            panelUV.x = fract(panelUV.x*leaves);' + #10 +
  '            panelAA.x *= leaves;' + #10 +
  '            float panel = bldRectangle(panelUV,vec2(0.15,0.09),vec2(0.85,0.41),panelAA);' + #10 +
  '            panel += bldRectangle(panelUV,vec2(0.15,0.56),vec2(0.85,0.91),panelAA);' + #10 +
  '            vec3 paint = bldFrameColor(houseSeed)*vec3(0.57,0.60,0.61);' + #10 +
  '            paint *= 0.83+0.17*panel;' + #10 +
  '            float handle = bldRectangle(panelUV,vec2(0.74,0.465),vec2(0.87,0.485),panelAA);' + #10 +
  '            paint = mix(paint,vec3(0.60,0.61,0.58),handle*detail);' + #10 +
  '            color = mix(color,bldFrameColor(houseSeed),door);' + #10 +
  '            color = mix(color,paint,innerDoor);' + #10 +
  '            // Wall-mounted porch light beside the jamb, below the canopy.' + #10 +
  '            vec2 lp=doorUV-vec2(halfWidth+.20,doorHeight-.18);' + #10 +
  '            float housing=bldRectangle(lp,vec2(-.123,-.155),vec2(.123,.155),doorAA);' + #10 +
  '            float diffuser=bldRectangle(lp,vec2(-.092,-.115),vec2(.092,.102),doorAA);' + #10 +
  '            color=mix(color,vec3(.10,.12,.13),housing);' + #10 +
  '            color=mix(color,vec3(.69,.70,.64),diffuser);' + #10 +
  '            bldEntryLight=vec3(1.,.85,.56)*diffuser*rz_daylight.z;' + #10 +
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
  '        if (plainDeck) {' + #10 +
  '            color=bldDeck(baseUV*4.,(abs(du1)+abs(du2))*4.,seed,finish,macro,fine);' + #10 +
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
  '        vec3 room = bldRoom(pane,ray,roomSeed,detail,aa/(paneHi-paneLo),transmission);' + #10 +
  '        bldWindowLight=roomLight(cellId,room,glass*transmission);' + #10 +
  '        bldEnvironment=glass*bldGlazing(V,glassN,room*bldCavity,tilt.x*.5+.5);' + #10 +
  '        bldAlbedo *= 1.0-glass*0.97;' + #10 +
  '        bldRoughness = mix(bldRoughness,0.16,glass);' + #10 +
  '        bldMetallic *= 1.0-glass;' + #10 +
  '    }' + #10 +
  '}' + #10 +
  '' + #10 +
  'void PLUG_fragment_end(inout vec4 color) {' + #10 +
  '    if(bldSceneValid)color.rgb=rzSceneDisplay(bldSceneLinear);' + #10 +
  '    color.rgb=mix(color.rgb,max(color.rgb,bldWindowLight),smoothstep(.02,.3,bldWindowLight.r));' + #10 +
  '    color.rgb=max(color.rgb,bldEntryLight);' + #10 +
  '    if (rz_capture>.5) { color=rzBldRequest; return; }' + #10 +
  '    if (castle_ScreenEmission) {' + #10 +
  '        float lamp=max(bldEntryLight.r,bldWindowLight.r*smoothstep(.02,.3,bldWindowLight.r));' + #10 +
  '        color.a=1.-clamp(lamp/max(color.r,.001),0.,1.);' + #10 +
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
