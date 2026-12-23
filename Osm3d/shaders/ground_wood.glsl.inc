'// Cross-laid boards on wooden OSM footways. m.x is station, m.y is across.' + #10 +
'void gcTimber(vec2 m,vec2 dx,vec2 dy,float seed,inout vec3 colour,inout vec3 normal){' + #10 +
'    float px=max(.00025,max(abs(dx.x),abs(dy.x)));' + #10 +
'    float fade=1.-smoothstep(.029,.119,px);' + #10 +
'    float row=floor(m.x/.156);' + #10 +
'    vec2 h=gc_hash23(vec2(row,seed));' + #10 +
'    float face=fract(m.x/.156);' + #10 +
'    float side=(face-.5)*.156;' + #10 +
'    float edge=.078-abs(side);' + #10 +
'    float gap=(1.-smoothstep(.0012-.53*px,.0034+.53*px,edge))*fade;' + #10 +
'    float arc=sin(m.y*6.7+h.y*36.)*.007+sin(m.y*2.7+h.x*29.)*.014;' + #10 +
'    // One possible knot on a board. Warp the grain around its centre.' + #10 +
'    float footprint=max(px,max(abs(dx.y),abs(dy.y)));' + #10 +
'    float close=1.-smoothstep(.004,.033,footprint);' + #10 +
'    float knot=0.,drift=0.;' + #10 +
'    if(close>.0){' + #10 +
'        vec2 key=gc_hash23(vec2(seed+19.,row-7.));' + #10 +
'        vec2 q=vec2(side-(key.x-.5)*.094,m.y-(key.y-.5)*2.65);' + #10 +
'        q*=vec2(59.,32.)*(.92+.40*h.x);' + #10 +
'        float d=dot(q,q);' + #10 +
'        float core=1.-smoothstep(.12,1.12,d);' + #10 +
'        float ring=1.-smoothstep(.0,.56,abs(d-1.42));' + #10 +
'        knot=(core*.41+ring*.145)*close;' + #10 +
'        arc+=.034*q.x*close/(1.+d);' + #10 +
'        drift=sin(m.y*11.+h.x*31.+4.*q.x)*.019*close;' + #10 +
'    }' + #10 +
'    float grain=(side+arc)*412.+h.y*41.;' + #10 +
'    float fibre=sin(grain+1.6*sin(.36*grain))+sin(grain*2.168)*.42;' + #10 +
'    fibre*=1.-smoothstep(.0017,.010,px);' + #10 +
'    float tint=(h.x-.5)*fade;' + #10 +
'    float latewood=sin((side+arc)*138.+h.x*23.+sin(.12*grain))*.041;' + #10 +
'    latewood*=1.-smoothstep(.005,.029,px);' + #10 +
'    vec3 base=vec3(.377,.295,.212)+vec3(.132,.12,.099)*tint;' + #10 +
'    base=mix(base,vec3(.365,.327,.278),.24+.38*(h.y-.5)*fade);' + #10 +
'    // Faded strands along the grain and grey weathering from the base map.' + #10 +
'    colour=base*(1.-gap*.55+.078*fibre+latewood+drift-knot)+.17*(colour-vec3(.435));' + #10 +
'    float bevel=sign(side)*.32*fade*(1.-smoothstep(.001,.007+px,edge));' + #10 +
'    normal=normalize(vec3(.012*fibre,-bevel,1.))*.5+.5;' + #10 +
'}' + #10
