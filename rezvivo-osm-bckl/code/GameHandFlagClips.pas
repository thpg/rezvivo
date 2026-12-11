unit GameHandFlagClips;

{$mode objfpc}{$H+}

interface

uses Classes, CastleVectors, GameHandFlagGeometry;

type
  TFlagMotion = (fmCalm, fmBreeze, fmGust, fmStroke, fmReverse, fmSettle);
  TFlagPackedPoint = packed record X,Y,Z:SmallInt end;
  TFlagPackedFrame = array[0..FlagPointCount-1] of TFlagPackedPoint;

const
  FlagClipRate = 24;
  FlagClipWidths: array[0..3] of Single = (0.19,0.33,0.4125,0.5577);
  FlagDirections: array[TFlagMotion] of Integer = (1,8,8,6,6,6);
  FlagKeys: array[TFlagMotion] of Integer = (48,48,48,20,22,30);
  FlagMotionNames: array[TFlagMotion] of string[9] = ('calm','breeze','gust','stroke','reversal','settle');
  FlagQuantization = 16384;
  FlagClipHeader: packed array[0..7] of Byte =
    (Ord('R'),Ord('F'),Ord('C'),1,FlagColumns,FlagRows,FlagClipRate,Length(FlagClipWidths));

type
  { Unpacked once and shared read-only by all pose workers. Keys store offsets
    from the sewn edge in units of the representative cloth width. }
  TFlagClipBank = class
  private
    FKeys: array of TFlagPoints;
    FStart: array[0..High(FlagClipWidths),TFlagMotion] of Integer;
  public
    constructor Create(Source:TStream);
    procedure Sample(Size:Integer; Motion:TFlagMotion; Direction:Integer;
      Time, Width:Single; out Points:TFlagPoints);
  end;

  TFlagClipPlayer = class
  private
    FBank:TFlagClipBank;
    FValid,FMoving:Boolean;
    FSize,FDirection:Integer;
    FMotion:TFlagMotion;
    FWidth,FAge,FWindTime,FBlendAge,FQuiet,FCooldown,FSampleDebt:Single;
    FRevision:QWord;
    FVelocity,FStrokeDirection,FLastMarker,FLastOrigin:TVector3;
    FBlendFrom:TFlagPoints;
    procedure Select(Motion:TFlagMotion;Direction:Integer);
    procedure Ambient(const Grip:TFlagGrip;const Wind:TVector3);
  public
    Points:TFlagPoints;
    constructor Create(Bank:TFlagClipBank);
    procedure Reset;
    procedure Advance(const Grip:TFlagGrip;const Wind:TVector3;Dt,Width,Wave:Single);
    property Motion:TFlagMotion read FMotion;
    property Revision:QWord read FRevision;
  end;

function FlagDirectionVector(Motion:TFlagMotion; Index:Integer):TVector3;
function FlagClipFrameCount:Integer;

implementation

uses Math, SysUtils;

const BlendTime = 0.15;

function FlagClipFrameCount:Integer;
var M:TFlagMotion;
begin
  Result:=0;
  for M:=Low(M) to High(M) do Inc(Result,FlagDirections[M]*FlagKeys[M]);
  Result:=Result*Length(FlagClipWidths);
end;

function FlagDirectionVector(Motion:TFlagMotion; Index:Integer):TVector3;
const D:Single=0.70710678;
begin
  if Motion in [fmStroke,fmReverse,fmSettle] then
    case Index of
      0:Result:=Vector3(1,0,0);1:Result:=Vector3(-1,0,0);
      2:Result:=Vector3(0,1,0);3:Result:=Vector3(0,-1,0);
      4:Result:=Vector3(0,0,1);else Result:=Vector3(0,0,-1);
    end
  else case Index of
    0:Result:=Vector3(1,0,0);1:Result:=Vector3(D,0,D);
    2:Result:=Vector3(0,0,1);3:Result:=Vector3(-D,0,D);
    4:Result:=Vector3(-1,0,0);5:Result:=Vector3(-D,0,-D);
    6:Result:=Vector3(0,0,-1);else Result:=Vector3(D,0,-D);
  end;
end;

function LocalDirection(const Grip:TFlagGrip;const W:TVector3):TVector3;inline;
begin
  Result:=Vector3(TVector3.DotProduct(W,Grip.Right),TVector3.DotProduct(W,Grip.Up),
    TVector3.DotProduct(W,Grip.Front));
