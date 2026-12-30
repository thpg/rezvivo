unit Osm3dTunnelGallery;
{$mode objfpc}{$H+}

{ Author-selected pairs of opposing, independently usable road tubes.
  Neither wall is opened until both complete edge strips are validated.
  The owner emits all shared geometry into its normal tunnel batch. }

interface

uses CastleVectors, Osm3dGeoMath, Osm3dGeomMesh, Osm3dGeomBridges;

type
  TGallerySection=record
    A,B:TVector3;
  end;
  TGalleryLink=record
    Side:Integer; { -1 closed, 0 negative edge, 1 positive edge }
    Sections:array of TGallerySection; { lower way id only }
  end;
  TGalleryLinks=array of TGalleryLink;

procedure PlanTunnelGalleries(const Tubes:TBridgeSpecArray;
  out Links:TGalleryLinks;out Cuts:TBridgeSpecArray);
procedure EmitTunnelGallery(Mesh:TMesh;const Link:TGalleryLink;
  const S:TBridgeSpec;Height,Pitch:Single);

implementation

uses Math, Osm3dTunnelClearance, Osm3dTunnelArchitecture, Osm3dLandmarks,
  Osm3dLandmarkMesh;

const Up:TVector3=(X:0;Y:1;Z:0);

function Point(const P:TXZ;Y:Single):TVector3;inline;
begin
  Result:=Vector3(Single(P.X),Y,Single(P.Z));
end;

function MatchEdges(const A,B:TBridgeSpec;out Link:TGalleryLink;
  out Cut:TBridgeSpec):Boolean;
var I,J,N:Integer; Style:TTunnelStyle;
    AL,AR,BL,BR:TXZArray; U,V,P,Q,Gap:TVector3;
    Side:Integer; Across,Span:Single;
begin
  Result:=False;
  N:=High(A.Center);
  if (N<1) or (High(B.Center)<>N) or (High(A.CenterY)<>N) or (High(B.CenterY)<>N) or
     (A.Layer<>B.Layer) or A.TunnelJoint[0] or A.TunnelJoint[1] or
     B.TunnelJoint[0] or B.TunnelJoint[1] or
     not MotorTunnel(A,Style) or not MotorTunnel(B,Style) then Exit;
  TunnelEdges(A,AL,AR);
  TunnelEdges(B,BL,BR);
  Link:=Default(TGalleryLink);
  Link.Side:=-1;
  SetLength(Link.Sections,N+1);
  for I:=0 to N do begin
    J:=N-I;
    if Abs(A.CenterY[I]-B.CenterY[J])>0.65 then Exit;
    U:=Point(AR[I],0)-Point(AL[I],0);
    V:=Point(BR[J],0)-Point(BL[J],0);
    if (U.LengthSqr<4) or (V.LengthSqr<4) then Exit;
    U:=U.Normalize; V:=V.Normalize;
    if TVector3.DotProduct(U,V)>-0.98 then Exit;
    Side:=Ord(TVector3.DotProduct(U,Point(B.Center[J],0)-Point(A.Center[I],0))>0);
    if I=0 then Link.Side:=Side else if Link.Side<>Side then Exit;
    if Side=1 then begin
      P:=Point(AR[I],A.CenterY[I]); Q:=Point(BR[J],B.CenterY[J])
    end else begin
      P:=Point(AL[I],A.CenterY[I]); Q:=Point(BL[J],B.CenterY[J])
    end;
    Gap:=Q-P; Gap.Y:=0;
    Across:=TVector3.DotProduct(Gap,U)*(2*Side-1);
    if (Across<0.32) or (Across>3.25) or
       (TVector3.DotProduct(-Gap,V)*(2*Side-1)<0.32) or
       (Abs(Gap.X*U.Z-Gap.Z*U.X)>1.65) then Exit;
    if I>0 then begin
      Span:=A.AccumLen[I]-A.AccumLen[I-1];
      if (Span<0.1) or (B.AccumLen[J+1]-B.AccumLen[J]<0.1) then Exit;
      U:=P-Link.Sections[I-1].A; V:=Q-Link.Sections[I-1].B;
      if (U.LengthSqr<0.01) or (V.LengthSqr<0.01) or
         (TVector3.DotProduct(U.Normalize,V.Normalize)<0.97) then Exit;
    end;
    Link.Sections[I].A:=P;
    Link.Sections[I].B:=Q;
  end;
  { Cut only the gap, never an additional portal. Keep it out of the
    traffic/deck arrays and of the grade and camera calculations. }
  Cut:=Default(TBridgeSpec);
  SetLength(Cut.Center,N+1); SetLength(Cut.CenterY,N+1);
  SetLength(Cut.Sections,N+1);
  Cut.TunnelJoint[0]:=True; Cut.TunnelJoint[1]:=True;
  for I:=0 to N do begin
    P:=Link.Sections[I].A;
    Q:=Link.Sections[I].B;
    Cut.Center[I].X:=(P.X+Q.X)*0.5;
    Cut.Center[I].Z:=(P.Z+Q.Z)*0.5;
    Cut.CenterY[I]:=(P.Y+Q.Y)*0.5;
    Cut.Sections[I].Negative.X:=P.X; Cut.Sections[I].Negative.Z:=P.Z;
    Cut.Sections[I].Positive.X:=Q.X; Cut.Sections[I].Positive.Z:=Q.Z;
  end;
  Result:=True;
