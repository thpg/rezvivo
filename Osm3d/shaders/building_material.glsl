// Shared surface evaluation for native CGE shadows and the composite sun path.
// All random coordinates are building local; no frame/time or world-position hash.
#define U_BLD_MAT_COUNT 16
uniform sampler2D u_bld_atlas;
uniform sampler2D u_bld_normal_atlas;
uniform sampler2D u_bld_mask_atlas;
uniform sampler2D u_bld_glow_atlas;
uniform int u_bld_grid_cols;
uniform int u_bld_grid_rows;
uniform float u_bld_cell_inset;
uniform vec3 u_bld_fallback_rgb[U_BLD_MAT_COUNT];
uniform float u_bld_metallic[U_BLD_MAT_COUNT];
uniform float u_bld_tint_amount[U_BLD_MAT_COUNT];
uniform vec3 u_bld_photo_tints[32];
uniform vec4 u_bld_window_patterns[8];
#ifndef GC_SUN_DIR_UNIFORM
#define GC_SUN_DIR_UNIFORM
uniform vec3 gc_SunDirToward;
#endif
uniform vec3 u_sky_zenith;
uniform vec3 u_sky_horizon;
uniform vec3 u_sky_ground;
uniform float u_bld_reflect_strength;
uniform float u_bld_window_tilt;
varying float vBldMatId;
varying vec2 vBldUV;
varying vec3 vBldNormalOS;
varying vec3 vBldShadowPosition;
varying vec2 vBldMetric;
varying vec3 vBldProjection;
uniform sampler2D u_bld_facade_sheet;
varying vec2 vBldSnowXZ;
// Height shares a flat slot with the two per-face keys. Interpolating
// footing and eave independently used to switch trim at exact floor limits.
flat varying vec4 vBldSeed;
vec4 position_eye_to_world_space(vec4 p);
vec3 direction_world_to_eye_space(vec3 d);
vec3 direction_eye_to_world_space(vec3 d);

vec3 bldAlbedo=vec3(0), bldNormal=vec3(0,1,0), bldView=vec3(0,0,1), bldEnvironment=vec3(0);
vec3 bldSceneLinear=vec3(0); bool bldSceneValid=false;
float bldRoughness=1.0, bldMetallic=0.0, bldCavity=1.0;
vec4 rzBldRequest=vec4(0);
uniform float rz_probe;
float bldEyeDistance2=0.;

uniform vec4 rz_daylight;
uniform bool castle_ScreenEmission;
vec3 bldWindowLight=vec3(0.), bldEntryLight=vec3(0.);
float bldHash(vec2 p)
{
    vec3 h = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    h += dot(h, h.yzx + 33.33);
    return fract((h.x + h.y) * h.z);
}

// Value and analytic spatial derivative of the same cubic value noise.
// Scalar callers discard the two slope components.
vec3 bldNoiseSlope(vec2 p)
{
    vec2 i=floor(p),f=fract(p);
    vec2 w=f*f*(3.-2.*f),dw=6.*f*(1.-f);
    float a=bldHash(i),b=bldHash(i+vec2(1,0));
    float c=bldHash(i+vec2(0,1)),d=bldHash(i+vec2(1,1));
    float low=mix(a,b,w.x),high=mix(c,d,w.x);
    return vec3(mix(low,high,w.y),dw*vec2(mix(b-a,d-c,w.y),high-low));
}

float bldNoise(vec2 p)
{
    return bldNoiseSlope(p).x;
}

// Smooth threshold and derivative with respect to the input value.
vec2 bldThreshold(float lo,float hi,float value)
{
    float t=clamp((value-lo)/(hi-lo),0.,1.);
    return vec2(t*t*(3.-2.*t),6.*t*(1.-t)/(hi-lo));
}

vec3 bldFrameColor(float seed)
{
    // Matches BuildingFrameColor; near geometry and painted atlas frames agree.
    float kind = mod(floor(seed + 0.5), 5.0);
    if (kind < 0.5) return vec3(0.22, 0.19, 0.16);
    if (kind < 1.5) return vec3(0.34, 0.36, 0.36);
    return vec3(0.76, 0.75, 0.70);
}

float bldAge(vec2 seed)
{
    return mix(0.06,0.80,bldHash(seed+3.1))*
           mix(0.45,1.0,smoothstep(0.18,0.65,bldHash(seed+7.3)));
}

// Contact weathering is shared by atlas facades and photo-authored geometry.
// It follows ground and roof height rather than arbitrary texture rectangles.
vec3 bldWallContact(float footing,float eave,float macro)
{
    return vec3(1.0-smoothstep(0.08,0.7+macro*0.65,footing),
        (1.0-smoothstep(0.12,1.6,footing))*smoothstep(0.33,0.77,macro),
        1.0-smoothstep(0.08,0.46,eave));
}

float bldRectangle(vec2 p, vec2 lo, vec2 hi, vec2 aa)
{
    vec2 a = smoothstep(lo-aa, lo+aa, p) * (1.0-smoothstep(hi-aa, hi+aa, p));
    return a.x*a.y;
}

// A small sill plant. All distances are on a plane inside the room.
// Its silhouette filters out along with the folds, including on oblique views.
float bldPlanter(inout vec3 room,vec2 p,vec2 aa,float seed,float detail) {
    float typeKey=bldHash(vec2(seed,83.5));
    float pixel=max(aa.x,aa.y);
    float fade=(1.-smoothstep(.010,.034,pixel))*detail;
    if(typeKey<.72 || p.y>.43 || fade<.001) return 1.;
    float scale=.72+.48*bldHash(vec2(seed,46.6));
    vec2 q=(p-vec2(.17+.66*bldHash(vec2(seed,7.3)),.008))/scale;
    if(abs(q.x)>.216 || q.y>.362 || q.y<-.028) return 1.;
    float w=clamp(pixel*.6,.001,.02)/scale;
    float pot=1.-smoothstep(-w,w,max(abs(q.x)-.048-.13*q.y,abs(q.y-.046)-.046));
    float rim=1.-smoothstep(-w,w,max(abs(q.x)-.065,abs(q.y-.084)-.011));
    float clay=.69+.31*smoothstep(-.046,.044,q.x);
    vec3 terra=mix(vec3(.16,.063,.026),vec3(.18,.157,.129),step(.88,typeKey));
    vec3 plantColor=terra*(clay+.24*rim);
    vec2 a=q-vec2(0.,.086);
    float crown=0.,tone=0.;
    // Strips of different lengths bent down by the weight of the leaf tip.
    for(int j=0;j<7;j++){
        float f=float(j)-3.;
        float k=fract(typeKey*37.+float(j)*.61803);
        vec2 axis=vec2(f*.053,.22-.012*f*f)*(.76+.31*k);
        vec2 leaf=a;
        leaf.y+=leaf.x*leaf.x*(1.9+1.6*k);
        float h=clamp(dot(leaf,axis)/dot(axis,axis),0.,1.);
        float radius=.002+.022*smoothstep(.04,.51,h)*(1.-smoothstep(.63,1.,h));
        float blade=1.-smoothstep(radius-w,radius+w,length(leaf-axis*h));
        crown=max(crown,blade);
        tone=max(tone,blade*(.27+.94*k)*(.55+.55*h));
    }
    float alpha=max(max(pot,rim),crown)*fade;
    plantColor=mix(plantColor,vec3(.061,.108,.028)*tone,crown);
    room=mix(room,plantColor,alpha);
    return 1.-.84*alpha;
}

vec3 bldRoom(vec2 p,vec3 ray,float roomSeed,float detail,vec2 aa,out float transmission)
{
    transmission=1.;
    float warm = bldHash(vec2(roomSeed, 13.7));
    // A window seen from a distance integrates transmitted daylight over
    // the whole pane. Keep its lighting independent of the last texel hit.
    vec3 wall=mix(vec3(.032,.050,.064),vec3(.078,.059,.044),warm);
    float gather=bldHash(vec2(roomSeed,8.1));
    float cloth=bldHash(vec2(roomSeed,1.1));
    float width=mix(.071,.497,gather*gather);
    float offset=(bldHash(vec2(roomSeed,3.8))-.5)*min(width,.5-width)*1.61;
    vec2 openingWidth=clamp(vec2(width+offset,width-offset),.046,.765);
    float blind=step(.73,cloth);
    float bottom=mix(.12,.79,warm);
    vec3 fabric=mix(vec3(.13,.17,.19),vec3(.24,.215,.165),warm);
    fabric*=.72+.65*cloth;
    float covered=blind*(1.-bottom);
    float coverage=mix(min(.98,.89*(openingWidth.x+openingWidth.y)),1.,covered);
    vec3 average=mix(wall*.69,fabric,coverage);
    // Do not intersect rooms once parallax is subpixel or beyond its distance LOD.
    if (detail<=0.001) return average;
    // Ray/box intersection behind the window. Distance is in window widths;
    // the ceiling, side walls and back wall therefore have real view parallax.
    vec3 origin = vec3(p, 0.0);
    ray.z = -max(0.08, abs(ray.z));
    vec3 safeRay = (step(vec3(0.),ray)*2.-1.)*max(abs(ray),vec3(.00001));
    vec3 nearT = (vec3(0,0,-1.7)-origin)/safeRay;
    vec3 farT  = (vec3(1,1, 0.0)-origin)/safeRay;
    vec3 exitT = max(nearT, farT);
    float t = min(exitT.x, min(exitT.y, exitT.z));
    vec3 hit = origin + ray * max(0.0,t);
    float side = step(exitT.x, min(exitT.y,exitT.z));
    float horizontal = step(exitT.y, min(exitT.x,exitT.z));
    vec3 room = wall * mix(0.52,1.0,1.0-side*0.5-horizontal*0.3);
    room *= mix(0.55,1.0,smoothstep(-1.7,-0.05,hit.z));
    // A few broad shapes survive cycling-camera distance without tiny furniture.
    float furnishing = smoothstep(0.12,0.16,hit.x)*
        (1.0-smoothstep(0.69,0.75,hit.x))*(1.0-smoothstep(0.22,0.30,hit.y));
    room *= 1.0-furnishing*0.40;
    // A roller shade runs just behind the glass. Side curtains and objects
    // on the sill are on separate planes, each with a small depth parallax.
    vec2 slope=ray.xy/(-ray.z);
    vec2 clothUV=p+slope*.145;
    vec2 fold=vec2(clothUV.x,1.-clothUV.x);
    float lift=clothUV.y-.48;
    float gatherCurve=.92+.29*lift*lift;
    vec2 edge=fold-openingWidth*gatherCurve;
    float dx=max(.003,aa.x*.68);
    float dy=max(.003,aa.y*.68);
    float curtain=1.-smoothstep(-dx,dx,min(edge.x,edge.y));
    float hem=p.y+.043*slope.y-bottom;
    float shade=blind*smoothstep(-dy,dy,hem);
    float d=min(fold.x,fold.y);
    float bend=lift*lift*(.37+min(gather,.59));
    float rib=d*(11.+6.*warm)+cloth+bend;
    float roundFold=sin(rib*6.2831853);
    float pleat=mix(1.,1.+.139*roundFold-.058*sin(rib*12.56637+cloth),
                    (1.-smoothstep(.011,.043,aa.x))*detail);
    // Gathered cloth catches less daylight next to the window return.
    float lit=.63+.34*smoothstep(-.015,.15,d)+.083*warm;
    vec3 nearRoom=mix(room,fabric*(pleat*lit),curtain*.86);
    transmission=bldPlanter(nearRoom,p+slope*.078,aa,roomSeed,detail);
    float seam=(1.-smoothstep(.002,.006+dy,abs(hem-.016)))*min(1.,.009/dy);
    float roll=(1.-.13*seam)*(.88+.21*clamp(hem,0.,1.));
    nearRoom=mix(nearRoom,fabric*roll,shade);
    transmission=mix(transmission,1.,shade)*(1.-.23*curtain-.13*shade);
    float reveal=smoothstep(0.,.085,min(min(p.x,1.-p.x),min(p.y,1.-p.y)));
    nearRoom*=.69+.34*reveal;
    transmission=mix(1.,transmission*(.80+.20*reveal),detail);
    // Fade geometry perception, not the mean luminance of the whole window.
    return mix(average,nearRoom,detail);
}

// The single-bounce target has half the width and height of the screen.
// Integrate the narrow reflection lobe at the existing resolution. A slim
// cornice may cover only one sample. The current ray owns coverage, so
// neither an empty pane nor its frame can borrow a neighbouring hit.
vec3 bldReflectedGlass(vec3 sky) {
#if defined(GL_ES) || __VERSION__ < 130
    return rzEnvironment(sky);
#else
    if(rz_available<.5 || rz_capture>.5) return sky;
    float weight=rz_probe>.5 ? 1.-smoothstep(1444.,2304.,bldEyeDistance2) : 1.;
    if(weight<=0.) return sky;
    vec2 uv=(gl_FragCoord.xy-rz_view.xy)/rz_view.zw;
    if(any(lessThan(uv,vec2(0))) || any(greaterThan(uv,vec2(1))))return sky;
    vec2 texel=1./vec2(textureSize(rz_reflection,0));
    vec2 lo=.5*texel,hi=vec2(1.)-lo;
    vec4 c=texture2D(rz_reflection,clamp(uv,lo,hi));
    if(c.a<=.001) return sky;
    vec2 d=texel*.76;
    vec4 n=texture2D(rz_reflection,clamp(uv+d,lo,hi))+
           texture2D(rz_reflection,clamp(uv-d,lo,hi));
    d.y=-d.y;
    n+=texture2D(rz_reflection,clamp(uv+d,lo,hi))+
       texture2D(rz_reflection,clamp(uv-d,lo,hi));
    // The target stores premultiplied hit radiance. Normalise by coverage
    // before applying the glass response, including partial pixels.
    vec3 hit=(n.rgb+c.rgb)/max(n.a+c.a,.001);
    return mix(sky,hit,c.a*weight);
#endif
}

