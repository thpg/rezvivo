{ Detachable water bottle. All positions are in metres in the bike's
  axle-centred coordinate system (+X forward, +Y up, +Z rider's right).
  Mesh origins and mounting faces match tools/build-bike-hydration.py. }
unit BikeHydration;

{$mode objfpc}{$H+}

interface

uses Math, CastleVectors, X3DNodes;

const
  BottleHeight = 0.185;
  BottleGripHeight = 0.112;
  { The lower bolt is measured along the down tube from the crank axis.
    Model +Y runs from the bottle floor to the valve. }
  { Locate the bolt pair 32 mm farther down than a straight side loader.
    The bottle still rests at 180 mm. The upright ends below the pinky. }
  BottleMountOffset = 0.032;
  BottleLowerBolt = 0.200-BottleMountOffset;
  BottleFloorToBolt = 0.020-BottleMountOffset;
  BottleBoltPitch = 0.064;
  BottleBaseStation = BottleLowerBolt-BottleFloorToBolt;
  BottleMountPlane = 0.053; { 37 mm radius + 14.5 mm gap + 1.5 mm boss insertion }
  BottleBossInset = 0.0015;
  BottleLift = 0.007; { axial travel before withdrawal to the right }

type
  TBottlePart = (bpWaterBottle, bpBottleCage);
  TBottleTransform = record
    Base, Axis: TVector3;
    Rotation: TVector4;
  end;

  TBottleFixture = record
    Valid: Boolean;
    Home: TBottleTransform;
    Tilt: Single;
  end;

function BottleTransform(const Base: TVector3; Tilt, Bank: Single): TBottleTransform;
function FitBottle(const BB, DownEnd, TopSeat, TopHead: TVector3;
  DownDepth, TopDepth, MinBase: Single): TBottleFixture;
{ Detached model with the same finish and distance levels as the mounted
  version. Add the returned node to a scene, or free it if unused. }
function LoadBottlePart(Part: TBottlePart; const T: TBottleTransform): TTransformNode;
function AttachBottle(Parent: TTransformNode;
  const Fit: TBottleFixture): TTransformNode;

implementation

uses BikeGfxUtil, CastleRenderOptions, CastleEffectSharing, SceneDaylight;

function BottleTransform(const Base: TVector3; Tilt, Bank: Single): TBottleTransform;
var
  ST,CT,SB,CB,L: Single;
  V: TVector3;
begin
  Result.Base:=Base;
  SinCos(Tilt,ST,CT);
  SinCos(Bank,SB,CB);
  Result.Axis:=Vector3(ST*CB,CT*CB,SB);
  { Rz(-tilt) Rx(bank). Keep the label from rolling as the bottle
    passes vertical while moving from the cage to the mouth. }
  SinCos(-0.5*Tilt,ST,CT);
  SinCos(0.5*Bank,SB,CB);
  V:=Vector3(CT*SB,ST*SB,ST*CB);
  L:=V.Length;
  if L<1e-7 then Result.Rotation:=Vector4(0,0,1,0)
  else Result.Rotation:=Vector4(V.X/L,V.Y/L,V.Z/L,2*ArcTan2(L,CT*CB));
end;

function FitBottle(const BB, DownEnd, TopSeat, TopHead: TVector3;
  DownDepth, TopDepth, MinBase: Single): TBottleFixture;
const
  Margin = 0.006;
var
  A,N,T,P: TVector3;
  L,Span,D,H,Along,Across: Single;
begin
  Result:=Default(TBottleFixture);
  A:=DownEnd-BB;
  L:=A.Length;
  if (L<0.37) or (A.X<=0) or (A.Y<=0) or (TopHead.X<=TopSeat.X) then Exit;
  A:=A/L;
  N:=Vector3(-A.Y,A.X,0);
  T:=Vector3(TopSeat.Y-TopHead.Y,TopHead.X-TopSeat.X,0).Normalize;
  { Embed just the ends of the two screw bosses in the down tube. }
  P:=BB+N*(DownDepth+BottleMountPlane-BottleBossInset);
  H:=TVector3.DotProduct(TopHead-P,T)-TopDepth-Margin;
  Along:=TVector3.DotProduct(A,T);
  Across:=Abs(TVector3.DotProduct(N,T));
  Span:=Min(Max(BottleBaseStation,MinBase),L-BottleHeight-BottleLift-Margin);
  if Along>0.001 then begin
    { Check both the narrow nozzle and the wider shoulder of the lid.
      The top tube can slope strongly on a compact/step-through frame. }
    D:=Min((H-0.035*Across)/Along-0.162,(H-0.011*Across)/Along-BottleHeight);
    Span:=Min(Span,D-BottleLift);
  end else if H<0.040 then Exit;
  if Span<MinBase then Exit;
  Result.Tilt:=ArcTan2(A.X,A.Y);
  Result.Home:=BottleTransform(P+A*Span,Result.Tilt,0);
  Result.Valid:=True;
end;

{ The host supplies directional lights to GLB materials. Scatter daylight
  through the frosted shell and retain the actual vertex colours on the
  shaded side. A single shared program covers both LODs and the cage. }
type
  TBottleFinish = class
    Effect: TEffectNode;
    function Load(Kind: TBottlePart; const T: TBottleTransform): TTransformNode;
    procedure Apply(Node: TX3DNode);
  end;

procedure TBottleFinish.Apply(Node: TX3DNode);
const
  { The liquid surface stays horizontal in the world. Interpolate one
    signed height through the shell instead of drawing a second cylinder.
    The slight headroom above the mid-plane follows the projected span. }
  Vertex =
    '#ifndef GL_ES'#10+
    'uniform mat3 castle_NormalMatrix;'#10+
    'attribute vec4 castle_Vertex;'#10+
    '#endif'#10+
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'varying float bottleHeight;'#10+
    'void PLUG_vertex_eye_space(const vec4 v,const vec3 n){'#10+
    ' vec3 axis=direction_eye_to_world_space(castle_NormalMatrix[1]);'#10+
    ' vec3 p=castle_NormalMatrix*(castle_Vertex.xyz-vec3(0.,.071,0.));'#10+
    ' bottleHeight=direction_eye_to_world_space(p).y-(.005+.008*abs(axis.y));'#10+
    '}'#10;
  Fragment =
    'uniform vec4 rz_daylight;'#10+
    'varying float bottleHeight;'#10+
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'vec3 bottle_base=vec3(0.0);'#10+
    'void PLUG_main_texture_apply(inout vec4 c, const vec3 n){bottle_base=c.rgb;}'#10+
    'void PLUG_lighting_apply(inout vec4 c, const vec4 v, const vec3 n){'#10+
    ' vec3 sky=mix(vec3(.86,.95,1.),vec3(1.,.79,.61),rz_daylight.x);'#10+
    ' sky=mix(sky,vec3(.039,.071,.133),rz_daylight.y);'#10+
    ' float top=direction_eye_to_world_space(n).y*.5+.5;'#10+
    ' float rim=1.-clamp(abs(dot(n,normalize(v.xyz))),0.,1.);'#10+
    ' float shell=1.-step(.99,c.a);'#10+
    ' vec3 fill=(.11+.17*top+.13*shell)*bottle_base;'#10+
    ' c.rgb+=sky*(fill+(.033+.095*shell)*rim*rim);'#10+
    ' if(shell>.5){'#10+
    '   float level=1.-smoothstep(-.0014,.0014,bottleHeight);'#10+
    '   float edge=1.-smoothstep(.00035,.0016,abs(bottleHeight));'#10+
    '   c.rgb*=mix(vec3(1.09,1.05,1.),vec3(.76,.94,.99),level);'#10+
    '   c.rgb+=sky*(vec3(.0,.034,.052)*level+vec3(.14,.20,.21)*edge);'#10+
    '   c.a=clamp(c.a+.11*level-.055+.13*edge,0.,1.);'#10+
    '   c.a+=(1.-c.a)*rim*rim;'#10+
    ' }'#10+
    '}'#10;
var VPart,Part: TEffectPartNode;
begin
  if TShapeNode(Node).Appearance=nil then Exit;
  if Effect=nil then begin
    Effect:=TEffectNode.Create;
    Effect.Language:=slGLSL;
    Effect.X3DName:='BikeBottleFinish';
    Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
    BindDaylight(Effect);
    VPart:=TEffectPartNode.Create;
    VPart.ShaderType:=stVertex;
    VPart.Contents:=Vertex;
    Part:=TEffectPartNode.Create;
    Part.ShaderType:=stFragment;
    Part.Contents:=Fragment;
    Effect.SetParts([VPart,Part]);
    ShareEffectProgram(Effect);
  end;
  TShapeNode(Node).Appearance.FdEffects.Add(Effect);
end;

function TBottleFinish.Load(Kind: TBottlePart; const T: TBottleTransform): TTransformNode;
const Names: array[TBottlePart] of string = ('water-bottle','bottle-cage');
var
  Full,Low: TX3DRootNode;
  Levels: TLODNode;
  URL,Part: string;
begin
  Part:=Names[Kind];
  Result:=nil;
  Full:=LoadModelNode('bike/'+Part+'.glb','[Bottle] ',Part,URL);
  if Full=nil then Exit;
  Low:=LoadModelNode('bike/'+Part+'-low.glb','[Bottle] ',Part,URL);
  Levels:=TLODNode.Create;
  Levels.AddChildren(Full);
  if Low<>nil then begin
    Levels.FdRange.Items.Add(6);
    Levels.AddChildren(Low);
  end;
  Levels.FdRange.Items.Add(28);
  Levels.AddChildren(TGroupNode.Create);
  Result:=TTransformNode.Create;
  Result.X3DName:=Part;
  Result.Translation:=T.Base;
  Result.Rotation:=T.Rotation;
  Result.AddChildren(Levels);
  Result.EnumerateNodes(TShapeNode,@Apply,False);
end;

function LoadBottlePart(Part: TBottlePart; const T: TBottleTransform): TTransformNode;
var Finish: TBottleFinish;
begin
  Finish:=TBottleFinish.Create;
  try
    Result:=Finish.Load(Part,T);
  finally
    Finish.Free;
  end;
end;

function AttachBottle(Parent: TTransformNode;
  const Fit: TBottleFixture): TTransformNode;
var Cage: TTransformNode; Finish: TBottleFinish;
begin
  Result:=nil;
  if not Fit.Valid then Exit;
  { Both nodes live in the regular bike frame subtree with one material
    effect. Only the bottle transform changes while drinking. }
  Finish:=TBottleFinish.Create;
  try
    Cage:=Finish.Load(bpBottleCage,Fit.Home);
    if Cage=nil then Exit;
    Result:=Finish.Load(bpWaterBottle,Fit.Home);
    if Result=nil then begin Cage.Free; Exit; end;
  finally
    Finish.Free;
  end;
  Parent.AddChildren(Cage);
  Parent.AddChildren(Result);
end;

end.
