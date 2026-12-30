{ The Android ground pass uses the same road page table, lane profiles,
  positions, light and shadow receivers as the desktop shader. }
'void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal) {' + #10 +
'  int mid=clamp(int(floor(vGroundMaterialId+.5)),0,U_GROUND_MAT_COUNT-1);' + #10 +
'  vec2 local=vGroundLocalPos.xz;' + #10 +
'  vec2 phase=mod(mod(gc_ground_origin.xz,4.)+gc_ground_origin_low.xz,4.);' + #10 +
'  vec2 base=(local+phase)*vec2(.25,-.25);' + #10 +
'  vec2 dx=dFdx(vRoadCoord.xy),dy=dFdy(vRoadCoord.xy);' + #10 +
'  vec2 foot=max(abs(dx),abs(dy))*.5;' + #10 +
'  vec2 slopeX=dFdx(vGroundUV),slopeY=dFdy(vGroundUV);' + #10 +
'  vec2 parkX=dFdx(vDirtReach.xy),parkY=dFdy(vDirtReach.xy);' + #10 +
'  vec3 dp1=dFdx(vGroundLocalPos),dp2=dFdy(vGroundLocalPos);' + #10 +
'  vec2 terrainX=dFdx(base),terrainY=dFdy(base);' + #10 +
'  if(mid==20 && gc_water_color_replaced>.5){' + #10 +
'     gp_openWater=rz_scene.w<=.55; fragment_color=vec4(0,0,0,1); return;' + #10 +
'  }' + #10 +
'  vec3 N=normalize(vGroundNormalOS);' + #10 +
'  vec4 coord=vRoadCoord,style=floor(vRoadStyle+.5);' + #10 +
'  vec2 p=coord.xy;' + #10 +
'  bool curb=coord.w< -1.5;' + #10 +
'  bool road=(coord.z>.05 && rp_mode>.5 && style.z>=0. && !curb);' + #10 +
'  bool asphalt=road && style.z<1024.;' + #10 +
'  bool grass=mid==0 || mid==1 || mid==2 || mid==8 || mid==9;' + #10 +
'  float roadJoin=smoothstep(.009,.17,coord.w-floor(coord.w+.5));' + #10 +
'  // Use the common origin so markings and pavement do not jump at tile edges.' + #10 +
'  vec2 xz=local+mod(mod(gc_ground_origin.xz,4096.)+gc_ground_origin_low.xz,4096.);' + #10 +
'  float groundPixel=4.*max(length(terrainX),length(terrainY));' + #10 +
'  float verge=0.;' + #10 +
'  int adjacent=0;' + #10 +
'  float tubePitch=mid>=24 && mid<=27 ? -vDirtReach.x : 0.;' + #10 +
'  vec3 srgb;' + #10 +
'  vec3 L=normalize(gc_SunDirToward);' + #10 +
'  float relief=0.;' + #10 +
'  if(road){' + #10 +
'    float width=coord.z;' + #10 +
'    float edge=width*.5-abs(p.y);' + #10 +
'    if(asphalt){' + #10 +
'       vec2 median=(mid>=24 && mid<=27 && vDirtReach.z<0.)' + #10 +
'         ? vec2(vDirtReach.x/max(.01,-vDirtReach.z)-32.,smoothstep(.88,.999,-vDirtReach.z)) : vec2(0.);' + #10 +
'       vec4 surf,detail;' + #10 +
'       rp_sample(coord,vRoadStyle,dx,dy,vec3(0.,0.,1.),median,roadJoin,xz,dp1.xz,dp2.xz,surf,detail);' + #10 +
'       srgb=surf.rgb;' + #10 +
'       // Reject boundary triangles where two different parking frames meet.' + #10 +
'       if(mid==13 && vDirtReach.z>.9999){' + #10 +
'          vec2 uv=vDirtReach.xy;' + #10 +
'          vec2 fp=max(vec2(.0001),.5*(abs(parkX)+abs(parkY)));' + #10 +
'          float a=dot(dx,dx),b=dot(dy,dy),pixel=max(fp.x,fp.y);' + #10 +
'          if(pixel<.42 && abs(dot(parkX,parkX)-a)<a*.12+1.e-6' + #10 +
'             && abs(dot(parkY,parkY)-b)<b*.12+1.e-6' + #10 +
'             && abs(dot(parkX,parkY)-dot(dx,dy))<(a+b)*.065+1.e-6){' + #10 +
'             float x=mod(uv.x,2.8)-1.4,z=abs(mod(uv.y+5.75,11.5)-5.75);' + #10 +
'             float stripe=rp_cover(x,.047,fp.x)*rp_cover(z,2.55,fp.y);' + #10 +
'             float cap=rp_cover(z-2.50,.047,fp.y)*rp_cover(x,.285,fp.x);' + #10 +
'             srgb=mix(srgb,vec3(.554,.537,.483),max(stripe,cap)*.69*(1.-smoothstep(.17,.42,pixel)));' + #10 +
'          }' + #10 +
'       }' + #10 +
'       if(rz_complexity>.5 && max(foot.x,foot.y)<.17){' + #10 +
'          vec2 n=detail.xy*2.-1.;' + #10 +
'          vec2 axis=dp1.xz*dy.y-dp2.xz*dx.y;' + #10 +
'          if(dot(axis,axis)>1.e-14){' + #10 +
'             axis=normalize(axis)*sign(dx.x*dy.y-dx.y*dy.x);' + #10 +
'             relief=clamp(dot(n.x*axis+n.y*vec2(-axis.y,axis.x),L.xz),-.19,.19);' + #10 +
'          }' + #10 +
'       }' + #10 +
'       if(coord.w>.5 && vGroundUV.x>-8. && tubePitch<1.){' + #10 +
'          vec2 cover=p.y<0. ? vDirtReach.xz : vDirtReach.yw;' + #10 +
'          if(cover.y>=0. && mid>=24 && mid<=27){' + #10 +
'             float silt=rp_noise(xz*3.);' + #10 +
'             srgb*=1.-.33*cover.x*(1.-smoothstep(.02,.18+.12*silt,edge));' + #10 +
'             if(cover.y>.01){' + #10 +
'                float lanes=p.y<0. ? vRoadStyle.x : vRoadStyle.y;' + #10 +
'                float id=((lanes-floor(lanes+.5))*64.-30.*cover.x)/cover.y;' + #10 +
'                adjacent=int(clamp(floor(id+.5)-1.,0.,22.));' + #10 +
'                verge=cover.y*(1.-smoothstep(.01,.08+.17*silt,edge));' + #10 +
'             }' + #10 +
'          }' + #10 +
'       }' + #10 +
'       if(castle_ScreenEmission)gc_pavement=rz_daylight.z>.001 ? .25 : 0.;' + #10 +
'    }else{' + #10 +
'       vec3 earth=rp_unpavedBase(floor(style.z/1024.));' + #10 +
'       bool junction=mod(floor(style.z/512.),2.)>.5;' + #10 +
'       float e=rp_unpavedEdge(coord,vDirtReach,junction);' + #10 +
'       bool first=junction ? min(vDirtReach.x,vDirtReach.z)<min(vDirtReach.y,vDirtReach.w) : p.y<0.;' + #10 +
'       adjacent=int(clamp(first ? style.x : style.y,0.,22.));' + #10 +
'       float speck=(rp_noise(xz*13.)-.5)*(1.-smoothstep(.024,.12,groundPixel));' + #10 +
'       float band=rp_noise(xz*.65)-.5;' + #10 +
'       float t=abs(p.y)-min(.78,width*.23);' + #10 +
'       float tracked=1.-smoothstep(.07,.28+.06*band,abs(t));' + #10 +
'       tracked*=junction ? 0. : 1.-smoothstep(.006,.21,abs(vDirtReach.z));' + #10 +
'       srgb=earth*(1.+speck*.22+band*.16-.088*tracked);' + #10 +
'       verge=1.-rp_unpavedCoverage(coord,e,xz,groundPixel);' + #10 +
'    }' + #10 +
'  }else if(curb){' + #10 +
'     vec4 curbColor,curbNormal;' + #10 +
'     rp_curb(p,foot,curbColor,curbNormal);' + #10 +
'     srgb=curbColor.rgb;' + #10 +
'  }else{' + #10 +
'    vec2 uv=grass ? base : vGroundUV;' + #10 +
'    if(mid>=24 && mid<=29 && uv.x< -8.)uv.x+=16.;' + #10 +
'    vec2 tile=fract(uv);' + #10 +
'    if(mid>=23)tile=clamp(vec2(uv.x,tile.y),vec2(.001),vec2(.999));' + #10 +
'    vec2 span=1./vec2(float(u_ground_grid_cols),float(u_ground_grid_rows));' + #10 +
'    vec2 origin=vec2(float(mid%u_ground_grid_cols),float(mid/u_ground_grid_cols));' + #10 +
'    vec2 gx=grass ? terrainX : slopeX,gy=grass ? terrainY : slopeY;' + #10 +
'    float farMix=smoothstep(.12,.50,max(length(gx),length(gy)));' + #10 +
'    float a=u_ground_cell_inset;' + #10 +
'    vec2 tc=(origin+a+tile*(1.-a*2.))*span;' + #10 +
'    gx*=span*(1.-a*2.);gy*=span*(1.-a*2.);' + #10 +
'    vec3 albedo=textureGrad(u_ground_atlas,gcAtlasSafeUV(tc,gx,gy),gx,gy).rgb;' + #10 +
'    srgb=mix(albedo,u_ground_fallback_rgb[mid],farMix);' + #10 +
'    // The railway atlas already contains ballast, sleepers and both rails.' + #10 +
'    // Keep distinct joints for the surfaces tagged by the geometry builder.' + #10 +
'    bool setts=mid>=24 && mid<=27 && style.z==-3.;' + #10 +
'    if(setts || mid==12 || mid==28 || mid==29){' + #10 +
'       bool timber=mid==28 && style.z==-1.;' + #10 +
'       bool retaining=mid==12 && abs(N.y)<.055;' + #10 +
'       bool pavers=(mid==28 || mid==29) && style.z==-2.;' + #10 +
'       vec2 grid=xz*vec2(1.25,2.);' + #10 +
'       vec3 stone=vec3(.426,.407,.391);' + #10 +
'       if(retaining){' + #10 +
'          grid=vec2(abs(N.x)>abs(N.z) ? xz.y : xz.x,vGroundUV.y*20.);' + #10 +
'          stone=vec3(.376,.36,.33);' + #10 +
'       }else if(timber){' + #10 +
'          grid=p*vec2(6.7,.45);' + #10 +
'          stone=vec3(.438,.351,.257);' + #10 +
'       }else if(setts || pavers){' + #10 +
'          grid=(pavers ? xz : vec2(dot(xz,vec2(p.y,-p.x)),dot(xz,p)))*vec2(4.,8.);' + #10 +
'          stone=setts ? vec3(.447,.465,.50) : vec3(.501,.477,.44);' + #10 +
'       }' + #10 +
'       if(!timber)grid.x+=.5*mod(floor(grid.y),2.);' + #10 +
'       float joint=min(abs(fract(grid.x+.5)-.5),abs(fract(grid.y+.5)-.5));' + #10 +
'       float px=max(groundPixel, max(length(dp1),length(dp2))*.5);' + #10 +
'       if(setts || timber || pavers)px*=3.;' + #10 +
'       float groove=1.-smoothstep(.01,.025+px,joint);' + #10 +
'       float mottled=rp_noise(floor(grid))-.5;' + #10 +
'       srgb=mix(srgb,stone,timber || retaining ? .92 : .68);' + #10 +
'       srgb*=1.+(.108*mottled-.23*groove)*(1.-smoothstep(.01,.17,px));' + #10 +
'    }' + #10 +
'  }' + #10 +
'  if(mid==28 && style.z>=0. && style.z<1024. && mod(floor(style.z/256.),2.)<.5 &&' + #10 +
'     vGroundUV.x> -8. && rp_mode>.5){' + #10 +
'     float d=abs(slopeX.x*slopeY.y-slopeX.y*slopeY.x);' + #10 +
'     if(d>1.e-12){' + #10 +
'        float width=length(dp1*slopeY.y-dp2*slopeX.y)/d;' + #10 +
'        float edge=max(0.,min(vGroundUV.x,1.-vGroundUV.x))*width;' + #10 +
'        float band=1.-smoothstep(.08,.11+groundPixel,edge);' + #10 +
'        srgb=mix(srgb,vec3(.595,.575,.541),band*(1.-roadJoin));' + #10 +
'     }' + #10 +
'  }' + #10 +
'  vec3 alb=gc_SRGBtoLINEAR(max(srgb,vec3(0)));' + #10 +
'  if(verge>.001 && adjacent!=0 && adjacent!=1 && adjacent!=2 && adjacent!=8 && adjacent!=9){' + #10 +
'     alb=mix(alb,gc_SRGBtoLINEAR(u_ground_fallback_rgb[adjacent]),verge);' + #10 +
'     verge=0.;' + #10 +
'  }' + #10 +
'  if(rz_scene.w>.001 && tubePitch<1.){' + #10 +
'     float cover=1.;' + #10 +
'     float drift=rp_noise(xz*.24);' + #10 +
'     float flakes=(rp_noise(xz*13.)-.5)*(1.-smoothstep(.02,.12,groundPixel));' + #10 +
'     if(road || (!curb && mid>=23 && mid<=29)){' + #10 +
'        float edge=coord.z*.5-abs(p.y);' + #10 +
'        float bank=coord.w>=0. && coord.z>.05 && vGroundUV.x>-8. ?' + #10 +
'            1.-smoothstep(.03,.13+.37*drift+.09*flakes,edge) : 0.;' + #10 +
'        cover=max(verge,mix(.036,.96,bank));' + #10 +
'     }' + #10 +
'     float snow=rz_scene.w*cover*smoothstep(.22,.77,N.y);' + #10 +
'     vec3 field=mix(vec3(.588,.718,.858),vec3(.99,1.,1.02),.2+.67*drift+.044*flakes);' + #10 +
'     if(mid==20)field=vec3(.36,.56,.66);' + #10 +
'     alb=mix(alb,field,snow);' + #10 +
'     gc_snowCover=snow;' + #10 +
'     gc_snowSpark=snow*max(0.,flakes-.39)*smoothstep(.09,.4,L.y);' + #10 +
'  }' + #10 +
'  float lm=max(0.,dot(N,L)+relief);' + #10 +
'  gc_scene_valid=rz_scene.x>.5 && !grass && mid!=20;' + #10 +
'  if(grass || verge>.001){' + #10 +
'     vec3 field=grass ? alb : mix(gc_SRGBtoLINEAR(u_ground_fallback_rgb[adjacent]),vec3(.85,.89,.95),rz_scene.w);' + #10 +
'     gc_grass_display=gcGrassDisplayColor(field,local,groundPixel,0.);' + #10 +
'     gc_grass_display_active=grass;' + #10 +
'     if(!grass)gc_road_land_display=vec4(gc_grass_display,verge);' + #10 +
'  }' + #10 +
'  gc_scene_indirect=alb*rzSceneSky(N)*.92;' + #10 +
'  gc_scene_direct=alb*rzSceneSun()*(lm*.307);' + #10 +
'  if(tubePitch>1.){' + #10 +
'    gc_pavement=-2.;' + #10 +
'    float ds=(fract((p.x-1.7)/tubePitch+.5)-.5)*tubePitch;' + #10 +
'    float side=.5*coord.z-min(1.76,.21*coord.z);' + #10 +
'    vec2 dt=vec2(side+p.y,side-p.y);' + #10 +
'    float wash=dot(1./(1.+.117*ds*ds+.221*dt*dt),vec2(1.));' + #10 +
'    gc_scene_direct=vec3(0.);' + #10 +
'    gc_scene_indirect=alb*(vec3(.51,.443,.354)+vec3(.85,.669,.419)*wash)+vec3(.012,.0095,.007)*(.6+wash);' + #10 +
'  }' + #10 +
'  fragment_color=vec4(srgb,1.);' + #10 +
'#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
'  gc_grass_display_active=false;' + #10 +
'  fragment_color.rgb=alb;' + #10 +
'#endif' + #10 +
'}' + #10
