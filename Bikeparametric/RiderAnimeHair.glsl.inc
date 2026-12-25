'// Bind the stroke to the hair bundle. Animated guide positions move it' + #10 +
'// with the head, independently of screen resolution and camera rotation.' + #10 +
'uniform float rsAnimeFace;' + #10 +
'uniform vec4 raLook;' + #10 +
'float rhHairTie=0.;' + #10 +
'float rhPart(){' + #10 +
'    return fract(.397*rhStyle+dot(rhColor,vec3(19.2,3.8,11.63))+.127);' + #10 +
'}' + #10 +
'float rhLocks(float a,float lag){' + #10 +
'    float id=rhPart();' + #10 +
'    float n=27.+floor(id*16.);' + #10 +
'    float angle=a*n*.159155+lag*.62+id*13.;' + #10 +
'    return angle+.34*sin(9.*a+lag+id*3.)+.39*sin(4.*a+id*4.);' + #10 +
'}' + #10 +
'float rhFringe(float az,float tied,float front,float y) {' + #10 +
'    float id=rhPart();' + #10 +
'    float turn=2.*(id-.5);' + #10 +
'    float q=rhLocks(az+turn*.28,(y-.042)*turn*29.);' + #10 +
'    float edge=fract(q+.27);' + #10 +
'    float center=.38+.21*turn;' + #10 +
'    float point=min(edge/center,(1.-edge)/(1.-center));' + #10 +
'    float reach=.008+.021*rhHash(vec3(floor(q+.27),9.,2.));' + #10 +
'    float fringe=-reach*point+.004*sin(3.*az+id*7.)-.001;' + #10 +
'    float clear=1.-smoothstep(.055,.105,fwidth(az));' + #10 +
'    return mix(-.004,fringe,clear)*smoothstep(.27,.88,front)*(1.-.84*tied);' + #10 +
'}' + #10 +
'float raStrand(float d,float radius,float pixel){' + #10 +
'    return (1.-smoothstep(radius-pixel,radius+pixel,abs(d)))*min(1.,radius/pixel);' + #10 +
'}' + #10 +
'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
'    if(rsAnimeFace<.5||rhHairTie>.5)return;' + #10 +
'    vec3 local=rhSurface-vec3(0.,.065,-.003);' + #10 +
'    float az=atan(local.x,local.z+.00005);' + #10 +
'    float radial=length(local.xz);' + #10 +
'    float y=local.y-.21*abs(local.x);' + #10 +
'    float a=az+rhCurl()*.054*sin(az*12.+y*79.);' + #10 +
'    float q=rhLocks(a,y*18.);' + #10 +
'    float width=fwidth(q);' + #10 +
'    float streak=1.-smoothstep(.09,.49,width);' + #10 +
'    float strand=fract(q);' + #10 +
'    float id=floor(q);' + #10 +
'    float seed=rhHash(vec3(id,12.,1.));' + #10 +
'    float change=step(.44,seed)*.52+step(.61,strand)*.48;' + #10 +
'    float detail=streak*smoothstep(.007,.062,radial);' + #10 +
'    float part=(1.-smoothstep(.0,.087+width,min(strand,1.-strand)))*detail;' + #10 +
'    float x=local.x;' + #10 +
'    float tilt=rhPart()-.5;' + #10 +
'    float offset=x+.082*tilt;' + #10 +
'    float angle=local.y-2.85*offset*offset+local.z*(.067+.23*tilt)+tilt*.023;' + #10 +
'    float position=angle-.066-detail*(seed*.011+.004*(strand-.5));' + #10 +
'    float aa=clamp(fwidth(position),.0008,.012);' + #10 +
'    float brush=1.-smoothstep(.0057-aa,.0057+aa,abs(position)+.0045*change);' + #10 +
'    brush*=detail*(.45+.55*seed);' + #10 +
'    float peak=smoothstep(.036,.073,angle);' + #10 +
'    float sheen=smoothstep(.36,.44,strand)*(1.-smoothstep(.47,.52,strand));' + #10 +
'    float accent=brush*(.66+.23*change)+.32*sheen*peak*detail;' + #10 +
'    float fibre=1.+detail*(change*.28-.16)-.39*part;' + #10 +
'    float light=dot(max(c.rgb,vec3(0.)),vec3(.27,.64,.09));' + #10 +
'    float energy=light/max(dot(rhColor,vec3(.27,.64,.09)),.016);' + #10 +
'    float plane=.24+.34*smoothstep(.052,.37,energy)+.20*peak;' + #10 +
'    vec3 indigo=vec3(.005,.007,.015);' + #10 +
'    vec3 base=indigo+rhColor*plane+peak*vec3(.008,.010,.020);' + #10 +
'    vec3 stroke=mix(vec3(.032,.068,.106),vec3(.086,.045,.080),rhPart())+rhColor*.29;' + #10 +
'    vec3 accentHue=raLook.rgb;' + #10 +
'    if(raLook.w>.5){' + #10 +
'        float deep=1.-smoothstep(.043,.39,dot(rhColor,vec3(.27,.64,.09)));' + #10 +
'        vec3 dye=accentHue*(.023+.050*peak)*deep;' + #10 +
'        base+=dye;' + #10 +
'        stroke+=accentHue*(.13+.125*deep);' + #10 +
'        // The clipped scalp lies behind layered locks. A second' + #10 +
'        // highlight there looks like a bright patch on the forehead.' + #10 +
'        if(rhParam.x>=-1.5 && rhParam.x<0.)accent*=.08;' + #10 +
'        if(rhParam.x< -1.5){' + #10 +
'            // A brush stroke follows the curved cross section and tapers' + #10 +
'            // independently on each lock. The line disappears at distance.' + #10 +
'            float u=rhUV.x,t=rhUV.y;' + #10 +
'            float seedLock=rhParam.w;' + #10 +
'            float inner=abs(u-.48+.15*(seedLock-.5));' + #10 +
'            float px=clamp(fwidth(u),.005,.9);' + #10 +
'            // Break a single broad reflection with the occlusion of' + #10 +
'            // adjacent locks. Thin strokes taper towards the free tips.' + #10 +
'            float band=rhSurface.y-.143-.012*(seedLock-.5)-.062*offset+.011*inner*inner;' + #10 +
'            float strokeAA=clamp(fwidth(band)*.58,.00033,.007);' + #10 +
'            float tooth=abs(fract(u*3.1+seedLock)-.5);' + #10 +
'            float height=.0028+.0016*seedLock-.0022*tooth;' + #10 +
'            float tap=1.-smoothstep(height-strokeAA,height+strokeAA,abs(band));' + #10 +
'            float filament=raStrand(u-.29-.052*seedLock+.085*t,.024,px);' + #10 +
'            float seam=1.-smoothstep(.028,.071+px,min(u,1.-u));' + #10 +
'            float fade=1.-smoothstep(.080,.46,px);' + #10 +
'            float bright=smoothstep(.11,.23+px,u)*(1.-smoothstep(.62,.85+px,u));' + #10 +
'            float shadow=smoothstep(.1,.3,t)*(1.-smoothstep(.35,.76,t));' + #10 +
'            float taper=smoothstep(.19,.57,t)*(1.-smoothstep(.52,.92,t));' + #10 +
'            float arc=raStrand(u-.68+.14*t-.16*(seedLock-.5),.016,px);' + #10 +
'            float edgeLight=1.-smoothstep(.045,.15+px,abs(u-.825));' + #10 +
'            fibre=.64+.18*seedLock+.29*bright+.15*shadow-.61*seam*fade;' + #10 +
'            fibre=mix(fibre,.90,1.-fade);' + #10 +
'            float interrupted=smoothstep(.03,.16+px,inner)*smoothstep(.015,.104+px,min(u,1.-u));' + #10 +
'            float facet=mix(.97,.08,step(.59,seedLock)*step(.50,u));' + #10 +
'            float visible=smoothstep(.04,.34,seedLock)*(1.-smoothstep(.68,.94,seedLock));' + #10 +
'            float scatter=.8+.2*sin(145.*rhSurface.x+10.*rhSurface.z);' + #10 +
'            facet*=mix(.12,1.,visible)*scatter*(.33+.67*smoothstep(-.03,.095,rhSurface.z));' + #10 +
'            accent=tap*(.62+.31*seedLock)*facet*(1.-.58*interrupted)*fade;' + #10 +
'            accent+=((filament*.23+arc*.16)*taper+edgeLight*.16*shadow)*fade;' + #10 +
'            base+=accentHue*(.008+.015*t*seedLock)+vec3(.001,.002,.008)*shadow;' + #10 +
'            base+=vec3(.006,.009,.017)*shadow;' + #10 +
'            stroke=mix(stroke,vec3(.414,.429,.335)+accentHue*.28,.69);' + #10 +
'        }' + #10 +
'    }' + #10 +
'    vec3 paint=base*fibre+accent*stroke;' + #10 +
'    // A thin key on the upward, grazing face of the actual strand.' + #10 +
'    float graze=abs(dot(normalize(n),normalize(v.xyz)));' + #10 +
'    float rim=(1.-smoothstep(.16,.51,graze))*smoothstep(.026,.119,rhSurface.y);' + #10 +
'    float lit=smoothstep(.12,.77,energy);' + #10 +
'    float lightPlane=smoothstep(.04,.23,dot(n,vec3(-.72,.69,.07)));' + #10 +
'    paint+=rim*lit*(.18+.82*lightPlane)*(.236*raLook.rgb+vec3(.472,.396,.289))*raLook.w;' + #10 +
'    c.rgb=mix(c.rgb,paint,.935);' + #10 +
'}' + #10 +
''
