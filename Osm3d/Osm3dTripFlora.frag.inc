'#version 330 core' + #10 +
'in vec3 vNormal, vEye;' + #10 +
'in vec2 vUV;' + #10 +
'flat in float vPart;' + #10 +
'in float vPhase, vSeed, vResponse;' + #10 +
'uniform vec3 uSun;' + #10 +
'uniform vec4 uMotion;' + #10 +
'uniform float uSnow;' + #10 +
'out vec4 fragColor;' + #10 +
'const float tau = 6.28318530718;' + #10 +
'' + #10 +
'float raised(float x) { return x*x; }' + #10 +
'float line(float x,float w) { return 1.-smoothstep(w,w*2.,abs(x)); }' + #10 +
'void main() {' + #10 +
'    vec3 n = normalize(vNormal);' + #10 +
'    vec3 eye = normalize(vEye);' + #10 +
'    if (dot(n,eye)<0.) n = -n;' + #10 +
'    float facing = clamp(dot(eye,n),0.,1.);' + #10 +
'    float rim = raised(1.-facing);' + #10 +
'    float light = dot(n,uSun);' + #10 +
'    float phase = vPhase;' + #10 +
'    float s = vSeed;' + #10 +
'    float u = vUV.x;' + #10 +
'    float t = vUV.y;' + #10 +
'    float x = u*2.-1.;' + #10 +
'    float edge = smoothstep(.71,1.,abs(x));' + #10 +
'    float glow = .5+.5*sin(uMotion.x*19.+s*31.+phase*6.+t*2.);' + #10 +
'    vec3 jade = vec3(.035,.49,.39);' + #10 +
'    vec3 iris = vec3(.23,.081,.67);' + #10 +
'    vec3 shell = vec3(1.,.165,.41);' + #10 +
'    vec3 cream = vec3(1.,.87,.42);' + #10 +
'    vec3 ice = vec3(.27,.96,1.);' + #10 +
'    vec3 gold = vec3(1.,.54,.12);' + #10 +
'    vec3 hue = mix(iris,shell,smoothstep(.04,.55,s));' + #10 +
'    hue = mix(hue,ice,smoothstep(.6,.9,s));' + #10 +
'    float haze = smoothstep(18.,96.,length(vEye));' + #10 +
'    vec3 colour;' + #10 +
'    float luminous = 0.;' + #10 +
'    float transmit = .12;' + #10 +
'    if (vPart<.5) {' + #10 +
'        float ribbon = .5+.5*cos(tau*(u*5.+t*.88));' + #10 +
'        colour = mix(vec3(.045,.11,.17),jade,.31+.29*t+.23*ribbon);' + #10 +
'        colour += vec3(.15,.16,.05)*raised(raised(ribbon));' + #10 +
'        luminous = .10*raised(raised(ribbon));' + #10 +
'    } else if (vPart<1.5) {' + #10 +
'        // A central vein and herringbone side veins inside a rolled edge.' + #10 +
'        float vein = t*9.-abs(x)*1.80-.48*x*x;' + #10 +
'        float ribs = .5+.5*cos(tau*vein);' + #10 +
'        float mask = 1.-smoothstep(.20,.64,fwidth(vein));' + #10 +
'        colour = mix(jade*.43,mix(ice,vec3(.69,.94,.13),phase),.08+.42*t);' + #10 +
'        colour += (.076*ribs+.12*raised(raised(ribs)))*mask*jade;' + #10 +
'        colour += (.6*ice+.15*cream)*line(x,.025);' + #10 +
'        colour += edge*(.24*ice+.15*hue);' + #10 +
'        luminous = .08+.24*edge;' + #10 +
'        transmit = .36;' + #10 +
'    } else if (vPart<2.5) {' + #10 +
'        // The printed lines follow each petal from the throat to the lip.' + #10 +
'        float stripe = x*(4.+1.8*t)+.18*sin(6.*t+phase*7.);' + #10 +
'        float ribs = .5+.5*cos(tau*stripe);' + #10 +
'        float mask = 1.-smoothstep(.28,.65,fwidth(stripe));' + #10 +
'        vec3 base = mix(hue,iris,.21+.16*cos(phase*11.));' + #10 +
'        colour = mix(gold,base,smoothstep(.03,.44,t));' + #10 +
'        colour = mix(colour,mix(ice,vec3(1.,.63,.88),s),smoothstep(.61,1.,t)*.78);' + #10 +
'        colour *= .76+(.18*ribs+.18*raised(raised(ribs)))*mask;' + #10 +
'        float hem = max(smoothstep(.9,1.,t),raised(edge));' + #10 +
'        colour += (.34*hem+.15*line(x,.036))*vec3(1.,.87,.82);' + #10 +
'        luminous = .15+.26*hem+.13*glow;' + #10 +
'        transmit = .71;' + #10 +
'    } else if (vPart<4.5) {' + #10 +
'        colour = mix(gold,cream,.5+.28*n.y);' + #10 +
'        if (vPart>3.5) colour = mix(vec3(1.,.92,.58),ice,s);' + #10 +
'        luminous = (vPart>3.5 ? 1.15 : .42)+.21*glow;' + #10 +
'    } else if (vPart<5.5) {' + #10 +
'        float rib = .5+.5*cos(tau*u*5.);' + #10 +
'        colour = mix(iris,hue,min(1.,t*1.1));' + #10 +
'        colour = mix(colour,mix(gold*.98,ice*.85,s),smoothstep(.62,1.,t));' + #10 +
'        colour *= .50+.51*rib;' + #10 +
'        colour += .26*line(t-.88-.034*rib,.017)*vec3(1.,.75,.91);' + #10 +
'        luminous = .17+.31*t+.14*glow;' + #10 +
'        transmit = .74;' + #10 +
'    } else if (vPart<6.5) {' + #10 +
'        vec2 p = vec2(cos(u*tau),sin(u*tau))*t;' + #10 +
'        vec2 a = p*4.9;' + #10 +
'        vec2 cell = floor(a);' + #10 +
'        float rnd = fract(dot(cell,vec2(.718,.311))+s*3.);' + #10 +
'        vec2 q = fract(a)-.5+.16*sin(cell.yx*31.+s*11.);' + #10 +
'        float dist = length(q);' + #10 +
'        float aa = max(.017,min(.5,fwidth(dist)*.60));' + #10 +
'        float spot = .048+.174*rnd;' + #10 +
'        float dots = (1.-smoothstep(spot-aa,spot+aa,dist))*(1.-smoothstep(.16,.42,aa));' + #10 +
'        float collar = line(t-.89,.018)+.37*line(t-.78,.008);' + #10 +
'        colour = mix(hue,iris*.60,t*.63)+.14*glow;' + #10 +
'        colour = mix(colour,mix(gold,ice,s),min(1.,max(dots,collar)));' + #10 +
'        luminous = .12+.43*dots+.37*collar;' + #10 +
'        transmit = .38;' + #10 +
'    } else if (vPart<7.5) {' + #10 +
'        float rib = .5+.5*sin((u*38.+t*.71)*tau)*(1.-smoothstep(.005,.017,fwidth(u)));' + #10 +
'        colour = mix(hue,mix(gold,ice,s),.08+.68*rib)*(.44+.42*rib);' + #10 +
'        luminous = .26+.32*rib;' + #10 +
'        transmit = .65;' + #10 +
'    } else if (vPart<8.5) {' + #10 +
'        colour = mix(cream,ice,s);' + #10 +
'        luminous = .61;' + #10 +
'    } else if (vPart<10.5) {' + #10 +
'        // Dark scalloped outline, iridescent scales and a paired eyespot.' + #10 +
'        float edgeInk = max(smoothstep(.72,1.,abs(x)),smoothstep(.84,.97,t));' + #10 +
'        float angle = 3.*u+.45*t*t;' + #10 +
'        float ribs = .5+.5*cos(tau*angle);' + #10 +
'        float spot = length((vUV-vec2(.58,.68))*vec2(1.,1.43));' + #10 +
'        vec3 sun = mix(vec3(.91,.21,.045),vec3(.06,.68,.67),.5+.49*sin(s*21.));' + #10 +
'        vec3 base = mix(vec3(.18,.036,.34),vec3(.10,.29,.88),.28+.72*facing);' + #10 +
'        colour = mix(base,sun,smoothstep(.18,.72,t))*(.55+.47*ribs);' + #10 +
'        colour = mix(colour,vec3(.11,.046,.2),max(edgeInk,1.-smoothstep(.145,.184,spot)));' + #10 +
'        colour += vec3(.52,.98,1.)*(line(spot-.15,.019)+.74*(1.-smoothstep(.04,.081,spot)));' + #10 +
'        colour += .67*cream*line(t-.88,.021);' + #10 +
'        luminous = .45+.24*rim;' + #10 +
'        transmit = .48;' + #10 +
'    } else {' + #10 +
'        colour = mix(vec3(.045,.018,.12),gold,.36*rim);' + #10 +
'        luminous = .35;' + #10 +
'    }' + #10 +
'    // Two-sided backlighting simulates thin translucent petals. Solid depth' + #10 +
'    // keeps overlapping crowns, riders and the sky correctly occluded.' + #10 +
'    float day = 1.-uMotion.w;' + #10 +
'    float diffuse = .17+.25*day+max(0.,light)*(.21+.41*day);' + #10 +
'    diffuse += transmit*(.10+.56*day)*max(0.,-light);' + #10 +
'    luminous *= .59+.15*uMotion.z+.18*glow+.28*uMotion.w+.43*vResponse;' + #10 +
'    luminous *= 1.-.33*haze;' + #10 +
'    vec3 lit = colour*(diffuse+luminous);' + #10 +
'    lit += rim*(.065+.39*transmit)*mix(ice,cream,s);' + #10 +
'    lit += uSnow*(.053+.26*max(0.,n.y))*vec3(.54,.77,.94);' + #10 +
'    float peak = max(lit.r,max(lit.g,lit.b));' + #10 +
'    lit *= (1.-.21*haze) / max(1.,.52+.71*peak);' + #10 +
'    // The first world-lighting pass reads inverse emission in opaque' + #10 +
'    // alpha. Leave the packed road-roughness codes 239..252 untouched.' + #10 +
'    float emission = clamp(.13+.57*luminous+.13*transmit+.13*vResponse,.13,.86);' + #10 +
'    fragColor = vec4(lit,1.-emission);' + #10 +
'}' + #10
