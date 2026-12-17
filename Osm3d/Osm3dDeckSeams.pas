unit Osm3dDeckSeams;
{$mode objfpc}{$H+}
interface

uses Osm3dTileX3D;

{ Called before a streamed tile is shared with the ground, grass, curb,
  marking and collision builders. The disk image remains unchanged. }
function MatchDeckApproaches(Model:TTileModel):Integer;

implementation

uses Math,Generics.Collections,CastleVectors,Osm3dGeomMesh,Osm3dGeomBridges,
  Osm3dGroundComposite,Osm3dVehicleData;

type
  THead = specialize TDictionary<Int64,Integer>;
  TSection = record
    Deck,Road:Int64;
    P,Dir:TVector3; { outer deck edge centre and unit tangent into the road }
    HalfWidth,Grade:Single;
    Next:Integer;
    Active,Walking:Boolean;
    Depth:Single;
  end;
  TSections=array of TSection;
  TPiece=array[0..9] of Integer;

function Along(const S:TSection;const P:TVector3):Single;inline;
begin Result:=(P.X-S.P.X)*S.Dir.X+(P.Z-S.P.Z)*S.Dir.Z end;

function Across(const S:TSection;const P:TVector3):Single;inline;
begin Result:=(P.X-S.P.X)*S.Dir.Z-(P.Z-S.P.Z)*S.Dir.X end;

function Fade(T:Single):Single;inline;
begin T:=EnsureRange(T,0.0,1.0);Result:=1-T*T*(3-2*T) end;

function Repair(Model:TTileModel;MeshIdx:Integer;const R:TTileMeshRec;
  Bridges:THead;const Links:array of Integer):Integer;
