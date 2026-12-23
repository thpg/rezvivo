'// Anime -- world locked skies, material ramps and a depth-aware ink line.' + #10 +
'// Painted swatches sampled from menu/illustrations/{island,real,worlds}.png.' + #10 +
'// All scene textures are display RGB here. Output is opaque before the HUD.' + #10 +
'uniform mat4 anime_view, anime_inverse;' + #10 +
'uniform vec3 anime_eye, anime_sun;' + #10 +
'uniform vec3 anime_world; // coastal story world, snow cover, season' + #10 +
'uniform vec4 anime_day; // warm hour, night, artificial lamps, distance from noon' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'uniform highp sampler2D anime_depth;' + #10 +
'#endif' + #10 +
'const vec3 ink = vec3(11.,34.,43.) / 255.;' + #10 +
'const vec3 indigo = vec3(48.,67.,85.) / 255.;' + #10 +
'const vec3 sea = vec3(53.,154.,158.) / 255.;' + #10 +
'const vec3 hills = vec3(71.,126.,154.) / 255.;' + #10 +
'const vec3 amber = vec3(242.,169.,62.) / 255.;' + #10 +
'const vec3 peach = vec3(250.,203.,161.) / 255.;' + #10 +
'const vec3 cream = vec3(1.,.945,.825);' + #10 +
'const vec3 cherry = vec3(231.,67.,35.) / 255.;' + #10 +
'const vec3 moonBlue = vec3(.225,.335,.60);' + #10 +
'' + #10 +
'float lum(vec3 c) { return dot(c,vec3(.2126,.7152,.0722)); }' + #10 +
'float sat(float v) { return clamp(v,0.,1.); }' + #10 +
'float sq(float v) { return v*v; }' + #10 +
'float band(float x, float threshold, float feather) {' + #10 +
'    return smoothstep(threshold-feather,threshold+feather,x);' + #10 +
'}' + #10 +
'' + #10 +
'vec4 readColor(ivec2 p) {' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'    return texelFetch(screen,p,0);' + #10 +
'#else' + #10 +
'    return screen_get_color(p);' + #10 +
'#endif' + #10 +
'}' + #10 +
'float readDepth(ivec2 p) {' + #10 +
'#if defined(GL_ES) && !defined(MULTI_SAMPLING)' + #10 +
'    return texelFetch(anime_depth,p,0).r;' + #10 +
'#else' + #10 +
'    return screen_get_depth_fast(p);' + #10 +
'#endif' + #10 +
'}' + #10 +
'' + #10 +
'// Smooth, nonperiodic variation in directions on the sky dome. No' + #10 +
'// screen-space history, frame time or scroll across a stationary camera.' + #10 +
'float hash(vec2 p) {' + #10 +
'    vec3 a=fract(p.xyx*vec3(.1071,.11369,.13787));' + #10 +
'    a+=dot(a,a.yzx+19.19);' + #10 +
'    return fract((a.x+a.y)*a.z);' + #10 +
'}' + #10 +
'float noise2d(vec2 p) {' + #10 +
'    vec2 k=floor(p),u=fract(p);' + #10 +
'    u=u*u*(3.-2.*u);' + #10 +
'    return mix(mix(hash(k),hash(k+vec2(1.,0.)),u.x),' + #10 +
'               mix(hash(k+vec2(0.,1.)),hash(k+vec2(1.)),u.x),u.y);' + #10 +
'}' + #10 +
'' + #10 +
'// The cloud bank wraps around the horizon. Each cell has its own size,' + #10 +
'// height and offset. All parts fade before reaching a cell edge. Procedural' + #10 +
'// detail uses the original view direction so the longitude seam is invisible.' + #10 +
'float puff(vec2 p, vec2 c, vec2 axes) {' + #10 +
'    vec2 v=(p-c)*axes;' + #10 +
'    return (1.-dot(v,v))/max(axes.x,axes.y);' + #10 +
'}' + #10 +
'' + #10 +
'float cumulus(vec2 p, float seed, float warp) {' + #10 +
'    float a=hash(vec2(seed,6.53)), b=hash(vec2(16.34,seed));' + #10 +
'    p.x+=.035*(a-.5);' + #10 +
'    float peak=.099+.178*a;' + #10 +
'    float center=.268*b-.128;' + #10 +
'    float form=puff(p,vec2(.0,.053),vec2(2.42,11.8));' + #10 +
'    form=max(form,puff(p,vec2(-.221,.084),vec2(6.56,6.5+5.*b)));' + #10 +
'    form=max(form,puff(p,vec2(.221,.11*b+.032),vec2(6.27,8.2)));' + #10 +
'    form=max(form,puff(p,vec2(center,peak*.65),vec2(5.52,4.62+2.55*b)));' + #10 +
'    form=max(form,puff(p,vec2(center+.085,peak*.81),vec2(9.4,8.+b*4.)));' + #10 +
'    form=max(form,puff(p,vec2(center-.092,peak*.64),vec2(10.21,6.3+2.58*a)));' + #10 +
'    return min(form+warp,p.y+.055*p.x+warp*.18);' + #10 +
'}' + #10 +
'' + #10 +
'// In the self-contained islands only, distant painted shores break the' + #10 +
'// empty strip above the ocean. They are behind all actual scene geometry.' + #10 +
'vec3 islandHorizon(vec3 ray, vec3 sky, float facing, float aa) {' + #10 +
'    if (anime_world.x<.5 || ray.y>.254 || ray.y<-.23) return sky;' + #10 +
'    // The sea plane can end below eye level on elevated cameras. Allow the' + #10 +
'    // sloping shore to continue below zero without clipping it vertically.' + #10 +
'    float h=ray.y;' + #10 +
'    vec2 p=normalize(ray.xz)*3.746;' + #10 +
'    float mass=noise2d(p+vec2(95.,24.));' + #10 +
'    float face=noise2d(p*4.5-2.37);' + #10 +
'    float peaks=noise2d(p*10.4+5.9);' + #10 +
'    float jagged=abs(noise2d(p*32.72+.304)-.48)*.012+noise2d(p*83.5)*.003;' + #10 +
'    float farTop=.152*mass+.055*face+.035*peaks-.065+jagged;' + #10 +
'    float midTop=.109*noise2d(p*1.3)+.043*peaks-.055+jagged*.73;' + #10 +
'    float nearTop=.068*noise2d(p*1.723+4.41)+.015*face-.031+.004*noise2d(p*24.6);' + #10 +
'    float grain=noise2d(vec2(p.x-p.y+h*3.,p.y-h*2.)*21.73);' + #10 +
'    grain+=.23*noise2d(p*47.7+vec2(h*23.,h*112.))-.115;' + #10 +
'    float baseHaze=1.-smoothstep(-.015,.035,h);' + #10 +
'    float rim=band(.016-abs(farTop-h),.005+peaks*.011,.004);' + #10 +
'    float ridges=band(grain,.62,.042)*band(h,.07,.029);' + #10 +
'    vec3 air=mix(vec3(.702,.818,.896),vec3(.919,.602,.465),anime_day.x);' + #10 +
'    vec3 slope=mix(hills,vec3(.423,.316,.48),anime_day.x);' + #10 +
'    vec3 farHill=mix(slope,air,.37+.14*face+.125*ridges+.14*baseHaze);' + #10 +
'    float snow=anime_world.y*band(h+grain*.036,.101,.006);' + #10 +
'    farHill=mix(farHill,mix(peach,vec3(.926,.973,1.),anime_world.y),sat(.22*rim*face+.75*snow));' + #10 +
'    farHill=mix(farHill,air,.17*band(1.-grain,.67,.021));' + #10 +
'    vec3 midHill=mix(slope,air,.10+.29*baseHaze+.095*grain+.075*ridges);' + #10 +
'    vec3 nearHill=mix(indigo,sea,.11+.235*face+.113*grain);' + #10 +
'    nearHill=mix(nearHill,air,.105+.11*sat(facing)+.15*baseHaze+.042*band(grain,.62,.053));' + #10 +
'    float e=aa*.864;' + #10 +
'    vec3 hillsides=mix(sky,farHill,band(farTop,h,e));' + #10 +
'    hillsides=mix(hillsides,midHill,band(midTop,h,e));' + #10 +
'    hillsides=mix(hillsides,nearHill,band(nearTop,h,e));' + #10 +
'    hillsides=mix(hillsides,hillsides*vec3(.121,.215,.411),anime_day.y);' + #10 +
'    float mask=band(max(farTop,max(midTop,nearTop)),h,e);' + #10 +
'    return mix(sky,hillsides,mask*smoothstep(-.216,-.025,h));' + #10 +
'}' + #10 +
'' + #10 +
'vec3 cloudSky(vec3 ray, vec3 base, float facing, float aa) {' + #10 +
'    float night=anime_day.y, evening=anime_day.x;' + #10 +
'    float h=max(0.,ray.y);' + #10 +
'    float glow=sq(sq(sat(facing)));' + #10 +
'    vec3 blue=mix(vec3(.067,.555,.851),vec3(.243,.318,.655),evening);' + #10 +
'    vec3 low=mix(vec3(.801,.948,.97),peach,.085+.891*evening);' + #10 +
'    low=mix(low,vec3(1.,.51,.238),evening*glow*.91);' + #10 +
'    vec3 sky=mix(low,blue,smoothstep(-.082,.418,h));' + #10 +
'    sky=mix(sky,mix(vec3(.047,.256,.61),vec3(.058,.096,.275),evening),smoothstep(.285,1.08,h));' + #10 +
'    sky+=vec3(.17,.089,.054)*glow;' + #10 +
'    vec3 dark=mix(vec3(.212,.302,.52),vec3(.013,.032,.113),smoothstep(-.059,.44,h));' + #10 +
'    sky=mix(sky,dark,night);' + #10 +
'    vec2 uv=ray.xz/(.30+h);' + #10 +
'    mat2 t=mat2(1.61,1.26,-1.26,1.61);' + #10 +
'    vec2 q=uv*3.4+vec2(12.,-1.48);' + #10 +
'    float veil=noise2d(q);' + #10 +
'    float cloud=veil-.5;' + #10 +
'    q=t*q+1.93;' + #10 +
'    cloud+=.50*(noise2d(q)-.5);' + #10 +
'    q=t*q;' + #10 +
'    cloud+=.245*(noise2d(q)-.5);' + #10 +
'    q=t*q;' + #10 +
'    cloud+=.149*(noise2d(q)-.5);' + #10 +
'#ifndef GL_ES' + #10 +
'    cloud+=.079*(noise2d(t*q+4.59)-.5);' + #10 +
'#endif' + #10 +
'    float wisps=band(cloud,.425,.05)*smoothstep(.125,.465,h);' + #10 +
'    sky+=vec3(.22,.184,.146)*wisps*(1.-.85*night);' + #10 +
'    if (h<.72 && h>.001) {' + #10 +
'        float angle=atan(ray.x,ray.z)*.159154943+.5;' + #10 +
'        float slot=angle*9.+.27;' + #10 +
'        float seed=mod(floor(slot),9.);' + #10 +
'        float elevation=.113*hash(vec2(17.314,seed))+.015;' + #10 +
'        vec2 p=vec2(fract(slot)-.5,(h-elevation)*1.44);' + #10 +
'        p.y*=.67+1.81*sq(hash(vec2(5.61,seed)));' + #10 +
'        float detail=cloud*.086+.011*(noise2d(uv*37.)-.5);' + #10 +
'        float shape=cumulus(p,seed,detail);' + #10 +
'        // Keep the banks separate even under the largest noise displacement.' + #10 +
'        shape-=.204*smoothstep(.367,.495,abs(p.x));' + #10 +
'        shape-=.184*smoothstep(.57,.708,h);' + #10 +
'        float edge=min(.018,aa*2.35);' + #10 +
'        float fill=band(shape,0.,edge);' + #10 +
'        // Hazy fragments of cloud further away, visible through the gaps.' + #10 +
'        float bank=band(.054-abs(h-.063)+cloud*.122,.040,edge+.004);' + #10 +
'        float relief=cloud+veil*.16+.81*h;' + #10 +
'        float lit=band(relief,.174,edge+.011);' + #10 +
'        float cap=smoothstep(.027,.25,p.y);' + #10 +
'        float rim=1.-band(shape,.011+glow*.025,edge+.003);' + #10 +
'        vec3 shadow=mix(vec3(.603,.782,.947),vec3(.609,.424,.574),evening);' + #10 +
'        vec3 sunlit=mix(vec3(1.,.951,.827),vec3(1.,.706,.432),evening);' + #10 +
'        sunlit+=vec3(.049,.031,.011)*glow;' + #10 +
'        vec3 paint=mix(shadow,sunlit,sat(.084+.514*cap+lit*.488+glow*.224));' + #10 +
'        paint=mix(paint,vec3(1.,.954,.855),rim*cap*(.682+.27*glow));' + #10 +
'        paint=mix(paint,vec3(.105,.163,.321)+moonBlue*(rim*.109+lit*.175),night);' + #10 +
'        sky=mix(sky,mix(paint,low,.17),bank*(.68-.54*night));' + #10 +
'        sky=mix(sky,paint,fill*smoothstep(.004,.069,h)*(.984-.48*night));' + #10 +
'    }' + #10 +
'    // Keep the real disc, stars and moon.' + #10 +
'    float disc=smoothstep(.9976,.99995,facing);' + #10 +
'    float stars=smoothstep(.34,.84,max(base.r,base.b))*night;' + #10 +
'    float core=smoothstep(.94,.998,lum(base));' + #10 +
'    sky=mix(sky,base,.024+.095*night);' + #10 +
'    sky=mix(sky,mix(cream,base,.35),disc*(1.-night)*.95);' + #10 +
'    return mix(sky,base,sat(stars+core*.52));' + #10 +
'}' + #10 +
'' + #10 +
'// Five light planes with rounded transitions. Quantise value, never the RGB' + #10 +
'// channels separately: even a very dark jersey keeps its local colour.' + #10 +
'float celValue(float v, float aa) {' + #10 +
'    return .062 + .13*band(v,.113,.025+aa)' + #10 +
'                + .174*band(v,.271,.029+aa)' + #10 +
'                + .210*band(v,.457,.035+aa)' + #10 +
'                + .216*band(v,.655,.038+aa)' + #10 +
'                + .171*band(v,.845,.045+aa);' + #10 +
'}' + #10 +
'' + #10 +
'vec3 palette(vec3 src, float detail, float actor, float road, float facing, vec3 point, float dist) {' + #10 +
'    float night=anime_day.y, evening=anime_day.x;' + #10 +
'    float l=lum(src);' + #10 +
'    float v=sat(l*(1.015+.37*night));' + #10 +
'    float plane=celValue(v,min(.047,detail*.45));' + #10 +
'    float paint=mix(v,plane,.52+.24*actor-.323*road);' + #10 +
'    float value=mix(paint,.82*v+.10*plane,night);' + #10 +
'    float warm=band(v,.365,.155);' + #10 +
'    vec3 neutral=mix(ink,indigo,smoothstep(.04,.31,v));' + #10 +
'    vec3 shade=mix(vec3(.045,.127,.175),vec3(.078,.110,.235),night);' + #10 +
'    vec3 tint=mix(neutral,peach,warm);' + #10 +
'    vec3 colour=src-vec3(l);' + #10 +
'    vec3 art=vec3(value)+colour*(1.19+.106*actor-.25*evening);' + #10 +
'    // Keep flesh and skin highlights peach under the orange sunset.' + #10 +
'    float skin=actor*band(src.r-src.g,.049,.043)*band(src.g-src.b,.04,.027);' + #10 +
'    art=mix(art,peach+(value-lum(peach)),skin*(.17+.46*evening));' + #10 +
'    art+=(tint-lum(tint))*(.35-.20*actor);' + #10 +
'    art=mix(art,shade,.31*(1.-smoothstep(.0,.225,v)));' + #10 +
'    // A ribbon of warm ochre in meadows; dark canopies stay blue-green.' + #10 +
'    float vivid=smoothstep(.014,.092,min(src.g-src.b,src.g-.905*src.r));' + #10 +
'    float green=vivid*(1.-actor)*(1.-road);' + #10 +
'    float yell=smoothstep(.32,1.04,src.r/max(.01,src.g));' + #10 +
'    float sun=sat(v*1.157+.153*yell);' + #10 +
'    // Sunlit fields are grouped into broad patches of yellow and ochre.' + #10 +
'    // The patches live on the terrain, even when the camera moves.' + #10 +
'    float brush=0.;' + #10 +
'    if (green>.01 && dist<194.) {' + #10 +
'        vec2 q=point.xz*mat2(.31,-.24,.14,.53);' + #10 +
'        brush=(noise2d(q)-.5)*.136;' + #10 +
'        brush+=(noise2d(q*vec2(4.,12.)+3.1)-.5)*.065*(1.-smoothstep(20.,74.,dist));' + #10 +
'        brush*=1.-smoothstep(65.,194.,dist);' + #10 +
'    }' + #10 +
'    sun=sat(sun+.036+.016*cos(6.2831853*(anime_world.z-.475))+brush);' + #10 +
'    vec3 grass=mix(ink,vec3(.066,.314,.293),smoothstep(.084,.32,sun));' + #10 +
'    grass=mix(grass,vec3(.609,.638,.214),band(sun,.421,.088));' + #10 +
'    grass=mix(grass,mix(amber,vec3(.987,.814,.339),sun*.47),band(sun,.592,.073));' + #10 +
'    grass+=.54*(value-lum(grass))+brush*.3;' + #10 +
'    art=mix(art,grass,green*(.89-.45*night));' + #10 +
'    // The local road plane shades from slate to dusty rose. White lane' + #10 +
'    // markings and sunlit edges keep their brightness.' + #10 +
'    vec3 pavement=mix(indigo,vec3(.631,.505,.465),band(v,.414,.206));' + #10 +
'    pavement+=.732*(.9*paint+.10*v-lum(pavement));' + #10 +
'    art=mix(art,pavement,road*(.922-.49*night)*(1.-smoothstep(.68,.90,v)));' + #10 +
'    float scarlet=smoothstep(.11,.40,src.r-max(src.g,src.b));' + #10 +
'    art=mix(art,cherry+(value-lum(cherry)),scarlet*.25*(1.-night)*(1.-skin));' + #10 +
'    float cool=sat(.13+.51*(1.-warm)-.21*actor);' + #10 +
'    art+=vec3(-.051,.004,.046)*cool*(1.-.6*actor);' + #10 +
'    art+=vec3(.11,.031,-.052)*warm*(.25+.37*evening)*(1.-skin)*(1.-night);' + #10 +
'    // Cold shadows but warm direct lights at night. Keep very bright' + #10 +
'    // emitters close to their real colour for signals and lamps.' + #10 +
'    // Keep snow whites cool, with lavender shadow planes instead of ochre.' + #10 +
'    float grey=1.-smoothstep(.069,.233,length(colour));' + #10 +
'    float frost=anime_world.y*grey*(1.-actor)*(1.-road)*smoothstep(.24,.74,v);' + #10 +
'    vec3 snow=mix(vec3(.443,.557,.759),vec3(.958,.981,1.),band(v,.615,.101));' + #10 +
'    snow+=.47*(v-lum(snow));' + #10 +
'    art=mix(art,snow,frost*(1.-night)*.924);' + #10 +
'    vec3 dark=ink*.24+vec3(.71,.91,1.44)*v+colour*1.25;' + #10 +
'    art=mix(art,dark*1.15+vec3(.013,.023,.042),night*(1.-smoothstep(.21,.60,v))*.91);' + #10 +
'    art+=vec3(.038,.019,.009)*sq(sat(facing))*warm*(1.-night);' + #10 +
'    return mix(art,src,smoothstep(.86,.995,l)*.62);' + #10 +
'}' + #10 +
'' + #10 +
'vec3 paintedWater(vec3 src, vec3 point, float dist, float facing, float aa) {' + #10 +
'    float night=anime_day.y, evening=anime_day.x;' + #10 +
'    float v=lum(src);' + #10 +
'    float tone=celValue(v,.045);' + #10 +
'    vec3 water=mix(ink,sea,smoothstep(.02,.48,v));' + #10 +
'    water=mix(water,vec3(.47,.807,.742),smoothstep(.415,.78,v));' + #10 +
'    water+=.41*(tone-lum(water));' + #10 +
'    water=mix(water,mix(indigo,vec3(.216,.435,.571),v),night*.84);' + #10 +
'    water=mix(water,src,.24+night*.22);' + #10 +
'    // Highlight the original wave crests and cut them into brush dashes' + #10 +
'    // of varying length. The pattern is anchored to the water surface.' + #10 +
'    float fade=1.-smoothstep(.095,.58,aa*dist);' + #10 +
'    vec2 p=point.xz*vec2(.43,3.94);' + #10 +
'    float streak=noise2d(p+noise2d(point.xz*.19)*1.3);' + #10 +
'    float flash=band(streak+v*.63,.975,.052+aa*dist*.52);' + #10 +
'    float shine=.33+.52*sq(sat(facing));' + #10 +
'    water=mix(water,mix(cream,peach,evening),flash*fade*shine*(1.-night*.83));' + #10 +
'    // Broken light on the far water still reads as horizontal strokes.' + #10 +
'    // Sample in view direction once world depth no longer has the precision.' + #10 +
'    vec3 ray=(point-anime_eye)/max(.001,dist);' + #10 +
'    float span=smoothstep(82.,298.,dist);' + #10 +
'    if(span>0.) {' + #10 +
'        // Bright broken strokes run parallel to the visible horizon.' + #10 +
'        float level=ray.y*298.;' + #10 +
'        float row=floor(level);' + #10 +
'        float waves=noise2d(ray.xz*46.+row*vec2(.55,7.045));' + #10 +
'        float waves2=noise2d(ray.xz*13.8+vec2(.34,1.)*level*.33);' + #10 +
'        float fleck=band(waves,.784,.033+aa*55.);' + #10 +
'        fleck*=smoothstep(.0,.25,fract(level))*(1.-smoothstep(.45,.986,fract(level)));' + #10 +
'        waves=mix(waves2,waves,.17);' + #10 +
'        vec3 ocean=mix(vec3(.078,.391,.527),sea,band(waves,.38,.132));' + #10 +
'        ocean=mix(ocean,indigo,night*.78);' + #10 +
'        water=mix(water,ocean,span*.689);' + #10 +
'        water=mix(water,mix(cream,peach,evening),fleck*span*(.455+.45*sq(sat(facing)))*(1.-night*.81));' + #10 +
'    }' + #10 +
'    return mix(water,src,smoothstep(.79,.97,v));' + #10 +
'}' + #10 +
'' + #10 +
'void main() {' + #10 +
'    ivec2 p=screen_position();' + #10 +
'    vec4 raw=readColor(p);' + #10 +
'    float d=readDepth(p);' + #10 +
'    bool sky=d>=1.;' + #10 +
'    // Same depth convention as the outdoor lighting pass, with infinite' + #10 +
'    // far planes and the drFar range of the main viewport.' + #10 +
'    vec4 h=anime_inverse*vec4(screenf_01_position*2.-1.,sky ? 0. : (d-.1)*(2./.9)-1.,1.);' + #10 +
'    vec3 rel=(h.xyz*mat3(anime_view))/max(h.w,1.e-7);' + #10 +
'    float dist=max(.00001,length(rel));' + #10 +
'    vec3 ray=rel/dist;' + #10 +
'    vec3 sun=anime_sun*inversesqrt(max(.00001,dot(anime_sun,anime_sun)));' + #10 +
'    float facing=dot(ray,sun);' + #10 +
'    float aa=1./max(128.,float(screen_height));' + #10 +
'    if (sky) {' + #10 +
'        gl_FragColor=vec4(islandHorizon(ray,cloudSky(ray,raw.rgb,facing,aa),facing,aa),1.);' + #10 +
'        return;' + #10 +
'    }' + #10 +
'    float code=floor(raw.a*255.+.5);' + #10 +
'    bool paintedSkin=code==253.;' + #10 +
'    float actor=(paintedSkin || code==254.) ? 1. : 0.;' + #10 +
'    float road=(code>=239. && code<=252.) || code==236. ? 1. : 0.;' + #10 +
'    float lit=1.-smoothstep(.0,.90,raw.a);' + #10 +
'    float night=anime_day.y;' + #10 +
'    float horizon=smoothstep(.0,.37,abs(ray.y));' + #10 +
'    float farInk=1.-smoothstep(68.,285.,dist);' + #10 +
'    vec3 base=raw.rgb;' + #10 +
'    float line=0., glint=0., detail=0.;' + #10 +
'    if (farInk>.0 && code!=235.) {' + #10 +
'        ivec2 last=ivec2(screen_width-1,screen_height-1);' + #10 +
'        int width=int(clamp(floor(float(screen_height)/855.+.5),1.,3.));' + #10 +
'        ivec2 w=max(p-ivec2(width,0),ivec2(0)), e=min(p+ivec2(width,0),last);' + #10 +
'        ivec2 s=max(p-ivec2(0,width),ivec2(0)), n=min(p+ivec2(0,width),last);' + #10 +
'        vec4 dz=vec4(readDepth(w),readDepth(e),readDepth(s),readDepth(n))-d;' + #10 +
'        // A ratio of inverse depths makes the line independent of near/far.' + #10 +
'        // On uninterrupted sloping pavement opposite differences cancel.' + #10 +
'        dz/=max(1.-d,.0000012);' + #10 +
'        vec2 curve=abs(dz.xz+dz.yw);' + #10 +
'        float relative=max(curve.x,curve.y);' + #10 +
'        vec4 exposed=smoothstep(vec4(.042),vec4(.245),dz);' + #10 +
'        float silhouette=max(max(exposed.x,exposed.y),max(exposed.z,exposed.w));' + #10 +
'        float across=smoothstep(.022,.14,relative);' + #10 +
'        float contour=silhouette*across;' + #10 +
'        float lonely=smoothstep(2.1,3.8,dot(exposed,vec4(1.)));' + #10 +
'        // Line weight falls off on single subpixel leaves, never outlines' + #10 +
'        // passing pixels on the background side of the silhouette.' + #10 +
'        contour*=1.-lonely*.72;' + #10 +
'        vec3 a=readColor(w).rgb,b=readColor(e).rgb,c=readColor(s).rgb,k=readColor(n).rgb;' + #10 +
'        vec4 delta=vec4(lum(a),lum(b),lum(c),lum(k))-lum(base);' + #10 +
'        detail=dot(abs(delta),vec4(.25));' + #10 +
'        vec4 same=1.-smoothstep(vec4(.036+.07*road),vec4(.195+.073*road),abs(delta)+abs(dz)*.74);' + #10 +
'        float center=1.21-.38*road;' + #10 +
'        float sum=center+dot(same,vec4(1.));' + #10 +
'        vec3 filtered=(center*base+a*same.x+b*same.y+c*same.z+k*same.w)/sum;' + #10 +
'        base=mix(base,filtered,farInk*(.91+.09*road-.26*actor));' + #10 +
'        // Flatten the gravel grain into broad tones. Four farther taps are' + #10 +
'        // restricted to near pavement, avoiding wheels and lane boundaries.' + #10 +
'#ifndef GL_ES' + #10 +
'        if(road>.5 && dist<26. && relative<.083) {' + #10 +
'            ivec2 j=ivec2(2*width,width);' + #10 +
'            vec3 t0=readColor(clamp(p-j,ivec2(0),last)).rgb;' + #10 +
'            vec3 t1=readColor(clamp(p+j,ivec2(0),last)).rgb;' + #10 +
'            j=ivec2(j.x,-j.y);' + #10 +
'            vec3 t2=readColor(clamp(p-j,ivec2(0),last)).rgb;' + #10 +
'            vec3 t3=readColor(clamp(p+j,ivec2(0),last)).rgb;' + #10 +
'            vec4 mask=1.-smoothstep(vec4(.071),vec4(.20),' + #10 +
'                abs(vec4(lum(t0),lum(t1),lum(t2),lum(t3))-lum(base)));' + #10 +
'            vec3 tones=(base*1.21+t0*mask.x+t1*mask.y+t2*mask.z+t3*mask.w)/' + #10 +
'                       (1.21+dot(mask,vec4(1.)));' + #10 +
'            base=mix(base,tones,.81*(1.-smoothstep(11.,26.,dist)));' + #10 +
'        }' + #10 +
'#endif' + #10 +
'        // Secondary internal strokes on substantial folds and jersey seams.' + #10 +
'        vec2 slopes=delta.yw-delta.xz;' + #10 +
'        float change=max(abs(slopes.x),abs(slopes.y));' + #10 +
'        float fold=smoothstep(.115,.37,change)*(1.-smoothstep(.08,.27,relative));' + #10 +
'        float darkSide=smoothstep(.024,.225,max(max(delta.x,delta.y),max(delta.z,delta.w)));' + #10 +
'        float marks=paintedSkin ? 0. : fold*darkSide*(.122+.457*actor-.086*road);' + #10 +
'        float nearLine=1.-smoothstep(6.,35.,dist);' + #10 +
'        // Isolated grass blades and leaf gaps should not shimmer. Retain' + #10 +
'        // definition at continuous edges and on bikes, people and clothes.' + #10 +
'        vec2 opposite=min(exposed.xz,exposed.yw);' + #10 +
'        float fine=sat(max(opposite.x,opposite.y)+lonely);' + #10 +
'        float weight=mix(.173,.38,nearLine)*(1.-fine*.97)+.46*actor;' + #10 +
'        weight*=mix(.45,1.,sat(smoothstep(.068,.27,change)+actor*.45));' + #10 +
'        line=sat(contour*weight+marks)*farInk;' + #10 +
'        // A fine warm rim on the lit edge, wider on dark riders.' + #10 +
'        vec3 light=mat3(anime_view)*sun;' + #10 +
'        float toward=dot(exposed, max(vec4(-light.x,light.x,-light.y,light.y),vec4(0.)));' + #10 +
'        glint=sat(toward)*(.117*(1.-fine)+.53*actor)*nearLine*(1.-.6*lonely);' + #10 +
'    }' + #10 +
'    vec3 col;' + #10 +
'    if (code==235.) col=paintedWater(base,rel+anime_eye,dist,facing,aa);' + #10 +
'    else col=palette(base,detail,actor,road,facing,rel+anime_eye,dist);' + #10 +
'    // Use the same colour response on both sides of the head/torso' + #10 +
'    // seam. Retain the painted lids and cheeks below evening light.' + #10 +
'    if(paintedSkin) col=mix(base,col,.26+.36*night);' + #10 +
'    vec3 shade=mix(ink*.60,vec3(.024,.039,.096),night);' + #10 +
'    col=mix(col,min(col,shade),line*(1.-.85*lit));' + #10 +
'    col=mix(col,mix(peach,moonBlue,night),glint*.65*(1.-night*.59));' + #10 +
'    // Receding scenery separates into cool, increasingly pale planes.' + #10 +
'    float fall=(1.-horizon*.33)*(.14*smoothstep(28.,119.,dist)+' + #10 +
'               .24*smoothstep(102.,320.,dist)+.35*smoothstep(260.,990.,dist));' + #10 +
'    vec3 farColour=mix(hills,vec3(.744,.827,.857),smoothstep(70.,1120.,dist));' + #10 +
'    farColour=mix(farColour,vec3(.78,.566,.535),anime_day.x*.37*sat(.5+.5*facing));' + #10 +
'    farColour=mix(farColour,vec3(.117,.165,.294),night);' + #10 +
'    col=mix(col,farColour,fall*(1.-.82*lit)*(code==235. ? .373 : 1.));' + #10 +
'    col=mix(col,base,lit*.82);' + #10 +
'    gl_FragColor=vec4(clamp(col,0.,1.),1.);' + #10 +
'}'
