{ Geometry in bicycle space. Each lamp shares a shape and a lighting
  effect with its own clamp, bridge and bezel at every detail level. }
unit BikeLamps;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes;

procedure AddBarLight(Parent:TTransformNode;const BarCenter:TVector3;Detail:Integer);
procedure AddSeatpostLight(Parent:TTransformNode;const Top,Bottom:TVector3;Detail:Integer);

implementation
uses Math, CastleRenderOptions, X3DFields, SceneDaylight, CastleEffectSharing;

const
  LampVS =
    'uniform vec3 bl_axis;varying vec3 bl_p;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){bl_p=p.xyz*bl_axis;}'#10;
  LampFS = SCREEN_EMISSION_GLSL+
    'uniform vec3 lamp_color;uniform vec4 rz_daylight;uniform bool castle_ScreenEmission;'#10+
    'varying vec3 bl_p;'#10+
    'void PLUG_fragment_end(inout vec4 c){'#10+
    ' float lens=smoothstep(.00005,.00035,bl_p.x);'#10+
    ' float r=dot(bl_p.yz,bl_p.yz);'#10+
    ' float led=1.-smoothstep(.06,.68,r);'#10+
    ' float daylight=1.-.85*rz_daylight.y;'#10+
    ' vec3 rim=mix(vec3(.048,.053,.064),vec3(.20,.22,.24),smoothstep(.62,.95,r));'#10+
    ' float fore=step(.5,lamp_color.g);'#10+
    ' float width=max(.002,max(fwidth(bl_p.y),fwidth(bl_p.z)));'#10+
    ' float nearWeight=1.-smoothstep(.08,.26,width);'#10+
    ' float u=bl_p.x;'#10+
    ' vec2 p=bl_p.zy;'#10+
    ' vec3 housing=mix(vec3(.058,.062,.071),rim,smoothstep(-.005,-.003,u));'#10+
    ' float band=1.-smoothstep(.00035,.00115,abs(u+.009));'#10+
    ' float switchEdge=length(vec2((u+.033)*200.,p.x*3.1));'#10+
    ' float button=fore*smoothstep(.86,.95,p.y)*(1.-smoothstep(.91,1.,switchEdge));'#10+
    ' housing*=1.-nearWeight*(.52*band+.66*button);'#10+
    ' c.rgb+=daylight*housing;'#10+
    ' // Front reflector, light shield and inset emitter. The rear lens is a'#10+
    ' // vertical strip of three chips under one red microprism cover.'#10+
    ' float radial=length(p);'#10+
    ' float bright=.5+.4*smoothstep(-.56,.38,-p.y)+.11*p.x;'#10+
    ' float bowl=smoothstep(.255,.34,radial)*(1.-smoothstep(.66,.735,radial));'#10+
    ' float ring=1.-smoothstep(.012,.036+width,abs(radial-.72));'#10+
    ' float chip=1.-smoothstep(.084,.135+width,max(abs(p.x),abs(p.y)));'#10+
    ' vec3 front=vec3(.053,.06,.073)+vec3(.47,.52,.57)*(bright*bowl+.72*ring)'#10+
    '    +lamp_color*(.15*(1.-smoothstep(.14,.20,radial))+.55*chip);'#10+
    ' float facet=(1.-smoothstep(.02,.07,width))*(.5+.5*cos(radial*138.));'#10+
    ' front*=1.-.13*facet*bowl;'#10+
    ' vec2 cell=vec2(p.x,p.y-.415*clamp(floor(p.y/.415+.5),-1.,1.));'#10+
    ' float diode=1.-smoothstep(.08,.19+width,length(cell));'#10+
    ' vec3 rear=lamp_color*(.25+.39*diode+.14*ring+.088*facet)+vec3(.033,.014,.021);'#10+
    ' float arc=length((p-vec2(-.21,.244))*vec2(.88,1.34));'#10+
    ' float gleam=(1.-smoothstep(.018,.075+width,abs(arc-.44)))*smoothstep(.14,.46,p.y-.52*p.x);'#10+
    ' vec3 lensTint=mix(rear,front,fore)+vec3(.36,.43,.48)*gleam;'#10+
    ' vec3 simple=lamp_color*(.16+.25*led+.12*smoothstep(.38,.60,r));'#10+
    ' vec3 glass=daylight*mix(simple,lensTint,nearWeight);'#10+
    ' vec3 onColor=lamp_color*(.74+.26*led)+vec3(.23)*led;'#10+
    ' vec3 stopLens=lamp_color*(.61+.56*diode+.095*led)+vec3(.11,.255,.18)*diode;'#10+
    ' onColor=mix(onColor,stopLens,nearWeight*(1.-fore))+.08*gleam*nearWeight;'#10+
    ' c.rgb=mix(c.rgb,mix(glass+c.rgb*.44,onColor,rz_daylight.z),lens);'#10+
    ' if(castle_ScreenEmission)c.a=rzPackLight(lens*rz_daylight.z);'#10+
    '}'#10;