// Both atlas openings and real panes use the same dielectric response.
// Two air/glass interfaces reflect even at normal incidence. The smooth
// lower hemisphere represents unresolved light from ground and neighbours.
// Where RTX has a hit its radiance still replaces the sky estimate.
vec3 bldGlazing(vec3 viewDir,vec3 n,vec3 interior,float coating) {
    vec3 r=reflect(-viewDir,n);
    // Wide, world-locked lobes approximate the sky and the darker,
    // built-up part of the horizon when a ray misses the reflection buffer.
    // They never depend on the window index, wall LOD or camera position.
    float skyline=bldNoise(r.xz*6.25+vec2(.17,4.7));
    float roof=.035+.198*skyline;
    float horizon=smoothstep(roof-.13,roof+.12,r.y);
    vec3 lower=mix(u_sky_ground,vec3(.265,.293,.255),.54);
    lower*=.70+.50*skyline;
    vec3 sky=mix(lower,u_sky_horizon,horizon);
    sky=mix(sky,u_sky_zenith,smoothstep(.12,.79,r.y));
    float vapour=bldNoise(r.xz*4.6+r.y*vec2(2.3,6.7));
    sky+=horizon*smoothstep(.39,.81,vapour)*vec3(.136,.117,.086);
    float bright=clamp(dot(r,gc_SunDirToward)*.6+.4,0.,1.);
    sky*=mix(.85,1.14,bright)*mix(.92,1.08,coating);
    vec3 env=bldReflectedGlass(gc_SRGBtoLINEAR(sky));
    float grazing=1.-clamp(dot(viewDir,n),0.,1.);
    float f=mix(mix(.073,.122,coating),1.,grazing*grazing*grazing*grazing*grazing);
    return env*(u_bld_reflect_strength*f)+interior*(1.-f);
}
// RGB is the display tint. W is the separately filtered power.
vec4 officeLight(vec2 id,float lamps){
    float occupancy=bldHash(id+vec2(8.43,2.77));
    float on=smoothstep(.98-.30*lamps,1.03-.30*lamps,occupancy);
    vec3 lamp=mix(vec3(.925,.93,.896),vec3(.975,.87,.705),bldHash(id+4.7));
    return vec4(lamp,on*lamps);
}
vec4 homeLight(vec2 id,float lamps){
    float occupant=bldHash(id+vec2(8.31,2.77));
    float on=smoothstep(.93-.56*lamps,.98-.56*lamps,occupant);
    vec3 lamp=mix(vec3(1.,.59,.24),vec3(1.,.88,.64),bldHash(id+4.7));
    return vec4(lamp,on*lamps);
}
vec3 roomLight(vec2 id,vec3 interior,float pane){
    vec4 lamp=homeLight(id,rz_daylight.z);
    return lamp.rgb*lamp.w*pane*(.64+.32*clamp(dot(interior,vec3(.6,1.4,.4)),0.,1.));
}
// Only upward-facing opaque surfaces retain snow. Facades and glass keep their finish.
float bldSnowPixel=0.0,bldSpark=0.0;
float bldRoofSpread=0.;
void bldSnow(inout vec3 paint,float up)
{
    float cover=rz_scene.w*smoothstep(.26,.83,up);
    float grain=dot(paint,vec3(.21,.72,.07));
    paint=mix(paint,vec3(.86,.90,.94)*(.94+.08*grain),cover);
    bldRoughness=mix(bldRoughness,.94,cover);
    bldMetallic*=1.-cover;
    bldRoofSpread*=1.-cover;
    if(cover<=.04 || bldSnowPixel>=.45)return;
    vec3 base=normalize(vBldNormalOS);
    vec3 n=snowNormal(base,snowRelief(vBldSnowXZ,bldSnowPixel,0.,false,snowDriftField(vBldSnowXZ)).xy);
    bldNormal=normalize(mix(bldNormal,n,cover));
    vec3 light=normalize(gc_SunDirToward);
    float daylight=(1.-smoothstep(.01,.14,rz_daylight.y))*smoothstep(.055,.19,light.y);
    bldSpark=cover*snowGlint(vBldSnowXZ,bldSnowPixel,n,light,bldView,daylight);
}
// Integrate a stripe over a quadratic B-spline with one-pixel knot spacing.
// Both edges contribute even below one pixel. Their difference preserves
// the projected area as the joint moves between adjacent sample centres.
float bldJoint(float distanceToLine,float halfWidth,float pixel)
{
    vec2 x=(vec2(halfWidth,-halfWidth)-distanceToLine)/pixel;
    vec2 a=min(abs(x),vec2(1.5));
    vec2 tail=1.5-a;
    vec2 area=mix(a*(.75-a*a/3.),.5-tail*tail*tail/6.,step(vec2(.5),a));
    area*=sign(x);
    return area.x-area.y;
}

// Finish for tall rendered masonry. Measurements come from the same
// object-space datum as the paint. A joint keeps its physical thickness
// when it becomes smaller than a pixel, then fades before the far LOD.
float bldWallFinish(vec2 m, vec2 footprint, vec2 seed, float weather, float height)
{
    vec2 span=vec2(3.2+1.6*bldHash(seed+4.0),3.02);
    vec2 s=vec2(m.x+.37*span.x,height-m.y-.39);
    vec2 pix=max(footprint,vec2(.004));
    float detail=1.-smoothstep(.25,1.3,max(pix.x,pix.y));
    vec2 d=abs(fract(s/span+.5)-.5)*span;
    float joint=max(bldJoint(d.x,.016,pix.x),bldJoint(d.y,.022,pix.y));
    float panel=(bldHash(floor(s/span)+seed)-.5)*
        smoothstep(0.,1.,min(d.x/pix.x,d.y/pix.y));
    float runoff=bldNoise(vec2(m.x*1.1,m.y*.13)+seed);
    float cap=1.-smoothstep(0.,3.7,max(.0,height-m.y));
    float wash=(runoff-.5)*(.038+.15*cap)-.085*cap;
    float finish=(weather-.5)*.094+(wash+.061*panel-.225*joint)*detail;
    return 1.+(finish-.031)*smoothstep(12.,21.,height);
}

// Frequency in noise cells per screen pixel. Suppress only the octave
// that is no longer resolved, leaving broad stains and paint intact.
float bldNoiseBand(float cells) {
    return 1.-smoothstep(.20,1.,cells);
}

float bldRenderCoat(vec2 m,vec2 seed,vec2 pix,float age) {
    float px=max(pix.x,pix.y);
    float detail=1.-smoothstep(.067,.27,px);
    if(detail<.001) return 1.;
    float runoff=bldNoise(m*vec2(1.47,.37)+seed)-.5;
    float grit=0.,grain=0.;
    float mid=bldNoiseBand(px*7.9);
    float fine=bldNoiseBand(px*80.);
    if(mid>0.) grit=(bldNoise(m*7.9+seed)-.5)*mid;
    if(fine>0.) grain=(bldNoise(m*mat2(64.,48.,-48.,64.)+seed)-.5)*fine;
    return 1.+detail*(runoff*(.079+.12*age)+grit*.107+grain*.092);
}

// The course count comes from the existing brick atlas. Use its own shade
// as mortar coverage so a second seam can never cut through an atlas brick.
vec3 bldBrick(vec3 coat,vec2 uv,vec2 aa,vec2 seed,float lightness,float age) {
    vec2 grid=uv*vec2(10.,32.);
    grid.x+=.5*mod(floor(grid.y),2.);
    vec2 pix=aa*vec2(10.,32.);
    float detail=1.-smoothstep(.34,1.52,max(pix.x,pix.y));
    float face=smoothstep(.49,.79,lightness);
    float fall=.876-.041*age;
    if(detail<.001) return coat*fall;
    // A pigment batch belongs to the brick face. Its discontinuity
    // must not cross a mortar joint within a single screen pixel.
    vec2 inside=smoothstep(vec2(0.),pix,.5-abs(fract(grid)-.5));
    float batch=(bldHash(floor(grid)+seed)-.5)*inside.x*inside.y;
    float grit=0.,grain=0.;
    float mid=bldNoiseBand(max(aa.x*47.,aa.y*39.));
    float fine=bldNoiseBand(max(aa.x,aa.y)*335.);
    if(mid>0.) grit=(bldNoise(uv*vec2(47.,39.)+seed)-.5)*mid;
    if(fine>0.) grain=(bldNoise(uv*mat2(287.,173.,-173.,287.)+seed)-.5)*fine;
    float value=fall+detail*(face*batch*.137+.168*grit+.151*grain);
    vec3 clay=coat*value;
    // The recessed mineral joint picks up less of the brick pigment.
    vec3 joint=vec3(dot(coat,vec3(.29,.57,.14)))*vec3(.91,.891,.848);
    return mix(clay,joint,(1.-face)*detail*.82);
}

// The below-grade extension has its own UV height (sometimes clamped).
// Give its washed concrete a bonded joint, a top lip and splash at its base.
// Windowless outbuildings. Exact wall span, all dimensions in metres.
// The vertex flag for a doorway requires a support surface on this side.
vec3 bldUtility(vec3 coat,vec2 p,vec2 px,float height,vec2 seed,float code,float age)
{
    float span=floor((code-65536.)/16.)/32.;
    float style=mod(code,4.);
    bool gate=style>=2.;
    bool metal=mod(code,16.)>=8.;
    bool access=mod(code,8.)>=4.;
    float closeUp=1.-smoothstep(.11,.40,max(px.x,px.y));
    float material=bldHash(seed+vec2(2.4,8.2));
    float cap=height-p.y;
    float corner=min(p.x,span-p.x);
    vec3 graphite=mix(vec3(.21,.24,.25),coat*.62,.38);
    float roll=1.-smoothstep(.05,.24,cap);
    float ox=bldNoise(vec2(p.x*2.,p.y*.24)+seed);
    bool siding=style<.5 && metal;
    float runoff=siding ? .19+.68*(1.-smoothstep(.2,2.4,cap)) : 1.;
    coat*=mix(1.,bldRenderCoat(p,seed,px,age),siding ? .49 : 1.);
    coat*=(1.-.13*roll-(.5-ox)*(.04+.13*age)*closeUp*runoff);
    float wet=1.-smoothstep(-.05,.69,p.y+.21*(ox-.5));
    coat*=1.-wet*(.074+.15*age);
    if(siding) {
        // Lap siding on a service wall. Courses run continuously from
        // the eave and meet at upright strips. Fade the narrow laps
        // before the pixel footprint covers several rows.
        float width=span/max(1.,floor(span/3.77+.5));
        float dx=(fract(p.x/width+.5)-.5)*width;
        float strip=bldJoint(dx,.043,px.x);
        float ridge=bldJoint(dx+.036,.013,px.x);
        float groove=bldJoint(dx-.053,.014,px.x);
        float bay=bldHash(seed+floor(p.x/width))-.5;
        float base=1.-smoothstep(.41-px.y,.46+px.y,p.y);
        float reveal=bldJoint(p.y-.468,.032,px.y);
        float y=(fract((cap-.17)/.228+.5)-.5)*.228;
        float band=1.-smoothstep(.051,.158,px.y);
        float shade=bldJoint(y-.012,.012,px.y);
        float edge=bldJoint(y+.009,.008,px.y);
        float lap=(.105*edge-.235*shade+.044*y/.228)*band;
        coat*=.912+(.056*bay-.17*strip+.105*ridge-.245*groove)*
            (1.-smoothstep(.31,1.42,px.x))+lap*(1.-strip);
        coat=mix(coat,graphite*(1.+.11*ox),base*.74);
        coat*=1.-.24*reveal;
    } else if(metal) {
        float rib=abs(fract(p.x/.171)-.5)*.171;
        float crease=bldJoint(rib,.023,px.x);
        float glint=bldJoint(rib-.024,.008,px.x);
        coat*=1.+(.16*glint-.19*crease)*closeUp;
    } else if(material>.53) {
        vec2 brickSize=vec2(.269,.089);
        vec2 cell=p/brickSize;
        cell.x+=.5*mod(floor(cell.y),2.);
        vec2 face=(.5-abs(fract(cell)-.5))*brickSize;
        float sharp=1.-smoothstep(.025,.092,max(px.x,px.y));
        float joint=max(bldJoint(face.x,.005,px.x),bldJoint(face.y,.005,px.y));
        float batch=bldHash(floor(cell)+seed);
        coat*=1.+((batch-.5)*.135-.21*joint)*sharp;
        coat+=vec3(.024)*joint*sharp;
    } else {
        vec2 size=vec2(span/max(1.,floor(span/3.15+.5)),1.54);
        vec2 q=vec2(p.x,cap-.32)/size;
        vec2 edges=abs(fract(q+.5)-.5)*size;
        float crack=max(bldJoint(edges.x,.012,px.x),bldJoint(edges.y,.013,px.y));
        float lip=bldJoint(edges.y-.022,.01,px.y);
        float panel=bldHash(floor(q)+seed)-.5;
        coat*=1.+(.06*panel-.31*crack+.067*lip)*closeUp;
    }
    float drip=bldJoint(cap-.048,.046,px.y);
    float bead=bldJoint(cap-.075,.009,px.y);
    float cornerTrim=bldJoint(corner,.092,px.x);
    coat=mix(coat,coat*.81+.028,cornerTrim);
    coat=mix(coat,graphite*(1.+.42*bead),drip);

    float n=style>2.5 ? max(1.,floor(span/3.38+.5)) : 1.;
    float pitch=span/n;
    float gateWidth=gate ? min(1.47,pitch*.5-.18) : .75;
    float gateHeight=min(height-.20,gate ? 2.45 : 2.13);
    vec2 h=px*.67;
    if(access) {
        vec2 pos=vec2((fract(p.x/pitch)-.5)*pitch,p.y);
        float dx=abs(pos.x);
        vec2 clearance=vec2(gateWidth-dx,gateHeight-p.y);
        vec2 frame=smoothstep(-h,h,clearance);
        vec2 inside=smoothstep(vec2(.072)-h,vec2(.072)+h,clearance);
        float outer=frame.x*frame.y;
        float panel=inside.x*inside.y;
        float recess=1.-smoothstep(.066,.155,min(clearance.x,clearance.y));
        float variation=bldHash(vec2(floor(p.x/pitch),12.)+seed);
        vec3 steel=mix(vec3(.315,.349,.35),coat*.67,.51);
        steel*=.85+variation*.29;
        float seam=bldJoint(dx,.013,px.x);
        float flange=bldJoint(dx-.042,.025,px.x);
        float hinge=bldJoint(dx-(gateWidth-.097),.021,px.x)*
            max(bldJoint(p.y-.38,.086,px.y),bldJoint(p.y-(gateHeight-.42),.086,px.y));
        float bolt=bldRectangle(pos,vec2(.084,.885),vec2(.165,1.082),h);
        float handle=bldRectangle(pos,vec2(.098,1.014),vec2(.27,1.043),h);
        float kicker=bldJoint(p.y-.181,.018,px.y);
        float centre=1.-smoothstep(.05,.16,dx);
        steel*=1.-.31*recess-.14*wet-.23*centre-.16*kicker;
        if(gate) {
            float groove=abs(fract(pos.x/.089)-.5)*.089;
            steel*=1.-.16*bldJoint(groove,.008,px.x)*closeUp;
        }
        steel*=1.-.78*seam+.22*flange+.34*hinge-.48*bolt;
        steel+=vec3(.44,.42,.38)*handle;
        vec3 cavity=mix(graphite*.44,steel,panel);
        coat=mix(coat,cavity,outer);
    }
    // A louvred extractor above a door or high on a blank side.
    if(span>2.5 && (!access || height>gateHeight+.89)) {
        float vents=max(1.,floor(span/(access ? 7.3 : 5.3)+.45));
        float offset=access ? 0. : (.5-material)*min(.86,.24*span/vents);
        vec2 pos=vec2((fract(p.x/span*vents)-.5)*span/vents-offset,cap-.59);
        vec2 support=vec2(.34+.22*material,.168+.093*material)-abs(pos);
        vec2 rim=smoothstep(-h,h,support);
        vec2 pane=smoothstep(vec2(.05)-h,vec2(.05)+h,support);
        float grille=abs(fract((pos.y+.193)/.064)-.5)*.064;
        float slat=bldJoint(grille,.015,px.y);
        vec3 vane=graphite*mix(.68,.30+.88*slat,1.-smoothstep(.025,.09,px.y));
        coat=mix(coat,mix(graphite*1.22,vane,pane.x*pane.y),rim.x*rim.y);
    }
    return coat;
}

