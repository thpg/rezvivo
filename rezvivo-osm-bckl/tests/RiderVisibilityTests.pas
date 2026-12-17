program RiderVisibilityTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, CastleFrustum, GameRiderVisibility;

var Checks, VisibleBodySamples, VisibleShadowSamples, CulledBodies, CulledShadows: Integer;

procedure Check(const Condition: Boolean; const MessageText: string);
begin
  Inc(Checks);
  if not Condition then raise Exception.Create(MessageText);
end;

function Perspective: TMatrix4;
const N = 0.1; F = 500.0;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Data[0,0] := 0.8;
  Result.Data[1,1] := 1.2;
  Result.Data[2,2] := -(F+N)/(F-N);
  Result.Data[3,2] := -2*F*N/(F-N);
  Result.Data[2,3] := -1;
end;

function Cube: TFrustum;
var M: TMatrix4;
begin
  M := TMatrix4.Identity;
  M.Data[0,0] := 0.1; M.Data[1,1] := 0.1; M.Data[2,2] := 0.1;
  Result.Init(M);
end;

{ Independent homogeneous point clipping. It neither uses extracted planes
  nor calls a CGE sphere test/the implementation under test. }
function InClip(const M: TMatrix4; const X, Y, Z: Double): Boolean;
var C: array[0..3] of Double; I: Integer;
begin
  for I := 0 to 3 do
    C[I] := Double(M.Data[0,I])*X + Double(M.Data[1,I])*Y +
      Double(M.Data[2,I])*Z + M.Data[3,I];
  Result := (C[3] >= 0) and (Abs(C[0]) <= C[3]) and
    (Abs(C[1]) <= C[3]) and (Abs(C[2]) <= C[3]);
end;

function RandomDirection: TVector3;
begin
  repeat Result := Vector3(Random*2-1, Random*2-1, Random*2-1);
  until Result.LengthSqr > 0.01;
  Result := Result.Normalize;
end;

procedure ScreenTransition;
var F: TFrustum; S: TRiderVisibilityContext; Ray: TRiderScreenRay;
  Offscreen, Light: TVector3;
begin
  F.Init(Perspective);
  Offscreen := Vector3(30,0,-10);
  Light := Vector3(-1,0,0);
  Ray := Default(TRiderScreenRay);
  S := PrepareFrameVisibility(F, True, True, Light, Ray);
  Check(S.ShadowValid and S.Visible(Offscreen,1.78), 'raster shadow lost while RTX unavailable');
  Ray.Available := True;
  Ray.ToSun := -Light;
  Ray.MaxDistance := 1;
  S := PrepareFrameVisibility(F, True, True, Light, Ray);
  Check(S.ShadowValid and not S.Visible(Offscreen,1.78), 'screen ray length ignored');
  S := PrepareFrameVisibility(F, True, True, Vector3(0,-1,0), Ray);
  Check(not S.ShadowValid and S.Visible(Offscreen,1.78), 'stale sun used for rejection');
  Ray.Available := False;
  S := PrepareFrameVisibility(F, True, True, Light, Ray);
  Check(S.Visible(Offscreen,1.78), 'retained screen distance after fallback');
end;

procedure BasicCases;
var F, Bad: TFrustum; C, S: TRiderVisibilityContext; M: TMatrix4;
  P: TFrustumPlane; V: TVector3;
