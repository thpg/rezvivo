unit Osm3dGateRelief;
{$mode objfpc}{$H+}

{ Permanent orders on the front of a formal colonnade. All sections stay
  on the piers or above the beam. The through-view and passage are real. }
interface

uses Math, CastleVectors, Osm3dGeomMesh, Osm3dLandmarkMesh;

procedure DressCeremonialGate(Mesh:TMesh;const FrontCenter,Normal:TVector3;
  Width,Pier,Opening,BeamTop,Height:Single;Columns:Integer);

implementation

procedure DressCeremonialGate(Mesh:TMesh;const FrontCenter,Normal:TVector3;
  Width,Pier,Opening,BeamTop,Height:Single;Columns:Integer);
const
  Marble=$d2c4a6;
  Light=$e1d3b6;
  Stone=$b09c7c;
  Shade=$887458;
  Bronze=$78604a;
  Gilt=$b69763;
var M:TPlacedMesh; I,S,J,Count:Integer;
    R,H,X,A,U,V,HalfW,Spacing,Base,Span:Single;
  procedure Roundel(CX,CY,Z,Radius,Recess:Single;Color:Cardinal);
  var I:Integer; P,Q,O:TVector3; Angle:Single;
  begin
    O:=M.P(CX,CY,Z+Recess);
    P:=M.P(CX+Radius,CY,Z);
    for I:=1 to 20 do begin
      Angle:=I*2*Pi/20;
      Q:=M.P(CX+Radius*Cos(Angle),CY+Radius*Sin(Angle),Z);
      M.Triangle(O,P,Q,TVector3.CrossProduct(P-O,Q-O).Normalize,Color);
      P:=Q;
    end;
  end;
  procedure Anthemion(X,Y,Z,Scale:Single);
  var K:Integer;A:Single;P,Q:TVector3;
  begin
    for K:=-6 to 6 do begin
      A:=K*0.23;
      P:=M.P(X+Sin(A)*0.22*Scale,Y+Cos(A)*0.2*Scale,Z);
      Q:=M.P(X+Sin(A)*0.67*Scale,Y+Cos(A)*1.02*Scale,Z-0.1);
      M.Member(P,Q,M.Front,0.18*Scale,0.115*Scale,Bronze);
    end;
  end;
begin
  if (Mesh=nil) or (Width<20) or (Pier<3) or (Opening<6) or
     (BeamTop<Opening+1) or (Columns<2) then Exit;
  M.Init(Mesh,FrontCenter,Normal);
  H:=Opening; HalfW:=Width*0.5;
  Spacing:=(Width-2*Pier)/(Columns+1);
  { A dark continuous line under the projecting ledge survives a fast pan. }
  M.Box(-HalfW-0.37,BeamTop-0.66,-0.05,HalfW+0.37,BeamTop-0.44,0.58,Shade);
  M.Box(-HalfW-0.52,BeamTop-0.44,-0.04,HalfW+0.52,BeamTop+0.06,0.84,Light);
  M.Box(-HalfW-0.29,H+0.54,-0.04,HalfW+0.29,H+0.82,0.56,Light);
  Count:=EnsureRange(Round(Width/1.26),10,72);
  for I:=0 to Count-1 do begin
    X:=Width*((I+0.5)/Count-0.5);
    M.Box(X-0.27,BeamTop-0.87,0,X+0.27,BeamTop-0.49,0.43,Marble);
  end;
  for I:=1 to Columns do begin
    X:=-HalfW+Pier+Spacing*I;
    M.Box(X-0.44,H+0.65,-0.02,X+0.44,BeamTop-0.74,0.16,Light);
    M.Box(X-0.48,BeamTop,-0.62,X+0.48,BeamTop+0.49,0.25,Marble);
    M.Tier(X,-0.15,BeamTop+0.49,BeamTop+1.32,0.68,0.65,0.39,0.33,Marble);
  end;
  for S:=-1 to 1 do if S<>0 then begin
    X:=S*(HalfW-Pier*0.5);
    R:=Min(Pier*0.33,H*0.158);
    M.Box(X-Pier*0.51,0,-0.05,X+Pier*0.51,0.74,0.32,Shade);
    M.Box(X-Pier*0.46,Height-0.26,-0.58,X+Pier*0.46,Height+0.12,0.18,Light);
    M.Box(X-Pier*0.36,Height,-2.36,X+Pier*0.36,Height+0.92,-0.37,Marble);
    for J:=-1 to 1 do if J<>0 then begin
      U:=X+J*Pier*0.41;
      M.Box(U-0.21,0.71,-0.02,U+0.21,H,0.25,Light);
    end;
    Base:=H*0.39;
    M.Box(X-R*0.51,0.68,0,X+R*0.51,Base-0.36,0.19,Stone);
    M.Box(X-R*0.38,0.7,0.19,X+R*0.38,Base-0.64,0.22,Marble);
    M.Box(X-R*1.12,Base-0.59,-0.05,X+R*1.12,Base-0.19,0.61,Light);
    M.Box(X-R,Base-0.23,-0.02,X+R,Base-0.09,0.45,Shade);
    M.Box(X-R*0.72,Base+0.3,-0.02,X+R*0.72,Base+1.26,0.37,Stone);
    V:=H*0.677;
    Roundel(X,V,0.05,R,0.47,Stone);
    Roundel(X,V,0.54,R*0.79,0.16,Light);
    Roundel(X,V,0.73,R*0.62,0.15,Stone);
    for I:=0 to 13 do begin
      A:=(I-6.5)*0.271;
      M.Member(M.P(X+Sin(A-0.09)*R*0.84,V-Cos(A-0.09)*R*0.96,0.48),
        M.P(X+Sin(A+0.16)*R*1.12,V-Cos(A+0.16)*R*1.21,0.38),
        M.Front,0.32,0.33,Marble);
    end;
  end;
  { The central bronze silhouette is a shallow fan with a stepped foot,
    recognisable from the road without a decal or distant lettering. }
  Span:=Min(Width*0.078,Spacing*0.72);
  M.Box(-Span*1.25,BeamTop-0.08,-1.7,Span*1.25,BeamTop+0.46,0.06,Stone);
  M.Box(-Span,BeamTop+0.43,-1.23,Span,BeamTop+1.14,-0.05,Bronze);
  for S:=-1 to 1 do if S<>0 then
    Anthemion(S*Span*0.41,BeamTop+1.06,-0.48,Span*0.52);
  Roundel(0,BeamTop+1.59,0,Span*0.32,0.24,Bronze);
  Roundel(0,BeamTop+1.59,0.25,Span*0.23,0.14,Gilt);
end;

end.
