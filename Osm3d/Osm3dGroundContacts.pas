unit Osm3dGroundContacts;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors;

const
  GroundContactLimit = 16;
  GroundContactRange = 17.0;

type
  { The render thread publishes a short list for one camera. Positions are
    relative to its eye, so a blade and a shoe agree even far from the origin.
    The lighting pass reuses the centres transformed into view space. }
  TGroundContactRows = array[0..GroundContactLimit+1] of TVector4;
  TGrassContactFrame = record
    Camera:PtrUInt;
    Count:Integer;
    Rows:TGroundContactRows;
  end;
  TGroundContacts = record
  private
    FView:TMatrix4;
    FEye:TVector3;
    FAxis:array[0..GroundContactLimit-1] of TVector3;
    FRadius,FStrength:array[0..GroundContactLimit-1] of Single;
    { Occlusion from the underside of a body never bends the grass. }
    FSoft:array[0..3] of record Center,Axis:TVector4; end;
    FSoftCount:Integer;
    FDistance:array[0..GroundContactLimit-1] of Single;
    FGrass:TGrassContactFrame;
    FShade:Boolean;
  public
    procedure Reset;
    procedure Start(Camera:PtrUInt;const Eye:TVector3;const View:TMatrix4;Shade:Boolean);
    function Active:Boolean;inline;
    procedure Offer(const P:TVector3;Radius:Single);overload;
    procedure Offer(const P:TVector3;Radius:Single;const Axis:TVector3;
      Strength:Single=1);overload;
    procedure ShadeBody(const P,Axis:TVector3;Radius,Strength:Single);
    procedure Publish(var Grass:TGrassContactFrame;var Lighting:array of TVector4;var Used:Integer;out Contacts:Integer);
  end;

var GrassContactFrame:TGrassContactFrame;

implementation

uses Math;

procedure TGroundContacts.Reset;
begin
  FGrass.Count:=0;FGrass.Camera:=0;FShade:=False;FSoftCount:=0;
end;

procedure TGroundContacts.Start(Camera:PtrUInt;const Eye:TVector3;const View:TMatrix4;Shade:Boolean);
begin
  FGrass.Camera:=Camera;FGrass.Count:=0;FEye:=Eye;FView:=View;FShade:=Shade;FSoftCount:=0;
end;

function TGroundContacts.Active:Boolean;
begin Result:=FGrass.Camera<>0 end;

procedure TGroundContacts.Offer(const P:TVector3;Radius:Single);
begin Offer(P,Radius,TVector3.Zero) end;

procedure TGroundContacts.ShadeBody(const P,Axis:TVector3;Radius,Strength:Single);
var V,A:TVector3;D:Single;
begin
  if not (Active and FShade) or (Radius<=0.01) or (FSoftCount=Length(FSoft)) then Exit;
  V:=P-FEye;
  D:=V.LengthSqr;
  if D>=Sqr(GroundContactRange) then Exit;
  V:=FView.MultDirection(V);
  if V.Z>Radius*2 then Exit;
  Strength:=Min(0.25,Strength)*Min(1.0,(Sqr(GroundContactRange)-D)/80);
  if Strength<0.003 then Exit;
  A:=FView.MultDirection(Axis);
  FSoft[FSoftCount].Center:=Vector4(V.X,V.Y,V.Z,Radius);
  FSoft[FSoftCount].Axis:=Vector4(A.X,A.Y,A.Z,-Strength);
  Inc(FSoftCount);
end;

procedure TGroundContacts.Offer(const P:TVector3;Radius:Single;const Axis:TVector3;
  Strength:Single);
var V:TVector3;D:Single;I:Integer;
begin
  if not Active or (Radius<=0.01) then Exit;
  V:=P-FEye;D:=V.LengthSqr;
  if (D>=Sqr(GroundContactRange)) or
     ((FGrass.Count=GroundContactLimit) and (D>=FDistance[High(FDistance)])) or
     (FView.MultDirection(V).Z>Radius*2) then Exit;
  Strength:=Min(1.0,Strength)*Min(1.0,(Sqr(GroundContactRange)-D)/80);
  if Strength<=0.005 then Exit;
  I:=Min(FGrass.Count,High(FDistance));
  while (I>0) and (FDistance[I-1]>D) do begin
    FRadius[I]:=FRadius[I-1];FStrength[I]:=FStrength[I-1];
    FAxis[I]:=FAxis[I-1];FDistance[I]:=FDistance[I-1];FGrass.Rows[2+I]:=FGrass.Rows[1+I];Dec(I);
  end;
  if FGrass.Count<GroundContactLimit then Inc(FGrass.Count);
  FRadius[I]:=Radius;FStrength[I]:=Strength;
  FAxis[I]:=Axis;FDistance[I]:=D;
  FGrass.Rows[2+I]:=Vector4(V.X,V.Y,V.Z,Radius*Strength);
end;

procedure TGroundContacts.Publish(var Grass:TGrassContactFrame;var Lighting:array of TVector4;
  var Used:Integer;out Contacts:Integer);
var I,Base,Solid:Integer;V,W:TVector4;P:TVector3;
  procedure IncludePoint(var Lo,Hi:TVector4;const A:TVector4);
  var R:Single;
  begin
    R:=Max(0.13,2.1*A.W);
    Lo.X:=Min(Lo.X,A.X-R);Lo.Y:=Min(Lo.Y,A.Y-R);Lo.Z:=Min(Lo.Z,A.Z-R);
    Hi.X:=Max(Hi.X,A.X+R);Hi.Y:=Max(Hi.Y,A.Y+R);Hi.Z:=Max(Hi.Z,A.Z+R);
  end;
begin
  Grass.Camera:=FGrass.Camera;Grass.Count:=FGrass.Count;Contacts:=0;
  if (Grass.Count=0) and (FSoftCount=0) then Exit;
  Grass.Rows[0]:=Vector4(100,100,100,Grass.Count);
  Grass.Rows[1]:=Vector4(-100,-100,-100,0);
  Base:=Used;
  { Limit uniform storage on smaller GPUs. Bikes, pedestrians and walls
    have first claim on the light pass, regardless of grass settings. }
  if FShade then Contacts:=Max(0,Min(Min(Grass.Count+FSoftCount,GroundContactLimit),
    (Length(Lighting)-Base-2) div 2));
  Solid:=Min(Contacts,Grass.Count);
  if Contacts>0 then begin
    Lighting[Base]:=Vector4(100,100,100,Contacts);
    Lighting[Base+1]:=Grass.Rows[1];Inc(Used,2+2*Contacts);
  end;
  for I:=0 to Grass.Count-1 do begin
    V:=FGrass.Rows[I+2];Grass.Rows[I+2]:=V;
    IncludePoint(Grass.Rows[0],Grass.Rows[1],V);
    if I>=Contacts then Continue;
    P:=FView.MultDirection(Vector3(V.X,V.Y,V.Z));
    W:=Vector4(P.X,P.Y,P.Z,FRadius[I]);
    IncludePoint(Lighting[Base],Lighting[Base+1],W);
    Lighting[Base+2+2*I]:=W;
    P:=FView.MultDirection(FAxis[I]);
    Lighting[Base+3+2*I]:=Vector4(P.X,P.Y,P.Z,FStrength[I]);
  end;
  { Give actual feet first claim on the uniform budget. }
  for I:=Solid to Contacts-1 do begin
    W:=FSoft[I-Solid].Center;
    IncludePoint(Lighting[Base],Lighting[Base+1],W);
    Lighting[Base+2+2*I]:=W;
    Lighting[Base+3+2*I]:=FSoft[I-Solid].Axis;
  end;
end;

end.