vec3 bldPlinth(vec3 c,vec2 m,vec2 pix,float aboveBase,vec2 seed,float age) {
    float px=max(pix.x,pix.y);
    float show=1.-smoothstep(.15,.83,px);
    float wash=bldNoise(m*vec2(.91,.44)+seed);
    vec3 base=mix(c,vec3(.318,.306,.284),.51)*(.839+.13*wash);
    if(show<.001) return base;
    vec2 pitch=vec2(1.15+.53*bldHash(seed+4.1),.519);
    vec2 region=m/pitch;
    region.x+=bldHash(seed+6.6);
    vec2 d=(fract(region+.5)-.5)*pitch;
    vec2 w=max(.005*vec2(1.),.61*pix);
    float edge=max(bldJoint(abs(d.x),.008,pix.x),bldJoint(abs(d.y),.008,pix.y));
    float mineral=.5,flake=.5,grain=0.;
    float coarse=bldNoiseBand(px*4.15),mediumBand=bldNoiseBand(px*17.);
    float fine=bldNoiseBand(px*101.);
    if(coarse>0.)mineral+=(bldNoise(m*4.15+seed*3.)-.5)*coarse;
    if(mediumBand>0.)flake+=(bldNoise(m*17.+seed*2.1)-.5)*mediumBand;
    if(fine>0.)grain=(bldNoise(m*mat2(83.,57.,-57.,83.)+seed)-.5)*fine;
    float piece=(bldHash(seed+floor(region))-.5)*smoothstep(0.,1.,min(abs(d.x)/w.x,abs(d.y)/w.y));
    float splash=1.-smoothstep(.038,.88+wash,aboveBase);
    float top=1.-smoothstep(.008,.088,-m.y);
    float rough=(mineral-.5)*.078+(flake-.5)*.073+grain*.116;
    // Resolve the crust boundary with the larger mineral patches. The
    // finest grain modulates roughness without switching the whole crust.
    float crust=.55*mineral+.45*flake+age*.085;
    float width=min(.10,px*3.);
    float patina=splash*smoothstep(.70-width,.886+width,crust+grain*.43*fine*fine);
    // Wear the exposed side of a joint and light its shallow bevel.
    vec2 rim=abs(d)-.014;
    vec2 bevel=(1.-smoothstep(vec2(0),w+.004,abs(rim)))*min(vec2(1.),.006/w);
    float bevelLight=bevel.x*sign(d.x)*.034+bevel.y*sign(-d.y)*.081;
    vec3 slab=base*(1.-edge*.263+.076*piece+rough-top*.28+bevelLight);
    slab*=mix(vec3(1.),vec3(.79,.81,.70),splash*(.4+age*.68));
    slab=mix(slab,vec3(.49,.459,.386)*(1.+rough),patina*.61);
    return mix(base,slab,show);
}

// Bituminous sheet on a flat deck. Its joints are in metres, with offsets
// between adjacent rolls. Suppress subpixel relief at grazing angles.
vec3 bldDeck(vec2 m,vec2 pixel,vec2 seed,float finish,float macro,float fine,int matId,inout vec3 ns)
{
    vec2 span=vec2(6.7+3.1*finish,1.05+.14*bldHash(seed+4.3));
    vec2 p=m/span;
    p.x+=bldHash(vec2(floor(p.y),seed.x))*2.4;
    vec2 d=abs(fract(p+.5)-.5)*span;
    vec2 w=max(pixel*.60,vec2(.004));
    float detail=1.-smoothstep(.26,1.24,max(pixel.x,pixel.y));
    vec2 pix=max(pixel,vec2(.004));
    float joint=max(bldJoint(d.x,.019,pix.x),bldJoint(d.y,.019,pix.y));
    float panel=(bldHash(floor(p)+seed)-.5)*smoothstep(0.,1.,min(d.x/w.x,d.y/w.y));
    // Coarse water stains remain legible above the building. Filter
    // mineral aggregate and bonding strips by their own metric footprint.
    float px=max(pix.x,pix.y);
    float tone=1.+(macro-.5)*.29+(fine-.5)*.134;
    float aggregate=bldNoiseBand(px*9.);
    float dust=bldNoiseBand(px*54.);
    if(aggregate>0.) {
        vec3 grit=bldNoiseSlope(m*mat2(7.2,5.4,-5.4,7.2)+seed);
        tone+=.155*aggregate*(grit.x-.5);
        ns.xy+=.027*aggregate*grit.yz;
    }
    if(dust>0.)tone+=.242*dust*(bldNoise(m*mat2(43.2,-32.4,32.4,43.2)+seed)-.5);
    if(detail>0.) {
        float film=(bldNoise(m*vec2(1.05,3.83)+seed+6.6)-.5)*bldNoiseBand(px*3.83);
        float wash=smoothstep(.43,.88,macro+.27*film-.17*fine);
        float edge=min(d.x,d.y);
        float tar=1.-smoothstep(.017,.077+pix.y,d.y);
        float overlap=bldJoint(d.y-.049,.009,pix.y);
        float along=fract(p.x);
        float repair=bldHash(floor(p)+seed+3.1);
        vec2 delta=abs(vec2((along-.23-.50*repair)*span.x,(fract(p.y)-.49)*span.y));
        vec2 patchEdge=vec2(.31+.35*finish,.29)-delta;
        float seal=min(patchEdge.x,patchEdge.y)+.018*film;
        float mended=smoothstep(-px,px,seal)*step(.855,repair)*
                     smoothstep(.008,.11,edge)*(1.-smoothstep(.08,.38,px));
        tone+=detail*(.097*panel-.223*joint+.064*overlap+.136*film-.18*wash
                   -.22*mended-.095*tar*(1.+film)*(1.-smoothstep(.08,.34,pix.y)));
        ns.y+=.078*overlap*(1.-smoothstep(.023,.12,pix.y));
    }
    vec3 sheet=mix(vec3(.166,.174,.183),vec3(.274,.268,.252),finish);
    // Flat decks with an explicit light or terracotta finish are not
    // unweathered white polygons. Keep their palette, vary the coating
    // less than the dark bitumen, and preserve the lap and seal profile.
    if(matId==8 || matId==9) {
        sheet=u_bld_fallback_rgb[matId]*mix(.77,.85,finish);
        tone=mix(1.,tone,.81);
    }
    return sheet*tone;
}

// Filter a repeated strip with a continuous pixel kernel. The second
// edge matters even inside a thin bar, and a footprint crossing the
// seam sees the next bay. Once unresolved only its area survives.
float bldPanelCoverage(float pos, float halfPixel, float lo, float hi) {
    float w=.5*max(0.,hi-lo);
    float d=abs(fract(pos-.5*(lo+hi)+.5)-.5);
    float s=clamp(halfPixel*1.89,.0005,.50);
    vec3 e=smoothstep(vec3(-s),vec3(s),vec3(w-d,-w-d,w+d-1.));
    return mix(e.x-e.y+e.z,2.*w,smoothstep(.15,.43,halfPixel));
}

float bldBay(vec2 p,vec2 lo,vec2 hi,vec2 aa) {
    return bldPanelCoverage(p.x,.5*aa.x,lo.x,hi.x) *
           bldPanelCoverage(p.y,.5*aa.y,lo.y,hi.y);
}

// Large authored elevations. One independent quad for a row of arches, a
// full tower face, etc. Direct and reflected views use the same pane mask.
void bldPanel(vec3 paint, float style, vec3 N, bool capture) {
    vec2 p = vBldMetric;
    vec2 aa = clamp(fwidth(p)*.5,vec2(.0005),vec2(4.));
    vec2 f = fract(p);
    vec2 dist = abs(f-.5);
    float footprint = max(aa.x,aa.y);
    float detail = 1.-smoothstep(.055,.27,footprint);
    bldMetallic = 0.;
    bldRoughness = .78;
    if (style==21. || style==22.) {
        if (capture) return;
        // Narrow floodlights on the deck illuminate a span from below.
        // On repeated panels the light is stronger near a mounting joint.
        // Average the band when the fixture spacing becomes subpixel.
        float endWash=mix(.38, smoothstep(.08,.50,dist.x),detail);
        float falloff=(.62+.26*endWash)*(.88-.24*N.y);
        vec3 gel=style==21. ? vec3(1.,.817,.547) : vec3(.816,.926,1.);
        bldAlbedo=gc_SRGBtoLINEAR(paint);
        bldRoughness=.63;
        bldCavity=1.;
        bldEntryLight=paint*gel*falloff*rz_daylight.z;
        return;
    }
    if (style < 7.5 || style>=19.) {
        if (capture) return;
        // Lining follows the deck. Masonry courses on vertical cladding
        // are level even where the open ramp falls away from them.
        float tile = bldPanelCoverage(p.x,aa.x,.006,.994);
        float course = bldPanelCoverage(p.y,aa.y,.016,.984);
        float grout = tile*course;
        bldCavity = .81+.19*grout;
        paint *= .73+.27*grout;
        if (style==19.) {
            bldAlbedo=gc_SRGBtoLINEAR(paint);
        } else {
            // Light in a covered cell is mostly from the fixed luminaires.
            // Cap the direct sun contribution even on shadowless devices.
            float wash=mix(.50,smoothstep(.015,.94,f.y),detail);
            float light=.49+.291*wash+.059*cos(6.2831853*f.x)*detail;
            if (style==20.) light=.55+.095*cos(6.2831853*f.x)*detail;
            vec3 lining=gc_SRGBtoLINEAR(paint);
            bldEnvironment=lining*vec3(.281,.218,.153)*light;
            bldAlbedo=lining*.012;
            bldEntryLight=paint*vec3(.86,.80,.71)*light;
        }
        return;
    }
    bool slot = style==18.;
    bool arcade = style==10. || slot;
    bool shop = style==16.;
    bool base = style==17.;
    bool stone = style==9. || arcade || style==11. || base || shop;
    bool tower = style==11. || style==15.;
    bool homes = style==14.;
    bool ribbon = style==12.;
    bool curtain = style==13.;
    float halfWidth = arcade ? .361 : (tower ? .268 : (stone ? .235 :
                      (homes ? .338 : (ribbon ? .479 : .466))));
    float lo = arcade ? .07 : (stone ? .192 : (homes ? .19 :
               (ribbon ? .275 : .075)));
    float hi = arcade ? .91 : (stone ? .834 : (homes ? .806 :
               (ribbon ? .872 : .95)));
    if (shop) { halfWidth=.408; lo=.093; hi=.765; }
    if (base) { halfWidth=.276; lo=.158; hi=.754; }
    if (slot) { halfWidth=.143; lo=.224; }
    if (arcade) {
        float arc = sqrt(max(0.,1.-pow(min(1.,dist.x/halfWidth),2.)));
        hi = slot ? mix(.70,.606+.115*arc,detail) : mix(.858,.63+.28*arc,detail);
    }
    float winX = bldPanelCoverage(p.x,aa.x,.5-halfWidth,.5+halfWidth);
    float winY = bldPanelCoverage(p.y,aa.y,lo,hi);
    float opening = winX*winY;
    float glass = opening;
    if (!curtain) {
        float mullion = bldPanelCoverage(p.x,aa.x,.488,.512);
        float transom = bldPanelCoverage(p.y,aa.y,.649,.673);
        if (shop) {
            mullion=bldPanelCoverage(p.x*3.,aa.x*3.,.446,.554)*winX;
            transom=bldPanelCoverage(p.y,aa.y,.548,.579);
        }
        // Mullions lie *inside* the opening. Integrate their area once.
        glass = max(0.,winX-.86*mullion)*max(0.,winY-.78*transom);
    }
    if (slot) glass=0.;
    rzBldRequest = vec4(N*.5+.5,glass);
    if (capture) return;
    float trim = bldPanelCoverage(p.x,aa.x,max(0.,.454-halfWidth),min(1.,.546+halfWidth))*
                 bldPanelCoverage(p.y,aa.y,max(0.,lo-.048),min(1.,hi+.046));
    float ledge = bldPanelCoverage(p.y,aa.y,.935,.994);
    float recess = bldPanelCoverage(p.x,aa.x,.191,.809);
    float shade = 1.;
    if (stone || homes) {
        shade += .155*(trim-opening)-.128*ledge;
        if (tower) shade -= .395*recess;
        if (arcade || base || shop) {
            shade -= .205*bldPanelCoverage(p.y*7.,aa.y*7.,.015,.087);
            shade -= .128*bldPanelCoverage(p.y,aa.y,0.,.115);
        }
        if (shop) {
            shade -= .32*bldPanelCoverage(p.y,aa.y,.771,.928)*winX;
            shade += .20*bldPanelCoverage(p.y,aa.y,.907,.942);
        }
        if (base) shade+=.12*bldPanelCoverage(p.y,aa.y,.785,.822)*trim;
    } else {
        shade *= .81+.16*winX-.31*ledge;
        if (tower) shade -= .30*recess;
    }
    // A projecting cornice, recessed reveals and the cast band under a
    // sill stay at the same storey in both triangles, also in reflections.
    float fromCap=max(0.,vBldSeed.w-p.y);
    shade*=.78+.22*smoothstep(-aa.y,.115+aa.y,fromCap);
    float reveal=1.;
    if (stone || homes) {
        float head=bldPanelCoverage(p.y,aa.y,hi-.099,hi);
        float jamb=bldPanelCoverage(p.x,aa.x,.5-halfWidth,.5-halfWidth+.055);
        reveal-=.31*head+.19*jamb;
        float sill=bldPanelCoverage(p.y,aa.y,lo-.058,lo-.009);
        float under=bldPanelCoverage(p.y,aa.y,max(.001,lo-.13),lo-.058);
        shade+=winX*(.177*sill-.215*under);
    }
    float house=floor(vBldSeed.z+.5);
    vec2 key = floor(p)+vec2(mod(house,191.),mod(floor(house/191.),173.));
    if(vBldMatId< -24.5 && abs(vBldProjection.z)>.1)key=floor(vBldUV/vBldProjection.z);
    float variation = mix(.5,bldHash(key),detail);
    vec3 frame=stone ? vec3(.48,.45,.39) : vec3(.29,.335,.37);
    vec3 wallPaint=paint*shade;
    // In the near field the plaster is porous. Let drainage from the
    // corners of each sill interrupt broad changes in the wall coating.
    // Use the facade's coordinates so both triangles share every mark.
    float nearPanel=(1.-smoothstep(.017,.054,footprint))*
        (1.-smoothstep(3249.,9604.,bldEyeDistance2));
    if(nearPanel>.001 && (stone || homes)){
        vec2 shift=vec2(mod(house,29.),mod(house,61.));
        float patchy=bldNoise(p*vec2(.94,.49)+shift)-.5;
        float grain=(bldNoise(p*vec2(14.,21.)+shift)-.5)*(1.-smoothstep(.007,.03,footprint));
        float edgeDist=abs(dist.x-halfWidth+.026*grain);
        float drained=(1.-smoothstep(.006,.065+aa.x,edgeDist))*
                      (1.-smoothstep(.065,.31,lo-f.y))*step(f.y,lo);
        float wear=.106*patchy+.078*grain-.109*drained;
        wallPaint*=1.+nearPanel*wear;
    }
    paint=mix(wallPaint,frame*reveal,opening);
    if (slot) {
        // Deep blind niches are not luminous or reflective windows.
        float bars=bldPanelCoverage(3.*p.x,3.*aa.x,.435,.565);
        paint=mix(paint,vec3(.175,.161,.14)+.087*bars,opening);
    }
    bldCavity = 1.-.24*opening;
    bldRoughness = mix(.79,.165,glass);
    vec3 paneTint = stone || homes ? vec3(.052,.063,.078) : vec3(.061,.108,.141);
    vec3 room=paneTint*(.12+1.23*variation);
    float blind=smoothstep(.67,.94,variation);
    float blindBottom=.27+.54*fract(variation*8.01);
    float slat=smoothstep(blindBottom-aa.y,blindBottom+aa.y,f.y);
    room+=vec3(.184,.143,.091)*blind*slat*detail;
    if (shop) room+=vec3(.043,.029,.018)*variation;
    float transmission=1.;
    if(nearPanel>.001 && glass>.001 && !slot && abs(N.y)<.72){
        // Use the same apartment as individual panes and atlas windows.
        // Cell-local UV and one identity per opening keep two sashes in
        // the same room. All sub-pixel openings keep the integrated path.
        vec2 span=vec2(2.*halfWidth,max(.1,hi-lo));
        vec2 pane=clamp((f-vec2(.5-halfWidth,lo))/span,0.,1.);
        vec3 right=normalize(vec3(N.z,0.,-N.x));
        vec3 ray=vec3(-dot(bldView,right),-bldView.y,-dot(bldView,N));
        vec2 pa=aa/span;
        float facing=max(.075,abs(ray.z));
        vec2 slope=ray.xy/facing;
        float top=1.-smoothstep(.021,.16+pa.y,1.-pane.y);
        float side=1.-smoothstep(.008,.11+pa.x,min(pane.x,1.-pane.x));
        float bottom=1.-smoothstep(.012,.065+pa.y,pane.y);
        float contact=(1.-.33*top)*(1.-.21*side)*(1.-.11*bottom);
        vec3 interior;
        if((stone || homes) && !shop && !arcade){
            ray.xy/=max(vec2(.55),span*vec2(2.8,3.2));
            float windowSeed=bldHash(key+vec2(.127,18.3))*233.;
            interior=bldRoom(pane,ray,windowSeed,nearPanel,pa*2.,transmission);
            interior*=.66+.48*variation;
        }else{
            // A recessed transom, roller shade and deeper ceiling. Close
            // bays of a shop have shelves below the reflected skyline.
            vec2 back=pane+slope*.31;
            float skyward=smoothstep(.63,.91,back.y);
            float narrow=1.-smoothstep(.005,.028,pa.y);
            float strip=sin((pane.y+slope.y*.04)*87.+8.*variation);
            float openShade=blind*smoothstep(blindBottom-pa.y,blindBottom+pa.y,pane.y+slope.y*.04);
            interior=paneTint*(.21+.53*variation+.49*skyward);
            if(shop){
                float backwall=smoothstep(.22,.62,back.y)*(1.-smoothstep(.45,.87,back.y));
                float row=.6+.4*bldNoise(vec2(back.x*9.,floor(back.y*6.))+key);
                interior+=vec3(.137,.091,.058)*row*backwall;
            }
            interior=mix(interior,vec3(.193,.179,.154)*(.92+.079*strip*narrow),openShade);
            transmission=1.-.24*openShade;
        }
        room=mix(room,interior*contact,nearPanel);
        reveal*=mix(1.,.79+.21*contact,nearPanel);
        transmission=mix(1.,transmission*contact,nearPanel);
    }
    float sky=stone || homes ? 1.02 : 1.45;
    bldEnvironment=glass*reveal*sky*bldGlazing(bldView,N,room,.32+.59*variation);
    // A subpixel sample covers wall, sash and glass side by side.
    // Avoid applying the silhouette to the same edge twice.
    bldAlbedo=gc_SRGBtoLINEAR(min(vec3(1.),paint))*(1.-glass*.975);
    if(!slot) {
        vec3 wallColor=gc_SRGBtoLINEAR(clamp(wallPaint,vec3(0.),vec3(1.)));
        vec3 sashColor=gc_SRGBtoLINEAR(frame*reveal);
        vec3 integrated=wallColor*(1.-opening)+sashColor*(opening-.975*glass);
        bldAlbedo=mix(bldAlbedo,integrated,.37*smoothstep(.024,.131,footprint));
    }
    if (rz_daylight.z>.001) {
        vec4 lamp = (homes || style==9.) ? homeLight(key,rz_daylight.z) : officeLight(key,rz_daylight.z);
        vec3 lit = mix(vec3(.21,.17,.13)*rz_daylight.z,lamp.rgb*lamp.w,detail);
        bldWindowLight = lit*glass*(.82*transmission);
    }
}

