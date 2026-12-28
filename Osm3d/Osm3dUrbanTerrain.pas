unit Osm3dUrbanTerrain;

{$mode objfpc}{$H+}

interface

uses Math, Osm3dHeightmap, Osm3dOsmData;

{ Suppress roof returns in a noisy surface DEM before deriving water, roads,
  abutments and the terrain mesh. Returns the number of adjusted samples.
  The input is the source grid, before the measured road/FIT overlays. }
function ConditionUrbanHeights(HM: THeightmap; Dataset: TOSMDataset;
  MetresPerDegreeLon: Double; SourceMarginPx: Integer = 0): Integer;

implementation

type
  TGrid = array of Single;
  TFilterMode = (fmMean, fmMin, fmMax);

function Weight(const X: Double): Double; inline;
begin
  if X <= 0 then Exit(0);
  if X >= 1 then Exit(1);
  Result := X * X * (3 - 2 * X)
end;

{ Separable box average, minimum or maximum. Replicate edge samples for the average.
  The deque makes the cost independent of the window size. }
procedure Filter(var A, Scratch: TGrid; W, H, R: Integer; Mode: TFilterMode = fmMean);
var
  Queue: array of Integer;
  Sign: Single;
  procedure Axis(const Src: TGrid; var Dest: TGrid;
    Lines, Len, Delta, Stride: Integer);
  var
    L, Base, I, J, P, First, Last, A0, A1: Integer;
    S, Scale: Double;
  begin
    Scale := 1.0 / (2 * R + 1);
    for L := 0 to Lines - 1 do
    begin
      Base := L * Delta;
      if Mode <> fmMean then
      begin
        First := 0; Last := -1; J := 0;
        for I := 0 to Len - 1 do
        begin
          while (First <= Last) and (Queue[First] < I - R) do Inc(First);
          while (J <= I + R) and (J < Len) do
          begin
            P := Base + J * Stride;
            while (Last >= First) and
              (Sign * Src[Base + Queue[Last] * Stride] >= Sign * Src[P]) do Dec(Last);
            Inc(Last); Queue[Last] := J; Inc(J)
          end;
          Dest[Base + I * Stride] := Src[Base + Queue[First] * Stride]
        end
      end else
      begin
        S := (R + 1.0) * Src[Base];
        for J := 1 to R do S := S + Src[Base + Min(J, Len-1) * Stride];
        for I := 0 to Len - 1 do
        begin
          Dest[Base + I * Stride] := S * Scale;
          A0 := Base + Max(0, I - R) * Stride;
          A1 := Base + Min(Len-1, I + R + 1) * Stride;
          S := S - Src[A0] + Src[A1]
        end
      end
    end
  end;
begin
  if R <= 0 then Exit;
  if Mode = fmMax then Sign := -1 else Sign := 1;
  SetLength(Scratch, W * H);
  if Mode <> fmMean then SetLength(Queue, Max(W,H));
  Axis(A, Scratch, H, W, W, 1);
  Axis(Scratch, A, W, H, 1, W)
end;

function ConditionUrbanHeights(HM: THeightmap; Dataset: TOSMDataset;
  MetresPerDegreeLon: Double; SourceMarginPx: Integer): Integer;
var
  W, H, X, Y, I, N, Occupied, R0, R1, R2: Integer;
  Way: TOSMWay;
  Rel: TOSMRelation;
  Member: TOSMRelationMember;
  Step, PointsPerHa, Dx, Dy, Blend, Ground, Confidence: Double;
  Mask, Z, Temp, Work, Scratch: TGrid;
  Wide: Boolean;
  function Radius(M: Double): Integer; inline;
  begin
    { Rounded bounds of neighbouring copies of the same source grid can
      put the radius just to either side of an integer sample count. }
    Result := Trunc((M / Step) * 1.0000001)
  end;
  procedure MarkOutline(A: TOSMWay);
  var
    K, J, Count, U, V, Idx: Integer;
    Node: TOSMNode;
    PX, PY, LastX, LastY, DX, DY: Single;
    HaveLast: Boolean;
  begin
    if A = nil then Exit;
    HaveLast := False;
    for K := 0 to High(A.NodeRefs) do
    begin
      Node := Dataset.FindNode(A.NodeRefs[K]);
      if (Node = nil) or not THeightmapSampler.LatLonToPixel(HM, Node.Position, PX, PY) then
      begin HaveLast := False; Continue end;
      if not HaveLast then begin LastX := PX; LastY := PY end;
      DX := PX - LastX; DY := PY - LastY;
      Count := EnsureRange(Ceil(Max(Abs(DX),Abs(DY))),1,W+H);
      for J := 1 to Count do
      begin
        U := Floor(LastX + DX * J / Count + 0.5);
        V := Floor(LastY + DY * J / Count + 0.5);
        if (U < 0) or (U >= W) or (V < 0) or (V >= H) then Continue;
        if Mask = nil then SetLength(Mask,N);
        Idx := V * W + U;
        if Mask[Idx] = 0 then begin Mask[Idx] := 1; Inc(Occupied) end
      end;
      LastX := PX; LastY := PY; HaveLast := True
    end
  end;
