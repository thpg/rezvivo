'// Visibility is evaluated on the light segment, before adding the light.' + #10 +
'// Coordinates are metres in camera space, including for large GPX origins.' + #10 +
'uniform vec4 fx_shadow; // enabled, world depth flag + wall count, riders, people' + #10 +
'uniform mat4 fx_shadow_projection;' + #10 +
'uniform vec4 fx_shadow_pose[FX_SHADOW_ROWS];' + #10 +
'uniform vec2 fx_contact_span;' + #10 +
'float fx_ground_contact(vec3 eye,vec3 up){' + #10 +
'    int base=int(fx_contact_span.x);' + #10 +
'    if(any(lessThan(eye,fx_shadow_pose[base].xyz)) ||' + #10 +
'       any(greaterThan(eye,fx_shadow_pose[base+1].xyz)))return 0.;' + #10 +
'    float shade=0.,bodyShade=0.;' + #10 +
'    for(int i=0;i<FX_CONTACT_LIMIT;i++){' + #10 +
'        if(float(i)>=fx_contact_span.y)break;' + #10 +
'        vec4 c=fx_shadow_pose[base+2+2*i];' + #10 +
'        vec3 d=eye-c.xyz;' + #10 +
'        float d2=dot(d,d), r2=c.w*c.w;' + #10 +
'        if(d2>=r2*4.)continue;' + #10 +
'        float h=dot(d,up);' + #10 +
'        // Keep the penumbra on the support plane, off the shoe upper.' + #10 +
'        float atGround=1.-smoothstep(.017,.085,abs(h));' + #10 +
'        vec4 axis=fx_shadow_pose[base+3+2*i];' + #10 +
'        float along=dot(d,axis.xyz);' + #10 +
'        float radial=max(0.,d2-along*along);' + #10 +
'        if(axis.w<0.){' + #10 +
'            // Diffuse underside occlusion. Follow the longitudinal grade.' + #10 +
'            float dy=abs(h-along*dot(axis.xyz,up));' + #10 +
'            float plane=1.-smoothstep(.031,.102,dy);' + #10 +
'            float r=(radial*2.15+along*along)/r2;' + #10 +
'            bodyShade=max(bodyShade,-axis.w*plane*exp2(-1.83*r));' + #10 +
'            continue;' + #10 +
'        }' + #10 +
'        float stretch=step(.5,dot(axis.xyz,axis.xyz));' + #10 +
'        float r=(radial*(1.+2.6*stretch)+along*along)/r2;' + #10 +
'        float core=.31*exp2(-2.2*r);' + #10 +
'        float soft=.12*(1.-smoothstep(.04,3.95,r));' + #10 +
'        shade=max(shade,axis.w*atGround*(core+soft));' + #10 +
'    }' + #10 +
'    // The soft occlusion beneath a torso should not erase a weaker' + #10 +
'    // contact at the toes. Overlapping feet still count only once.' + #10 +
'    return shade+bodyShade*(1.-shade);' + #10 +
'}' + #10 +
'' + #10 +
'// This is also the offset of the next data block at i == fx_shadow.z.' + #10 +
'int fx_bike_base(int i){' + #10 +
'    return min(i,FX_FULL_BIKES)*FX_BIKE_ROWS+max(i-FX_FULL_BIKES,0)*FX_COMPACT_ROWS;' + #10 +
'}' + #10 +
'// CGE draws world geometry with DefaultDepthRange = drFar (0.1 to 1).' + #10 +
'// Both the lit point and every depth sample must invert the same mapping.' + #10 +
'float fx_world_ndc(float d){return (d-.1)*(2./.9)-1.;}' + #10 +
'' + #10 +
'bool fx_person_inside(vec3 delta,vec3 up,vec4 limits) {' + #10 +
'    float y=dot(delta,up);' + #10 +
'    delta-=up*y;' + #10 +
'    return abs(y)<limits.y && dot(delta,delta)<limits.x*limits.x;' + #10 +
'}' + #10 +
'' + #10 +
'float fx_world_block(vec3 start,vec3 normal,vec3 L,float reach,vec3 lamp,float clearSq,vec4 foot,vec3 up) {' + #10 +
'    // The emitting surface and the receiver are not blockers. Clip to the' + #10 +
'    // near plane rather than stretching a shadow across the edge of the view.' + #10 +
'    float bias=clamp(.0016*abs(start.z),.012,.052);' + #10 +
'    float incidence=max(0.,dot(normal,-normalize(start)));' + #10 +
'    // A depth derivative across a curb can tilt a single texel almost' + #10 +
'    // perpendicular to the view. Bias grazing, upward rays off the surface.' + #10 +
'    float grazing=(1.-smoothstep(.045,.15,incidence))*smoothstep(.03,.13,dot(L,up));' + #10 +
'    normal=mix(normal,up,grazing);' + #10 +
'    bias=max(bias,.024*smoothstep(.86,.99,dot(normal,up)));' + #10 +
'    vec3 a=start+bias*normal;' + #10 +
'    float len=reach-.15;' + #10 +
'    if(L.z>.0001)len=min(len,(-.08-a.z)/L.z);' + #10 +
'    if(len<.09)return 0.;' + #10 +
'    vec4 c=fx_shadow_projection*vec4(a,1.);' + #10 +
'    vec4 d=fx_shadow_projection*vec4(L*len,0.);' + #10 +
'    vec2 size=vec2(screen_width,screen_height);' + #10 +
'    float block=0.;' + #10 +
'    // Looking down on the receiver, depth sees only the top of a solid.' + #10 +
'    // Extend it towards its footprint. Keep a thin shell at grazing angles.' + #10 +
'    float shell=.17+1.55*incidence*incidence;' + #10 +
'#ifdef GL_ES' + #10 +
'    const int steps=12;' + #10 +
'#else' + #10 +
'    const int steps=24;' + #10 +
'#endif' + #10 +
'    float stride=1./float(steps);' + #10 +
'    for(int i=0;i<steps;i++){' + #10 +
'        float u=(float(i)+.5)*stride;' + #10 +
'        float t=u*(.32+.68*u);' + #10 +
'        vec4 h=c+t*d;' + #10 +
'        if(h.w<=0.||any(greaterThanEqual(abs(h.xy),vec2(h.w))))break;' + #10 +
'        vec2 uv=h.xy/h.w*.5+.5;' + #10 +
'        ivec2 ip=min(ivec2(uv*size),ivec2(size)-ivec2(1));' + #10 +
'        float depth=screen_get_depth_fast(ip);' + #10 +
'        if(depth>=1.||depth<.1)continue;' + #10 +
'        float z=fx_world_ndc(depth);' + #10 +
'        float surfaceZ=(fx_inverse_projection[2].z*z+fx_inverse_projection[3].z)/' + #10 +
'                       (fx_inverse_projection[2].w*z+fx_inverse_projection[3].w);' + #10 +
'        float gap=surfaceZ-(a.z+t*len*L.z);' + #10 +
'        float thickness=min(2.2,shell+len*stride*(.35+1.36*u)*abs(L.z)+.025*len*t);' + #10 +
'        if(gap<bias||gap>thickness)continue;' + #10 +
'        // A sample on the same road plane can be closer in camera depth' + #10 +
'        // than the ray at grazing angles. Check the actual texel centre.' + #10 +
'        vec4 p=fx_inverse_projection*vec4((vec2(ip)+.5)*2./size-1.,z,1.);' + #10 +
'        vec3 point=p.xyz/p.w;' + #10 +
'        float height=dot(normal,point-start);' + #10 +
'        if(height<=bias)continue;' + #10 +
'        // Do not reproject the same rider as an opaque slab of depth, or' + #10 +
'        // let the frame carrying a headlight occult its own light cone.' + #10 +
'        vec3 q=point-lamp;' + #10 +
'        if(dot(q,q)<clearSq)continue;' + #10 +
'        // The narrow shaft has an analytic silhouette below. A finite' + #10 +
'        // number of depth steps would stamp a row of disjoint bars.' + #10 +
'        if(foot.w!=0.){' + #10 +
'            vec3 b=point-foot.xyz;' + #10 +
'            float y=dot(b,up);' + #10 +
'            float h=dot(lamp-foot.xyz,up);' + #10 +
'            if(y>-.10 && y<h*1.088+.13){' + #10 +
'                b-=up*y;' + #10 +
'                float width=abs(foot.w)+.045+min(.12,abs(point.z)*.00078);' + #10 +
'                vec3 arm=lamp-foot.xyz-up*h;' + #10 +
'                // Osm3dStreetLamps bends the upper 65% quadratically.' + #10 +
'                // Both the curved post and the head bracket have to be' + #10 +
'                // excluded from the stepped search, not just the foot.' + #10 +
'                if(foot.w<0.){' + #10 +
'                    float t=clamp((.933*y/max(h,.05)-.35)/.65,0.,1.);' + #10 +
'                    b-=arm*(.736*t*t);' + #10 +
'                }' + #10 +
'                if(dot(b,b)<width*width)continue;' + #10 +
'                if(y>h*(foot.w<0.?.979:.895)){' + #10 +
'                    float u=clamp(dot(b,arm)/max(dot(arm,arm),.001),0.,1.);' + #10 +
'                    b-=u*arm;' + #10 +
'                    if(dot(b,b)<width*width)continue;' + #10 +
'                }' + #10 +
'            }' + #10 +
'        }' + #10 +
'        bool proxy=false;' + #10 +
'        for(int j=0;j<FX_MAX_BIKES;j++){' + #10 +
'            if(float(j)>=fx_shadow.z)break;' + #10 +
'            q=point-fx_shadow_pose[fx_bike_base(j)].xyz;' + #10 +
'            if(dot(q,q)<1.63){proxy=true;break;}' + #10 +
'        }' + #10 +
'        if(proxy)continue;' + #10 +
'        // A depth sample on a posed body would duplicate the analytic' + #10 +
'        // shadow as a series of strips, especially with a low headlight.' + #10 +
'        for(int j=0;j<FX_MAX_PEOPLE;j++){' + #10 +
'            if(float(j)>=fx_shadow.w)break;' + #10 +
'            int b=fx_bike_base(int(fx_shadow.z))+FX_PERSON_ROWS*j;' + #10 +
'            vec4 body=fx_shadow_pose[b];' + #10 +
'            q=point-body.xyz;' + #10 +
'            if(dot(q,q)<body.w && fx_person_inside(q,up,fx_shadow_pose[b+1])){proxy=true;break;}' + #10 +
'        }' + #10 +
'        if(proxy)continue;' + #10 +
'        float hit=smoothstep(bias,2.4*bias,min(height,gap));' + #10 +
'        hit*=1.-smoothstep(.64*thickness,thickness,gap);' + #10 +
'        block=max(block,hit);' + #10 +
'        if(block>.985)break;' + #10 +
'    }' + #10 +
'    return block;' + #10 +
'}' + #10 +
'' + #10 +
'float fx_taper(vec3 origin,vec3 L,float reach,vec3 startPt,vec3 endPt,float r0,float r1,float softness){' + #10 +
'    vec3 axis=endPt-startPt,offset=startPt-origin;' + #10 +
'    vec3 transverse=axis-L*dot(axis,L);' + #10 +
'    float s=clamp(-dot(offset,transverse)/max(dot(transverse,transverse),1.e-8),0.,1.);' + #10 +
'    vec3 closest=offset+s*axis;' + #10 +
'    float t=dot(closest,L);' + #10 +
'    if(t<.035||t>reach-.085)return 0.;' + #10 +
'    vec3 delta=closest-t*L;' + #10 +
'    float width=.009+softness*t/reach;' + #10 +
'    float r=mix(r0,r1,s);' + #10 +
'    return (1.-smoothstep(max(0.,r-width),r+width,length(delta)))*' + #10 +
'           smoothstep(.035,.035+r,t);' + #10 +
'}' + #10 +
'void fx_unpack(vec4 pair,vec3 center,out vec3 a,out vec3 b) {' + #10 +
'    // Inverse of PackedSegment. Two relative coordinates per component.' + #10 +
'    vec3 first=floor(pair.xyz*(1./4096.));' + #10 +
'    vec3 second=pair.xyz-4096.*first;' + #10 +
'    a=center+(first-2048.)*(1./1024.);' + #10 +
'    b=center+(second-2048.)*(1./1024.);' + #10 +
'}' + #10 +
'float fx_packed_capsule(vec3 origin,vec3 L,float reach,vec4 pair,vec3 center,float softness) {' + #10 +
'    vec3 a,b;' + #10 +
'    fx_unpack(pair,center,a,b);' + #10 +
'    return fx_taper(origin,L,reach,a,b,pair.w,pair.w,softness);' + #10 +
'}' + #10 +
'' + #10 +
'// Four chains share a joint at the knee. The four saved slots carry' + #10 +
'// the moving tail and ears. Matches PackPerson, still 14 rows per actor.' + #10 +
'float fx_dog_block(vec3 eye,vec3 L,float len,int base,vec3 center,float mid,float blur){' + #10 +
'    vec3 a,b,head,nose;' + #10 +
'    vec4 body=fx_shadow_pose[base+2];' + #10 +
'    fx_unpack(body,center,a,b);' + #10 +
'    float hit=fx_taper(eye,L,len,a,b,.69*body.w,.9*body.w,blur);' + #10 +
'    if(hit>.985)return hit;' + #10 +
'    vec4 neck=fx_shadow_pose[base+3];' + #10 +
'    fx_unpack(neck,center,a,b);' + #10 +
'    hit=max(hit,fx_taper(eye,L,len,a,b,.95*neck.w,.76*neck.w,blur));' + #10 +
'    vec4 skull=fx_shadow_pose[base+4];' + #10 +
'    fx_unpack(skull,center,head,nose);' + #10 +
'    hit=max(hit,fx_taper(eye,L,len,head,nose,1.14*skull.w,.44*skull.w,blur));' + #10 +
'    if(hit>.985)return hit;' + #10 +
'    vec4 tail=fx_shadow_pose[base+5];' + #10 +
'    fx_unpack(tail,center,a,b);' + #10 +
'    for(int k=0;k<4;k++){' + #10 +
'        vec4 thigh=fx_shadow_pose[base+6+2*k];' + #10 +
'        vec4 shin=fx_shadow_pose[base+7+2*k];' + #10 +
'        vec3 hip,knee,extra,toe;' + #10 +
'        fx_unpack(thigh,center,hip,knee);' + #10 +
'        fx_unpack(shin,center,extra,toe);' + #10 +
'        hit=max(hit,fx_taper(eye,L,len,hip,knee,1.21*thigh.w,.68*thigh.w,blur));' + #10 +
'        hit=max(hit,fx_taper(eye,L,len,knee,toe,shin.w,.78*shin.w,blur));' + #10 +
'        if(k<2){' + #10 +
'            float r=k==0 ? tail.w : mid;' + #10 +
'            hit=max(hit,fx_taper(eye,L,len,a,extra,tail.w,r,blur));' + #10 +
'            a=extra;' + #10 +
'            if(k==1)hit=max(hit,fx_taper(eye,L,len,a,b,mid,.22*mid,blur));' + #10 +
'        }else{' + #10 +
'            hit=max(hit,fx_taper(eye,L,len,head,extra,.73*skull.w,.12*skull.w,blur));' + #10 +
'        }' + #10 +
'        if(hit>.985)return hit;' + #10 +
'    }' + #10 +
'    return hit;' + #10 +
'}' + #10 +
'' + #10 +
'float fx_wheel(vec3 origin,vec3 L,float reach,vec3 axis,vec4 hub,float softness){' + #10 +
'    vec3 q=hub.xyz-origin;' + #10 +
'    float den=dot(axis,L);' + #10 +
'    float plane=dot(q,axis);' + #10 +
'    // The projected rim becomes an ellipse under oblique illumination.' + #10 +
'    // Test the two crossings of its cylinder as well as the wheel plane.' + #10 +
'    vec3 inPlane=L-axis*den, center=q-axis*plane;' + #10 +
'    float k=max(dot(inPlane,inPlane),1.e-6);' + #10 +
'    float mid=dot(inPlane,center)/k;' + #10 +
'    vec3 nearAxis=center-inPlane*mid;' + #10 +
'    float delta=sqrt(max(0.,hub.w*hub.w-dot(nearAxis,nearAxis))/k);' + #10 +
'    float a=mid-delta,b=mid+delta;' + #10 +
'    float t=abs(plane-den*a)<abs(plane-den*b)?a:b;' + #10 +
'    t=clamp(t,.025,reach-.10);' + #10 +
'    float radial=length(center-t*inPlane);' + #10 +
'    float dist=length(vec2(plane-den*t,radial-hub.w));' + #10 +
'    if(abs(den)>.02){' + #10 +
'        float s=clamp(plane/den,.025,reach-.10);' + #10 +
'        vec3 q2=center-s*inPlane;' + #10 +
'        float err=length(vec2(plane-den*s,length(q2)-hub.w));' + #10 +
'        if(err<dist){dist=err;t=s;}' + #10 +
'    }' + #10 +
'    float width=.012+softness*t/reach;' + #10 +
'    return 1.-smoothstep(.008,.028+width,dist);' + #10 +
'}' + #10 +
'' + #10 +
'float fx_shaft(vec3 eye,vec3 toLamp,vec4 foot,vec3 up){' + #10 +
'    vec3 along=toLamp-up*dot(up,toLamp);' + #10 +
'    vec3 base=foot.xyz-eye;' + #10 +
'    vec3 toward=base-up*dot(up,base);' + #10 +
'    float t=dot(toward,along)/max(dot(along,along),.00001);' + #10 +
'    if(t<=0.||t>=.99)return 0.;' + #10 +
'    float height=dot(up,toLamp-base);' + #10 +
'    float y=dot(up,t*toLamp-base);' + #10 +
'    if(y<-.03||y>height-.25)return 0.;' + #10 +
'    float radius=abs(foot.w)*mix(1.,foot.w<0.?.29:.43,clamp(y/max(.1,height),0.,1.));' + #10 +
'    float soft=.018+.125*t;' + #10 +
'    float d=length(toward-t*along);' + #10 +
'    float penumbra=min(1.,radius/max(soft,.001));' + #10 +
'    return (1.-smoothstep(radius-soft,radius+soft,d))*penumbra;' + #10 +
'}' + #10 +
'float fx_person_block(vec3 eye,vec3 L,float len,float radius,vec3 up) {' + #10 +
'    float block=0.;' + #10 +
'    vec3 transverse=cross(L,up);' + #10 +
'    float lateralSq=dot(transverse,transverse);' + #10 +
'    for(int i=0;i<FX_MAX_PEOPLE;i++){' + #10 +
'        if(float(i)>=fx_shadow.w)break;' + #10 +
'        int b=fx_bike_base(int(fx_shadow.z))+FX_PERSON_ROWS*i;' + #10 +
'        vec4 bound=fx_shadow_pose[b];' + #10 +
'        vec3 q=bound.xyz-eye;' + #10 +
'        vec3 offset=q-L*clamp(dot(q,L),0.,len);' + #10 +
'        // Clip the light segment against the pose bounds in 3D and' + #10 +
'        // across the light in plan. An outstretched arm expands both.' + #10 +
'        vec4 limits=fx_shadow_pose[b+1];' + #10 +
'        float side=dot(q,transverse);' + #10 +
'        float blur=radius+.105;' + #10 +
'        float width=limits.x+blur;' + #10 +
'        if(dot(offset,offset)>bound.w+blur*(2.5+blur) || side*side>width*width*lateralSq)continue;' + #10 +
'        // Suppress self-shadow on the body while keeping contact on the ground.' + #10 +
'        if(-dot(q,up)>limits.z && fx_person_inside(q,up,limits))continue;' + #10 +
'        if(limits.w<0.){' + #10 +
'            block=max(block,fx_dog_block(eye,L,len,b,bound.xyz,-limits.w,blur));' + #10 +
'            if(block>.985)return block;' + #10 +
'            continue;' + #10 +
'        }' + #10 +
'        for(int j=2;j<FX_PERSON_ROWS;j++){' + #10 +
'            block=max(block,fx_packed_capsule(eye,L,len,fx_shadow_pose[b+j],bound.xyz,blur));' + #10 +
'            if(block>.985)return block;' + #10 +
'        }' + #10 +
'    }' + #10 +
'    return block;' + #10 +
'}' + #10 +
'' + #10 +
'// Clip a headlight ray against the vertical slabs in the streamed fence mesh.' + #10 +
'// Intersect in plan, then interpolate the two base levels and wall heights.' + #10 +
'// Both faces block. A projected gap between depth samples cannot open a hole.' + #10 +
'float fx_wall_block(vec3 point,vec3 delta,vec3 up) {' + #10 +
'    vec3 side=cross(delta,up);' + #10 +
'    float h2=dot(side,side),block=0.;' + #10 +
'    if(h2<.01)return 0.;' + #10 +
'    vec3 along=cross(up,side)/h2;' + #10 +
'    int base=fx_bike_base(int(fx_shadow.z))+FX_PERSON_ROWS*int(fx_shadow.w);' + #10 +
'    for(int i=0;i<FX_MAX_WALLS;i++){' + #10 +
'        if(float(i+1)>=fx_shadow.y)break;' + #10 +
'        vec4 a=fx_shadow_pose[base+2*i],b=fx_shadow_pose[base+2*i+1];' + #10 +
'        vec3 offset=a.xyz-point,edge=b.xyz-a.xyz;' + #10 +
'        float den=dot(edge,side);' + #10 +
'        if(abs(den)<.00001)continue;' + #10 +
'        float u=-dot(offset,side)/den;' + #10 +
'        if(u<-.0002 || u>1.0002)continue;' + #10 +
'        vec3 foot=offset+u*edge;' + #10 +
'        float t=dot(foot,along);' + #10 +
'        if(t<=0. || t>=1. || t*t*h2<.0025)continue;' + #10 +
'        float height=dot(t*delta-foot,up);' + #10 +
'        float inside=min(height+.025,mix(a.w,b.w,u)-height);' + #10 +
'        float penumbra=.01+.048*t;' + #10 +
'        block=max(block,smoothstep(-penumbra,penumbra,inside));' + #10 +
'        if(block>.985)break;' + #10 +
'    }' + #10 +
'    return block;' + #10 +
'}' + #10 +
'' + #10 +
'float fx_visibility(vec3 eye,vec3 n,vec3 lamp,float power,float radius,float clearSq,vec4 foot,vec3 up,bool beam,bool hostWall) {' + #10 +
'    if(fx_shadow.x<.5||power<.003)return 1.;' + #10 +
'    vec3 delta=lamp-eye;' + #10 +
'    float len=length(delta);' + #10 +
'    if(len<.28)return 1.;' + #10 +
'    vec3 L=delta/len;' + #10 +
'    float block=0.;' + #10 +
'    if(beam && fx_shadow.y>1.5){' + #10 +
'        block=fx_wall_block(eye,delta,up);' + #10 +
'        if(block>.985)return 1.-.94*block*smoothstep(.003,.018,power);' + #10 +
'    }' + #10 +
'    // An eye-space pose still casts outside the camera silhouette.' + #10 +
'    // The bounding sphere rejects the entire pose for unrelated light rays.' + #10 +
'    for(int i=0;i<FX_MAX_BIKES;i++){' + #10 +
'        if(float(i)>=fx_shadow.z)break;' + #10 +
'        int b=fx_bike_base(i);' + #10 +
'        vec4 bound=fx_shadow_pose[b];' + #10 +
'        vec3 q=bound.xyz-eye;' + #10 +
'        vec3 offset=q-L*clamp(dot(q,L),0.,len);' + #10 +
'        if(dot(offset,offset)>1.96||length(bound.xyz-lamp)<.75)continue;' + #10 +
'        for(int j=0;j<FX_BIKE_ROWS-4;j++){' + #10 +
'            if(float(j)>=bound.w)break;' + #10 +
'            block=max(block,fx_packed_capsule(eye,L,len,fx_shadow_pose[b+4+j],bound.xyz,radius));' + #10 +
'            if(block>.985)break;' + #10 +
'        }' + #10 +
'        vec4 axis=fx_shadow_pose[b+1];' + #10 +
'        for(int j=0;j<2;j++){' + #10 +
'            if(float(j)>=axis.w)break;' + #10 +
'            block=max(block,fx_wheel(eye,L,len,axis.xyz,fx_shadow_pose[b+2+j],radius));' + #10 +
'        }' + #10 +
'    }' + #10 +
'    if(fx_shadow.y>.5&&block<.985){' + #10 +
'        if(foot.w!=0.)block=max(block,fx_shaft(eye,delta,foot,up));' + #10 +
'        if(fx_shadow.w>.5)block=max(block,fx_person_block(eye,L,len,radius,up));' + #10 +
'        if(!hostWall && block<.985)block=max(block,fx_world_block(eye,n,L,len,lamp,clearSq,foot,up));' + #10 +
'    }' + #10 +
'    return 1.-.94*block*smoothstep(.003,.018,power);' + #10 +
'}' + #10
