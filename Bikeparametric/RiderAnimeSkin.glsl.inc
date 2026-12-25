'// Coordinates follow the rest face of each actor in metres. Lash strips,' + #10 +
'// eyebrows and the mouth seam are carried by the existing expression rig.' + #10 +
'#if defined(RIDER_PORTRAIT_SHAPE) || defined(RIDER_ANIME_BODY)' + #10 +
'uniform float rsAnimeFace;' + #10 +
'uniform vec4 raLook;' + #10 +
'const vec3 raSkinBase=vec3(.589,.363,.245);' + #10 +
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
'    angular=clamp(angular,0.,1.)*(1.-.86*muse);' + #10 +
'    float sport=smoothstep(.02,.48,angular)*(1.-muse);' + #10 +
'    vec3 base=raSkinBase;' + #10 +
'    float face=smoothstep(rsMouth.y-.057,rsMouth.y-.017,p.y);' + #10 +
'    float cheek=length((e.xy-vec2(side*.010,-.026))/vec2(.022,.013));' + #10 +
'    float flush=front*(1.-.66*angular+.30*rsFace.w)*(1.-smoothstep(.14,1.13,cheek));' + #10 +
'    base*=mix(vec3(1.),vec3(1.025,1.006,1.017),face);' + #10 +
'    base*=mix(vec3(1.),vec3(1.105,.832,.855),flush);' + #10 +
'    float warmth=muse*front*(1.-smoothstep(.07,1.52,cheek));' + #10 +
'    base*=mix(vec3(1.),vec3(1.12,.91,1.032),warmth);' + #10 +
'    // A soft socket and two ink widths tie the lid to the brow. The iris' + #10 +
'    // and eyelid geometry remain free to turn and blink independently.' + #10 +
'    float socket=rsBand(e.y,.002,.006,.010,.018)*rsBand(x,-.018,-.012,.010,.022);' + #10 +
'    base*=mix(vec3(1.),vec3(.87,.75,.73),socket*front);' + #10 +
'    float h=x/.0139;' + #10 +
'    float d=clamp(h,-1.,1.);' + #10 +
'    float upper=.00467*sqrt(max(.0,1.-d*d))+.00046*d;' + #10 +
'    float bottom=-.00443*sqrt(max(.0,1.-d*d))+.00046*d;' + #10 +
'    float wing=.0014+max(0.,x-.0110)*mix(.51,.065,angular);' + #10 +
'    float rim=mix(upper,wing,smoothstep(.010,.014,x))+.00036*raFeatures.y*d;' + #10 +
'    float eye=front*(1.-smoothstep(.014,.028,abs(e.z)));' + #10 +
'    float thickness=mix(.00056,.00125,smoothstep(-.014,.011,x));' + #10 +
'    thickness*=(1.-.26*angular)*(1.-.98*smoothstep(.011,.018-.003*angular,x));' + #10 +
'    float lid=raMark(e.y-rim-.00025,thickness,pixel)*rsBand(x,-.015,-.009,.014,.018);' + #10 +
'    float closed=raMark(e.y-rim+.00018,.0022,pixel)*rsBand(x,-.014,-.010,.012,.017);' + #10 +
'    float liner=mix(lid,max(lid,closed),smoothstep(.40,.93,rsFace.x));' + #10 +
'    float bottomLine=raMark(e.y-bottom+.00014,.00060,pixel)*rsBand(x,-.010,-.002,.011,.015);' + #10 +
'    float flank=raMark(e.y+.0017+.42*(x-.013),.00044,pixel)*rsBand(x,.010,.012,.014,.016);' + #10 +
'    float flickLow=raMark(e.y+.0027+.56*(x-.011),.00039,pixel)*rsBand(x,.009,.0105,.012,.013);' + #10 +
'    bottomLine=max(bottomLine,max(flank,flickLow)*muse);' + #10 +
'    float fold=raMark(e.y-upper-.0040,.00048,pixel)*rsBand(x,-.012,-.006,.005,.010);' + #10 +
'    // A tapered lash at the outer third, followed by two short flicks.' + #10 +
'    float wingX=x-.010;' + #10 +
'    float flick=raMark(e.y-.0028-.91*wingX,.00065,pixel)*rsBand(x,.009,.011,.012,.014);' + #10 +
'    float outer=raMark(e.y-.0027-.47*wingX,.00055,pixel)*rsBand(x,.011,.014,.017,.020);' + #10 +
'    float velvet=raMark(e.y-rim-.00083,thickness*1.14,pixel)*rsBand(x,-.011,.001,.012,.017);' + #10 +
'    float lash=max(liner,max(.79*bottomLine,.36*fold));' + #10 +
'    lash=max(lash,muse*max(max(flick,outer),velvet));' + #10 +
'    float sweep=raMark(e.y-rim-.00071,.00136,pixel)*rsBand(x,-.009,-.001,.009,.017);' + #10 +
'    lash=max(lash,sweep*.96*sport);' + #10 +
'    // A compact arch, high on the outside, with a tapered brush tip.' + #10 +
'    float b=clamp((x+.021)/(.048+.002*raFeatures.w),0.,1.);' + #10 +
'    float intent=clamp(-rsFace.z,0.,1.)*smoothstep(.02,.23,rsFace.w);' + #10 +
'    float angle=mix(.0026,.0063,rsBrow.x)+.0024*rsFace.w+.0019*intent;' + #10 +
'    float arch=rsBrow.y-.0033+angle*(1.-rsSquare((b-.565)*1.70))-.0020*b;' + #10 +
'    arch+=.0012*(1.-b)-.0007*b-(.0019*rsFace.w+.0015*intent)*(1.-b);' + #10 +
'    arch+=.0011*muse*(1.-rsSquare(2.*b-1.));' + #10 +
'    arch+=raFeatures.y*(b-.48)*.0034;' + #10 +
'    arch-=.0023*smoothstep(.69,1.,b);' + #10 +
'    arch+=sport*(.00036+.0089*(b-.48))+.0015*muse;' + #10 +
'    arch-=sport*.0014*smoothstep(.65,.94,b);' + #10 +
'    float bw=mix(.00192,.00006,b*b)*clamp(rsBrow.z,.76,1.3)*(1.+.87*sport-.017*muse);' + #10 +
'    float brow=raMark(e.y-arch,bw,pixel)*rsBand(b,0.,.091,.80,1.);' + #10 +
'    float dark=max(eye*lash,front*brow*clamp(rsBrow.w+.32-.14*muse,.68,1.));' + #10 +
'    vec3 m=p-rsMouth;' + #10 +
'    float lipWidth=1.-smoothstep(.020,.025+raFeatures.z*.002,abs(m.x));' + #10 +
'    float seam=m.y-.00103*rsSquare(m.x/.021);' + #10 +
'    float nearMouth=smoothstep(.048,.078,p.z);' + #10 +
'    // A tangent to the lip curls through several millimetres of depth' + #10 +
'    // in one pixel. Filter the ink across the seam, not along that fold.' + #10 +
'    float soft=clamp(-rsFace.z,0.,1.);' + #10 +
'    float edgeAA=mix(pixel,clamp(.53*fwidth(seam),.00024,.00110),soft);' + #10 +
'    float smile=raMark(seam,.00084+.00014*muse+.00056*soft,edgeAA)*lipWidth;' + #10 +
'    float corner=length(vec2(abs(m.x)-.0197,m.y-.0008));' + #10 +
'    smile=max(smile,raMark(corner,.00164,pixel)*(1.-soft));' + #10 +
'    float lip=(1.-smoothstep(.004,.006+pixel,abs(seam+.0011)))*lipWidth*nearMouth;' + #10 +
'    base=mix(base,base*vec3(1.08,.67,.68),lip*(.48+.21*raFeatures.z-.1*angular));' + #10 +
'    float lower=raMark(seam+.00225,.00255,pixel)*lipWidth;' + #10 +
'    base=mix(base,base*vec3(1.18,.53,.70),.45*muse*lower*nearMouth);' + #10 +
'    float lipShade=rsBand(seam,-.011,-.008,-.007,-.005)*(1.-smoothstep(.004,.012,abs(m.x)));' + #10 +
'    base*=mix(vec3(1.),vec3(.87,.75,.74),nearMouth*lipShade);' + #10 +
'    float cavity=max(0.,rsSkinMark)*mix(.48,1.,1.-smoothstep(.011,.026,abs(m.y)));' + #10 +
'    float noseY=mix(rsMouth.y,rsEyeL.y,.397+.024*muse);' + #10 +
'    float nx=abs(p.x);' + #10 +
'    float nose=front*raMark(p.y-noseY+.0023-.40*nx,.00089,pixel)*rsBand(nx,.0,.001,.005,.008);' + #10 +
'    float nostril=raMark(p.y-noseY-.001+.18*abs(nx-.007),.00087,pixel)*rsBand(nx,.002,.005,.009,.013);' + #10 +
'    nose=max(nose,front*nostril*(.58+.29*sport));' + #10 +
'    float bridge=rsBand(p.y-noseY,-.003,.003,.007+.010*sport,.020+.012*sport);' + #10 +
'    float wedge=p.x+.27*(p.y-noseY);' + #10 +
'    float nosePlane=bridge*front*rsBand(wedge,-.0006,.00085,.004+.003*sport,.007+.005*sport);' + #10 +
'    float ridge=raMark(wedge-.00057,.00056,pixel)*bridge*front*sport;' + #10 +
'    nose=max(nose,ridge);' + #10 +
'    base*=mix(vec3(1.),vec3(.78,.608,.59),nosePlane);' + #10 +
'    float line=max(dark,max(max(smile*nearMouth,(.78-.19*muse)*nose),cavity));' + #10 +
'    if(abs(p.x)>.068 && p.z<.020){' + #10 +
'        vec2 loop=vec2((p.z+.009+.27*(m.y-.041))/.011,(m.y-.041)/.023);' + #10 +
'        float ear=smoothstep(.068,.078,abs(p.x))*rsBand(m.y,.011,.022,.063,.071);' + #10 +
'        float shell=length(loop);' + #10 +
'        float edge=raMark(shell-.8,.073,pixel*78.);' + #10 +
'        float bowl=1.-smoothstep(.34,.79,shell);' + #10 +
'        line=max(line,ear*edge*.59);' + #10 +
'        base*=vec3(1.)-vec3(.29,.50,.48)*bowl*ear;' + #10 +
'    }' + #10 +
'    float beam=p.y-noseY-.008;' + #10 +
'    float z=raMark(p.x+.0034+.12*beam,.00165,pixel)*rsBand(beam,-.005,-.003,.0,.007+.006*sport);' + #10 +
'    float lipGlint=raMark(seam+.0042,.00078,pixel)*(1.-smoothstep(.002,.006,abs(m.x+.005)));' + #10 +
'    raHighlight=max(z*front*.90,lipGlint*nearMouth*(.51+.32*muse))*(1.-smoothstep(.0008,.0028,pixel));' + #10 +
'    // Short, oblique marks on the cheeks only when resolved.' + #10 +
'    float blushMark=abs(fract((x-e.y*.65)*175.)-.5);' + #10 +
'    float marks=raMark(blushMark,.072,pixel*166.)*flush*(1.-smoothstep(.00075,.00165,pixel));' + #10 +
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
'        // Long shadows under the hem and between the knees. All small' + #10 +
'        // details share the 1.80 m rest frame, including bent limbs.' + #10 +
'        float x=abs(rsPosition.x),z=rsPosition.z;' + #10 +
'        float near=1.-smoothstep(.003,.012,aa);' + #10 +
'        float thigh=smoothstep(.634,.714,y)*(1.-smoothstep(.84,.9,y));' + #10 +
'        float hem=smoothstep(.676,.710,y+(.109-x)*.24);' + #10 +
'        float inner=1.-smoothstep(.061,.098,x);' + #10 +
'        float shade=thigh*(.23*hem+.32*inner);' + #10 +
'        float sun=0.;' + #10 +
'        if(y>.405 && y<.622){' + #10 +
'            float d=x-.115+.17*(y-.50);' + #10 +
'            float front=smoothstep(-.032,.021,z);' + #10 +
'            float kneecap=length(vec2(d/.039,(y-.502)/.044));' + #10 +
'            float knee=1.-smoothstep(.72,.92,kneecap);' + #10 +
'            float joint=1.-smoothstep(.005,.010,abs(.030+d+.29*(y-.50)));' + #10 +
'            float fall=1.-smoothstep(.019,.059,abs(y-.494));' + #10 +
'            shade+=near*front*fall*(.125+.26*joint-.16*knee);' + #10 +
'            float fleck=length(vec2(d-.019+.21*(y-.51),.44*(y-.524)));' + #10 +
'            sun=front*near*(1.-smoothstep(.003,.009,fleck))*.54;' + #10 +
'        }' + #10 +
'        if(y>.973 && y<1.17){' + #10 +
'            float front=smoothstep(.031,.062,z);' + #10 +
'            float seam=x-.073-.44*abs(y-1.066);' + #10 +
'            float muscle=1.-smoothstep(.007,.028,abs(seam));' + #10 +
'            float line=1.-smoothstep(.001,.009,x);' + #10 +
'            float navel=length(vec2(x,.54*(y-1.057)));' + #10 +
'            float hollow=1.-smoothstep(.002,.005+aa,navel);' + #10 +
'            float fade=smoothstep(.989,1.023,y)*(1.-smoothstep(1.127,1.16,y));' + #10 +
'            shade+=front*near*fade*(.134*muscle+.147*line+.57*hollow);' + #10 +
'            sun+=front*near*fade*(1.-smoothstep(.013,.036,abs(x-.032)))*.13;' + #10 +
'        }' + #10 +
'        c.rgb*=vec3(1.)-vec3(.77,.98,.957)*shade+vec3(1.,.84,.53)*sun;' + #10 +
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
'    float nv=abs(dot(n,normalize(view)));' + #10 +
'    float rim=1.-smoothstep(.025,.215,nv);' + #10 +
'    warm*=mix(vec3(1.),vec3(.887,.841,.861),rim);' + #10 +
'    // Reserve a narrow taper for ink and put the sunlit edge just' + #10 +
'    // inside it. Shoulder, face and bare limb use the same falloff.' + #10 +
'    float lightEdge=smoothstep(.052,.126,nv)*(1.-smoothstep(.230,.407,nv));' + #10 +
'    float energy=(.27+.73*light)*smoothstep(-.49,.22,raSky);' + #10 +
'    vec3 fill=rsAlbedo*warm*vec3(1.136,1.063,.991);' + #10 +
'    fill+=rsAlbedo*lightEdge*energy*vec3(.98,.82,.59);' + #10 +
'    float contour=(.75-.35*light)*(1.-smoothstep(.024,.135,nv));' + #10 +
'#ifdef RIDER_PORTRAIT_SHAPE' + #10 +
'    // A foreshortened curve can turn away twice under a lifted chin.' + #10 +
'    // Keep the outline on the exposed edge and let the existing contact' + #10 +
'    // shadow take over as the underside rolls back into the neck.' + #10 +
'    float chin=rsBand(rsPosition.y-rsMouth.y,-.087,-.064,-.024,-.009);' + #10 +
'    float inward=1.-smoothstep(.031,.077,rsPosition.z);' + #10 +
'    contour*=1.-.94*chin*inward;' + #10 +
'#endif' + #10 +
'    fill*=1.-contour;' + #10 +
'    if(rsPosition.y>1.376 && rsPosition.y<1.533){' + #10 +
'        float x=abs(rsPosition.x),y=rsPosition.y;' + #10 +
'        float visible=rsBand(y,1.376,1.40,1.48,1.533)*smoothstep(.002,.042,rsPosition.z);' + #10 +
'        float tendon=1.-smoothstep(.003,.009,abs(x-.016-.40*(y-1.43)));' + #10 +
'        float clavicle=1.-smoothstep(.0016,.0059,abs(y-1.426-.22*x));' + #10 +
'        float stroke=clavicle*rsBand(x,.004,.014,.112,.143);' + #10 +
'        float neck=tendon*rsBand(y,1.426,1.455,1.498,1.533);' + #10 +
'        fill*=vec3(1.)-vec3(.37,.54,.52)*visible*max(stroke,.54*neck);' + #10 +
'    }' + #10 +
'    return mix(fill,raw,.085);' + #10 +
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
'        skin*=mix(vec3(1.),vec3(.74,.657,.68),occ);' + #10 +
'        // The soft wedge stays under a moving jaw, even in back light.' + #10 +
'        float under=throat+.086-.87*abs(p.x);' + #10 +
'        float jawShade=smoothstep(-.004,.005,under)*rsBand(throat,-.121,-.086,-.041,-.021);' + #10 +
'        jawShade*=rsBand(p.z,-.016,.005,.034,.064);' + #10 +
'        skin*=mix(vec3(1.),vec3(.83,.695,.66),jawShade);' + #10 +
'        float brow=p.y-rsEyeL.y;' + #10 +
'        float hairline=brow+.007*rsSquare(p.x/.053);' + #10 +
'        float shade=smoothstep(.018,.042,hairline)*smoothstep(.028,.073,p.z);' + #10 +
'        skin*=mix(vec3(1.),vec3(.856,.785,.799),shade*(.31+.69*raLook.w));' + #10 +
'        float cheeks=smoothstep(.012,.077,p.z)*rsBand(throat,-.045,.0,.077,.124);' + #10 +
'        skin*=mix(vec3(1.),vec3(1.132,1.110,1.045),cheeks);' + #10 +
'        vec3 tone=vec3(.006,.003,.010)+raLook.w*(vec3(.010,.004,.007)+.013*raLook.rgb);' + #10 +
'        float oral=max(rsSkinMark,0.)*(1.-smoothstep(.018,.030,abs(p.x)));' + #10 +
'        float tongue=oral*smoothstep(-.001,.0025,rsMouth.y-p.y-11.*p.x*p.x);' + #10 +
'        float breathing=clamp(-rsFace.z,0.,1.);' + #10 +
'        tone+=mix(vec3(.174,.031,.026),vec3(.013,.002,.004),breathing)*oral;' + #10 +
'        tone+=mix(vec3(.34,.081,.078),vec3(.084,.020,.027),breathing)*tongue;' + #10 +
'        // On the moving lower lip the drawn line picks up the colour' + #10 +
'        // inside the mouth. Keep a dark taper at both commissures.' + #10 +
'        float lip=smoothstep(.047,.075,p.z)*(1.-smoothstep(.013,.023,abs(p.x)));' + #10 +
'        lip*=rsBand(throat,-.008,-.004,.0002,.0014);' + #10 +
'        tone+=vec3(.169,.026,.023)*lip*raLook.w*smoothstep(.21,.60,rsFace.y);' + #10 +
'        skin+=raHighlight*vec3(.57,.423,.291);' + #10 +
'        c.rgb=mix(skin,tone,raInk);' + #10 +
'    }' + #10 +
'#elif defined(RIDER_ANIME_BODY)' + #10 +
'    if(rsAnimeFace>.5 && rsThermal<.5)c.rgb=raLitSkin(c.rgb,n,v.xyz);' + #10 +
'#endif' + #10 +
'}' + #10 +
''
