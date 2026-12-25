'// Patterns in the unscaled rest rig. No screen coordinates or noise seed' + #10 +
'// from the order of the crowd. Garments retain their colours in a replay.' + #10 +
'uniform float raGarment;' + #10 +
'float rafEdge(float d,float w,float aa){' + #10 +
'    return (1.-smoothstep(w-aa,w+aa,abs(d)))*min(1.,w/aa);' + #10 +
'}' + #10 +
'float rafFill(float d,float aa){return 1.-smoothstep(-aa,aa,d);}' + #10 +
'float rafStar(vec2 p,float r,float aa){' + #10 +
'    vec2 a=abs(p);' + #10 +
'    return rafFill(max(a.x,a.y)+1.85*min(a.x,a.y)-r,aa);' + #10 +
'}' + #10 +
'vec3 rafRibbon(vec3 c,vec2 p,vec3 ink,vec3 hue,float aa){' + #10 +
'    // Side loops, two tails and a round enamel clasp.' + #10 +
'    p.x=abs(p.x);' + #10 +
'    float tails=max(abs(p.x+.32*p.y-.008)-(.010-.06*p.y),max(p.y,-.086-p.y-.46*p.x));' + #10 +
'    float wing=max(abs(p.y-.047*p.x)-.009-.37*p.x,max(-p.x,p.x+.26*p.y-.064));' + #10 +
'    float loop=min(tails,wing);' + #10 +
'    float brooch=length(p);' + #10 +
'    c=mix(c,ink,rafFill(loop-.002,aa));' + #10 +
'    vec3 silk=hue*(.64+.43*smoothstep(-.004,.003,p.y));' + #10 +
'    silk*=1.-.26*rafEdge(p.y+.17*p.x,.002,aa);' + #10 +
'    c=mix(c,silk,rafFill(loop,aa));' + #10 +
'    c=mix(c,raGold,rafFill(brooch-.016,aa));' + #10 +
'    return mix(c,raCream,rafStar(p,.011,aa));' + #10 +
'}' + #10 +
'vec3 rafTop(vec3 p,vec3 hue,vec3 ink,float aa,float hem,float edge){' + #10 +
'    bool sleeve=raGarment>2.5;' + #10 +
'    bool coat=raGarment>4.5;' + #10 +
'    float x=abs(p.x);' + #10 +
'    float y=p.y;' + #10 +
'    float side=smoothstep(.147,.164,x);' + #10 +
'    float front=smoothstep(-.018,.021,p.z);' + #10 +
'    float motif=step(.49,fract(dot(hue,vec3(3.9,5.1,1.3))));' + #10 +
'    vec3 cloth=mix(raCream,hue*.95+.045,motif);' + #10 +
'    vec3 contrast=mix(hue,raCream,motif);' + #10 +
'    vec3 tie=mix(vec3(.86,.057,.086),raGold,step(.49,hue.r));' + #10 +
'    if(coat){cloth=mix(hue,ink,.38);contrast=hue;hem=.979;}' + #10 +
'    float yoke=y-(1.26+.88*x);' + #10 +
'    vec3 paint=mix(cloth,ink,rafFill(.011-yoke,aa*1.3));' + #10 +
'    float bib=rafEdge(yoke-.015,.005,aa)+.7*rafEdge(yoke-.032,.003,aa);' + #10 +
'    paint=mix(paint,contrast,min(1.,bib));' + #10 +
'    // Back panel and shoulder blades.' + #10 +
'    float back=y-1.228-.20*x;' + #10 +
'    vec3 rear=mix(cloth,ink,smoothstep(.0,.012,back));' + #10 +
'    rear=mix(rear,contrast,rafEdge(back-.021,.007,aa));' + #10 +
'    rear=mix(rear,raGold,rafStar(vec2(x,y-1.316),.044,aa));' + #10 +
'    paint=mix(rear,paint,front);' + #10 +
'    float underarm=rafEdge(x-.142+.041*(1.3-y),.010,aa)*(1.-side);' + #10 +
'    paint=mix(paint,contrast,underarm);' + #10 +
'    // Sleeves. Bands are transverse to the rest arm, so they turn with it.' + #10 +
'    if(sleeve){' + #10 +
'        float wrist=raGarment<3.5?.357:.644;' + #10 +
'        float stripe=rafEdge(x-wrist+.032,.014,aa)+.72*rafEdge(x-wrist+.061,.006,aa);' + #10 +
'        vec3 panel=mix(contrast,cloth,smoothstep(.221,.231,x));' + #10 +
'        panel=mix(panel,ink,smoothstep(wrist-.053,wrist-.045,x));' + #10 +
'        panel=mix(panel,raCream,min(1.,stripe));' + #10 +
'        panel=mix(panel,hue,rafEdge(p.z+.020,.011,aa)*step(.244,x));' + #10 +
'        paint=mix(paint,panel,side);' + #10 +
'    }else{' + #10 +
'        paint=mix(paint,ink,side);' + #10 +
'    }' + #10 +
'    float above=y-hem;' + #10 +
'    float band=(1.-side)*rafFill(above-.031,aa);' + #10 +
'    paint=mix(paint,ink,band);' + #10 +
'    paint=mix(paint,contrast,rafEdge(above-.019,.004,aa)*(1.-side));' + #10 +
'    if(!coat){' + #10 +
'        paint=mix(paint,ink,rafFill(edge-.008,aa));' + #10 +
'        paint=mix(paint,contrast,rafEdge(edge-.011,.0027,aa));' + #10 +
'        vec3 knotted=rafRibbon(paint,vec2(p.x,y-1.292),ink,tie,aa);' + #10 +
'        vec2 mark=vec2(p.x-.081,y-1.298);' + #10 +
'        vec3 badge=mix(paint,ink,rafFill(length(mark)-.039,aa));' + #10 +
'        badge=mix(badge,raGold,rafEdge(length(mark)-.033,.0032,aa));' + #10 +
'        badge=mix(badge,raCream,rafStar(mark,.024,aa));' + #10 +
'        float club=step(.2,hue.g-hue.r)+step(.61,hue.g);' + #10 +
'        paint=mix(paint,mix(knotted,badge,min(1.,club)*motif),front);' + #10 +
'    }else{' + #10 +
'        float placket=rafFill(x-.023,aa)*front;' + #10 +
'        paint=mix(paint,ink,placket);' + #10 +
'        float fastener=length(vec2(x,mod(y-.065,.094)-.047));' + #10 +
'        paint=mix(paint,raGold,rafFill(fastener-.009,aa)*front);' + #10 +
'        float scarf=rafFill(1.38-y-.23*x,aa)*(1.-side);' + #10 +
'        paint=mix(paint,contrast,scarf);' + #10 +
'        paint=mix(paint,raCream,rafEdge(y-1.40+.23*x,.005,aa)*(1.-side));' + #10 +
'    }' + #10 +
'    // Tension lines arc from each side seam towards the elastic hem.' + #10 +
'    // Fade before the fold spacing drops below the pixel footprint.' + #10 +
'    float gather=(1.-side)*front*(1.-smoothstep(.0018,.012,aa));' + #10 +
'    float arc=above-.044-.20*x+.009*sin(18.*p.x);' + #10 +
'    float weight=(1.-smoothstep(.073,.135,x))*smoothstep(.028,.061,above);' + #10 +
'    float tuck=(rafEdge(arc,.005,aa)+.66*rafEdge(arc-.031,.003,aa))*weight;' + #10 +
'    float peak=rafEdge(arc+.011,.006,aa)*weight;' + #10 +
'    paint*=1.+gather*(.14*peak-.29*tuck);' + #10 +
'    return paint;' + #10 +
'}' + #10 +
'vec3 rafLower(vec3 p,vec3 hue,vec3 ink,float aa){' + #10 +
'    float y=p.y;' + #10 +
'    float x=abs(p.x);' + #10 +
'    float hem=y-.725;' + #10 +
'    vec3 paint=mix(ink,hue,.17);' + #10 +
'    float front=smoothstep(.0,.06,p.z);' + #10 +
'    if(raGarment>6.5 && raGarment<7.5){' + #10 +
'        float angle=atan(p.x*.78,p.z+.022);' + #10 +
'        // Uneven return folds around the pleats. Their spread increases' + #10 +
'        // towards the hem. All garment bands follow the same fold.' + #10 +
'        float section=angle*3.18310+.076*sin(angle*5.+.36);' + #10 +
'        float corner=fract(section);' + #10 +
'        float kick=1.-smoothstep(.062,.240,hem);' + #10 +
'        hem+=kick*(.009*abs(corner-.5)+.0035*sin(7.*angle));' + #10 +
'        float sectors=abs(fract(section+.5)-.5);' + #10 +
'        float folds=1.-smoothstep(.004,.030,aa);' + #10 +
'        float shade=smoothstep(.14,.28,sectors)*(.68+.32*kick);' + #10 +
'        float edgeInk=rafEdge(sectors-.451,.033,aa*13.);' + #10 +
'        float rim=rafEdge(sectors-.339,.058,aa*16.);' + #10 +
'        float weave=rafEdge(hem-.068,.0025,aa);' + #10 +
'        paint=mix(ink,hue,.21);' + #10 +
'        paint*=1.+(.23-.55*shade)*folds;' + #10 +
'        paint=mix(paint,hue,.29*folds*rim+.25*weave);' + #10 +
'        paint=mix(paint,raCream,rafEdge(hem-.031,.009,aa));' + #10 +
'        paint=mix(paint,hue,rafEdge(hem-.051,.004,aa));' + #10 +
'        paint=mix(paint,ink,rafFill(hem-.014,aa));' + #10 +
'        paint*=1.-folds*(.24*shade+.31*edgeInk);' + #10 +
'    }else{' + #10 +
'        float seam=x-.178-.023*(y-.88);' + #10 +
'        paint=mix(paint,hue,rafFill(-seam,aa));' + #10 +
'        paint=mix(paint,raCream,rafEdge(seam+.012,.0042,aa));' + #10 +
'        if(raGarment<6.5){' + #10 +
'            // Soften the transition between the two leg panels. The' + #10 +
'            // undercut stays dark and the trim keeps its full contrast.' + #10 +
'            raCrease=front*(1.-smoothstep(.033,.115,x))*smoothstep(.747,.837,y)' + #10 +
'                     *(1.-smoothstep(.871,.937,y));' + #10 +
'            paint=mix(paint,ink,rafFill(hem-.044,aa));' + #10 +
'            paint=mix(paint,raCream,rafEdge(hem-.022,.006,aa));' + #10 +
'        }' + #10 +
'    }' + #10 +
'    float belt=smoothstep(.966,.975,y);' + #10 +
'    paint=mix(paint,ink,belt);' + #10 +
'    paint=mix(paint,hue,rafEdge(y-.980,.004,aa));' + #10 +
'    paint=mix(paint,raGold,front*rafFill(max(x-.019,abs(y-.990)-.011),aa));' + #10 +
'    return paint;' + #10 +
'}' + #10 +
'vec3 rafWeave(vec4 rest,float hem){' + #10 +
'    vec3 p=rest.xyz;' + #10 +
'    float aa=clamp(.65*max(length(dFdx(p)),length(dFdy(p))),.00048,.044);' + #10 +
'    vec3 hue=raOutfit.rgb;' + #10 +
'    vec3 ink=raNavy*.69+hue*.055;' + #10 +
'    if(raGarment<5.5)return rafTop(p,hue,ink,aa,hem,rest.w);' + #10 +
'    if(raGarment<8.5)return rafLower(p,hue,ink,aa);' + #10 +
'    vec3 hat=mix(ink,hue,.73);' + #10 +
'    hat=mix(hat,raCream,rafEdge(p.y-1.688,.008,aa));' + #10 +
'    return mix(hat,raGold,rafStar(p.xy-vec2(.0,1.72),.022,aa)*smoothstep(.0,.03,p.z));' + #10 +
'}' + #10 +
''
