'// Distant land behind the cape, evaluated only in the horizon strip.' + #10 +
'// Work on the unit circle instead of an azimuth, avoiding a seam at pi.' + #10 +
'uniform float cape_distant, cape_painted;' + #10 +
'varying vec3 cape_ray;' + #10 +
'float capeRandom(vec2 q){' + #10 +
'    vec3 a=fract(q.xyx*vec3(.1031,.1027,.0973));' + #10 +
'    a+=dot(a,a.yzx+33.33);' + #10 +
'    return fract((a.x+a.y)*a.z);' + #10 +
'}' + #10 +
'float capeNoise(vec2 q){' + #10 +
'    vec2 k=floor(q),p=fract(q);' + #10 +
'    p=p*p*(3.-2.*p);' + #10 +
'    return mix(mix(capeRandom(k),capeRandom(k+vec2(1.,0.)),p.x),' + #10 +
'               mix(capeRandom(k+vec2(0.,1.)),capeRandom(k+vec2(1.)),p.x),p.y);' + #10 +
'}' + #10 +
'void PLUG_fragment_end(inout vec4 c){' + #10 +
'    if(cape_distant<.5 || cape_painted>.5)return;' + #10 +
'    vec3 r=normalize(cape_ray);' + #10 +
'    float aa=max(.00065,fwidth(r.y));' + #10 +
'    if(r.y<-.028||r.y>.21)return;' + #10 +
'    vec2 v=normalize(r.xz);' + #10 +
'    float shelf=1.-smoothstep(.59,.98,dot(v,vec2(.543,.84)));' + #10 +
'    vec2 q=v*6.71;' + #10 +
'    float beds=.55*capeNoise(q)+.26*capeNoise(q*3.71);' + #10 +
'    float coarse=capeNoise(q*9.34);' + #10 +
'    float rock=capeNoise(q*26.);' + #10 +
'    float farH=(.008+.163*beds+.015*coarse+.004*rock)*shelf;' + #10 +
'    float midH=(.065*capeNoise(q*1.537+.7)+.029*beds+.009*rock)*shelf;' + #10 +
'    float nearH=(.018*beds+.028*capeNoise(q*2.351)+.005*coarse)*shelf;' + #10 +
'    float light=dot(c.rgb,vec3(.27,.64,.09));' + #10 +
'    float warm=smoothstep(.03,.34,c.r-c.b);' + #10 +
'    // Each valley fans out from its own crest. Warping the azimuth' + #10 +
'    // breaks up long diagonal hatching at a grazing camera angle.' + #10 +
'    float fold=coarse-.5+.53*(rock-.5);' + #10 +
'    float elev=max(0.,r.y);' + #10 +
'    vec2 down=vec2(-v.y,v.x);' + #10 +
'    vec2 bank=q+down*(elev*(.74+1.23*fold)+.042*fold);' + #10 +
'    float sun=capeNoise(bank*8.14+v*(elev*44.));' + #10 +
'    float face=capeNoise(bank*25.55-v*(elev*63.));' + #10 +
'    float low=capeNoise(q*19.31+vec2(fold,elev*42.));' + #10 +
'    sun=smoothstep(.20,.82,.59*sun+.29*face+.12*rock);' + #10 +
'    vec3 tint=mix(vec3(.48,.641,.78),vec3(.686,.473,.438),warm);' + #10 +
'    vec3 ranges=mix(tint,tint+vec3(.088,.064,.043)*sun,smoothstep(.034,.12,r.y));' + #10 +
'    float between=1.-smoothstep(midH-aa,midH+aa,r.y);' + #10 +
'    float front=1.-smoothstep(nearH-aa,nearH+aa,r.y);' + #10 +
'    ranges=mix(ranges,tint*vec3(.67,.83,.88)+vec3(.092,.083,.051)*sun,between);' + #10 +
'    ranges=mix(ranges,vec3(.248,.410,.487)+vec3(.136,.117,.072)*mix(sun,low,.57),front);' + #10 +
'    float land=1.-smoothstep(farH-aa,farH+aa,r.y);' + #10 +
'    float seaEdge=smoothstep(-.024,.001,r.y);' + #10 +
'    vec3 paint=ranges*(.18+1.07*light);' + #10 +
'    c.rgb=mix(c.rgb,paint,.91*max(land,max(between,front))*seaEdge*smoothstep(.0,.32,shelf));' + #10 +
'}' + #10 +
''
