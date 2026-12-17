// All dimensions are local millimetres. No screen texture per spectator.
varying vec3 phPoint;
varying vec3 phEye;
varying vec3 phNormal;
uniform vec4 rz_daylight;
uniform bool castle_ScreenEmission;

float phBox(vec2 p, vec2 extent, float r)
{
    vec2 d=abs(p)-(extent-r);
    return min(max(d.x,d.y),0.)+length(max(d,vec2(0.)))-r;
}
float phMark(float d, float aa)
{
    return 1.-smoothstep(-aa,aa,d);
}
vec3 phDisplay(vec2 p,float aa)
{
    // A dark viewfinder with a horizon, two hills, and the shutter control.
    vec3 screen=mix(vec3(.045,.065,.09),vec3(.11,.16,.22),smoothstep(-64.,63.,p.y));
    vec3 sky=mix(vec3(.64,.74,.83),vec3(.27,.53,.73),smoothstep(-11.,35.,p.y));
    float low=p.y-8.-.085*p.x;
    float high=low-8.+.39*abs(p.x+12.);
    vec3 image=mix(sky,vec3(.20,.33,.40),phMark(high,aa));
    image=mix(image,vec3(.14,.28,.22),phMark(low-.44*abs(p.x-5.),aa));
    image=mix(image,vec3(.31,.36,.33),phMark(abs(p.x-.18*low)-1.4+.22*low,aa)*phMark(low+1.,aa));
    screen=mix(screen,image,phMark(phBox(p-vec2(0.,3.),vec2(33.,43.),1.8),aa));
    float r=length(p-vec2(0.,-53.));
    float button=max(phMark(abs(r-8.)-.5,aa),phMark(r-6.1,aa));
    float icon=phMark(phBox(vec2(abs(p.x)-22.,p.y+53.),vec2(3.9),1.6),aa);
    float bar=phMark(phBox(p-vec2(0.,-68.),vec2(11.,.58),.55),aa);
    float slot=phMark(phBox(p-vec2(0.,68.4),vec2(5.,1.35),1.33),aa);
    return mix(screen,vec3(.84,.88,.90),max(button,max(.53*icon,bar)))*(1.-.94*slot);
}
vec3 phOptics(vec2 p,float aa,vec2 light)
{
    vec2 q=vec2(p.x,abs(p.y)-7.35);
    float r=length(q);
    float rim=phMark(abs(r-6.25)-.46,aa);
    float glass=phMark(r-5.31,aa);
    float iris=phMark(r-2.85,aa);
    q.y*=sign(p.y);
    float sheen=smoothstep(-3.,4.7,q.y+q.x*.38+light.x*3.);
    vec3 tint=mix(vec3(.026,.036,.048),vec3(.165,.212,.231),sheen);
    tint*=1.-iris*.76;
    float glint=phMark(length(q-vec2(-1.65,2.1)-2.4*light)-1.05,aa);
    float led=phMark(length(p-vec2(15.,7.35))-2.3,aa);
    return vec3(.205,.222,.24)*rim*(.38+.62*sheen)+glass*(tint+vec3(.41,.44,.49)*glint)
        +vec3(.57,.53,.44)*led;
}
void PLUG_fragment_end(inout vec4 c)
{
    float day=1.-.92*rz_daylight.y;
    vec2 p=phPoint.xy-vec2(0.,23.5);
    float aa=clamp(.50*max(fwidth(p.x),fwidth(p.y)),.13,8.);
    vec3 V=normalize(-phEye),N=normalize(phNormal);
    vec3 light=reflect(-V,N);
    float edge=1.-clamp(abs(dot(V,N)),0.,1.);
    float strip=smoothstep(-.49,.07,light.y+.39*light.x-.0015*p.x);
    vec3 reflection=vec3(.77,.87,1.)*day*(.32+.68*strip);
    if(phPoint.z>5.38){
        float display=phMark(phBox(p,vec2(33.25,71.8),5.2),aa);
        c.rgb=mix(c.rgb,phDisplay(p,aa)*(.70+.20*day),display);
        c.rgb+=reflection*(.095+edge*edge*.29);
        if(castle_ScreenEmission)c.a=1.-display*.56*rz_daylight.y;
    }else if(phPoint.z< -5.38){
        c.rgb+=reflection*(.037+edge*edge*.09)*(.8+.20*smoothstep(-75.,75.,p.y));
        if(phPoint.y>53. && phPoint.x<1.)
            c.rgb+=day*phOptics(phPoint.xy-vec2(-19.75,73.),aa,light.xy);
    }else{
        float chamfer=smoothstep(3.65,4.90,abs(phPoint.z));
        c.rgb+=reflection*(.049+.155*chamfer+.068*edge*edge);
    }
}
