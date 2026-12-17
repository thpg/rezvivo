unit AvatarDenimMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,TripoRig;
procedure ApplyAvatarDenim(Shape:TShapeNode;Rig:TTripoRig;Scale:Single;Deform:Boolean=True;Denim:Boolean=True);
implementation
uses SysUtils,CastleVectors,X3DFields,CastleRenderOptions,RiderShaderSharing;
const
  DenimFoldGLSL=
    'vec2 adSmooth(float a,float b,float x){float t=clamp((x-a)/(b-a),0.0,1.0);return vec2(t*t*(3.0-2.0*t),6.0*t*(1.0-t)/(b-a));}'+#10+
    'vec4 adFold(vec3 p,float bend,float hip){'+#10+
    ' vec2 back=adSmooth(-.055,.010,p.z),front=adSmooth(-.018,.045,p.z),mask=adSmooth(.025,.065,abs(p.x));'+#10+
    ' float sx=sign(p.x),y=p.y-.525,f=72.0+12.0*bend,a=y*f+8.0*abs(p.x);'+#10+
    ' float k=.007*bend*exp(-y*y/.0032),v=sin(a)+.3*sin(a*1.61+.7),dv=cos(a)+.483*cos(a*1.61+.7);'+#10+
    ' float h=k*(1.0-back.x)*v;vec3 g=vec3(k*(1.0-back.x)*dv*8.0*sx,'+#10+
    ' k*(1.0-back.x)*(dv*f-2.0*y/.0032*v),-k*back.y*v);'+#10+
    ' y=p.y-.817;a=(p.y+abs(p.x)*.27)*78.0;k=.0048*hip*exp(-y*y/.007225);'+#10+
    ' h+=k*front.x*sin(a);g+=vec3(k*front.x*cos(a)*21.06*sx,'+#10+
    ' k*front.x*(78.0*cos(a)-2.0*y/.007225*sin(a)),k*front.y*sin(a));'+#10+
    ' y=p.y-.135;a=p.y*102.0+sx*.8+abs(p.x)*17.0;k=.0035*exp(-y*y/.0025);'+#10+
    ' h+=k*sin(a);g+=vec3(k*cos(a)*17.0*sx,k*(102.0*cos(a)-2.0*y/.0025*sin(a)),0);'+#10+
    ' return vec4(g*mask.x+vec3(h*mask.y*sx,0,0),h*mask.x);}';

  DenimFS=
    'varying vec3 adRest;uniform float adDenim;'+#10+
    'float adSeam=0.0,adStitch=0.0,adWear=0.0;'+#10+
    'float adLine(float d,float w){float aa=max(fwidth(d),.00025);return 1.0-smoothstep(w-aa,w+aa,abs(d));}'+#10+
    'float adSegment(vec2 p,vec2 a,vec2 b){vec2 v=b-a;return length(p-a-v*clamp(dot(p-a,v)/dot(v,v),0.0,1.0));}'+#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'+#10+
    ' vec3 r=adRest;float x=abs(r.x),y=r.y;vec2 q=vec2(x,y);'+#10+
    ' float front=smoothstep(-.02,.045,r.z),back=1.0-smoothstep(-.085,-.025,r.z);'+#10+
    ' float waist=adLine(y-.967,.0015);'+#10+
    ' float fly=min(adSegment(vec2(r.x,y),vec2(.020,.984),vec2(.020,.904)),adSegment(vec2(r.x,y),vec2(.020,.904),vec2(.006,.880)));'+#10+
    ' float pocket=adSegment(q,vec2(.073,.984),vec2(.146,.925));'+#10+
    ' float coin=min(adSegment(q,vec2(.097,.966),vec2(.118,.947)),adSegment(q,vec2(.097,.966),vec2(.097,.941)));'+#10+
    ' coin=mix(1.0,coin,step(0.0,r.x)*adDenim);'+#10+
    ' float bd=min(adSegment(q,vec2(.041,.956),vec2(.143,.946)),adSegment(q,vec2(.041,.956),vec2(.041,.847)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.143,.946),vec2(.143,.837)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.041,.847),vec2(.092,.824)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.092,.824),vec2(.143,.837)));'+#10+
    ' bd=mix(adSegment(q,vec2(.041,.933),vec2(.143,.925)),bd,adDenim);'+#10+
    ' float yoke=adSegment(q,vec2(0,.961),vec2(.187,.992));'+#10+
    ' float side=abs(r.z+.032-.013*smoothstep(.828,.999,y));float sideMask=smoothstep(.131,.156,x)*(1.0-smoothstep(.965,1.005,y));'+#10+
    ' float seams=max(waist,max(front*adLine(min(fly,min(pocket,coin)),.0018),back*adLine(min(bd,yoke),.0018)));'+#10+
    ' seams=max(seams,adLine(side,.0018)*sideMask);'+#10+
    ' seams=max(seams,adLine(y-.079,.0015));adSeam=seams;'+#10+
    ' float stitchDist=min(abs(bd-.0045),abs(bd-.0075));'+#10+
    ' float stitches=max(back*adLine(stitchDist,.00055),front*adLine(abs(min(pocket,fly)-.0045),.00055));'+#10+
    ' stitches=max(stitches,.75*adLine(abs(y-.967)-.004,.00055));'+#10+
    ' float threadPhase=(x+y)*235.0,foot=fwidth(threadPhase);'+#10+
    ' float dash=.63+.37*cos(6.2831853*threadPhase)*exp2(-8.0*foot*foot);adStitch=stitches*dash;'+#10+
    ' float kneeWear=(y-.56)/.11,thighWear=(y-.74)/.18;'+#10+
    ' float faded=(exp(-kneeWear*kneeWear)*.16+exp(-thighWear*thighWear)*.09)*front*adDenim;'+#10+
    ' float warp=sin(r.x*271.0+sin(y*27.0)*.7),slub=sin(r.x*613.0+y*3.0);'+#10+
    ' float fadeFilter=exp2(-8.0*pow(fwidth(r.x*98.0),2.0));'+#10+
    ' adWear=faded+.020*warp*fadeFilter+.014*slub*fadeFilter;'+#10+
    ' float h=.0007*seams+.00025*stitches;'+#10+
    ' vec3 dx=dFdx(p.xyz),dy=dFdy(p.xyz),N=normalize(n),a=cross(dy,N),b=cross(N,dx);float det=dot(dx,a);'+#10+
    ' if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){vec3 grad=(a*dFdx(h)+b*dFdy(h))/det;grad*=min(1.0,.45/max(length(grad),1e-8));n=normalize(N-grad);}'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' c.rgb*=1.0+adWear+.09*adSeam;'+#10+
    ' c.rgb=mix(c.rgb,mix(c.rgb*.83,c.rgb*.65+vec3(.19,.125,.056),adDenim),adStitch*.72);'+#10+
    '}';

