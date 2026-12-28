unit Osm3dBridgeSupports;
{$mode objfpc}{$H+}
{ Construction only. Work on the actual lower surface after the road carve.
  Keep structural geometry separate from drivable and snapping triangles. }
interface

uses Osm3dGeomBridges, Osm3dGeomFences, Osm3dGroundSurfaceQuery;

procedure AppendBridgeSupports(const Spans:TBridgeSpecArray;
  Query:TGroundSurfaceQuery;var Fences:TFenceMeshes);

implementation

uses Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh, Osm3dGroundComposite,
  Osm3dBridgeDetails, Osm3dGenerationProgress;

procedure EmitSpan(const S:TBridgeSpec;Query:TGroundSurfaceQuery;
  var Fences:TFenceMeshes);
const
  Material=Ord(fmConcrete);
  BeamDepth=0.46;
  HalfPost=0.51;
  SeatDepth=0.52;
  Offsets:array[0..8] of Single=(0,1.5,-1.5,3,-3,4.5,-4.5,6,-6);
var
  Mesh:TMesh;
  I,J,K,Last,N,StartV,StartT,Seats:Integer;
  Total,Width,Run,Inset,Station,Prior,Lateral,BaseY,TestY:Single;
  DX,DZ,Len:Double;
  Origin,Axis,Right,A,B:TVector3;

  procedure FrameAt(M:Single);
  var T:Single;R:Integer;PX,PZ,NX,NZ:Double;P,N:TXZ;
  begin
    R:=1;
    while (R<Last) and (S.AccumLen[R]<M) do Inc(R);
    T:=EnsureRange((M-S.AccumLen[R-1])/Max(0.001,S.AccumLen[R]-S.AccumLen[R-1]),0.0,1.0);
    DX:=S.Center[R].X-S.Center[R-1].X;
    DZ:=S.Center[R].Z-S.Center[R-1].Z;
    Len:=Max(0.001,Hypot(DX,DZ));
    Origin:=Vector3(S.Center[R-1].X+DX*T,
      S.CenterY[R-1]+(S.CenterY[R]-S.CenterY[R-1])*T-BRIDGE_SLAB_M,
      S.Center[R-1].Z+DZ*T);
    Axis:=Vector3(DX/Len,0,DZ/Len);
    Right:=Vector3(Axis.Z,0,-Axis.X);
    if Length(S.Sections)=Length(S.Center) then begin
      SectionEdges(S.Sections[R-1],S.Sections[R-1].OpenSide,P,N);
      PX:=P.X*(1-T);PZ:=P.Z*(1-T);NX:=N.X*(1-T);NZ:=N.Z*(1-T);
      SectionEdges(S.Sections[R],S.Sections[R-1].OpenSide,P,N);
      PX+=P.X*T;PZ+=P.Z*T;NX+=N.X*T;NZ+=N.Z*T;
      Origin.X:=(PX+NX)*0.5;Origin.Z:=(PZ+NZ)*0.5;
      Width:=Max(0.1,Hypot(PX-NX,PZ-NZ));
      Right:=Vector3((PX-NX)/Width,0,(PZ-NZ)/Width);
      Axis:=Vector3(-Right.Z,0,Right.X)
    end
  end;

  function At(X,H:Single):TVector3;inline;
  begin
    Result:=Origin+Right*X;Result.Y+=H
  end;

  function OpenRow:Boolean;
  var P:TVector3;Hit:TSurfaceHit;T,Taps:Integer;
  begin
    { Sweep along the whole cap, with a margin on both sides. A lower
      street, track, path or waterway vetoes the entire support row. }
    Result:=False;BaseY:=Origin.Y;TestY:=-1e6;
    Taps:=Ceil(Width/1.3);
    for T:=0 to Taps do begin
      P:=At(Width*(T/Taps-0.5),0);
      if not Query.Sample(P.X,P.Z,Hit,False,Origin.Y-1.0) then Exit;
      if Hit.MaterialId in [GROUND_MAT_WATER,GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_DIRT] then Exit;
      BaseY:=Min(BaseY,Hit.Position.Y);TestY:=Max(TestY,Hit.Position.Y);
      if TestY>Origin.Y-BeamDepth-SeatDepth-0.52 then Exit;
      if Query.NearMaterials(Hit.Position,1.9,[GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_DIRT]) then Exit
    end;
    Result:=(Origin.Y-BaseY<36)
  end;

  procedure Piers;
  const Profile:array[0..7,0..1]of Single=
    ((-0.74,-1),(0.74,-1),(1,-0.74),(1,0.74),(0.74,1),(-0.74,1),(-1,0.74),(-1,-0.74));
  var Count,Post,L,U,Q:Integer;AtX,H:Single;P0,P1,P2,P3,Normal:TVector3;
    function Corner(Index:Integer):TVector3;
    begin
      Result:=At(AtX+HalfPost*Profile[Index,0],H)+Axis*(HalfPost*Profile[Index,1])
    end;
  begin
    H:=-BeamDepth-SeatDepth*0.5+0.035;
    EmitBridgeMember(Mesh,At(-Width*0.5+0.28,H),At(Width*0.5-0.28,H),1.38,SeatDepth);
    H-=SeatDepth*0.5-0.015;
    Count:=Max(1,Round(Width/4.5));
    for Post:=0 to Count-1 do begin
      AtX:=Width*((Post+0.5)/Count-0.5);
      { The chamfer catches side light. The top is inside the cap, and
        the bottom extends below the lowest sampled ground at this row. }
      for L:=0 to 7 do begin
        U:=(L+1) mod 8;
        P0:=Corner(U);P1:=Corner(L);P2:=P1;P3:=P0;
        P0.Y:=BaseY-0.68;P1.Y:=P0.Y;
        Normal:=TVector3.CrossProduct(P1-P0,P2-P0).Normalize;
        Q:=Mesh.VertexCount;
        Mesh.AddVertex(P0,Normal,MakeUV(0,0.12));Mesh.AddVertex(P1,Normal,MakeUV(0.64,0.12));
        Mesh.AddVertex(P2,Normal,MakeUV(0.64,0.91));Mesh.AddVertex(P3,Normal,MakeUV(0,0.91));
        Mesh.AddQuad(Q,Q+1,Q+2,Q+3)
      end
    end
  end;