end;

procedure PlanTunnelGalleries(const Tubes:TBridgeSpecArray;
  out Links:TGalleryLinks;out Cuts:TBridgeSpecArray);
var I,J,K,Found:Integer; Id:Int64; Link:TGalleryLink; Cut:TBridgeSpec;
begin
  Cuts:=Tubes;
  SetLength(Links,Length(Tubes));
  for I:=0 to High(Tubes) do begin
    Links[I]:=Default(TGalleryLink);
    Links[I].Side:=-1;
  end;
  for I:=0 to High(Tubes) do begin
    Id:=LookupTunnelCompanion(Tubes[I].WayId);
    if (Id<=0) or (Id<=Tubes[I].WayId) or
       (LookupTunnelCompanion(Id)<>Tubes[I].WayId) then Continue;
    Found:=-1;
    for J:=0 to High(Tubes) do begin
      if J=I then Continue;
      if Tubes[J].WayId=Tubes[I].WayId then begin Found:=-1;Break end;
      if Tubes[J].WayId<>Id then Continue;
      if Found>=0 then begin Found:=-1;Break end;
      Found:=J;
    end;
    if (Found<0) or not MatchEdges(Tubes[I],Tubes[Found],Link,Cut) then Continue;
    Links[I]:=Link;
    Links[Found].Side:=Link.Side;
    K:=Length(Cuts);
    SetLength(Cuts,K+1);
    Cuts[K]:=Cut;
  end;
end;

procedure EmitTunnelGallery(Mesh:TMesh;const Link:TGalleryLink;
  const S:TBridgeSpec;Height,Pitch:Single);
const Sill=0.64; Beam=0.44; Projection=0.16;
var M:TPlacedMesh; I,J,Count,N:Integer; A,B,C,D:TVector3;
    LengthM,CenterM,Run:Single;
  procedure Pier(Index:Integer;T,HalfSpan:Single);
  var X,Y,Across,Along,L0,L1,R0,R1,L2,L3,R2,R3:TVector3;
  begin
    X:=Link.Sections[Index].A+(Link.Sections[Index+1].A-Link.Sections[Index].A)*T;
    Y:=Link.Sections[Index].B+(Link.Sections[Index+1].B-Link.Sections[Index].B)*T;
    Along:=Link.Sections[Index+1].A-Link.Sections[Index].A;
    Along.Y:=0; Along:=Along.Normalize;
    Across:=Vector3(Along.Z,0,-Along.X)*(2*Link.Side-1);
    X:=X-Across*Projection; Y:=Y+Across*Projection;
    L0:=X-Along*HalfSpan+Up*0.22; L1:=X+Along*HalfSpan+Up*0.22;
    R0:=Y-Along*HalfSpan+Up*0.22; R1:=Y+Along*HalfSpan+Up*0.22;
    L2:=L0+Up*(Height-0.23); L3:=L1+Up*(Height-0.23);
    R2:=R0+Up*(Height-0.23); R3:=R1+Up*(Height-0.23);
    M.Face(L0,L1,L3,L2,-Across,$fff1d2,ARCH_LINING);
    M.Face(R0,R1,R3,R2, Across,$fff1d2,ARCH_LINING);
    M.Face(L0,R0,R2,L2,-Along,$efdbb4,ARCH_LINING);
    M.Face(L1,R1,R3,L3, Along,$efdbb4,ARCH_LINING);
    M.Face(L2,L3,R3,R2,Up,$a39274,ARCH_SOFFIT);
  end;
begin
  N:=High(Link.Sections);
  if (Mesh=nil) or (N<1) or (Pitch<=0) then Exit;
  LengthM:=S.AccumLen[N];
  M.Init(Mesh,Vector3(0,0,0),Vector3(0,0,1));
  for I:=0 to N-1 do begin
    A:=Link.Sections[I].A; B:=Link.Sections[I].B;
    C:=Link.Sections[I+1].A; D:=Link.Sections[I+1].B;
    M.Face(A+Up*Sill,B+Up*Sill,D+Up*Sill,C+Up*Sill,Up,$a59981,ARCH_LINING);
    M.Face(A+Up*(Height-Beam),B+Up*(Height-Beam),
      D+Up*(Height-Beam),C+Up*(Height-Beam),-Up,$c6b58c,ARCH_SOFFIT);
  end;
  Count:=Max(2,Round(LengthM/Pitch));
  I:=0;
  for J:=0 to Count do begin
    CenterM:=J*LengthM/Count;
    if J=0 then CenterM:=0.64 else if J=Count then CenterM:=LengthM-0.64;
    while (I<N-1) and (S.AccumLen[I+1]<CenterM) do Inc(I);
    Run:=S.AccumLen[I+1]-S.AccumLen[I];
    if (J=0) or (J=Count) then Pier(I,(CenterM-S.AccumLen[I])/Run,0.64)
    else Pier(I,(CenterM-S.AccumLen[I])/Run,0.54);
  end;
end;
end.