void bldClose(const vec3 toCamera)
{
#ifdef RZ_LEGACY_BUILDING_CAPTURE
    bool capture = false;
#else
    bool capture = rz_capture > .5;
#endif
    bldEyeDistance2=dot(toCamera,toCamera);
    // Keep the correct opaque depth outside the glass range without
    // evaluating rooms, mullions and window masks in the capture pass.
    if(capture && rz_probe>.5 && bldEyeDistance2>=2304.) {
        bldNormal=normalize(vBldNormalOS);
        return;
    }
    if(rz_scene.w>0. && !capture)bldSnowPixel=max(length(dFdx(vBldSnowXZ)),length(dFdy(vBldSnowXZ)));
    if (vBldSeed.y <= -1000000.0) {
        // Authored components share this material and all its shadow/reflection
        // hooks. No atlas lookups and no procedural windows painted over them.
        float rgb=floor(vBldSeed.x+0.25);
        vec3 paint=vec3(floor(rgb/65536.0),mod(floor(rgb/256.0),256.0),mod(rgb,256.0))/255.0;
        float surfaceBits=floor(-vBldSeed.y-1000000.0+0.25);
        float surface=floor(surfaceBits/65536.0);
        bldRoughness=max(0.05,mod(surfaceBits,256.0)/255.0);
        bldMetallic=mod(floor(surfaceBits/256.0),256.0)/255.0;
        bldView=normalize(toCamera);
        vec3 N=normalize(vBldNormalOS);
        if (dot(N,bldView)<0.0) N=-N;
        bldNormal=N;bldCavity=1.0;bldEnvironment=vec3(0);
        if (surface==7. || (surface>=9. && surface<=22.)) {
            bldPanel(paint,surface,N,capture);
            return;
        }
        if (surface==8. && !capture) bldEntryLight=paint;
        if (capture) {
            if ((surface>0.5 && surface<1.5) || (surface>3.5 && surface<4.5))
                rzBldRequest=vec4(N*.5+.5,1.0);
            return; // opaque geometry still writes its exact depth
        }
        if(surface>4.5 && surface<5.5) bldEntryLight=vec3(1.,.85,.56)*rz_daylight.z;
        if (surface<0.5) {
            // This is an integer identity carried in an otherwise continuous
            // UV varying. Perspective interpolation can perturb a constant by
            // a few ulps; feeding those into the hash makes panes/walls sparkle.
            float identity=mod(floor(vBldSeed.w+0.5),65536.0);
            vec2 seed=vec2(mod(identity,251.0),floor(identity/251.0));
            float weather=bldNoise(vBldMetric*.21+seed);
            float age=bldAge(seed);
            float wall=1.0-smoothstep(.25,.65,abs(N.y));
            // Smooth metal/glass frames retain their finish. Rough painted
            // walls receive the same base/eave ageing as generated facades.
            float coating=wall*smoothstep(.45,.75,bldRoughness)*(1.0-bldMetallic);
            vec3 contact=bldWallContact(max(0.0,vBldMetric.y),
                max(0.0,vBldSeed.z-vBldMetric.y),weather);
            float dirt=dot(contact,vec3(.22,.16,.13))*age*coating;
            paint*=1.0+(weather-.5)*.16*age*coating-dirt;
            if(bldRoughness>.70 && bldMetallic<.25) {
                if(vBldSeed.z>12.)
                    paint*=mix(1.,bldWallFinish(vBldMetric,fwidth(vBldMetric),seed,weather,vBldSeed.z),coating);
                paint*=mix(1.,bldRenderCoat(vBldMetric,seed,fwidth(vBldMetric),age)*.963,coating);
            }
            paint=mix(paint,paint*vec3(.92,.94,.85),contact.y*age*.26*coating);
            bldRoughness=min(1.0,bldRoughness+dirt*.5);
            bldCavity=1.0-(contact.z*.12+contact.x*.07)*coating;
        }
        if (surface>1.5 && surface<2.5) {
            // Horizontal timber siding for authored walls, with the same PBR,
            // shadow and reflection path as the other architectural surfaces.
            float row=vBldMetric.y/0.16;
            float aa=max(fwidth(row),0.002);
            float seam=1.0-smoothstep(0.015,0.045+aa,min(fract(row),1.0-fract(row)));
            seam*=1.0-smoothstep(0.35,1.0,aa);
            float grain=bldNoise(vBldMetric*vec2(.8,22.0));
            paint*=0.94+0.10*grain-0.24*seam;
            bldCavity=1.0-0.16*seam;
        }
        if (surface>2.5 && surface<3.5) {
            // Photo-authored openings retain brickwork on the remaining wall.
            // Metric running bond; derivatives remove subpixel mortar shimmer.
            vec2 cell=vBldMetric/vec2(.26,.075);
            cell.x+=mod(floor(cell.y),2.0)*.5;
            vec2 edge=min(fract(cell),1.0-fract(cell));
            vec2 aa=max(fwidth(cell),vec2(.001));
            vec2 brick=smoothstep(vec2(.017,.047)-aa,vec2(.017,.047)+aa,edge);
            float detail=1.0-smoothstep(.2,.8,max(aa.x,aa.y));
            float mortar=(1.0-brick.x*brick.y)*detail;
            float variation=(bldHash(floor(cell))-.5)*.18*detail;
            paint=mix(paint*(1.0+variation),paint*.62+vec3(.13),mortar*.72);
            bldCavity=1.0-.20*mortar;
        }
        if(surface>5.5 && surface<6.5 && abs(N.y)<.45){
            // Weathered metal flashing and shadowed louvres on a flue.
            // Y is measured from the eave rather than the terrain.
            float y=vBldMetric.y-vBldSeed.z;
            vec2 px=max(fwidth(vBldMetric),vec2(.002));
            float closeUp=1.-smoothstep(.045,.17,max(px.x,px.y));
            float flash=1.-smoothstep(.10,.18+px.y,y);
            float grille=smoothstep(.22,.27+px.y,y)*smoothstep(.55,.74,bldRoughness);
            float gaps=abs(fract(y/.067+.5)-.5)*.067;
            float slat=1.-smoothstep(.008-px.y*.6,.008+px.y*.6,gaps);
            float seam=abs(fract(vBldMetric.x*1.35+.5)-.5);
            float fold=1.-smoothstep(.012,.012+px.x*1.5,seam);
            paint*=1.-.39*flash-(.13+(slat-.24)*.29*closeUp)*grille-.19*fold*closeUp;
            bldCavity-=flash*.20;
        }
        if(rz_scene.w>0. && (surface<.5 || (surface>1.5 && surface<3.5) || (surface>5.5 && surface<6.5)))
            bldSnow(paint,normalize(vBldNormalOS).y);
        bldAlbedo=gc_SRGBtoLINEAR(paint);
        if ((surface>0.5 && surface<1.5) || (surface>3.5 && surface<4.5)) {
            float paneId=floor(vBldSeed.w+.5);
            rzBldRequest=vec4(N*.5+.5,1.0);
            // Opaque recessed pane: no alpha sorting, no sky leaking through
            // the shell. Reflection uses the same RTX request as atlas glass.
            vec3 interior=gc_SRGBtoLINEAR(paint)*.20;
            float transmission=1.;
            if(surface<1.5 && abs(N.y)<.65 && vBldUV.y>.001){
                // Authored panes used to bypass the common window material.
                // Their existing attribute now holds pane-local UV/aspect,
                // so the same flat window treatment follows real openings.
                vec3 T=normalize(vec3(N.z,0,-N.x));
                vec3 ray=vec3(-dot(bldView,T)/vBldUV.y,-bldView.y,-dot(bldView,N));
                float detail=1.0-smoothstep(25.0,60.0,length(toCamera));
                interior=bldRoom(clamp(vBldMetric,vec2(0),vec2(1)),ray,
                    bldHash(vec2(paneId,13.7))*233.0,detail,
                    max(fwidth(vBldMetric),vec2(.001)),transmission);
            }
            if(surface<1.5 && abs(N.y)<.65) bldWindowLight=roomLight(vec2(paneId,13.7),interior,transmission);
            bldEnvironment=bldGlazing(bldView,N,interior,bldHash(vec2(paneId,5.3)));
            bldAlbedo*=.035;bldMetallic=0.0;
        }
        return;
    }
    int matId = int(clamp(floor(vBldMatId+0.5),0.0,15.0));
    bool wall = matId < 6 || matId >= 12;
    if (capture && !wall) { bldNormal=normalize(vBldNormalOS); return; }
    float houseSeed = mod(vBldSeed.x,65536.0);
    int photoTint = int(mod(floor(vBldSeed.x/65536.0),32.0));
    bool house = houseSeed > 0.5;
    bool facade = wall && vBldSeed.y >= 131072.0;
    bool entrance = facade && mod(floor(vBldSeed.y/65536.0),2.0)>0.5;
    bool authored = facade && mod(floor(vBldSeed.y/262144.0),2.0)>.5;
    float doorBay = floor(vBldSeed.y/524288.0);
    vec2 paneLo = (matId==1 || matId==4) ? vec2(0.3203125,0.2109375) : vec2(0.30859375,0.224609375);
    vec2 paneHi = (matId==1 || matId==4) ? vec2(0.6796875,0.787109375) : vec2(0.693359375,0.77734375);
    bool service=wall && vBldSeed.y>=65536. && !facade;
    vec2 baseUV = vec2(vBldUV.x,service ? 0. : vBldUV.y);
    // Keep facade sections anchored to complete bays. The layout is also
    // consumed by automatic 3-D balcony trim in Osm3dBuildingFacade.
    float spacing=5.+mod(floor(houseSeed/4.),4.);
    float centre=entrance ? doorBay : 2.+mod(floor(houseSeed/11.),3.);
    float slot=mod(floor(baseUV.x)-centre,spacing);
    bool office=facade && !authored && vBldSeed.x>=2097152.;
    bool autoFacade=facade && !authored && (office || matId!=1);
    // The mask belongs to the emitted slabs. An omitted or cropped balcony
    // must keep its regular window, including on an otherwise identical bay.
    bool balconyExit=false;
    if (vBldSeed.w>.5 && baseUV.y>=1. && baseUV.y<24.)
        balconyExit=mod(floor(vBldSeed.w*exp2(1.-floor(baseUV.y))),2.)>.5;
    bool stair=autoFacade && !office && vBldSeed.z>=8.4 && slot<.5;
    bool upperBay=baseUV.y>=1.;
    bool glazed=autoFacade && !office && vBldSeed.z>=14. && upperBay &&
        (slot==2. || (vBldSeed.z>=21. && spacing>=7. && slot==3.));
    bool lobby=office && entrance && !upperBay && floor(baseUV.x)==doorBay;
    if(lobby) { paneLo=vec2(.197,.12);paneHi=vec2(.803,.810); }
    else if(office && !upperBay) { paneLo=vec2(.112,.113);paneHi=vec2(.888,.835); }
    else if(office) { paneLo=vec2(.137,.212);paneHi=vec2(.863,.822); }
    else if(balconyExit) { paneLo=vec2(.246,.066);paneHi=vec2(.754,.798); }
    else if(glazed) { paneLo=vec2(.124,.205);paneHi=vec2(.876,.830); }
    else if(stair && upperBay) { paneLo=vec2(.238,.151);paneHi=vec2(.762,.843); }
    vec2 du1 = dFdx(baseUV), du2 = dFdy(baseUV);
    // Use the entire negative interval. Leaving even the last millimetre
    // on the windowed atlas draws white dashes along a sloping foundation.
    // UV.v is deliberately collapsed to zero on blind walls. Repeating
    // the atlas border across a multi-storey surface creates vertical bars.
    bool skirt=vBldSeed.y== -1. || vBldMetric.x<0.;
    bool solidWall=wall && house && !facade && (skirt ||
        (abs(baseUV.y)<.000001 && abs(du1.y)+abs(du2.y)<.000001));
    bool plainDeck=!wall && house && vBldNormalOS.y>.9998;
    vec2 aa = max(abs(du1)+abs(du2),vec2(0.001));
    float windowPixels = 1.0/max(max(aa.x,aa.y),0.0001);
    float detail = smoothstep(6.0,26.0,windowPixels)*
                   (1.0-smoothstep(100.0,155.0,length(toCamera)));
    vec2 grid = vec2(float(u_bld_grid_cols),float(u_bld_grid_rows));
    vec2 cell = vec2(float(matId-matId/u_bld_grid_cols*u_bld_grid_cols),
                     float(matId/u_bld_grid_cols));
    vec2 uv = fract(baseUV);
    float inner = 1.0-2.0*u_bld_cell_inset;
    vec2 atlasUV = (cell+u_bld_cell_inset+uv*inner)/grid;
    vec2 dx = du1*inner/grid, dy = du2*inner/grid;
    vec3 color=vec3(0), ns=vec3(0,0,1);
    if (!capture && !plainDeck && !solidWall) {
        // Filter colour and relief in texels using the unwrapped UV gradients.
        // Leave close views and opening masks at their original resolution.
        vec2 tileSize=vec2(textureSize(u_bld_normal_atlas,0))/grid;
        vec2 texels=aa*inner*tileSize;
        float band=smoothstep(.70,2.1,max(texels.x,texels.y));

        // Spend only the margin to this cell's outer edge, including its
        // replicated border. Never widen into a different atlas material.
        vec2 margin=(min(uv,1.-uv)*inner+u_bld_cell_inset)/(aa*inner);
        float limit=max(1.,min(margin.x,margin.y));
        float paint=wall && (!facade || authored) ? 1. :
                    (wall && matId!=4 ? 1.38 : 1.62);
        float diffuseFilter=min(limit,mix(1.,paint,band));
        float reliefFilter=min(limit,mix(1.,1.72,band));
        color=textureGrad(u_bld_atlas,atlasUV,dx*diffuseFilter,dy*diffuseFilter).rgb;
        vec2 ndx=dx*reliefFilter,ndy=dy*reliefFilter;
        ns=textureGrad(u_bld_normal_atlas,atlasUV,ndx,ndy).rgb*2.-1.;
        bldRoughness=clamp(textureGrad(u_bld_mask_atlas,atlasUV,ndx,ndy).r,.08,1.);

        // A shorter averaged normal records unresolved slopes in a roof
        // pixel. Save their spread before normalization discards it.
        if (!wall) bldRoofSpread=.42*band*sqrt(max(0.,1.-dot(ns,ns)));
    }
    float lightness=dot(color,vec3(.299,.587,.114));
    // Generated windows use the pattern atlas below. Do not sample the old
    // glass mask only to overwrite it; roofs have no glass in either path.
    float glass = 0.0;
    if (wall && !solidWall && (!facade || authored)) glass=textureGrad(u_bld_glow_atlas,atlasUV,dx,dy).r;
    if (!capture) {
        if (solidWall) {
            color=matId>=12 ? vec3(.71) : u_bld_fallback_rgb[matId]*.68;
            bldRoughness=.86;
        } else if (plainDeck) bldRoughness=.88;
    }
    bldMetallic = clamp(u_bld_metallic[matId],0.0,1.0);
    bldCavity = 1.0;
    bldEnvironment = vec3(0);

    vec3 dp1 = -dFdx(toCamera), dp2 = -dFdy(toCamera);
    vec3 N = normalize(vBldNormalOS);
    float determinant = du1.x*du2.y-du1.y*du2.x;
    float invDet = (determinant < 0.0 ? -1.0 : 1.0)/max(abs(determinant),1e-12);
    vec3 rawT = (dp1*du2.y-dp2*du1.y)*invDet;
    vec3 rawB = (dp2*du1.x-dp1*du2.x)*invDet;
    vec3 fallbackT = cross(abs(N.y)<0.9 ? vec3(0,1,0) : vec3(0,0,1),N);
    vec3 projectedT = rawT-N*dot(N,rawT);
    vec3 T = normalize(dot(projectedT,projectedT)>1e-12 ? projectedT : fallbackT);
    vec3 B = normalize(cross(N,T));
    if (dot(B,rawB)<0.0) B=-B;
    float moduleWidth=service ? 1. :
        (abs(determinant)<1e-12 ? 3.2 : clamp(length(rawT),.8,8.));
    vec2 moduleSize=vec2(moduleWidth,clamp(length(rawB),.8,8.));
    vec3 V=normalize(toCamera);
    vec2 panePoint=(uv-paneLo)/(paneHi-paneLo);
    float surround=0.;
    float frameTone=1.;
    float revealShadow=0.;
    // Parametric opening atlas: one coherent frame pattern per house, also
    // used by the prepared geometry catalogue. No extra texture fetch/draw.
    // Replace the OLD painted dividers and their normal map completely;
    // overlaying a new pattern would leave two incompatible window systems.
    if (facade && (!authored || balconyExit)) {
        float patternId=mod(floor(houseSeed+0.5),8.0);
        if (matId==1) patternId=3.0+mod(floor(houseSeed+0.5),4.0);
        vec4 pattern=u_bld_window_patterns[int(patternId)];
        if(office)pattern=vec4(upperBay ? 1. : 2.,0.,upperBay ? .72 : .75,0.);
        else if(balconyExit)pattern=vec4(1.,0.,.76,0.);
        else if(glazed)pattern=vec4(3.,0.,.77,0.);
        else if(stair && upperBay)pattern=vec4(1.,1.,0.,0.);
        vec2 paneSize=paneHi-paneLo;
        vec2 pa=aa/paneSize;
        vec2 paneM=max(moduleSize*paneSize,vec2(.15));
        float nearPane=smoothstep(14.,42.,windowPixels)*detail;
        // The hole is on the outside wall. Intersect the plane of the sash
        // inside that fixed hole for both the reflection pass and the colour pass.
        float revealDepth=glazed ? .084 : (stair ? .192 : .145);
        vec2 shift=-vec2(dot(T,V),dot(B,V))*(revealDepth*nearPane/max(.22,abs(dot(V,N))));
        panePoint+=shift/paneM;
        vec2 p=panePoint;
        float innerPane=bldRectangle(p,vec2(0.),vec2(1.),pa);
        float opening=bldBay(uv,paneLo,paneHi,aa);
        vec2 halfBar=vec2(.022)/paneM;
        vec2 edge=min(p,1.-p);
        vec2 gasket=1.-smoothstep(vec2(.034)/paneM-pa,vec2(.034)/paneM+pa,edge);
        float bars=0.0;
        if(pattern.x>.5){
            float cells=pattern.x+1.0;
            float d=abs(fract(p.x*cells+.5)-.5)/cells;
            bars=max(bars,bldJoint(d,halfBar.x,pa.x));
        }
        if(pattern.y>.5){
            float cells=pattern.y+1.0;
            float d=abs(fract(p.y*cells+.5)-.5)/cells;
            bars=max(bars,bldJoint(d,halfBar.y,pa.y));
        }
        if(pattern.z>.01)bars=max(bars,bldJoint(abs(p.y-pattern.z),halfBar.y,pa.y));
        float lip=max(gasket.x,gasket.y)*nearPane;
        // The hole and the sash coincide for distant windows. Multiplying
        // their coverages at that distance erases the penumbra twice.
        glass=opening*mix(1.,innerPane,nearPane)*(1.-max(bars,lip));
        // The frame protects the same area from wear in both passes.
        surround=bldBay(uv,paneLo-vec2(.035,.025),paneHi+vec2(.035,.025),aa);
        if(!capture) {
            // Remove all the old atlas normal map from the frame, including
            // the part outside the opening and the wall return.
            // The painted atlas and the sash may have different apparent
            // widths in the last few mip levels. Soften their contrast before
            // the building resolves to a few pixels per storey.
            float distant=1.-smoothstep(4.,17.,windowPixels);
            vec3 trim=mix(office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed),vec3(.562,.566,.552),distant*.48);
            color=mix(color,trim,surround);
            ns=mix(ns,vec3(0,0,1),surround);
            bldRoughness=mix(bldRoughness,.64,surround);
            float top=smoothstep(1.-pa.y,1.+pa.y,p.y);
            float low=1.-smoothstep(-pa.y,pa.y,p.y);
            float reveal=mix(.59-.24*top+.39*low,.84-.36*lip,innerPane);
            vec2 rim=min(uv-paneLo,paneHi-uv)*moduleSize;
            vec2 pix=aa*moduleSize;
            float recess=1.-smoothstep(-.037,.006+max(pix.x,pix.y),-min(rim.x,rim.y));
            float under=1.-smoothstep(-.05,.001,min(rim.x,rim.y));
            float outer=mix(.89,.70,recess*under);
            // Horizontal flashing and the narrow contact below it.
            vec2 margin=vec2(.035,.025)*moduleSize;
            float sillWidth=1.-smoothstep(margin.x+.018-pix.x,margin.x+.018+pix.x,-rim.x);
            float down=(paneLo.y-uv.y)*moduleSize.y;
            float sill=smoothstep(margin.y-.045-pix.y,margin.y-.045+pix.y,down);
            float seam=down-margin.y;
            float contact=smoothstep(-pix.y,pix.y,seam)*(1.-smoothstep(.007,.088+pix.y,seam));
            // Intersect a sun ray from the recessed sash with the exterior
            // opening. Backlit walls get ambient occlusion only. The projected
            // sill below the opening is independent of the view parallax.
            vec3 sun=gc_SunDirToward;
            float facing=dot(N,sun)*sign(dot(N,V));
            float sunlit=smoothstep(.058,.37,facing)*smoothstep(.032,.21,sun.y)*
                         (1.-smoothstep(.012,.19,rz_daylight.y))*nearPane;
            vec2 slope=vec2(dot(T,sun),dot(B,sun))/max(.24,facing);
            vec2 outside=p+slope*(revealDepth/paneM);
            float through=bldRectangle(outside,vec2(0.),vec2(1.),pa+vec2(.023)/paneM);
            revealShadow=sunlit*(1.-through);
            float side=sign(p.x-.5)*slope.x;
            float returnTone=clamp(.24*side,-.23,.23)*sunlit*(1.-innerPane)*(1.-top-low);
            reveal-=returnTone;
            frameTone=mix(1.,mix(outer+.16*sill,reveal,opening),nearPane);
            frameTone*=1.-.32*revealShadow*opening*innerPane;
            float flight=clamp(seam/max(.14,slope.y),0.,.078);
            float endDist=abs((uv.x-.5*(paneLo.x+paneHi.x))*moduleSize.x+flight*slope.x);
            float width=.5*paneM.x+margin.x+.019;
            float castMask=(1.-smoothstep(width-.018-pix.x,width+.018+pix.x,endDist))*
                smoothstep(-pix.y,pix.y,seam)*(1.-smoothstep(-.012-pix.y,.023+pix.y,seam-.078*slope.y));
            color*=1.-max(.41*sillWidth*contact*nearPane,.36*castMask*sunlit);
            bldCavity*=1.-(.19*sillWidth*contact+.11*opening*(1.-innerPane))*nearPane;
        }
    }
    bldView = V;
    if (dot(N,V)<0.0) { N=-N; B=-B; }

    vec2 seed = vec2(mod(houseSeed,251.0),floor(houseSeed/251.0));
    float age = house ? bldAge(seed) : 0.0;
    vec2 metric = wall ? vec2(baseUV.x*moduleWidth,vBldMetric.x) : vBldMetric;
    // moduleWidth already contains derivatives. Treat the physical grid
    // spacing as constant on a face when estimating a pixel footprint.
    vec2 metricPixel=vec2(aa.x*moduleWidth,fwidth(vBldMetric.x));
    float facadeIdentity = mod(vBldSeed.y,65536.0);
    vec2 faceSeed = vec2(mod(facadeIdentity,251.0),floor(facadeIdentity/251.0));
    // Give each bay the same continuous weather field. Reconstructing its
    // horizontal coordinate from a screen-space width made wear patterns
    // drift at oblique angles. Convert just the slope back to metres below.
    // Service wall U is already a distance in metres. Treating every
    // metre as an entire window bay stretched the dirt into stripes.
    float bayScale=service ? 1. : 4.;
    vec2 weather=wall ? vec2(baseUV.x*bayScale,vBldMetric.x) : metric;
    vec2 weatherUV = weather*0.21 + seed + faceSeed*0.11;
    vec3 wash=bldNoiseSlope(weatherUV);
    vec3 speck=bldNoiseSlope(weatherUV*3.2+6.7);
    float macro=wash.x,fine=speck.x;
    vec2 washSlope=wash.yz*.21,speckSlope=speck.yz*(.21*3.2);
    if (wall) {
        // Skirts in existing caches have clamped/constant UVs. Bring the new
        // weather layer to the same value at the physical wall/skirt boundary,
        // without changing their atlas UVs or introducing a horizontal seam.
        vec2 fade=bldThreshold(0.,.70,vBldMetric.x);
        washSlope=washSlope*fade.x+vec2(0.,(macro-.5)*fade.y);
        speckSlope=speckSlope*fade.x+vec2(0.,(fine-.5)*fade.y);
        macro=mix(.5,macro,fade.x);
        fine=mix(.5,fine,fade.x);
    }
    float nonGlass = 1.0-glass;
    if (!capture) {
    color *= mix(vec3(1),u_bld_fallback_rgb[matId],u_bld_tint_amount[matId]);
    if (wall && photoTint>0) {
        // Colour and material are independent. Preserve the material's relief
        // and tonal variation; leave glass and the window frames unchanged.
        vec2 inside = smoothstep(paneLo-0.035-aa,paneLo-0.035+aa,uv)*
                      (1.0-smoothstep(paneHi+0.035-aa,paneHi+0.035+aa,uv));
        float paint=solidWall ? 1. : nonGlass*(1.-inside.x*inside.y);
        float tone = clamp(dot(color,vec3(0.2126,0.7152,0.0722))/0.72,0.35,1.3);
        color = mix(color,u_bld_photo_tints[photoTint]*tone,paint);
    }
    if (house) {
        // Paint batches differ subtly between houses. Never dirty every wall equally.
        vec3 tint = mix(vec3(0.91,0.94,0.98),vec3(1.02,0.99,0.94),bldHash(seed+1.7));
        color *= mix(vec3(1),tint,nonGlass);
        color *= 1.0+(macro-0.5)*0.16*age*nonGlass;
    }
    } // color-only tint/age; common normal/mask remains below
    vec2 worldPixel=max(vec2(.003),vec2(abs(dp1.x)+abs(dp2.x)+abs(dp1.z)+abs(dp2.z),abs(dp1.y)+abs(dp2.y)));
    if (wall && house) {
        float footing = max(0.0,vBldMetric.x);
        float eave = max(0.0,vBldMetric.y);
        float buildingHeight = vBldSeed.z;
        if (!capture) {
        if (solidWall) {
            if (skirt) {
                // Project along the wall. A metre never changes length when
                // the camera moves, even with a collapsed UV on the skirt.
                vec2 m=vec2(dot(vBldSnowXZ,vec2(N.z,-N.x)),vBldMetric.x);
                color=bldPlinth(color,m,worldPixel,max(0.,baseUV.y*length(rawB)),seed,age);
            } else {
                if(service)
                    color=bldUtility(color,vec2(baseUV.x,footing),worldPixel,
                        buildingHeight,seed,vBldSeed.y,age);
                else {
                    color*=bldWallFinish(metric,metricPixel,seed,macro,buildingHeight);
                    color*=bldRenderCoat(metric,seed,worldPixel,age);
                }
            }
        } else if (facade && !authored) {
            if(matId==4)
                color=mix(color,bldBrick(color,baseUV,aa,seed,lightness,age),1.-surround);
            if(matId==0 || matId==2 || matId>=12) {
                vec2 m=vec2(dot(vBldSnowXZ,vec2(N.z,-N.x)),vBldMetric.x);
                color*=mix(1.,bldRenderCoat(m,seed,worldPixel,age),1.-surround);
            }
        }
        float family = mod(floor(houseSeed+0.5),4.0);
        if (facade && !authored) {
            // A house-wide construction system, rather than independent
            // random marks on each window. All lines filter in screen space.
            float rowEdge = min(uv.y,1.0-uv.y);
            float belt = bldJoint(rowEdge,.025,aa.y);
            float base = 1.0-smoothstep(0.65,0.78,footing);
            color *= 1.0-base*0.16*nonGlass;
            if (family<0.5 && buildingHeight>6.0) {
                float lowerStorey=1.0-smoothstep(length(rawB)-0.1,length(rawB)+0.1,footing);
                float joint=abs(fract(footing/0.42+0.5)-0.5)*0.42;
                float jointAA=max(fwidth(footing),0.004);
                float groove=bldJoint(joint,.012,jointAA);
                color*=1.0-(0.10+groove*0.18)*lowerStorey*nonGlass;
                color=mix(color,color*0.8+vec3(0.13,0.12,0.10),belt*nonGlass*0.75);
            } else if (family<1.5 && buildingHeight>12.0) {
                float spandrel=1.0-smoothstep(0.13-aa.y,0.13+aa.y,rowEdge);
                color*=mix(vec3(1),vec3(0.75,0.80,0.85),spandrel*nonGlass);
            } else if (family<2.5 && buildingHeight>8.0) {
                float panelEdge=min(fract(baseUV.x*0.5),1.0-fract(baseUV.x*0.5))*2.0;
                float joint=bldJoint(panelEdge,.008,aa.x);
                color*=1.0-(joint*0.18+belt*0.14)*nonGlass;
            } else if (buildingHeight>6.0) {
                color=mix(color,color*0.82+vec3(0.12,0.115,0.10),belt*nonGlass);
            }
        }
        vec3 contact=bldWallContact(footing,eave,macro);
        float splash = contact.x, damp = contact.y, underEave = contact.z;
        float streak = 0.0;
        if (facade) {
            vec2 cellId = floor(baseUV);
            // The source sill can belong to the floor above this fragment.
            // Keep its random identity when a streak crosses a floor UV seam.
            vec2 runoffCell = cellId+vec2(0.0,uv.y>paneLo.y ? 1.0 : 0.0);
            float paneSeed = bldHash(runoffCell+faceSeed);
            // Runoff starts at sill corners and follows gravity across the floor seam.
            float below = fract(paneLo.y-uv.y);
            bool leftCorner = abs(uv.x-paneLo.x)<abs(uv.x-paneHi.x);
            float cornerSeed = bldHash(runoffCell+faceSeed+(leftCorner ? vec2(7.3,2.1) : vec2(3.7,9.4)));
            float cornerDistance = min(abs(uv.x-paneLo.x),abs(uv.x-paneHi.x))*moduleWidth;
            float streakWidth = 0.045+0.035*fine;
            streak = (1.0-smoothstep(streakWidth,streakWidth+max(aa.x*moduleWidth,0.06),cornerDistance))*
                     (1.0-smoothstep(0.02,mix(0.12,0.48,paneSeed),below))*
                     smoothstep(0.43,0.84,cornerSeed)*mix(0.45,1.0,fine)*smoothstep(0.02,0.25,footing);
            // Above the last sill there is no imaginary next floor to leak from.
            if (vBldMetric.y < length(rawB)*(1.0-paneLo.y) && uv.y>paneLo.y) streak=0.0;
            // The entrance replaces this window and has no sill to leak from.
            if (entrance && runoffCell.x==doorBay && runoffCell.y==0.0) streak=0.0;
            // Per-pane frame paint. Derivative smoothing avoids thin-line shimmer.
            float frame=(authored && !balconyExit ?
                bldBay(uv,paneLo-vec2(.035,.025),paneHi+vec2(.035,.025),aa) : surround)*nonGlass;
            vec3 sash=(office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed))*frameTone;
            float trimWeight=mix(.42,1.,smoothstep(4.,18.,windowPixels));
            color=mix(color,sash,frame*trimWeight);
            float edge = min(min(uv.x-paneLo.x,paneHi.x-uv.x),
                             min(uv.y-paneLo.y,paneHi.y-uv.y));
            bldCavity *= 1.0-0.28*(1.0-smoothstep(0.0,0.055,edge))*glass;
        }
        if(autoFacade && buildingHeight>6.) {
            // Broad construction cues survive the loss of subpixel
            // mullions. Joints inside the panel are filtered in wall UV.
            float paint=nonGlass*(1.-surround);
            float cap=1.-smoothstep(.24,.58,eave);
            float base=1.-smoothstep(.63,.90,footing);
            float top=1.-smoothstep(2.40,3.10,eave);
            color*=1.-paint*(.10*cap+.11*base+.049*top);
            float strip=abs(uv.x-.5);
            if(office) {
                // Darker, continuous stone facing below the first spandrel.
                float course=1.-smoothstep(.88-aa.y,.93+aa.y,baseUV.y);
                vec3 tile=mix(vec3(.39,.415,.43),vec3(.59,.57,.53),fine);
                color=mix(color,tile*(.82+.24*macro),.64*course*paint);
                float band=bldJoint(uv.y-.938,.024,aa.y);
                float joint=bldJoint(min(uv.x,1.-uv.x),.006,aa.x);
                color*=1.-(.18*band+.12*joint)*paint;
            }
            if(stair){
                float band=1.-smoothstep(.374-aa.x,.374+aa.x,strip);
                float join=bldJoint(abs(strip-.391),.012,aa.x);
                vec3 core=family<1.5 ? vec3(.71,.74,.78) : vec3(.79,.74,.68);
                color*=mix(vec3(1.),core,band*paint)*(1.-.26*join*paint);
                bldCavity*=1.-.108*band;
            }
            if(glazed){
                float topShadow=smoothstep(.71-aa.y,.955+aa.y,uv.y);
                float recess=1.-smoothstep(.415-aa.x,.415+aa.x,strip);
                float outline=bldJoint(abs(strip-.421),.015,aa.x);
                float lintel=bldJoint(uv.y-.938,.026,aa.y);
                vec3 reveal=mix(vec3(.58,.59,.56),vec3(.39,.415,.445),step(1.5,family));
                vec3 sill=mix(vec3(.50,.53,.52),vec3(.63,.60,.54),step(1.5,family));
                color=mix(color,reveal,recess*paint*.61);
                color=mix(color,sill,lintel*recess);
                color*=1.-(.25*outline+.20*topShadow)*nonGlass;
                bldCavity*=1.-recess*(.16+.38*topShadow);
            }
            // The first storey bears the weathering of the pavement and
            // the underside of projecting floor slabs.
            float floorLine=abs(baseUV.y-1.);
            float first=1.-smoothstep(.935-aa.y,1.+aa.y,baseUV.y);
            float edge=bldJoint(floorLine,.023,aa.y);
            color*=1.-(.082*first+.174*edge)*paint;
        }
        float dirt = clamp((splash*0.22+damp*0.16+underEave*0.13+streak*0.26)*age,0.0,0.40)*nonGlass;
        color *= 1.0-dirt;
        if(autoFacade && detail>.001) {
            // Different drying rates in the lower coat. Anchor the varying
            // water line to the foundation, independent of screen derivatives.
            float exposed=detail*nonGlass*(1.-surround)*smoothstep(.025,.16,footing);
            float run=1.-smoothstep(.075,.31+.29*macro+.23*fine,footing);
            float heel=exposed*run*(.044+.19*age);
            vec3 deposit=mix(vec3(.86,.82,.95),vec3(.69,.86,1.12),fine);
            color*=1.-deposit*heel;
            bldCavity*=1.-.31*heel;
        }
        color = mix(color,color*vec3(0.92,0.94,0.85),damp*age*0.26*nonGlass);
        // Old plaster fades and loses its coating locally, with a roughness change.
        bool plaster = matId==0 || matId==2 || matId>=12;
        float plasterPatch = smoothstep(0.64,0.82,macro)*age*nonGlass;
        if (plaster) color = mix(color,color*0.92+vec3(0.055,0.050,0.044),plasterPatch*0.38);
        bldRoughness = clamp(bldRoughness+dirt*0.5+plasterPatch*0.09-damp*age*0.09,0.18,1.0);
        bldCavity *= 1.0-underEave*0.12-splash*0.07;
        }
        // A second screen derivative of the recovered module width is
        // undefined. Differentiate the two wear masks in wall space and
        // keep the surrounding plaster relief off the glass and frames.
        vec2 patchMask=bldThreshold(.50,.75,macro);
        vec2 flakeMask=bldThreshold(.66,.78,fine);
        vec2 slope=washSlope*(patchMask.y*flakeMask.x)+speckSlope*(flakeMask.y*patchMask.x);
        slope.x*=bayScale/moduleWidth;
        float depth=(matId==0 || matId==2 || matId>=12) ? .012 : .003;
        N=normalize(N+(T*slope.x+B*slope.y)*(depth*age*detail*nonGlass*(1.-surround)));
        if (entrance) {
            // Replace a complete ground-floor window, from footing to its lintel.
            // These physical bounds also drive DoorBounds and the near geometry.
            float doorCenter = (doorBay+0.5)*moduleWidth;
            float halfWidth = max(1.10,(paneHi.x-paneLo.x+0.07)*moduleWidth)*0.5;
            float doorHeight = min(vBldSeed.z-0.30,
                                   max(2.30,(paneHi.y+0.025)*length(rawB)));
            vec2 doorUV = vec2(metric.x-doorCenter,footing);
            vec2 doorAA = max(metricPixel,vec2(.01));
            float door = bldRectangle(doorUV,vec2(-halfWidth,0),vec2(halfWidth,doorHeight),doorAA);
            float innerDoor = bldRectangle(doorUV,vec2(-halfWidth+0.065,0.045),
                                                vec2(halfWidth-0.065,doorHeight-0.065),doorAA);
            glass *= 1.0-door;
            if (!capture) {
            // On a pair of leaves the pulls meet at the centre, with a
            // common lock height in metres regardless of the storey height.
            bool paired = halfWidth>.80;
            float leafWidth=paired ? halfWidth : 2.*halfWidth;
            vec2 leaf=vec2(paired ? halfWidth-abs(doorUV.x) : doorUV.x+halfWidth,doorUV.y);
            vec2 panelUV=leaf/vec2(leafWidth,doorHeight);
            vec2 panelAA=doorAA/vec2(leafWidth,doorHeight);
            float panel=bldRectangle(panelUV,vec2(.141,.092),vec2(.859,.419),panelAA);
            float glassDoor=office ? bldRectangle(leaf,vec2(.124,.204),vec2(leafWidth-.089,doorHeight-.132),doorAA)
                : bldRectangle(panelUV,vec2(.155,.536),vec2(.845,.914),panelAA);
            vec3 paint=mix(vec3(.29,.32,.315),bldFrameColor(houseSeed),.52);
            vec3 casing=paint*.59;
            vec3 doorTint=mix(vec3(.16,.211,.228),vec3(.385,.452,.48),
                              smoothstep(.49,.94,panelUV.y));
            if (innerDoor>0.0 && detail>0.0) {
                float groove=bldRectangle(panelUV,vec2(.12,.078),vec2(.88,.431),panelAA)-panel;
                float trim=bldRectangle(panelUV,vec2(.134,.525),vec2(.866,.925),panelAA)-glassDoor;
                float rain=smoothstep(.02,.24,footing);
                float quiet=bldNoise(leaf*vec2(19.,5.)+houseSeed*.007);
                paint*=.885+.125*quiet+.065*panel-.37*groove-.58*trim;
                paint*=.87+.13*rain;
                paint+=vec3(.065)*bldRectangle(panelUV,vec2(.14,.08),vec2(.86,.088),panelAA);
                if (paired) paint*=.48+.52*smoothstep(-.005,doorAA.x+.016,abs(doorUV.x));
                float shield=bldRectangle(leaf,vec2(.092,.055),vec2(leafWidth-.062,.19),doorAA);
                paint=mix(paint,vec3(.43,.438,.424)*(.80+.15*rain+.11*quiet),shield);
                vec2 pull=leaf-vec2(leafWidth-.128,1.052);
                vec2 aa=max(vec2(.002),metricPixel*.64);
                float plate=bldRectangle(pull,vec2(-.037,-.13),vec2(.037,.045),aa);
                float shadow=bldRectangle(pull,vec2(-.148,-.045),vec2(.015,.006),aa);
                float pin=1.-smoothstep(.007,.012+aa.x,length(pull+vec2(0.,.081)));
                float bar=bldRectangle(pull,vec2(-.132,-.015),vec2(.019,.016),aa);
                paint=mix(paint,vec3(.405,.41,.42)*(.98+.23*quiet),plate);
                paint*=1.-.56*shadow-.72*pin;
                paint=mix(paint,vec3(.71,.727,.73)*(.91+.31*smoothstep(-.009,.013,pull.y)),bar*detail);
                if(office) {
                    // Metal stiles and pulls measured from the threshold,
                    // with a fixed transom instead of an oversized leaf.
                    paint=vec3(.245,.276,.285)*(.88+.15*quiet+.13*rain);
                    vec2 offset=leaf-vec2(leafWidth-.173,1.08);
                    float handle=bldRectangle(offset,vec2(-.021,-.326),vec2(.021,.326),aa);
                    float rail=bldRectangle(leaf,vec2(.068,.92),vec2(leafWidth-.057,1.015),doorAA);
                    doorTint=mix(vec3(.114,.162,.178),vec3(.37,.45,.48),
                        smoothstep(.33,1.06,panelUV.y+.11*dot(V,T)));
                    doorTint=mix(doorTint,vec3(.29,.326,.334),rail);
                    doorTint=mix(doorTint,vec3(.66,.68,.685)*
                        (.86+.27*smoothstep(-.012,.013,offset.x)),handle);
                    glassDoor*=1.-max(rail,handle);
                    paint=mix(paint,doorTint,max(rail,handle));
                }
                float transom=office ? 2.21 : doorHeight*.791;
                float mullion=bldRectangle(leaf,vec2(.08,transom),vec2(leafWidth-.08,transom+.043),doorAA);
                doorTint=mix(doorTint,paint*.58,mullion);
                glassDoor*=1.-mullion;
            }
            paint=mix(paint,doorTint,glassDoor);
            color=mix(color,casing,door);
            color = mix(color,paint,innerDoor);
            // Wall-mounted porch light beside the jamb, below the canopy.
            vec2 lp=doorUV-vec2(halfWidth+.20,doorHeight-.18);
            float housing=bldRectangle(lp,vec2(-.123,-.155),vec2(.123,.155),doorAA);
            float diffuser=bldRectangle(lp,vec2(-.092,-.115),vec2(.092,.102),doorAA);
            color=mix(color,vec3(.10,.12,.13),housing);
            color=mix(color,vec3(.69,.70,.64),diffuser);
            float canopy=bldRectangle(doorUV,vec2(-halfWidth-.29,doorHeight+.044),
                                      vec2(halfWidth+.29,doorHeight+.19),doorAA);
            float shade=bldRectangle(doorUV,vec2(-halfWidth-.24,doorHeight-.55),
                                      vec2(halfWidth+.25,doorHeight+.053),doorAA);
            color=mix(color,vec3(.258,.268,.266),canopy);
            color*=1.-.33*shade*smoothstep(doorHeight-.52,doorHeight+.04,footing);
            bldEntryLight=(vec3(1.,.85,.56)*diffuser+
                (office ? vec3(.46,.456,.397) : vec3(.45,.365,.238))*glassDoor*innerDoor)*rz_daylight.z;
            // Remove the old pane's reflection and mullion normals as well as
            // its color; otherwise the window remains visible through the door.
            ns = mix(ns,vec3(0,0,1),door);
            bldRoughness = mix(bldRoughness,0.63,door);
            bldMetallic *= 1.0-door;
            bldCavity = mix(bldCavity,0.90+0.08*panel,door);
            }
        }
    } else if (!wall && house && !capture) {
        // The default roof atlas was almost white under noon exposure.
        // Keep authored coloured/white roofs; neutral roofs get realistic
        // mineral/metal reflectance with one stable finish per building.
        float finish=bldHash(seed+vec2(17.1,8.3));
        if (plainDeck && vBldSeed.x>=2097152.) {
            // Narrow folded sheets on low service buildings. Metric roof
            // coordinates keep seams continuous across the triangle diagonal.
            vec2 p=baseUV*4.;
            vec2 px=(abs(du1)+abs(du2))*4.;
            float across=abs(fract(p.x/.554+.5)-.5)*.554;
            float seam=bldJoint(across,.017,px.x);
            float lit=bldJoint(across-.017,.009,px.x);
            float sharp=1.-smoothstep(.055,.38,px.x);
            color=mix(vec3(.269,.296,.32),vec3(.54,.56,.565),finish);
            color*=.93+macro*.08+fine*.057+(.178*lit-.39*seam)*sharp;
            ns=vec3(0.,0.,1.);bldRoughness=.69;bldMetallic=.29;
        } else if (plainDeck) {
            color=bldDeck(baseUV*4.,(abs(du1)+abs(du2))*4.,seed,finish,macro,fine,matId,ns);
            bldMetallic=0.;
        }
        else if (matId==6) color*=mix(vec3(0.31,0.35,0.39),vec3(0.52,0.49,0.44),finish);
        else if (matId==7 || matId==10) color*=mix(0.68,0.84,finish);
        else if (matId==11) color*=mix(vec3(0.39,0.40,0.42),vec3(0.57,0.52,0.45),finish);
        // Broad roof patina, aligned with the roof's own planar coordinates.
        float patina = smoothstep(0.40,0.79,macro)*age;
        color *= 1.0-patina*0.17;
        if (matId==7) color = mix(color,vec3(0.31,0.25,0.20),patina*0.20);
        bldRoughness = clamp(bldRoughness+patina*0.13,0.1,1.0);
    }

    bldNormal=N;
    if (!capture) {
        bldNormal = normalize(T*ns.x+B*ns.y+N*max(0.1,ns.z));
        if(!wall && rz_scene.w>0.)bldSnow(color,normalize(vBldNormalOS).y);
        bldAlbedo = gc_SRGBtoLINEAR(clamp(color,vec3(0.01),vec3(1)));
    }
    if (glass>0.01) {
        vec2 cellId = floor(baseUV)+faceSeed;
        vec2 tilt = vec2(bldHash(cellId+5.3),bldHash(cellId+9.2))*2.0-1.0;
        vec3 glassN = normalize(N+(T*tilt.x+B*tilt.y)*u_bld_window_tilt);
        rzBldRequest=vec4(glassN*.5+.5,glass);
        if (capture) return;
        float roomSeed = bldHash(cellId)*233.0;
        bldNormal = normalize(mix(bldNormal,glassN,glass));
        vec2 pane=clamp(panePoint,vec2(0.),vec2(1.));
        vec3 ray = vec3(-dot(V,T),-dot(V,B),-dot(V,N));
        // Correct the ray for the non-square window (metres, not square UVs).
        ray.xy /= max(vec2(moduleWidth,length(rawB))*(paneHi-paneLo),vec2(0.1));
        float transmission;
        vec3 room;
        if(office) {
            // Roller shades and a ceiling grid visible through the glazing.
            // One electrical circuit often supplies several neighbouring bays.
            vec2 circuit=vec2(floor(floor(baseUV.x)/3.),floor(baseUV.y))+faceSeed;
            float shade=bldHash(cellId+31.);
            vec2 pa=aa/(paneHi-paneLo);
            vec2 back=pane+ray.xy*(.27/max(.24,-ray.z));
            float blind=smoothstep(.22+.89*shade-pa.y,.22+.89*shade+pa.y,pane.y);
            float stripe=bldJoint(abs(fract(pane.y*26.+.5)-.5)/26.,.005,pa.y);
            float panel=bldRectangle(fract(back*vec2(1.47,1.)),
                vec2(.11,.724),vec2(.82,.803),pa*1.7);
            room=mix(vec3(.065,.098,.116),vec3(.169,.192,.204),smoothstep(.56,.85,back.y));
            room=mix(room,vec3(.31,.34,.337)*(.88+.11*shade-.11*stripe*detail),blind);
            vec4 source=officeLight(circuit,rz_daylight.z);
            bldWindowLight=source.rgb*source.w*glass*(.76-.26*blind+.23*panel*(1.-blind)*detail);
        } else {
        room=bldRoom(pane,ray,roomSeed,detail,aa/(paneHi-paneLo),transmission);
        if(stair && upperBay) {
            // Shared stairwells have diffuse glazing and one light circuit.
            float hall=.56+.25*bldHash(faceSeed+vec2(floor(baseUV.x),.4));
            room=mix(room,vec3(.122,.149,.158),.6);
            bldWindowLight=vec3(.82,.786,.65)*glass*hall*rz_daylight.z;
        } else {
            bldWindowLight=roomLight(cellId,room,glass*transmission);
            if(glazed)bldWindowLight*=.79;
        }
        }
        float glazeShade=1.;
        if(autoFacade) {
            // The deep upper and lateral returns cast a short soft shade
            // on the glass, tied to the opening rather than the camera.
            float lip=1.-smoothstep(.018,.19+aa.y,1.-pane.y);
            float side=1.-smoothstep(.012,.114+aa.x,min(pane.x,1.-pane.x));
            float resolved=smoothstep(4.,24.,windowPixels);
            glazeShade-=resolved*(.32*lip+.13*side);
            // The sun reaches only part of the room. Keep the environment
            // reflection intact where the recess blocks direct illumination.
            room*=1.-.47*revealShadow;
            // Each room has a distinct light source. Resolve its falloff on
            // the blind and curtain, without brightening mullions or unlit glass.
            vec2 bulb=vec2(.5+.26*tilt.y,.69+.13*tilt.x);
            vec2 offset=(pane-bulb)*vec2(.98,1.09);
            float field=1./(1.+2.8*dot(offset,offset));
            float glow=(.70+.48*field)*(1.-.19*lip-.14*side);
            bldWindowLight=min(vec3(glass),bldWindowLight*mix(1.,glow,resolved));
        }
        bldEnvironment=glass*glazeShade*bldGlazing(V,glassN,room*bldCavity,tilt.x*.5+.5);
        bldAlbedo *= 1.0-glass*0.97;
        bldRoughness = mix(bldRoughness,0.16,glass);
        bldMetallic *= 1.0-glass;
    }
}