procedure BuildLight(Parent:TTransformNode;const Clamp,TubeAxis:TVector3;Front:Boolean;Detail:Integer);
var
  Mount:TTransformNode;
  Shape:TShapeNode;
  Mesh:TIndexedFaceSetNode;
  Coord:TCoordinateNode;
  App:TAppearanceNode;
  Mat:TMaterialNode;
  Eff:TEffectNode;
  VS,FS:TEffectPartNode;
  Aim,Up,Side,LocalClamp,Lug,Color:TVector3;
  Seg,Last:Integer;
  H,W,Body:Single;

  function Ring(const Center,U,V:TVector3):Integer;
  var I:Integer;A:Single;
  begin
    Result:=Coord.FdPoint.Count;
    for I:=0 to Seg-1 do begin
      A:=I*(2*Pi/Seg);
      Coord.FdPoint.Items.Add(Center+U*Cos(A)+V*Sin(A));
    end;
  end;

  procedure Index(V:Integer);
  begin Mesh.FdCoordIndex.Items.Add(V) end;

  procedure Connect(A,B:Integer);
  var I,J:Integer;
  begin
    for I:=0 to Seg-1 do begin
      J:=(I+1) mod Seg;
      Index(A+I);Index(A+J);Index(B+J);Index(B+I);Index(-1);
    end;
  end;

  procedure CloseRing(A:Integer;Start:Boolean);
  var I:Integer;
  begin
    for I:=0 to Seg-1 do
      if Start then Index(A+Seg-1-I) else Index(A+I);
    Index(-1);
  end;

  procedure Bracket(const A,B:TVector3;Radius:Single);
  var Axis,U,V:TVector3;I,J:Integer;
  begin
    Axis:=(B-A).Normalize;
    if Abs(Axis.Z)<0.9 then U:=Vector3(0,0,1) else U:=Vector3(1,0,0);
    V:=TVector3.CrossProduct(Axis,U).Normalize*Radius;
    U:=TVector3.CrossProduct(V,Axis);
    I:=Ring(A,U,V);J:=Ring(B,U,V);
    CloseRing(I,True);Connect(I,J);CloseRing(J,False);
  end;

  procedure Section(X,K:Single);
  var Next:Integer;
  begin
    Next:=Ring(Aim*X,Up*(H*K),Side*(W*K));
    if Last<0 then CloseRing(Next,True) else Connect(Last,Next);
    Last:=Next;
  end;
begin
  if Parent=nil then Exit;
  Seg:=6+2*EnsureRange(Detail,0,3);
  if Detail>=2 then Seg:=Seg+4;
  Up:=Vector3(0,1,0);
  if Front then begin
    Aim:=Vector3(1,0,0);
    H:=0.016;W:=0.020;Body:=0.062;
    LocalClamp:=Vector3(-0.057,-0.035,0);
    Color:=Vector3(1,0.93,0.75);
  end else begin
    Aim:=Vector3(-1,0,0);
    H:=0.025;W:=0.014;Body:=0.023;
    LocalClamp:=Vector3(0.048,0,0);
    Color:=Vector3(1,0.048,0.012);
  end;
  Side:=TVector3.CrossProduct(Aim,Up);
  Mount:=TTransformNode.Create;Parent.AddChildren(Mount);
  if Front then Mount.X3DName:='HeadlampLens' else Mount.X3DName:='TailLampLens';
  Mount.Translation:=Clamp-LocalClamp;
  Shape:=TShapeNode.Create;Mount.AddChildren(Shape);
  Mesh:=TIndexedFaceSetNode.Create;Shape.Geometry:=Mesh;
  Coord:=TCoordinateNode.Create;Mesh.Coord:=Coord;
  Mesh.CreaseAngle:=1.15;
  Bracket(LocalClamp-TubeAxis*0.009,LocalClamp+TubeAxis*0.009,0.019);
  if Front then Lug:=Vector3(-0.041,-0.010,0) else Lug:=Vector3(0.017,0,0);
  Bracket(LocalClamp,Lug,0.009);

  { Axial zero is the bezel face. Only the curved insert in front
    receives lamp emission, including when seen in profile. }
  Last:=-1;
  Section(-Body,0.76);Section(-Body+0.004,0.94);
  Section(-0.004,1.0);Section(0,0.95);Section(0,0.82);
  Section(0.001,0.82);Section(0.005,0.69);Section(0.0065,0.33);
  CloseRing(Last,False);
  App:=TAppearanceNode.Create;Shape.Appearance:=App;
  Mat:=TMaterialNode.Create;App.Material:=Mat;
  Mat.DiffuseColor:=Vector3(0.105,0.110,0.125);
  Mat.SpecularColor:=Vector3(0.30,0.32,0.34);Mat.Shininess:=0.38;
  Eff:=TEffectNode.Create;App.FdEffects.Add(Eff);Eff.Language:=slGLSL;
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'bl_axis',Vector3(Aim.X,1/H,1/W)));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'lamp_color',Color));
  BindDaylight(Eff);
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;VS.Contents:=LampVS;
  FS:=TEffectPartNode.Create;FS.ShaderType:=stFragment;FS.Contents:=LampFS;
  Eff.SetParts([VS,FS]);ShareEffectProgram(Eff);
end;

procedure AddBarLight(Parent:TTransformNode;const BarCenter:TVector3;Detail:Integer);
begin
  BuildLight(Parent,BarCenter+Vector3(0,0,0.042),Vector3(0,0,1),True,Detail);
end;

procedure AddSeatpostLight(Parent:TTransformNode;const Top,Bottom:TVector3;Detail:Integer);
var Axis:TVector3;LengthM:Single;
begin
  Axis:=Top-Bottom;LengthM:=Axis.Length;
  if LengthM<0.0001 then Exit;
  Axis:=Axis/LengthM;
  BuildLight(Parent,Top-Axis*Min(0.063,LengthM*0.6),Axis,False,Detail);
end;

end.
