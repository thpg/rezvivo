{ Generated from building_detail.glsl by tools/embed_building_shaders.py. }
  'uniform vec4 rz_daylight;' + #10 +
  'uniform bool castle_ScreenEmission;' + #10 +
  'varying vec4 vBldDetailColor;' + #10 +
  'varying vec3 vBldDetailNormal;' + #10 +
  'varying vec3 vBldShadowPosition;' + #10 +
  '#ifndef GC_SUN_DIR_UNIFORM' + #10 +
  '#define GC_SUN_DIR_UNIFORM' + #10 +
  'uniform vec3 gc_SunDirToward;' + #10 +
  '#endif' + #10 +
  'vec3 direction_world_to_eye_space(vec3 d);' + #10 +
  'vec3 direction_eye_to_world_space(vec3 d);' + #10 +
  'vec4 position_eye_to_world_space(vec4 p);' + #10 +
  'vec3 bldDetailView;' + #10 +
  'vec3 bldDetailLinear;bool bldDetailValid=false;' + #10 +
  'void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)' + #10 +
  '{' + #10 +
  '    bldDetailView = normalize(direction_eye_to_world_space(-vertex_eye.xyz));' + #10 +
  '#ifndef BLD_NATIVE_LIGHTING' + #10 +
  '    gc_riderPosition = position_eye_to_world_space(vertex_eye).xyz;' + #10 +
  '    gc_riderRelativePosition = vBldShadowPosition +' + #10 +
  '                              normalize(vBldDetailNormal)*0.025;' + #10 +
  '#endif' + #10 +
  '    normal_eye = normalize(direction_world_to_eye_space(vBldDetailNormal));' + #10 +
  '}' + #10 +
  '// The axial coordinate belongs to the pipe. It stays put across tile' + #10 +
  '// rebases and the change in slope at the elbow. Both edges of the sheet' + #10 +
  '// metal bands are filtered before they become narrower than a pixel.' + #10 +
  'float bldSheetEdge(float d,float w,float aa)' + #10 +
  '{' + #10 +
  '    return (1.-smoothstep(max(0.,w-aa),w+aa,abs(d)))*min(1.,w/aa);' + #10 +
  '}' + #10 +
  'float bldStepGrain(vec2 cell)' + #10 +
  '{' + #10 +
  '    vec3 h=fract(cell.xyx*vec3(.1031,.1030,.0973));' + #10 +
  '    h+=dot(h,h.yzx+33.33);' + #10 +
  '    return fract((h.x+h.y)*h.z);' + #10 +
  '}' + #10 +
  'float bldStepNoise(vec2 p)' + #10 +
  '{' + #10 +
  '    vec2 i=floor(p), q=fract(p);' + #10 +
  '    q=q*q*(3.-2.*q);' + #10 +
  '    return mix(mix(bldStepGrain(i),bldStepGrain(i+vec2(1.,0.)),q.x),' + #10 +
  '               mix(bldStepGrain(i+vec2(0.,1.)),bldStepGrain(i+vec2(1.)),q.x),q.y);' + #10 +
  '}' + #10 +
  '// Centred joints, weathering and a rounded contact edge on each slab.' + #10 +
  '// Widths are metres in the tread frame and do not drift on map recentering.' + #10 +
  'vec3 bldConcreteStep(vec3 surface, vec3 N, float aa)' + #10 +
  '{' + #10 +
  '    vec2 p=surface.xy;' + #10 +
  '    float r=surface.z;' + #10 +
  '    bool top=N.y>.55;' + #10 +
  '    float edge=min(abs(p.y),max(0.,r-abs(p.x)));' + #10 +
  '    float joints=0.;' + #10 +
  '    float wear=1.-smoothstep(.0,.13,edge);' + #10 +
  '    float detail=1.-smoothstep(.015,.074,aa);' + #10 +
  '    float tone=.474+.03*wear;' + #10 +
  '    if (top) {' + #10 +
  '        float width=2.*r/max(2.,floor(r*3.4+.5));' + #10 +
  '        vec2 spacing=vec2(width,.58);' + #10 +
  '        vec2 v=vec2(r+p.x,p.y);' + #10 +
  '        vec2 d=abs(fract(v/spacing+.5)-.5)*spacing;' + #10 +
  '        float seam=min(d.x,d.y);' + #10 +
  '        float tile=bldStepGrain(floor(v/spacing)+floor(vec2(r*18.,6.)));' + #10 +
  '        joints=bldSheetEdge(seam,.004,aa);' + #10 +
  '        tone+=detail*((tile-.5)*.045-.085*bldSheetEdge(seam,.012,aa)' + #10 +
  '                  +.045*bldSheetEdge(seam-.012,.004,aa));' + #10 +
  '    } else {' + #10 +
  '        tone-=.087*smoothstep(.03,.16,abs(p.y));' + #10 +
  '    }' + #10 +
  '    p+=vec2(.79,2.38)*floor(r*61.);' + #10 +
  '    float stone=bldStepNoise(7.5*p);' + #10 +
  '    float grain=0.;' + #10 +
  '    if (aa<.042) {' + #10 +
  '        float fine=bldStepNoise(208.*p);' + #10 +
  '        grain=(fine-.5)*.109*(1.-smoothstep(.002,.008,aa));' + #10 +
  '        grain+=(bldStepNoise(p*54.)-.5)*.076*(1.-smoothstep(.008,.035,aa));' + #10 +
  '    }' + #10 +
  '    tone+=(stone-.5)*.082+grain;' + #10 +
  '    tone+=detail*(.092*bldSheetEdge(edge-.009,.005,aa)-.09*bldSheetEdge(edge,.004,aa));' + #10 +
  '    tone-=.165*joints;' + #10 +
  '    return tone*mix(vec3(1.,.992,.957),vec3(.85,.793,.672),wear*(.87-.67*stone));' + #10 +
  '}' + #10 +
  'vec3 bldYardGate(vec3 pos,float filterWidth) {' + #10 +
  '    // All four corners use a common finish and door size. Interpolation' + #10 +
  '    // noise must never move a painted panel between colours.' + #10 +
  '    float info=floor(pos.z+.5);' + #10 +
  '    float style=floor(info/2048.);' + #10 +
  '    float halfWidth=mod(floor(info/8.),256.)*.01;' + #10 +
  '    float height=2.1+mod(info,8.)*.05;' + #10 +
  '    float dy=height-pos.y;' + #10 +
  '    float x=abs(pos.x),y=pos.y;' + #10 +
  '    float px=max(.003,.5*filterWidth);' + #10 +
  '    float closeUp=1.-smoothstep(.028,.12,px);' + #10 +
  '    float edge=min(halfWidth-x,dy);' + #10 +
  '    float reveal=smoothstep(.061-px,.061+px,edge);' + #10 +
  '    float splash=1.-smoothstep(.01,.65,y);' + #10 +
  '    float centre=bldSheetEdge(x,.014,px);' + #10 +
  '    float overlap=bldSheetEdge(pos.x-.034,.026,px);' + #10 +
  '    float kick=bldSheetEdge(y-.228,.027,px);' + #10 +
  '    float jamb=bldSheetEdge(edge-.06,.011,px);' + #10 +
  '    float vertical=bldSheetEdge(x-halfWidth+.13,.023,px);' + #10 +
  '    float fold=abs(fract(x/.126+.5)-.5)*.126;' + #10 +
  '    float seam=bldSheetEdge(fold,.009,px);' + #10 +
  '    float bevel=bldSheetEdge(fold-.012,.009,px);' + #10 +
  '    float hue=fract(style*.6031);' + #10 +
  '    float grey=fract(style*.7997);' + #10 +
  '    vec3 steel=mix(vec3(.251,.258,.25),vec3(.439,.443,.429),grey);' + #10 +
  '    if(hue<.24) steel=mix(vec3(.173,.218,.232),vec3(.32,.378,.391),grey);' + #10 +
  '    else if(hue>.78) steel=mix(vec3(.255,.18,.155),vec3(.39,.284,.221),grey);' + #10 +
  '    else if(hue>.58) steel=mix(vec3(.187,.235,.223),vec3(.301,.365,.316),grey);' + #10 +
  '    float locked=bldStepGrain(vec2(style,.641));' + #10 +
  '    vec3 surround=steel*.57;' + #10 +
  '    float lug=bldSheetEdge(x-halfWidth+.096,.024,px);' + #10 +
  '    float hinge=lug*max(bldSheetEdge(y-.404,.125,px),bldSheetEdge(dy-.381,.125,px));' + #10 +
  '    float clasp=bldSheetEdge(pos.x+.025,.112,px)*bldSheetEdge(y-1.024,.077,px);' + #10 +
  '    float bar=bldSheetEdge(pos.x-.082,.103,px)*bldSheetEdge(y-1.018,.014,px);' + #10 +
  '    float wet=bldStepNoise(vec2(pos.x*3.1+style,pos.y*1.41));' + #10 +
  '    float grain=0.,scale=1.-smoothstep(.007,.03,px);' + #10 +
  '    float run=bldStepNoise(vec2(31.*pos.x+style,pos.y*3.41));' + #10 +
  '    if(scale>.01) grain=bldStepNoise(vec2(112.*pos.x+style,pos.y*125.))-.5;' + #10 +
  '    steel*=1.-.4*(1.-smoothstep(.064,.144,edge))-.14*splash-.095*vertical;' + #10 +
  '    steel*=1.-.59*centre-.125*kick+.125*overlap+.123*(wet-.48);' + #10 +
  '    steel*=1.+closeUp*.082*(run-.5)+scale*.116*grain-.068*step(0.,pos.x)*locked;' + #10 +
  '    if(locked<.55) steel*=1.+closeUp*(.11*bevel-.17*seam);' + #10 +
  '    else {' + #10 +
  '        float pressed=abs(pos.x)-.5*halfWidth;' + #10 +
  '        vec2 rim=vec2(halfWidth*.411-abs(pressed),.46-abs(mod(y+.05,1.015)-.502));' + #10 +
  '        float d=min(rim.x,rim.y);' + #10 +
  '        float weld=1.-smoothstep(.086,.145,abs(d));' + #10 +
  '        steel*=1.+closeUp*(.044*bldSheetEdge(d+.015,.008,px)-.095*bldSheetEdge(d,.011,px)-.038*weld);' + #10 +
  '    }' + #10 +
  '    // A minority have a pedestrian wicket in one leaf.' + #10 +
  '    if(hue>.74 && halfWidth>1.31) {' + #10 +
  '        float w=min(.428-abs(pos.x+.746),min(y-.176,2.095-y));' + #10 +
  '        float inset=smoothstep(.005,.056,w);' + #10 +
  '        steel*=1.-.11*inset-.67*bldSheetEdge(w,.012,px)+.19*bldSheetEdge(w-.041,.022,px);' + #10 +
  '        float knob=bldSheetEdge(pos.x+.393,.029,px)*bldSheetEdge(y-1.042,.088,px);' + #10 +
  '        steel=mix(steel,vec3(.09),knob);' + #10 +
  '        bar=max(bar,bldSheetEdge(pos.x+.452,.085,px)*bldSheetEdge(y-1.072,.013,px));' + #10 +
  '    }' + #10 +
  '    float rust=1.-smoothstep(.015,.116,(y-.082*run)*(.67+wet));' + #10 +
  '    rust+=max(lug,centre)*.29*run;' + #10 +
  '    steel=mix(steel,vec3(.214,.121,.077),clamp(rust,0.,.85)*(.24+.63*locked));' + #10 +
  '    float head=bldSheetEdge(y-1.022,.03,px)*bldSheetEdge(pos.x+.021,.022,px);' + #10 +
  '    float shadow=bldSheetEdge(pos.x-.091,.122,px)*bldSheetEdge(y-.995,.02,px);' + #10 +
  '    steel*=1.-.37*shadow;' + #10 +
  '    steel=mix(steel,vec3(.109,.112,.116)*(.65+.44*run),clasp);' + #10 +
  '    steel+=vec3(.27,.255,.24)*(bar+.57*hinge+.28*head);' + #10 +
  '    return mix(surround,steel,reveal)*(1.-.46*jamb);' + #10 +
  '}' + #10 +
  'void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal)' + #10 +
  '{' + #10 +
  '    vec3 N=normalize(vBldDetailNormal);' + #10 +
  '    float axial=vBldDetailColor.a-2.;' + #10 +
  '    bool pipe=axial>=-.01;' + #10 +
  '    bool mouth=abs(vBldDetailColor.a-1.5)<.01;' + #10 +
  '    vec2 uv=2.*vBldDetailColor.rg-1.;' + #10 +
  '    vec2 footprint=fwidth(uv);' + #10 +
  '    float filterWidth=max(.006,.56*max(footprint.x,footprint.y));' + #10 +
  '    float aa=max(.00065,.56*fwidth(axial));' + #10 +
  '    bool tread=abs(vBldDetailColor.a-1.25)<.01;' + #10 +
  '    float sheen=0., bevel=0.;' + #10 +
  '    float snow=vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,N.y) : 0.;' + #10 +
  '    vec3 paint=vBldDetailColor.rgb;' + #10 +
  '    bool guardPanel=abs(vBldDetailColor.a-1.125)<.01;' + #10 +
  '    bool gate=abs(vBldDetailColor.a-1.375)<.01;' + #10 +
  '    if(gate)paint=bldYardGate(paint,filterWidth);' + #10 +
  '    if(tread)paint=bldConcreteStep(paint,N,.5*filterWidth);' + #10 +
  '    if(guardPanel) {' + #10 +
  '        vec2 p=paint.xy;' + #10 +
  '        // Adjacent fragments can interpolate an integral tag on opposite' + #10 +
  '        // sides of a palette boundary. Quantise before taking a remainder.' + #10 +
  '        float id=floor(paint.z+.5);' + #10 +
  '        float edge=min(p.y,.73-p.y);' + #10 +
  '        float px=.5*filterWidth;' + #10 +
  '        float close=1.-smoothstep(.017,.07,px);' + #10 +
  '        float rib=abs(fract(p.x/.092+.5)-.5)*.092;' + #10 +
  '        float panel=abs(fract(p.x/.92+.5)-.5)*.92;' + #10 +
  '        float rain=bldStepNoise(vec2(p.x*11.+id,p.y*1.72));' + #10 +
  '        float shade=1.-.24*(1.-smoothstep(0.,.042+px,edge));' + #10 +
  '        shade+=close*(.052*bldSheetEdge(rib-.014,.009,px)' + #10 +
  '                 -.09*bldSheetEdge(rib,.009,px)-.13*bldSheetEdge(panel,.004,px));' + #10 +
  '        shade+=.047*(rain-.5)-.06*(1.-smoothstep(0.,.24,p.y));' + #10 +
  '        vec3 coat=mix(vec3(.39,.46,.48),vec3(.69,.66,.58),fract(id*.692+.14));' + #10 +
  '        if(mod(id,4.)<.5)coat=vec3(.61,.645,.605);' + #10 +
  '        paint=coat*shade;' + #10 +
  '    }' + #10 +
  '    if(pipe) {' + #10 +
  '        float strap=(fract((axial-.391)/1.94+.5)-.5)*1.94;' + #10 +
  '        float collar=bldSheetEdge(strap,.017,aa);' + #10 +
  '        float seam=min(abs(axial-.2696),abs(axial-.296));' + #10 +
  '        float line=bldSheetEdge(min(abs(abs(strap)-.017),seam),.0025,aa);' + #10 +
  '        float lip=bldSheetEdge(axial,.003,aa);' + #10 +
  '        bevel=bldSheetEdge(min(abs(abs(strap+.002)-.015),abs(seam-.004)),.0013,aa);' + #10 +
  '        vec3 spot=fract(floor(vec3(N.xz*17.,axial*226.))*vec3(.1031,.1137,.0973));' + #10 +
  '        spot+=dot(spot,spot.yzx+31.72);' + #10 +
  '        float fleck=fract((spot.x+spot.y)*spot.z);' + #10 +
  '        float grit=(.082*(fleck-.5)+.28*smoothstep(.983,1.,fleck))*' + #10 +
  '                   (1.-smoothstep(.0008,.0038,aa));' + #10 +
  '        paint=paint*(1.31-.26*collar-.55*line+grit)+vec3(.16*bevel);' + #10 +
  '        paint=mix(paint,vec3(.55,.38,.245),.85*lip);' + #10 +
  '        sheen=(1.-snow)*(.055+.042*collar+.05*bevel)*(1.-.86*line);' + #10 +
  '    }' + #10 +
  '    if(mouth){' + #10 +
  '        // Recessed opening and a painted lip on the oblique cut. Keep it' + #10 +
  '        // dark when it is too small to resolve the metal edge separately.' + #10 +
  '        float r=length(uv);' + #10 +
  '        float band=smoothstep(.818-filterWidth,.842+filterWidth,r);' + #10 +
  '        float wear=smoothstep(.845-filterWidth,.889+filterWidth,r);' + #10 +
  '        float fade=1.-smoothstep(.085,.35,filterWidth);' + #10 +
  '        float facing=clamp(.5+.43*uv.y-.18*uv.x,0.,1.);' + #10 +
  '        vec3 rim=mix(vec3(.58,.47,.33),vec3(.31,.305,.30),wear)*(.58+.62*facing);' + #10 +
  '        vec3 bore=vec3(.102,.095,.086)+vec3(.098,.081,.059)*r*r*(1.-facing);' + #10 +
  '        paint=mix(vec3(.12,.115,.11),mix(bore,rim,band),fade);' + #10 +
  '    }' + #10 +
  '    vec3 albedo=mix(gc_SRGBtoLINEAR(paint),vec3(.76,.83,.89),snow);' + #10 +
  '#ifdef BLD_NATIVE_LIGHTING' + #10 +
  '    fragment_color.rgb *= albedo;' + #10 +
  '#else' + #10 +
  '    vec3 L=normalize(gc_SunDirToward), V=bldDetailView;' + #10 +
  '    vec3 H=normalize(L+V);' + #10 +
  '    float nl=max(dot(N,L),0.0), nv=max(dot(N,V),0.001);' + #10 +
  '    float rough=mix(gate ? .64 : guardPanel ? .69 : tread ? .91 : pipe ? .49 : (mouth ? .86 : abs(vBldDetailColor.a)),.94,snow);' + #10 +
  '    float alpha=rough*rough;' + #10 +
  '    vec3 F=specularReflection(vec3(0.04),vec3(1),max(dot(V,H),0.0));' + #10 +
  '    vec3 specular=F*visibilityOcclusion(alpha,nl,nv)*microfacetDistribution(alpha,max(dot(N,H),0.0));' + #10 +
  '    vec3 hemi=mix(vec3(0.31,0.29,0.25),vec3(0.49,0.55,0.63),N.y*0.5+0.5);' + #10 +
  '    vec3 linearColor=((vec3(1)-F)*albedo/3.141592653589793+specular)*nl*vec3(1.0,0.97,0.92)*8.0;' + #10 +
  '    linearColor *= 1.0-clamp(gc_sampleRiderShadow(),0.0,1.0);' + #10 +
  '    if(rz_scene.x>.5){' + #10 +
  '        bldDetailLinear=linearColor*rzSceneSun()/(vec3(1.0,.97,.92)*8.)+albedo*rzSceneSky(N);' + #10 +
  '        if(pipe){' + #10 +
  '            vec3 R=reflect(-V,N);' + #10 +
  '            float rim=1.-nv;' + #10 +
  '            // Broad reflection of the sky on a curved, painted surface.' + #10 +
  '            float openSky=smoothstep(-.55,.6,R.y);' + #10 +
  '            float facing=max(dot(R,L),0.);' + #10 +
  '            float broad=facing*facing;' + #10 +
  '            bldDetailLinear+=rzSceneSky(R)*sheen*' + #10 +
  '                (.19+1.4*openSky+1.7*rim*rim+.8*broad+5.5*broad*broad*broad*broad);' + #10 +
  '        }' + #10 +
  '        bldDetailValid=true;' + #10 +
  '    }' + #10 +
  '    linearColor=(linearColor+albedo*hemi)*2.0;' + #10 +
  '    fragment_color.rgb=gc_LINEARtoSRGB(linearColor/(linearColor+vec3(1)));' + #10 +
  '#endif' + #10 +
  '    fragment_color.a=1.0;' + #10 +
  '}' + #10 +
  'void PLUG_fragment_end(inout vec4 color){' + #10 +
  '    if(bldDetailValid)color.rgb=rzSceneDisplay(bldDetailLinear);' + #10 +
  '    if(vBldDetailColor.a<0.) {' + #10 +
  '        color.rgb=mix(color.rgb,vec3(1.,.85,.56),rz_daylight.z);' + #10 +
  '        if (castle_ScreenEmission) color.a=rzPackLight(rz_daylight.z);' + #10 +
  '    }' + #10 +
  '}' + #10
