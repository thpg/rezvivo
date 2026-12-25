unit GameDogBatch;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, CastleVectors, CastleScene, X3DNodes,
  GameDogModels, GameDogMotion, GameDogShadow, GameDogLead;

const
  DogCapacity = 3;

type
  TDogOffsets = array[0..DogCapacity-1] of Integer;
  TDogView = record
    Serial: Integer;
    Breed: TDogBreed;
    Detail: TDogDetail;
    Motion: TDogMotion;
    Position, Forward, Hand: TVector3;
    Guide: TLeadGuide;
    OnLead: Boolean;
  end;
  TDogViews = record
    Count: Integer;
    Items: array[0..DogCapacity-1] of TDogView;
  end;

  { A given breed and detail can have different meshes in different
    catalogues. Both the worker and the scene must refresh their arrays
    when a replacement catalogue is supplied. The reference is non-owning. }
  TDogTopology = record
    Catalogue: TDogCatalogue;
    Layout: Cardinal;
    Vertices, Indices: Integer;
  end;

  { No scene access during Build. The queue retains the last complete
    draw list until the next complete one can be published. }
  TDogGeometry = class
  private
    FKey: TDogTopology;
    FCount: Integer;
    FPositions, FNormals: array of TVector3;
    FPalette: array of TDogBasis;
    FLeadVertex, FIndexEnd: TDogOffsets;
    FUV: array of TVector2;
    FIndices: array of LongInt;
    procedure AppendLead(const Guide: TLeadGuide; const Fit: TLeadFit; const Hand,F: TVector3;
      Detail: TDogDetail; Vertex, Index: Integer; Topology: Boolean);
    procedure AppendModel(const Mesh: TDogMesh; const Rig: TDogRig; const Origin: TVector3;
      Vertex, Index: Integer; Topology: Boolean);
    function GetVertexCount: Integer;
    function GetTriangleCount: Integer;
  public
    Shadows: array[0..DogCapacity-1] of TDogShadow;
    procedure Build(Catalogue: TDogCatalogue; const Views: TDogViews);
    procedure PinHands(const Prepared, Current: TDogViews);
    property Count: Integer read FCount;
    property VertexCount: Integer read GetVertexCount;
    property TriangleCount: Integer read GetTriangleCount;
    function Point(I: Integer): TVector3;
  end;

  TDogBatch = class(TCastleScene)
  private
    FIndexEnd: TDogOffsets;
    FMesh: TIndexedTriangleSetNode;
    FCoord: TCoordinateNode;
    FNormal: TNormalNode;
    FTextureCoord: TTextureCoordinateNode;
    FKey: TDogTopology;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Publish(Frame: TDogGeometry);
    function Retain(OldCount, Mask: Integer): Integer;
  end;

implementation

uses ActorScreenMaterial, Math, CastleEffectSharing, CastleRenderOptions, SceneDaylight;

const
  CoatMaterial =
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'uniform vec4 rz_daylight;'#10+
    { Match the four 1024 px panels from tools/canine/coat_atlas.py.
      Only the near eye and nose swatches need a wet reflection.
      The moving lids use their own matte strip. }
    '#ifndef GL_ES'#10+
    'varying vec4 castle_TexCoord0;'#10+
    '#endif'#10+
    'vec3 coatDiffuse=vec3(0.0),coatWet=vec3(0.0);'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' float weight=1.-smoothstep(4.,25.,dot(p.xyz,p.xyz));'#10+
    ' if(weight<=0.)return;'#10+
    ' vec2 tc=fract(castle_TexCoord0.st*vec2(2.,-2.))*1024.;'#10+
    ' if(tc.y<928.)return;'#10+
    ' bool eye=tc.x<96.;'#10+
    ' if(!eye && (tc.x<192. || tc.x>288.))return;'#10+
    ' vec3 r=reflect(normalize(p.xyz),normalize(n));'#10+
    ' float sky=smoothstep(.04,.77,direction_eye_to_world_space(r).y);'#10+
    ' float shine=max(dot(r,vec3(-.292,.447,.845)),0.);'#10+
    ' float mask=eye?1.-smoothstep(.23,.44,length((tc-vec2(48.,976.))*vec2(.017,.024))):1.;'#10+
    { Keep the coloured iris visible below the catchlight in open shade. }
    ' vec3 reflection=eye?vec3(.014,.019,.027)*sky*sky+vec3(.74)*pow(shine,108.)'#10+
    '                    :vec3(.021,.025,.033)*sky+vec3(.044)*pow(shine,11.);'#10+
    ' coatWet=reflection*mask*weight*(1.-.84*rz_daylight.y);}'#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'#10+
    ' vec3 axis=direction_eye_to_world_space(n);'#10+
    ' float top=clamp(.5+.5*axis.y,0.,1.);'#10+
    ' vec3 sky=mix(vec3(.067,.056,.046),vec3(.255,.292,.353),top);'#10+
    ' coatDiffuse=c.rgb*sky*mix(vec3(1.),vec3(.15,.22,.38),rz_daylight.y);}'#10+
    'void PLUG_material_occlusion(inout vec4 color){color.rgb+=coatDiffuse+coatWet;}'#10+ActorSurfaceFS;
  LeadSides = 5;
  HandleSteps = 24;
  StrapSegments: array[TDogDetail] of Integer = (LeadSteps,9,5);

