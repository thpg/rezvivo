unit Osm3dPitchEquipment;
{$mode objfpc}{$H+}

{ Sporting equipment implied by a marked pitch. Both goals and every
  support must fit the finished surface. Reuse the street furniture
  batch and the existing white enamel material. }
interface

uses Osm3dOsmData, Osm3dGeoMath, Osm3dGroundSurfaceQuery, Osm3dGeomMesh;

function AppendPitchEquipment(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery;var Mesh:TMesh):Integer;

implementation

uses Math, SysUtils, Generics.Collections, CastleVectors, Osm3dGeomUtils,
  Osm3dGroundComposite, Osm3dRoadFurniture;

type
  TGoal=record
    Feet,Back:array[0..1] of TVector3;
    Height,Width,Depth:Single;
  end;
  TGoalPair=array[0..1] of TGoal;
  TPositions=array of TVector3;

procedure Bar(M:TMesh;const A,B:TVector3;R:Single;Sides:Integer;Caps:Boolean=False);
var F,U,V,N:TVector3;AxisAngle:Double;I,J,K,S:Integer;UV:TVector2;
begin
  F:=(B-A).Normalize;
  if Abs(F.Y)<0.9 then U:=VecCross(F,Vector3(0,1,0)).Normalize
  else U:=VecCross(F,Vector3(1,0,0)).Normalize;
  V:=VecCross(F,U);
  K:=M.VertexCount;
  UV:=RoadFurnitureUV(SIGN_WHITE,0.5,0.5);
  for I:=0 to Sides-1 do begin
    AxisAngle:=I*(2*Pi/Sides);
    N:=U*Cos(AxisAngle)+V*Sin(AxisAngle);
    M.AddVertex(A+N*R,N,UV);
    M.AddVertex(B+N*R,N,UV);
  end;
  for I:=0 to Sides-1 do begin
    J:=K+((I+1) mod Sides)*2;
    S:=K+I*2;
    M.AddQuad(S,J,J+1,S+1);
  end;
  if not Caps then Exit;
  { Duplicate the rim so that the painted end of the tube has a flat normal. }
  S:=M.VertexCount;
  for I:=0 to Sides-1 do begin
    M.AddVertex(M.VertexAt[K+I*2].Position,-F,UV);
    M.AddVertex(M.VertexAt[K+I*2+1].Position,F,UV);
  end;
  for I:=1 to Sides-2 do begin
    J:=S+I*2;
    M.AddTriangle(S,J+2,J);
    M.AddTriangle(S+1,J+1,J+3);
  end;
end;

{ A gently bowed net, parameterized in mesh cells for filtering.
  Two windings because the shared batch is solid. }
procedure Panel(M:TMesh;const A,B,C,D:TVector3;U0,V0,U1,V1:Single);
var N:TVector3; K:Integer;
  procedure Face(const Normal:TVector3);
  begin
    M.AddVertex(A,Normal,NetUV(U0,V0));
    M.AddVertex(B,Normal,NetUV(U1,V0));
    M.AddVertex(C,Normal,NetUV(U1,V1));
    M.AddVertex(D,Normal,NetUV(U0,V1));
  end;
begin
  K:=M.VertexCount;
  N:=VecCross(B-A,D-A).Normalize;
  Face(N); Face(-N);
  M.AddQuad(K,K+1,K+2,K+3);
  M.AddQuad(K+7,K+6,K+5,K+4);
end;

procedure GoalFrame(M:TMesh;const G:TGoal);
const Segments=4;
var I:Integer;U,T,Sag,Cells,Steps:Single;
  Top,Knee:array[0..1] of TVector3;
  A,B,C,PrevA,PrevB,PrevC,Up,Across,Outward:TVector3;
