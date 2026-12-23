'// Angular upper shade, a two-tone iris and two reflected highlights.' + #10 +
'// Eye coordinates rotate with the real cornea, never with the viewport.' + #10 +
'uniform float rsAnimeFace;' + #10 +
'uniform vec4 raLook;' + #10 +
'vec3 rePigment=vec3(0.);' + #10 +
'vec3 rePaint(vec2 p, vec3 base) {' + #10 +
'    vec2 uv=p*mix(vec2(.83,.885),vec2(.745,.827),raLook.w);' + #10 +
'    float r=length(uv);' + #10 +
'    float aa=clamp(.65*max(length(dFdx(uv)),length(dFdy(uv))),.025,1.3);' + #10 +
'    vec3 ink=vec3(.006,.006,.014);' + #10 +
'    vec3 hue=base/max(.028,max(max(base.x,base.y),base.z));' + #10 +
'    hue=mix(hue,vec3(.04,.44,.74),.13);' + #10 +
'    hue=mix(hue,raLook.rgb,.83*raLook.w);' + #10 +
'    vec3 jewel=hue*mix(vec3(.49,.59,.78),vec3(.88,.81,.94),raLook.w);' + #10 +
'    float halfTone=smoothstep(-.18-aa,.085+aa,-uv.y);' + #10 +
'    float pool=smoothstep(.22-aa,.66+aa,-uv.y);' + #10 +
'    vec3 iris=mix(.16*jewel,.61*jewel,halfTone);' + #10 +
'    iris+=pool*(.37*jewel+vec3(.10,.105,.065));' + #10 +
'    vec2 ray=uv/max(r,.028);' + #10 +
'    float facet=abs(ray.x*(2.*ray.y*ray.y-1.)*3.);' + #10 +
'    iris+=hue*pool*smoothstep(.24,.44,facet)*.117;' + #10 +
'    iris=mix(iris,ink,.96*smoothstep(.77-aa,.89+aa,r));' + #10 +
'    float pupil=length((uv-vec2(0.,.04))*vec2(1.,.79));' + #10 +
'    iris=mix(ink,iris,smoothstep(.42-aa,.46+aa,pupil));' + #10 +
'    float sheen=1.-smoothstep(.085,.15+aa,abs(length(uv*vec2(1.,1.16))-.69));' + #10 +
'    iris+=vec3(.19,.28,.25)*pool*sheen;' + #10 +
'    // The lower iris catches a short crescent and two facets of sky.' + #10 +
'    float crescent=1.-smoothstep(.027,.059+aa,abs(length(uv+vec2(.045,.15))-.55));' + #10 +
'    float flare=max(0.,1.-abs(uv.x+.16)*2.8);' + #10 +
'    iris+=raLook.w*pool*(crescent*vec3(.17,.24,.31)+hue*flare*.21);' + #10 +
'    float glint=1.-smoothstep(.19-aa,.20+aa,length(uv-vec2(-.33,.245)));' + #10 +
'    float fleck=1.-smoothstep(.087-aa,.095+aa,length(uv-vec2(.43,-.315)));' + #10 +
'    vec2 g=abs(uv-vec2(.37,.23));' + #10 +
'    float spark=1.-smoothstep(.118-aa,.139+aa,max(g.x,g.y)+min(g.x,g.y)*3.2);' + #10 +
'    float bright=max(max(glint,fleck*.93),spark*raLook.w);' + #10 +
'    iris=mix(iris,vec3(1.,.992,.962),bright*(1.-smoothstep(.2,.72,aa)));' + #10 +
'    vec3 white=mix(vec3(.94,.89,.815),vec3(.48,.47,.53),smoothstep(.10-aa,.32+aa,uv.y));' + #10 +
'    return mix(iris,white,smoothstep(.97-aa,1.01+aa,r));' + #10 +
'}' + #10 +
'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
'    if(rsAnimeFace>.5){' + #10 +
'        float lit=smoothstep(.085,.52,dot(c.rgb,vec3(.27,.63,.1)));' + #10 +
'        c.rgb=rePigment*mix(.77,1.02,lit);' + #10 +
'    }' + #10 +
'}' + #10 +
''
