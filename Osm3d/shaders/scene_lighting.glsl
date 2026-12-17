// Scene-linear lighting. All custom world surfaces share these parameters.
uniform vec4 rz_scene; // enabled, display transform, exposure, winter snow cover
uniform vec4 rz_light; // sunlight, sky irradiance/pi, ground irradiance/pi, season phase
vec3 rzSceneSky(vec3 n) {
    return mix(vec3(.96,.91,.83)*rz_light.z,
               vec3(.85,.92,1.0)*rz_light.y, clamp(n.y*.5+.5,0.,1.));
}
vec3 rzSceneSun() { return vec3(1.0,.975,.94)*rz_light.x; }
vec3 rzSceneTone(vec3 c) {
    c=max(c*rz_scene.z,vec3(0));
    if(rz_scene.y<.5) return c/(1.+c);
    if(rz_scene.y<1.5) return clamp((c*(2.51*c+.03))/(c*(2.43*c+.59)+.14),0.,1.);
    // Khronos PBR Neutral: https://github.com/KhronosGroup/ToneMapping
    // Analytical implementation of the published offset and peak compression.
    float low=min(c.r,min(c.g,c.b));
    c-=low<.08 ? low-6.25*low*low : .04;
    float peak=max(c.r,max(c.g,c.b));
    if(peak<.76) return c;
    float compressed=1.-.0576/(peak-.52);
    c*=compressed/peak;
    return mix(c,vec3(compressed),1.-1./(.15*(peak-compressed)+1.));
}
vec3 rzSceneDisplay(vec3 c) {
    return pow(max(rzSceneTone(c),vec3(0)),vec3(1./2.2));
}
