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
'// First weight exposes the actual neighbouring surface. The second deposits' + #10 +
'// loose fines and individual stone crowns farther onto the pavement.' + #10 +
'vec2 gcPavementVerge(vec2 world,float edge,float pixel,bool gravel,out vec3 deposit) {' + #10 +
'    deposit=vec3(.48,.445,.394);' + #10 +
'    if(edge>.65)return vec2(0.);' + #10 +
'    float drift=smoothstep(.24,.81,gcVergeNoise(world,.25,923u));' + #10 +
'    float tongue=gcVergeNoise(world,2.,73u);' + #10 +
'    float reach=(.045+.43*drift)*(.61+.65*tongue);' + #10 +
'    if(gravel)reach=.06+.45*reach;' + #10 +
'    float aa=clamp(pixel*.5,.003,.08);' + #10 +
'    if(edge>reach+.08+aa)return vec2(0.);' + #10 +
'    float grit=gcVergeNoise(world,16.,661u);' + #10 +
'    float lip=reach*(.16+.28*tongue+.27*(grit-.35));' + #10 +
'    float blend=1.-smoothstep(max(0.,lip*.27-aa),max(.012,lip+aa),edge);' + #10 +
'    float scatter=1.-smoothstep(.12,1.,edge/max(.01,reach));' + #10 +
'    vec2 p=world*24.;ivec2 cell=ivec2(mod(floor(p),98304.));' + #10 +
'    vec3 key=rp_stoneKey(cell,0xa562c27bu),mineral=rp_stoneKey(cell,0x1a97cb05u);' + #10 +
'    vec2 v=fract(p)-(.20+.60*key.xy);vec2 axis=normalize(mineral.xy-.5+vec2(.002,0));' + #10 +
'    vec2 face=vec2(dot(v,axis),dot(v,vec2(-axis.y,axis.x)))*(vec2(.89,1.36)+.35*mineral.yx);' + #10 +
'    float distanceToFace=max(abs(face.x)*.84+abs(face.y)*.38,abs(face.y)+.21*face.x);' + #10 +
'    float radius=.065+.23*key.z;float pixelCell=max(.022,pixel*14.);' + #10 +
'    float chip=1.-smoothstep(radius-pixelCell,radius+pixelCell,distanceToFace);' + #10 +
'    chip*=smoothstep(.10,.56,scatter*1.25+.54*grit-.77*key.z);' + #10 +
'    chip=mix(chip,.12*scatter,smoothstep(.012,.05,pixel));' + #10 +
'    float fines=scatter*(.14+.49*grit)*(.34+.66*tongue);' + #10 +
'    vec3 stone=mix(vec3(.215,.212,.207),vec3(.485,.47,.439),mineral.z);' + #10 +
'    stone+=vec3(.075)*step(.91,mineral.z)-vec3(.04)*smoothstep(.0,radius,face.y);' + #10 +
'    deposit=mix(vec3(.452,.421,.372),stone,chip);' + #10 +
'    return vec2(blend,clamp(fines+chip*.96,0.,1.));' + #10 +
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
