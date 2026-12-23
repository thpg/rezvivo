'// The last is measured in millimetres. Match the upper and split sole' + #10 +
'// to the same accent as the jacket, including on mirrored footwear.' + #10 +
'vec3 raSneaker(vec4 last){' + #10 +
'    vec3 hue=raOutfit.rgb;' + #10 +
'    float height=last.y-.15*max(0.,last.z-112.);' + #10 +
'    float aa=clamp(.65*length(fwidth(last.xyz)),.42,17.);' + #10 +
'    float slash=last.z-64.+.68*(height-50.);' + #10 +
'    float panel=1.-smoothstep(18.-aa,18.+aa,abs(slash));' + #10 +
'    float laces=1.-smoothstep(6.-aa,6.+aa,abs(slash-64.));' + #10 +
'    vec3 paint=mix(raNavy,raCream,smoothstep(0.,13.,last.z));' + #10 +
'    paint=mix(paint,hue,max(panel,laces));' + #10 +
'    paint=mix(paint,raNavy,smoothstep(148.,162.,last.z));' + #10 +
'    if(last.w>.5 && last.w<1.5)paint=raCream;' + #10 +
'    if(last.w>=1.5 && last.w<4.5)paint=mix(raNavy,raCream,smoothstep(32.-aa,32.+aa,height));' + #10 +
'    if(last.w>=4.5)paint=mix(paint,hue,.57);' + #10 +
'    return paint;' + #10 +
'}' + #10 +
''