end;

function ClosestDirection(Motion:TFlagMotion;const Local:TVector3;Prior:Integer):Integer;
var I:Integer;Best,Dot:Single;
begin
  Result:=0;Best:=-1e20;
  for I:=0 to FlagDirections[Motion]-1 do begin
    Dot:=TVector3.DotProduct(Local,FlagDirectionVector(Motion,I));
    if I=Prior then Dot:=Dot+0.10; { angular hysteresis near sector boundaries }
    if Dot>Best then begin Result:=I;Best:=Dot end;
  end;
end;

constructor TFlagClipBank.Create(Source:TStream);
var Header:packed array[0..7] of Byte;Encoded:array of TFlagPackedFrame;
    Size,I,J,K,First:Integer;M:TFlagMotion;Pin,P:TVector3;
begin
  inherited Create;
  Source.ReadBuffer(Header,SizeOf(Header));
  if not CompareMem(@Header,@FlagClipHeader,SizeOf(Header)) or
     (Source.Size-Source.Position<>Int64(FlagClipFrameCount)*SizeOf(TFlagPackedFrame)) then
    raise EReadError.Create('Incompatible hand flag animation pack');
  SetLength(Encoded,FlagClipFrameCount);
  Source.ReadBuffer(Encoded[0],Length(Encoded)*SizeOf(TFlagPackedFrame));
  SetLength(FKeys,Length(Encoded));First:=0;
  for Size:=0 to High(FlagClipWidths) do for M:=Low(M) to High(M) do begin
    FStart[Size,M]:=First;
    for J:=0 to FlagDirections[M]*FlagKeys[M]-1 do begin
      K:=First+J;
      for I:=0 to FlagPointCount-1 do begin
        Pin:=FlagRestPoint(0,I div FlagColumns,0);
        with Encoded[K,I] do P:=Vector3(X/FlagQuantization,Y/FlagQuantization,Z/FlagQuantization);
        if I mod FlagColumns=0 then FKeys[K,I]:=TVector3.Zero
        else FKeys[K,I]:=(P-Pin)*(1/FlagClipWidths[Size]);
      end;
    end;
    Inc(First,FlagDirections[M]*FlagKeys[M]);
  end;
end;

procedure TFlagClipBank.Sample(Size:Integer;Motion:TFlagMotion;Direction:Integer;
  Time,Width:Single;out Points:TFlagPoints);
var Frame,Alpha:Single;A,B,Count,Start,I:Integer;Pin:TVector3;
begin
  Count:=FlagKeys[Motion];Frame:=Max(0.0,Time)*FlagClipRate;
  if Motion<=fmGust then Frame:=Frame-Floor(Frame/Count)*Count
  else Frame:=Min(Frame,Count-1.0);
  A:=Floor(Frame);B:=A+1;Alpha:=Frame-A;
  if B=Count then begin if Motion<=fmGust then B:=0 else B:=A end;
  Start:=FStart[Size,Motion]+Direction*Count;Inc(A,Start);Inc(B,Start);
  for I:=0 to High(Points) do begin
    if I mod FlagColumns=0 then Pin:=FlagRestPoint(0,I div FlagColumns,0);
    Points[I]:=Pin+(FKeys[A,I]+(FKeys[B,I]-FKeys[A,I])*Alpha)*Width;
  end;
end;

constructor TFlagClipPlayer.Create(Bank:TFlagClipBank);
begin inherited Create;FBank:=Bank end;

procedure TFlagClipPlayer.Reset;
begin FValid:=False end;

procedure TFlagClipPlayer.Select(Motion:TFlagMotion;Direction:Integer);
begin
  if (FMotion=Motion) and (FDirection=Direction) then Exit;
  FBlendFrom:=Points;FBlendAge:=0;FAge:=0;
  FMotion:=Motion;FDirection:=Direction;
end;

procedure TFlagClipPlayer.Ambient(const Grip:TFlagGrip;const Wind:TVector3);
var Local:TVector3;Speed:Single;M:TFlagMotion;Previous:Integer;
begin
  Local:=LocalDirection(Grip,Wind-FVelocity);
  Speed:=Local.Length;
  if (Speed<0.75) or ((FMotion=fmCalm) and (Speed<1.15)) then M:=fmCalm
  else if (Speed>4.8) or ((FMotion=fmGust) and (Speed>4.0)) then M:=fmGust
  else M:=fmBreeze;
  if FMotion=M then Previous:=FDirection else Previous:=-1;
  Select(M,ClosestDirection(M,Local.Normalize,Previous));