procedure ApplyAvatarDenim(Shape:TShapeNode;Rig:TTripoRig;Scale:Single;Deform,Denim:Boolean);
var App:TAppearanceNode;Geo:TAbstractComposedGeometryNode;Coord:TCoordinateNode;
  Attr:TFloatVertexAttributeNode;Effect:TEffectNode;V,F:TEffectPartNode;
  I,LH,LK,RH,RK,Hip:Integer;P:TVector3;VS:string;
begin
  if(Rig=nil)or not(Shape.Appearance is TAppearanceNode)or
    not(Shape.Geometry is TAbstractComposedGeometryNode)then Exit;
  Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if not(Geo.Coord is TCoordinateNode)then Exit;
  App:=TAppearanceNode(Shape.Appearance);Coord:=TCoordinateNode(Geo.Coord);
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='avatarDenimRest';Attr.NumComponents:=3;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I]/Scale;
    Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
  end;
  Geo.FdAttrib.Add(Attr);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='AvatarDenim'then Exit;
  LH:=Rig.JointIndexByName('L_Thigh');LK:=Rig.JointIndexByName('L_Calf');
  RH:=Rig.JointIndexByName('R_Thigh');RK:=Rig.JointIndexByName('R_Calf');Hip:=Rig.JointIndexByName('Pelvis');
  if(LH<0)or(LK<0)or(RH<0)or(RK<0)or(Hip<0)then Exit;
  VS:=DenimFoldGLSL+#10+
    'attribute vec3 avatarDenimRest;varying vec3 adRest;mat4 bodyJoint(int j);' + #10 + '#ifndef GL_ES' + #10 + 'mat4 skinMatrix;' + #10 + '#endif' + #10 + 'uniform float adScale;uniform vec4 adLegJoints;uniform float adHipJoint;'+#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'+#10+
    ' int th=int(adLegJoints.z),ca=int(adLegJoints.w);if(avatarDenimRest.x>0.0){th=int(adLegJoints.x);ca=int(adLegJoints.y);}'+#10+
    ' vec3 a=normalize(mat3(bodyJoint(th))*vec3(0,1,0)),b=normalize(mat3(bodyJoint(ca))*vec3(0,1,0));'+#10+
    ' float bend=clamp(1.0-dot(a,b),0.0,1.7);'+#10+
    ' float hip=clamp(1.0-dot(a,normalize(mat3(bodyJoint(int(adHipJoint)))*vec3(0,1,0))),0.0,1.5);'+#10+
    ' vec4 fold=adFold(avatarDenimRest,bend,hip);vec3 grad=mat3(skinMatrix)*fold.xyz;'+#10+
    ' p.xyz+=n*fold.w*adScale;n=normalize(n-grad+n*dot(grad,n));'+#10+'}'+#10+
    { Only immutable pattern coordinates are read in the colour pass. Bone
      queries belong to the cached deformation pass: its temporary GPU IK
      matrices do not exist when rendering already skinned VBOs. }
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){adRest=avatarDenimRest;}';
  if not Deform then VS:='attribute vec3 avatarDenimRest;varying vec3 adRest;'+#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){adRest=avatarDenimRest;}';
  Effect:=TEffectNode.Create('AvatarDenim');Effect.Language:=slGLSL;Effect.UniformMissing:=umIgnore;
  Effect.InternalCacheVertexAnimation:=Deform;
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adScale',Scale));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adDenim',Ord(Denim)));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'adLegJoints',Vector4(LH,LK,RH,RK)));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adHipJoint',Hip));
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=VS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=DenimFS;
  Effect.SetParts([V,F]);ShareRiderEffect(Effect);App.FdEffects.Add(Effect);
end;
end.
