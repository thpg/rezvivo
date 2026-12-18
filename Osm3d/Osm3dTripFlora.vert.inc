'#version 330 core' + #10 +
'layout(location=0) in vec3 aPoint;' + #10 +
'layout(location=1) in vec3 aNormal;' + #10 +
'layout(location=2) in vec4 aSurface;' + #10 +
'layout(location=3) in vec4 aRoot;' + #10 +
'layout(location=4) in vec4 aStyle;' + #10 +
'layout(location=5) in vec3 aBloom;' + #10 +
'uniform mat4 uMatrix;' + #10 +
'uniform vec4 uRider;' + #10 +
'uniform vec3 uCamera;' + #10 +
'uniform vec4 uMotion;   // sky drift, travelling phase, smoothed effort, night' + #10 +
'out vec3 vNormal, vEye;' + #10 +
'out vec2 vUV;' + #10 +
'flat out float vPart;' + #10 +
'out float vPhase, vSeed, vResponse;' + #10 +
'const float tau = 6.28318530718;' + #10 +
'' + #10 +
'// The same joint attaches both wing pairs to the thorax. Bank the' + #10 +
'// complete body into each turn, then lift away from approaching riders.' + #10 +
'void butterfly(float seed, float arrival, float distanceToEye) {' + #10 +
'    float size = smoothstep(.41,.59,seed)*(1.-smoothstep(10.,16.,distanceToEye));' + #10 +
'    if (size<.002) {' + #10 +
'        vNormal = vec3(0.,1.,0.); vEye = vNormal;' + #10 +
'        gl_Position = vec4(2.,2.,2.,1.);' + #10 +
'        return;' + #10 +
'    }' + #10 +
'    float drift = uMotion.x;' + #10 +
'    float phase = drift*(11.+floor(seed*9.))+42.*seed;' + #10 +
'    float circle = phase+.65*sin(17.*drift+seed*3.);' + #10 +
'    vec2 h = vec2(cos(circle),sin(circle));' + #10 +
'    vec2 outward = mat2(aStyle.xy,-aStyle.y,aStyle.x)*h;' + #10 +
'    vec2 forward = vec2(-outward.y,outward.x);' + #10 +
'    float radius = aBloom.x+.12*sin(2.*phase)+.10*arrival;' + #10 +
'    float lift = .115*sin(41.*drift+24.*seed) + .36*arrival;' + #10 +
'    vec3 anchor = vec3(outward.x*radius,(aBloom.y+lift)*aStyle.w,outward.y*radius);' + #10 +
'    float bank = -.23+.25*sin(2.*phase+seed);' + #10 +
'    if (aSurface.z<10.5) {' + #10 +
'        float flap = drift*(331.+floor(seed*96.))+seed*89.+.39*sin(phase*3.);' + #10 +
'        float sweep = .33+(.74+.23*arrival)*sin(flap-.35*aSurface.y);' + #10 +
'        bank += sign(aPoint.x)*sweep;' + #10 +
'    }' + #10 +
'    mat2 roll = mat2(cos(bank),sin(bank),-sin(bank),cos(bank));' + #10 +
'    vec3 p = aPoint;' + #10 +
'    p.xy = roll*p.xy;' + #10 +
'    p.xz = outward*p.x+forward*p.z;' + #10 +
'    vec3 n = aNormal;' + #10 +
'    n.xy = roll*n.xy;' + #10 +
'    n.xz = outward*n.x+forward*n.z;' + #10 +
'    p = aRoot.xyz+(anchor+p*(size*(.84+.24*seed)))*aRoot.w;' + #10 +
'    gl_Position = uMatrix*vec4(p,1.);' + #10 +
'    vEye = uCamera-p;' + #10 +
'    vNormal = n;' + #10 +
'}' + #10 +
'void main() {' + #10 +
'    float seed = aStyle.z;' + #10 +
'    vPart = aSurface.z;' + #10 +
'    vUV = aSurface.xy;' + #10 +
'    vPhase = aSurface.w;' + #10 +
'    vSeed = seed;' + #10 +
'    float height = max(0.,aPoint.y);' + #10 +
'    float wave = sin(17.*uMotion.x+seed*31.+.62*height);' + #10 +
'    float curl = (.09+.21*seed)*height + .036*wave;' + #10 +
'    vec2 k = vec2(cos(curl),sin(curl));' + #10 +
'    mat2 turn = mat2(aStyle.xy,-aStyle.y,aStyle.x)*mat2(k.x,k.y,-k.y,k.x);' + #10 +
'    vec3 separation = (aRoot.xyz-uRider.xyz)*vec3(1.,.72,1.);' + #10 +
'    float d = length(separation);' + #10 +
'    float arrival = uRider.w*(1.-smoothstep(4.,17.,d));' + #10 +
'    float crest = abs(fract((d+height*.54)/41.-uMotion.y+.5)-.5);' + #10 +
'    float ripple = uRider.w*(1.-smoothstep(0.,.14,crest))*(1.-smoothstep(13.,47.,d));' + #10 +
'    vResponse = (.64*arrival+.36*ripple)*(.55+.45*uMotion.z);' + #10 +
'    if (aSurface.z>8.5) {' + #10 +
'        butterfly(seed,arrival,length(uCamera-aRoot.xyz));' + #10 +
'        return;' + #10 +
'    }' + #10 +
'    // Per-vertex displacements are relative to each petal''s own base.' + #10 +
'    // The stalk and the base remain joined through the whole opening.' + #10 +
'    vec3 local = aPoint + aBloom*(vResponse+.31*(seed-.5)-.56);' + #10 +
'    local.xz = turn*local.xz;' + #10 +
'    local.y *= aStyle.w;' + #10 +
'    // Roots stay fixed. Stems bow, then the blade tips open gently' + #10 +
'    // in the same rhythm as the wave coming from the back wheel.' + #10 +
'    float pulse = sin(uMotion.y*tau+seed*12.-height*.55);' + #10 +
'    if (aSurface.z==2. || aSurface.z==1.) {' + #10 +
'        float tip = aSurface.y*aSurface.y;' + #10 +
'        local.y += tip*(.053*wave+.069*uMotion.z*pulse);' + #10 +
'        local.xz *= 1.+.037*tip*pulse;' + #10 +
'    }' + #10 +
'    local.xz += height*height*vec2(.0029*wave,.0022*sin(uMotion.x*13.+seed*21.));' + #10 +
'    local.xz += height*.049*vec2(sin(seed*8.),cos(seed*12.));' + #10 +
'    vec3 p = aRoot.xyz + local*aRoot.w;' + #10 +
'    gl_Position = uMatrix*vec4(p,1.);' + #10 +
'    vEye = uCamera-p;' + #10 +
'    vNormal = aNormal;' + #10 +
'    vNormal.xz = turn*vNormal.xz;' + #10 +
'    vNormal.y /= aStyle.w;' + #10 +
'}' + #10