// The per-tile sheet holds measured elevations and a small set of repeated
// architectural bays. Derivatives come from the continuous wall, before
// wrapping. Clamp to the gutters, including at a grazing view of a corner.
vec4 bldSheet(vec2 at, vec2 dx, vec2 dy) {
    vec2 inv=1.0/vec2(textureSize(u_bld_facade_sheet,0));
    float m2=max(dot(dx,dx),dot(dy,dy));
    float k=min(1.,7.75*inversesqrt(max(.00001,m2)));
    return textureGrad(u_bld_facade_sheet,at*inv,dx*(k*inv),dy*(k*inv));
}
vec4 bldBaySample(float style,vec2 p,vec2 dx,vec2 dy) {
    vec2 start=vec2(mod(style,4.),floor(style*.25))*64.+16.;
    // Continuous gradients give one anisotropic lookup even across a
    // wrap. At a grazing view several adjoining windows share a pixel,
    // while storeys still cover different rows on the screen.
    vec2 span=abs(dx)+abs(dy);
    vec2 at=start+fract(p)*32.;
    vec4 value=bldSheet(at,dx*46.,dy*46.);
    if(max(span.x,span.y)<.135)return value;
    vec2 inv=1./vec2(textureSize(u_bld_facade_sheet,0));
    if(span.x>.135) {
        float w=smoothstep(.135,.52,span.x);
        float lod=clamp(log2(max(1.,span.y*36.)),0.,2.);
        vec4 row=textureLod(u_bld_facade_sheet,vec2(start.x-14.,at.y)*inv,lod);
        value=mix(value,row,w);
    }
    float flatness=smoothstep(.15,.55,span.y)*smoothstep(.085,.29,span.x);
    if(flatness>0.) {
        vec4 mean=textureLod(u_bld_facade_sheet,(start+16.)*inv,5.);
        value=mix(value,mean,flatness);
    }
    return value;
}

