unit GameBrakeBatteries;

{$mode objfpc}{$H+}

interface

uses Classes, CastleScene, CastleViewport, X3DNodes, X3DFields,
  GameLocalRiderRuntime;

type
  { One scene and one immutable cell mesh for the entire local group. }
  TBrakeBatteries = class(TCastleScene)
  private type
    TCell = record
      Switch: TSwitchNode;
      Mount: TTransformNode;
      Energy: TSFVec3f;
    end;
  private
    FCells: array of TCell;
  public
    constructor CreateForRiders(AOwner:TComponent; RiderCount:Integer);
    procedure WarmUp(View:TCastleViewport);
    procedure Present(View:TCastleViewport; const Riders:array of TLocalRiderRuntime;
      Enabled:Boolean);
  end;

implementation

uses Math, CastleVectors, CastleTransform, CastleRenderOptions, CastleEffectSharing,
  BikeParametric, BikePedalCatamaran, SceneDaylight, GameBrakeBatteryState;

const
  CellVS =
    'varying vec3 cellPos;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){cellPos=p.xyz;}'#10;
  CellFS = SCREEN_EMISSION_GLSL+
    'varying vec3 cellPos;'#10+
    'uniform vec3 cellEnergy;'#10+
    'uniform bool castle_ScreenEmission;'#10+
    ''#10+
    'float cellBar(vec2 p, vec2 h, float aa) {'#10+
    '    return 1.-smoothstep(-aa,aa,max(abs(p.x)-h.x,abs(p.y)-h.y));'#10+
    '}'#10+
    ''#10+
    'void PLUG_fragment_end(inout vec4 c) {'#10+
    '    float x=cellPos.x;'#10+
    '    float y=cellPos.y;'#10+
    '    float fw=max(.0003,fwidth(y));'#10+
    '    float aa=max(.004,.56*fwidth(x));'#10+
    '    float nx=x/max(.15,length(cellPos.xz));'#10+
    '    float coat=.40+.56*sqrt(max(0.,1.-nx*nx))-.14*nx;'#10+
    '    float shin=1.-smoothstep(.015,.205+aa,abs(nx+.46));'#10+
    '    float rim=1.-smoothstep(.01,.12+aa,abs(nx-.76));'#10+
    '    vec3 nickel=vec3(.69,.78,.85)*coat+vec3(.41*shin+.23*rim);'#10+
    '    vec3 ink=vec3(.032,.070,.116);'#10+
    '    vec3 sleeve=ink*coat+vec3(.025,.037,.046)*shin;'#10+
    '    vec3 copper=vec3(.95,.47,.16)*coat+vec3(1.,.84,.49)*(.42*shin+.26*rim);'#10+
    '    float face=smoothstep(.15,.55,cellPos.z);'#10+
    '    float glow=0.;'#10+
    '    vec3 paint;'#10+
    '    if(y>.927 || y<.033) {'#10+
    '        float r=length(cellPos.xz);'#10+
    '        paint=nickel;'#10+
    '        if(y>.927 && y<.955 && r<.89) paint=sleeve;'#10+
    '        if(y>.974 || y<.003) paint=mix(nickel,vec3(.95,.98,1.),.48);'#10+
    '        if(y>.944 && y<.961) paint*=.72;'#10+
    '    } else if(y>.764) {'#10+
    '        paint=copper;'#10+
    '        vec2 p=vec2(x,(y-.838)*7.0);'#10+
    '        float plus=max(cellBar(p,vec2(.36,.082),aa),cellBar(p,vec2(.082,.36),aa));'#10+
    '        paint=mix(paint,ink,plus*face);'#10+
    '        paint=mix(paint,nickel,1.-smoothstep(.002,.006+fw,abs(y-.913)));'#10+
    '    } else if(y<.132) {'#10+
    '        paint=sleeve;'#10+
    '        float minus=cellBar(vec2(x,(y-.082)*7.0),vec2(.32,.078),aa);'#10+
    '        paint=mix(paint,vec3(.92,.97,1.),minus*face);'#10+
    '    } else {'#10+
    '        // The entire circumference shows the level, including the far side.'#10+
    '        float t=clamp((y-.15)/.596,0.,1.);'#10+
    '        float level=max(.027,cellEnergy.x);'#10+
    '        float flow=cellEnergy.y;'#10+
    '        float w=clamp(fw*1.1,.002,.07);'#10+
    '        float liquid=1.-smoothstep(level-w,level+w,t);'#10+
    '        vec3 charge=mix(vec3(.015,.63,.95),vec3(.02,.99,.86),t);'#10+
    '        vec3 power=mix(charge,vec3(.45,1.,.24),max(0.,-flow)*.88);'#10+
    '        vec3 glass=vec3(.065,.15,.235)*coat;'#10+
    '        paint=mix(glass,power*(.66+.36*coat),liquid);'#10+
    '        // A pair of travelling chevrons follows the actual direction of work.'#10+
    '        float s=fract(t-.5-cellEnergy.z+sign(flow)*.134*abs(nx));'#10+
    '        float a=abs(s-.5);'#10+
    '        float moving=abs(flow)*(1.-smoothstep(.57,.84,abs(nx)));'#10+
    '        float pulse=moving*((1.-smoothstep(.005,.042+w,a))+'#10+
    '                         .65*(1.-smoothstep(.005,.036+w,abs(s-.377))));'#10+
    '        paint=mix(paint,mix(power,vec3(1.),.84),min(pulse,1.));'#10+
    '        float edge=1.-smoothstep(.009,.028+w,abs(t-level));'#10+
    '        paint=mix(paint,vec3(.87,1.,1.),edge*.93);'#10+
    '        float tick=1.-smoothstep(.006,.013+w,abs(fract(t*4.+.5)-.5)*.25);'#10+
    '        float ticks=tick*smoothstep(.46,.59,abs(nx))*(1.-smoothstep(.78,.89,abs(nx)));'#10+
    '        paint=mix(paint,vec3(.89,.99,1.),.84*ticks);'#10+
    '        paint+=vec3(.132,.169,.18)*(shin*.91+rim*.58);'#10+
    '        paint=mix(paint,sleeve,smoothstep(.82,.99,abs(nx)));'#10+
    '        float seal=smoothstep(.736,.754,y)+(1.-smoothstep(.14,.155,y));'#10+
    '        paint=mix(paint,sleeve,seal);'#10+
    '        glow=(.76*liquid+.45*pulse+.26*edge)*(1.-seal);'#10+
    '    }'#10+
    '    c.rgb=paint;'#10+
    '    if(castle_ScreenEmission)c.a=rzPackLight(.48+.48*min(1.,glow));'#10+
    '}'#10;

