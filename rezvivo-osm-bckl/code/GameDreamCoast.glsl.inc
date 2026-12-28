'// Static shore meshes carry their own linear vertex pigments.' + #10 +
'// Work in physical metres so brush marks stay attached as the camera moves.' + #10 +
'uniform float rz_anime;' + #10 +
'uniform float cape_kind;' + #10 +
'// Smooth a lattice in the two directions of the wood fibres. A second'+#10+
'// projection exposes end grain and prevents a line along one world axis.'+#10+
'float capeField(vec2 p){'+#10+
'    vec2 i=floor(p),f=fract(p);'+#10+
'    f=f*f*(3.-2.*f);'+#10+
'    vec4 h=fract((i.x+vec4(0.,1.,0.,1.))*.1031+'+#10+
'                 (i.y+vec4(0.,0.,1.,1.))*.11369);'+#10+
'    h*=h+33.33;'+#10+
'    h=fract(h*(h+h));'+#10+
'    return mix(mix(h.x,h.y,f.x),mix(h.z,h.w,f.x),f.y);'+#10+
'}'+#10+
'float capeGrain(vec3 p){'+#10+
'    vec2 a=vec2(dot(p.xz,vec2(.86,.51)),p.y+.39*p.z);'+#10+
'    vec2 b=vec2(dot(p.xz,vec2(-.51,.86)),p.y-.27*p.x);'+#10+
'    return .57*capeField(a)+.43*capeField(b);'+#10+
'}'+#10+
'void capeFinish(inout vec3 rgb,vec3 p,vec3 n){' + #10 +
'    if(cape_kind<2.5){' + #10 +
'        float plants=step(1.5,cape_kind);' + #10 +
'        vec3 q=mix(vec3(p.x*11.+p.y*.84,p.y*1.52,p.z*13.-p.y*.57),' + #10 +
'                   vec3(6.52,10.32,7.8)*p,plants);' + #10 +
'        vec3 footprint=fwidth(q);' + #10 +
'        float nearBrush=1.-smoothstep(.41,1.43,max(footprint.x,max(footprint.y,footprint.z)));' + #10 +
'        float broad=capeGrain(q);' + #10 +
'        float level=max(footprint.x,max(footprint.y,footprint.z));' + #10 +
'        float hair=(capeGrain(q*2.7+.3)-.5)*(1.-smoothstep(.141,.55,level));' + #10 +
'        float speck=broad+.54*hair+.21;' + #10 +
'        float tint=nearBrush*(smoothstep(.47,1.02,speck)-.43);' + #10 +
'        float groove=(1.-plants)*nearBrush*(1.-smoothstep(.185,.36,broad+.31*hair));' + #10 +
'        rgb*=1.+tint*mix(.52,.32,plants)-.25*groove;' + #10 +
'        if(rz_anime>.5){' + #10 +
'            float tip=smoothstep(.35,.76,n.y+nearBrush*.15*(speck-.5));' + #10 +
'            vec3 leaf=mix(vec3(.29,.64,1.17),vec3(1.41,1.10,.76),tip);' + #10 +
'            vec3 trunk=mix(vec3(.41,.5,.75),vec3(1.34,.99,.67),tip);' + #10 +
'            rgb*=mix(trunk,leaf,plants);' + #10 +
'        }' + #10 +
'    }else if(rz_anime>.5){' + #10 +
'        if(cape_kind<3.5){' + #10 +
'            // The ochre lip of a crag catches light above a blue-grey base.' + #10 +
'            float ledge=smoothstep(.05,.46,n.y+.056*(capeGrain(p*3.1)-.5));' + #10 +
'            rgb*=mix(vec3(.76,.79,.91),vec3(1.24,1.11,.96),ledge);' + #10 +
'        }else{' + #10 +
'            float red=smoothstep(.065,.315,rgb.r-rgb.g);' + #10 +
'            rgb=mix(rgb*vec3(1.038,1.009,.99),rgb*vec3(1.17,.77,.71),red);' + #10 +
'        }' + #10 +
'    }' + #10 +
'}' + #10 +
'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
'    if(rz_anime<.5)return;' + #10 +
'    vec3 w=vec3(.29,.62,.09);' + #10 +
'    float r=dot(c.rgb,w)/max(.028,dot(dream_albedo,w));' + #10 +
'    float ramp=.32+.32*smoothstep(.38,.47,r)+.48*smoothstep(.75,.87,r);' + #10 +
'    vec3 blue=vec3(.69,.80,1.07);' + #10 +
'    vec3 sunlight=vec3(1.08,1.025,.94);' + #10 +
'    vec3 cell=dream_albedo*ramp*mix(blue,sunlight,smoothstep(.39,.75,r));' + #10 +
'    c.rgb=mix(c.rgb,cell,.39*(1.-dream_snow));' + #10 +
'}' + #10 +
''
