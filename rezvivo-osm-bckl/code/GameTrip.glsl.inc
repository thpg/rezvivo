'// One optional pass over the ride viewport, before lens softness and HUD.' + #10 +
'// Positions are metres relative to the camera. The last column of trip_view' + #10 +
'// is the eye offset from the rear tyre, plus the valid segment count.' + #10 +
'uniform mat4 trip_view, trip_inverse, trip_palette, trip_sky;' + #10 +
'uniform vec4 trip_trail[TRIP_POINTS];' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'// CGE supplies the depth texture on unit 1. Its default lowp sampler' + #10 +
'// quantizes a 20 m road into 29 bands on Mali. Read the same texture at 24 bits.' + #10 +
'uniform highp sampler2D trip_depth;' + #10 +
'#endif' + #10 +
'#define ink trip_palette[0].rgb' + #10 +
'#define petal trip_palette[1].rgb' + #10 +
'#define mint trip_palette[2].rgb' + #10 +
'#define amber trip_palette[3].rgb' + #10 +
'#define effort trip_palette[1].w' + #10 +
'#define glide trip_palette[2].w' + #10 +
'#define night trip_palette[3].w' + #10 +
'#define drift trip_sky[0].w' + #10 +
'#define beat trip_sky[1].w' + #10 +
'const float tau = 6.28318530718;' + #10 +
'' + #10 +
'float sat(float v) { return clamp(v, 0., 1.); }' + #10 +
'float luma(vec3 c) { return dot(c, vec3(.2126,.7152,.0722)); }' + #10 +
'float sq(float v) { return v*v; }' + #10 +
'float softLine(float offset, float width) {' + #10 +
'    return 1. / (1. + sq(offset / width));' + #10 +
'}' + #10 +
'float hash21(vec2 p) {' + #10 +
'    vec3 a = fract(p.xyx * vec3(.1031, .1030, .0973));' + #10 +
'    a += dot(a, a.yzx + 33.33);' + #10 +
'    return fract((a.x + a.y) * a.z);' + #10 +
'}' + #10 +
'float noise2(vec2 p) {' + #10 +
'    vec2 i = floor(p), f = fract(p);' + #10 +
'    f = f*f*(3.-2.*f);' + #10 +
'    return mix(mix(hash21(i), hash21(i+vec2(1.,0.)), f.x),' + #10 +
'               mix(hash21(i+vec2(0.,1.)), hash21(i+vec2(1.)), f.x), f.y);' + #10 +
'}' + #10 +
'#ifndef GL_ES' + #10 +
'// Stereographic sky coordinates stay continuous across the panorama seam.' + #10 +
'float stars(vec2 p, float scale, float px) {' + #10 +
'    vec2 st = p * scale;' + #10 +
'    float h = hash21(floor(st));' + #10 +
'    vec2 point = fract(vec2(31.3,13.7)*h)*.68+.16;' + #10 +
'    vec2 v = abs(fract(st)-point);' + #10 +
'    float r = max(.018, px*scale*.72);' + #10 +
'    float d = dot(v,v)/(r*r);' + #10 +
'    float sparkle = .70 + .30*sin(drift*29.+h*68.);' + #10 +
'    float core = exp2(-1.65*d)+.18*exp2(-.18*d);' + #10 +
'    float rays = exp2(-1.15*(v.x+v.y)/r)*.92;' + #10 +
'    return (core+rays*smoothstep(.96,1.,h))*smoothstep(.72,.99,h)*sparkle;' + #10 +
'}' + #10 +
'' + #10 +
'vec3 planet(vec3 bg, vec3 ray, float px) {' + #10 +
'    // Orthogonal local axes are updated once per frame on the CPU.' + #10 +
'    vec3 v = ray * mat3(trip_sky);' + #10 +
'    if (v.z < .88) return bg;' + #10 +
'    vec2 q = v.xy / .096;' + #10 +
'    q = mat2(.951,-.309,.309,.951)*q;' + #10 +
'    float edge = max(px*11.,.002);' + #10 +
'    float radius = length(q);' + #10 +
'    float halo = exp2(-3.3*abs(radius-1.));' + #10 +
'    bg += (.13*amber+.07*petal)*halo;' + #10 +
'    float disk = 1.-smoothstep(1.-edge,1.+edge,radius);' + #10 +
'    float z = sqrt(max(0.,1.-dot(q,q)));' + #10 +
'    float latitude = q.y*.94+z*.342;' + #10 +
'    float curl = .019*sin(q.x*8.+latitude*12.+drift*4.);' + #10 +
'    float bands = latitude+curl+.048*noise2(q*vec2(3.2,9.)+vec2(sin(drift),0.));' + #10 +
'    float gas = .50+.24*sin(bands*26.)+.11*sin(bands*65.+1.7)' + #10 +
'               +.075*sin(bands*107.)+.065*sin(bands*171.);' + #10 +
'    float light = dot(vec3(q,z),vec3(-.69,.55,.47));' + #10 +
'    vec3 body = mix(.84*petal+.16*ink,amber*1.12+.09,gas);' + #10 +
'    body = mix(ink*.52+.12*petal,body,.09+.91*smoothstep(-.32,.42,light));' + #10 +
'    body += (mint*.38+vec3(.48,.33,.23))*sq(sq(1.-z));' + #10 +
'    body += amber*(.15+.32*sat(light))*halo;' + #10 +
'    // The projected ring plane is in front on its lower arc and behind' + #10 +
'    // on its upper arc. Central gaps and the shadow rotate with the body.' + #10 +
'    float ringR = length(vec2(q.x,q.y*3.13));' + #10 +
'    float nearEdge = smoothstep(1.26-edge,1.30+edge,ringR);' + #10 +
'    float farEdge = 1.-smoothstep(2.12-edge,2.14+edge,ringR);' + #10 +
'    float ring = nearEdge*farEdge*(.55+.18*sin(44.*ringR)+.10*sin(81.*ringR));' + #10 +
'    ring *= 1.-.86*softLine(ringR-1.83,.043);' + #10 +
'    ring += .38*softLine(ringR-2.22,edge*2.)+.5*softLine(ringR-1.47,.023);' + #10 +
'    float shade = smoothstep(-.35,.8,-q.x-.91*q.y+.38);' + #10 +
'    vec3 ringTint = mix(mint,vec3(1.,.96,.81),shade)*(.58+.62*shade);' + #10 +
'    body *= 1.-.28*softLine(latitude+.035,.038);' + #10 +
'    bg = mix(bg,body,disk);' + #10 +
'    ring *= 1.-disk*step(0.,q.y);' + #10 +
'    return mix(bg,ringTint,sat(ring)) + .07*ring*amber;' + #10 +
'}' + #10 +
'' + #10 +
'#endif' + #10 +
'' + #10 +
'// A second view of the same sky away from the rings. Use a fixed pair of' + #10 +
'// orbiting moons, not a screen sticker that follows a camera pan.' + #10 +
'vec3 moons(vec3 c, vec3 ray, float px) {' + #10 +
'    vec2 major = trip_sky[0].xz;' + #10 +
'    vec2 center = mat2(.80,.60,-.60,.80)*major;' + #10 +
'    float facing = dot(center,ray.xz);' + #10 +
'    if (facing < .90) return c;' + #10 +
'    vec2 p = vec2(dot(ray.xz,vec2(-center.y,center.x)),ray.y-.153-.048*cos(drift));' + #10 +
'    float size = .067, r = length(p);' + #10 +
'    float dark = length(p+vec2(.024,-.016));' + #10 +
'    float a = 1.-smoothstep(size-px,size+px,r);' + #10 +
'    vec3 fill = mix(ink*.60+.06*petal,amber*1.14+.09,smoothstep(.062,.074,dark));' + #10 +
'    fill += (.56*mint+.28)*softLine(r-size,.0017);' + #10 +
'    c = mix(c,fill,a) + (.16*mint+.10*petal)*softLine(r-size,.012);' + #10 +
'    vec2 offset = vec2(.122+.035*sin(2.*drift),.052+.05*cos(2.*drift));' + #10 +
'    float satellite = length(p-offset);' + #10 +
'    return mix(c,vec3(.85,.89,1.)-.27*smoothstep(-.012,.003,p.x-offset.x),' + #10 +
'               1.-smoothstep(.013-px,.013+px,satellite));' + #10 +
'}' + #10 +
'' + #10 +
'#ifndef GL_ES' + #10 +
'// Occasional showers. Both the direction and the long fading wake are' + #10 +
'// fixed on the sky sphere, including across camera cuts and replay pauses.' + #10 +
'vec3 shootingStars(vec3 ray, float px) {' + #10 +
'    float moment = drift*(12./tau) + .038;' + #10 +
'    float t = fract(moment);' + #10 +
'    if (t>.22 || ray.y<.03) return vec3(0.);' + #10 +
'    float n = mod(floor(moment),12.);' + #10 +
'    vec2 guide = trip_sky[0].xz;' + #10 +
'    float a = n*2.400;' + #10 +
'    vec2 axis = mat2(cos(a),sin(a),-sin(a),cos(a))*guide;' + #10 +
'    float facing = dot(ray.xz,vec2(axis.y,-axis.x));' + #10 +
'    if (facing<.35) return vec3(0.);' + #10 +
'    float slope = .21+.12*sin(n*5.);' + #10 +
'    float side = dot(ray.xz,axis);' + #10 +
'    float x = side+.56-t*5.25;' + #10 +
'    float y = ray.y-.27+side*slope;' + #10 +
'    float f = smoothstep(.0,.034,t)*(1.-smoothstep(.15,.22,t));' + #10 +
'    float size = max(.0012,px*.9);' + #10 +
'    float streak = softLine(y,size)*exp2(-abs(x)*16.)*(1.-smoothstep(0.,size,x));' + #10 +
'    float star = softLine(length(vec2(x,y)),.0025);' + #10 +
'    float second = softLine(y+.042,size*.68)*exp2(-abs(x+.19)*19.)*(1.-step(-.19,x));' + #10 +
'    vec3 tint = mix(mint,vec3(1.,.86,.75),.68);' + #10 +
'    return f*smoothstep(.35,.68,facing)*(tint*(streak+.43*second)+star*(tint+1.));' + #10 +
'}' + #10 +
'' + #10 +
'vec3 landscapeSky(vec3 ray, vec3 source, float pixelAngle) {' + #10 +
'    float h = max(0.,ray.y);' + #10 +
'    vec2 p = ray.xz/(1.+h);' + #10 +
'    float az = dot(ray.xz,vec2(.73,.61));' + #10 +
'    float band = .5+.5*sin(az*5.+drift*2.);' + #10 +
'    vec3 zenith = ink*vec3(.44,.55,.94) + vec3(.016,.03,.095);' + #10 +
'    vec3 middle = mix(petal*.66+ink*.31,ink*.61+mint*.34,band);' + #10 +
'    vec3 horizon = mix(amber+.08*petal,mint,.04+.91*smoothstep(.19,.89,band));' + #10 +
'    float dusk = exp2(-11.8*h);' + #10 +
'    vec3 c = mix(zenith,middle,exp2(-4.1*h));' + #10 +
'    c = mix(c,horizon*.97+vec3(.15,.08,.08),dusk);' + #10 +
'    c *= .92-night*.44;' + #10 +
'    // Two broad drifting curtains with a bright, folded lower edge.' + #10 +
'    vec2 seed = vec2(sin(drift*2.),cos(drift*3.));' + #10 +
'    vec2 along = ray.xz;' + #10 +
'    float fold = sin(6.*along.x-4.*along.y+drift*3.)*.063' + #10 +
'               + sin(11.*along.y+9.*along.x-drift*2.)*.032;' + #10 +
'    float curl = noise2(along*11.+seed)*.052;' + #10 +
'    float line = h - .115 - fold - curl;' + #10 +
'    float strand = noise2(along*64.+seed*2.);' + #10 +
'    float curtain = exp2(-max(0.,line)*(11.+8.*strand))*smoothstep(-.022,.028,line);' + #10 +
'    float glow = softLine(line,.035) + .55*softLine(line-.065*.8,.012);' + #10 +
'    float wave = softLine(h-.23+.65*fold-.5*curl,.006+.005*band);' + #10 +
'    vec3 tint = mix(mint,vec3(.75,.73,1.)*petal+.23,.15+.72*strand);' + #10 +
'    c += tint*(.17*glow+(.31+.29*effort)*curtain*(.33+strand)+.21*wave);' + #10 +
'    float strandLight = noise2(along*183.+seed*2.);' + #10 +
'    c += mint*curtain*strandLight*strandLight*.21;' + #10 +
'    c += .24*tint*softLine(line-.009,.0032)+.087*mint*softLine(line+.013,.0024);' + #10 +
'    float mist = noise2(p*8.+seed)+.5*noise2(p*23.+seed)+.22*noise2(p*66.);' + #10 +
'    c += (.68*petal+.34*mint)*(mist-.65)*.20;' + #10 +
'    c += vec3(.92,.97,1.)*(stars(p,95.,pixelAngle)+.53*stars(p,183.,pixelAngle))' + #10 +
'        * smoothstep(.015,.23,h)*(1.+night*.4);' + #10 +
'    c += shootingStars(ray,pixelAngle);' + #10 +
'    c = planet(c,ray,pixelAngle);' + #10 +
'    c = moons(c,ray,pixelAngle);' + #10 +
'    // Retain a little of the ride''s real cloud structure and sun glints.' + #10 +
'    c += (luma(source)-mix(.75,.105,night)) * vec3(.14,.15,.16);' + #10 +
'    c += smoothstep(.92,1.,luma(source)) * (.13+.16*amber);' + #10 +
'    c = max(c,vec3(.008,.01,.03));' + #10 +
'    return mix(vec3(luma(c)),c,1.19);' + #10 +
'}' + #10 +
'' + #10 +
'#endif' + #10 +
'' + #10 +
'vec3 wheelLight(vec3 point, float pixelWidth) {' + #10 +
'    // Find the closest piece of actual tyre path in 3D. A wall, the bike' + #10 +
'    // itself or a different floor above a bridge must never get the trail.' + #10 +
'    if (trip_view[3].w < .5 || dot(point,point)>272. || glide<.015) return vec3(0.);' + #10 +
'    // First reject pixels outside the chord enclosing the entire trail.' + #10 +
'    int count = int(trip_view[3].w);' + #10 +
'    vec4 endPoint = trip_trail[count];' + #10 +
'    vec3 chord = endPoint.xyz;' + #10 +
'    float f = sat(dot(point,chord)/max(.0001,dot(chord,chord)));' + #10 +
'    vec3 off = point-chord*f;' + #10 +
'    if (dot(off,off)>trip_sky[2].w) return vec3(0.);' + #10 +
'    // The projected sample index has a conservative error bound from' + #10 +
'    // the CPU. Examine a short interval on straights, widening through bends.' + #10 +
'    float center = f*float(count);' + #10 +
'    float span = trip_sky[3].w;' + #10 +
'    int first = max(1,int(ceil(center-span)));' + #10 +
'    int last = min(count,1+int(floor(center+span)));' + #10 +
'    float best = 1.44, along = 0., side = 0., height = 0.;' + #10 +
'    vec4 a = trip_trail[first-1];' + #10 +
'    for (int i=first;i<=last;i++) {' + #10 +
'        vec4 b = trip_trail[i];' + #10 +
'        vec3 delta = b.xyz-a.xyz;' + #10 +
'        float len2 = max(dot(delta,delta),.0001);' + #10 +
'        float t = sat(dot(point-a.xyz,delta)/len2);' + #10 +
'        vec3 d = point-(a.xyz+delta*t);' + #10 +
'        float d2 = dot(d,d);' + #10 +
'        // Break equal-distance ties at joins and reversals towards the' + #10 +
'        // newer segment. This also avoids a jump from FMA rounding.' + #10 +
'        if (d2+0.000002<best) {' + #10 +
'            best = d2;' + #10 +
'            along = mix(a.w,b.w,t);' + #10 +
'            side = (delta.x*d.z-delta.z*d.x)*inversesqrt(len2);' + #10 +
'            height = d.y;' + #10 +
'        }' + #10 +
'        a = b;' + #10 +
'    }' + #10 +
'    float tail = min(endPoint.w,3.8+glide*11.);' + #10 +
'    float strength = (1.-smoothstep(.48*tail,tail+.01,along))' + #10 +
'                   * smoothstep(.01,.26,along) * smoothstep(.02,.22,glide)' + #10 +
'                   * (1.-smoothstep(.05,.21,abs(height)));' + #10 +
'#ifdef GL_ES' + #10 +
'    float spread = .047+(.11+.075*effort)*smoothstep(0.,2.2,along);' + #10 +
'    float r = abs(side)-spread;' + #10 +
'    vec3 hue = mix(mint,petal,step(0.,side));' + #10 +
'    return strength*((.7*hue+.28)*softLine(r,max(.021,pixelWidth))+.56*hue*softLine(r,.096));' + #10 +
'#else' + #10 +
'    float phase = along*2.15-tau*beat;' + #10 +
'    float spread = .047+(.11+.075*effort)*smoothstep(0.,2.2,along);' + #10 +
'    float ribbon = abs(side+.045*sin(phase)*smoothstep(.04,1.3,along))-spread;' + #10 +
'    float w = max(.014,pixelWidth*.67);' + #10 +
'    vec3 hue = mix(mint,petal,smoothstep(-.075,.075,side));' + #10 +
'    vec3 radiance = (.68*hue+.28)*softLine(ribbon,w) + hue*.55*softLine(ribbon,.058);' + #10 +
'    radiance += hue*.21*softLine(ribbon,.17)+.18*amber*softLine(side,.024);' + #10 +
'    return radiance * strength * (.76+.40*effort);' + #10 +
'#endif' + #10 +
'}' + #10 +
'' + #10 +
'#ifdef GL_ES' + #10 +
'// Mobile works in high precision for depth, positions and phase. All' + #10 +
'// normalized light and colour calculations fit in half precision on Mali.' + #10 +
'// CGE prepends default float precision before its screen-effect library.' + #10 +
'// Keep the lower precision local to avoid overriding that preamble.' + #10 +
'mediump vec3 lightSky(highp vec3 ray, mediump float px) {' + #10 +
'    mediump float h = max(0.,ray.y);' + #10 +
'    highp vec2 p = ray.xz;' + #10 +
'    mediump float fold = sin(dot(p,vec2(8.,-5.))+drift*3.);' + #10 +
'    mediump float line = h - .15 - fold*.056 - .024*sin(dot(p,vec2(11.,16.))-drift*2.);' + #10 +
'    mediump float strand = sin(dot(p,vec2(-128.,93.))+fold*4.+drift*5.);' + #10 +
'    mediump float fade = exp2(-4.3*h);' + #10 +
'    mediump vec3 c = mix(ink*.65,mix(petal,mint,.46+.32*fold)*.82,fade);' + #10 +
'    c = mix(c,amber,fade*fade*fade)*(.96-night*.46);' + #10 +
'    mediump float curtain = exp2(-max(0.,line)*14.)*smoothstep(-.02,.024,line);' + #10 +
'    c += (.68*mint+.27*petal) * ((.30+.24*effort)*curtain*(.8+.28*strand)' + #10 +
'         + .41*softLine(line,.009) + .17*softLine(line-.055,.008));' + #10 +
'    highp vec2 uv = p*(93./(1.+max(0.,ray.y)));' + #10 +
'    highp float star = hash21(floor(uv));' + #10 +
'    mediump vec2 q = fract(uv)-.24-fract(star*vec2(5.,11.))*.52;' + #10 +
'    c += (.45+.22*night)*smoothstep(.77,1.,star)*exp2(-125.*dot(q,q));' + #10 +
'    mediump vec3 v = ray * mat3(trip_sky);' + #10 +
'    if (v.z > .97) {' + #10 +
'        mediump vec2 st = mat2(.951,-.309,.309,.951)*v.xy/.096;' + #10 +
'        mediump float r = length(st);' + #10 +
'        mediump float z = sqrt(max(0.,1.-r*r));' + #10 +
'        mediump float e = max(px*11.,.004);' + #10 +
'        mediump float band = .54+.34*sin(st.y*22.+z*8.+drift);' + #10 +
'        mediump vec3 body = mix(petal,amber,band)*(.74+.46*z-.32*st.x);' + #10 +
'        c = mix(body,c,smoothstep(1.-e,1.+e,r)) + .32*mint*softLine(r-1.,.04);' + #10 +
'        mediump float d = length(st*vec2(1.,3.13));' + #10 +
'        mediump float ring = (.62+.21*sin(37.*d))*(1.-smoothstep(.36,.43,abs(d-1.71)));' + #10 +
'        c = mix(c,mint*.31+vec3(.69,.58,.52),ring*step(0.,max(r-1.,-st.y)));' + #10 +
'    }' + #10 +
'    return moons(c,ray,px);' + #10 +
'}' + #10 +
'' + #10 +
'mediump vec3 lightLand(mediump vec3 col, highp vec3 point, highp float dist, mediump float edge, mediump float pixelWidth) {' + #10 +
'    highp vec3 pos = (point+trip_sky[3].xyz)*(tau/2048.);' + #10 +
'    mediump float swell = sin(dot(pos,vec3(7.,23.,13.))-drift*4.);' + #10 +
'    mediump float wave = sin(dot(pos,vec3(-21.,35.,31.))+swell*2.8+drift*5.);' + #10 +
'    mediump float y = dot(col,vec3(.2126,.7152,.0722));' + #10 +
'    mediump float l = y*(1.+night*1.1*(1.-y));' + #10 +
'    mediump float green = clamp((col.g-col.b)*14.,0.,1.);' + #10 +
'    mediump float warm = clamp((col.r-col.b)*4.,0.,1.)*(1.-green);' + #10 +
'    mediump vec3 hue = mix(ink+.2*petal,.53*ink+.65*mint,.54+.39*swell+.07*wave);' + #10 +
'    hue = mix(hue,mix(petal,amber,.22+.22*wave),green);' + #10 +
'    hue = mix(hue,amber,warm);' + #10 +
'    mediump float mid = 4.*l*(1.-l);' + #10 +
'    mediump vec3 c = .23*col + ink*.08+(.12+.88*l)*hue + .15*l;' + #10 +
'    c = mix(c,vec3(1.,.94,.97),smoothstep(.57,1.,l));' + #10 +
'    c += mint*(.12*edge + (.05+.13*effort)*mid*softLine(wave-.71,.072));' + #10 +
'    if (trip_view[3].w>=0. && dist<95.) {' + #10 +
'        highp vec3 rel = point+trip_view[3].xyz;' + #10 +
'        mediump float rad = length(rel);' + #10 +
'        mediump float a = fract(rad*(1./41.) - beat+.5)-.5;' + #10 +
'        c += mint*softLine(a,.026)*mid*(.13+.20*effort)*sat(1.-rad*.012);' + #10 +
'        c += wheelLight(rel,pixelWidth);' + #10 +
'    }' + #10 +
'    c = mix(c,.67*amber+.17*mint,clamp((dist-35.)*.0012,0.,.75));' + #10 +
'    mediump float signal = max(col.r-max(col.g,col.b), col.g-max(col.r,col.b));' + #10 +
'    return mix(c,col,clamp(3.*signal-1.,0.,1.)*clamp(3.*max(col.r,col.g)-1.8,0.,1.));' + #10 +
'}' + #10 +
'#else' + #10 +
'vec3 landscape(vec3 col, vec3 point, vec3 ray, float dist, float edge, float pixelWidth) {' + #10 +
'    // The camera is reduced modulo 2048 m on the CPU. Integer frequencies' + #10 +
'    // keep the waves continuous at the wrap and across OSM tile boundaries.' + #10 +
'    vec3 pos = (point+trip_sky[3].xyz)*(tau/2048.);' + #10 +
'    float scale = 1.-smoothstep(60.,460.,dist);' + #10 +
'    float large = sin(dot(pos,vec3(7.,23.,13.))-drift*4.);' + #10 +
'    float small = sin(dot(pos,vec3(-29.,17.,13.))+drift*6.);' + #10 +
'    float flow = .52*large+.31*small+.17*sin(dot(pos,vec3(53.,47.,-38.))-drift*7.);' + #10 +
'    float stripe = dot(pos,vec3(-21.,35.,31.)) + 2.8*flow + drift*5.;' + #10 +
'    float gleam = cos(stripe);' + #10 +
'    float y = luma(col);' + #10 +
'    float peak = max(col.r,max(col.g,col.b));' + #10 +
'    float chroma = peak-min(col.r,min(col.g,col.b));' + #10 +
'    float green = smoothstep(.014,.196,(col.g-.42*col.r-.58*col.b)/(.043+y));' + #10 +
'    // Teal jerseys and neutral blue glass keep a separate colour family.' + #10 +
'    green *= .05+.95*smoothstep(-.02,.16,(col.g-col.b)/(.05+y));' + #10 +
'    float blue = smoothstep(.04,.31,(col.b-col.r)/(.09+y))*(1.-.84*green);' + #10 +
'    float warm = smoothstep(.035,.41,(col.r-col.b)/(.08+y))*(1.-.92*green);' + #10 +
'    // Night keeps deep shadows but recovers colour in lamp pools.' + #10 +
'    float lum = sat(y*(1.+night*1.34)/(1.+night*y*1.34));' + #10 +
'    float mid = 4.*lum*(1.-lum);' + #10 +
'    float ash = 1.-smoothstep(.055,.245,chroma/(.17+peak));' + #10 +
'    float pavement = ash*smoothstep(.02,.20,-ray.y);' + #10 +
'    float enamel = smoothstep(.03,.38,lum)*(1.-smoothstep(.59,.87,lum));' + #10 +
'    float flow2 = sin(dot(pos,vec3(57.,-8.,36.)) + 2.75*small + 2.*large - drift*5.);' + #10 +
'    float driftLight = sin(stripe+1.6*flow2+drift*2.);' + #10 +
'    float stream = .5+.5*driftLight;' + #10 +
'    float blend = sat(.46+.75*flow+.21*gleam);' + #10 +
'    vec3 hue = mix(ink*.72+mint*.62,ink*.97+petal*.35,blend);' + #10 +
'    // Long gradients and shorter vertical bands separate crowns, stems' + #10 +
'    // and grass even when all three use the same source green.' + #10 +
'    float grove = .5+.5*sin(dot(pos,vec3(19.,111.,32.))+2.*large+1.6*small+drift*2.);' + #10 +
'    float leaf = sat(.34*grove+.36*blend+.30*smoothstep(.22,.52,lum));' + #10 +
'    vec3 foliage = mix(ink*.85+.36*petal,petal*1.09,smoothstep(.06,.68,leaf));' + #10 +
'    foliage = mix(foliage,amber,.73*smoothstep(.60,1.,leaf));' + #10 +
'    hue = mix(hue,foliage,green);' + #10 +
'    hue = mix(hue,mix(mint,petal,.15+.17*large),blue*(1.-.52*green));' + #10 +
'    hue = mix(hue,mix(amber,petal,.36-.26*small),warm);' + #10 +
'    vec3 road = mix(ink+.21*petal,ink*.44+.64*mint,blend);' + #10 +
'    road = mix(road,petal,.30*stream*stream);' + #10 +
'    hue = mix(hue,road,pavement);' + #10 +
'    vec3 black = ink*.105;' + #10 +
'    vec3 shadow = ink*.46+hue*(.42+.18*green);' + #10 +
'    vec3 tint = mix(black,shadow,smoothstep(0.,.28,lum));' + #10 +
'    tint = mix(tint,hue*1.02+.08,smoothstep(.21,.63,lum));' + #10 +
'    tint = mix(tint,vec3(1.,.945,.94),smoothstep(.53,1.,lum));' + #10 +
'    // Keep fine detail in lightly textured asphalt, painted markings and skin.' + #10 +
'    vec3 c = mix(col,tint,.86+.13*green);' + #10 +
'    c += (lum-luma(c))*(.43-.13*green)+mid*vec3(.014,.0,.028);' + #10 +
'    c = mix(vec3(luma(c)),c,1.34);' + #10 +
'    c *= 1.-.24*pavement*enamel;' + #10 +
'    c += mid*(col-y)*(.37-.34*green);' + #10 +
'    c = max(c,vec3(.012,.009,.038));' + #10 +
'    // Thin spectral caustics follow world surfaces, not screen coordinates.' + #10 +
'    float vein = softLine(driftLight-.71,.066)+.45*softLine(driftLight-.86,.022);' + #10 +
'    c += mix(mint,amber,blend)*scale*enamel*(.10+.17*pavement)*vein;' + #10 +
'    c += (.03+.10*effort)*scale*mid*mint*sq(stream);' + #10 +
'    // Saturated glancing reflections on lit leaves and small flowers.' + #10 +
'    c += scale*green*mix(amber,mint,stream)*smoothstep(.27,.58,lum)*(.09+.26*gleam*gleam);' + #10 +
'    c += (.042+.058*effort)*edge*mix(mint,amber,sat(large+.50));' + #10 +
'    vec3 rel = point+trip_view[3].xyz;' + #10 +
'    if (trip_view[3].w>=0. && dist<185.) {' + #10 +
'        float rad = length(rel*vec3(1.,.72,1.));' + #10 +
'        float a = fract(rad*(1./41.) - beat+.5)-.5;' + #10 +
'        float wave = softLine(a,.022) + .61*softLine(a+.042,.0065) + .24*softLine(a-.015,.004);' + #10 +
'        float nearGround = 1.-smoothstep(.32,4.6,abs(rel.y));' + #10 +
'        float envelope = (1.-smoothstep(22.,88.,rad))*smoothstep(.9,5.,rad);' + #10 +
'        vec3 accent = mix(mint,amber,.33+.28*sin(rad*.33-drift*4.));' + #10 +
'        c += accent*wave*envelope*mid*(.45+.55*nearGround)*(.11+.24*effort);' + #10 +
'        c += wheelLight(rel,pixelWidth);' + #10 +
'    }' + #10 +
'    float air = 1.-exp2(-.0029*max(0.,dist-28.));' + #10 +
'    c = mix(c,mix(ink*.75+.19*mint,amber*.67+.15*mint,air),air*.86);' + #10 +
'    // Keep red and green signal lamps legible, including their bright centres.' + #10 +
'    float lamp = smoothstep(.56,.94,peak)*smoothstep(.22,.62,chroma);' + #10 +
'    float signal = max(col.r-max(col.g,col.b), col.g-max(col.r,col.b));' + #10 +
'    c = mix(c,col,smoothstep(.19,.57,signal)*lamp);' + #10 +
'    c += .085*col*smoothstep(.81,.985,peak);' + #10 +
'    return c;' + #10 +
'}' + #10 +
'' + #10 +
'// A few softly lit motes in the volume around the rider. Intersect two' + #10 +
'// perpendicular sets of world-space planes with the *visible* ray, stopping' + #10 +
'// at real depth. Cells wrap at 2048 m. A turn, a cut or a long ride never' + #10 +
'// spawns new lights over the camera, and distant lights fade before a cell' + #10 +
'// is dropped. No particle objects or per-frame particle transfers.' + #10 +
'vec3 motes(vec3 ray, vec3 eye, float dist, float salt) {' + #10 +
'    if (abs(ray.z)<.20 || dist<2.) return vec3(0.);' + #10 +
'    float stepZ = ray.z>0. ? 8. : -8.;' + #10 +
'    float dz = (ray.z>0. ? 8. : 0.)-mod(eye.z,8.);' + #10 +
'    float incidence = smoothstep(.20,.65,abs(ray.z));' + #10 +
'    vec3 sum = vec3(0.);' + #10 +
'    for(int k=0;k<3;k++) {' + #10 +
'        float t = dz / ray.z;' + #10 +
'        if(t>min(dist,24.)) break;' + #10 +
'        if(t>2.) {' + #10 +
'            vec2 uv = (eye.xy+ray.xy*t)*.25;' + #10 +
'            vec2 cell = mod(floor(uv),512.);' + #10 +
'            float plane = mod((eye.z+dz)*.125,256.);' + #10 +
'            float rnd = hash21(cell+vec2(plane,salt));' + #10 +
'            vec2 w = fract(uv)-.50;' + #10 +
'            w -= (fract(rnd*vec2(51.5,91.7))-.5)*.49;' + #10 +
'            w += .104*sin(vec2(7.,11.)*drift+rnd*vec2(31.,97.));' + #10 +
'            float r = dot(w,w);' + #10 +
'            if(r<.020) {' + #10 +
'                float power = smoothstep(2.,6.,t)*(1.-smoothstep(16.,24.,t));' + #10 +
'                power *= smoothstep(.0,.45,dist-t)*(.56+.44*sin(17.*drift+rnd*357.));' + #10 +
'                float glow = r / (.000024 + .000076*rnd);' + #10 +
'                vec3 tint = mix(amber,mint,smoothstep(.26,.65,rnd));' + #10 +
'                sum += power*((.52+tint)*exp2(-glow)+.37*tint*exp2(-.058*glow));' + #10 +
'            }' + #10 +
'        }' + #10 +
'        dz += stepZ;' + #10 +
'    }' + #10 +
'    return sum*incidence;' + #10 +
'}' + #10 +
'' + #10 +
'// A two-colour rim on nearby opaque silhouettes. Compare reciprocal' + #10 +
'// distances to avoid tracing asphalt texture or outlining far foliage.' + #10 +
'vec3 rim(ivec2 p, float depth, float dist) {' + #10 +
'    if (dist>27.) return vec3(0.);' + #10 +
'    int stepX = int(max(1.,floor(.00165*float(screen_height)+.5)));' + #10 +
'    ivec2 last = ivec2(screen_width-1,screen_height-1);' + #10 +
'    vec4 v = vec4(' + #10 +
'        screen_get_depth_fast(max(p-ivec2(stepX,0),ivec2(0))),' + #10 +
'        screen_get_depth_fast(min(p+ivec2(stepX,0),last)),' + #10 +
'        screen_get_depth_fast(min(p+ivec2(0,stepX),last)),' + #10 +
'        screen_get_depth_fast(max(p-ivec2(0,stepX),ivec2(0))));' + #10 +
'    vec4 line = smoothstep(vec4(.065),vec4(.42),(v-depth)/max(1.-depth,1.e-6));' + #10 +
'    vec3 lit = mix(amber,petal,.58)*line.x+mint*line.y+(.52*mint+.32*amber)*line.z;' + #10 +
'    return lit*(1.-smoothstep(9.,27.,dist))*(.21+.11*effort+.19*night)*(1.-.53*line.w);' + #10 +
'}' + #10 +
'' + #10 +
'#endif' + #10 +
'' + #10 +
'void main() {' + #10 +
'    ivec2 pixel = screen_position();' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'    mediump vec4 base = texelFetch(screen,pixel,0);' + #10 +
'#else' + #10 +
'    vec4 base = screen_get_color(pixel);' + #10 +
'#endif' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'    float depth = texelFetch(trip_depth,pixel,0).r;' + #10 +
'#else' + #10 +
'    float depth = screen_get_depth_fast(pixel);' + #10 +
'#endif' + #10 +
'    // Invert the world''s drFar depth range, including infinite far planes.' + #10 +
'    // Sky has the exact clear depth. Unproject a finite point for its ray.' + #10 +
'    bool sky = depth>=1.;' + #10 +
'    float ndc = sky ? 0. : (depth-.1)*(2./.9)-1.;' + #10 +
'    vec4 H = trip_inverse*vec4(screenf_01_position*2.-1.,ndc,1.);' + #10 +
'    vec3 point = (H.xyz*mat3(trip_view))/max(H.w,1.e-7);' + #10 +
'    float dist = max(length(point),.0001);' + #10 +
'    vec3 ray = point/dist;' + #10 +
'#ifdef GL_ES' + #10 +
'    mediump float pixelAngle = .84/float(screen_height);' + #10 +
'#else' + #10 +
'    float pixelAngle = max(.0001,length(dFdy(ray)));' + #10 +
'#endif' + #10 +
'    float edge = smoothstep(.057,.42,fwidth(luma(base.rgb)));' + #10 +
'    vec3 c;' + #10 +
'#ifdef GL_ES' + #10 +
'    if (sky) c = lightSky(ray,pixelAngle);' + #10 +
'    else c = lightLand(base.rgb,point,dist,edge,pixelAngle*dist);' + #10 +
'#else' + #10 +
'    if (sky) c = landscapeSky(ray,base.rgb,pixelAngle);' + #10 +
'    else {' + #10 +
'        c = landscape(base.rgb,point,ray,dist,edge,pixelAngle*dist);' + #10 +
'        c += rim(pixel,depth,dist);' + #10 +
'    }' + #10 +
'    float reach = sky ? 24. : dist;' + #10 +
'    if (reach>2. && ray.y<.32) {' + #10 +
'        vec3 fire = motes(ray,trip_sky[3].xyz,reach,47.);' + #10 +
'        fire += motes(ray.zyx,trip_sky[3].zyx,reach,91.);' + #10 +
'        c += (.64+.47*effort)*(1.-smoothstep(.14,.32,ray.y))*fire;' + #10 +
'    }' + #10 +
'#endif' + #10 +
'    // Soft shoulder avoids flat white islands where luminous strokes cross.' + #10 +
'#ifdef GL_ES' + #10 +
'    c = clamp(c,0.,1.);' + #10 +
'#else' + #10 +
'    vec3 over = max(c-.82,vec3(0.));' + #10 +
'    c = min(c,vec3(.82)) + .18*over/(over+.18);' + #10 +
'#endif' + #10 +
'    gl_FragColor = vec4(mix(base.rgb,c,trip_palette[0].w),base.a);' + #10 +
'}' + #10
