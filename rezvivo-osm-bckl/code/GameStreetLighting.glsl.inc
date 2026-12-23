'uniform mat4 fx_foot0,fx_foot1,fx_foot2;' + #10 +
'uniform mat4 fx_grid_view;' + #10 +
'#ifdef GL_ES' + #10 +
'uniform highp sampler2D fx_lamp_grid;' + #10 +
'#else' + #10 +
'uniform sampler2D fx_lamp_grid;' + #10 +
'#endif' + #10 +
'// Broad lobe on asphalt, narrower on the clear film of a puddle.' + #10 +
'// Evaluate once per actual light, sharing shadows with the diffuse term.' + #10 +
'// A view at grazing incidence stretches the patch towards the rider.' + #10 +
'float fx_road_glint(vec3 dir,vec3 ray,vec3 n,vec3 up,float pavement){' + #10 +
'    if(pavement<=0.)return 0.;' + #10 +
'    vec3 h=dir-ray;' + #10 +
'    float h2=dot(h,h);' + #10 +
'    if(h2<.001)return 0.;' + #10 +
'    float nh=max(0.,dot(n,h))*inversesqrt(h2);' + #10 +
'    float nv=clamp(dot(n,-ray),0.,1.);' + #10 +
'    float wet=smoothstep(.57,.98,pavement);' + #10 +
'    float a=mix(.215,.073,wet);' + #10 +
'    float lobe=(a*a)/(a*a+max(0.,1.-nh*nh));' + #10 +
'    float face=smoothstep(.0,.21,dot(dir,n))*smoothstep(.54,.94,dot(n,up));' + #10 +
'    float grazing=.44+.56*(1.-nv)*(1.-nv);' + #10 +
'    return face*grazing*lobe*lobe*(.25+1.18*pavement+1.42*wet);' + #10 +
'}' + #10 +
'// One world-space lookup. The cell stores a light, not a sampled colour.' + #10 +
'// Reconstruct the cone continuously at the real surface height, including' + #10 +
'// bends, slopes and side streets. No extra scene nodes or lighting passes.' + #10 +
'vec3 fx_street_spill(vec3 eye,vec3 ray,vec3 n,vec3 up,float pavement){' + #10 +
'    float d2=dot(eye,eye);' + #10 +
'    if(fx_grid_view[3].w<=0.||d2<=42.*42.||d2>=476.*476.)return vec3(0.);' + #10 +
'    mat3 view=mat3(fx_grid_view);' + #10 +
'    vec3 local=eye*view+fx_grid_view[3].xyz;' + #10 +
'    ivec2 size=textureSize(fx_lamp_grid,0);' + #10 +
'    ivec2 at=ivec2(floor(local.xz*fx_grid_view[3].w))+size/2;' + #10 +
'    if(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,size)))return vec3(0.);' + #10 +
'    vec4 lamp=texelFetch(fx_lamp_grid,at,0);' + #10 +
'    if(lamp.w<=0.)return vec3(0.);' + #10 +
'    vec3 delta=lamp.xyz-local;' + #10 +
'    float q2=dot(delta,delta);' + #10 +
'    if(delta.y<=0.||q2>=lamp.w*lamp.w)return vec3(0.);' + #10 +
'    vec3 dir=view*(delta*inversesqrt(max(q2,.001)));' + #10 +
'    float reach=1.-smoothstep(.035,1.,q2/(lamp.w*lamp.w));' + #10 +
'    float cone=smoothstep(-.08,.77,dot(dir,up));' + #10 +
'    float diffuse=.24+.76*max(0.,dot(n,dir));' + #10 +
'    float dist=sqrt(d2);' + #10 +
'    float fade=smoothstep(42.,66.,dist)*(1.-smoothstep(320.,476.,dist));' + #10 +
'    // Keep the unwalled approximation mostly on horizontal receivers.' + #10 +
'    float receiver=.22+.78*smoothstep(.22,.80,dot(n,up));' + #10 +
'    float sheen=fx_road_glint(dir,ray,n,up,pavement);' + #10 +
'    return vec3(1.,.79,.52)*(reach*cone*(diffuse+.88*sheen)*fade*receiver);' + #10 +
'}' + #10 +
'vec3 fixedLamp(vec3 eye,vec3 ray,vec3 n,vec3 up,float pavement,vec4 source,vec4 foot,float power,bool sky,inout float glow,inout float dimming){'+#10+
'    // Project the finite diffuser onto the view ray. Depth hides it behind walls.'+#10+
'    bool porch=source.w<0. && foot.w!=0.;'+#10+
'    vec3 lens=source.xyz,axis=vec3(0.);'+#10+
'    float rise=0.,depth=0.;'+#10+
'    if(porch){'+#10+
'        vec3 span=foot.xyz-source.xyz;'+#10+
'        rise=dot(span,up);'+#10+
'        axis=span-up*rise;'+#10+
'        depth=length(axis);'+#10+
'        axis/=max(depth,.01);'+#10+
'        lens-=axis*(foot.w<0.?.02:.17);'+#10+
'    }'+#10+
'    float along=dot(lens,ray); vec3 off=lens-along*ray; float radial2=dot(off,off);'+#10+
'    float r=abs(source.w),radius=max(source.w<0. ? .11 : .167,along*.001);' + #10 +
'    float haze=source.w<0. ? .44+.004*max(0.,along):.89+.026*max(0.,along);' + #10 +
'    float halo2=haze*haze;' + #10 +
'    bool sheen=pavement>0. && source.w>0.;' + #10 +
'    // The view ray may miss the diffuse sphere even at exact specular' + #10 +
'    // alignment. Only the surface-to-light limit can reject that sample.' + #10 +
'    if(!sheen && radial2>=max(r*r,halo2))return vec3(0.);' + #10 +
'    if(radial2<halo2 && along>0. && (sky || along<=dot(eye,ray)+.22)){' + #10 +
'        float u2=radial2/(radius*radius);' + #10 +
'        float core=1.-smoothstep(.25,1.21,u2);' + #10 +
'        float amount=source.w>0.?1.-smoothstep(68.,87.,along):1.-smoothstep(52.,80.,along);' + #10 +
'        float v2=radial2/halo2;' + #10 +
'        float mist=(.33/(1.+24.*v2)+.49/(1.+1.06*u2))*(1.-smoothstep(.28,1.,v2));' + #10 +
'        float nearFade=smoothstep(1.2,5.6,along);' + #10 +
'        float small=smoothstep(5.,29.,along);' + #10 +
'        glow=max(glow,(core*small+mist*nearFade)*power*amount);' + #10 +
'        dimming=max(dimming,core*(1.-power)*amount);' + #10 +
'    }' + #10 +
'    if(source.w>0.&&fx_grid_view[3].w>0.&&dot(eye,eye)>4356.)return vec3(0.);'+#10+
'    vec3 toLamp=source.xyz-eye;'+#10+
'    float d2=dot(toLamp,toLamp);'+#10+
'    // At riding height the reflection of a lamp 45 m ahead can sit just' + #10 +
'    // 10 m in front of the eye. Keep this grazing path beyond the pool' + #10 +
'    // of diffuse light, fading out before the four-radius limit.' + #10 +
'    if(sky || d2>=r*r*(sheen?16.:1.))return vec3(0.);'+#10+
'    vec3 dir=toLamp*inversesqrt(max(d2,.01));'+#10+
'    float reach=1.-smoothstep(.035,1.,d2/(r*r));'+#10+
'    float drop=dot(dir,up);'+#10+
'    float cone=source.w<0. ? .55+.45*smoothstep(-.65,.85,drop) : smoothstep(-.08,.77,drop);'+#10+
'    float diffuse=.24+.76*max(0.,dot(n,dir));'+#10+
'    vec3 tint=source.w<0.?vec3(1.,.67,.35):vec3(1.,.79,.52);'+#10+
'    float energy=reach*cone*diffuse;' + #10 +
'    if(sheen && drop>0.){' + #10 +
'        float q=d2/(r*r);' + #10 +
'        float attenuation=(1.-smoothstep(8.,16.,q))/(1.+.18*q);' + #10 +
'        float spec=fx_road_glint(dir,ray,n,up,pavement);' + #10 +
'        energy+=attenuation*spec;' + #10 +
'    }' + #10 +
'    energy*=power;' + #10 +
'    if(energy<.001)return vec3(0.);'+#10+
'    if(source.w>0.&&fx_grid_view[3].w>0.)energy*=1.-smoothstep(42.,66.,length(eye));'+#10+
'    // The street fixture projects 0.38 m from its source. Exclude its housing' + #10 +
'    // from depth samples, keeping the pole and the smaller wall lamps distinct.' + #10 +
'    float housingSq=source.w<0. ? .15*.15 : .50*.50;'+#10+
'    bool hostWall=false;'+#10+
'    if(porch){'+#10+
'        // Perspective-independent penumbra on the facade. The emitter is'+#10+
'        // 17 cm out from the wall and 8 cm from the outer end of the canopy.'+#10+
'        float z=-dot(toLamp,axis);'+#10+
'        float h=-dot(toLamp,up);'+#10+
'        energy*=smoothstep(-.216,-.18,z);'+#10+
'        if(rise>.10 && h>0. && fx_shadow.x>.5 && fx_shadow.y>.5){'+#10+
'            float t=min(1.,rise/max(h,.001));'+#10+
'            float x=-dot(toLamp,cross(up,axis))*t;'+#10+
'            float margin=min(min(.08-x,abs(foot.w)-.08+x),depth-.17-z*t);'+#10+
'            float blur=.011+.095*(1.-t);'+#10+
'            float roof=smoothstep(-blur,blur,margin)*smoothstep(rise-.012,rise+.016,h);'+#10+
'            energy*=1.-.94*roof;'+#10+
'            // Do not sample the same thin roof at discrete depth steps.'+#10+
'            // Moving riders and bystanders still cast onto the wall.'+#10+
'            hostWall=abs(z+.17)<.071;'+#10+
'        }'+#10+
'    }'+#10+
'    vec4 post=source.w<0.?vec4(0.):foot;'+#10+
'    return tint*energy*fx_visibility(eye,n,source.xyz,energy,source.w<0.?.05:.10,housingSq,post,up,false,hostWall);'+#10+
'}'+#10
