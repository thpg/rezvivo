program MeshIndexRangeCullingTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, CastleFrustum,
  CastleInternalGeometryArrays, CastleInternalMeshIndexRanges;

const Triangles = 128 * 64;
type TPolygon = array[0..15] of TVector4;
var A: TGeometryArrays; R, Padded, Merged: TStaticMeshIndexRanges;
  I, J, K, View, Count, PreviousEnd, Selected, Visible, ViewsWithCulling: Integer;
  X, Z, Angle, C, S: Single; P: TVector3; M: TMatrix4; F: TFrustum;
  Range: TMeshIndexRange; Kept, MergedKept, Submitted: array of Boolean;
  Groups, Bad:TStaticMeshIndexRanges;
  Ends:TOpaqueGroupEnds;
  First,Last,Seen:Integer;
  Flipped:Boolean;

procedure Require(const Condition: Boolean; const MessageText: string);
begin if not Condition then raise Exception.Create(MessageText) end;

function PlaneDistance(const P: TVector4; const Plane: Integer): Single;
begin
  case Plane of
    0: Result := P.W + P.X;
    1: Result := P.W - P.X;
    2: Result := P.W + P.Y;
    3: Result := P.W - P.Y;
    4: Result := P.W + P.Z;
    else Result := P.W - P.Z;
  end;
end;