function LeadVertices(Detail: TDogDetail): Integer; inline;
begin
  Result:=(StrapSegments[Detail]+1+Ord(Detail=ddNear)*(HandleSteps+1))*LeadSides;
end;

function LeadIndices(Detail: TDogDetail): Integer; inline;
begin
  Result:=(StrapSegments[Detail]+Ord(Detail=ddNear)*HandleSteps)*LeadSides*6;
end;

function TDogGeometry.GetVertexCount: Integer;
begin
  Result:=Length(FPositions);
end;

function TDogGeometry.GetTriangleCount: Integer;
begin
  Result:=Length(FIndices) div 3;
end;

function TDogGeometry.Point(I: Integer): TVector3;
begin
  Result:=FPositions[I];
end;

procedure TDogGeometry.AppendLead(const Guide: TLeadGuide; const Fit: TLeadFit; const Hand,F: TVector3;
  Detail: TDogDetail; Vertex, Index: Integer;
  Topology: Boolean);
var
  I,Steps: Integer;
  C, S: Single;
  P, D, Side, Up, Direction, Hang, Back: TVector3;
  Line: TLeadLine;
  procedure Section(Row: Integer; Radius: Single; Last: Boolean);
  var K,V,W: Integer; Sn,Cs: Single; N: TVector3;
  begin
    for K:=0 to LeadSides-1 do
    begin
      V:=Vertex+Row*LeadSides+K;
      SinCos(2*Pi*K/LeadSides,Sn,Cs);
      N:=Side*Cs+Up*Sn;
      FPositions[V]:=P+N*Radius;
      FNormals[V]:=N;
      if not Topology then Continue;
      FUV[V]:=Vector2(1000/2048,1-972/2048);
      if Last then Continue;
      W:=Vertex+Row*LeadSides+(K+1) mod LeadSides;
      FIndices[Index]:=V; FIndices[Index+1]:=W; FIndices[Index+2]:=V+LeadSides;
      FIndices[Index+3]:=V+LeadSides; FIndices[Index+4]:=W; FIndices[Index+5]:=W+LeadSides;
      Inc(Index,6);
    end;
  end;
begin
  Steps:=StrapSegments[Detail];
  ShapeLead(Guide,Fit,Hand,F,Steps,Line);
  Side:=Vector3(-F.Z,0,F.X);
  for I:=0 to Steps do
  begin
    P:=Line[I];
    Direction:=Line[Min(Steps,I+1)]-Line[Max(0,I-1)];
    D:=Vector3(-Direction.Z,0,Direction.X);
    if D.LengthSqr>1e-8 then Side:=D.Normalize;
    Up:=TVector3.CrossProduct(Direction,Side);
    if Up.Length>0.0001 then Up:=Up.Normalize else Up:=Vector3(0,1,0);
    Section(I,0.0058,I=Steps);
  end;
  if Detail<>ddNear then Exit;
  { A closed teardrop loop emerges below the curled fingers. Keep its
    plane vertical instead of letting it turn over with the line. }
  if Guide.Forward.LengthSqr>0.5 then Back:=-Guide.Forward else Back:=-F;
  Side:=Vector3(Back.Z,0,-Back.X);
  Hang:=Vector3(0,-0.071,0)+Back*0.014+Side*0.011;
  for I:=0 to HandleSteps do
  begin
    SinCos(2*Pi*I/HandleSteps,S,C);
    P:=Hand+Hang*(1-C)+Back*(0.039*S*(1-0.42*C));
    Direction:=Hang*S+Back*(0.039*(C-0.42*(Sqr(C)-Sqr(S))));
    Up:=TVector3.CrossProduct(Direction,Side).Normalize;
    Section(LeadSteps+1+I,0.0052,I=HandleSteps);
  end;
