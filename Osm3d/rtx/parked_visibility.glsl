// Masks 1, 2 and 4 are world, terrain and actors. Bit 8 is parked cars.
// In the unrestricted mode opaque hits stay on the hardware path. For a
// finite radius the query needs to test the car centre, never the shadow
// receiver, which can be several car lengths away near sunset.
// A zero layer mask is an older caller. Bit 1 remains the aggregate
// opaque group. Bit 2 selects ground independently of building visibility.
uint rayWorldMask(uint layers) { return layers==0u?3u:layers; }
uint parkedRayMask(float range,uint layers) {
    return rayWorldMask(layers) | (range<0.?4u:12u);
}
bool selectWorldLayer(uint layers) {
    return (layers&48u)==16u || (layers&48u)==32u;
}
bool layerAccepts(uint layers,uint primitive,uint firstBuilding) {
    return (layers&(primitive<firstBuilding?32u:16u))!=0u;
}
uint parkedRayFlags(float range,uint layers) {
    return range>0.||selectWorldLayer(layers)?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsNoneEXT;
}
bool parkedInRange(mat4x3 placement,vec3 camera,float range) {
    vec3 delta=placement[3]+.75*placement[1]-camera;
    float radius=range+2.35;
    return dot(delta,delta)<=radius*radius;
}
