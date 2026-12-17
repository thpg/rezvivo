'// Four nearby visible vehicles. Each uses the plane of its suspension,' + #10 +
'// dimensions, actual track and axle positions. All coordinates in eye space.' + #10 +
'uniform vec4 fx_car_pose[20];' + #10 +
'' + #10 +
'float fxCarBox(vec2 p,vec2 size,float r){' + #10 +
'    vec2 d=abs(p)-(size-vec2(r));' + #10 +
'    return length(max(d,vec2(0.)))+min(max(d.x,d.y),0.)-r;' + #10 +
'}' + #10 +
'' + #10 +
'// Signed clearance of the outline swept by a rounded box along the sun ray.' + #10 +
'// The extra separating axis clips the two corners facing away from the ray.' + #10 +
'float fxCarSweep(vec2 p,vec2 size,float r,vec2 shift,vec2 side,float bottom,float top){' + #10 +
'    vec2 q=p-shift*((bottom+top)*.5);' + #10 +
'    float edge=fxCarBox(q,size+abs(shift)*((top-bottom)*.5),r);' + #10 +
'    float cut=abs(dot(q,side))-dot(abs(side),size-vec2(r))-r;' + #10 +
'    return max(edge,cut);' + #10 +
'}' + #10 +
'' + #10 +
'// Hull of the two rounded cross sections at belt and roof height.' + #10 +
'// A corner only contributes a sloping boundary if one axis expands' + #10 +
'// and the other contracts. Resolve all four supporting lines together.' + #10 +
'float fxCarCabin(vec2 p,vec2 a,vec2 b,vec2 w0,vec2 w1,float r){' + #10 +
'    vec2 lo=min(a-w0,b-w1),hi=max(a+w0,b+w1);' + #10 +
'    float d=fxCarBox(p-(lo+hi)*.5,(hi-lo)*.5,r);' + #10 +
'    vec4 sx=vec4(1.,1.,-1.,-1.),sy=vec4(1.,-1.,1.,-1.);' + #10 +
'    vec4 dx=(b.x-a.x)*sx+(w1.x-w0.x),dy=(b.y-a.y)*sy+(w1.y-w0.y);' + #10 +
'    vec4 vx=(p.x-a.x)*sx-w0.x+r,vy=(p.y-a.y)*sy-w0.y+r;' + #10 +
'    vec4 side=(vx*abs(dy)+vy*abs(dx))*inversesqrt(max(vec4(.000001),dx*dx+dy*dy))-r;' + #10 +
'    side=mix(side,vec4(-100.),step(vec4(0.),dx*dy));' + #10 +
'    return max(d,max(max(side.x,side.y),max(side.z,side.w)));' + #10 +
'}' + #10 +
'' + #10 +
'float fxCarShade(vec3 p,vec3 sun,vec3 color){' + #10 +
'    float shade=0.;' + #10 +
'    for(int i=0;i<4;i++){' + #10 +
'        int n=i*5;' + #10 +
'        vec4 c=fx_car_pose[n];if(c.w<=0.)break;' + #10 +
'        vec3 delta=p-c.xyz;' + #10 +
'        vec4 f=fx_car_pose[n+1],r=fx_car_pose[n+2],axle=fx_car_pose[n+3];' + #10 +
'        vec2 halfSize=vec2(f.w,r.w);' + #10 +
'        float extent=f.w+r.w+axle.w*3.4;' + #10 +
'        if(dot(delta,delta)>extent*extent)continue;' + #10 +
'        vec3 up=cross(f.xyz,r.xyz);' + #10 +
'        float y=dot(delta,up);' + #10 +
'        // Keep bridges, walls, the body and other road levels clear.' + #10 +
'        if(abs(y)>.34)continue;' + #10 +
'        vec2 q=vec2(dot(delta,f.xyz),dot(delta,r.xyz));' + #10 +
'        float body=fxCarBox(q,halfSize*vec2(.93,.86),.34);' + #10 +
'        float ao=.52*(1.-smoothstep(-.44,.38,body));' + #10 +
'        vec4 extra=fx_car_pose[n+4];' + #10 +
'        vec2 tire=vec2(q.x-axle.x,abs(q.y)-axle.z);' + #10 +
'        vec2 back=vec2(q.x-axle.y,abs(q.y)-extra.x);' + #10 +
'        if(dot(back,back)<dot(tire,tire))tire=back;' + #10 +
'        if(extra.z>.01){' + #10 +
'            vec2 third=vec2(q.x-extra.y,abs(q.y)-extra.z);' + #10 +
'            if(dot(third,third)<dot(tire,tire))tire=third;' + #10 +
'        }' + #10 +
'        tire/=clamp(extra.w/.30,.8,1.65);' + #10 +
'        vec2 contactGap=max(abs(tire)-vec2(.067,.070),vec2(0.));' + #10 +
'        float rubber=.56*exp2(-dot(contactGap,contactGap)*94.)+.28*exp2(-dot(tire,tire)*13.);' + #10 +
'        ao+=rubber*(1.-ao);' + #10 +
'        float elevation=dot(sun,up);' + #10 +
'        float direct=0.;' + #10 +
'        if(elevation>.055){' + #10 +
'            vec2 shift=-vec2(dot(sun,f.xyz),dot(sun,r.xyz))*axle.w/max(.30,elevation);' + #10 +
'            vec2 side=vec2(-shift.y,shift.x)*inversesqrt(max(.000001,dot(shift,shift)));' + #10 +
'            vec2 belt=halfSize*vec2(.967,.95);' + #10 +
'            float low=fxCarSweep(q,belt,.34,shift,side,.123,.55);' + #10 +
'            float van=smoothstep(1.70,2.4,axle.w);' + #10 +
'            vec2 roof=halfSize*mix(vec2(.56,.824),vec2(.94,.96),van);' + #10 +
'            vec2 crown=shift*.945-vec2(f.w*.143*(1.-van),0.);' + #10 +
'            float high=fxCarCabin(q,shift*.55,crown,belt,roof,.34);' + #10 +
'            float blur=.044+.00145*abs(p.z);' + #10 +
'            float beam=1.-smoothstep(-blur,blur,min(low,high));' + #10 +
'            float luma=dot(color,vec3(.2126,.7152,.0722));' + #10 +
'            direct=.548*beam*smoothstep(.22,.56,luma)*smoothstep(.055,.25,elevation);' + #10 +
'        }' + #10 +
'        float plane=1.-smoothstep(.085,.34,abs(y));' + #10 +
'        shade=max(shade,c.w*plane*(ao+direct*(1.-ao)));' + #10 +
'    }' + #10 +
'    return min(.89,shade);' + #10 +
'}' + #10
