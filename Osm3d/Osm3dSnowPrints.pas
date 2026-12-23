unit Osm3dSnowPrints;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors;

const
  SnowPrintLimit = 24;
  SnowPrintRange = 14;
  { Two bounds, then two axes with 16 one-dimensional bins each. }
  SnowPrintFirst = 10;

type
  TSnowPrintRows = array[0..SnowPrintFirst+SnowPrintLimit-1] of TVector4;
  TSnowPrintList = record
  private
    FEye: TVector3;
    FCount,FLast: Integer;
    FDistance2: array[0..SnowPrintLimit-1] of Single;
    FRows: TSnowPrintRows;
  public
    procedure BeginFrame(const Camera: TVector3);
    procedure Offer(const PointAndHeading: TVector4; Radius: Single);
    procedure Publish;
    function Count: Integer;inline;
  end;

{ Updated on the main thread. The effect consumes a compact, stable
  snapshot when rendering. A change of viewing angle does not reorder it. }
var
  SnowPrintRows: TSnowPrintRows;
  SnowPrintRevision: QWord;

procedure ClearSnowPrints;

implementation

uses Math, SysUtils;

procedure ClearSnowPrints;
begin
  if SnowPrintRows[0].W=0 then Exit;
  SnowPrintRows[0]:=TVector4.Zero;
  SnowPrintRows[1]:=TVector4.Zero;
  Inc(SnowPrintRevision);
end;

function TSnowPrintList.Count: Integer;
begin
  Result:=FCount;
end;

procedure TSnowPrintList.BeginFrame(const Camera: TVector3);
begin
  FEye:=Camera;
  FCount:=0;
  FLast:=0;
end;

procedure TSnowPrintList.Offer(const PointAndHeading: TVector4; Radius: Single);
var S:Single;I,J:Integer;
begin
  S:=Sqr(PointAndHeading.X-FEye.X)+Sqr(PointAndHeading.Y-FEye.Y)+Sqr(PointAndHeading.Z-FEye.Z);
  if S>Sqr(SnowPrintRange) then Exit;
  if FCount=SnowPrintLimit then begin
    if S>=FDistance2[FLast] then Exit;
    I:=FLast;
  end else begin
    I:=FCount;
    Inc(FCount);
  end;
  FDistance2[I]:=S;
  if I=FLast then begin
    for J:=0 to FCount-1 do if FDistance2[J]>FDistance2[FLast] then FLast:=J;
  end else if FDistance2[I]>FDistance2[FLast] then FLast:=I;
  FRows[I+SnowPrintFirst]:=PointAndHeading;
  { XYZ in the simulation's local metre frame, radius in millimetres,
    yaw [-pi,pi] in the fractional part, away from either integer. }
  FRows[I+SnowPrintFirst].W:=Round(EnsureRange(Radius,0.015,0.065)*1000)+0.5+
    EnsureRange(PointAndHeading.W,-Pi,Pi)*(0.45/Pi);
end;

procedure TSnowPrintList.Publish;
var Lo,Hi:TVector3; I:Integer; Size:SizeInt;R:Single;
  procedure Bin(Base:Integer;Coord,MinP,MaxP:Single);
  var K,A,B:Integer;Mask:Cardinal;
  begin
    A:=Max(0,Floor((Coord-MinP-R)*16/(MaxP-MinP)));
    B:=Min(15,Floor((Coord-MinP+R)*16/(MaxP-MinP)));
    Mask:=Cardinal(1) shl (I-SnowPrintFirst);
    for K:=A to B do
      FRows[Base+K div 4].Data[K mod 4]+=Mask;
  end;
begin
  if FCount=0 then begin ClearSnowPrints; Exit end;
  Lo:=Vector3(FRows[SnowPrintFirst].X,FRows[SnowPrintFirst].Y,FRows[SnowPrintFirst].Z);
  Hi:=Lo;
  for I:=SnowPrintFirst+1 to FCount+SnowPrintFirst-1 do with FRows[I] do begin
    Lo.X:=Min(Lo.X,X);Hi.X:=Max(Hi.X,X);
    Lo.Y:=Min(Lo.Y,Y);Hi.Y:=Max(Hi.Y,Y);
    Lo.Z:=Min(Lo.Z,Z);Hi.Z:=Max(Hi.Z,Z);
  end;
  FRows[0]:=Vector4(Lo.X-0.12,Lo.Y-0.23,Lo.Z-0.12,FCount);
  FRows[1]:=Vector4(Hi.X+0.12,Hi.Y+0.23,Hi.Z+0.12,0);
  Size:=(FCount+SnowPrintFirst)*SizeOf(TVector4);
  { No change during a paused simulation, including a stationary camera. }
  if (SnowPrintRows[0].W=FCount) and
    CompareMem(@SnowPrintRows[SnowPrintFirst],@FRows[SnowPrintFirst],FCount*SizeOf(TVector4)) then Exit;
  { A bit identifies one stamp. Each 24-bit set is exactly representable
    as a Single, including the all-ones set. Intersect X and Z in GLSL. }
  FillChar(FRows[2],8*SizeOf(TVector4),0);
  for I:=SnowPrintFirst to SnowPrintFirst+FCount-1 do begin
    R:=Floor(FRows[I].W)*0.00165+0.006;
    Bin(2,FRows[I].X,FRows[0].X,FRows[1].X);
    Bin(6,FRows[I].Z,FRows[0].Z,FRows[1].Z);
  end;
  Move(FRows[0],SnowPrintRows[0],Size);
  Inc(SnowPrintRevision);
end;

end.
