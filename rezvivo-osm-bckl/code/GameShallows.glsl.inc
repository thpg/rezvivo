'#define RZ_SHOALS' + #10 +
'uniform sampler2D rz_shore_height;' + #10 +
'uniform vec4 rz_shore_map;' + #10 +
'// Distance to the run-up front in bed-height metres. Both reflection' + #10 +
'// requests and the visible pass clip the same part of the beach.' + #10 +
'vec3 rzWaterEdge(vec2 xz,float clock){' + #10 +
'    vec2 uv=(xz-rz_shore_map.xy)*rz_shore_map.zw;' + #10 +
'    if(any(lessThan(uv,vec2(0.))) || any(greaterThan(uv,vec2(1.))))return vec3(1.,0.,0.);' + #10 +
'    float depth=.75-texture2D(rz_shore_height,uv).r*1.50;' + #10 +
'    if(depth>.72)return vec3(1.,0.,0.);' + #10 +
'    float broad=waterNoise(xz*.114+vec2(.052,-.023)*clock);' + #10 +
'    float eddy=waterNoise(xz*.661+vec2(-.085,.134)*clock);' + #10 +
'    float scallop=waterNoise(xz*1.72+vec2(.11,.18)*clock);' + #10 +
'    float wave=.84*clock+dot(xz,vec2(.187,-.129))+3.28*broad;' + #10 +
'    // The highest uprush meets the dry mesh. A low wave uncovers the' + #10 +
'    // real sloping bottom, retaining ground grain, tracks and shadows.' + #10 +
'    float retreat=.125+.079*sin(wave)+.038*sin(.71*clock-4.1*broad)' + #10 +
'        +.099*broad+.086*eddy+.029*scallop;' + #10 +
'    retreat=clamp(retreat,.012,.248)*(1.-smoothstep(.20,.69,depth));' + #10 +
'    if(depth<retreat)discard;' + #10 +
'    return vec3(depth-retreat,broad,eddy);' + #10 +
'}' + #10 +
'void rzShoal(inout vec3 water,vec3 shore,vec2 xz,vec2 surface,vec3 V,float clock,float pixel){' + #10 +
'    if(shore.x>.64)return;' + #10 +
'    float broad=shore.y,eddy=shore.z;' + #10 +
'    float d=max(.0,shore.x+(.040*eddy+.050*surface.y)*smoothstep(0.,.11,shore.x));' + #10 +
'    float visibility=1.-smoothstep(.13,.60,d);' + #10 +
'    float facing=clamp(V.y,0.,1.);' + #10 +
'    vec3 seabed=mix(vec3(.41,.309,.184),vec3(.066,.293,.255),smoothstep(.0,.44,d));' + #10 +
'    seabed*=.93+.26*broad+.23*eddy;' + #10 +
'    water=mix(water,seabed,visibility*(.40+.40*facing));' + #10 +
'    // Short, broken foam fronts run up the depth contours and drain away.' + #10 +
'    float phase=1.38*clock+13.8*d+2.17*broad+1.30*eddy;' + #10 +
'    float runup=.50+.5*sin(phase);' + #10 +
'    float edge=.016+.019*sin(.94*clock+3.1*broad)+.044*eddy;' + #10 +
'    float pulse=smoothstep(.78,.994,runup)*(1.-smoothstep(.06,.47,d));' + #10 +
'    float surf=(1.-smoothstep(.005,.056+.11*pixel,abs(d-edge)))*(.77+.24*runup);' + #10 +
'    float detail=1.-smoothstep(.045,.31,pixel);' + #10 +
'    float lace=0.;' + #10 +
'    if(detail>.002)lace=waterNoise(xz*3.82+surface+vec2(.19,.28)*clock)*detail;' + #10 +
'    float froth=clamp(.65+eddy+.53*broad+lace*1.40,0.,1.);' + #10 +
'    float coverage=max(surf,.72*pulse)*(.26+.74*froth);' + #10 +
'    float aa=1.-smoothstep(.16,1.52,pixel);' + #10 +
'    water=mix(water,vec3(.87,.914,.91),coverage*aa);' + #10 +
'}' + #10 +
''
