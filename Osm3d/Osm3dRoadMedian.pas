unit Osm3dRoadMedian;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

{ Paint for a continuous carriageway carried by several directed OSM ways.
  The asphalt union may give either ribbon (or the next linked way) the
  triangles along the seam. Never use the final triangle's owner or UV as
  the axis. Fit one signed distance field to the *two* actual inside edges
  while the tile is being prepared. No new mesh, draw call or per-frame CPU. }
interface

uses Math, Osm3dTileX3D, Osm3dVehicleData, Osm3dRoadSurface;

type
  TMedianRibbons=record
  private type
    TEdge=record
      Next,Layer,Bank:Integer;
      X,Z,UX,UZ,Len,Half0,Half1:Single;
    end;
    TPair=record
      Head:Integer;
      BaseX,BaseZ,MinX,MinZ,MaxX,MaxZ:Single;
    end;
  private
    Groups:array of TPair;
    Edges:array of TEdge;
    Count:Integer;
  public
    function Add(const S:TTileRoadSeg):Integer;
    function Paint(Layer:Integer;X,Z:Single;out Distance:Single):Boolean;
    function Active:Boolean;inline;
  end;

function StreetMedian(Id:Int64):Integer;

implementation

function StreetMedian(Id:Int64):Integer;
begin
  case Id of
    {$I landmarks/GardenRingDividers.inc}
    else Result:=0
  end
end;

function TMedianRibbons.Active:Boolean;
begin
  Result:=Count>1
end;

function TMedianRibbons.Add(const S:TTileRoadSeg):Integer;
var G:Integer;L,Ax,Az,Bx,Bz:Single;
begin
  Result:=0;
  if (S.Width<8) or (S.Surface.ForwardLanes<3) or
     (S.Surface.BackwardLanes<>0) or (S.Surface.Marked<>1) or
     ((S.Traffic.Flags and (TRAFFIC_TUNNEL or TRAFFIC_ROUNDABOUT))<>0) then Exit;
  G:=StreetMedian(S.WayId);if G=0 then Exit;
  L:=Hypot(S.X1-S.X0,S.Z1-S.Z0);if L<0.05 then Exit;
  if G>=Length(Groups) then SetLength(Groups,G+4);
  if Count=Length(Edges) then SetLength(Edges,32+Count*2);
  with Edges[Count] do begin
    Layer:=S.Traffic.Layer;
    X:=S.X0;Z:=S.Z0;Len:=L;UX:=(S.X1-X)/L;UZ:=(S.Z1-Z)/L;
    Half0:=0.5*RoadWidthAt(S.Surface,S.Width,0);
    Half1:=0.5*RoadWidthAt(S.Surface,S.Width,1);
    Ax:=X+UZ*Half0;Az:=Z-UX*Half0;
    Bx:=S.X1+UZ*Half1;Bz:=S.Z1-UX*Half1;
    Next:=Groups[G].Head;
    if Next=0 then begin
      Groups[G].MinX:=Ax;Groups[G].MaxX:=Ax;
      Groups[G].MinZ:=Az;Groups[G].MaxZ:=Az;
      Groups[G].BaseX:=UX;Groups[G].BaseZ:=UZ
    end;
    Bank:=Ord(UX*Groups[G].BaseX+UZ*Groups[G].BaseZ<0)
  end;
  with Groups[G] do begin
    MinX:=Min(MinX,Min(Ax,Bx));MaxX:=Max(MaxX,Max(Ax,Bx));
    MinZ:=Min(MinZ,Min(Az,Bz));MaxZ:=Max(MaxZ,Max(Az,Bz));
    Inc(Count);Head:=Count
  end;
  Result:=G
end;

function TMedianRibbons.Paint(Layer:Integer;X,Z:Single;out Distance:Single):Boolean;
{ Project onto each inside border, preserving a common sign even when the
  owning way changes. A and B have opposed unit normals. The sum of the two
  distances measures overlap, their half difference gives the centreline.
  Extra reach across a ribbon is for interpolation on wide triangles only.
  Reject a gap along the road, wrong level, a physical island and a fork. }
var G,I,J:Integer;E:TEdge;
    T,DX,DZ,EndGap,D,Error,Separation,Best:Single;
    V:array[0..1] of record Index:Integer;Dist,Score,Gap:Single end;
begin
  Result:=False;Distance:=0;Best:=1e6;
  for G:=1 to High(Groups) do begin
    with Groups[G] do begin
      if (Head=0) or (X<MinX-26) or (X>MaxX+26) or
         (Z<MinZ-26) or (Z>MaxZ+26) then Continue;
      I:=Head
    end;
    V[0].Index:=-1;V[1].Index:=-1;
    V[0].Score:=676;V[1].Score:=676;
    while I<>0 do begin
      Dec(I);J:=I;E:=Edges[J];I:=E.Next;
      if E.Layer<>Layer then Continue;
      DX:=X-E.X;DZ:=Z-E.Z;T:=DX*E.UX+DZ*E.UZ;
      if (T< -3) or (T>E.Len+3) then Continue;
      EndGap:=T-EnsureRange(T,0,E.Len);
      D:=DZ*E.UX-DX*E.UZ+E.Half0+(E.Half1-E.Half0)*((T-EndGap)/E.Len);
      Error:=Sqr(EndGap)+Sqr(D);
      if Error<V[E.Bank].Score then with V[E.Bank] do begin
        Index:=J;Dist:=D;Score:=Error;Gap:=EndGap
      end
    end;
    I:=V[0].Index;J:=V[1].Index;
    if (I<0) or (J<0) or (Edges[I].UX*Edges[J].UX+Edges[I].UZ*Edges[J].UZ> -0.97) then Continue;
    Separation:=V[0].Dist+V[1].Dist;
    if (Separation< -0.18) or (Separation>2.70) then Continue;
    D:=0.5*(V[0].Dist-V[1].Dist);
    Error:=Sqr(D)+Sqr(V[0].Gap)+Sqr(V[1].Gap);
    if Error<Best then begin Best:=Error;Distance:=D;Result:=True end
  end
end;

end.
