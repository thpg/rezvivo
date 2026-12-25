    'uniform vec4 rsBeard;' + #10 +
    'void rsBeardShade(inout vec3 color,vec3 p,float my,float facePx,bool painted){' + #10 +
    ' // Keep the skin between individual wisps in shade. The mask is in' + #10 +
    ' // the same undistorted head space as the fibres and follows the lips.' + #10 +
    ' if(rsBeard.w<.5 || p.z<=-.017 || my>=.093)return;' + #10 +
    ' float style=floor(rsBeard.w*.125);' + #10 +
    ' float beard=rsBeard.w-8.*style;' + #10 +
    ' if(style>.5 && abs(p.x)<.039 && my>-.012 && my<.022){' + #10 +
    '   float x=abs(p.x);' + #10 +
    '   float groove=1.-smoothstep(.0,.006,x);' + #10 +
    '   if(painted){' + #10 +
    '     // Two tapered strokes turn with the upper lip. Leave a small' + #10 +
    '     // notch at the philtrum and a finer tip at the outer corner.' + #10 +
    '     float q=min(1.,x/.031);' + #10 +
    '     float up=.0105-.0049*q*q+.0012*sin(q*4.8)-.0007*groove;' + #10 +
    '     float taper=1.-.39*groove-.88*smoothstep(.55,1.,q);' + #10 +
    '     float width=(style<1.5?.0021:.0054)*taper;' + #10 +
    '     float ink=1.-smoothstep(width-.00075,width+.00075,abs(my-up));' + #10 +
    '     ink*=smoothstep(.050,.074,p.z)*(1.-smoothstep(.028,.031,x));' + #10 +
    '     vec3 tone=rsBeard.rgb*vec3(.77,.68,.66)+vec3(.019,.015,.017);' + #10 +
    '     color=mix(color,tone*(.76+.30*smoothstep(-.001,.001,my-up+.001)),ink);' + #10 +
    '   }else{' + #10 +
    '     float outer=smoothstep(.009,.034,x);' + #10 +
    '     float fuzz=.00105*rsBlush+.00078*rsGrain;' + #10 +
    '     float t=my-fuzz+.0037*outer;' + #10 +
    '     float edge=.0050+.0004*groove;' + #10 +
    '     float brush=rsBand(t,edge-.002,edge+.003,.014-.002*groove,.019-.002*groove);' + #10 +
    '     if(style<1.5)brush=rsBand(my-fuzz+.0023*outer,.0082,.011,.013,.0165);' + #10 +
    '     brush*=1.-smoothstep(.024,.032,x);' + #10 +
    '     brush*=smoothstep(.050,.074,p.z);' + #10 +
    '     float fade=1.-smoothstep(.00022,.00080,facePx);' + #10 +
    '     float line=x+my*(.28+outer*.64)+.0014*sin(109.*my+141.*x);' + #10 +
    '     float strand=.68+fade*(.37*sin(6090.*line+.63*sin(3288.*x))+.29*cos(4072.*line+297.*my));' + #10 +
    '     vec3 tone=rsBeard.rgb*vec3(.92,.71,.65)+vec3(.023,.016,.018);' + #10 +
    '     color=mix(color,tone*strand,brush*clamp(.94-.08*groove+.07*rsGrain,.0,.98));' + #10 +
    '   }' + #10 +
    ' }' + #10 +
    ' if(beard>.5){' + #10 +
    '   float arcLen=.071*atan(max(abs(p.x),.00001),p.z-.012);' + #10 +
    '   float rim=-.017+.054*smoothstep(.009,.083,arcLen);' + #10 +
    '   if(painted){' + #10 +
    '     rim-=.004+.005*rsBand(arcLen,.052,.072,.089,.10);' + #10 +
    '     rim+=.0016*rsBand(arcLen,.033,.040,.041,.045);' + #10 +
    '   }' + #10 +
    '   float jaw=-.048+2.2*arcLen*arcLen;' + #10 +
    '   float hairVar=painted?0.:.0029*rsBlush+.0011*rsGrain+.0018*sin(186.*arcLen+.86);' + #10 +
    '   float bed=rsBand(my+hairVar,jaw-.004,jaw+.013,rim-.011,rim+.015);' + #10 +
    '   bed*=smoothstep(.002,.016,p.z-.18*clamp(my,.0,.026));' + #10 +
    '   bed*=smoothstep(.027,.047,p.z+abs(p.x)*.69);' + #10 +
    '   float templeZ=p.z-.015+.215*my+.31*hairVar;' + #10 +
    '   float strip=rsBand(templeZ,-.003,.002,.009,.019)*rsBand(my,.009,.035,.067,.088);' + #10 +
    '   bed=max(bed,strip*rsBand(abs(p.x),.053,.062,.070,.075));' + #10 +
    '   if(beard>3.5)bed*=1.-smoothstep(.023,.037,arcLen);' + #10 +
    '   float belowLip=rsBand(my,-.032,-.023,-.014,-.009)*(1.-smoothstep(.002,.014,abs(p.x)));' + #10 +
    '   bed=max(bed,belowLip*(painted?.25:.76)*smoothstep(.058,.078,p.z));' + #10 +
    '   if(painted){' + #10 +
    '     vec3 tone=rsBeard.rgb*vec3(.69,.66,.65)+vec3(.017,.015,.017);' + #10 +
    '     float width=beard<1.5?.19:(beard<2.5?.95:.992);' + #10 +
    '     float stroke=smoothstep(.24,.73,bed)*width;' + #10 +
    '     tone*=.80+.19*smoothstep(-.022,-.019,my-.24*arcLen)+.06*rsBand(my-rim,-.010,-.006,-.003,.0);' + #10 +
    '     color=mix(color,tone,stroke);' + #10 +
    '     return;' + #10 +
    '   }' + #10 +
    '   float sampleFade=1.-smoothstep(.00024,.00086,facePx);' + #10 +
    '   float fibres=0.;' + #10 +
    '   if(sampleFade>.0 && bed>.002){' + #10 +
    '     vec2 grid=vec2(arcLen+.31*my,my-.058*abs(p.x))*vec2(604.,441.);' + #10 +
    '     vec4 rand=rsCell4(dot(floor(grid),vec2(1.,139.)));' + #10 +
    '     vec2 pt=(fract(grid)-(.24+.52*rand.xy))*vec2(1.42,.71);' + #10 +
    '     float blur=.08+facePx*334.;' + #10 +
    '     fibres=sampleFade*(1.-smoothstep(.16-blur,.16+blur,length(pt)))*min(1.,.18/blur);' + #10 +
    '   }' + #10 +
    '   float level=beard<1.5?.27:(beard<2.5?.68:.84);' + #10 +
    '   float coverage=clamp(level+.48*fibres+.064*rsGrain+.05*rsBlush,0.,.96);' + #10 +
    '   float nap=arcLen-.175*my+.0012*sin(138.*my+73.*arcLen);' + #10 +
    '   float thread=sampleFade*(.47*sin(5307.*nap+.53*sin(1584.*my))+.29*cos(3627.*nap+329.*my));' + #10 +
    '   vec3 rootCol=rsBeard.rgb*vec3(.63,.48,.42)+vec3(.020,.015,.013);' + #10 +
    '   float lower=.47+.79*smoothstep(-.040,.018,my);' + #10 +
    '   color=mix(color,rootCol*max(.18,lower+thread),bed*coverage);' + #10 +
    ' }' + #10 +
    '}'
