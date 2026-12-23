'// Distances on both sides come from the same welded land/water edge.' + #10 +
'// Retain existing light, fog and reflections away from the contact strip.' + #10 +
'// All cells are tied to the world, including across 4096 m origin rebases.' + #10 +
'vec3 gcWaterBank(vec3 surface,vec2 world,float distanceM,float alignment,' + #10 +
'                 bool water,float pixel,vec3 sunDir,float shade){' + #10 +
'    float cover=alignment*(1.-smoothstep(.0,.56,rz_scene.w))*(1.-smoothstep(.21,.60,pixel));' + #10 +
'    if(cover<.002)return surface;' + #10 +
'    float patchiness=gcVergeNoise(world,.5,11939u)-.5;' + #10 +
'    float slope=gcVergeNoise(world,2.,9623u)-.5;' + #10 +
'    float chip=0.,grain=0.;' + #10 +
'    if(pixel<.14)chip=(gcVergeNoise(world,8.,6043u)-.5)*(1.-smoothstep(.035,.14,pixel));' + #10 +
'    if(pixel<.035)grain=(gcVergeNoise(world,32.,7901u)-.5)*(1.-smoothstep(.008,.035,pixel));' + #10 +
'    float edge=.175*patchiness+.117*slope+.082*chip+.046*grain;' + #10 +
'    float d=(water ? -distanceM : distanceM)+edge;' + #10 +
'    float dryWidth=.52+.54*patchiness+.26*slope+.2*chip;' + #10 +
'    float wetWidth=.87+.69*patchiness+.33*slope+.23*chip;' + #10 +
'    float rangeM=d<0. ? wetWidth : dryWidth;' + #10 +
'    float influence=1.-smoothstep(.07+pixel*.25,max(.18,rangeM)+pixel*.57,abs(d));' + #10 +
'    if(influence<.001)return surface;' + #10 +
'    float wet=1.-smoothstep(-.075-pixel*.42,.16+pixel*.57,d);' + #10 +
'    float mottling=clamp(.53+.65*patchiness+.65*slope+.48*chip+.32*grain,0.,1.);' + #10 +
'    vec3 soil=mix(vec3(.043,.034,.022),vec3(.133,.098,.054),mottling);' + #10 +
'    soil*=mix(1.,.42,wet);' + #10 +
'    // Shallow water progressively hides the bed. The surface retains' + #10 +
'    // its original animated reflection at the outer edge of the shallows.' + #10 +
'    float submerged=1.-smoothstep(-.47,-.025,d);' + #10 +
'    soil=mix(soil,vec3(.026,.052,.041)*(.71+.66*mottling),submerged*.89);' + #10 +
'    float pebbles=1.-smoothstep(.010,.045,pixel);' + #10 +
'    if(pebbles>0.){' + #10 +
'        // Small banks of partly buried gravel with angular chipped' + #10 +
'        // edges. Keep fragment support inside its cell without wrapping' + #10 +
'        // across the next rock. Under water only the near ridge shows.' + #10 +
'        vec2 st=mat2(7.,-4.,4.,7.)*world+vec2(.51*chip+.16*grain,.32*slope-.39*chip);' + #10 +
'        ivec2 cell=ivec2(floor(st))&ivec2(4095);' + #10 +
'        vec3 rnd=rp_stoneKey(cell,81737u);' + #10 +
'        vec3 jitter=rp_stoneKey(cell,19913u);' + #10 +
'        vec2 q=fract(st)-vec2(.5)-.30*(jitter.xy-.5);' + #10 +
'        vec2 light=mat2(.868,-.496,.496,.868)*sunDir.xz;' + #10 +
'        float radius=.07+.171*rnd.x*rnd.x;' + #10 +
'        vec2 h=vec2(q.x+q.y*(rnd.z-.5)*.8,q.y*(1.+.74*rnd.y));' + #10 +
'        float w=clamp(7.5*pixel,.016,.24);' + #10 +
'        float facet=max(abs(h.x*.68+h.y*.94),abs(h.y*.38-h.x*1.14));' + #10 +
'        facet=max(facet,max(-h.y*1.23,h.y*.91-h.x*.69));' + #10 +
'        float gap=mix(length(h),facet,.76)-radius*(1.+.34*grain+.3*h.x-.32*abs(h.y));' + #10 +
'        float mask=1.-smoothstep(-w,w,gap);' + #10 +
'        float bed=pebbles*(1.-.81*submerged)*smoothstep(.12,.72,jitter.z+.98*slope+.49*chip);' + #10 +
'        float occlusion=1.-smoothstep(radius-.026,radius+.054+w,length(h+.041*light));' + #10 +
'        float litSide=dot(q/max(.09,radius),light)*shade;' + #10 +
'        float shape=clamp(.65+litSide*.47+.6*rnd.z+.26*grain,.37,1.58);' + #10 +
'        soil*=1.-.34*bed*occlusion;' + #10 +
'        soil=mix(soil,vec3(.113,.091,.069)*shape*(1.-.53*wet),bed*mask);' + #10 +
'        soil*=1.+grain*.61;' + #10 +
'    }' + #10 +
'    vec3 lit=rzSceneDisplay(soil*(rzSceneSky(vec3(0,1,0))+rzSceneSun()*(max(0.,sunDir.y)*shade*.31831)));' + #10 +
'    if(rz_scene.x<.5)lit=sqrt(soil);' + #10 +
'    return mix(surface,lit,influence*cover);' + #10 +
'}' + #10
