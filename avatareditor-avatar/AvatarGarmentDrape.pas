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
  if not((Preset='tshirt')or(Preset='sweatshirt')or(Preset='tank_top')or(Preset='crop_top')or(Preset='shorts'))then Exit;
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
  if Preset='shorts' then begin Hem:=0.77;Ease:=-1 end;
  if Preset='sweatshirt'then begin Hem:=0.979;Ease:=1.25 end;
  Eff:=TEffectNode.Create('AvatarGarmentDrape');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  Eff.InternalCacheVertexAnimation:=True;
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agStyle',Vector3(Scale,Hem,Ease)));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agArmL',MaterialAxis(L,ElbowL)));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'agArmR',MaterialAxis(R,ElbowR)));
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;
  VS.Contents:=RiderBodyProfileGLSL+
    'attribute vec3 agRest;uniform vec3 agStyle,agArmL,agArmR;mat4 bodyJoint(int j);'+#10+
    '#ifndef GL_ES'+#10+'mat4 skinMatrix;'+#10+'#endif'+#10+DrapeBasis+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'+#10+
    ' vec3 r=agRest;float side=r.x<0.0?-1.0:1.0;int arm='+IntToStr(L)+';if(side<0.0)arm='+IntToStr(R)+';'+#10+
    ' mat3 chest=mat3(bodyJoint('+IntToStr(Chest)+')),pelvis=mat3(bodyJoint('+IntToStr(Hip)+'));'+#10+
    ' if(agStyle.z<0.){mat3 leg=mat3(skinMatrix);vec3 axis=normalize(leg*vec3(0,1,0));'+#10+
    ' float bend=clamp(dot(axis,normalize(pelvis*vec3(0,0,1))),-.8,.8);vec2 cuff=agRamp(.765,.85,r.y);'+#10+
    { In deep flexion the bare thigh and the cut panel use different
      deformation maps. Keep the hem on the thigh and allow a little
      extra room above the kneecap, without moving the joined seat. }
    ' float flex=1.-smoothstep(.17,.79,dot(axis,normalize(pelvis*vec3(0,1,0))));'+#10+
    ' float sleeve=flex*(1.-smoothstep(.778,.902,r.y))*smoothstep(.0001,.019,abs(r.x));'+#10+
    ' float frontPanel=smoothstep(-.082,.071,r.z);'+#10+
    ' vec3 fit=vec3(.13*(side*.118-r.x)+.008*side,-.060-.014*frontPanel,.006+.20*(.10-r.z));'+#10+
    ' p.xyz+=agStyle.x*sleeve*(leg*fit);'+#10+
    ' float a=side*r.x*45.+r.z*29.+bend*2.2;float h=(.0033+.0028*abs(bend))*(.55+.45*sin(a));'+#10+
    ' vec3 grad=leg*(vec3(side*45.,0.,29.)*(.45*(.0033+.0028*abs(bend))*cos(a)*(1.-cuff.x))-vec3(0.,h*cuff.y,0.));'+#10+
    ' p.xyz+=agStyle.x*(n*h*(1.-cuff.x)+axis*(.007*bend*(1.-cuff.x)));n=normalize(n-grad+n*dot(n,grad));return;}'+#10+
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
    '   vec3(-side*52.0,54.0,side*17.0),1.1-side*.45+phase,(.004+.010*lift)*agStyle.z*seam,h,g);'+#10+
    { Raising one arm takes up the shoulder ease diagonally. This longer
      fold remains legible on the coarse upper panel, including sleeveless tops. }
    ' agFold(r,vec3(side*.124,1.329+.016*phase,.052),vec3(10,15,9),'+#10+
    '   vec3(-side*40.0,57.0,15.0),.7+phase,(.002+.010*lift)*agStyle.z*seam,h,g);'+#10+
    ' agFold(r,vec3(0,agStyle.y+.056,.085),vec3(12,21,12),vec3(18,103,9),'+#10+
    '   .9+phase,(.0035+.008*compression)*slack,h,g);'+#10+
    ' vec3 grad=frame*g;p.xyz+=n*h*agStyle.x;n=normalize(n-grad+n*dot(grad,n));'+#10+
    { On a relaxed short sleeve the front panel bridges the fold between
      the chest and the shoulder. Limit the transferred skin crease here;
      the inner sleeve, back and freely raised arm retain their own normals. }
    ' float bridge=sleeved*(1.0-lift)*smoothstep(.10,.15,ax)*(1.0-smoothstep(.20,.245,ax));'+#10+
    ' bridge*=smoothstep(1.215,1.28,r.y)*(1.0-smoothstep(1.36,1.42,r.y))*smoothstep(-.016,.045,r.z);'+#10+
    ' vec3 panel=normalize(chest*vec3(side*.55,.12,1));float crease=1.0-smoothstep(.12,.78,dot(n,panel));'+#10+
    ' n=normalize(mix(n,panel,.54*bridge*crease));p.xyz+=panel*(.004*agStyle.x*bridge*crease);'+#10+'}';
  Eff.SetParts([VS]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;
end.