begin
  Result := 0;
  if (HM = nil) or (Dataset = nil) or (Dataset.Ways.Count = 0) then Exit;
  W := HM.Width; H := HM.Height;
  if (W < 8) or (H < 8) then Exit;
  Step := HM.RangeLon * MetresPerDegreeLon / W;
  if (Step < 1) or (Step > 25) then Exit;

  { Mark exterior outlines on the DEM grid. Long straight walls and
    multipolygons with untagged member ways count too. Shared nodes,
    duplicate tags and oversampling still contribute only once per cell. }
  N := W * H;
  Mask := nil;
  Occupied := 0;
  for Way in Dataset.Ways.Values do
    if (Way <> nil) and Way.Tags.HasKey('building') and
       not Way.Tags.HasKeyValue('building','no') and Way.IsClosed then MarkOutline(Way);
  for Rel in Dataset.Relations.Values do
    if (Rel <> nil) and Rel.Tags.HasKey('building') and
       not Rel.Tags.HasKeyValue('building','no') and Rel.Tags.HasKeyValue('type','multipolygon') then
      for Member in Rel.Members do
        if (Member.Kind = omkWay) and ((Member.Role = 'outer') or (Member.Role = '')) then
          MarkOutline(Dataset.FindWay(Member.Ref));
  if Occupied < 8 then Exit;

  { Keep all OSM-dependent filters inside the 220 m generation halo.
    Use the session's common metric scale, never a per-block latitude. }
  Filter(Mask, Scratch, W,H,Radius(120));
  Filter(Mask, Scratch, W,H,Radius(80));
  PointsPerHa := 10000.0 / Sqr(Step);
  Occupied := 0;
  for I := 0 to N-1 do
  begin
    Mask[I] := Mask[I] * PointsPerHa - 2.0;
    if Mask[I] > 0 then Inc(Occupied)
  end;
  if Occupied = 0 then Exit;

  SetLength(Z,N);
  for Y := 0 to H-1 do
    for X := 0 to W-1 do Z[Y*W+X] := HM[X,Y];

  { A clean plane including a sustained climb has zero local residual.
    In hilly towns also retain a sustained large-scale slope. }
  Temp := Copy(Z,0,N);
  Filter(Temp, Scratch, W,H,Radius(50));
  for I := 0 to N-1 do Temp[I] := Abs(Z[I] - Temp[I]);
  Filter(Temp, Scratch, W,H,Radius(90));
  Filter(Temp, Scratch, W,H,Radius(60));

  { Measure grade on the lower envelope. A single high roof covering
    most of a city block must not classify itself as a hillside. }
  { With whole neighbouring DEMs already resident a morphological opening
    removes contiguous city blocks. Dilation after erosion restores the
    elevation of a planar slope. No larger OSM query or extra height tiles.
    A cropped source uses the bounded local estimator. }
  R0 := Radius(315); R1 := Radius(100); R2 := Radius(76);
  Wide := (SourceMarginPx >= 2*R0 + R1 + R2 + 1);
  if not Wide then begin R0 := Radius(151); R1 := Radius(38); R2 := Radius(21) end;
  Work := Copy(Z,0,N);
  Filter(Work, Scratch, W,H,R0,fmMin);
  if Wide then Filter(Work, Scratch, W,H,R0,fmMax);
  Filter(Work, Scratch, W,H,R1);
  { A cut through a continuous row of tall roofs can also leave a false
    step at the edge of the minimum window. A genuine steep slope must be
    present in both the low envelope and the wider topography. }
  Filter(Z, Scratch, W,H,Radius(124));
  Filter(Z, Scratch, W,H,Radius(68));
  for Y := 0 to H-1 do
    for X := 0 to W-1 do
    begin
      I := Y * W + X;
      Confidence := Weight(Mask[I] / (5.5 - 3.0 * Weight((Temp[I] - 1.7) / 1.5))) *
                    Weight((Temp[I] - 0.75) / 0.95);
      { A wide block of similar roofs is quieter in the middle than on
        the perimeter. Use the broad mean's excess over the opened DEM
        as a second signal only in dense, noisy districts. The cropped
        fallback has erosion only and cannot distinguish a long climb.
        Keep both the hillside veto below and the original OSM halo. }
      if Wide and (Mask[I] > 9) and (Z[I] - Work[I] > 4) then
        Confidence := Max(Confidence, Weight((Mask[I]-9) / 10) *
          Weight((Temp[I]-0.30) / 0.56) * Weight((Z[I]-Work[I]-4) / 4));
      Mask[I] := Confidence;
      Dx := Work[Y*W + Min(W-1,X+1)] - Work[Y*W + Max(0,X-1)];
      Dy := Work[Min(H-1,Y+1)*W + X] - Work[Max(0,Y-1)*W + X];
      Temp[I] := Sqrt(Dx*Dx + Dy*Dy) / (2.0 * Step)
    end;
  Filter(Temp, Scratch, W,H,R2);
  Occupied := 0;
  for Y := 0 to H-1 do
  for X := 0 to W-1 do
  begin
    I := Y * W + X;
    Dx := Z[Y*W + Min(W-1,X+1)] - Z[Y*W + Max(0,X-1)];
    Dy := Z[Min(H-1,Y+1)*W + X] - Z[Max(0,Y-1)*W + X];
    Blend := Min(Temp[I], Sqrt(Dx*Dx + Dy*Dy) / (2.0 * Step));
    Mask[I] := Mask[I] * Weight((0.145 - Blend) / 0.065);
    if Mask[I] > 0 then Inc(Occupied)
  end;
  if Occupied = 0 then Exit;

  { A smoothed lower envelope rejects roof clusters wider than a street.
    A small contribution from the broad mean retains long gentle changes.
    Filter once on the worker, never per road vertex or rendered frame. }
  Filter(Work, Scratch, W,H,R2);
  for Y := 0 to H-1 do
    for X := 0 to W-1 do
    begin
      I := Y * W + X;
      Blend := Mask[I];
      if Blend <= 0 then Continue;
      Ground := 0.91 * Work[I] + 0.09 * Z[I];
      HM[X,Y] := HM[X,Y] + (Ground - HM[X,Y]) * Blend;
      Inc(Result)
    end
end;

end.
