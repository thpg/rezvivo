'// Angular upper shade, a two-tone iris and two reflected highlights.' + #10 +
'// Eye coordinates rotate with the real cornea, never with the viewport.' + #10 +
'uniform float rsAnimeFace;' + #10 +
'uniform vec4 raLook;' + #10 +
'vec3 rePigment=vec3(0.);' + #10 +
'vec3 rePaint(vec2 p, vec3 base) {' + #10 +
'    // The cornea is enlarged vertically by the portrait morph. Compensate' + #10 +
'    // in iris space so its catchlight and pupil stay round through a turn.' + #10 +
'    vec2 uv=p*mix(vec2(.93,1.09),vec2(.842,1.07),raLook.w);' + #10 +
'    float r=length(uv);' + #10 +
'    float aa=clamp(.65*max(length(dFdx(uv)),length(dFdy(uv))),.025,1.3);' + #10 +
'    vec3 ink=vec3(.004,.006,.014);' + #10 +
'    vec3 hue=base/max(.028,max(max(base.x,base.y),base.z));' + #10 +
'    hue=mix(hue,vec3(.04,.44,.74),.22);' + #10 +
'    hue=mix(hue,raLook.rgb,.83*raLook.w);' + #10 +
'    vec3 jewel=hue*mix(vec3(.48,.52,.73),vec3(.72,.74,.98),raLook.w);' + #10 +
'    float lower=smoothstep(-.13-aa,.25+aa,-uv.y);' + #10 +
'    float pool=smoothstep(.29-aa,.58+aa,-uv.y);' + #10 +
'    vec3 iris=mix(.119*jewel,.43*jewel,lower);' + #10 +
'    vec2 ray=uv/max(r,.028);' + #10 +
'    float facet=abs(ray.x*(2.*ray.y*ray.y-1.)*3.);' + #10 +
'    vec3 gleam=mix(jewel*.77+vec3(.058,.093,.083),' + #10 +
'                   jewel*.28+vec3(.514,.417,.027),raLook.w);' + #10 +
'    iris+=pool*gleam*(.76+.24*smoothstep(.35,.52,facet));' + #10 +
'    iris=mix(iris,ink,smoothstep(.74-aa,.92+aa,r));' + #10 +
'    float pupil=length((uv-vec2(0.,-.015))*vec2(1.,.876));' + #10 +
'    iris=mix(ink,iris,smoothstep(.31-aa,.354+aa,pupil));' + #10 +
'    // A lower crescent, small facets of sky and a warm reflected ground.' + #10 +
'    float crescent=1.-smoothstep(.032,.068+aa,abs(length(uv+vec2(.065,.15))-.55));' + #10 +
'    float flare=max(0.,1.-abs(uv.x+.16)*2.8);' + #10 +
'    iris+=pool*(crescent*vec3(.097,.16,.149)+hue*flare*.12);' + #10 +
'    float rayLight=smoothstep(.30,.62,facet)*(1.-smoothstep(.66,.80,r));' + #10 +
'    iris+=pool*rayLight*mix(vec3(.051,.21,.23),vec3(.41,.236,.043),raLook.w);' + #10 +
'    iris*=1.-.52*smoothstep(.64,.83,r);' + #10 +
'    float glint=1.-smoothstep(.196-aa,.212+aa,length(uv-vec2(-.397,.341)));' + #10 +
'    float fleck=1.-smoothstep(.101-aa,.125+aa,length(uv-vec2(.397,.195)));' + #10 +
'    vec2 g=abs(uv-vec2(.43,-.39));' + #10 +
'    float spark=1.-smoothstep(.139-aa,.153+aa,max(g.x,g.y)+min(g.x,g.y)*3.2);' + #10 +
'    float bright=max(max(glint,fleck*.93),spark*(.6+.4*raLook.w));' + #10 +
'    iris=mix(iris,vec3(1.,.992,.962),bright*(1.-smoothstep(.2,.72,aa)));' + #10 +
'    vec3 white=mix(vec3(.94,.89,.815),vec3(.50,.45,.51),smoothstep(.20-aa,.47+aa,uv.y));' + #10 +
'    return mix(iris,white,smoothstep(.91-aa,.98+aa,r));' + #10 +
'}' + #10 +
'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
'    if(rsAnimeFace>.5){' + #10 +
'        float lit=smoothstep(.085,.52,dot(c.rgb,vec3(.27,.63,.1)));' + #10 +
'        c.rgb=rePigment*mix(.77,1.02,lit);' + #10 +
'    }' + #10 +
'}' + #10 +
''
