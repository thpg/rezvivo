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
    '    vec2 coord = q + 8.0*k.xz;'+#10+
    '    float weather = timberNoise(coord*vec2(9.,1.3));'+#10+
    '    float belt = timberNoise(coord*vec2(28.,2.8));'+#10+
    '    float warm = .50*k.y+.27*weather+.23*belt;'+#10+
    '    float tone = .86+.16*k.x+.085*(weather-.5)+.07*(belt-.5);'+#10+
    '    vec3 average = vec3(.353,.279,.211);'+#10+
    '    vec3 base = mix(average,rgb,.46);'+#10+
    '    base = mix(base,vec3(dot(base,vec3(.26,.64,.10))),.43*(1.-warm));'+#10+
    '    // The projected thickness of a seam changes independently along each'+#10+
    '    // board axis, especially in grazing views down the deck.'+#10+
    '    vec2 t = vec2(.0021,.0026);'+#10+
    '    vec2 coverage = clamp((t-edge)/px+.5,0.,1.) -'+#10+
    '                    clamp((-t-edge)/px+.5,0.,1.);'+#10+
    '    coverage = mix(coverage,2.*t/sizeM,smoothstep(.35,.8,px/sizeM));'+#10+
    '    vec2 bevel = 1.-smoothstep(vec2(.0015),vec2(.007)+.20*px,edge);'+#10+
    '    bevel *= 1.-smoothstep(vec2(.002),vec2(.017),px);'+#10+
    '    tone += .13*max(bevel.x,bevel.y)-.77*max(coverage.x,coverage.y);'+#10+
    '    if(pixel<.085) {'+#10+
    '        vec2 d = q-sizeM*(.17+.66*k.yz);'+#10+
    '        float knot = length(d*vec2(1.,.51));'+#10+
    '        float radial = (1.-smoothstep(.006,.069,knot))*smoothstep(.33,.78,k.z);'+#10+
    '        float u = q.x+(.0027+.004*k.z)*sin(q.y*5.+15.*k.x)'+#10+
    '                    + .009*(weather-.5) + .032*radial*d.x/max(knot,.012);'+#10+
    '        float grain = timberNoise(vec2(u*148.,q.y*4.)+k.xz*32.);'+#10+
    '        float thread = timberNoise(vec2(u*360.,q.y*8.)+k.zy*51.);'+#10+
    '        float growth = sin(u*380.+11.*grain+1.5*thread);'+#10+
    '        float fibre = (grain-.5)*.24 + growth*.038;'+#10+
    '        tone += fibre*(1.-smoothstep(.002,.013,pixel))'+#10+
    '              + (thread-.50)*.16*(1.-smoothstep(.001,.006,pixel))'+#10+
    '              - radial*(.14+.24*(1.-smoothstep(.003,.019,knot)))*(1.-smoothstep(.009,.051,pixel));'+#10+
    '        float head = length(edge-vec2(.038,.061));'+#10+
    '        float fw = max(px.x,px.y);'+#10+
    '        float nail = (1.-smoothstep(.004-.52*fw,.006+.52*fw,head))*(1.-smoothstep(.005,.022,fw));'+#10+
    '        tone -= .55*nail;'+#10+
    '    }'+#10+
    '    rgb = base*max(.11,tone);'+#10+
    '}'+#10;