{ Independent homogeneous polygon clipping, rather than reusing the
  culler's box test, detects missing near-plane-crossing triangles. }
function TriangleVisible(const Triangle: Integer; const Matrix: TMatrix4): Boolean;
var V, OutV: TPolygon; N, OutN, Plane, I, J: Integer;
  D, LastD, T: Single; P: TVector3;
begin
  N := 3;
  for I := 0 to 2 do
  begin
    P := A.Position(A.Indexes[Triangle * 3 + I])^;
    V[I] := Matrix * Vector4(P.X, P.Y, P.Z, 1);
  end;
  for Plane := 0 to 5 do
  begin
    OutN := 0;
    J := N - 1;
    LastD := PlaneDistance(V[J], Plane);
    for I := 0 to N - 1 do
    begin
      D := PlaneDistance(V[I], Plane);
      if (D >= 0) <> (LastD >= 0) then
      begin
        T := LastD / (LastD - D);
        OutV[OutN] := V[J] + (V[I] - V[J]) * T;
        Inc(OutN);
      end;
      if D >= 0 then begin OutV[OutN] := V[I]; Inc(OutN) end;
      J := I; LastD := D;
    end;
    if OutN = 0 then Exit(False);
    V := OutV; N := OutN;
  end;
  Result := True;
end;

begin
  A := TGeometryArrays.Create;
  R := nil; Padded := nil; Merged := nil; Groups:=nil; Bad:=nil;
  try
    A.Primitive := gpTriangles;
    A.Indexes := TGeometryIndexList.Create;
    A.Indexes.Count := Triangles * 3;
    for I := 0 to Triangles * 3 - 1 do A.Indexes[I] := I;
    A.Count := Triangles * 3;
    for I := 0 to Triangles - 1 do
    begin
      X := (I mod 128) * 2 - 128;
      Z := (I div 128) * 2 - 64;
      for J := 0 to 2 do
      begin
        P := Vector3(X, Sin(X * 0.08) * 2 + Cos(Z * 0.08), Z);
        if J = 1 then P.X := P.X + 1.8;
        if J = 2 then P.Z := P.Z + 1.8;
        A.Position(I * 3 + J)^ := P;
      end;
    end;
    R := TStaticMeshIndexRanges.Create(A, 0);
    Padded := TStaticMeshIndexRanges.Create(A, 4);
    Merged := TStaticMeshIndexRanges.Create(A, 0);
    Require(R.IndexCount = Triangles * 3, 'Index count differs');
    SetLength(Kept, Triangles);
    SetLength(MergedKept, Triangles);
    SetLength(Ends,64);
    for I:=0 to 63 do Ends[I]:=(I+1)*128;
    Groups:=TStaticMeshIndexRanges.Create(A,0,Ends);
    { An incomplete or unsorted partition must never omit geometry. }
    Ends[14]:=Ends[13]-1;
    Bad:=TStaticMeshIndexRanges.Create(A,0,Ends);
    Ends:=nil;
    SetLength(Submitted,Triangles);
    Flipped:=False;
    ViewsWithCulling := 0;
    for View := 0 to 31 do
    begin
      Angle := View * Pi / 16;
      C := Cos(Angle); S := Sin(Angle);
      M := TMatrix4.Identity;
      M.Data[0,0] := C / 45; M.Data[2,0] := S / 45;
      M.Data[0,2] := -S / 30; M.Data[2,2] := C / 30;
      M.Data[1,1] := 0.1;
      M.Data[3,0] := Sin(Angle * 2) * 0.7;
      M.Data[3,2] := Cos(Angle * 2) * 0.8;
      if View >= 16 then
      begin
        { Perspective divide, including triangles crossing the near plane. }
        M.Data[0,3] := -S * 0.008;
        M.Data[2,3] := C * 0.008;
      end;
      F.Init(M);
      R.Select(F);
      Padded.Select(F);
      Merged.Select(F, 512, 1024);
      Bad.Select(F);
      Require((Bad.RangeCount=R.RangeCount) and
        (Bad.SelectedIndexCount=R.SelectedIndexCount),'Invalid metadata changed draw');
      Groups.Select(F);
      FillChar(Submitted[0],Length(Submitted)*SizeOf(Boolean),0);
      Seen:=0; Last:=-1;
      for I:=0 to Groups.RangeCount-1 do begin
        First:=PtrUInt(PPointer(PtrUInt(Groups.DrawOffsets)+PtrUInt(I)*SizeOf(Pointer))^) div
          (3*SizeOf(TGeometryIndex));
        Require((First mod 128=0) and (First+128<=Triangles),'Split or invalid opaque group');
        Require(PLongInt(PtrUInt(Groups.DrawCounts)+PtrUInt(I)*SizeOf(LongInt))^=384,'Wrong opaque count');
        Require(not Submitted[First],'Repeated opaque group');
        for J:=First to First+127 do Submitted[J]:=True;
        Inc(Seen,384);
        if First<Last then Flipped:=True;
        if View=0 then Require(First>Last,'Far-to-near opaque order');
        if (View=16) and (Last>=0) then Require(First<Last,'Did not reverse with view');
        Last:=First;
      end;
      Require(Seen=Groups.SelectedIndexCount,'Wrong opaque submission count');
      FillChar(Kept[0], Length(Kept) * SizeOf(Boolean), 0);
      FillChar(MergedKept[0], Length(MergedKept) * SizeOf(Boolean), 0);
      Count := 0; PreviousEnd := 0;
      for I := 0 to R.RangeCount - 1 do
      begin
        Range := R.Ranges[I];
        Require((Range.First mod 3 = 0) and (Range.Count mod 3 = 0), 'Broken triangle range');
        Require(Range.First >= PreviousEnd, 'Ranges overlap/reorder');
        Require(Range.First + Range.Count <= R.IndexCount, 'Range overflow');
        Require(PLongInt(PtrUInt(R.DrawCounts) + PtrUInt(I) * SizeOf(LongInt))^ = LongInt(Range.Count),
          'Multi-draw count differs');
        Require(PtrUInt(PPointer(PtrUInt(R.DrawOffsets) + PtrUInt(I) * SizeOf(Pointer))^) =
          PtrUInt(Range.First) * SizeOf(TGeometryIndex), 'Multi-draw offset differs');
        for J := Range.First div 3 to (Range.First + Range.Count) div 3 - 1 do Kept[J] := True;
        PreviousEnd := Range.First + Range.Count;
        Inc(Count, Range.Count);
      end;
      Require(Count = R.SelectedIndexCount, 'Count differs');
      Require(Padded.SelectedIndexCount >= R.SelectedIndexCount, 'Padding removed geometry');
      for I := 0 to Merged.RangeCount - 1 do
      begin
        Range := Merged.Ranges[I];
        for J := Range.First div 3 to (Range.First + Range.Count) div 3 - 1 do MergedKept[J] := True;
      end;
      Visible := 0;
      for K := 0 to Triangles - 1 do
        if TriangleVisible(K, M) then
        begin
          Inc(Visible);
          Require(Kept[K], Format('Visible triangle omitted: view %d triangle %d', [View, K]));
          Require(MergedKept[K], 'Gap merging omitted visible triangle');
          Require(Submitted[K],Format('Opaque group omitted visible triangle %d at view %d',[K,View]));
        end;
      Require(Visible > 0, 'Empty fixture view');
      if R.SelectedIndexCount < R.IndexCount then Inc(ViewsWithCulling);
    end;
    Require(ViewsWithCulling > 0, 'Fixture did not cull');
    Require(Flipped,'No view-dependent opaque ordering');
    Groups.Select(F,0,1);
    Require((Groups.RangeCount=1) and (Groups.SelectedIndexCount=Groups.IndexCount),
      'Fragmentation fallback should draw the original mesh');
    { Selection only needs the tiny hierarchy after upload frees all arrays. }
    Selected := R.SelectedIndexCount;
    A.FreeData;
    R.Select(F);
    Require(R.SelectedIndexCount = Selected, 'Selection depends on freed arrays');
    Writeln('PASS: 32 views, independent homogeneous triangle clipping, unchanged index order, padding, multi-draw counts/offsets, gap merging, freed source arrays');
  finally Bad.Free;Groups.Free;Merged.Free; Padded.Free; R.Free; A.Free end;
end.