// Keep the near shader for the actual rooms. Once they are too small to
// resolve, use the premultiplied coat and continuous coverage of the pane.
// The pane ID still belongs to the original glass and follows the same
// lighting schedule as it did in the close-up.
vec3 bldOfficeRadiance(vec2 key) {
    vec4 lamp=officeLight(key,rz_daylight.z);
    return lamp.rgb*lamp.w;
}

// Filter the room selection as well as the glazing. A footprint straddling
// a bay boundary must not switch the full pixel to another occupant.
vec3 bldStripLight(vec2 room,vec2 span) {
    vec3 mean=vec3(.21,.17,.13)*rz_daylight.z;
    float width=max(span.x,span.y);
    if(width>=.35)return mean;
    vec2 k=floor(room), side=fract(room)-.5;
    vec2 w=max(vec2(0.),.5-(.5-abs(side))/max(span,vec2(.0001)));
    vec2 stepX=vec2(sign(side.x),0.);
    vec3 row=bldOfficeRadiance(k);
    if(w.x>0.)row=mix(row,bldOfficeRadiance(k+stepX),w.x);
    if(w.y>0.) {
        k.y+=sign(side.y);
        vec3 nextRow=bldOfficeRadiance(k);
        if(w.x>0.)nextRow=mix(nextRow,bldOfficeRadiance(k+stepX),w.x);
        row=mix(row,nextRow,w.y);
    }
    return mix(row,mean,smoothstep(.096,.35,width));
}

