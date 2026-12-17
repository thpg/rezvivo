// Masks 1, 2 and 4 are world, terrain and actors. Bit 8 is parked cars.
// In the unrestricted mode opaque hits stay on the hardware path. For a
// finite radius the query needs to test the car centre, never the shadow
// receiver, which can be several car lengths away near sunset.
uint parkedRayMask(float range) { return range<0.?7u:15u; }
uint parkedRayFlags(float range) {
    return range>0.?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsNoneEXT;
}
bool parkedInRange(mat4x3 placement,vec3 camera,float range) {
    vec3 delta=placement[3]+.75*placement[1]-camera;
    float radius=range+2.35;
    return dot(delta,delta)<=radius*radius;
}