begin
  Last:=High(S.Center);Width:=S.Width;
  if (Last<1) or (High(S.CenterY)<>Last) or (High(S.AccumLen)<>Last) or
    (Width<3.0) or (Width>40) then Exit;
  Total:=S.AccumLen[Last];
  if Total<8 then Exit;
  if Fences.Fences[Material]=nil then Fences.Fences[Material]:=TMesh.Create;
  Mesh:=Fences.Fences[Material];Mesh.CurrentOsmId:=S.WayId;
  StartV:=Mesh.VertexCount;StartT:=Mesh.TriangleCount;
  try
    { Girders meet the underside and follow each deck chord. }
    N:=Max(2,Ceil(Width/2.5));
    for I:=0 to N-1 do begin
      Lateral:=(I/(N-1)-0.5);
      FrameAt(0);A:=At(Lateral*Max(0.0,Width-1.34),-BeamDepth*0.5+0.025);
      for J:=1 to Last do begin
        FrameAt(S.AccumLen[J]);B:=At(Lateral*Max(0.0,Width-1.34),-BeamDepth*0.5+0.025);
        EmitBridgeMember(Mesh,A,B,0.36,BeamDepth);A:=B
      end
    end;
    if Total>=30 then begin
      Seats:=Max(2,Ceil(Total/26)-1);
      Inset:=Min(17.5,Total*0.235);Run:=(Total-2*Inset)/(Seats-1);
      Prior:=-10;
      for I:=0 to Seats-1 do
        for K:=0 to High(Offsets) do begin
          Station:=Inset+Run*I+Offsets[K];
          if (Station-Prior<8) or (Station<5) or (Station>Total-5) then Continue;
          FrameAt(Station);
          if (Width<2.8) or not OpenRow then Continue;
          Piers;Prior:=Station;Break
        end
    end
  finally Mesh.CurrentOsmId:=0 end;
  if Mesh.TriangleCount=StartT then Exit;
  FrameAt(Total*0.5);
  I:=Length(Fences.TileAnchors);SetLength(Fences.TileAnchors,I+1);
  with Fences.TileAnchors[I] do begin
    Material:=Ord(fmConcrete);AnchorX:=Origin.X;AnchorZ:=Origin.Z;
    VertStart:=StartV;VertEnd:=Mesh.VertexCount;TriStart:=StartT;TriEnd:=Mesh.TriangleCount
  end
end;

procedure AppendBridgeSupports(const Spans:TBridgeSpecArray;
  Query:TGroundSurfaceQuery;var Fences:TFenceMeshes);
var I:Integer;
begin
  if Query=nil then Exit;
  for I:=0 to High(Spans) do
    if Spans[I].Overpass and not (Spans[I].ExplicitDetails or
      Spans[I].Details.Suspension or Spans[I].WeldJoints) then begin
      CheckGenerationCancelled;
      EmitSpan(Spans[I],Query,Fences)
    end
end;
end.
