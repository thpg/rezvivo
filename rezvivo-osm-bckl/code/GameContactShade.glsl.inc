'// Opposite samples of a plane have equal and opposite reciprocal-depth' + #10 +
'// slopes, even on a steep hill. Only concave changes of slope remove sky' + #10 +
'// light. Reject the pair together across a silhouette or a missing sample.' + #10 +
'float fx_recess(ivec2 p,ivec2 stepPx,float depth,float depthScale,float invStep,float rangeRatio,float softDepth){' + #10 +
'    vec2 h=vec2(screen_get_depth_fast(p-stepPx),screen_get_depth_fast(p+stepPx));' + #10 +
'    vec2 w=(h-depth)*depthScale;' + #10 +
'    float farHit=max(abs(w.x),abs(w.y));' + #10 +
'    float keep=1.-smoothstep(.26,1.,farHit*rangeRatio);' + #10 +
'    // At portrait scale a small change of slope across a triangle edge' + #10 +
'    // looks just like contact. Check the concavity in metres as well.' + #10 +
'    // Opposite slopes cancel before the soft surface threshold.' + #10 +
'    if(softDepth>0.)keep*=smoothstep(.0012,.0045,(w.x+w.y)*softDepth);' + #10 +
'    vec2 t=w*invStep;' + #10 +
'    vec2 s=t*inversesqrt(1.+t*t);' + #10 +
'    return keep*max(0.,s.x+s.y-.075);' + #10 +
'}' + #10 +
'float fx_contact_shade(ivec2 p,float depth,float z,bool actor){' + #10 +
'    float px=2.*abs(fx_inverse_projection[1][1])/float(screen_height);' + #10 +
'    float scale=fx_inverse_projection[2].w*(2./.9)*z;' + #10 +
'    float falloff=1.-smoothstep(27.,78.,z);' + #10 +
'    // Keep a fixed footprint in screen pixels and an independent physical' + #10 +
'    // separation cutoff, so a pole cannot cast an outline into the distance.' + #10 +
'    int k=int(clamp(floor(float(screen_height)/345.+.5),2.,6.));' + #10 +
'    int j=2*k;' + #10 +
'    vec2 margin=min(vec2(p),vec2(screen_width-1,screen_height-1)-vec2(p));' + #10 +
'    if(min(margin.x,margin.y)<=float(j))return 0.;' + #10 +
'    float stepInv=1./(max(px,.00001)*float(k));' + #10 +
'    float rangeRatio=z/clamp(.042+.024*z,.057,.56);' + #10 +
'    float softDepth=actor ? z : 0.;' + #10 +
'    float n=fx_recess(p,ivec2(k,0),depth,scale,stepInv,rangeRatio,softDepth);' + #10 +
'    n+=fx_recess(p,ivec2(0,k),depth,scale,stepInv,rangeRatio,softDepth);' + #10 +
'#ifdef GL_ES' + #10 +
'    return min(.185,n*.116)*falloff;' + #10 +
'#else' + #10 +
'    float d=fx_recess(p,ivec2(j,j),depth,scale,.353553*stepInv,rangeRatio*.55,softDepth);' + #10 +
'    d+=fx_recess(p,ivec2(j,-j),depth,scale,.353553*stepInv,rangeRatio*.55,softDepth);' + #10 +
'    return min(.215,.083*n+.064*d)*falloff;' + #10 +
'#endif' + #10 +
'}' + #10