void bldProjected(vec3 n,float surface,float fade,vec2 uv,vec2 dx,vec2 dy) {
    bool layered=vBldMatId< -24.5;
    float filterWidth=layered ? 1.12 : 1.56;
    vec4 tex=bldSheet(uv,dx*filterWidth,dy*filterWidth);
    float glass=tex.a;
    vec3 interior=vec3(.048,.051,.056);
    vec3 glow=vec3(0.);
    if(layered) {
        interior=vec3(.061,.108,.141)*.735;
        if(rz_daylight.z>.001) {
            vec2 bay=vBldUV/vBldProjection.z;
            vec2 footprint=fwidth(bay);
            if(glass>0.)glow=bldStripLight(bay,footprint)*glass*.82;
        }
    } else if(rz_daylight.z>.001 && surface==1.)
        glow=roomLight(vec2(floor(vBldSeed.w+.5),13.7),interior,glass);
    vec3 env=bldGlazing(bldView,n,interior,.5);
    bldWindowLight=mix(bldWindowLight,glow,fade);
    if(layered)env*=1.45;
    bldAlbedo=mix(bldAlbedo,tex.rgb*(layered ? .905-.70*glass*(1.-glass) : .958),fade);
    bldEnvironment=mix(bldEnvironment,env*glass,fade);
    bldMetallic*=1.-fade;
    bldRoughness=mix(bldRoughness,mix(.8,.19,glass),fade);
    bldCavity=mix(bldCavity,1.-.08*glass,fade);
    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),fade);
}