{ Turn a rolled steel base, sleeve, crimped shoulder, insulator and positive
  button. Heights are fractions of the overall length, not of the sleeve. }
function CellGeometry:TIndexedTriangleSetNode;
const
  Segments=24;
  Heights:array[0..12] of Single=(0,0.009,0.027,0.035,0.919,0.929,0.938,0.942,0.942,0.949,0.949,0.990,1);
  Radii:array[0..12] of Single=(0.81,0.94,0.94,1,1,0.985,0.92,0.865,0.60,0.53,0.375,0.375,0.32);
  N=Segments*Length(Heights);
var
  Coords:TCoordinateNode;
  Points:array[0..N+1] of TVector3;
  Indices:array[0..6*N-1] of Integer;
  I,K,A,B,Used:Integer;
  Angle,S,C:Single;

  procedure Face(P,Q,R:Integer); inline;
  begin
    Indices[Used]:=P;Indices[Used+1]:=Q;Indices[Used+2]:=R;Inc(Used,3);
  end;

begin
  Used:=0;
  Points[N]:=Vector3(0,0,0);
  Points[N+1]:=Vector3(0,1,0);
  for I:=0 to Segments-1 do begin
    Angle:=I*(2*Pi/Segments);
    SinCos(Angle,S,C);
    A:=I;B:=(I+1) mod Segments;
    Face(N,B,A);
    for K:=0 to High(Heights) do begin
      Points[A]:=Vector3(S*Radii[K],Heights[K],C*Radii[K]);
      if K=High(Heights) then Break;
      Face(A,B,B+Segments);Face(A,B+Segments,A+Segments);
      Inc(A,Segments);Inc(B,Segments);
    end;
    Face(N+1,A,B);
  end;
  Assert(Used=Length(Indices));
  Result:=TIndexedTriangleSetNode.Create;
  Coords:=TCoordinateNode.Create;
  Coords.SetPoint(Points);
  Result.Coord:=Coords;Result.SetIndex(Indices);
end;

