unit Osm3dParkingPaint;
{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dVehicleData;

type
  { Recovered in tile-local metres. Only used while preparing paved surfaces.
    The original model and its vehicle array may be released afterwards. }
  TParkingPaint = class
  private
    type
      TPlane = record
        SourceId:Int64;
        X,Z,C,S:Single;
        Lo,Hi:TVector3;
        Count,Next:Integer;
      end;
    var
      Planes:array of TPlane;
      Start:array of Integer;
      InvEast:Single;
    function Bucket(Source:Int64):Integer;inline;
  public
    constructor Create(const Cars:TTileVehicles;EastScale:Single);
    function Project(const P:TVector3;Source:Int64;out UV:TVector2):Boolean;
  end;

implementation
uses Math;

function TParkingPaint.Bucket(Source:Int64):Integer;
begin
  Result:=Integer((QWord(Source) xor (QWord(Source) shr 17)) and QWord(High(Start)));
end;

constructor TParkingPaint.Create(const Cars:TTileVehicles;EastScale:Single);
var
  I,J,K,N,NPlane:Integer;
  Angle,Cosine,Sine:Single;
  Delta,Q:TVector3;
  Reverse:Boolean;
  function OnGrid(A:Single):Boolean;inline;
  begin Result:=Abs(A-Round(A))<0.015 end;
begin
  inherited Create;
  if EastScale<0.0001 then Exit;
  InvEast:=1/EastScale;
  N:=0;NPlane:=0;
  for I:=0 to High(Cars) do if Cars[I].Flags and VEHICLE_PARKED_GRID<>0 then Inc(N);
  if N<2 then Exit;
  K:=16;
  while K<N do K:=K*2;
  SetLength(Start,K);SetLength(Planes,N+1);
  for I:=0 to High(Cars) do begin
    if (Cars[I].Flags and VEHICLE_PARKED_GRID)=0 then Continue;
    Delta:=ParkingOffset(Cars[I].Seed,Reverse);
    Angle:=Cars[I].Yaw-Delta.Z;
    if (Cars[I].Flags and VEHICLE_GRID_REVERSED)<>0 then Angle:=Angle-Pi;
    Cosine:=Cos(Angle);Sine:=Sin(Angle);
    { Multiple polygons in a relation share one OSM id. Reuse an origin
      only when heading and spacing agree in both directions. }
    K:=Bucket(Cars[I].SourceId);J:=Start[K];
    while J>0 do begin
      if (Planes[J].SourceId=Cars[I].SourceId) and
         (Cosine*Planes[J].C+Sine*Planes[J].S>0.999999) then begin
        with Planes[J] do begin
          if OnGrid((Cars[I].Position.X*C-Cars[I].Position.Z*S-Delta.X-X)/
            PARKING_BAY_WIDTH) and
            OnGrid((Cars[I].Position.X*S+Cars[I].Position.Z*C-Delta.Y-Z)/
            PARKING_ROW_STEP) then Break;
        end;
      end;
      J:=Planes[J].Next;
    end;
    Q:=Cars[I].Position;
    if J=0 then begin
      Inc(NPlane);J:=NPlane;
      with Planes[J] do begin
        Next:=Start[K];Start[K]:=J;
        Lo:=Q;Hi:=Q;
        SourceId:=Cars[I].SourceId;
        C:=Cosine;S:=Sine;
        X:=Cars[I].Position.X*C-Cars[I].Position.Z*S-Delta.X;
        Z:=Cars[I].Position.X*S+Cars[I].Position.Z*C-Delta.Y;
      end;
    end;
    with Planes[J] do begin
      Inc(Count);
      Lo.X:=Min(Lo.X,Q.X);Lo.Y:=Min(Lo.Y,Q.Y);Lo.Z:=Min(Lo.Z,Q.Z);
      Hi.X:=Max(Hi.X,Q.X);Hi.Y:=Max(Hi.Y,Q.Y);Hi.Z:=Max(Hi.Z,Q.Z);
    end;
  end;
  SetLength(Planes,NPlane+1);
end;

function TParkingPaint.Project(const P:TVector3;Source:Int64;out UV:TVector2):Boolean;
var
  LocalX,LocalZ,D,Best:Single;
  J,Choice:Integer;
begin
  Result:=False;
  if (Length(Start)=0) or (Source=0) then Exit;
  LocalX:=P.X*InvEast; LocalZ:=P.Z;
  Choice:=0;Best:=1e30;
  J:=Start[Bucket(Source)];
  while J>0 do begin
    with Planes[J] do begin
      if (SourceId=Source) and (Count>=2) and (P.Y>Lo.Y-1.9) and (P.Y<Hi.Y+1.9) then begin
        D:=Sqr(LocalX-EnsureRange(LocalX,Lo.X,Hi.X))+Sqr(LocalZ-EnsureRange(LocalZ,Lo.Z,Hi.Z));
        if D<Best then begin Best:=D;Choice:=J end;
      end;
      J:=Next;
    end;
  end;
  if Choice=0 then Exit;
  UV:=Vector2(LocalX*Planes[Choice].C-LocalZ*Planes[Choice].S-Planes[Choice].X,
              LocalX*Planes[Choice].S+LocalZ*Planes[Choice].C-Planes[Choice].Z);
  Result:=(Abs(UV.X)<1900)and(Abs(UV.Y)<1900);
end;
end.
