uniform vec4 rz_daylight;
uniform bool castle_ScreenEmission;
varying vec4 vBldDetailColor;
varying vec3 vBldDetailNormal;
varying vec3 vBldShadowPosition;
#ifndef GC_SUN_DIR_UNIFORM
#define GC_SUN_DIR_UNIFORM
uniform vec3 gc_SunDirToward;
#endif
vec3 direction_world_to_eye_space(vec3 d);
vec3 direction_eye_to_world_space(vec3 d);
vec4 position_eye_to_world_space(vec4 p);
vec3 bldDetailView;
vec3 bldDetailLinear;bool bldDetailValid=false;
void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)
{
    bldDetailView = normalize(direction_eye_to_world_space(-vertex_eye.xyz));
#ifndef BLD_NATIVE_LIGHTING
    gc_riderPosition = position_eye_to_world_space(vertex_eye).xyz;
    gc_riderRelativePosition = vBldShadowPosition +
                              normalize(vBldDetailNormal)*0.025;
#endif
    normal_eye = normalize(direction_world_to_eye_space(vBldDetailNormal));
}
// The axial coordinate belongs to the pipe. It stays put across tile
// rebases and the change in slope at the elbow. Both edges of the sheet
// metal bands are filtered before they become narrower than a pixel.
float bldSheetEdge(float d,float w,float aa)
{
    return (1.-smoothstep(max(0.,w-aa),w+aa,abs(d)))*min(1.,w/aa);
}
float bldStepGrain(vec2 cell)
{
    vec3 h=fract(cell.xyx*vec3(.1031,.1030,.0973));
    h+=dot(h,h.yzx+33.33);
    return fract((h.x+h.y)*h.z);
}
float bldStepNoise(vec2 p)
{
    vec2 i=floor(p), q=fract(p);
    q=q*q*(3.-2.*q);
    return mix(mix(bldStepGrain(i),bldStepGrain(i+vec2(1.,0.)),q.x),
               mix(bldStepGrain(i+vec2(0.,1.)),bldStepGrain(i+vec2(1.)),q.x),q.y);
}
// Centred joints, weathering and a rounded contact edge on each slab.
// Widths are metres in the tread frame and do not drift on map recentering.
vec3 bldConcreteStep(vec3 surface, vec3 N, float aa)
{
    vec2 p=surface.xy;
    float r=surface.z;
    bool top=N.y>.55;
    float edge=min(abs(p.y),max(0.,r-abs(p.x)));
    float joints=0.;
    float wear=1.-smoothstep(.0,.13,edge);
    float detail=1.-smoothstep(.015,.074,aa);
    float tone=.474+.03*wear;
    if (top) {
        float width=2.*r/max(2.,floor(r*3.4+.5));
        vec2 spacing=vec2(width,.58);
        vec2 v=vec2(r+p.x,p.y);
        vec2 d=abs(fract(v/spacing+.5)-.5)*spacing;
        float seam=min(d.x,d.y);
        float tile=bldStepGrain(floor(v/spacing)+floor(vec2(r*18.,6.)));
        joints=bldSheetEdge(seam,.004,aa);
        tone+=detail*((tile-.5)*.045-.085*bldSheetEdge(seam,.012,aa)
                  +.045*bldSheetEdge(seam-.012,.004,aa));
    } else {
        tone-=.087*smoothstep(.03,.16,abs(p.y));
    }
    p+=vec2(.79,2.38)*floor(r*61.);
    float stone=bldStepNoise(7.5*p);
    float grain=0.;
    if (aa<.042) {
        float fine=bldStepNoise(208.*p);
        grain=(fine-.5)*.109*(1.-smoothstep(.002,.008,aa));
        grain+=(bldStepNoise(p*54.)-.5)*.076*(1.-smoothstep(.008,.035,aa));
    }
    tone+=(stone-.5)*.082+grain;
    tone+=detail*(.092*bldSheetEdge(edge-.009,.005,aa)-.09*bldSheetEdge(edge,.004,aa));
    tone-=.165*joints;
    return tone*mix(vec3(1.,.992,.957),vec3(.85,.793,.672),wear*(.87-.67*stone));
}
vec3 bldYardGate(vec3 pos,float filterWidth) {
    // All four corners use a common finish and door size. Interpolation
    // noise must never move a painted panel between colours.
    float info=floor(pos.z+.5);
    float style=floor(info/2048.);
    float halfWidth=mod(floor(info/8.),256.)*.01;
    float height=2.1+mod(info,8.)*.05;
    float dy=height-pos.y;
    float x=abs(pos.x),y=pos.y;
    float px=max(.003,.5*filterWidth);
    float closeUp=1.-smoothstep(.028,.12,px);
    float edge=min(halfWidth-x,dy);
    float reveal=smoothstep(.061-px,.061+px,edge);
    float splash=1.-smoothstep(.01,.65,y);
    float centre=bldSheetEdge(x,.014,px);
    float overlap=bldSheetEdge(pos.x-.034,.026,px);
    float kick=bldSheetEdge(y-.228,.027,px);
    float jamb=bldSheetEdge(edge-.06,.011,px);
    float vertical=bldSheetEdge(x-halfWidth+.13,.023,px);
    float fold=abs(fract(x/.126+.5)-.5)*.126;
    float seam=bldSheetEdge(fold,.009,px);
    float bevel=bldSheetEdge(fold-.012,.009,px);
    float hue=fract(style*.6031);
    float grey=fract(style*.7997);
    vec3 steel=mix(vec3(.251,.258,.25),vec3(.439,.443,.429),grey);
    if(hue<.24) steel=mix(vec3(.173,.218,.232),vec3(.32,.378,.391),grey);
    else if(hue>.78) steel=mix(vec3(.255,.18,.155),vec3(.39,.284,.221),grey);
    else if(hue>.58) steel=mix(vec3(.187,.235,.223),vec3(.301,.365,.316),grey);
    float locked=bldStepGrain(vec2(style,.641));
    vec3 surround=steel*.57;
    float lug=bldSheetEdge(x-halfWidth+.096,.024,px);
    float hinge=lug*max(bldSheetEdge(y-.404,.125,px),bldSheetEdge(dy-.381,.125,px));
    float clasp=bldSheetEdge(pos.x+.025,.112,px)*bldSheetEdge(y-1.024,.077,px);
    float bar=bldSheetEdge(pos.x-.082,.103,px)*bldSheetEdge(y-1.018,.014,px);
    float wet=bldStepNoise(vec2(pos.x*3.1+style,pos.y*1.41));
    float grain=0.,scale=1.-smoothstep(.007,.03,px);
    float run=bldStepNoise(vec2(31.*pos.x+style,pos.y*3.41));
    if(scale>.01) grain=bldStepNoise(vec2(112.*pos.x+style,pos.y*125.))-.5;
    steel*=1.-.4*(1.-smoothstep(.064,.144,edge))-.14*splash-.095*vertical;
    steel*=1.-.59*centre-.125*kick+.125*overlap+.123*(wet-.48);
    steel*=1.+closeUp*.082*(run-.5)+scale*.116*grain-.068*step(0.,pos.x)*locked;
    if(locked<.55) steel*=1.+closeUp*(.11*bevel-.17*seam);
    else {
        float pressed=abs(pos.x)-.5*halfWidth;
        vec2 rim=vec2(halfWidth*.411-abs(pressed),.46-abs(mod(y+.05,1.015)-.502));
        float d=min(rim.x,rim.y);
        float weld=1.-smoothstep(.086,.145,abs(d));
        steel*=1.+closeUp*(.044*bldSheetEdge(d+.015,.008,px)-.095*bldSheetEdge(d,.011,px)-.038*weld);
    }
    // A minority have a pedestrian wicket in one leaf.
    if(hue>.74 && halfWidth>1.31) {
        float w=min(.428-abs(pos.x+.746),min(y-.176,2.095-y));
        float inset=smoothstep(.005,.056,w);
        steel*=1.-.11*inset-.67*bldSheetEdge(w,.012,px)+.19*bldSheetEdge(w-.041,.022,px);
        float knob=bldSheetEdge(pos.x+.393,.029,px)*bldSheetEdge(y-1.042,.088,px);
        steel=mix(steel,vec3(.09),knob);
        bar=max(bar,bldSheetEdge(pos.x+.452,.085,px)*bldSheetEdge(y-1.072,.013,px));
    }
    float rust=1.-smoothstep(.015,.116,(y-.082*run)*(.67+wet));
    rust+=max(lug,centre)*.29*run;
    steel=mix(steel,vec3(.214,.121,.077),clamp(rust,0.,.85)*(.24+.63*locked));
    float head=bldSheetEdge(y-1.022,.03,px)*bldSheetEdge(pos.x+.021,.022,px);
    float shadow=bldSheetEdge(pos.x-.091,.122,px)*bldSheetEdge(y-.995,.02,px);
    steel*=1.-.37*shadow;
    steel=mix(steel,vec3(.109,.112,.116)*(.65+.44*run),clasp);
    steel+=vec3(.27,.255,.24)*(bar+.57*hinge+.28*head);
    return mix(surround,steel,reveal)*(1.-.46*jamb);
}
void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal)
{
    vec3 N=normalize(vBldDetailNormal);
    float axial=vBldDetailColor.a-2.;
    bool pipe=axial>=-.01;
    bool mouth=abs(vBldDetailColor.a-1.5)<.01;
    vec2 uv=2.*vBldDetailColor.rg-1.;
    vec2 footprint=fwidth(uv);
    float filterWidth=max(.006,.56*max(footprint.x,footprint.y));
    float aa=max(.00065,.56*fwidth(axial));
    bool tread=abs(vBldDetailColor.a-1.25)<.01;
    float sheen=0., bevel=0.;
    float snow=vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,N.y) : 0.;
    vec3 paint=vBldDetailColor.rgb;
    bool guardPanel=abs(vBldDetailColor.a-1.125)<.01;
    bool gate=abs(vBldDetailColor.a-1.375)<.01;
    if(gate)paint=bldYardGate(paint,filterWidth);
    if(tread)paint=bldConcreteStep(paint,N,.5*filterWidth);
    if(guardPanel) {
        vec2 p=paint.xy;
        // Adjacent fragments can interpolate an integral tag on opposite
        // sides of a palette boundary. Quantise before taking a remainder.
        float id=floor(paint.z+.5);
        float edge=min(p.y,.73-p.y);
        float px=.5*filterWidth;
        float close=1.-smoothstep(.017,.07,px);
        float rib=abs(fract(p.x/.092+.5)-.5)*.092;
        float panel=abs(fract(p.x/.92+.5)-.5)*.92;
        float rain=bldStepNoise(vec2(p.x*11.+id,p.y*1.72));
        float shade=1.-.24*(1.-smoothstep(0.,.042+px,edge));
        shade+=close*(.052*bldSheetEdge(rib-.014,.009,px)
                 -.09*bldSheetEdge(rib,.009,px)-.13*bldSheetEdge(panel,.004,px));
        shade+=.047*(rain-.5)-.06*(1.-smoothstep(0.,.24,p.y));
        vec3 coat=mix(vec3(.39,.46,.48),vec3(.69,.66,.58),fract(id*.692+.14));
        if(mod(id,4.)<.5)coat=vec3(.61,.645,.605);
        paint=coat*shade;
    }
    if(pipe) {
        float strap=(fract((axial-.391)/1.94+.5)-.5)*1.94;
        float collar=bldSheetEdge(strap,.017,aa);
        float seam=min(abs(axial-.2696),abs(axial-.296));
        float line=bldSheetEdge(min(abs(abs(strap)-.017),seam),.0025,aa);
        float lip=bldSheetEdge(axial,.003,aa);
        bevel=bldSheetEdge(min(abs(abs(strap+.002)-.015),abs(seam-.004)),.0013,aa);
        vec3 spot=fract(floor(vec3(N.xz*17.,axial*226.))*vec3(.1031,.1137,.0973));
        spot+=dot(spot,spot.yzx+31.72);
        float fleck=fract((spot.x+spot.y)*spot.z);
        float grit=(.082*(fleck-.5)+.28*smoothstep(.983,1.,fleck))*
                   (1.-smoothstep(.0008,.0038,aa));
        paint=paint*(1.31-.26*collar-.55*line+grit)+vec3(.16*bevel);
        paint=mix(paint,vec3(.55,.38,.245),.85*lip);
        sheen=(1.-snow)*(.055+.042*collar+.05*bevel)*(1.-.86*line);
    }
    if(mouth){
        // Recessed opening and a painted lip on the oblique cut. Keep it
        // dark when it is too small to resolve the metal edge separately.
        float r=length(uv);
        float band=smoothstep(.818-filterWidth,.842+filterWidth,r);
        float wear=smoothstep(.845-filterWidth,.889+filterWidth,r);
        float fade=1.-smoothstep(.085,.35,filterWidth);
        float facing=clamp(.5+.43*uv.y-.18*uv.x,0.,1.);
        vec3 rim=mix(vec3(.58,.47,.33),vec3(.31,.305,.30),wear)*(.58+.62*facing);
        vec3 bore=vec3(.102,.095,.086)+vec3(.098,.081,.059)*r*r*(1.-facing);
        paint=mix(vec3(.12,.115,.11),mix(bore,rim,band),fade);
    }
    vec3 albedo=mix(gc_SRGBtoLINEAR(paint),vec3(.76,.83,.89),snow);
