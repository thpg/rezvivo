    '#ifdef GC_COASTAL_SAND' + #10 +
    '    // Sea-level and material tests keep inland sand, rock and painted' + #10 +
    '    // road surfaces dry. Work in metres on the interpolated terrain.' + #10 +
    '    if(matId==3 && snow<.999 && vGroundObjPos.y<gc_tide+3.1) {' + #10 +
    '        float dryHeight = vGroundObjPos.y-gc_tide;' + #10 +
    '        float antialiasY = min(.38,abs(dp1.y)+abs(dp2.y));' + #10 +
    '        vec2 st = rockPosition.xz;' + #10 +
    '        float broad = gcVergeNoise(st,.125,2129u)-.5;' + #10 +
    '        float rill = gcVergeNoise(st,.5,2161u)-.5;' + #10 +
    '        float waterEdge = 0.;' + #10 +
    '        if(rockFootprint<.82)waterEdge=(gcVergeNoise(st,2.,2203u)-.5)*' + #10 +
    '            (1.-smoothstep(.19,.82,rockFootprint));' + #10 +
    '        float above = dryHeight-.32*broad-.17*rill-.08*waterEdge;' + #10 +
    '        float wet = (1.-smoothstep(.34-.3*antialiasY,.86+.3*antialiasY,above));' + #10 +
    '        float wash = (1.-smoothstep(.05-.5*antialiasY,.21+.5*antialiasY,above));' + #10 +
    '        float line = 1.-smoothstep(.026,.13+antialiasY,abs(above-.72));' + #10 +
    '        line *= (1.-smoothstep(.2,.6,antialiasY))*smoothstep(-.28,.27,rill+.75*waterEdge);' + #10 +
    '        float mark = smoothstep(.54,.91,waterEdge+.35+abs(broad)*.73);' + #10 +
    '        float salt = (1.-smoothstep(1.7,3.1,dryHeight))*(1.-snow)*(1.-rockWeight);' + #10 +
    '        vec3 sand = albedoLin*(1.+.18*broad+.07*rill+.043*waterEdge);' + #10 +
    '        sand *= mix(vec3(1.),vec3(.50,.45,.39),wet);' + #10 +
    '        sand *= 1.-.076*wash-.21*line-.065*mark;' + #10 +
    '        // The wet film catches the sky in scalloped patches over the tide mark.' + #10 +
    '        float recede=dryHeight-.085-.093*broad-.083*rill-.059*waterEdge;' + #10 +
    '        float film=1.-smoothstep(-.032-antialiasY,.118+antialiasY,recede);' + #10 +
    '        sand=mix(sand,sand*vec3(.62,.85,1.12)+vec3(.024,.068,.107),film);' + #10 +
    '        if(rockFootprint<.13){' + #10 +
    '            float detail=1.-smoothstep(.011,.13,rockFootprint);' + #10 +
    '            float grit=gcVergeNoise(st,8.,2237u);' + #10 +
    '            float dark=smoothstep(.71,.95,grit)*(.16+.27*mark+.63*line);' + #10 +
    '            sand *= 1.-detail*dark;' + #10 +
    '        }' + #10 +
    '        albedoLin=mix(albedoLin,sand,salt);' + #10 +
    '        // Keep unresolved highlights broad on the wet shallows.' + #10 +
    '        float gloss = (.72-.22*wash)+.13*smoothstep(.025,.35,rockFootprint);' + #10 +
    '        maskSample.r = mix(maskSample.r,gloss,wet*salt);' + #10 +
    '        worldN=normalize(mix(worldN,Ngeo,wet*salt*(.37+.39*wash)));' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
    '#ifdef GC_DUNE' + #10 +
    '    if(dune>0.){' + #10 +
    '        vec3 sampleRGB,duneNormal;vec4 duneMask;' + #10 +
    '        gcRoadLand(3,vGroundLocalPos.xz,rndLocalDx,rndLocalDy,sampleRGB,duneNormal,duneMask);' + #10 +
    '        vec3 blown=gc_SRGBtoLINEAR(sampleRGB);' + #10 +
    '        float weight=mix(rockWeight,1.,dune);' + #10 +
    '        // Lit rock and lit sand share a shading pass. The unlit grass' + #10 +
    '        // display is composited separately with the remaining coverage.' + #10 +
    '        float coverage=dune/max(weight,.00001);' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '        blown=mix(blown,snowAlbedo,snow);' + #10 +
    '#endif' + #10 +
    '        albedoLin=mix(albedoLin,blown,coverage);' + #10 +
    '        worldN=normalize(mix(worldN,Ngeo,coverage));' + #10 +
    '        maskSample=mix(maskSample,duneMask,coverage);' + #10 +
    '        rockWeight=weight;' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
    '#ifdef GC_BEACH_ROAD' + #10 +
    '    // Sand blown onto the edge of a paved section is continuous across' + #10 +
    '    // the joint. Local track wear fades in on the loose side. Width is' + #10 +
    '    // the ribbon width, never the oblique distance to the camera.' + #10 +
    '    if(snow<.999 && beachTrack){' + #10 +
    '        vec2 st=rockPosition.xz;' + #10 +
    '' + #10 +
    '        float grains=0.;' + #10 +
    '        if(vergePixel<.12)' + #10 +
    '            grains=(gcVergeNoise(st,16.,1867u)-.5)*(1.-smoothstep(.013,.12,vergePixel));' + #10 +
    '        vec3 shore=landAlbedo;' + #10 +
    '        if(land!=3 || landBlend<=.001){' + #10 +
    '            vec3 sampleRGB,shoreNormal;vec4 shoreMask;' + #10 +
    '            gcRoadLand(3,vGroundLocalPos.xz,rndLocalDx,rndLocalDy,sampleRGB,shoreNormal,shoreMask);' + #10 +
    '            shore=gc_SRGBtoLINEAR(sampleRGB);' + #10 +
    '        }' + #10 +
    '        float distance=vBeachDist;' + #10 +
    '        float dust=smoothstep(.57,.98,beachSide+.29*beachFall+.11*beachCrust);' + #10 +
    '        float grit=grains*.26+beachCrust*.142+beachFall*.17;' + #10 +
    '        float density=.71+grit-.18*beachTread;' + #10 +
    '        float pebbles=smoothstep(.22,.46,grains+beachCrust*.18)*smoothstep(.15,.55,beachSide);' + #10 +
    '        vec3 track=shore*mix(vec3(.944,.917,.862)*max(.23,density),vec3(1.),dust);' + #10 +
    '        track*=1.-.24*pebbles;' + #10 +
    '        float cover;' + #10 +
    '        if(matId==23){' + #10 +
    '            // Preserve the texture and relief of the inland dirt track.' + #10 +
    '            float inland=smoothstep(gc_tide+3.4,gc_tide+7.,vGroundObjPos.y);' + #10 +
    '            float strength=mix(.68,.0,inland)*(1.-.52*landBlend);' + #10 +
    '            cover=mix(1.,strength,smoothstep(.018,1.9,distance));' + #10 +
    '        }else{' + #10 +
    '            float encroach=1.02+2.62*dust-.41*beachTread+1.23*beachFall+1.06*beachCrust+.79*grains;' + #10 +
    '            encroach+=.64*(shore.r-shore.g)+.51*(gcVergeNoise(st,4.,1847u)-.5);' + #10 +
    '            float deep=1.-smoothstep(.07,3.98+1.21*dust,distance);' + #10 +
    '            float frame=min(.57,.7*vergePixel);' + #10 +
    '            float ragged=1.-smoothstep(-.47-frame,.46+frame,distance-encroach);' + #10 +
    '            cover=max(1.-smoothstep(.055,.54,distance),.76*ragged+.24*deep);' + #10 +
    '            track*=1.-.14*smoothstep(.02,1.64,distance)*(1.-dust);' + #10 +
    '        }' + #10 +
    '        cover*=1.-rockWeight;' + #10 +
    '        // The default path composites snow in display space at the end.' + #10 +
    '        // Mixing it into this base as well darkens one side of the join.' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '        track=mix(track,snowAlbedo,snow);' + #10 +
    '#endif' + #10 +
    '        albedoLin=mix(albedoLin,track,cover);' + #10 +
    '        maskSample=mix(maskSample,vec4(.91,0.,.94,1.),cover);' + #10 +
    '        worldN=normalize(mix(worldN,Ngeo,cover));' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
