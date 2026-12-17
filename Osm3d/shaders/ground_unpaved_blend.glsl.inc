{ Uses the same atlas, world phase, filtering and optional block randomization
  as adjacent ground. Only evaluated inside an unpaved road's narrow shoulder. }
'vec4 gc_road_land_display=vec4(0.);' + #10 +
'// Power-of-two periods preserve the world phase across rebased tile origins.' + #10 +
'float gcVergeNoise(vec2 world,float frequency,uint seed) {' + #10 +
'    vec2 p=world*frequency,f=fract(p); f=f*f*(3.-2.*f);' + #10 +
'    ivec2 c=ivec2(floor(p)),mask=ivec2(int(4096.*frequency)-1);' + #10 +
'    return mix(mix(rp_stoneKey(c&mask,seed).x,rp_stoneKey((c+ivec2(1,0))&mask,seed).x,f.x),' + #10 +
'               mix(rp_stoneKey((c+ivec2(0,1))&mask,seed).x,rp_stoneKey((c+ivec2(1,1))&mask,seed).x,f.x),f.y);' + #10 +
'}' + #10 +
'// Set once from the high-precision, camera-relative position. Atlas-only' + #10 +
'// programs (including thumbnail / bake passes) keep the flat default.' + #10 +
'vec3 gcRoadEye=vec3(0.);' + #10 +
'vec2 gcRoadDownhill=vec2(0.);' + #10 +
'// Keep every silhouette inside its world cell, including after rotation.' + #10 +
'// Stable coordinates let a leaf straddle asphalt and gravel without jitter.' + #10 +
'vec4 gcRoadScatter(vec2 world,vec2 dx,vec2 dy,float pixel,float amount) {' + #10 +
'    float view=(1.-smoothstep(.025,.090,pixel))*(1.-rz_scene.w);' + #10 +
'    if(view*amount<.004)return vec4(0.);' + #10 +
'    vec2 grid=world*4.;' + #10 +
'    ivec2 c=ivec2(floor(grid))&ivec2(16383);' + #10 +
'    vec3 key=rp_stoneKey(c,0x8a15c937u);' + #10 +
'    vec3 shape=rp_stoneKey(c,0x132b8a4fu);' + #10 +
'    float season=rz_light.w;' + #10 +
'    float fall=smoothstep(.335,.52,season)*(1.-smoothstep(.62,.76,season));' + #10 +
'    float green=smoothstep(.015,.19,season)*(1.-smoothstep(.34,.52,season));' + #10 +
'    // Rare paper, cans and foil persist in the same places all year.' + #10 +
'    float id;' + #10 +
'    vec3 placement=rp_stoneKey(c,0x41ebb217u);' + #10 +
'    float presence=placement.z;' + #10 +
'    float alpha=view*smoothstep(presence*.78,presence*.78+.17,amount);' + #10 +
'    if(key.z<.012)id=12.+floor(3.999*shape.x);' + #10 +
'    else if(key.z<.047)id=10.+step(.5,shape.x);' + #10 +
'    else {' + #10 +
'        float threshold=.095+.035*green+.63*fall;' + #10 +
'        alpha*=1.-smoothstep(threshold-.04,threshold+.04,key.z);' + #10 +
'        if(alpha<.004)return vec4(0.);' + #10 +
'        id=shape.y<green*.82 ? floor(3.999*shape.x) :' + #10 +
'           (shape.y<.86*fall ? 4.+floor(3.999*shape.x) : 8.+step(.5,shape.x));' + #10 +
'    }' + #10 +
'    if(alpha<.003)return vec4(0.);' + #10 +
'    vec2 axis=normalize(placement.xy-vec2(.4999));' + #10 +
'    mat2 rot=mat2(axis,vec2(-axis.y,axis.x));' + #10 +
'    float size=mix(.32,.635,shape.z);' + #10 +
'    vec2 center=.5+(key.xy-.5)*(1.-1.18*size);' + #10 +
'    vec2 local=rot*(fract(grid)-center)/size;' + #10 +
'    float lift=0.;' + #10 +
'#ifndef GL_ES' + #10 +
'    // A low curled sheet with both ends in contact. The existing world' + #10 +
'    // cell owns the only silhouette; fade the relief with projected size.' + #10 +
'    float projected=.25*size/max(.0001,pixel);' + #10 +
'    if(projected>9. && gcRoadEye.y>.02 && shape.y<.62){' + #10 +
'        vec2 sight=rot*gcRoadEye.xz/max(.24,gcRoadEye.y);' + #10 +
'        float relief=(id>=12. ? .049 : .027)*smoothstep(9.,30.,projected);' + #10 +
'        vec2 shift=sight*relief;' + #10 +
'        shift*=min(1.,.068/max(length(shift),.00001));' + #10 +
'        float weight=clamp(1.-4.*dot(local,local),0.,1.);' + #10 +
'        vec2 probe=local+shift*weight;' + #10 +
'        lift=clamp(1.-4.*dot(probe,probe),0.,1.);' + #10 +
'        local+=shift*lift;' + #10 +
'        lift*=smoothstep(9.,30.,projected);' + #10 +
'    }' + #10 +
'#endif' + #10 +
'    vec2 uv=local+.5;' + #10 +
'    if(any(greaterThan(abs(uv-.5),vec2(.5))))return vec4(0.);' + #10 +
'    vec2 at=vec2(1024.,768.)+128.*vec2(mod(id,8.),floor(id/8.));' + #10 +
'    vec2 st=vec2(0.,1.)+(at+uv*128.)*raTexel;' + #10 +
'    vec2 scale=raTexel*(512./max(size,pixel*38.));' + #10 +
'    vec4 tex=textureGrad(gc_roadside_atlas,st,(rot*dx)*scale,(rot*dy)*scale);' + #10 +
'    // A shallow contact rim gives the edge some weight in diffuse light.' + #10 +
'    float shadow=textureGrad(gc_roadside_atlas,st+raTexel*(rot*vec2(2.,-2.5)),' + #10 +
'                             (rot*dx)*scale,(rot*dy)*scale).a;' + #10 +
'    tex.rgb*=id>=12. ? .67 : .74;' + #10 +
'    tex.rgb*=1.+lift*(.062-.46*local.x+.31*local.y);' + #10 +
'    tex.a+=.22*shadow*(1.-tex.a);' + #10 +
'    return tex*alpha;' + #10 +
'}' + #10 +
'// Loose aggregate, silt and shoulder dirt use the same world phase across' + #10 +
'// the material boundary. Grid frequencies repeat at the 4096 m origin wrap.' + #10 +
'vec3 gcRoadSediment(vec2 world,vec2 dx,vec2 dy,float pixel,float silt) {' + #10 +
'    mat2 r=mat2(.625,.375,-.375,.625);' + #10 +
'    vec2 uv=r*world;' + #10 +
'    // Beyond the atlas footprint both samples and the wash mip converge' + #10 +
'    // to the same constant. Avoid issuing three anisotropic fetches there.' + #10 +
'    if(pixel>=.19)return vec3(.50,.46,.41);' + #10 +
'    vec3 chips=raTile(vec2(0,1),false,uv,r*dx,r*dy);' + #10 +
'    vec3 sand=raTile(vec2(1,1),false,world*.875,dx*.875,dy*.875);' + #10 +
'    vec3 textureColor=mix(chips,sand,silt);' + #10 +
'    // Avoid an abrupt material switch across adjacent silt deposits.' + #10 +
'    float washed=step(.53,silt);' + #10 +
'    vec3 wash=raTile(vec2(washed,1),true,world*.25,dx*.25,dy*.25);' + #10 +
'    vec3 gravel=mix(textureColor,wash,.34*smoothstep(.0,.22,abs(silt-.53)));' + #10 +
'    return mix(gravel,vec3(.50,.46,.41),smoothstep(.04,.19,pixel));' + #10 +
'}' + #10 +
'// Beyond the painted road edge the soil has a fine matrix around loose' + #10 +
'// pebbles. The second component distinguishes stone from open shoulders.' + #10 +
'// Both scales use the same 4096 m wrap as the tile-relative ground atlas.' + #10 +
'vec3 gcVergeBed(vec3 soil,vec2 world,float pixel,vec2 bed,vec3 sun,float grit) {' + #10 +
'    float x=max(0.,bed.x);' + #10 +
'    float openSoil=smoothstep(.04,.44,x);' + #10 +
'    float debris=1.-smoothstep(.004,.027,pixel);' + #10 +
'    float base=1.-smoothstep(.006,.105+.046*grit,x);' + #10 +
'    float contact=bed.y*base;' + #10 +
'    vec3 chips=soil*mix(vec3(1.11,1.04,.94),vec3(.85,.76,.62),openSoil);' + #10 +
'    if(debris>.001){' + #10 +
'        float fine=(gcVergeNoise(world,256.,0x42351u)-.5)*(1.-smoothstep(.0012,.007,pixel));' + #10 +
'        float mixStone=gcVergeNoise(world,8.,0x31415u);' + #10 +
'        chips+=fine*.114*debris;' + #10 +
'#ifndef GL_ES' + #10 +
'        vec3 tint;' + #10 +
'        vec4 pebble=rp_aggregateCells(world*64.,0x41b75817u,pixel*64.,' + #10 +
'                    vec3(fine+.5,0.,0.),-1.,ivec2(262143),tint);' + #10 +
'        vec3 n=normalize(vec3(-.122*pebble.y,1.,-.122*pebble.z));' + #10 +
'        float light=clamp(dot(n,sun)-sun.y,-.67,.67);' + #10 +
'        float mass=debris*mix(.56,1.,mixStone);' + #10 +
'        chips+=mass*(vec3(.151*pebble.w+.158*light)+tint*1.35);' + #10 +
'#else' + #10 +
'        chips+=debris*.086*(gcVergeNoise(world,64.,878u)-.5);' + #10 +
'#endif' + #10 +
'        float moss=smoothstep(.28,.91,grit*.64+mixStone*.51+fine*.38);' + #10 +
'        chips*=vec3(1.)-contact*debris*moss*vec3(.24,.065,.30);' + #10 +
'    }' + #10 +
'    chips*=1.-(.34+.12*grit)*contact*(1.-smoothstep(.015,.13,pixel));' + #10 +
'    return clamp(chips,vec3(.042),vec3(.84));' + #10 +
'}' + #10 +
'// Paved areas and the perimeter apron of a building share ground id 12.' + #10 +
'// Keep the original aggregate and use the same pigment on either side of' + #10 +
'// an unpaved boundary. The snow layer is applied over this material later.' + #10 +
'// Two distinct contacts on paving. A zero attribute denotes an absent' + #10 +
'// source, including material previews and terrain without a building.' + #10 +
'vec3 gcPavingContact(vec2 wall,vec4 border){' + #10 +
'    vec2 ids=floor(border.zw*64.+.5)-1.;' + #10 +
'    vec2 d=mix(vec2(100.),border.xy,step(vec2(0.),ids));' + #10 +
'    // Damp line and contact occlusion taper through a slightly imprecise' + #10 +
'    // corner, including spanning triangles with an interior vertex.' + #10 +
'    float base=wall.y>.01 ? max(wall.x,-wall.x*.63) : 100.;' + #10 +
'    return vec3(base,min(d.x,d.y),d.x<d.y ? ids.x : ids.y);' + #10 +
'}' + #10 +
'// A fracture runs between the same two control points on neighbouring' + #10 +
'// strips. Its direction can change abruptly at a join. The axes are' + #10 +
'// integers so origin rebasing by 4096 metres preserves even the finest marks.' + #10 +
'float gcPavingFracture(vec2 world,float pixel,float dirt,float grit,float grain){' + #10 +
'    vec2 p=mat2(2.,-1.,1.,2.)*world*.25;' + #10 +
'    ivec2 c=ivec2(floor(p));' + #10 +
'    vec3 a=rp_stoneKey(c&ivec2(1023),0xf51b4au);' + #10 +
'    vec3 b=rp_stoneKey((c+ivec2(0,1))&ivec2(1023),0xf51b4au);' + #10 +
'    vec2 f=fract(p);' + #10 +
'    vec3 key=mix(a,b,f.y);' + #10 +
'    float stress=smoothstep(.285,.68,key.z+.31*(dirt-.5)+.19*grit);' + #10 +
'    float wave=f.y*(1.-f.y)*((2.-3.*f.y)*(a.y-.5)-(3.*f.y-1.)*(b.y-.5));' + #10 +
'    float path=.165+.67*key.x+.17*wave+.046*(dirt-.5)+.022*grit+.006*grain;' + #10 +
'    float dist=abs(f.x-path)*1.78885;' + #10 +
'    float width=.001+.0025*stress;' + #10 +
'    float core=1.-smoothstep(.0,width+.91*pixel,dist);' + #10 +
'    float worn=1.-smoothstep(.002,.016+.47*pixel,dist);' + #10 +
'    return stress*(.42*core*min(1.,width/pixel)+.164*worn);' + #10 +
'}' + #10 +
'// Accumulation against a wall hides the dry seam. The narrow shadow and' + #10 +
'// cooler sky bounce remain visible on the new snow, including in shade.' + #10 +
'vec3 gcPavingSnow(vec2 world,float pixel,float wall,float drift){' + #10 +
'    if(wall>=.42 || pixel>=.25)return vec3(1.);' + #10 +
'    float fleck=gcVergeNoise(mat2(2.,1.,-1.,2.)*world,4.,0x916u);' + #10 +
'    float mixIce=.24+.37*drift+.39*fleck;' + #10 +
'    float occlusion=1.-smoothstep(.008,.20+.216*mixIce,wall);' + #10 +
'    float ice=1.-smoothstep(.004,.023+.057*mixIce+.51*pixel,wall);' + #10 +
'    float visible=1.-smoothstep(.039,.25,pixel);' + #10 +
'    return vec3(1.)-visible*(occlusion*vec3(.317,.248,.18)+ice*vec3(.219,.193,.165));' + #10 +
'}' + #10 +
'vec3 gcPavedArea(vec3 color,vec2 world,float pixel,vec3 contact){' + #10 +
'    float washed=gcVergeNoise(world,1.,5783u);' + #10 +
'    float dirt=gcVergeNoise(world,4.,1077u);' + #10 +
'    float cover=1.-smoothstep(.10,.39,pixel);' + #10 +
'    float stain=smoothstep(.43,.88,.61*dirt+.39*washed);' + #10 +
'    float grit=0.,grain=0.;' + #10 +
'    float openSeam=0.;' + #10 +
'    vec3 exposed=vec3(0.);' + #10 +
'    if(pixel<.091){' + #10 +
'        vec2 rough=mat2(2.,1.,-1.,2.)*world;' + #10 +
'        grit=(gcVergeNoise(rough,8.,9677u)-.5)*(1.-smoothstep(.016,.09,pixel));' + #10 +
'        if(pixel<.026){' + #10 +
'            vec2 fine=mat2(3.,-4.,4.,3.)*world;' + #10 +
'            grain=(gcVergeNoise(fine,32.,9757u)-.5)*(1.-smoothstep(.002,.012,pixel));' + #10 +
'            openSeam=gcPavingFracture(world,max(pixel,.0002),dirt,grit,grain)' + #10 +
'                    *(1.-smoothstep(.005,.026,pixel));' + #10 +
'            // Sand and angular chips in a mostly continuous cement matrix.' + #10 +
'            float nearMix=1.-smoothstep(.002,.011,pixel);' + #10 +
'            if(nearMix>.001){' + #10 +
'                float dust=gcVergeNoise(rough,128.,0xbead81u)-.5;' + #10 +
'                exposed+=dust*.111*nearMix;' + #10 +
'#ifndef GL_ES' + #10 +
'                vec3 tint;' + #10 +
'                vec4 chip=rp_aggregateCells(rough*16.,0xdf31au,pixel*35.777,' + #10 +
'                           vec3(.5+grain,0.,0.),-2.,ivec2(65535),tint);' + #10 +
'                float bevel=clamp(.015*chip.y-.009*chip.z,-.047,.047);' + #10 +
'                exposed+=(.126*(chip.w+.18)+bevel+tint*1.22)*nearMix*(.76+.31*grit);' + #10 +
'#endif' + #10 +
'            }' + #10 +
'        }' + #10 +
'    }' + #10 +
'    vec3 chips=clamp(color-.50,vec3(-.14),vec3(.14));' + #10 +
'    vec3 binder=mix(vec3(.282,.277,.266),vec3(.20,.193,.154),stain);' + #10 +
'    vec3 surface=binder+chips*.34+.062*grit+.069*grain+(.041*washed-.021);' + #10 +
'    surface=clamp((surface+exposed)*(1.-openSeam),vec3(.123),vec3(.407));' + #10 +
'    float reach=min(contact.x,contact.y);' + #10 +
'    if(reach<.35 && pixel<.24 && rz_scene.w<1.){' + #10 +
'        float fine=(1.-smoothstep(.04,.24,pixel))*(1.-rz_scene.w);' + #10 +
'        float crack=1.-smoothstep(.006,.051+.024*grit+.59*pixel,contact.x);' + #10 +
'        float ambient=1.-smoothstep(.012,.205+.131*washed,contact.x);' + #10 +
'        float earth=1.-smoothstep(.004,.055+.09*dirt+.052*grit+.034*grain,contact.y);' + #10 +
'        float wet=1.-smoothstep(.009,.058+.092*washed,reach);' + #10 +
'        float moss=smoothstep(.36,.67,washed*.26+.63*dirt+.61*grit+.59*grain);' + #10 +
'        // Bare gravel and sandy soil leave lighter sediment at the outer lip.' + #10 +
'        bool bare=contact.z==3. || contact.z==4. || contact.z>9.;' + #10 +
'        vec3 deposit=bare && contact.y<contact.x ? vec3(.24,.191,.136) :' + #10 +
'                 mix(vec3(.161,.122,.079),vec3(.129,.151,.062),moss);' + #10 +
'        deposit+=.102*grain+.083*grit;' + #10 +
'        float weight=smoothstep(.08,.38,wet*(.21+.26*moss)+earth*.31+crack*moss*.25);' + #10 +
'        vec3 rim=mix(surface,deposit,.59*weight);' + #10 +
'        surface=mix(surface,rim*(1.-.25*ambient-.32*crack-.185*earth),fine);' + #10 +
'    }' + #10 +
'    return mix(vec3(.259,.249,.23),surface,cover);' + #10 +
'}' + #10 +
'// Along a walking path, collect silt in the seam between the thin border' + #10 +
'// and the concrete. Coordinates stay in the same 4096 m cell as loose leaves.' + #10 +
'vec3 gcWalkRim(vec3 color,vec2 world,float edge,float pixel,float drift){' + #10 +
'    float rough=gcVergeNoise(world,8.,0xad73au);' + #10 +
'    float grains=gcVergeNoise(world,128.,0xc41c7u);' + #10 +
'    float nearFade=1.-smoothstep(.002,.018,pixel);' + #10 +
'    float grit=mix(.5,grains,nearFade);' + #10 +
'    float dirt=.087+.08*rough+.12*drift+.04*(grit-.5);' + #10 +
'    float reach=1.-smoothstep(.019,dirt,edge);' + #10 +
'    float lip=(1.-smoothstep(.003,.017+.024*rough,abs(edge-.099)));' + #10 +
'    float cover=clamp(reach*(.33+.54*rough)+lip*(.31+.42*drift),0.,1.);' + #10 +
'    float speck=smoothstep(.49,.81,grit+.21*(rough-.39));' + #10 +
'    float chroma=.069+.054*rough+.064*(grit-.5)+.073*speck;' + #10 +
'    vec3 dust=vec3(1.,.844,.621)*chroma;' + #10 +
'    float density=(1.-smoothstep(.033,.09,pixel))*(1.-rz_scene.w);' + #10 +
'    return mix(color,dust,cover*density);' + #10 +
'}' + #10 +
'void gcRoadVerge(vec2 world,vec2 dx,vec2 dy,float edge,float pixel,bool gravel,' + #10 +
'                 bool loose,bool unpaved,vec2 bed,vec3 sun,inout float blend,inout vec3 color,inout float rough) {' + #10 +
'    if(edge>.82 || pixel>.38)return;' + #10 +
'    float nearFade=1.-smoothstep(.12,.38,pixel);' + #10 +
'    float drift=smoothstep(.18,.82,gcVergeNoise(world,.25,923u)+.12*gcRoadDownhill.x);' + #10 +
'    float tongue=gcVergeNoise(world,2.,73u);' + #10 +
'    float silt=smoothstep(.26,.78,.55*drift+.45*tongue);' + #10 +
'    float reach=(.095+.52*drift)*(.55+.72*tongue);' + #10 +
'    if(!loose)reach=.055+.185*drift;' + #10 +
'    if(!gravel && edge>reach+.09)return;' + #10 +
'    float grit=pixel>=.09 ? .5 : mix(gcVergeNoise(world,16.,661u),.5,smoothstep(.016,.09,pixel));' + #10 +
'    float aa=clamp(pixel*.44,.003,.07);' + #10 +
'    if(!unpaved && loose){' + #10 +
'        float lip=reach*(.14+.20*tongue+.26*grit);' + #10 +
'        if(gravel)lip=.02+reach*(.10+.50*grit);' + #10 +
'        blend=1.-smoothstep(max(0.,lip*.25-aa),lip+aa,edge);' + #10 +
'    }' + #10 +
'    float deposit=1.-smoothstep(.0,reach+.08,edge);' + #10 +
'    float apron=gravel ? 1.-smoothstep(.52,.82,edge) : deposit;' + #10 +
'    float exposure=nearFade*apron;' + #10 +
'    if(exposure<.001)return;' + #10 +
'    vec3 grains=gcRoadSediment(world,dx,dy,pixel,silt);' + #10 +
'    float damp=(.24+.66*drift+.08*gcRoadDownhill.y)*smoothstep(.15,.81,tongue+.38*(grit-.5));' + #10 +
'    vec3 sediment=grains*(.88-.31*damp);' + #10 +
'    if(bed.x<1.18)sediment=gcVergeBed(sediment,world,pixel,bed,sun,grit);' + #10 +
'    // Fine sand spreads farther over asphalt than the lobes of loose stone.' + #10 +
'    float stones=smoothstep(.13,.30,grains.g*.43+grit*.21+deposit*.25-.27);' + #10 +
'    float amount=gravel ? 1. : (loose ? .22+.33*grit+.49*stones : .17+.28*grit);' + #10 +
'    if(loose)amount=mix(1.,amount,smoothstep(.005,.065,edge));' + #10 +
'    amount=min(1.,amount*exposure);' + #10 +
'    color=mix(color,gc_SRGBtoLINEAR(sediment),amount);' + #10 +
'    rough=mix(rough,.96-.16*damp,amount);' + #10 +
'    if(pixel>=.09 || rz_scene.w>=1.)return;' + #10 +
'    float scatter=apron*(.16+.84*smoothstep(.23,.69,.58*drift+.42*tongue));' + #10 +
'    vec4 item=gcRoadScatter(world,dx,dy,pixel,scatter);' + #10 +
'    if(item.a>.002) {' + #10 +
'        color=mix(color,gc_SRGBtoLINEAR(item.rgb/item.a),item.a);' + #10 +
'        rough=mix(rough,.89,item.a);' + #10 +
'        blend*=1.-item.a;' + #10 +
'    }' + #10 +
'}' + #10 +
'void gcLandTap(int mat,vec2 uv,vec2 dx,vec2 dy,float weight,bool grass,' + #10 +
'    inout vec3 albedo,inout vec3 normal,inout vec4 mask) {' + #10 +
'    vec2 cell=vec2(float(mat%u_ground_grid_cols),float(mat/u_ground_grid_cols));' + #10 +
'    vec2 span=1./vec2(float(u_ground_grid_cols),float(u_ground_grid_rows));' + #10 +
'    float inset=u_ground_cell_inset,inside=1.-2.*inset;' + #10 +
'    vec2 at=(cell+inset+clamp(fract(uv),vec2(.001),vec2(.999))*inside)*span;' + #10 +
'    vec2 gx=dx*span*inside,gy=dy*span*inside;' + #10 +
'    at=gcAtlasSafeUV(at,gx,gy);' + #10 +
'    albedo+=textureGrad(u_ground_atlas,at,gx,gy).rgb*weight;' + #10 +
'    if(!grass){normal+=textureGrad(u_ground_normal_atlas,at,gx,gy).rgb*weight;' + #10 +
'      mask+=textureGrad(u_ground_mask_atlas,at,gx,gy)*weight;}' + #10 +
'}' + #10 +
'void gcRoadLand(int mat,vec2 local,vec2 dx,vec2 dy,out vec3 albedo,out vec3 normal,out vec4 mask) {' + #10 +
'    bool grass=mat==0 || mat==1 || mat==2 || mat==8 || mat==9;' + #10 +
'    float scale=grass ? 4. : max(.001,u_ground_uv_scale[mat]);' + #10 +
'    vec2 phase=mod(mod(gc_ground_origin.xz,scale)+gc_ground_origin_low.xz,scale);' + #10 +
'    vec2 uv=(local+phase)/scale,gx=dx/scale,gy=dy/scale;' + #10 +
'    albedo=vec3(0);normal=vec3(0);mask=vec4(0);' + #10 +
'    if(grass){uv.y=-uv.y;gx.y=-gx.y;gy.y=-gy.y;}' + #10 +
'    vec3 rnd=u_ground_rnd[mat];' + #10 +
'    if(rz_complexity>.5 && rnd.x>.0001 && !grass){' + #10 +
'      vec4 origin=gc_ground_grid_origin[mat];' + #10 +
'      vec2 gp=local/rnd.x+origin.zw-.5,cell=floor(gp),f=gp-cell;' + #10 +
'      vec2 t=clamp((f-.5)*3.+.5,0.,1.);t=t*t*(3.-2.*t);' + #10 +
'      float repeat=rnd.x/scale;' + #10 +
'      for(int j=0;j<2;j++)for(int i=0;i<2;i++){' + #10 +
'        vec2 corner=vec2(float(i),float(j));' + #10 +
'        float weight=(i==0 ? 1.-t.x : t.x)*(j==0 ? 1.-t.y : t.y);' + #10 +
'        if(weight>0.){mat2 rot;vec2 offset;gc_rndBlockTap(cell+origin.xy+corner,rnd.yz,rot,offset);' + #10 +
'          gcLandTap(mat,rot*((f+.5-corner)*repeat)+offset,rot*gx,rot*gy,weight,false,albedo,normal,mask);}' + #10 +
'      }' + #10 +
'    }else gcLandTap(mat,uv,gx,gy,1.,grass,albedo,normal,mask);' + #10 +
'    float farFade=smoothstep(.12,.50,max(length(gx),length(gy)));' + #10 +
'    albedo=mix(albedo,u_ground_fallback_rgb[mat],farFade);' + #10 +
'    mask=mix(mask,vec4(u_ground_roughness[mat],u_ground_metallic[mat],1,1),farFade);' + #10 +
'    if(grass){normal=vec3(.5,.5,1);mask=vec4(.97,0,1,1);}' + #10 +
'}' + #10