void bldDistantPanel(vec3 paint,float style,vec3 n,vec2 p,vec2 dx,vec2 dy,float blend) {
    vec4 tex=bldBaySample(style-9.,p,dx,dy);
    bool stone=style<12. || style>=16.;
    bool homes=style==14.;
    vec3 frame=stone ? vec3(.48,.45,.39) : vec3(.29,.335,.37);
    if(style==18.)frame=vec3(.19,.178,.155);
    vec3 coat=gc_SRGBtoLINEAR(paint)*tex.r*2.+gc_SRGBtoLINEAR(frame)*tex.g;
    float glass=tex.b;
    vec2 key=floor(p)+vec2(mod(vBldSeed.z,191.),mod(floor(vBldSeed.z/191.),173.));
    float resolved=1.-smoothstep(.096,.35,max(abs(dx.x)+abs(dy.x),abs(dx.y)+abs(dy.y)));
    float variation=mix(.5,bldHash(key),resolved);
    vec3 room=(stone || homes ? vec3(.052,.063,.078) : vec3(.061,.108,.141))*(.12+1.23*variation);
    vec3 sky=bldGlazing(bldView,n,room,.32+.59*variation)*(stone || homes ? 1.02 : 1.45);
    vec3 glow=vec3(0.);
    if(rz_daylight.z>.001 && glass>0.) {
        vec4 lamp=(homes || style==9.) ? homeLight(key,rz_daylight.z) : officeLight(key,rz_daylight.z);
        glow=mix(vec3(.21,.17,.13)*rz_daylight.z,lamp.rgb*lamp.w,resolved)*glass*.82;
    }
    bldWindowLight=mix(bldWindowLight,glow,blend);
    // A partially resolved opening includes the shadow of its reveal.
    // Avoid a pale fringe where the pane and light wall share one pixel.
    float reveal=glass*(1.-glass);
    bldAlbedo=mix(bldAlbedo,coat*(.905-.70*reveal),blend);
    bldEnvironment=mix(bldEnvironment,sky*tex.a,blend);
    bldCavity=mix(bldCavity,1.-.24*glass,blend);
    bldRoughness=mix(bldRoughness,mix(.79,.165,glass),blend);
    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),blend);
}

void bldDistantBay(vec3 toCamera,vec2 p,vec2 dx,vec2 dy,int matId,int photoTint,
                   float houseSeed,float style,bool office,float fade) {
    vec4 tex=bldBaySample(style,p,dx,dy);
    vec3 v=normalize(toCamera);
    vec3 n=normalize(vBldNormalOS);
    if(dot(n,v)<0.)n=-n;
    vec2 grid=vec2(float(u_bld_grid_cols),float(u_bld_grid_rows));
    vec2 cell=vec2(float(matId-matId/u_bld_grid_cols*u_bld_grid_cols),
                   float(matId/u_bld_grid_cols));
    // Sample only the painted jamb, excluding the atlas window itself.
    vec2 uv=vec2(.144,.18+.64*fract(p.y));
    vec2 unit=(1.-2.*u_bld_cell_inset)/grid;
    vec3 wall=textureGrad(u_bld_atlas,(cell+u_bld_cell_inset)/grid+uv*unit,
                            vec2(.093,0.)*unit,vec2(0.,.122)*unit).rgb;
    wall*=mix(vec3(1),u_bld_fallback_rgb[matId],u_bld_tint_amount[matId]);
    if(photoTint>0)wall=u_bld_photo_tints[photoTint]*clamp(dot(wall,vec3(.2126,.7152,.0722))/.72,.35,1.3);
    vec2 seed=vec2(mod(houseSeed,251.),floor(houseSeed/251.));
    wall*=mix(vec3(.91,.94,.98),vec3(1.02,.99,.94),bldHash(seed+1.7));
    float glass=tex.b;
    vec3 frame=office ? vec3(.245,.276,.285) : bldFrameColor(houseSeed);
    vec3 paint=gc_SRGBtoLINEAR(clamp(wall,vec3(0.),vec3(1.)))*tex.r*2.+gc_SRGBtoLINEAR(frame)*tex.g;
    // Match the near material's construction family at the same floor
    // boundaries. This paint covers wall only, never the glazing.
    float family=mod(floor(houseSeed+.5),4.);
    if(family==1. && vBldSeed.z>12.) {
        float strip=bldPanelCoverage(p.y,.5*(abs(dx.y)+abs(dy.y)),-.13,.13);
        paint*=mix(vec3(1.),vec3(.75,.80,.85),strip);
    } else if(family==2. && vBldSeed.z>8.) {
        paint*=1.-.14*bldPanelCoverage(p.y,.5*(abs(dx.y)+abs(dy.y)),-.025,.025);
    }
    float f=mod(vBldSeed.y,65536.);
    vec2 key=vec2(mod(f,251.),floor(f/251.));
    vec2 id=floor(p)+key;
    float resolved=1.-smoothstep(.14,.43,max(abs(dx.x)+abs(dy.x),abs(dx.y)+abs(dy.y)));
    float variation=mix(.5,bldHash(id),resolved);
    vec3 room=(office ? vec3(.065,.092,.112) : vec3(.055,.058,.061))*(.45+variation);
    vec3 glow=vec3(0.);
    if(rz_daylight.z>.001 && glass>0.) {
        if(office) {
            vec4 source=officeLight(vec2(floor(p.x/3.),floor(p.y))+key,rz_daylight.z);
            glow=source.rgb*source.w*.6;
        } else if(style==14.) glow=vec3(.56,.51,.43)*rz_daylight.z;
        else glow=roomLight(id,room,1.);
        glow=glass*mix(vec3(.21,.17,.13)*rz_daylight.z,glow,resolved);
    }
    bldView=v;
    bldNormal=mix(bldNormal,n,fade);
    bldAlbedo=mix(bldAlbedo,paint*(.865-.41*glass*(1.-glass)),fade);
    bldEnvironment=mix(bldEnvironment,.91*tex.a*bldGlazing(v,n,room,.45),fade);
    bldWindowLight=mix(bldWindowLight,glow,fade);
    bldCavity=mix(bldCavity,1.-.18*glass,fade);
    bldRoughness=mix(bldRoughness,mix(.81,.16,glass),fade);
    bldMetallic*=1.-fade;
    rzBldRequest=mix(rzBldRequest,vec4(n*.5+.5,glass),fade);
}

void bldEvaluate(const vec3 toCamera) {
    bldEyeDistance2=dot(toCamera,toCamera);
    float d=sqrt(bldEyeDistance2);
    // Keep a single near-material call site even on inlining-only drivers.
    // Roofs, blank walls, tunnels, signs and bridge lamps never use a bay.
    bool authored=vBldSeed.y<=-1000000.;
    float surface=floor((-vBldSeed.y-1000000.+.25)/65536.);
    bool sheet=authored && abs(vBldProjection.z)>.1;
    bool panel=authored && surface>=9. && surface<=18.;
    int matId=int(clamp(floor(vBldMatId+.5),0.,15.));
    bool ordinary=(matId<6 || matId>=12) && vBldSeed.y>=131072.
        && mod(floor(vBldSeed.y/262144.),2.)<.5;
    bool entry=mod(floor(vBldSeed.y/65536.),2.)>.5;
    vec2 p=vBldUV;
    vec2 metric=sheet ? vBldProjection.xy/vBldProjection.z : (panel ? vBldMetric : p);
    vec2 dx=dFdx(metric),dy=dFdy(metric);
    float fade=0.;
    if(rz_capture<.5) {
        if(sheet)fade=smoothstep(54.,88.,d);
        else if(panel)fade=smoothstep(92.,143.,d);
        else if(ordinary && p.y>=0. && !(entry && p.y<1. && floor(p.x)==floor(vBldSeed.y/524288.)))
            fade=smoothstep(115.,175.,d);
    }
    if(fade<1.)bldClose(toCamera);
    if(fade<=0.)return;
    if(authored) {
        bldView=normalize(toCamera);
        vec3 n=normalize(vBldNormalOS);
        if(dot(n,bldView)<0.)n=-n;
        bldNormal=n;
        if(sheet) {
            bldProjected(n,surface,fade,metric,dx,dy);
        } else {
            float rgb=floor(vBldSeed.x+.25);
            vec3 paint=vec3(floor(rgb/65536.),mod(floor(rgb/256.),256.),mod(rgb,256.))/255.;
            bldDistantPanel(paint,surface,n,vBldMetric,dx,dy,fade);
        }
        return;
    }
    float house=mod(vBldSeed.x,65536.);
    int tint=int(mod(floor(vBldSeed.x/65536.),32.));
    float spacing=5.+mod(floor(house/4.),4.);
    float centre=entry ? floor(vBldSeed.y/524288.) : 2.+mod(floor(house/11.),3.);
    float slot=mod(floor(p.x)-centre,spacing);
    bool office=vBldSeed.x>=2097152.;
    float style=matId==1 || matId==4 ? 11. : 10.;
    if(office)style=p.y>=1. ? 12. : 15.;
    else if(matId!=1 && p.y>=1.) {
        if(vBldSeed.z>=8.4 && slot<.5)style=14.;
        if(vBldSeed.z>=14. && (slot==2. || (vBldSeed.z>=21. && spacing>=7. && slot==3.)))style=13.;
    }
    bldDistantBay(toCamera,p,dx,dy,matId,tint,house,style,office,fade);
}

void PLUG_fragment_end(inout vec4 color) {
    if(bldSceneValid)color.rgb=rzSceneDisplay(bldSceneLinear);
    color.rgb=mix(color.rgb,max(color.rgb,bldWindowLight),smoothstep(.02,.3,bldWindowLight.r));
    color.rgb=max(color.rgb,bldEntryLight);
    if (rz_capture>.5) { color=rzBldRequest; return; }
    if (castle_ScreenEmission) {
        float lamp=max(bldEntryLight.r,bldWindowLight.r*smoothstep(.02,.3,bldWindowLight.r));
        color.a=rzPackLight(lamp/max(color.r,.001));
        // Only actual glass reports a receiver. Leave lit rooms, frames
        // and walls intact. The screen probe never reads the capture pass.
        if(rz_probe>.5 && lamp<.0001 && rzBldRequest.a>.55 && bldEyeDistance2<2304.)
            color.a=(bldEyeDistance2<289. ? 238. : 237.)/255.;
    }
}

void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)
{
    vec3 toCamera = position_eye_to_world_space(vec4(-vertex_eye.xyz,0.0)).xyz;
    bldEvaluate(toCamera);
#ifndef BLD_NATIVE_LIGHTING
    gc_riderPosition = position_eye_to_world_space(vertex_eye).xyz;
    gc_riderRelativePosition = vBldShadowPosition + normalize(vBldNormalOS)*0.025;
#endif
    normal_eye = normalize(direction_world_to_eye_space(bldNormal));
}


void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal)
{
#ifndef RZ_LEGACY_BUILDING_CAPTURE
    if(rz_capture>.5){fragment_color=rzBldRequest;return;}
#endif
#ifdef BLD_NATIVE_LIGHTING
    fragment_color.rgb *= bldAlbedo;
#else
    vec3 N = bldNormal, V = bldView, L = normalize(gc_SunDirToward);
    vec3 H = normalize(L+V);
    float cosine=dot(N,L);
    float nl=max(cosine,0.),nv=max(dot(N,V),.001);
    // Mean positive cosine over a symmetric interval of unresolved roof
    // slopes. A narrow tile ridge can still catch light at the terminator.
    if (bldRoofSpread>0.) {
        float overlap=max(0.,bldRoofSpread-abs(cosine));
        nl+=.25*overlap*overlap/bldRoofSpread;
    }
    float nh = max(dot(N,H),0.0), vh = max(dot(V,H),0.0);
    float alpha = bldRoughness*bldRoughness;
    vec3 f0 = mix(vec3(0.04),bldAlbedo,bldMetallic);
    vec3 F = specularReflection(f0,vec3(1.0),vh);
    vec3 diffuse = bldAlbedo*(1.0-bldMetallic)/3.141592653589793;
    vec3 specular = F*visibilityOcclusion(alpha,nl,nv)*microfacetDistribution(alpha,nh);
    vec3 sun = ((vec3(1)-F)*diffuse+specular+vec3(bldSpark*.9))*nl*vec3(1.0,0.97,0.92)*8.0;
    // The shared world atlas blocks sunlight, not skylight or room emission.
    sun *= 1.0-clamp(gc_sampleRiderShadow(),0.0,1.0);
    vec3 hemi = mix(vec3(0.31,0.29,0.25),vec3(0.49,0.55,0.63),N.y*0.5+0.5);
    vec3 indirect = bldAlbedo*(1.0-bldMetallic)*hemi*bldCavity;
    vec3 linearColor = (sun+indirect+bldEnvironment)*2.0;
    if(rz_scene.x>.5){
        bldSceneLinear=sun*(rzSceneSun()/(vec3(1,.97,.92)*8.0))+
            bldAlbedo*(1.-bldMetallic)*rzSceneSky(N)*bldCavity+bldEnvironment;
        bldSceneValid=true;
    }
    fragment_color.rgb = gc_LINEARtoSRGB(linearColor/(linearColor+vec3(1)));
#endif
    fragment_color.a = 1.0;
}