end;

procedure TDogGeometry.AppendModel(const Mesh: TDogMesh; const Rig: TDogRig; const Origin: TVector3;
  Vertex, Index: Integer; Topology: Boolean);
var
  I, K: Integer;
  R,Q: ^TDogBasis;
  V: ^TDogVertex;
  X, Y, Z, NX, NY, NZ, W: Single;
begin
  if Topology then
  begin
    for I:=0 to High(Mesh.Indices) do FIndices[Index+I]:=Vertex+Mesh.Indices[I];
    for I:=0 to High(Mesh.Vertices) do FUV[Vertex+I]:=Mesh.Vertices[I].UV;
  end;
  { Reuse each blend for all vertices which use this exact palette
    entry. Only the local basis is blended, not the world translation. }
  if Length(FPalette)<Length(Mesh.Palette) then SetLength(FPalette,Length(Mesh.Palette));
  for I:=0 to High(Mesh.Palette) do with Mesh.Palette[I] do begin
    R:=@FPalette[I];
    if Weight[0]=255 then begin R^:=Rig[Bone[0]]; Continue end;
    R^:=Default(TDogBasis);
    for K:=0 to 3 do begin
      if Weight[K]=0 then Break;
      Q:=@Rig[Bone[K]];
      W:=Weight[K]*(1/255);
      R^.X.X:=R^.X.X+Q^.X.X*W;
      R^.X.Y:=R^.X.Y+Q^.X.Y*W;
      R^.X.Z:=R^.X.Z+Q^.X.Z*W;
      R^.Y.X:=R^.Y.X+Q^.Y.X*W;
      R^.Y.Y:=R^.Y.Y+Q^.Y.Y*W;
      R^.Y.Z:=R^.Y.Z+Q^.Y.Z*W;
      R^.Z.X:=R^.Z.X+Q^.Z.X*W;
      R^.Z.Y:=R^.Z.Y+Q^.Z.Y*W;
      R^.Z.Z:=R^.Z.Z+Q^.Z.Z*W;
      R^.Offset.X:=R^.Offset.X+Q^.Offset.X*W;
      R^.Offset.Y:=R^.Offset.Y+Q^.Offset.Y*W;
      R^.Offset.Z:=R^.Offset.Z+Q^.Offset.Z*W;
    end;
  end;
  { Skin directly into the output buffers. Add the world origin last
    so the local transform retains its precision on long routes. }
  for I:=0 to High(Mesh.Vertices) do
  begin
    V:=@Mesh.Vertices[I];
    R:=@FPalette[V^.Blend];
    X:=V^.Position.X; Y:=V^.Position.Y; Z:=V^.Position.Z;
    FPositions[Vertex+I].X:=R^.X.X*X+R^.Y.X*Y+R^.Z.X*Z+R^.Offset.X+Origin.X;
    FPositions[Vertex+I].Y:=R^.X.Y*X+R^.Y.Y*Y+R^.Z.Y*Z+R^.Offset.Y+Origin.Y;
    FPositions[Vertex+I].Z:=R^.X.Z*X+R^.Y.Z*Y+R^.Z.Z*Z+R^.Offset.Z+Origin.Z;
    X:=V^.Normal.X; Y:=V^.Normal.Y; Z:=V^.Normal.Z;
    NX:=R^.X.X*X+R^.Y.X*Y+R^.Z.X*Z;
    NY:=R^.X.Y*X+R^.Y.Y*Y+R^.Z.Y*Z;
    NZ:=R^.X.Z*X+R^.Y.Z*Y+R^.Z.Z*Z;
    if Mesh.Palette[V^.Blend].Weight[0]<255 then
    begin
      W:=NX*NX+NY*NY+NZ*NZ;
      if W>1.0e-12 then begin
        W:=1/Sqrt(W);
        NX:=NX*W; NY:=NY*W; NZ:=NZ*W;
      end;
    end;
    FNormals[Vertex+I].X:=NX;
    FNormals[Vertex+I].Y:=NY;
    FNormals[Vertex+I].Z:=NZ;
  end;
end;

