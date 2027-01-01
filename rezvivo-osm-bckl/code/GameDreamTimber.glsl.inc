const
  DREAM_TIMBER_VS: AnsiString =
    'attribute vec4 dreamPlank;'+#10+
    'varying vec4 dream_plank;'+#10+
    'varying vec3 dream_wood_seed;'+#10+
    'void PLUG_vertex_object_space(const in vec4 vertex_object, inout vec3 normal_object) {'+#10+
    '    dream_plank = dreamPlank;'+#10+
    '    vec2 start = floor((vertex_object.xz - dreamPlank.xy) * 100.0 + 0.5);'+#10+
    '    vec3 n = fract(start.xyx * vec3(0.1031,0.11369,0.13787));'+#10+
    '    n += dot(n,n.yzx + 19.19);'+#10+
    '    dream_wood_seed = fract((n.xxy+n.yzz)*n.zyx);'+#10+
    '}'+#10;
  DREAM_TIMBER_FS: AnsiString =
    'varying vec4 dream_plank;'+#10+
    'varying vec3 dream_wood_seed;'+#10+
    'float timberHash(vec2 x) {'+#10+
    '    vec3 p = fract(vec3(x.xyx)*vec3(.1031,.11369,.13787));'+#10+
    '    p += dot(p,p.yzx+19.19);'+#10+
    '    return fract((p.x+p.y)*p.z);'+#10+
    '}'+#10+
    'float timberNoise(vec2 x) {'+#10+
    '    vec2 i = floor(x), t = fract(x);'+#10+
    '    t = t*t*(3.-2.*t);'+#10+
    '    return mix(mix(timberHash(i),timberHash(i+vec2(1.,0.)),t.x),'+#10+
    '               mix(timberHash(i+vec2(0.,1.)),timberHash(i+vec2(1.)),t.x),t.y);'+#10+
    '}'+#10+
    'void timberFinish(inout vec3 rgb) {'+#10+
    '    vec2 q = dream_plank.xy, sizeM = dream_plank.zw;'+#10+
    '    vec2 px = max(fwidth(q), vec2(.0001));'+#10+
    '    float pixel = max(px.x,px.y*.07);'+#10+
    '    if (sizeM.x<.01) return;'+#10+
    '    vec3 k = dream_wood_seed;'+#10+
    '    vec2 edge = min(q,sizeM-q);'+#10+
    '    // A sawn face weathers to silver unevenly. Keep low-frequency'+#10+
    '    // discolouration when the fast growth rings become subpixel.'+#10+
    '    vec2 coord = q + 8.0*k.xz;'+#10+
    '    float weather = timberNoise(coord*vec2(8.7,1.56));'+#10+
    '    float belt = timberNoise(coord*vec2(34.,2.8));'+#10+
    '    float warm = .54*k.y+.27*weather+.19*belt;'+#10+
    '    float fade = 1.-smoothstep(.028,.125,pixel);'+#10+
    '    float whole = 1.-smoothstep(.33,.9,px.x/sizeM.x);'+#10+
    '    float grey = smoothstep(.22,.82,1.-warm);'+#10+
    '    vec3 base = mix(vec3(.318,.210,.121),rgb,.28);'+#10+
    '    base = mix(base,vec3(.241,.215,.193),.81*grey);'+#10+
    '    float tone = .836+(.38*(k.x-.5)+.244*(weather-.5))*whole+.21*(belt-.5)*fade;'+#10+
    '    // The projected thickness of a seam changes independently along each'+#10+
    '    // board axis, especially in grazing views down the deck.'+#10+
    '    vec2 t = vec2(.0023,.0027);'+#10+
    '    vec2 coverage = clamp((t-edge)/px+.5,0.,1.) -'+#10+
    '                    clamp((-t-edge)/px+.5,0.,1.);'+#10+
    '    coverage = mix(coverage,2.*t/sizeM,smoothstep(.35,.8,px/sizeM));'+#10+
    '    vec2 bevel = 1.-smoothstep(vec2(.0015),vec2(.007)+.20*px,edge);'+#10+
    '    bevel *= 1.-smoothstep(vec2(.002),vec2(.017),px);'+#10+
    '    float end = 1.-smoothstep(.004,.045+.083*weather,edge.y);'+#10+
    '    float lip = 1.-smoothstep(.0,.014+.016*belt,edge.x);'+#10+
    '    tone *= 1.-end*(.14+.09*k.z)-.155*lip*fade;'+#10+
    '    tone += .13*max(bevel.x,bevel.y)-.77*max(coverage.x,coverage.y);'+#10+
    '    if(fade>0.) {'+#10+
    '        // The knot deflects the fibres around a small eccentric core.'+#10+
    '        vec2 d = q-sizeM*(.145+.71*k.yz);'+#10+
    '        vec2 axis = vec2(d.x+.06*d.y,.54*d.y);'+#10+
    '        float knot = length(axis);'+#10+
    '        float hasKnot = smoothstep(.19,.62,fract(k.z*7.31));'+#10+
    '        float radial = (1.-smoothstep(.004,.092,knot))*hasKnot;'+#10+
    '        float u = q.x+(.0027+.004*k.z)*sin(q.y*5.+15.*k.x)'+#10+
    '                    + .010*(weather-.5) - .018*radial*axis.x/max(knot,.020);'+#10+
    '        float grain = timberNoise(vec2(u*109.,q.y*3.1)+k.xz*32.);'+#10+
    '        float arc = (u*479.+4.7*grain+1.6*weather);'+#10+
    '        float streak = .5+.5*cos(arc);'+#10+
    '        float fine = 1.-smoothstep(.0012,.006,pixel);'+#10+
    '        float rings = 1.-smoothstep(.002,.013,pixel);'+#10+
    '        float thread = timberNoise(vec2(u*372.,q.y*11.)+k.zy*51.);'+#10+
    '        tone += (grain-.5)*.406*(1.-smoothstep(.006,.026,pixel))'+#10+
    '              + (streak*streak-.375)*.17*rings + (thread-.50)*.29*fine;'+#10+
    '        float fw = max(px.x,px.y);'+#10+
    '        float heart = 1.-smoothstep(.008,.025,knot+.006*(grain-.5));'+#10+
    '        float band = .5+.5*sin(610.*knot+2.3*grain);'+#10+
    '        tone -= radial*(.18+heart*.36+band*band*.28*rings)*(1.-smoothstep(.009,.051,fw));'+#10+
    '        // Fine drying checks follow a fibre from the cut end rather'+#10+
    '        // than crossing a board joint. Integrate their width over a pixel.'+#10+
    '        float split = abs(u-sizeM.x*(.16+.68*fract(k.z*4.74+step(q.y,.5*sizeM.y)*.45)));'+#10+
    '        float crack = 1.-smoothstep(.001,.0018+.63*pixel,split);'+#10+
    '        tone -= .55*crack*(1.-smoothstep(.004,.03+.215*belt,edge.y))*min(1.,.0024/pixel);'+#10+
    '        // Recessed galvanized fixings leave a grey stain around the head.'+#10+
    '        vec2 pin = edge-vec2(.037,.061)-.008*(k.xy-.5);'+#10+
    '        float head = length(pin);'+#10+
    '        float nail = (1.-smoothstep(.004-.52*fw,.006+.52*fw,head))*(1.-smoothstep(.005,.022,fw));'+#10+
    '        float stain = 1.-smoothstep(.003,.018,length(pin*vec2(1.3,.73)));'+#10+
    '        tone -= .19*stain*fade + (.48-.19*fine*smoothstep(-.003,.003,pin.y))*nail;'+#10+
    '    }'+#10+
    '    rgb = base*max(.11,tone);'+#10+
    '}'+#10;
