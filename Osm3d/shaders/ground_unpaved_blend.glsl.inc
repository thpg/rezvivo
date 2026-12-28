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
'vec3 gcPavedSurface(vec3 color,vec2 world,vec2 paving,float pixel,vec3 contact,float scale,bool setts){' + #10 +
'    float washed=gcVergeNoise(world,1.,5783u);' + #10 +
'    float dirt=gcVergeNoise(world,4.,1077u);' + #10 +
'    float cover=1.-smoothstep(.10,.39,pixel);' + #10 +
'    float stain=smoothstep(.48,.92,.50*dirt+.50*washed);' + #10 +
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
'    vec3 binder=mix(vec3(.259,.254,.245),vec3(.219,.208,.184),stain);' + #10 +
'    vec3 surface=binder+chips*.22+.068*grit+.078*grain+(.024*washed-.012);' + #10 +
'    // Offset courses of concrete flags. The pavement UV follows the long' + #10 +
'    // side of the court even if a tile edge cuts through the slabs.' + #10 +
'    float slabPixel=pixel*scale;' + #10 +
'    if(slabPixel<.19){' + #10 +
'        vec2 p=paving*vec2(1.25,2.);' + #10 +
'        p.x+=.50*mod(floor(p.y),2.);' + #10 +
'        // Keep the 4096 m wrap of the ground, including the smaller blocks.' + #10 +
'        vec3 piece=rp_stoneKey(ivec2(mod(floor(p),vec2(5120.,8192.)*scale)),0x92efe1u);' + #10 +
'        // Worn granite varies from stone to stone. Keep the colour' + #10 +
'        // change inside the same pixel filter as the joint and bevel.' + #10 +
'        vec2 d=(fract(p)-.5)*vec2(.80,.50);' + #10 +
'        vec2 q=vec2(.40,.25)-abs(d);' + #10 +
'        float side=min(q.x,q.y);' + #10 +
'        float irregular=.0019*grit+.0014*grain;' + #10 +
'        float dist=max(.0,side+irregular);' + #10 +
'        float w=max(.0004,slabPixel);' + #10 +
'        float depth=(.003+.0014*piece.y)*scale;' + #10 +
'        float edge=1.-smoothstep(.0,depth+w*.78,dist);' + #10 +
'        float bevel=1.-smoothstep(.002,.012+w*.72,dist);' + #10 +
'        float contactEdge=1.-smoothstep(.002,.037+.61*w,dist);' + #10 +
'        float facing=q.x<q.y?sign(d.x):sign(d.y);' + #10 +
'        float dark=edge*min(1.,depth*1.6/w)*(.39+.22*washed);' + #10 +
'        dark+=.073*contactEdge*min(1.,.026/w);' + #10 +
'        vec3 shade=vec3((piece.x-.5)*.032)+vec3(.009,.002,-.009)*(piece.z-.5);' + #10 +
'        if(setts){' + #10 +
'            shade+=vec3(.059,.055,.052)*(piece.x-.5)+vec3(.043,.021,.005)*(piece.z-.5);' + #10 +
'            dark+=.18*edge*min(1.,2.*depth/w);' + #10 +
'        }' + #10 +
'        float slant=.076*facing*(bevel-edge)*min(1.,.008/w);' + #10 +
'        float visible=1.-smoothstep(.053,.19,w);' + #10 +
'        surface=mix(surface,(surface+shade)*(1.-dark+slant),visible);' + #10 +
'    }' + #10 +
'    surface=(surface+exposed)*(1.-.85*openSeam);' + #10 +
'    // Diffuse bounce from the sides of the break retains detail inside it.' + #10 +
'    surface=clamp(max(surface,vec3(.122)+surface*.15),vec3(.121),vec3(.387));' + #10 +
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
'vec3 gcPavedArea(vec3 color,vec2 world,vec2 paving,float pixel,vec3 contact){' + #10 +
'    return gcPavedSurface(color,world,paving,pixel,contact,1.,false);' + #10 +
'}' + #10 +
'// Staggered 200 x 125 mm blocks in a single frame across bends and forks.' + #10 +
'vec3 gcPathPavers(vec2 world,float pixel,float edge){' + #10 +
'    // Reduce before applying the 5 courses per metre to retain millimetres.' + #10 +
'    world-=4096.*floor(world*(1./4096.)+.5);' + #10 +
'    return gcPavedSurface(vec3(.5),world,world*4.,pixel,vec3(100.,edge,1.),4.,false);' + #10 +
'}' + #10 +
'vec3 gcRoadSetts(vec2 world,vec2 axis,float pixel){' + #10 +
'    world-=4096.*floor(world*(1./4096.)+.5);' + #10 +
'    vec2 grid=vec2(dot(world,vec2(axis.y,-axis.x)),dot(world,axis));' + #10 +
'    vec3 blocks=gcPavedSurface(vec3(.47,.48,.5),world,grid*4.,pixel,vec3(100.),4.,true);' + #10 +
'    return blocks*vec3(.95,.97,1.);' + #10 +
'}' + #10 +
'// Along a walking path, collect silt in the seam between the thin border' + #10 +
'// and the concrete. Coordinates stay in the same 4096 m cell as loose leaves.' + #10 +
'vec3 gcWalkRim(vec3 color,vec2 world,float edge,vec2 dx,vec2 dy,float pixel,float drift){' + #10 +
'    float density=(1.-smoothstep(.033,.09,pixel))*(1.-rz_scene.w);' + #10 +
'    if(density<=0. || edge>=.32)return color;' + #10 +
'    float rough=gcVergeNoise(world,8.,0xad73au);' + #10 +
'    // Use the sand from the shoulder atlas, rotated away from the seam.' + #10 +
'    // Its pre-wrap gradients remain valid inside this narrow branch.' + #10 +
'    mat2 spin=mat2(1.125,.625,-.625,1.125);' + #10 +
'    vec3 sand=raTile(vec2(1,1),false,spin*world,spin*dx,spin*dy);' + #10 +
'    float grit=clamp(.5+2.35*(sand.g-.43),0.,1.);' + #10 +
'    float dirt=.082+.077*rough+.12*drift+.067*(grit-.5);' + #10 +
'    float reach=1.-smoothstep(.019,dirt,edge);' + #10 +
'    float lip=1.-smoothstep(.003,.017+.024*rough,abs(edge-.099));' + #10 +
'    float cover=clamp(reach*(.25+.52*rough)+lip*(.29+.37*drift),0.,1.);' + #10 +
'    vec3 dust=vec3(1.,.844,.665)*(.075+.054*rough+.027*grit);' + #10 +
'    dust=mix(dust,.59*gc_SRGBtoLINEAR(sand),.69);' + #10 +
'    return mix(color,dust,cover*density);' + #10 +
'}' + #10 +
'// Looking along an edge, a pixel can cover a metre of road and still' + #10 +
'// resolve a 5 cm strip across it. Keep the low frequencies while the' + #10 +
'// transverse footprint resolves the shoulder. Fade debris isotropically.' + #10 +
'float gcBankCoverage(float px,float across) {' + #10 +
'    return max(1.-smoothstep(.12,.38,px),' + #10 +
'        (1.-smoothstep(.064,.42,across))*(1.-smoothstep(1.45,4.0,px)));' + #10 +
'}' + #10 +
'void gcRoadVerge(vec2 world,vec2 dx,vec2 dy,float edge,float pixel,float coverage,bool gravel,' + #10 +
'                 bool loose,bool unpaved,vec2 bed,vec3 sun,inout float blend,inout vec3 color,inout float rough) {' + #10 +
'    if(edge>.82 || coverage<=.001)return;' + #10 +
'    float drift=mix(gcVergeNoise(world,.25,923u),.5,smoothstep(.48,2.4,pixel));' + #10 +
'    drift=smoothstep(.18,.82,drift+.12*gcRoadDownhill.x);' + #10 +
'    float tongue=pixel<.43 ? mix(gcVergeNoise(world,2.,73u),.5,smoothstep(.084,.43,pixel)) : .5;' + #10 +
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
'    float exposure=coverage*apron;' + #10 +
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
'// Material of a compacted trail. Two atlas bands with independent' + #10 +
'// orientations share one 4096 m wrap. Keep the world phase through joins' + #10 +
'// and cache changes. The kilometre-scale position never enters the UV.' + #10 +
'vec3 gcTrailSurface(vec3 base,vec2 world,vec2 dx,vec2 dy,float pixel,float kind,' + #10 +
'                    vec3 coord,float joinWeight) {' + #10 +
'    if(pixel>=.142 || rz_scene.w>=1.)return base;' + #10 +
'    float visibility=(1.-smoothstep(.036,.142,pixel))*(1.-rz_scene.w);' + #10 +
'    bool soil=kind<1.5 || kind>4.5;' + #10 +
'    float grain=gcVergeNoise(world,2.,0xcc8d3u)-.5;' + #10 +
'    float drift=gcVergeNoise(world,.5,0xa8135u)-.5;' + #10 +
'    float foot=(1.-smoothstep(1.9,3.8,coord.z))*(1.-joinWeight);' + #10 +
'    float offset=coord.y+min(.21,.105*coord.z)*(drift+.31*grain);' + #10 +
'    float shoulder=smoothstep(.12,.48,abs(offset)/max(.3,coord.z))*foot;' + #10 +
'    float rub=foot*(1.-smoothstep(.06,.32+.1*drift,abs(offset)));' + #10 +
'    mat2 bearing=mat2(.1875,.125,-.125,.1875);' + #10 +
'    vec3 section=raTile(vec2(soil ? 1.:0.,1.),true,bearing*world,bearing*dx,bearing*dy);' + #10 +
'    section-=soil ? vec3(.528,.465,.404) : vec3(.539,.515,.489);' + #10 +
'    vec3 delta=section*vec3(.30,.28,.25);' + #10 +
'    delta+=vec3(.016,.011,.003)*rub-vec3(.052,.048,.036)*shoulder;' + #10 +
'    delta+=vec3(.024,.014,.005)*(grain+.91*drift)*(1.-.55*rub);' + #10 +
'    float closeup=1.-smoothstep(.009,.051,pixel);' + #10 +
'    if(closeup>.0){' + #10 +
'        mat2 r=mat2(.8125,-.375,.375,.8125);' + #10 +
'        vec3 chips=raTile(vec2(soil ? 1.:0.,1.),false,r*world,r*dx,r*dy);' + #10 +
'        chips-=soil ? vec3(.501,.430,.368) : vec3(.503,.467,.429);' + #10 +
'        delta+=closeup*chips*(.47+.23*shoulder-.19*rub+.09*grain);' + #10 +
'    }' + #10 +
'    return max(vec3(.045),base+clamp(delta,vec3(-.14),vec3(.17))*visibility);' + #10 +
'}' + #10 +
'// On roads the signed profile continues across the mesh boundary.' + #10 +
'// Footpaths can meet the same worn ground where they join a road.' + #10 +
'float gcTrailMargin(vec2 world,float edge,float pixel,float across,bool footpath,float fieldDistance){' + #10 +
'    if(!footpath)return gcVergeGrowthSigned(mod(world,256.),-max(edge,0.),pixel,across);' + #10 +
'    if(edge>.29)return 0.;' + #10 +
'    float outer=fieldDistance<1.18' + #10 +
'        ? gcVergeGrowthSigned(mod(world,256.),max(0.,fieldDistance),pixel,across) : 1.;' + #10 +
'    if(outer<=0.)return 0.;' + #10 +
'    float clump=gcVergeNoise(world,4.,0x71a1u);' + #10 +
'    float micro=gcVergeNoise(world,32.,0x71a2u);' + #10 +
'    micro=mix(micro,.5,smoothstep(.004,.035,pixel));' + #10 +
'    float stem=gcVergeNoise(world,1.,0x7211u);' + #10 +
'    float spread=.032+.092*stem+.077*clump+.053*(micro-.5);' + #10 +
'    float growth=smoothstep(.23,.82,.39*stem+.61*clump+.54*(micro-.5));' + #10 +
'    float fringe=1.-smoothstep(.004,spread,max(0.,edge));' + #10 +
'    float tuft=(.22+.70*growth)*fringe*(1.-smoothstep(.023,.14,pixel));' + #10 +
'    return outer*mix(1.,tuft,smoothstep(.002,.021+.47*spread,edge));' + #10 +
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
