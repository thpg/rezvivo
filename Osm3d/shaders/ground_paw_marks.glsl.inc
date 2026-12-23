    '// A single rolling stamp set for the whole viewport. Only visible snow' + #10 +
    '// inside the joint bounds needs to consider individual contacts.' + #10 +
    'uniform vec4 gc_paw_marks[34];' + #10 +
    'vec3 gcSnowPaws(vec3 local,float pixel){' + #10 +
    '    vec3 lo=gc_paw_marks[0].xyz-gc_ground_origin;' + #10 +
    '    vec3 hi=gc_paw_marks[1].xyz-gc_ground_origin;' + #10 +
    '    if(any(lessThan(local,lo)) || any(greaterThan(local,hi)))return vec3(0.);' + #10 +
    '    float nearest=1000.;' + #10 +
    '    vec2 p=vec2(0.),axis=vec2(0.);' + #10 +
    '    float radius=.04;' + #10 +
    '    float grainKey=0.;' + #10 +
    '    ivec2 cell=clamp(ivec2((local.xz-lo.xz)*(16./(hi.xz-lo.xz))),ivec2(0),ivec2(15));' + #10 +
    '    uint mask=uint(gc_paw_marks[2+(cell.x>>2)][cell.x&3]) & uint(gc_paw_marks[6+(cell.y>>2)][cell.y&3]);' + #10 +
    '    if(mask==0u)return vec3(0.);' + #10 +
    '    for(int it=0;it<24;it++){' + #10 +
    '        if(mask==0u)break;' + #10 +
    '        // Isolate one power of two. GLSL 1.30 and ES 3.0 can' + #10 +
    '        // extract its index without findLSB or bit reinterprets.' + #10 +
    '        uint item=mask & (~mask+1u);' + #10 +
    '        int k=int(log2(float(item))+.5);' + #10 +
    '        mask^=item;' + #10 +
    '        vec4 mark=gc_paw_marks[k+10];' + #10 +
    '        vec3 d=local-(mark.xyz-gc_ground_origin);' + #10 +
    '        float rr=dot(d.xz,d.xz);' + #10 +
    '        if(rr>min(nearest,.012) || abs(d.y)>.19)continue;' + #10 +
    '        float r=floor(mark.w)*.001;' + #10 +
    '        if(rr>2.65*r*r)continue;' + #10 +
    '        nearest=rr;' + #10 +
    '        p=d.xz;' + #10 +
    '        axis=vec2(fract(mark.w),0.);' + #10 +
    '        radius=r;' + #10 +
    '        grainKey=fract(dot(mark.xz,vec2(.849,.721)));' + #10 +
    '    }' + #10 +
    '    if(nearest>1.)return vec3(0.);' + #10 +
    '    float yaw=(axis.x-.5)*6.981317;' + #10 +
    '    axis=vec2(sin(yaw),cos(yaw));' + #10 +
    '    vec2 right=vec2(axis.y,-axis.x);' + #10 +
    '    vec2 q=vec2(dot(p,right),dot(p,axis))/radius;' + #10 +
    '    float fp=pixel/radius;' + #10 +
    '    // Central toes lead the shorter outer pair. The rear pad has two' + #10 +
    '    // lobes and an asymmetric forward edge. Coordinates are heel to toes.' + #10 +
    '    float scatter=sin(28.*q.x-11.*q.y+17.*grainKey)*sin(21.*q.y+9.*q.x);' + #10 +
    '    q.y+=q.x*(grainKey-.5)*.136;' + #10 +
    '    vec2 halfP=vec2(abs(q.x),q.y);' + #10 +
    '    vec2 a=(halfP-vec2(.227,.65))*vec2(1.0,.73);' + #10 +
    '    vec2 b=(halfP-vec2(.646,.244))*vec2(1.0,.75);' + #10 +
    '    vec2 c=(halfP-vec2(.249,-.538))*vec2(.91,1.);' + #10 +
    '    vec2 d=(halfP-vec2(.01,-.33))*vec2(.80,.88);' + #10 +
    '    float toes=sqrt(min(dot(a,a),dot(b,b)))-.209;' + #10 +
    '    float pad=sqrt(min(dot(c,c),dot(d,d)))-.307;' + #10 +
    '    vec2 toeAxis=dot(a,a)<dot(b,b)?a:b;' + #10 +
    '    vec2 heelAxis=dot(c,c)<dot(d,d)?c:d;' + #10 +
    '    vec2 slope=toes<pad?toeAxis:heelAxis;' + #10 +
    '    vec2 e=(halfP-vec2(.204,1.015))*vec2(1.,.72);' + #10 +
    '    vec2 f=(halfP-vec2(.718,.615))*vec2(1.,.81);' + #10 +
    '    float claw=sqrt(min(dot(e,e),dot(f,f)))-.061;' + #10 +
    '    float crisp=1.-smoothstep(.05,.21,fp);' + #10 +
    '    float surface=min(toes,pad)+.026*scatter*crisp;' + #10 +
    '    surface=min(surface,claw+.17*(1.-crisp));' + #10 +
    '    slope.x*=sign(q.x);' + #10 +
    '    float dist=length(q);' + #10 +
    '    float lobes=1.-smoothstep(.07,.53,fp);' + #10 +
    '    // Consolidate to one soft depression once individual toes are subpixel.' + #10 +
    '    float inside=1.-smoothstep(-.09-fp*.38,.09+fp*.38,surface);' + #10 +
    '    float hollow=1.-smoothstep(.36,1.14,dist);' + #10 +
    '    float snow=1.-smoothstep(.60,1.31,dist);' + #10 +
    '    float compressed=mix(.42*hollow,.63*inside,lobes)+.11*snow;' + #10 +
    '    float bevel=smoothstep(.35,.91,dist)*(1.-smoothstep(.97,1.31,dist));' + #10 +
    '    float cover=1.-smoothstep(.26,1.06,fp);' + #10 +
    '    vec2 grad=.37*bevel*q;' + #10 +
    '    float rim=1.-smoothstep(.0,.115,abs(surface));' + #10 +
    '    vec2 localGrad=grad+slope*(rim*lobes*1.12);' + #10 +
    '    float weight=.82+.17*grainKey+.075*scatter*crisp;' + #10 +
    '    float shade=compressed*.66*weight-.083*bevel;' + #10 +
    '    return vec3(right*localGrad.x+axis*localGrad.y,shade)*cover;' + #10 +
    '}' + #10