begin
  M := Perspective;
  F.Init(M);
  C := PrepareRiderVisibility(F, True, False, Vector3(0,0,0));
  Check(C.CameraValid, 'perspective camera rejected');
  Check(C.Visible(Vector3(0,0,-15),1.78), 'body in front');
  Check(not C.Visible(Vector3(0,0,15),1.78), 'whole body behind camera');
  RiderVisibilityEnabled:=False;
  Check(C.Visible(Vector3(0,0,15),1.78), 'runtime A/B bypass');
  RiderVisibilityEnabled:=True;
  Check(not C.ShadowVisible(Vector3(0,0,-15),1.78), 'disabled shadows');
  Check(not C.BodyVisible(Vector3(30,0,-10),1.78), 'offscreen body');
  S := PrepareRiderVisibility(F, True, True, Vector3(-1,0,0));
  Check(S.Visible(Vector3(30,0,-10),1.78), 'offscreen body casts visible shadow');
  Check(S.ShadowVisible(Vector3(30,0,-10),1.78), 'shadow query misses shadow');
  S := PrepareRiderVisibility(F, True, True, Vector3(1,0,0));
  Check(not S.Visible(Vector3(30,0,-10),1.78), 'shadow points away from frustum');
  S := PrepareRiderVisibility(F, True, True, Vector3(-1,0,1));
  Check(not S.Visible(Vector3(100,0,-20),1.78),
    'plane intervals must share one sweep distance, despite million-metre ray');

  M := Perspective * LookDirMatrix(Vector3(0,10,0),Vector3(0,1,0),Vector3(0,0,1));
  F.Init(M);
  S := PrepareRiderVisibility(F, True, True, Vector3(0,-1,0));
  Check(not S.Visible(Vector3(0,0,0),1.78), 'body and shadow below sky camera');

  F := Cube;
  C := PrepareRiderVisibility(F, True, False, Vector3(0,0,0));
  Check(C.BodyVisible(Vector3(13,-1,0),1.78), 'tangent sphere must remain');
  Check(C.BodyVisible(Vector3(13.01,-1,0),1.78), 'boundary margin');
  Check(not C.BodyVisible(Vector3(13.1,-1,0),1.78), 'clearly outside boundary');
  Check(C.BodyVisible(Vector3(13.4,-1,0),2.3), 'tall rider grows envelope');
  Check(not C.BodyVisible(Vector3(13.4,-1,0),1.78), 'normal rider envelope');
  Check(C.BodyVisible(Vector3(13,-1,0),0.8), 'short rider retains bike envelope');
  S := PrepareRiderVisibility(F, True, True, Vector3(0,0,-1),100,0.1);
  Check(S.ShadowVisible(Vector3(16,-1,50),1.78), 'penumbra reaches side of frustum');
  S := PrepareRiderVisibility(F, True, True, Vector3(0,0,-1),100,0);
  Check(not S.ShadowVisible(Vector3(16,-1,50),1.78), 'hard shadow misses side');
  S := PrepareRiderVisibility(F, True, True, Vector3(0,0,-1),10,0.1);
  Check(not S.ShadowVisible(Vector3(16,-1,50),1.78), 'finite shadow ray stops early');

  for P := Low(P) to High(P) do F.Planes[P] := F.Planes[P]*(0.125+Ord(P)*2.0);
  C := PrepareRiderVisibility(F, True, False, Vector3(0,0,0));
  Check(C.BodyVisible(Vector3(13,-1,0),1.78), 'non-unit planes conservative');
  Check(not C.BodyVisible(Vector3(13.1,-1,0),1.78), 'non-unit planes still cull');

  C := PrepareRiderVisibility(F, False, False, Vector3(0,0,0));
  Check(C.Visible(Vector3(1000,1000,1000),1.78), 'invalid camera must fail open');
  Bad := F; Bad.Planes[fpFar].X := NaN;
  C := PrepareRiderVisibility(Bad, True, False, Vector3(0,0,0));
  Check(not C.CameraValid, 'nonfinite late plane must invalidate whole context');
  Check(C.Visible(Vector3(1000,1000,1000),1.78), 'bad far plane fails open');
  FillChar(Bad,SizeOf(Bad),0);
  C := PrepareRiderVisibility(Bad, True, False, Vector3(0,0,0));
  Check(C.Visible(Vector3(1000,1000,1000),1.78), 'zero planes fail open');
  F := Cube; F.FarInfinity := True; F.Planes[fpFar] := Vector4(NaN,NaN,NaN,NaN);
  C := PrepareRiderVisibility(F, True, False, Vector3(0,0,0));
  Check(C.CameraValid and C.Visible(Vector3(0,-1,1000000),1.78), 'infinite far plane ignored');
  F := Cube;
  S := PrepareRiderVisibility(F, True, True, Vector3(0,0,0));
  Check(S.Visible(Vector3(1000,1000,1000),1.78), 'unknown active sun fails open');
  S := PrepareRiderVisibility(F, True, True, Vector3(0,-1,0),Infinity,0);
  Check(S.Visible(Vector3(1000,1000,1000),1.78), 'invalid ray length fails open');
  S := PrepareRiderVisibility(F, True, True, Vector3(0,-1,0),100,-0.1);
  Check(S.Visible(Vector3(1000,1000,1000),1.78), 'invalid cone fails open');
  C := PrepareRiderVisibility(F, True, False, Vector3(0,0,0));
  V := Vector3(Infinity,0,0);
  Check(C.Visible(V,1.78), 'nonfinite position fails open');
  Check(C.Visible(Vector3(1000,1000,1000),0), 'missing height fails open');
  Check(C.Visible(Vector3(1000,1000,1000),NaN), 'nonfinite height fails open');
end;

procedure PoseEnvelope;
const Heights: array[0..5] of Single = (0.8,1.4,1.78,2.0,2.3,3.0);
var H, Yaw, PointIndex: Integer; Height, A, C, S: Double;
  Points: array[0..7] of TVector3; P: TVector3; M: TMatrix4; F:TFrustum;
  Visibility:TRiderVisibilityContext;