end;

procedure TFlagClipPlayer.Advance(const Grip:TFlagGrip;const Wind:TVector3;Dt,Width,Wave:Single);
var Marker,Direction:TVector3;Speed,Threshold,Alpha:Single;I,D:Integer;M:TFlagMotion;
begin
  { The marker includes wrist rotation as well as translation. Read the actual
    pole movement; animation speed alone cannot tell when a hand reverses. }
  Marker:=Grip.Origin+Grip.Up*FlagTop+Grip.Right*0.09;
  if not FValid or (FWidth<>Width) or (Dt<0) or (Dt>0.35) or
     ((Grip.Origin-FLastOrigin).LengthSqr>4) then begin
    FSize:=0;
    for I:=1 to High(FlagClipWidths) do
      if Abs(FlagClipWidths[I]-Width)<Abs(FlagClipWidths[FSize]-Width) then FSize:=I;
    FWidth:=Width;FMoving:=False;FVelocity:=TVector3.Zero;FQuiet:=0;FCooldown:=0;
    FStrokeDirection:=TVector3.Zero;FAge:=0;FMotion:=fmCalm;FDirection:=0;
    FWindTime:=Abs(Frac(Grip.Origin.X*0.071+Grip.Origin.Z*0.117))*2;
    Ambient(Grip,Wind);FBlendAge:=BlendTime;FSampleDebt:=1/FlagClipRate;FValid:=True;
  end else if Dt=0 then Exit
  else begin
    FSampleDebt:=FSampleDebt+Dt;
    FAge:=FAge+Dt;FBlendAge:=Min(BlendTime,FBlendAge+Dt);
    FCooldown:=Max(0,FCooldown-Dt);FWindTime:=FWindTime+Dt;
    if FWindTime>=2 then FWindTime:=FWindTime-2;
    FVelocity:=FVelocity+((Marker-FLastMarker)*(1/Dt)-FVelocity)*(1-Exp(-Dt/0.07));
    Speed:=FVelocity.Length;Threshold:=0.60-0.40*EnsureRange(Wave,0,1);
    if Speed>Threshold then begin
      Direction:=FVelocity*(1/Speed);
      if (not FMoving) or ((FCooldown<=0) and (TVector3.DotProduct(Direction,FStrokeDirection)<-0.20)) then begin
        M:=fmStroke;
        if (FMoving or ((FMotion=fmSettle) and (FAge<0.45))) and
           (TVector3.DotProduct(Direction,FStrokeDirection)<-0.20) then M:=fmReverse;
        D:=ClosestDirection(M,LocalDirection(Grip,Direction),-1);
        Select(M,D);FStrokeDirection:=Direction;FCooldown:=0.14;FMoving:=True;
      end;
      FQuiet:=0;
    end else if FMoving and (Speed<Threshold*0.65) then begin
      FQuiet:=FQuiet+Dt;
      if FQuiet>=0.11 then begin
        Select(fmSettle,ClosestDirection(fmSettle,LocalDirection(Grip,FStrokeDirection),-1));
        FMoving:=False;
      end;
    end;
    if (FMotion<=fmGust) or (FAge>=(FlagKeys[FMotion]-1)/FlagClipRate) then Ambient(Grip,Wind);
  end;
  FLastMarker:=Marker;FLastOrigin:=Grip.Origin;
  { The socket can update at display rate. The cloth publishes at most at the
    baked key rate, independently of how often any render pass draws it. }
  if FSampleDebt+1e-7<1/FlagClipRate then Exit;
  FSampleDebt:=Max(0.0,FSampleDebt-Floor((FSampleDebt+1e-7)*FlagClipRate)/FlagClipRate);
  Inc(FRevision);
  if FMotion<=fmGust then FBank.Sample(FSize,FMotion,FDirection,FWindTime,Width,Points)
  else FBank.Sample(FSize,FMotion,FDirection,FAge,Width,Points);
  if FBlendAge<BlendTime then begin
    Alpha:=FBlendAge/BlendTime;Alpha:=Alpha*Alpha*(3-2*Alpha);
    for I:=0 to High(Points) do Points[I]:=FBlendFrom[I]+(Points[I]-FBlendFrom[I])*Alpha;
  end;
end;

end.
