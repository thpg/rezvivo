// origin.w = alpha layer. Tree cards reserve spare.z = 0.
// A fixed panel stores continuous, unwrapped UV at its first corner plus
// the signed span along each edge. UV wraps within each separate layer.
vec2 cardST(uint triangle,vec2 b) {
    return (triangle&1u)==0u?vec2(b.x+b.y,b.y):vec2(b.x,b.x+b.y);
}
bool fenceHit(Card c,vec2 st,uint layers) {
    if(c.spare.z< -1.5) {
        if(layers!=0u && (layers&128u)==0u) return false;
        vec2 leaf=c.spare.xy+vec2(c.u.w,c.v.w)*st;
        return textureLod(silhouettes,vec3(leaf,c.origin.w),0.).r>=.45;
    }
    if(layers!=0u && (layers&32u)==0u) return false;
    vec2 uv=fract(c.spare.xy+vec2(c.u.w,c.v.w)*st);
    return textureLod(silhouettes,vec3(uv,c.origin.w),0.).r>=.5;
}