begin
  for H := 0 to High(Heights) do
  begin
    Height := Heights[H];
    Points[0] := Vector3(0,0.35,-1.25); { rear wheel }
    Points[1] := Vector3(0,0.35,1.25);  { front wheel }
    Points[2] := Vector3(0,Height*1.1,0); { standing + helmet }
    Points[3] := Vector3(0,Height*1.65,0); { raised hand }
    Points[4] := Vector3(Height*0.85,Height*0.65,0); { outstretched arm }
    Points[5] := Vector3(-Height*0.85,Height*0.65,0);
    Points[6] := Vector3(Height*0.55,Height*0.45,Height*0.6); { leaning / turn }
    Points[7] := Vector3(-Height*0.25,0,Height*0.7); { foot / dismount }
    for Yaw := 0 to 15 do
    begin
      A:=Yaw*Pi/8;C:=Cos(A);S:=Sin(A);
      for PointIndex := 0 to High(Points) do
      begin
        P := Points[PointIndex];P:=Vector3(P.X*C+P.Z*S,P.Y,-P.X*S+P.Z*C);
        { A tiny orthographic view centred on each extremity. If that point is
          visible, the complete actor must never disappear. }
        M:=TMatrix4.Identity;M.Data[0,0]:=10;M.Data[1,1]:=10;M.Data[2,2]:=10;
        M.Data[3,0]:=-P.X*10;M.Data[3,1]:=-P.Y*10;M.Data[3,2]:=-P.Z*10;
        F.Init(M);Visibility:=PrepareRiderVisibility(F,True,False,Vector3(0,0,0));
        Check(Visibility.Visible(Vector3(0,0,0),Heights[H]),'pose extremity clipped');
      end;
    end;
  end;
end;

procedure RandomSamples;
var View, Actor, Sample: Integer; Projection,M:TMatrix4; F:TFrustum;
  C:TRiderVisibilityContext; Camera,Direction,Position,D,U:TVector3;
  H,Cone,MaxRay:Single; R,T,X,Y,Z,Offset,DL,DX,DY,DZ:Double;
  BodyKept,ShadowKept:Boolean;
begin
  RandSeed:=14001015;Projection:=Perspective;
  for View:=0 to 95 do
  begin
    Offset:=0;if (View mod 12)=0 then Offset:=1000000;
    Camera:=Vector3(Offset+Random*20-10,Random*15+3,Offset+Random*20-10);
    Direction:=Vector3(Sin(View*0.51),Sin(View*0.37)*0.8,Cos(View*0.51)).Normalize;
    M:=Projection*LookDirMatrix(Camera,Direction,Vector3(0,1,0));F.Init(M);
    D:=RandomDirection;D.Y:=-Abs(D.Y);
    Cone:=0;if (View mod 3)<>0 then Cone:=RIDER_VISIBILITY_SHADOW_CONE;
    MaxRay:=RIDER_VISIBILITY_SHADOW_RAY;
    C:=PrepareRiderVisibility(F,True,True,D,MaxRay,Cone);
    DL:=Sqrt(Double(D.X)*D.X+Double(D.Y)*D.Y+Double(D.Z)*D.Z);
    DX:=D.X/DL;DY:=D.Y/DL;DZ:=D.Z/DL;
    for Actor:=0 to 95 do
    begin
      Position:=Camera+Vector3(Random*180-90,Random*100-70,Random*180-90);
      H:=0.8+Random*2.2;R:=Max(3.0,Double(H)*1.5);
      BodyKept:=C.BodyVisible(Position,H);ShadowKept:=C.ShadowVisible(Position,H);
      if not BodyKept then Inc(CulledBodies);
      if not ShadowKept then Inc(CulledShadows);
      for Sample:=0 to 47 do
      begin
        U:=RandomDirection;
        X:=Double(Position.X)+U.X*R;Y:=Double(Position.Y)+1+U.Y*R;Z:=Double(Position.Z)+U.Z*R;
        if InClip(M,X,Y,Z) then begin
          Inc(VisibleBodySamples);Check(BodyKept,'random visible body sample culled');
        end;
        if Sample=47 then T:=MaxRay else T:=Power(Random,3)*250;
        X:=Double(Position.X)+DX*T+U.X*(R+0.25+T*Cone);
        Y:=Double(Position.Y)+1+DY*T+U.Y*(R+0.25+T*Cone);
        Z:=Double(Position.Z)+DZ*T+U.Z*(R+0.25+T*Cone);
        if InClip(M,X,Y,Z) then begin
          Inc(VisibleShadowSamples);Check(ShadowKept,'random visible swept-cone sample culled');
        end;
      end;
      Check(C.Visible(Position,H)=(BodyKept or ShadowKept),'combined visibility differs');
    end;
  end;
  Check(VisibleBodySamples>1000,'random body fixture coverage');
  Check(VisibleShadowSamples>1000,'random shadow fixture coverage');
  Check(CulledBodies>1000,'body test failed to cull');
  Check(CulledShadows>1000,'shadow test failed to cull');
end;

begin
  ScreenTransition;
  BasicCases;
  Check(not LocalRiderPresent(True,Vector3(501,0,0),TVector3.Zero),'outside range');
  Check(LocalRiderPresent(True,Vector3(501,0,0),Vector3(2,0,0)),'camera moved on pause');
  Check(not LocalRiderPresent(True,Vector3(501,0,0),Vector3(1,0,0)),'500 m boundary');
  Check(not LocalRiderPresent(False,TVector3.Zero,TVector3.Zero),'hidden by ride mode');
  PoseEnvelope;
  RandomSamples;
  Writeln('PASS: ',Checks,' checks; ',VisibleBodySamples,' visible body samples; ',
    VisibleShadowSamples,' visible swept-shadow samples; culled bodies=',CulledBodies,
    ', culled shadows=',CulledShadows);
end.
