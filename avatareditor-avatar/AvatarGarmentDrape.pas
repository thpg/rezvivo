unit AvatarGarmentDrape;
{$mode objfpc}{$H+}
interface
uses X3DNodes,TripoRig;
procedure ApplyGarmentDrape(Shape:TShapeNode;Rig:TTripoRig;const Preset:string;Scale:Single);
implementation
uses SysUtils,CastleVectors,X3DFields,CastleRenderOptions,RiderShaderSharing;
const
  { A small reduced deformation basis, evaluated in the cached skin pass.
    Each Gaussian fold carries its analytic derivative: no six extra field
    evaluations, texture fetches or per-character CPU vertex simulation. }
  DrapeBasis=
    'void agFold(vec3 r,vec3 c,vec3 invWidth,vec3 wave,float phase,float amplitude,inout float h,inout vec3 g){'+#10+
    ' vec3 d=r-c,q=d*invWidth;float e=exp(-dot(q,q)),a=dot(d,wave)+phase;'+#10+
    ' float s=sin(a),v=amplitude*e,profile=.40+.60*s;h+=v*profile;'+#10+
    ' g+=v*(profile*(-2.0*d*invWidth*invWidth)+.60*cos(a)*wave); }'+#10+
    'vec2 agRamp(float a,float b,float x){float t=clamp((x-a)/(b-a),0.0,1.0);'+#10+
    ' return vec2(t*t*(3.0-2.0*t),6.0*t*(1.0-t)/(b-a));}'+#10;
procedure ApplyGarmentDrape(Shape:TShapeNode;Rig:TTripoRig;const Preset:string;Scale:Single);
var App:TAppearanceNode;Geo:TAbstractComposedGeometryNode;Coord:TCoordinateNode;
  Attr:TFloatVertexAttributeNode;Eff:TEffectNode;VS:TEffectPartNode;P:TVector3;
  I,L,R,ElbowL,ElbowR,Chest,Hip:Integer;Hem,Ease:Single;
  function MaterialAxis(Shoulder,Elbow:Integer):TVector3;
  var A,B:TTripoMat4;Axis:TTripoVec3;
  begin
    A:=Mat4Inverse(Rig.NativeInvBind[Shoulder]);B:=Mat4Inverse(Rig.NativeInvBind[Elbow]);
    Axis:=V3Norm(V3(B[12]-A[12],B[13]-A[13],B[14]-A[14]));
    Result:=Vector3(Axis.X,Axis.Y,Axis.Z);
  end;