begin
  Up:=Vector3(0,1,0);
  Across:=(G.Feet[1]-G.Feet[0]).Normalize;
  Outward:=(G.Back[0]-G.Feet[0]).Normalize;
  Cells:=Round(G.Width/0.145); Steps:=Round(G.Height/0.145);
  for I:=0 to 1 do begin
    Top[I]:=G.Feet[I]+Up*G.Height;
    Knee[I]:=Top[I]+Outward*(0.6*G.Depth)-Up*0.17;
    Bar(M,G.Feet[I]-Up*0.045,Top[I],0.056,8);
    Bar(M,G.Feet[I]+Up*0.026,G.Back[I]+Up*0.026,0.027,6);
    Bar(M,G.Back[I],Knee[I],0.024,6);
    Bar(M,Knee[I],Top[I],0.024,6);
    Panel(M,G.Feet[I],G.Back[I],Knee[I],Top[I],0,0,Round(G.Depth/0.145),Steps);
  end;
  Bar(M,Top[0]-Across*0.035,Top[1]+Across*0.035,0.056,8,True);
  Bar(M,G.Back[0]+Up*0.026,G.Back[1]+Up*0.026,0.027,6);
  PrevA:=G.Back[0]; PrevB:=Knee[0]; PrevC:=Top[0];
  for I:=1 to Segments do begin
    T:=I/Segments;
    U:=Cells*T;
    Sag:=4*T*(1-T);
    A:=G.Back[0]*(1-T)+G.Back[1]*T;
    B:=Knee[0]*(1-T)+Knee[1]*T+(Outward*0.045-Up*0.095)*Sag;
    C:=Top[0]*(1-T)+Top[1]*T;
    Panel(M,PrevA,A,B,PrevB,U-Cells/Segments,0,U,Steps);
    Panel(M,PrevB,B,C,PrevC,U-Cells/Segments,Steps,U,Steps+Round(G.Depth*0.6/0.145));
    PrevA:=A;PrevB:=B;PrevC:=C;
  end;
end;

function Eligible(const W:TOSMWay):Boolean;
begin
  Result:=(W<>nil) and W.IsClosed and (Length(W.NodeRefs)=5) and
    W.Tags.HasKeyValue('leisure','pitch') and
    (W.Tags.HasKeyValue('sport','soccer') or W.Tags.HasKeyValue('sport','football')) and
    not (W.Tags.HasKey('goal') or W.Tags.HasKey('goals') or W.Tags.HasKey('indoor') or
      W.Tags.HasKey('construction') or W.Tags.HasKey('covered') or W.Tags.HasKey('building') or
      W.Tags.HasKey('layer') or W.Tags.HasKey('location') or W.Tags.HasKey('rezvivo:architecture'));
end;

function Place(const W:TOSMWay;Dataset:TOSMDataset;Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery;const Mapped:TPositions;out Pair:TGoalPair):Boolean;
const EndInset=8.75/512.0; { baseline in football_pitch_diffuse }
var
  MP:TPolygonMultipolygon;
  Tx:TUVTransform;
  Center,Across,Along,EndCenter,BackDir,P:TVector3;
  Corners:array[0..3] of TVector3;
  Wd,Len,Span,H,Depth,Side,MinY,MaxY:Single;
  I,J:Integer;
  function Support(var At:TVector3):Boolean;
  var Hit:TSurfaceHit;
  begin
    Result:=Ground.Sample(At.X,At.Z,Hit) and (Hit.MaterialId=GROUND_MAT_PITCH_FOOT) and
      ((Hit.Owner=W.Id) or (Hit.Owner=0)) and (Hit.Normal.Y>=0.97);
    if not Result then Exit;
    At:=Hit.Position;MinY:=Min(MinY,At.Y);MaxY:=Max(MaxY,At.Y);
  end;