function CellAppearance(out Energy:TSFVec3f):TAppearanceNode;
var Effect:TEffectNode;VS,FS:TEffectPartNode;Mat:TUnlitMaterialNode;
begin
  Result:=TAppearanceNode.Create;
  { CastShadows on a scene controls volumes. The shadow-map traversal
    tests the shape appearance, including during camera prefetch. }
  Result.ShadowCaster:=False;
  Mat:=TUnlitMaterialNode.Create;Mat.EmissiveColor:=Vector3(1,1,1);
  Result.Material:=Mat;
  Effect:=TEffectNode.Create;
  Effect.Language:=slGLSL;Effect.UniformMissing:=umIgnore;
  Energy:=TSFVec3f.Create(Effect,True,'cellEnergy',TVector3.Zero);
  Effect.AddCustomField(Energy);
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;VS.Contents:=CellVS;
  FS:=TEffectPartNode.Create;FS.ShaderType:=stFragment;FS.Contents:=CellFS;
  Effect.SetParts([VS,FS]);
  ShareEffectProgram(Effect,True);
  Result.FdEffects.Add(Effect);
end;

constructor TBrakeBatteries.CreateForRiders(AOwner:TComponent; RiderCount:Integer);
var Root:TX3DRootNode;Mesh:TIndexedTriangleSetNode;Shape:TShapeNode;I:Integer;
begin
  inherited Create(AOwner);
  Exists:=False;Collides:=False;Pickable:=False;
  CastShadows:=False;ReceiveShadowVolumes:=False;
  ProcessEvents:=False;
  Root:=TX3DRootNode.Create;
  SetLength(FCells,RiderCount);
  if RiderCount>0 then begin
    Mesh:=CellGeometry;
    for I:=0 to High(FCells) do with FCells[I] do begin
      Shape:=TShapeNode.Create;
      Shape.Geometry:=Mesh;
      Shape.Appearance:=CellAppearance(Energy);
      Mount:=TTransformNode.Create;
      Mount.Scale:=Vector3(BrakeBatteryRadius,BrakeBatteryHeight,BrakeBatteryRadius);
      Mount.AddChildren(Shape);
      Switch:=TSwitchNode.Create;
      Switch.AddChildren(Mount);Switch.WhichChoice:=-1;
      Root.AddChildren(Switch);
    end;
  end;
  Load(Root,True);
end;

procedure TBrakeBatteries.WarmUp(View:TCastleViewport);
begin
  { The first deposit may occur long after the shader library is sealed. }
  View.PrepareResources(Self,[prRenderSelf]);
end;

procedure TBrakeBatteries.Present(View:TCastleViewport;
  const Riders:array of TLocalRiderRuntime; Enabled:Boolean);
var I:Integer; P,ToEye,Params:TVector3; B:TBikeInstance;
    HaveCell,ShowCell:Boolean; State:TBrakeBatteryState;
begin
  if not Enabled or (View=nil) or (View.Camera=nil) then begin
    Exists:=False;Exit;
  end;
  HaveCell:=False;
  for I:=0 to High(FCells) do with FCells[I] do begin
    ShowCell:=(I<Length(Riders)) and (Riders[I]<>nil) and
      not Riders[I].Ended and Riders[I].Battery.Visible;
    if ShowCell then begin
      B:=Riders[I].Bike;
      ShowCell:=(B<>nil) and not B.OnFoot and (B.Group<>nil) and B.Group.Visible and
        B.Group.ExistsInRoot and (B.Scene<>nil) and B.Scene.Visible and
        B.Scene.ExistsInRoot;
      if ShowCell then
        if B.OnCatamaran then P:=Vector3(CatamaranPaddleX,0.50,CatamaranFloatOffset)
        else ShowCell:=B.BikeAnchor('rear_axle',P);
    end;
    if ShowCell then begin
      { The centred skeleton points along local +X. Use the actual model
        transform, including pitch and lean, rather than a physics proxy. }
      P:=BrakeBatteryCentre(B.Group.LocalToWorld(P),
        B.Group.LocalToWorldDirection(Vector3(1,0,0)));
      P.Y:=P.Y-BrakeBatteryHeight*0.5;
      Mount.Translation:=P;
      ToEye:=View.Camera.WorldTranslation-P;
      Mount.Rotation:=Vector4(0,1,0,ArcTan2(ToEye.X,ToEye.Z));
      State:=Riders[I].Battery;
      Params:=Vector3(State.Level,State.Flow,State.Phase);
      if not TVector3.PerfectlyEquals(Params,Energy.Value) then Energy.Send(Params);
      HaveCell:=True;
    end;
    if ShowCell<>(Switch.WhichChoice=0) then Switch.WhichChoice:=Ord(ShowCell)-1;
  end;
  if HaveCell<>Exists then Exists:=HaveCell;
end;

end.