var
  V:TMeshVertexArray;Idx:TMeshIndexArray;Mat:TTileMatIdArray;
  Water:TTileWaterScaleArray;Edges:TSections;ByRoad:THead;
  I,J,K,L,A,B,C,D,Count,Written,Used,MotorCount:Integer;
  P,Q:TVector3;Span:Single;S:TSection;
  procedure EndSection(const Outer,Inner,Left,Right:TVector3;Way:Int64;First:Integer);
  var U:TSection;T,H,DX,DZ,Dist,Len:Single;E,F,Previous:Integer;
      Seg,Arm:TTileRoadSeg;Node:Int64;
  begin
    U:=Default(TSection);U.P:=Outer;U.Dir:=Outer-Inner;U.Dir.Y:=0;
    U.Dir:=U.Dir*(1/Span);U.Deck:=Way;U.Depth:=BRIDGE_DECK_OVERLAP_M+0.04;U.Grade:=(Outer.Y-Inner.Y)/Span;
    U.HalfWidth:=0.5*Hypot(Left.X-Right.X,Left.Z-Right.Z);
    if (U.HalfWidth<1.5) or (Abs(U.Grade)>0.18) or
       (Abs(Along(U,Left))>0.003) or (Abs(Left.Y-Right.Y)>0.01) then Exit;
    E:=First;
    while E>=0 do begin
      Seg:=Model.RoadSegs[E];E:=Links[E];
      if Abs(0.5*Seg.Width-U.HalfWidth)>0.12 then Continue;
      DX:=Seg.X1-Seg.X0;DZ:=Seg.Z1-Seg.Z0;Len:=Hypot(DX,DZ);
      T:=DX*U.Dir.X+DZ*U.Dir.Z;
      if (Len<0.01) or (Abs(T)<0.92*Len) then Continue;
      if T>0 then begin Node:=Seg.Traffic.NodeB;DX:=Seg.X1;DZ:=Seg.Z1 end
      else begin Node:=Seg.Traffic.NodeA;DX:=Seg.X0;DZ:=Seg.Z0 end;
      if Node=0 then Continue;
      H:=Along(U,Vector3(DX,0,DZ));
      if (H>0.02) or (H< -60) or (Abs(Across(U,Vector3(DX,0,DZ)))>1.8) then Continue;
      { A crossing below the span does not share the terminal OSM node. }
      for F:=0 to Model.RoadSegCount-1 do begin
        Arm:=Model.RoadSegs[F];
        if Arm.IsBridge or (Arm.WayId=0) or (Arm.WayId=Way) or
           ((Arm.Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
        if Arm.Traffic.NodeA=Node then begin DX:=Arm.X1-Arm.X0;DZ:=Arm.Z1-Arm.Z0 end
        else if Arm.Traffic.NodeB=Node then begin DX:=Arm.X0-Arm.X1;DZ:=Arm.Z0-Arm.Z1 end
        else Continue;
        Dist:=Hypot(DX,DZ);
        if (Dist<0.01) or (DX*U.Dir.X+DZ*U.Dir.Z<0.85*Dist) then Continue;
        U.Road:=Arm.WayId;
        if not ByRoad.TryGetValue(U.Road,Previous) then Previous:=-1;
        { A ramp may contain a second, identically long segment. Only
          the outermost transverse edge can be a road contact. }
        E:=Previous;
        while E>=0 do begin
          if (Edges[E].Deck=U.Deck) and
             (TVector3.DotProduct(Edges[E].Dir,U.Dir)>0.96) then begin
            if Along(Edges[E],U.P)>0 then begin
              U.Next:=Edges[E].Next;Edges[E]:=U
            end;
            Exit
          end;
          E:=Edges[E].Next
        end;
        U.Next:=Previous;
        if Count=Length(Edges) then SetLength(Edges,Max(8,Count*2));
        Edges[Count]:=U;ByRoad.AddOrSetValue(U.Road,Count);Inc(Count);
        Exit
      end;
    end;
  end;
  { A crosswalk or its corner fillet can reach under the first ordinary
    deck strip as well as the 2.5 m support. Keep the separate footbridge
    and paths below the deck, and never trim a disconnected high route. }
  procedure RegisterCrossings;
  var I,J,K,H:Integer;R:TTileRoadSeg;U:TSection;T,X:Single;
  begin
    MotorCount:=Count;
    for I:=0 to MotorCount-1 do begin
      U:=Edges[I];U.Walking:=True;
      if Abs(U.Grade)>0.055 then Continue;
      U.Depth:=BRIDGE_DECK_OVERLAP_M+2;
      for J:=0 to Model.RoadSegCount-1 do begin
        R:=Model.RoadSegs[J];
        if R.IsBridge or (R.WayId=0) or (R.Width>4) or
           ((R.Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
        T:=Along(U,Vector3(R.X0,0,R.Z0));X:=Across(U,Vector3(R.X0,0,R.Z0));
        if (T< -U.Depth-2) or (T>2) or (Abs(X)>U.HalfWidth+2) then begin
          T:=Along(U,Vector3(R.X1,0,R.Z1));X:=Across(U,Vector3(R.X1,0,R.Z1));
          if (T< -U.Depth-2) or (T>2) or (Abs(X)>U.HalfWidth+2) then Continue
        end;
        if not ByRoad.TryGetValue(R.WayId,H) then H:=-1;
        K:=H;
        while K>=0 do begin
          if (Edges[K].Deck=U.Deck) and (TVector3.DotProduct(Edges[K].Dir,U.Dir)>0.95) then Break;
          K:=Edges[K].Next
        end;
        if K>=0 then Continue;
        U.Road:=R.WayId;U.Next:=H;
        if Count=Length(Edges) then SetLength(Edges,Max(8,Count*2));
        Edges[Count]:=U;ByRoad.AddOrSetValue(U.Road,Count);Inc(Count)
      end
    end
  end;

  function Inside(const U:TSection;const H:TVector3):Boolean;inline;
  var T:Single;
  begin
    T:=Along(U,H);
    Result:=(T< -0.015) and (T>= -U.Depth+0.005)
      and (Abs(Across(U,H))<U.HalfWidth+0.03)
      and (Abs(H.Y-U.P.Y-T*U.Grade)<1.35) and
        (not U.Walking or (Abs(H.Y-U.P.Y-T*U.Grade)<0.65))
  end;

  procedure Blend(var Point:TMeshVertex;const U:TSection;BaseTerrain:Boolean);
  var D,T,H,W:Single;
  begin
    D:=Along(U,Point.Position);
    { The last terrain triangles can reach past the bearing by a metre
      or two. Avoid bringing a low bank up to the pavement. Limit small
      protrusions to the upper bank directly under this end of the deck.
      Leave water, the lower road and the outer slope at their own levels. }
    if BaseTerrain and (D<=0.10) then begin
      if D < -(BRIDGE_DECK_OVERLAP_M+2.0) then Exit;
      T:=Abs(Across(U,Point.Position))-U.HalfWidth;
      if T>=0.65 then Exit;
      H:=U.P.Y+U.Grade*D;
      if (Point.Position.Y<=H-0.04) or (Point.Position.Y>H+0.65) then Exit;
      W:=Fade((T-0.10)/0.55);
      Point.Position.Y:=Point.Position.Y+(H-0.04-Point.Position.Y)*W;
      Exit
    end;
    if (D< -U.Depth-0.15) or (D>10) then Exit;
    T:=Abs(Across(U,Point.Position))-U.HalfWidth;
    if T>1.8 then Exit;
    H:=U.P.Y+U.Grade*D;
    if Abs(H-Point.Position.Y)>=1.65 then Exit;
    W:=Fade((D-0.1)/9.9)*Fade(T/1.8)*Fade((Abs(H-Point.Position.Y)-1.35)/0.30);
    Point.Position.Y:=Point.Position.Y+(H-Point.Position.Y)*W;
    Point.Normal:=(Point.Normal*(1-W)+Vector3(-U.Dir.X*U.Grade,1,-U.Dir.Z*U.Grade)*W).Normalize;
  end;

  function Split(A,B:Integer;T:Single):Integer;
  var H:TMeshVertex;
  begin
    if T<=0.000001 then Exit(A);
    if T>=0.999999 then Exit(B);
    if Used>=Length(V) then begin
      SetLength(V,Used+256);SetLength(Mat,Length(V));
      if Length(Water)>0 then SetLength(Water,Length(V))
    end;
    H:=V[A];H.Position:=H.Position+(V[B].Position-H.Position)*T;
    H.Normal:=(H.Normal+(V[B].Normal-H.Normal)*T).Normalize;
    H.UV:=H.UV+(V[B].UV-H.UV)*T;
    V[Used]:=H;Mat[Used]:=Mat[A];
    if Length(Water)>0 then Water[Used]:=Water[A]+(Water[B]-Water[A])*T;
    Result:=Used;Inc(Used)
  end;

  procedure Emit(A,B,C:Integer);inline;
  begin
    if Written+3>Length(Idx) then SetLength(Idx,Written+768);
    Idx[Written]:=A;Idx[Written+1]:=B;Idx[Written+2]:=C;Inc(Written,3)
  end;

  procedure Fan(const Piece:TPiece;N:Integer);
  var L:Integer;
  begin
    for L:=2 to N-1 do
      if Abs(TVector3.CrossProduct(V[Piece[L-1]].Position-V[Piece[0]].Position,
             V[Piece[L]].Position-V[Piece[0]].Position).Y)>0.0000001 then
        Emit(Piece[0],Piece[L-1],Piece[L]);
  end;

  { Subtract the footprint of just this support from its connected
    approach. Keep strips outside the two side planes (flared shoulders). }
  procedure Trim(AA,BB,CC:Integer;const U:TSection);
  var Curr,OutPart,Rest:TPiece;N,NL,NR,Plane,J,A,B,C:Integer;T,F:Single;
    function Distance(Index:Integer):Single;
    begin
      case Plane of
        0:Result:=Along(U,V[Index].Position);
        1:Result:=Across(U,V[Index].Position)-U.HalfWidth;
        2:Result:=-Across(U,V[Index].Position)-U.HalfWidth;
        else Result:=-Along(U,V[Index].Position)-U.Depth;
      end;
    end;
  begin
    Curr[0]:=AA;Curr[1]:=BB;Curr[2]:=CC;N:=3;
    for Plane:=0 to 3 do begin
      NL:=0;NR:=0;A:=Curr[N-1];F:=Distance(A);
      for J:=0 to N-1 do begin
        B:=Curr[J];T:=Distance(B);
        if (F>0)<>(T>0) then begin
          C:=Split(A,B,F/(F-T));
          OutPart[NL]:=C;Inc(NL);Rest[NR]:=C;Inc(NR)
        end;
        if T>0 then begin OutPart[NL]:=B;Inc(NL) end
        else begin Rest[NR]:=B;Inc(NR) end;
        A:=B;F:=T
      end;
      Fan(OutPart,NL);
      if NR<3 then Exit;
      N:=NR;Curr:=Rest
    end
  end;

var Original:TMeshIndexArray;
begin
  Result:=0;Count:=0;
  V:=R.Mesh.Vertices;Original:=R.Mesh.Indices;Mat:=R.MatIds;Water:=R.WaterScale;
  if (Length(V)<>Length(Mat)) or ((Length(Water)>0) and (Length(Water)<>Length(V))) then Exit;
  ByRoad:=THead.Create;
  try
    { EmitDeckCore writes a two-triangle strip. Check geometry as well
      as ownership, so arbitrary triangles and short footbridges stay put. }
    for I:=0 to Length(Original) div 3-2 do begin
      K:=3*I;A:=Original[K];C:=Original[K+2];
      if (Original[K+3]<>A) or (Original[K+4]<>C) or
         (Mat[A]<GROUND_MAT_ROAD_MAJOR) or (Mat[A]>GROUND_MAT_ROAD_SERVICE) or
         not Bridges.TryGetValue(V[A].OsmId,L) then Continue;
      B:=Original[K+1];D:=Original[K+5];
      if (V[B].OsmId<>V[A].OsmId) or (V[C].OsmId<>V[A].OsmId) or
         (V[D].OsmId<>V[A].OsmId) then Continue;
      P:=(V[A].Position+V[B].Position)*0.5;Q:=(V[C].Position+V[D].Position)*0.5;
      Span:=Hypot(P.X-Q.X,P.Z-Q.Z);
      if Abs(Span-BRIDGE_DECK_OVERLAP_M)>0.022 then Continue;
      EndSection(P,Q,V[A].Position,V[B].Position,V[A].OsmId,L);
      EndSection(Q,P,V[C].Position,V[D].Position,V[A].OsmId,L);
    end;
    if Count=0 then Exit;
    RegisterCrossings;
    { Only upgrade an old, overlapping support. This also makes a second
      mount of the same in-memory model a no-op. }
    for I:=0 to Length(Original) div 3-1 do begin
      A:=Original[3*I];
      if (Mat[A]<GROUND_MAT_ROAD_MAJOR) or (Mat[A]>GROUND_MAT_ROAD_CYCLEWAY)
         or not ByRoad.TryGetValue(V[A].OsmId,J) then Continue;
      B:=Original[3*I+1];C:=Original[3*I+2];
      while J>=0 do begin
        S:=Edges[J];
        if (S.Walking=(Mat[A]>=GROUND_MAT_ROAD_FOOTWAY)) and not S.Active and
           (Min(Across(S,V[A].Position),Min(Across(S,V[B].Position),Across(S,V[C].Position)))<S.HalfWidth-0.002) and
           (Max(Across(S,V[A].Position),Max(Across(S,V[B].Position),Across(S,V[C].Position)))> -S.HalfWidth+0.002) and
           (Inside(S,V[A].Position) or Inside(S,V[B].Position) or Inside(S,V[C].Position)) then begin
          Edges[J].Active:=True;Inc(Result)
        end;
        J:=S.Next
      end
    end;
    if Result=0 then Exit;
    Used:=Length(V);Written:=0;
    SetLength(Idx,Length(Original)+768);
    for I:=0 to Length(Original) div 3-1 do begin
      A:=Original[3*I];B:=Original[3*I+1];C:=Original[3*I+2];
      J:=-1;
      if (Mat[A]>=GROUND_MAT_ROAD_MAJOR) and (Mat[A]<=GROUND_MAT_ROAD_CYCLEWAY)
         and ByRoad.TryGetValue(V[A].OsmId,K) then
        while K>=0 do begin
          S:=Edges[K];
          if S.Active and (S.Walking=(Mat[A]>=GROUND_MAT_ROAD_FOOTWAY)) and (Inside(S,V[A].Position) or Inside(S,V[B].Position)
            or Inside(S,V[C].Position)) then begin J:=K;Break end;
          K:=S.Next
        end;
      if J<0 then Emit(A,B,C) else Trim(A,B,C,Edges[J])
    end;
    SetLength(V,Used);SetLength(Mat,Used);SetLength(Idx,Written);
    if Length(Water)>0 then SetLength(Water,Used);
    for J:=0 to Count-1 do if Edges[J].Active then begin
      S:=Edges[J];
      for I:=0 to Used-1 do begin
        if (Abs(V[I].Position.X-S.P.X)>S.HalfWidth+12) or
           (Abs(V[I].Position.Z-S.P.Z)>S.HalfWidth+12) then Continue;
        if (V[I].OsmId=S.Road) or (not S.Walking and (Mat[I]<GROUND_MAT_ROAD_MAJOR) and (Mat[I]<>GROUND_MAT_WATER)) then
          Blend(V[I],S,(Mat[I]=GROUND_MAT_TERRAIN) and not S.Walking)
      end
    end;
    R.Mesh.AdoptGeometry(V,Idx);
    Model.SetMaterialIds(MeshIdx,Mat);Model.SetWaterScale(MeshIdx,Water)
  finally ByRoad.Free end
end;

function MatchDeckApproaches(Model:TTileModel):Integer;
var Bridges:THead;Links:array of Integer;I,J:Integer;Seg:TTileRoadSeg;R:TTileMeshRec;
begin
  Result:=0;
  { Legacy tiles only. New meshes were cut against the actual deck triangles
    before splitting. A per-tile reconstruction would trim them a second time. }
  if (Model=nil) or Model.BridgeSurfacesBaked then Exit;
  Bridges:=THead.Create;
  try
    for I:=0 to Model.RoadSegCount-1 do begin
      Seg:=Model.RoadSegs[I];
      if not Seg.IsBridge or (Seg.WayId=0) or (Seg.Width<3) or
         ((Seg.Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
      if Length(Links)=0 then SetLength(Links,Model.RoadSegCount);
      if not Bridges.TryGetValue(Seg.WayId,J) then J:=-1;
      Links[I]:=J;Bridges.AddOrSetValue(Seg.WayId,I)
    end;
    if Bridges.Count=0 then Exit;
    for I:=0 to Model.MeshCount-1 do begin
      R:=Model.Meshes[I];
      if (R.Mesh<>nil) and (Length(R.MatIds)>0) then
        Inc(Result,Repair(Model,I,R,Bridges,Links))
    end
  finally Bridges.Free end
end;
end.