begin
  Result:=False;
  MP:=BuildMultipolygonFromWay(W,Dataset,Proj);
  if (Length(MP.Outer)<>4) or (Length(MP.Inners)<>0) then Exit;
  for I:=0 to 3 do Corners[I]:=Vector3(MP.Outer[I].X,0,MP.Outer[I].Z);
  Tx:=BuildOrientedUVTransform(MP,suoAlong,True);
  if not Tx.Active then Exit;
  Wd:=1/Tx.ScaleX; Len:=1/Tx.ScaleY;
  if (Wd<15) or (Wd>86) or (Len<29) or (Len>126) or
     (Len<1.17*Wd) or (Len>2.42*Wd) or
     (Abs(PolygonSignedAreaXZ(Corners))<0.978*Wd*Len) then Exit;
  Across:=Vector3(Tx.CosA,0,-Tx.SinA);
  Along:=Vector3(Tx.SinA,0,Tx.CosA);
  Center:=Vector3(Tx.OriginX,0,Tx.OriginZ)+Across*(Wd*0.5);
  for I:=0 to High(MP.Outer) do
    if Abs(VecDot(Corners[I]-Center,Along))>Len*0.5 then begin
      if VecDot(Corners[I]-Center,Along)<0 then Along:=-Along;
      Break;
    end;
  Center:=Center+Along*(Len*0.5);
  for I:=0 to High(Mapped) do begin
    P:=Mapped[I]-Center;
    if (Abs(VecDot(P,Across))<0.5*Wd+2) and (Abs(VecDot(P,Along))<0.5*Len+2) then Exit;
  end;
  if Len<50 then begin Span:=3; H:=2 end
  else if (Len<82) or (Wd<45) then begin Span:=5;H:=2 end
  else begin Span:=7.32;H:=2.44 end;
  Depth:=Min(1.7,Len*EndInset*0.89);
  for I:=0 to 1 do begin
    BackDir:=Along*(2*I-1);
    EndCenter:=Center+BackDir*((0.5-EndInset)*Len);
    MinY:=1.e20; MaxY:=-1.e20;
    Pair[I].Width:=Span;Pair[I].Depth:=Depth;Pair[I].Height:=H;
    for J:=0 to 1 do begin
      Side:=(J-0.5)*Span;
      Pair[I].Feet[J]:=EndCenter+Across*Side;
      Pair[I].Back[J]:=Pair[I].Feet[J]+BackDir*Depth;
      if not Support(Pair[I].Feet[J]) or not Support(Pair[I].Back[J]) then Exit;
    end;
    P:=EndCenter; if not Support(P) then Exit;
    if MaxY-MinY>0.26 then Exit;
  end;
  Result:=True;
end;

function AppendPitchEquipment(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery;var Mesh:TMesh):Integer;
var
  W:TOSMWay;Node:TOSMNode; Ids:specialize TList<Int64>;
  Existing:TPositions;Pair:TGoalPair; I,N:Integer;Prev:Int64;
  function GoalTags(T:TOSMTags):Boolean;
  begin
    Result:=T.HasKeyValue('leisure','goal') or T.HasKeyValue('playground','goal') or
      T.HasKeyValue('man_made','goal') or T.HasKeyValue('sport','goal') or
      T.HasKey('goal:type');
  end;
  procedure Mapped(P:TOSMNode);
  begin
    if P=nil then Exit;
    N:=Length(Existing); SetLength(Existing,N+1);
    Existing[N]:=NodePlanePos(Dataset,P,Proj);
  end;
begin
  Result:=0;Existing:=nil;
  if (Dataset=nil) or (Proj=nil) or (Ground=nil) then Exit;
  Ids:=specialize TList<Int64>.Create;
  try
    for W in Dataset.Ways.Values do if Eligible(W) then Ids.Add(W.Id);
    if Ids.Count=0 then Exit;
    for Node in Dataset.Nodes.Values do
      if (Node<>nil) and (Node.Tags.Count>0) and GoalTags(Node.Tags) then Mapped(Node);
    for W in Dataset.Ways.Values do
      if (W<>nil) and (Length(W.NodeRefs)>0) and GoalTags(W.Tags) then Mapped(Dataset.FindNode(W.NodeRefs[0]));
    Ids.Sort;
    for I:=0 to Ids.Count-1 do begin
      W:=Dataset.FindWay(Ids[I]);
      if not Place(W,Dataset,Proj,Ground,Existing,Pair) then Continue;
      if Mesh=nil then Mesh:=TMesh.Create('road_furniture');
      Prev:=Mesh.CurrentOsmId;
      try
        Mesh.CurrentOsmId:=W.Id;
        GoalFrame(Mesh,Pair[0]); GoalFrame(Mesh,Pair[1]);
      finally Mesh.CurrentOsmId:=Prev end;
      Inc(Result,2);
    end;
  finally Ids.Free end;
end;
end.
