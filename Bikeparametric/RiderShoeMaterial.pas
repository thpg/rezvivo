{ Stitched synthetic panels on the existing dyeable cycling upper.
  Units are authoring millimetres. Rest coordinates keep each detail
  attached to the shoe through ankle flex, IK and pedal rotation. }
unit RiderShoeMaterial;

{$mode objfpc}{$H+}
interface
uses X3DNodes;

procedure FinishRiderShoe(App:TAppearanceNode);

implementation
uses RiderShaderSharing,CastleRenderOptions;

const
  { CGE bypasses object-space deformation hooks on a cached pose. Like
    jersey and gloves, publish the rest attribute in both cached and direct
    draws through the eye-space hook. }
  UpperVS=
    'attribute vec3 riderFabricRest;varying vec3 shRest;'#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){'#10+
    ' shRest=riderFabricRest*1000.;}'#10;
  UpperFS=
    'varying vec3 shRest;'#10+
    'float shVent=0.,shEdge=0.,shStitch=0.,shBinding=0.,shWear=0.,shInset=0.;'#10+
    'float shLine(float d,float width,float aa){return 1.-smoothstep(width-aa,width+aa,abs(d));}'#10+
    'float shHash(vec3 cell){vec3 a=fract(cell*vec3(.1031,.11369,.13787));'#10+
    ' a+=dot(a,a.yzx+19.19);return fract((a.x+a.y)*a.z);}'#10+
    'void PLUG_fragment_eye_space(const vec4 v,inout vec3 n){'#10+
    ' vec3 p=vec3(abs(shRest.x),shRest.yz);'#10+
    ' float fw=max(.06,max(length(dFdx(p)),length(dFdy(p))));'#10+
    ' float fine=1.-smoothstep(1.05,3.8,fw),mid=1.-smoothstep(3.,8.,fw);'#10+
    ' float along=clamp(p.z*.01,0.,1.);'#10+
    ' float x=p.x-(134.+5.*along);'#10+
    ' float width=mix(14.5,17.6,smoothstep(.03,.61,along));'#10+
    ' float crown=smoothstep(50.,66.,p.y+max(0.,p.z-108.)*.13);'#10+
    ' float front=p.z-103.,sx=abs(x)-width;'#10+
    ' vec2 q=vec2(sx+7.,front+7.);'#10+
    ' float gap=length(max(q,vec2(0.)))+min(max(q.x,q.y),0.)-7.;'#10+
    ' float tongue=crown*smoothstep(-5.,3.,p.z);'#10+
    ' float aa=fw*.61;'#10+
    ' shBinding=shLine(gap,1.08,aa)*tongue*mid;'#10+
    ' shEdge=shLine(gap+2.55,.39,aa)*tongue*mid;'#10+
    ' shInset=(1.-smoothstep(-aa,aa,gap))*tongue;'#10+
    ' float toeCurve=p.z+.005*x*x-133.;'#10+
    ' float panel=p.y-50.-.00058*(p.z-54.)*(p.z-54.);'#10+
    ' float side=smoothstep(23.,37.,abs(x));'#10+
    ' shEdge+=mid*(shLine(toeCurve,.6,aa)*(1.-side)*crown+shLine(panel,.63,aa)*side);'#10+
    ' float heel=1.-smoothstep(-18.,21.,p.z);'#10+
    ' float heelSeam=abs(p.y-56.2-.001*(p.z+67.)*(p.z+67.));'#10+
    ' shEdge+=heel*shLine(heelSeam,.56,aa)*mid;'#10+
    ' shInset+=.81*heel;'#10+
    ' float thread=fract((p.z+.09*abs(x))/3.15);'#10+
    ' shStitch=shLine(thread-.5,.29,.12)*fine*('#10+
    '   shLine(gap-2.8,.51,aa)*tongue+shLine(panel-2.15,.42,aa)*side);'#10+
    ' shStitch+=shLine(thread-.5,.25,.1)*fine*heel*shLine(heelSeam-1.6,.41,aa);'#10+
    ' vec2 uv=vec2(x+sign(x)*max(0.,76.-p.y)*.64,p.z+.0026*x*x);'#10+
    ' uv/=vec2(5.,5.35);uv.x+=mod(floor(uv.y),2.)*.5;'#10+
    ' vec2 dist=(fract(uv)-.5)*vec2(5.,5.35);'#10+
    ' float ventZone=smoothstep(5.,10.,gap)*smoothstep(16.,32.,p.z)*'#10+
    '  (1.-smoothstep(125.,134.,p.z+.004*x*x))*smoothstep(54.,64.,p.y);'#10+
    ' shVent=shLine(length(dist),.76,aa)*ventZone*fine;'#10+
    ' vec3 cell=vec3(.39*p.x+.13*p.z,.48*p.y,.31*p.z-.13*p.x);'#10+
    ' float dirt=shHash(floor(cell));'#10+
    ' vec3 dc=fract(cell)-.5;'#10+
    ' float spot=1.-smoothstep(.064,.203,dot(dc,dc));'#10+
    ' float low=max(smoothstep(121.,158.,p.z),1.-smoothstep(41.,81.,p.y));'#10+
    ' shWear=fine*(.045*(dirt-.5)+.57*spot*smoothstep(.887,.999,dirt)*low);'#10+
    ' float relief=.001*(-.43*shVent-.64*shBinding-.13*shEdge+.17*shStitch);'#10+
    ' vec3 u=dFdx(v.xyz),w=dFdy(v.xyz),N=normalize(n);'#10+
    ' vec3 r1=cross(w,N),r2=cross(N,u);float det=dot(u,r1);'#10+
    ' vec3 g=sign(det)*(dFdx(relief)*r1+dFdy(relief)*r2);'#10+
    ' n=normalize(N-g/max(max(abs(det),1.e-16),length(g)*2.8));}'#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'#10+
    ' c.rgb*=vec3(1.)-shWear*vec3(.72,.86,1.);'#10+
    ' c.rgb*=1.-.83*shVent-.64*shBinding-.22*shEdge-.105*shInset+.17*shStitch;}'#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r){'#10+
    ' m=0.;r=.49+.24*shInset+.11*shVent;}'#10+
    'void PLUG_rider_environment_specular(inout vec3 spec){spec*=.12;}'#10;

procedure FinishRiderShoe(App:TAppearanceNode);
var E:TEffectNode;V,F:TEffectPartNode;I:Integer;
begin
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='CyclingUpper' then Exit;
  E:=TEffectNode.Create('CyclingUpper');E.Language:=slGLSL;
  E.UniformMissing:=umIgnore;
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=UpperVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=UpperFS;
  E.SetParts([V,F]);ShareRiderEffect(E);App.FdEffects.Add(E);
end;
end.