begin
  if not((Preset='tshirt')or(Preset='sweatshirt')or(Preset='tank_top')or(Preset='crop_top'))then Exit;
  if(Rig=nil)or not(Shape.Appearance is TAppearanceNode)or
    not(Shape.Geometry is TAbstractComposedGeometryNode)then Exit;
  App:=TAppearanceNode(Shape.Appearance);Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if not(Geo.Coord is TCoordinateNode)then Exit;
  L:=Rig.JointIndexByName('L_Upperarm');R:=Rig.JointIndexByName('R_Upperarm');
  Chest:=Rig.JointIndexByName('Spine02');Hip:=Rig.JointIndexByName('Pelvis');
  ElbowL:=Rig.JointIndexByName('L_Forearm');ElbowR:=Rig.JointIndexByName('R_Forearm');
  if(L<0)or(R<0)or(ElbowL<0)or(ElbowR<0)or(Chest<0)or(Hip<0)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='agRest';Attr.NumComponents:=3;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I]/Scale;Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
  end;
  Geo.FdAttrib.Add(Attr);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='AvatarGarmentDrape'then Exit;
  Hem:=1.025;Ease:=1;
  if Preset='crop_top'then begin Hem:=1.15;Ease:=0.70 end;
  if Preset='tank_top'then Ease:=0.72;
  if Preset='tshirt'then Hem:=0.981;
  if Preset='sweatshirt'then begin Hem:=0.979;Ease:=1.25 end;
  Eff:=TEffectNode.Create('AvatarGarmentDrape');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  Eff.InternalCacheVertexAnimation:=True;
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agStyle',Vector3(Scale,Hem,Ease)));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agArmL',MaterialAxis(L,ElbowL)));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agArmR',MaterialAxis(R,ElbowR)));
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;
  VS.Contents:='attribute vec3 agRest;uniform vec3 agStyle,agArmL,agArmR;uniform vec4 uBodyProfile;mat4 bodyJoint(int j);'+#10+
    '#ifndef GL_ES'+#10+'mat4 skinMatrix;'+#10+'#endif'+#10+DrapeBasis+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'+#10+
    ' vec3 r=agRest;float side=r.x<0.0?-1.0:1.0;int arm='+IntToStr(L)+';if(side<0.0)arm='+IntToStr(R)+';'+#10+
    ' mat3 chest=mat3(bodyJoint('+IntToStr(Chest)+')),pelvis=mat3(bodyJoint('+IntToStr(Hip)+'));'+#10+
    ' vec3 up=normalize(chest*vec3(0,1,0)),front=normalize(pelvis*vec3(0,0,1));'+#10+
    ' float bend=clamp(dot(up,front),-.5,.9);'+#10+
    ' vec3 armAxis=normalize(mat3(bodyJoint(arm))*(side>0.0?agArmL:agArmR));'+#10+
    ' float lift=smoothstep(-.62,.68,dot(armAxis,up)),ax=abs(r.x);'+#10+
    ' vec2 sideBand=agRamp(.008,.170,ax),armhole=agRamp(1.21,1.42,r.y);'+#10+
    ' float sleeved=smoothstep(.73,1.0,agStyle.z);'+#10+
    { A sleeve pulls the side panel through the armhole after its ease is
      taken up. Skinning already moves the shoulder. Transfer the unserved
      draw to the lower panel, completing the displacement at its free hem. }
    ' float travel=mix(.014,.031,sleeved)*lift,upperPin=1.0-armhole.x;'+#10+
    ' float draw=travel*sideBand.x*upperPin;mat3 frame=mat3(skinMatrix);'+#10+
    ' vec3 gd=frame*(travel*vec3(side*sideBand.y*upperPin,-sideBand.x*armhole.y,0));'+#10+
    ' p.xyz+=up*(agStyle.x*draw);n=normalize(n-gd*(dot(n,up)/max(.40,1.0+dot(gd,up))));'+#10+
    ' float frontPanel=smoothstep(-.080,.035,r.z),compression=max(bend,0.0)*frontPanel;'+#10+
    ' float phase=clamp(1.8*uBodyProfile.y-1.3*uBodyProfile.x,-1.0,1.0);'+#10+
    ' float slack=agStyle.z*(1.0-.64*lift)*(1.0-.65*max(bend,0.0)*(1.0-frontPanel));'+#10+
    ' vec3 g=vec3(0);float h=0.0;float seam=smoothstep(.014,.075,ax);'+#10+
    ' agFold(r,vec3(side*.108,agStyle.y+.081+.013*phase,.005),vec3(12,13,6),'+#10+
    '   vec3(side*(27.0+23.0*lift),91,12),.8*side+phase,(.008+.006*compression)*slack*seam,h,g);'+#10+
    ' agFold(r,vec3(side*.139,1.258+.019*phase,-.035),vec3(13,9,7),'+#10+
    '   vec3(-side*62,60,side*17),1.1-side*.45+phase,(.004+.007*lift)*agStyle.z*seam,h,g);'+#10+
    ' agFold(r,vec3(0,agStyle.y+.056,.085),vec3(12,21,12),vec3(18,103,9),'+#10+
    '   .9+phase,(.0035+.008*compression)*slack,h,g);'+#10+
    ' vec3 grad=frame*g;p.xyz+=n*h*agStyle.x;n=normalize(n-grad+n*dot(grad,n));'+#10+'}';
  Eff.SetParts([VS]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;
end.
