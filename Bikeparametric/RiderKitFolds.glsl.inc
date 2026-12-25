    '// A crest has a shallower tail on the stretched side. Filter the two' + #10 +
    '// sides together, including when a turned sleeve becomes edge-on.' + #10 +
    'float rfPleat(float d,float w){' + #10 +
    '  float px=fwidth(d);' + #10 +
    '  float ww=sqrt(w*w+.57*px*px);' + #10 +
    '  float x=d/ww;' + #10 +
    '  return (rfBell(x)-.77*rfBell((x+1.26)*.88))*w/ww;' + #10 +
    '}' + #10 +
    'void rfKitRelief(vec3 p,float compression,inout float height,inout float compressed){' + #10 +
    '  float x=abs(p.x),side=p.x<0.?-1.:1.;' + #10 +
    '  float footprint=max(length(dFdx(p)),length(dFdy(p)));' + #10 +
    '  float close=1.-smoothstep(.006,.021,footprint);' + #10 +
    '  float fine=1.-smoothstep(.0012,.0052,footprint);' + #10 +
    '  float relief=0.,shadow=0.;' + #10 +
    '  if(rfRegion<.5){' + #10 +
    '    // Compression under the arm and at the side of the chest.' + #10 +
    '    vec3 strain=rfStrain(p);' + #10 +
    '    float rear=1.-smoothstep(-.067,.036,p.z);' + #10 +
    '    float sidePanel=smoothstep(.058,.136,x)*(1.-smoothstep(.168,.218,x));' + #10 +
    '    float pull=clamp(1.22-strain.y+.26*abs(strain.z),0.,1.);' + #10 +
    '    float bias=.0028*side+.032*clamp(strain.z,-.29,.29);' + #10 +
    '    // Measured side-panel extension drives the local bunching. Sample' + #10 +
    '    // above and below the armhole, outside the rear pocket band.' + #10 +
    '    float v=.9*abs(rfPanel(p).x-.5)-.319;' + #10 +
    '    float blendSide=.5+.5*side;' + #10 +
    '    float reach=mix(rfStretch[2].w,rfStretch[2].y,blendSide);' + #10 +
    '    float hem=mix(rfStretch[1].w,rfStretch[1].y,blendSide);' + #10 +
    '    float skew=clamp(side*mix(rfStretch[8].w,rfStretch[8].y,blendSide),-.19,.19);' + #10 +
    '    float slack=.041*rfDrape.x+.022*rfDrape.y-.016*rfDrape.z;' + #10 +
    '    float tuckTop=smoothstep(-.046,.059,1.04+slack-reach-.24*skew);' + #10 +
    '    float tuckLow=smoothstep(-.065,.104,.98+slack-hem+.12*skew);' + #10 +
    '    float taper=smoothstep(-.038,-.012,v)*(1.-smoothstep(.078,.118,v));' + #10 +
    '    float ht=p.y-1.261+.007*side+.056*skew;' + #10 +
    '    float bend=ht-v*(.38-.12*side-1.39*v-.56*skew);' + #10 +
    '    float w=.00138+.00085*tuckTop;' + #10 +
    '    float fan=rfPleat(bend,w)*rfBell((v-.018)/(.034+.035*tuckTop));' + #10 +
    '    fan+=.54*rfPleat(bend-.009-.265*v,w*.86)*rfBell((v+.002)/.030);' + #10 +
    '    fan+=.63*rfPleat(bend+.012+.135*v,w*.72)*rfBell((v-.005)/.023);' + #10 +
    '    fan*=(.14+.55*tuckTop-.048*side);' + #10 +
    '    float ripple=p.y-1.215-.009*side-v*(.325+.083*side-1.79*v)-.031*skew;' + #10 +
    '    float edge=rfPleat(ripple,.0026)*rfBell((v-.025)/.056);' + #10 +
    '    edge+=.73*rfPleat(ripple+.015-.16*v,.00151)*rfBell((v-.012)/.035);' + #10 +
    '    fan=taper*(fan+edge*(.102+.53*tuckLow+.060*side));' + #10 +
    '    float belowArm=p.y-1.336+.28*(p.z+.068)+.37*(x-.152)+bias;' + #10 +
    '    float front=rfPleat(belowArm,.0072)+.71*rfPleat(belowArm+.021-.30*(x-.15)-.13*p.z,.0058);' + #10 +
    '    front+=.46*rfPleat(belowArm-.027+.67*(x-.14)+.14*p.z,.0064);' + #10 +
    '    fan=fan*rear+front*sidePanel*(1.-rear)*.55*(.61+.64*pull);' + #10 +
    '    float armhole=p.y-1.405+.55*(x-.164)+.095*p.z;' + #10 +
    '    float crown=smoothstep(.084,.153,x)*smoothstep(1.297,1.377,p.y);' + #10 +
    '    float dart=rfPleat(armhole+.019-.16*p.z,.008)*crown;' + #10 +
    '    float collar=p.y-1.474+1.14*(x-.066)-.34*p.z;' + #10 +
    '    float neck=rfPleat(collar,.0053)*smoothstep(1.355,1.422,p.y)*(1.-smoothstep(.087,.132,x));' + #10 +
    '    float ribs=rfBell((p.y-1.119)/.076)*sidePanel;' + #10 +
    '    float waist=p.y-1.109+.51*(x-.122)+.061*p.z+.65*bias;' + #10 +
    '    float tuck=ribs*(rfPleat(waist,.0076)+.63*rfPleat(waist-.027+.32*p.z,.0092));' + #10 +
    '    float binding=rfRidge(armhole-.004,.0019)*crown;' + #10 +
    '    relief=.00313*fan+.00154*dart+.00091*neck+.00128*tuck+.00055*binding;' + #10 +
    '    shadow=.751*fan+.121*dart+.121*neck+.142*tuck-.114*binding;' + #10 +
    '    // A tucked join has a narrow valley between the two bound edges.' + #10 +
    '    float vent=smoothstep(.72,.86,rfProfile.z);' + #10 +
    '    float line=smoothstep(.58,.84,rfSeam);' + #10 +
    '    rfTailor+=close*(.304*rfSeam-.679*line+.061*vent);' + #10 +
    '    // A stitched row and a turn-under on the elastic of the rear pockets.' + #10 +
    '    float back=rear*(1.-smoothstep(-.127,-.043,p.z));' + #10 +
    '    float top=p.y-1.181+.014*x;' + #10 +
    '    float tape=back*(rfRidge(top,.0023)+.53*rfRidge(top+.008,.0011));' + #10 +
    '    float end=back*rfBell((p.y-1.151)/.041);' + #10 +
    '    float pinch=rfPleat(x-.057+.31*(p.y-1.15),.0056)*end;' + #10 +
    '    float sag=p.y-1.137-(.04+.36*side)*(x-.116)-.0018*side;' + #10 +
    '    pinch+=back*rfBell((x-.106)/.047)*(.93*rfPleat(sag,.0061)+.67*rfPleat(sag+.026+.19*(x-.121),.0085));' + #10 +
    '    relief+=.00102*tape+.0021*pinch;' + #10 +
    '    shadow+=.224*pinch-.143*tape;' + #10 +
    '  }else if(rfRegion<1.5){' + #10 +
    '    rfTailor+=close*(.090*rfSeam-.422*smoothstep(.55,.84,rfSeam));' + #10 +
    '    // The sleeve grain runs down the upper arm. It is steepest at the' + #10 +
    '    // fold of the armpit and nearly straight above the elastic grip.' + #10 +
    '    vec3 q=vec3(x,p.y,p.z)-vec3(.165001,1.434600,-.084599);' + #10 +
    '    float s=dot(q,vec3(.989,-.137,-.061));' + #10 +
    '    float u=q.y+.137*s,v=q.z+.061*s;' + #10 +
    '    float bias=.0021*side;' + #10 +
    '    float under=1.-smoothstep(-.047,.061,u);' + #10 +
    '    float opening=smoothstep(.005,.049,s)*(1.-smoothstep(.135,.21,s));' + #10 +
    '    float t=s-.087+.44*u+.12*v+bias;' + #10 +
    '    float folds=rfPleat(t,.0066)+.63*rfPleat(t+.021-.26*u-.44*v,.0081);' + #10 +
    '    folds+=.77*rfPleat(t-.034+.66*v+.15*u,.0057);' + #10 +
    '    folds*=opening*(.33+.67*under);' + #10 +
    '    float seam=rfPleat(s-.047+.79*u-.35*v,.0059)*smoothstep(.017,.068,s);' + #10 +
    '    float sleeve=rfRidge(s-.177-.042*v,.0016)+.55*rfRidge(s-.181-.042*v,.0012);' + #10 +
    '    float cuff=rfPleat(s-.166-.125*v+.099*u+bias,.0069);' + #10 +
    '    relief=.00154*folds+.0011*seam+.00044*sleeve+.00083*cuff;' + #10 +
    '    // Multiply the derivative by triangle compression after the height' + #10 +
    '    // gradient has been taken, not the height that is differentiated.' + #10 +
    '    compressed+=.0022*folds*close;' + #10 +
    '    shadow=.194*folds+.144*seam-.182*sleeve+.094*cuff;' + #10 +
    '    shadow+=.046*smoothstep(.174,.188,s);' + #10 +
    '  }else{' + #10 +
    '    // Match the broad side seam over the hip. These short folds die' + #10 +
    '    // out before they could paint a stripe across a raised front thigh.' + #10 +
    '    float panel=smoothstep(.096,.168,x)*rfBell((p.y-.886)/.082);' + #10 +
    '    float arch=p.y-.883-.39*p.z-.48*(x-.15)+.003*side;' + #10 +
    '    float folds=panel*(rfPleat(arch,.0055)+.57*rfPleat(arch-.021+.21*p.z,.0059));' + #10 +
    '    relief=.00048*folds;' + #10 +
    '    compressed+=.00091*folds*close;' + #10 +
    '    shadow=.095*folds;' + #10 +
    '  }' + #10 +
    '  // The fabric grain remains in panel coordinates. Grouped courses' + #10 +
    '  // fade into the weave before they can crawl across the screen.' + #10 +
    '  vec2 cord=rfUV/vec2(.00247,.00214);' + #10 +
    '  float row=rfFold(6.283185*(cord.y-.085*cord.x));' + #10 +
    '  float yarn=rfFold(6.283185*(cord.x+.19*cord.y));' + #10 +
    '  float weave=.67*yarn+.54*row+.62*row*yarn;' + #10 +
    '  height+=close*relief+.000093*fine*weave;' + #10 +
    '  rfTailor+=close*clamp(shadow-.227*abs(shadow),-.75,.32)+.196*fine*weave;' + #10 +
    '}'
