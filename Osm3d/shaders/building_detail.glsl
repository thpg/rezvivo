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
    float sheen=0., bevel=0.;
    float snow=vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,N.y) : 0.;
    vec3 paint=vBldDetailColor.rgb;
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
    float rough=mix(pipe ? .49 : (mouth ? .86 : abs(vBldDetailColor.a)),.94,snow);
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
        if (castle_ScreenEmission) color.a=1.-rz_daylight.z;
    }
}