function SameTopology(const A, B: TDogTopology): Boolean; inline;
begin
  Result:=(A.Layout=B.Layout) and (A.Catalogue=B.Catalogue) and
    (A.Vertices=B.Vertices) and (A.Indices=B.Indices);
end;

procedure TDogGeometry.Build(Catalogue: TDogCatalogue; const Views: TDogViews);
var
  V, N, I, J: Integer;
  Key: TDogTopology;
  Changed: Boolean;
  M: ^TDogModel;
  Mesh: ^TDogMesh;
  Pose: TDogPose;
  Fit: TLeadFit;
begin
  Assert((Views.Count>=0) and (Views.Count<=DogCapacity));
  Key.Catalogue:=Catalogue;
  Key.Layout:=1;
  V:=0; N:=0;
  for I:=0 to Views.Count-1 do with Views.Items[I] do
  begin
    Key.Layout:=Key.Layout*32+Ord(Breed)*8+Ord(Detail)*2+Ord(OnLead);
    Mesh:=@Catalogue.Models[Breed].Mesh[Detail];
    Inc(V,Length(Mesh^.Vertices)+Ord(OnLead)*LeadVertices(Detail));
    Inc(N,Length(Mesh^.Indices)+Ord(OnLead)*LeadIndices(Detail));
  end;
  Key.Vertices:=V;
  Key.Indices:=N;
  Changed:=not SameTopology(Key,FKey);
  if Changed then
  begin
    SetLength(FPositions,V);
    SetLength(FNormals,V);
    SetLength(FUV,V);
    SetLength(FIndices,N);
  end;
  V:=0; N:=0;
  for I:=0 to Views.Count-1 do with Views.Items[I] do
  begin
    M:=@Catalogue.Models[Breed];
    Mesh:=@M^.Mesh[Detail];
    PoseDog(M^,Motion,Pose);
    { Blend around the local origin. World coordinates near a long
      route are too large to accumulate separately for each influence. }
    PlaceDog(Pose.Bones, TVector3.Zero, Forward);
    AppendModel(Mesh^, Pose.Bones, Position, V, N, Changed);
    for J:=0 to High(Pose.Bones) do Pose.Bones[J].Offset:=Pose.Bones[J].Offset+Position;
    ReadDogShadow(M^,Pose,Motion,Position.Y,Shadows[I]);
    Inc(V,Length(Mesh^.Vertices)); Inc(N,Length(Mesh^.Indices));
    if OnLead then
    begin
      Fit:=ReadLeadFit(M^,Pose.Bones);
      FLeadVertex[I]:=V;
      AppendLead(Guide,Fit,Hand,Forward,Detail,V,N,Changed);
      Inc(V,LeadVertices(Detail)); Inc(N,LeadIndices(Detail));
    end;
    FIndexEnd[I]:=N;
  end;
  FKey:=Key;
  FCount:=Views.Count;
end;

procedure TDogGeometry.PinHands(const Prepared, Current: TDogViews);
var I,J,K,V: Integer; D,Shift: TVector3;
begin
  { Only the published actor knows the actual palm for this frame.
    Correct the endpoint after acquisition. Leave the collar and all
    skinned vertices as prepared by the worker. }
  for I:=0 to Prepared.Count-1 do if Prepared.Items[I].OnLead then
  begin
    D:=Current.Items[I].Hand-Prepared.Items[I].Hand;
    if D.LengthSqr<1e-10 then Continue;
    V:=FLeadVertex[I]+LeadSides;
    for J:=1 to LeadVertices(Prepared.Items[I].Detail) div LeadSides-1 do
    begin
      Shift:=D*Min(1.0,J/StrapSegments[Prepared.Items[I].Detail]);
      for K:=0 to LeadSides-1 do
      begin
        FPositions[V]:=FPositions[V]+Shift;
        Inc(V);
      end;
    end;
  end;
end;

constructor TDogBatch.Create(AOwner: TComponent);
var
  Root: TX3DRootNode;
  Shape: TShapeNode;
  App: TAppearanceNode;
  Material: TPhysicalMaterialNode;
  Effect: TEffectNode;
  Part: TEffectPartNode;
  Coat: TImageTextureNode;
  Props: TTexturePropertiesNode;
