unit AvatarGarmentDrape;
{$mode objfpc}{$H+}
interface
uses X3DNodes,TripoRig;
procedure ApplyGarmentDrape(Shape:TShapeNode;Rig:TTripoRig;const Preset:string;Scale:Single);
implementation
uses SysUtils,CastleVectors,X3DFields,CastleRenderOptions,RiderShaderSharing,AvatarWardrobeGeometry;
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
  I,L,R,ElbowL,ElbowR,Chest,Hip,ThighL,ThighR:Integer;Hem,Ease:Single;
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
  ThighL:=Rig.JointIndexByName('L_Thigh');ThighR:=Rig.JointIndexByName('R_Thigh');
  if (ThighL<0)or(ThighR<0)then begin
    if Preset='shorts' then Exit;
    ThighL:=Hip;ThighR:=Hip;
  end;
  Coord:=TCoordinateNode(Geo.Coord);
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='agRest';Attr.NumComponents:=3;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I]/Scale;Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
  end;
  Geo.FdAttrib.Add(Attr);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='AvatarGarmentDrape'then Exit;
  Hem:=TankHem;Ease:=1;
  if Preset='crop_top'then begin Hem:=CropHem;Ease:=0.53 end;
  if Preset='tank_top'then Ease:=0.66;
  if Preset='tshirt'then Hem:=ShirtHem;
  if Preset='shorts' then begin Hem:=ShortsHem;Ease:=-1 end;
  if Preset='sweatshirt'then begin Hem:=SweatshirtHem;Ease:=1.25 end;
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
    ' float bend=clamp(dot(axis,normalize(pelvis*vec3(0,0,1))),-.8,.8);vec2 cuff=agRamp(agStyle.y,agStyle.y+.098,r.y);'+#10+
    { Read flexion from the thigh, independently of the pelvis weights
      on the cloth. Both sides contribute at the centre seam in a squat. }
    ' if(r.y>.746&&r.y<.996&&r.z>-.080){'+#10+
    '  vec3 right=normalize(bodyJoint('+IntToStr(ThighR)+')[1].xyz);'+#10+
    '  vec3 left=normalize(bodyJoint('+IntToStr(ThighL)+')[1].xyz);'+#10+
    '  vec3 thigh=side>0.?left:right,forward=normalize(pelvis[2]),hipUp=normalize(pelvis[1]);'+#10+
    '  vec2 cs=vec2(dot(right,hipUp),dot(left,hipUp));'+#10+
    '  vec2 deep=1.-smoothstep(vec2(-.47),vec2(.42),cs);'+#10+
    '  float folded=mix(.5*(deep.x+deep.y),side>0.?deep.y:deep.x,smoothstep(0.,.048,abs(r.x)));'+#10+
    { Draw the compressed panel into the lap on a deep bend. }
    '  if(folded>0.){'+#10+
    '   float press=smoothstep(-.032,.065,r.z)*smoothstep(-.026,.050,abs(r.x))*folded;'+#10+
    '   float gather=smoothstep(.746,.843,r.y)*(1.-smoothstep(.877,.969,r.y));'+#10+
    '   float lap=smoothstep(.754,.821,r.y)*(1.-smoothstep(.849,.94,r.y));'+#10+
    '   p.xyz+=agStyle.x*press*(.021*lap*forward-.083*gather*leg[2]);'+#10+
    '   float seam=smoothstep(.752,.776,r.y)*(1.-smoothstep(.792,.820,r.y))*(1.-smoothstep(.0,.019,abs(r.x)));'+#10+
    '   p.xyz+=agStyle.x*.027*folded*seam*smoothstep(-.080,-.005,r.z)*forward; }'+#10+
    { Bridge the hip crease during a stride. Fade out at the waistband
      and cuff, and tilt the normals by the slope of that same surface. }
    '  float flex=smoothstep(.04,.55,-dot(thigh,forward))*smoothstep(-.02,.58,side>0.?cs.y:cs.x);'+#10+
    '  vec2 lo=agRamp(.782,.905,r.y),hi=agRamp(.909,.996,r.y),outside=agRamp(.003,.084,abs(r.x));'+#10+
    '  vec2 bias=agRamp(-.027,.073,r.z),panel=vec2(lo.x*(1.-hi.x),lo.y*(1.-hi.x)-lo.x*hi.y);'+#10+
    '  float room=.023*flex;vec3 grad=leg*vec3(side*outside.y*bias.x*panel.x,outside.x*bias.x*panel.y,outside.x*bias.y*panel.x);'+#10+
    '  p.xyz+=agStyle.x*room*(outside.x*bias.x*panel.x)*forward;'+#10+
    '  n=normalize(n-(room*dot(n,forward))*(grad-n*dot(n,grad)));}'+#10+
    ' float a=side*r.x*45.+r.z*29.+bend*2.2,amplitude=.0015+.0018*abs(bend);float h=amplitude*(.55+.45*sin(a));'+#10+
    { Cloth gathers diagonally on the advancing thigh. Keep the centre
      and hem fixed, so the two legs can move independently. }
    ' vec3 g=vec3(0);float liftFold=0.;float panel=smoothstep(.011,.063,abs(r.x))*smoothstep(.759,.826,r.y);'+#10+
    ' float shift=.015*uBodyProfile.x+.012*bend;'+#10+
    ' agFold(r,vec3(side*.108,.847+shift,.091),vec3(14.,17.,12.),vec3(-side*36.,82.,11.),'+#10+
    '   .53*side+bend*1.35,panel*(.0011+.0032*abs(bend)),liftFold,g);'+#10+
    ' p.xyz+=agStyle.x*n*liftFold;'+#10+
    ' vec3 grad=leg*(g+vec3(side*45.,0.,29.)*(.45*amplitude*cos(a)*(1.-cuff.x))-vec3(0.,h*cuff.y,0.));'+#10+
    ' p.xyz+=agStyle.x*(n*h*(1.-cuff.x)+axis*((.006*bend+.008*smoothstep(.138,.186,abs(r.x))-.003)*(1.-cuff.x)));n=normalize(n-grad+n*dot(n,grad));return;}'+#10+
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
    { Relative rotation between the pelvis and ribcage moves the crest
      along the waist. The compressed side carries more material as
      weight transfers onto the stance leg. Work in bind metres. }
    ' vec3 across=normalize(pelvis[0]);'+#10+
    ' float twist=clamp(dot(normalize(chest[2]),across),-.34,.34);'+#10+
    ' float roll=clamp(dot(up,across),-.19,.19);'+#10+
    ' float bias=side*(roll+.44*frontPanel*twist);'+#10+
    ' float bunching=smoothstep(-.133,.138,bias);'+#10+
    ' float nearBelt=agStyle.y+.078+.014*phase-.07*bias;'+#10+
    ' agFold(r,vec3(side*.113,nearBelt,.032),vec3(9,15,7),'+#10+
    '   vec3(side*(34.+18.*lift),83.,12.),.36*side+phase+5.7*bias,'+#10+
    '   (.0024+.0048*bunching+.004*compression)*slack*seam,h,g);'+#10+
    ' agFold(r,vec3(side*.127,nearBelt+.076,.033),vec3(10,11,7),'+#10+
    '   vec3(-side*(20.+18.*bunching),63.,19.),.64+2.7*bias,'+#10+
    '   (.0018+.0037*bunching)*slack*seam,h,g);'+#10+
    ' agFold(r,vec3(side*.139,1.258+.019*phase,-.035),vec3(13,9,7),'+#10+
    '   vec3(-side*52.0,54.0,side*17.0),1.1-side*.45+phase,(.003+.007*lift)*agStyle.z*seam,h,g);'+#10+
    { Raising one arm takes up the shoulder ease diagonally. This longer
      fold remains legible on the coarse upper panel, including sleeveless tops. }
    ' agFold(r,vec3(side*.124,1.329+.016*phase,.052),vec3(10,15,9),'+#10+
    '   vec3(-side*40.0,57.0,15.0),.7+phase,(.0018+.008*lift)*agStyle.z*seam,h,g);'+#10+
    ' agFold(r,vec3(0,agStyle.y+.056,.085),vec3(12,21,12),vec3(-11.+97.*twist,86.,-16.),'+#10+
    '   .9+phase+twist*2.7,(.0024+.007*compression)*slack,h,g);'+#10+
    { As the thighs meet the abdomen they push up the front tail.
      The compressed length gathers across the abdomen. A cropped
      top and the back panel remain free. }
    ' if(agStyle.y<1.10&&r.y<1.304&&r.z>-.07&&ax<.19){'+#10+
    '  vec3 hips=normalize(pelvis[1]);'+#10+
    '  vec3 thighs=normalize(bodyJoint('+IntToStr(ThighL)+')[1].xyz)+normalize(bodyJoint('+IntToStr(ThighR)+')[1].xyz);'+#10+
    '  float sit=(1.-smoothstep(-.43,.28,.5*dot(hips,thighs)))*smoothstep(-.07,.041,r.z)*(1.-smoothstep(.096,.19,ax));'+#10+
    '  vec2 tail=agRamp(1.001,1.30,r.y);float u=1.-tail.x;'+#10+
    '  vec3 drawAxis=normalize(up+hips);'+#10+
    '  p.xyz+=agStyle.x*sit*u*(.010*drawAxis-.002*front);'+#10+
    '  vec3 panel=vec3(r.x,r.y+.009*sin(25.*r.x+1.1)+.46*r.x*r.x,r.z);'+#10+
    '  agFold(panel,vec3(-.034,1.075,.088),vec3(7,12,10),vec3(8.,137.,-13.),phase,.006*sit*u,h,g);'+#10+
    '  agFold(panel,vec3(.045,1.168,.085),vec3(6,9,10),vec3(-16.,109.,-8.),1.4*twist,.009*sit*u,h,g);'+#10+
    '  agFold(panel,vec3(-.085,1.21,.062),vec3(12,9,11),vec3(39.,92.,-13.),.7,.007*sit*u,h,g);'+#10+
    '  g.x+=g.y*(.225*cos(25.*r.x+1.1)+.92*r.x)*sit;'+#10+
    '  g.y*=1.+.38*sit*u; }'+#10+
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
