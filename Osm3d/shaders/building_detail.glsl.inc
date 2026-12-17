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
  '    float sheen=0., bevel=0.;' + #10 +
  '    float snow=vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,N.y) : 0.;' + #10 +
  '    vec3 paint=vBldDetailColor.rgb;' + #10 +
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
  '    float rough=mix(pipe ? .49 : (mouth ? .86 : abs(vBldDetailColor.a)),.94,snow);' + #10 +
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
  '        if (castle_ScreenEmission) color.a=1.-rz_daylight.z;' + #10 +
  '    }' + #10 +
  '}' + #10
