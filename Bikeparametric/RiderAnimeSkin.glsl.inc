'// Coordinates follow the rest face of each actor in metres. Lash strips,' + #10 +
'// eyebrows and the mouth seam are carried by the existing expression rig.' + #10 +
'#if defined(RIDER_PORTRAIT_SHAPE) || defined(RIDER_ANIME_BODY)' + #10 +
'uniform float rsAnimeFace;' + #10 +
'uniform vec4 raLook;' + #10 +
'const vec3 raSkinBase=vec3(.56,.355,.255);' + #10 +
'#endif' + #10 +
'#ifdef RIDER_PORTRAIT_SHAPE' + #10 +
'// Rest proportions and personal features are part of the material, not' + #10 +
'// a random pattern indexed by render order.' + #10 +
'uniform vec4 raFeatures;' + #10 +
'float raInk=0.;' + #10 +
'float raHighlight=0.;' + #10 +
'float raMark(float distanceToLine,float width,float aa){' + #10 +
'    return (1.-smoothstep(width-aa,width+aa,abs(distanceToLine)))*min(1.,width/max(aa,.00001));' + #10 +
'}' + #10 +
'void raSkin(inout vec4 c){' + #10 +
'    vec3 p=rsPosition;' + #10 +
'    vec3 e=rsEyeOffset();' + #10 +
'    float side=sign(p.x),x=e.x*side;' + #10 +
'    float pixel=clamp(.56*max(length(dFdx(p)),length(dFdy(p))),.0002,.022);' + #10 +
'    float front=smoothstep(.023,.055,p.z);' + #10 +
'    float angular=mix(1.-raFeatures.x,smoothstep(.064,.072,rsEyeL.y-rsMouth.y),.15);' + #10 +
'    float muse=raLook.w;' + #10 +
'    angular*=1.-.86*muse;' + #10 +
'    vec3 base=raSkinBase;' + #10 +
'    float face=smoothstep(rsMouth.y-.057,rsMouth.y-.017,p.y);' + #10 +
'    float cheek=length((e.xy-vec2(side*.010,-.026))/vec2(.022,.013));' + #10 +
'    float flush=front*(1.-.66*angular+.30*rsFace.w)*(1.-smoothstep(.14,1.13,cheek));' + #10 +
'    base*=mix(vec3(1.),vec3(1.025,1.006,1.017),face);' + #10 +
'    base*=mix(vec3(1.),vec3(1.105,.832,.855),flush);' + #10 +
'    float warmth=muse*front*(1.-smoothstep(.07,1.52,cheek));' + #10 +
'    base*=mix(vec3(1.),vec3(1.12,.91,1.032),warmth);' + #10 +
'    float h=x/.0139;' + #10 +
'    float d=clamp(h,-1.,1.);' + #10 +
'    float upper=.00467*sqrt(max(.0,1.-d*d))+.00046*d;' + #10 +
'    float bottom=-.0038*sqrt(max(.0,1.-d*d))+.00046*d;' + #10 +
'    float wing=.0014+max(0.,x-.0110)*mix(.51,.065,angular);' + #10 +
'    float rim=mix(upper,wing,smoothstep(.010,.014,x))+.00036*raFeatures.y*d;' + #10 +
'    float eye=front*(1.-smoothstep(.014,.028,abs(e.z)));' + #10 +
'    float thickness=mix(.00056,.00125,smoothstep(-.014,.011,x));' + #10 +
'    thickness*=(1.-.26*angular)*(1.-.98*smoothstep(.011,.018-.003*angular,x));' + #10 +
'    float lid=raMark(e.y-rim-.00025,thickness,pixel)*rsBand(x,-.015,-.009,.014,.018);' + #10 +
'    float closed=raMark(e.y-rim+.00018,.0022,pixel)*rsBand(x,-.014,-.010,.012,.017);' + #10 +
'    float liner=mix(lid,max(lid,closed),smoothstep(.40,.93,rsFace.x));' + #10 +
'    float bottomLine=raMark(e.y-bottom+.00043,.00064,pixel)*rsBand(x,-.013,.003,.011,.015);' + #10 +
'    float fold=raMark(e.y-upper-.0041,.00038,pixel)*rsBand(x,-.012,-.006,.005,.010);' + #10 +
'    // A tapered lash at the outer third, followed by two short flicks.' + #10 +
'    float wingX=x-.010;' + #10 +
'    float flick=raMark(e.y-.0028-.91*wingX,.00065,pixel)*rsBand(x,.009,.011,.012,.014);' + #10 +
'    float outer=raMark(e.y-.0027-.47*wingX,.00055,pixel)*rsBand(x,.011,.014,.017,.020);' + #10 +
'    float velvet=raMark(e.y-rim-.00083,thickness*1.14,pixel)*rsBand(x,-.011,.001,.012,.017);' + #10 +
'    float lash=max(liner,max(.70*bottomLine,.23*fold));' + #10 +
'    lash=max(lash,muse*max(max(flick,outer),velvet));' + #10 +
'    // A compact arch, high on the outside, with a tapered brush tip.' + #10 +
'    float b=clamp((x+.021)/(.048+.002*raFeatures.w),0.,1.);' + #10 +
'    float angle=mix(.0026,.0063,rsBrow.x)+.0024*rsFace.w;' + #10 +
'    float arch=rsBrow.y-.0028+angle*(1.-rsSquare((b-.565)*1.70))-.0020*b;' + #10 +
'    arch+=.0012*(1.-b)-.0007*b-.0019*rsFace.w*(1.-b);' + #10 +
'    arch+=.0011*muse*(1.-rsSquare(2.*b-1.));' + #10 +
'    arch+=raFeatures.y*(b-.48)*.0034;' + #10 +
'    arch-=.0023*smoothstep(.69,1.,b);' + #10 +
'    float bw=mix(.00183,.00020,b*b)*clamp(rsBrow.z,.76,1.3)*(1.+.40*angular-.13*muse);' + #10 +
'    float brow=raMark(e.y-arch,bw,pixel)*rsBand(b,0.,.091,.80,1.);' + #10 +
'    float dark=max(eye*lash,front*brow*clamp(rsBrow.w+.32-.14*muse,.68,1.));' + #10 +
'    vec3 m=p-rsMouth;' + #10 +
'    float lipWidth=1.-smoothstep(.016,.025+raFeatures.z*.002,abs(m.x));' + #10 +
'    float seam=m.y-.0012*rsSquare(m.x/.021);' + #10 +
'    float nearMouth=smoothstep(.048,.078,p.z);' + #10 +
'    float smile=raMark(seam,.00114,pixel)*lipWidth;' + #10 +
'    float lip=(1.-smoothstep(.004,.006+pixel,abs(seam+.0011)))*lipWidth*nearMouth;' + #10 +
'    base=mix(base,base*vec3(1.08,.67,.68),lip*(.48+.21*raFeatures.z-.1*angular));' + #10 +
'    float lower=raMark(seam+.00225,.00255,pixel)*lipWidth;' + #10 +
'    base=mix(base,base*vec3(1.18,.53,.70),.59*muse*lower*nearMouth);' + #10 +
'    float cavity=max(0.,rsSkinMark)*mix(.48,1.,1.-smoothstep(.011,.026,abs(m.y)));' + #10 +
'    float noseY=mix(rsMouth.y,rsEyeL.y,.437);' + #10 +
'    float nx=abs(p.x);' + #10 +
'    float nose=front*raMark(p.y-noseY+.0023-.43*nx,.00084,pixel)*rsBand(nx,.0,.002,.005,.009);' + #10 +
'    float bridge=rsBand(p.y-noseY,-.004,.002,.007,.021);' + #10 +
'    float wedge=p.x+.27*(p.y-noseY);' + #10 +
'    float nosePlane=bridge*front*rsBand(wedge,-.001,.002,.006,.010);' + #10 +
'    base*=mix(vec3(1.),vec3(.81,.683,.69),nosePlane);' + #10 +
'    float line=max(dark,max(max(smile*nearMouth,(.71-.15*muse)*nose),cavity));' + #10 +
'    float z=1.-smoothstep(.78,1.,length(vec2((p.x+.0018)/.0017,(p.y-noseY-.006)/.0019)));' + #10 +
'    float lipGlint=raMark(seam+.0044,.00068,pixel)*(1.-smoothstep(.002,.006,abs(m.x+.005)));' + #10 +
'    raHighlight=max(z*front*.55,lipGlint*nearMouth*(.43+.32*muse))*(1.-smoothstep(.0008,.0028,pixel));' + #10 +
'    // Short, oblique marks on the cheeks only when resolved.' + #10 +
'    float blushMark=abs(fract((x+e.y*.4)*222.)-.5);' + #10 +
'    float marks=raMark(blushMark,.071,pixel*220.)*flush*(1.-smoothstep(.00075,.00165,pixel));' + #10 +
'    base*=vec3(1.,1.-.24*marks,1.-.20*marks);' + #10 +
'    raInk=clamp(line,0.,1.);' + #10 +
'    c.rgb=base;' + #10 +
'    rsApplySkinTone(c);' + #10 +
'    rsAlbedo=c.rgb;' + #10 +
'    rsFilm=0.;rsOrbit=0.;rsThin=0.;rsCrease=0.;' + #10 +
'}' + #10 +
'#endif' + #10 +
'#ifdef RIDER_ANIME_BODY' + #10 +
'void raBody(inout vec4 c){' + #10 +
'    c.rgb=raSkinBase;' + #10 +
'    rsApplySkinTone(c);' + #10 +
'    // Ribbed cuffs and two team stripes follow the calf, even in a deep' + #10 +
'    // squat. They end above the walking shoe and under any trousers.' + #10 +
'    if(raLook.w>.5){' + #10 +
'        float y=rsPosition.y;' + #10 +
'        float aa=clamp(.65*fwidth(y),.0004,.022);' + #10 +
'        float top=mix(.19,.369,step(.06,raLook.g-raLook.r));' + #10 +
'        float tall=step(.24,top);' + #10 +
'        vec3 sock=mix(vec3(.929,.886,.805),vec3(.024,.041,.105),tall);' + #10 +
'        float cuff=1.-smoothstep(.028-aa,.028+aa,abs(y-top+.035));' + #10 +
'        float stripe=1.-smoothstep(.007-aa,.007+aa,abs(abs(y-top+.039)-.012));' + #10 +
'        sock=mix(sock,raLook.rgb,cuff*.94);' + #10 +
'        sock=mix(sock,mix(vec3(.025,.038,.071),vec3(.98,.951,.894),tall),stripe);' + #10 +
'        c.rgb=mix(c.rgb,sock,1.-smoothstep(top-aa,top+aa,y));' + #10 +
'    }' + #10 +
'    rsAlbedo=c.rgb;' + #10 +
'    rsFilm=0.;' + #10 +
'}' + #10 +
'#endif' + #10 +
'#if defined(RIDER_PORTRAIT_SHAPE) || defined(RIDER_ANIME_BODY)' + #10 +
'// One light response, including the ears, neck, bare shoulders and hands.' + #10 +
'// Exposure includes the shadow map, the sky and local lights. The wide' + #10 +
'// shade band keeps soft turns, the centre step supplies the cel edge.' + #10 +
'float raSky=0.;' + #10 +
'vec3 raLitSkin(vec3 raw,vec3 n,vec3 view){' + #10 +
'    vec3 k=vec3(.29,.62,.09);' + #10 +
'    float exposure=dot(max(raw,vec3(0.)),k)/max(.029,dot(rsAlbedo,k));' + #10 +
'    float light=mix(smoothstep(.14,.94,exposure),smoothstep(.355,.55,exposure),.63);' + #10 +
'    // The soft sky fill comes from the same world hemisphere as the' + #10 +
'    // scene. It models the cheek and the underside of the moving chin' + #10 +
'    // even if the whole character is in shadow.' + #10 +
'    float litPlane=smoothstep(-.35,.27,raSky);' + #10 +
'    vec3 dark=mix(vec3(.538,.439,.49),vec3(.775,.707,.723),litPlane);' + #10 +
'    vec3 warm=mix(dark,vec3(.976,.943,.959),light);' + #10 +
'    warm*=1.-.058*(1.-smoothstep(-.46,-.20,raSky));' + #10 +
'    float rim=1.-smoothstep(.025,.215,abs(dot(n,normalize(view))));' + #10 +
'    warm*=mix(vec3(1.),vec3(.887,.841,.861),rim);' + #10 +
'    return mix(rsAlbedo*warm,raw,.106);' + #10 +
'}' + #10 +
'#endif' + #10 +
'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
'#ifdef RIDER_PORTRAIT_SHAPE' + #10 +
'    if(rsAnimeFace>.5){' + #10 +
'        vec3 p=rsPosition;' + #10 +
'        vec3 skin=raLitSkin(c.rgb,n,v.xyz);' + #10 +
'        // Faint contact shadow where the head projects over the neck.' + #10 +
'        // Fade under the jaw and at the sides, continuing round the ear.' + #10 +
'        float throat=p.y-rsMouth.y;' + #10 +
'        float fall=rsBand(throat,-.129,-.054,-.031,.003);' + #10 +
'        float depth=1.-smoothstep(.009,.068,p.z);' + #10 +
'        float occ=fall*depth*smoothstep(-.046,.009,p.z);' + #10 +
'        skin*=mix(vec3(1.),vec3(.81,.758,.78),occ);' + #10 +
'        float brow=p.y-rsEyeL.y;' + #10 +
'        float hairline=brow+.007*rsSquare(p.x/.053);' + #10 +
'        float shade=smoothstep(.018,.042,hairline)*smoothstep(.028,.073,p.z);' + #10 +
'        skin*=mix(vec3(1.),vec3(.856,.785,.799),shade*(.31+.69*raLook.w));' + #10 +
'        float cheeks=smoothstep(.012,.077,p.z)*rsBand(throat,-.045,.0,.077,.124);' + #10 +
'        skin*=mix(vec3(1.),vec3(1.050,1.046,1.047),cheeks);' + #10 +
'        vec3 tone=vec3(.006,.003,.010)+raLook.w*(vec3(.010,.004,.007)+.013*raLook.rgb);' + #10 +
'        skin+=raHighlight*vec3(.38,.303,.226);' + #10 +
'        c.rgb=mix(skin,tone,raInk);' + #10 +
'    }' + #10 +
'#elif defined(RIDER_ANIME_BODY)' + #10 +
'    if(rsAnimeFace>.5 && rsThermal<.5)c.rgb=raLitSkin(c.rgb,n,v.xyz);' + #10 +
'#endif' + #10 +
'}' + #10 +
''
