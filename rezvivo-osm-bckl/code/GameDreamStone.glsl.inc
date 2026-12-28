const
  DREAM_STONE_VS: AnsiString =
    'attribute vec2 dreamPanel;'+#10+
    'varying vec2 dream_panel;'+#10+
    'void PLUG_vertex_object_space(const in vec4 vertex_object, inout vec3 normal_object) {'+#10+
    '    dream_panel=dreamPanel;'+#10+
    '}'+#10;
  DREAM_STONE_FS: AnsiString =
    'uniform sampler2D dream_rock;'+#10+
    '#ifdef DREAM_PANEL'+#10+
    'varying vec2 dream_panel;'+#10+
    '#else'+#10+
    'uniform float dream_beds;'+#10+
    'float dreamLayer(float x) {'+#10+
    '    float k=floor(x);'+#10+
    '    vec2 h=fract(vec2(k,k+1.)*.1031);'+#10+
    '    h*=h+33.33;'+#10+
    '    return mix(fract(h.x*h.x),fract(h.y*h.y),smoothstep(.0,1.,fract(x)));'+#10+
    '}'+#10+
    '#endif'+#10+
    ''+#10+
    '// The same physical coordinates on either side of mesh and tile borders.'+#10+
    '// Three projections keep the grain on steep faces and on ledges. Mipmaps'+#10+
    '// and filtered strata avoid shimmering in the distance or at grazing angles.'+#10+
    'vec3 dreamStone(vec3 p,vec3 n) {'+#10+
    '    vec3 w=n*n;'+#10+
    '    w=w*w;'+#10+
    '    w/=max(dot(w,vec3(1.)),.001);'+#10+
    '    vec3 uv=p*vec3(.132,.223,.132);'+#10+
    '    vec2 st=mat2(.8,-.6,.6,.8)*uv.xz;'+#10+
    '    float grain=dot(w,vec3(texture2D(dream_rock,uv.zy).g,'+#10+
    '                           texture2D(dream_rock,st).g,'+#10+
    '                           texture2D(dream_rock,uv.xy).g));'+#10+
    '    float crack=clamp((grain-.295)*2.65,-.50,.35);'+#10+
    '#ifdef DREAM_PANEL'+#10+
    '    vec2 v=dream_panel;'+#10+
    '    float edge=min(v.x,1.-v.x);'+#10+
    '    vec2 width=clamp(fwidth(v),vec2(.0001),vec2(.35));'+#10+
    '    float joints=(1.-smoothstep(.002,.006+width.x,edge))*min(1.,.008/width.x);'+#10+
    '    float chamfer=(1.-smoothstep(.01,.026+width.y,1.-v.y))*min(1.,.05/width.y);'+#10+
    '    float drip=smoothstep(.04,.40,v.y+.13*crack);'+#10+
    '    float groove=(1.-smoothstep(.005,.012+width.y,abs(v.y-.84)))*min(1.,.018/width.y);'+#10+
    '    float layer=(.72+.28*drip+.27*chamfer-.54*joints-.34*groove);'+#10+
    '    float detail=texture2D(dream_rock,vec2(p.x*.62+p.z*.48,p.y*.73)).r;'+#10+
    '    return vec3(layer*(.92+.40*crack+.82*(detail-.28)));'+#10+
    '#else'+#10+
    '    // Rounded rocks have a coarser fracture and weathered face than'+#10+
    '    // cut masonry. Tilt a seam in world space so it wraps the shoulders.'+#10+
    '    if(dream_beds<-.5){'+#10+
    '        vec3 fine=uv*4.44+vec3(.217,.641,.731);'+#10+
    '        float grit=dot(w,vec3(texture2D(dream_rock,fine.zy).g,'+#10+
    '                              texture2D(dream_rock,fine.xz).g,'+#10+
    '                              texture2D(dream_rock,fine.xy).g))-.295;'+#10+
    '        float strata=dot(p,vec3(.46,2.38,-.76))+crack*.27+grit*.74;'+#10+
    '        float a=dreamLayer(strata),b=dreamLayer(strata*5.21);'+#10+
    '        float px=max(fwidth(strata),.0001);'+#10+
    '        float lens=(1.-smoothstep(.028,.057+px,abs(fract(strata)-.5)))*'+#10+
    '                   (1.-smoothstep(.074,.36,px))*smoothstep(.37,.84,a);'+#10+
    '        float coat=smoothstep(.22,.91,n.y+.49*crack+grit*1.63+.32*b);'+#10+
    '        float lichen=coat*smoothstep(.033,.134,grit+crack*.11+.08*(a-.5));'+#10+
    '        vec3 earth=mix(vec3(.701,.738,.826),vec3(1.05,1.,.905),a);'+#10+
    '        earth*=1.+.139*(b-.5)*(1.-smoothstep(.063,.25,px));'+#10+
    '        earth=mix(earth,vec3(1.063,1.15,.793),.76*lichen);'+#10+
    '        return (earth+vec3(.26,.256,.237)*lens)*clamp(.97+crack+.93*grit,.42,1.47);'+#10+
    '    }'+#10+
    '    if(dream_beds<.5) return vec3(.90+crack*.70);'+#10+
    '    vec2 q=mat2(.81,-.59,.59,.81)*p.xz;'+#10+
    '    float drift=texture2D(dream_rock,q*.006+vec2(.27,.12)).g-.295;'+#10+
    '    float stain=texture2D(dream_rock,q*.034+vec2(.75,.31)).g-.295;'+#10+
    '    float rise=p.y+dot(q,vec2(.021,-.014))+.88*sin(dot(q,vec2(.014,.019)))+drift*1.12;'+#10+
    '    float bed=rise+.19*stain;'+#10+
    '    float px=max(fwidth(bed),.0001);'+#10+
    '    float shelves=dreamLayer(bed*.20);'+#10+
    '    float ripple=(dreamLayer(bed*1.26)-.5)*(1.-smoothstep(.12,.74,px));'+#10+
    '    float veins=(dreamLayer(bed*5.4)-.5)*(1.-smoothstep(.019,.14,px));'+#10+
    '    float dust=smoothstep(.72,.99,n.y+.16*drift+.09*stain);'+#10+
    '    float band=mix(.16,.88,shelves)+.25*ripple;'+#10+
    '    vec3 rock=mix(vec3(.59,.43,.365),vec3(.99,1.005,1.075),band);'+#10+
    '    rock+=vec3(.16,.27,.39)*smoothstep(.73,.96,band);'+#10+
    '    rock*=.93+.37*ripple+.28*veins;'+#10+
    '    vec3 cap=vec3(.84,.89,.965)*(.88+.57*drift+.44*stain);'+#10+
    '    return mix(rock,cap,dust)*clamp(1.+crack+.52*stain+.62*drift,.39,1.42);'+#10+
    '#endif'+#10+
    '}'+#10;