begin
  inherited;
  Name:='RoadsideDogs';
  Collides:=False;
  Pickable:=False;
  Root:=TX3DRootNode.Create;
  Shape:=TShapeNode.Create('DogBatch');
  Root.AddChildren(Shape);
  FMesh:=TIndexedTriangleSetNode.Create;
  FCoord:=TCoordinateNode.Create;
  FNormal:=TNormalNode.Create;
  FTextureCoord:=TTextureCoordinateNode.Create;
  FMesh.Coord:=FCoord;
  FMesh.Normal:=FNormal;
  FMesh.NormalPerVertex:=True;
  FMesh.TexCoord:=FTextureCoord;
  FMesh.Solid:=True;
  { A real indexed/textured triangle for shader preparation before the
    first sighting. It never participates in the running simulation. }
  FCoord.SetPoint([Vector3(0,0,0),Vector3(0.1,0,0),Vector3(0,0.1,0)]);
  FNormal.SetVector([Vector3(0,0,1),Vector3(0,0,1),Vector3(0,0,1)]);
  FTextureCoord.SetPoint([Vector2(0,0),Vector2(1,0),Vector2(0,1)]);
  FMesh.SetIndex([0,1,2]);
  Shape.Geometry:=FMesh;
  App:=TAppearanceNode.Create;
  Material:=TPhysicalMaterialNode.Create;
  Material.BaseColor:=Vector3(1,1,1);
  Material.Metallic:=0;
  Material.Roughness:=0.89;
  App.Material:=Material;
  Coat:=TImageTextureNode.Create;
  Coat.SetUrl([DogCoatUrl]);
  Coat.RepeatS:=False; Coat.RepeatT:=False;
  Props:=TTexturePropertiesNode.Create;
  Props.GenerateMipMaps:=True;
  Props.AnisotropicDegree:=4;
  Coat.TextureProperties:=Props;
  Material.BaseTexture:=Coat;
  Effect:=TEffectNode.Create('CanineCoat');
  Effect.Language:=slGLSL;
  Effect.UniformMissing:=umIgnore;
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Part:=TEffectPartNode.Create;
  Part.ShaderType:=stFragment;
  Part.Contents:=CoatMaterial;
  Effect.SetParts([Part]);
  BindDaylight(Effect);
  ShareEffectProgram(Effect);
  App.FdEffects.Add(Effect);
  Shape.Appearance:=App;
  Load(Root,True);
  ProcessEvents:=True;
  Visible:=False;
end;

procedure TDogBatch.Publish(Frame: TDogGeometry);
begin
  Visible:=(Frame<>nil) and (Frame.Count<>0);
  if not Visible then Exit;
  { No ROUTEs read these two private fields. Reuse their numeric storage
    and notify CGE once per array. The submitted job can immediately
    reuse its own buffers without sharing memory with the scene. }
  FCoord.FdPoint.Items.Count:=Length(Frame.FPositions);
  FNormal.FdVector.Items.Count:=Length(Frame.FNormals);
  System.Move(Frame.FPositions[0],FCoord.FdPoint.Items.L^,Length(Frame.FPositions)*SizeOf(TVector3));
  System.Move(Frame.FNormals[0],FNormal.FdVector.Items.L^,Length(Frame.FNormals)*SizeOf(TVector3));
  FCoord.FdPoint.Changed;
  FNormal.FdVector.Changed;
  if not SameTopology(FKey,Frame.FKey) then
  begin
    FTextureCoord.SetPoint(Frame.FUV);
    FMesh.SetIndex(Frame.FIndices);
    FKey:=Frame.FKey;
    FIndexEnd:=Frame.FIndexEnd;
  end;
end;

{ On a change of visibility, keep the already drawn portions of the
  mesh that are still valid. Vertex buffers belong to this scene and
  stay unchanged until a worker supplies the new compact batch. }
function TDogBatch.Retain(OldCount, Mask: Integer): Integer;
var
  Indices: array of LongInt;
  I,J,Start,Finish,Kept,Used: Integer;
begin
  Used:=0;
  Kept:=0;
  Start:=0;
  for I:=0 to OldCount-1 do begin
    Finish:=FIndexEnd[I];
    if (Mask and (1 shl I))<>0 then begin
      Inc(Used,Finish-Start);
      SetLength(Indices,Used);
      for J:=Start to Finish-1 do
        Indices[Used-Finish+J]:=FMesh.FdIndex.Items[J];
      FIndexEnd[Kept]:=Used;
      Inc(Kept);
    end;
    Start:=Finish;
  end;
  FMesh.SetIndex(Indices);
  FKey:=Default(TDogTopology);
  Result:=Used div 3;
end;

end.
