'// Track gauge comes from the ribbon and matches the atlas and the carve.' + #10 +
'// Shade steel only on the two polished running surfaces. Ties and ballast' + #10 +
'// need a matte dielectric response even in full sun.' + #10 +
'float gcTrackBed(vec2 uv,vec2 dx,vec2 dy,vec2 world,float pixel,' + #10 +
'                 inout vec3 color,inout vec3 normal) {' + #10 +
'    vec2 aa=max(vec2(.0001),.5*(abs(dx)+abs(dy)));' + #10 +
'    float x=abs(uv.x-.5),dist=x-124.5/512.,d=abs(dist);' + #10 +
'    float track=1.-smoothstep(.012,.10,aa.x);' + #10 +
'    float head=(1.-smoothstep(.0105-aa.x,.0105+aa.x,d))*track;' + #10 +
'    float base=(1.-smoothstep(.026-aa.x,.026+aa.x,d))*track;' + #10 +
'    float toe=abs(dist+.001);' + #10 +
'    float join=1.-smoothstep(.029,.067+aa.x,toe);' + #10 +
'    float shoulder=smoothstep(.376,.51,x);' + #10 +
'    float grit=gcVergeNoise(world,2.,1233u);' + #10 +
'    float soot=gcVergeNoise(world,.25,1329u);' + #10 +
'    float fine=(1.-smoothstep(.03,.13,pixel));' + #10 +
'    vec3 ballast=(color-.42)*.81+vec3(.298,.284,.275);' + #10 +
'    ballast*=.89+.17*soot+.13*(grit-.5);' + #10 +
'    ballast*=1.-.26*shoulder-.19*join*track;' + #10 +
'    float plank=abs(fract(uv.y*10.)-.5);' + #10 +
'    float tie=(1.-smoothstep(.165-10.*aa.y,.165+10.*aa.y,plank))' + #10 +
'                *(1.-smoothstep(.375,.425,x))*(1.-smoothstep(.013,.06,aa.y));' + #10 +
'    float luma=dot(color,vec3(.3,.55,.15));' + #10 +
'    vec3 timber=vec3(.240,.204,.172)+.54*(luma-.435);' + #10 +
'    timber*=.87+.28*rp_stoneKey(ivec2(floor(uv.y*10.),0),0x255719b3u).x;' + #10 +
'    vec3 c=mix(ballast,timber,.81*tie);' + #10 +
'    float feet=1.-smoothstep(.046,.063+aa.x,d);' + #10 +
'    c=mix(c,vec3(.158,.129,.114)+.24*(luma-.4),feet*tie*fine*.93);' + #10 +
'    c=mix(c,vec3(.186,.139,.108)+.38*(luma-.38),base);' + #10 +
'    c=mix(c,vec3(.475,.461,.436)+.22*(luma-.4),head);' + #10 +
'    float lip=(1.-smoothstep(.002,.006+aa.x,abs(d-.0105)))*fine*track;' + #10 +
'    c*=1.-.33*lip;' + #10 +
'    normal=mix(normal,vec3(.5+.32*lip*sign(dist*(uv.x-.5)),.5,1.),min(1.,head+lip));' + #10 +
'    color=clamp(c,.06,.85);' + #10 +
'    return head;' + #10 +
'}' + #10 +
'// Granite courses on vertical faces. First coordinate runs along the' + #10 +
'// dominant wall axis, second coordinate is height above the local water.' + #10 +
'vec3 gcQuayStone(vec3 source,vec2 p,float pixel,inout vec3 normal) {' + #10 +
'    float wet=1.-smoothstep(.05,.52,p.y+.13*(gcVergeNoise(p,4.,6411u)-.5));' + #10 +
'    float tide=1.-smoothstep(.015,.104,abs(p.y-.20+.048*(gcVergeNoise(p,2.,6613u)-.5)));' + #10 +
'    float row=floor(p.y*2.);' + #10 +
'    vec2 tile=vec2(p.x*.75+.5*mod(row,2.)+.09*rp_stoneKey(ivec2(13,int(row)),0x4abdef7u).x,p.y*2.);' + #10 +
'    vec2 d=(.5-abs(fract(tile)-.5))*vec2(1.33333,.5);' + #10 +
'    vec3 v=rp_stoneKey(ivec2(floor(tile)),0x6da541b7u)-.5;' + #10 +
'    float mid=gcVergeNoise(p,2.,71u)-.5;' + #10 +
'    float vertical=gcVergeNoise(p*vec2(1.,.125),8.,5127u)-.5;' + #10 +
'    float fade=1.-smoothstep(.04,.32,pixel);' + #10 +
'    float joint=1.-smoothstep(.003-pixel*.4,.014+pixel*.5,min(d.x,d.y));' + #10 +
'    vec3 tint=vec3(.477,.446,.423)+vec3(.082,.045,.02)*v.y+v.x*.087+mid*.047;' + #10 +
'    tint+=.042*vertical;' + #10 +
'    if(pixel<.064) {' + #10 +
'        float grain=gcVergeNoise(p,128.,36u)-.5;' + #10 +
'        tint+=grain*.175*(1.-smoothstep(.005,.023,pixel));' + #10 +
'        float facet=gcVergeNoise(p,32.,311u)-.5;' + #10 +
'        tint+=facet*.101*(1.-smoothstep(.015,.052,pixel));' + #10 +
'    }' + #10 +
'    tint+=.135*(source-.52);' + #10 +
'    tint*=1.-joint*.55*fade;' + #10 +
'    tint*=vec3(1.)-wet*vec3(.34,.30,.34)-.10*tide;' + #10 +
'    vec2 bevel=(vec2(1.)-smoothstep(vec2(.004),vec2(.027),d))*sign(fract(tile)-.5);' + #10 +
'    normal=vec3(clamp(.5+(normal.xy-.5)*.24+bevel*.19*fade,.18,.82),1.);' + #10 +
'    return clamp(tint,.07,.8);' + #10 +
'}' + #10