#ifdef BLD_NATIVE_LIGHTING
    fragment_color.rgb *= albedo;
#else
    vec3 L=normalize(gc_SunDirToward), V=bldDetailView;
    vec3 H=normalize(L+V);
    float nl=max(dot(N,L),0.0), nv=max(dot(N,V),0.001);
    float rough=mix(gate ? .64 : guardPanel ? .69 : tread ? .91 : pipe ? .49 : (mouth ? .86 : abs(vBldDetailColor.a)),.94,snow);
    float alpha=rough*rough;
    vec3 F=specularReflection(vec3(0.04),vec3(1),max(dot(V,H),0.0));
    vec3 specular=F*visibilityOcclusion(alpha,nl,nv)*microfacetDistribution(alpha,max(dot(N,H),0.0));
    vec3 hemi=mix(vec3(0.31,0.29,0.25),vec3(0.49,0.55,0.63),N.y*0.5+0.5);
    vec3 linearColor=((vec3(1)-F)*albedo/3.141592653589793+specular)*nl*vec3(1.0,0.97,0.92)*8.0;
    linearColor *= 1.0-clamp(gc_sampleRiderShadow(),0.0,1.0);
    if(rz_scene.x>.5){
        bldDetailLinear=linearColor*rzSceneSun()/(vec3(1.0,.97,.92)*8.)+albedo*rzSceneSky(N);
        if(pipe){
            vec3 R=reflect(-V,N);
            float rim=1.-nv;
            // Broad reflection of the sky on a curved, painted surface.
            float openSky=smoothstep(-.55,.6,R.y);
            float facing=max(dot(R,L),0.);
            float broad=facing*facing;
            bldDetailLinear+=rzSceneSky(R)*sheen*
                (.19+1.4*openSky+1.7*rim*rim+.8*broad+5.5*broad*broad*broad*broad);
        }
        bldDetailValid=true;
    }
    linearColor=(linearColor+albedo*hemi)*2.0;
    fragment_color.rgb=gc_LINEARtoSRGB(linearColor/(linearColor+vec3(1)));
#endif
    fragment_color.a=1.0;
}
void PLUG_fragment_end(inout vec4 color){
    if(bldDetailValid)color.rgb=rzSceneDisplay(bldDetailLinear);
    if(vBldDetailColor.a<0.) {
        color.rgb=mix(color.rgb,vec3(1.,.85,.56),rz_daylight.z);
        if (castle_ScreenEmission) color.a=rzPackLight(rz_daylight.z);
    }
}
