unit Osm3dRoofServices;
{$mode objfpc}{$H+}

{ Low vents on ordinary flat roofs. All work happens in the tile builder.
  The parent supplies its existing oriented bounding box. A candidate has
  to fit the actual polygon, including setbacks at concavities and voids.
  No new material, persistent object, ground obstacle or navigation feature. }

interface

uses CastleVectors, Osm3dOsmData, Osm3dGeomMesh, Osm3dArchitecture, Osm3dArchitectureVoids;

procedure EmitRoofServices(const Way:TOSMWay; Levels:Integer; EaveY:Single;
  const Outline:array of TVector3; const Holes:TArchitectureVoidRings;
  const Center,LongAxis:TVector2; Span,Depth:Single; Mesh:TMesh; out Casters:TArchCasters);

implementation

uses Math, SysUtils;

function Eligible(const Tags:TOSMTags; Levels:Integer):Boolean;
var UseKind,Roof:string;
begin
  Result:=False;
  if (Levels<3) or Tags.HasKey('building:part') or Tags.HasKey('building:parts') or
    Tags.HasKey('construction') or Tags.HasKey('historic') or Tags.HasKey('heritage') or
    Tags.HasKey('religion') or Tags.HasKey('ruins') or Tags.HasKey('abandoned') or
    Tags.HasKey('man_made') or Tags.HasKey('power') or Tags.HasKey('roof:levels') or
    Tags.HasKey('roof:height') or Tags.HasKey('roof:material') or Tags.HasKey('roof:use') or
    Tags.HasKey('roof:angle') or Tags.HasKey('roof:solar') or Tags.HasKey('roof:green') or
    Tags.HasKey('helipad') or Tags.HasKey('aeroway') or Tags.HasKey('rezvivo:architecture') or
    Tags.HasKey('rezvivo:building_massing') or Tags.HasKey('rezvivo:roof_layout') or
    Tags.HasKey('rezvivo:facade_layout') then Exit;
  Roof:=Tags.GetLower('roof:shape');
  if (Roof<>'') and (Roof<>'flat') then Exit;
  UseKind:=Tags.GetLower('building');
  Result:=(UseKind='apartments') or (UseKind='residential') or
    (UseKind='dormitory') or (UseKind='office') or (UseKind='school') or
    (UseKind='university') or ((UseKind='yes') and
     (StrToIntDef(Tags.Get('building:levels'),0)>=3) and not Tags.HasKey('amenity'));
end;

function StableNoise(Key,Salt:Cardinal):Single;
begin
  Key:=Key xor Cardinal((QWord(Salt)*$9E3779B9) and $FFFFFFFF);
  Key:=Cardinal(QWord(Key xor (Key shr 16))*$7FEB352D);
  Key:=Cardinal(QWord(Key xor (Key shr 15))*$846CA68B);
  Result:=(Key shr 8)*(1.0/16777216.0);
end;

function ClearOfRing(const P:TVector3; Radius2:Double;
  const Ring:array of TVector3; RequiredInside:Boolean):Boolean;
var I,J:Integer; DX,DZ,X,Z,F:Double; Inside:Boolean;
begin
  Result:=False;
  if Length(Ring)<3 then Exit;
  Inside:=False;
  J:=High(Ring);
  for I:=0 to High(Ring) do begin
    DX:=Ring[I].X-Ring[J].X; DZ:=Ring[I].Z-Ring[J].Z;
    X:=P.X-Ring[J].X; Z:=P.Z-Ring[J].Z;
    if ((Ring[J].Z>P.Z)<>(Ring[I].Z>P.Z)) and (X<DX*Z/DZ) then Inside:=not Inside;
    F:=EnsureRange((X*DX+Z*DZ)/Max(1.e-12,Sqr(DX)+Sqr(DZ)),0.0,1.0);
    if Sqr(X-DX*F)+Sqr(Z-DZ*F)<Radius2 then Exit;
    J:=I;
  end;
  Result:=Inside=RequiredInside;
end;

procedure EmitVent(Mesh:TMesh; const C,U,V:TVector3; HalfW,HalfD,H:Single;
  Color:Cardinal; out Caster:TArchCaster);
var P:array[0..3] of TVector3; Up:TVector3; Neck,Top:TVector3;
    UV:TVector2; I:Integer;
  procedure Quad(const A,B,D,E,N:TVector3);
  var J:Integer;
  begin
    J:=Mesh.AddVertex(A,N,UV);
    Mesh.AddVertex(B,N,UV); Mesh.AddVertex(D,N,UV); Mesh.AddVertex(E,N,UV);
    Mesh.AddQuad(J,J+1,J+2,J+3);
  end;
  procedure Sides(const A,B:TVector3);
  begin
    Quad(P[0]+A,P[1]+A,P[1]+B,P[0]+B,V);
    Quad(P[1]+A,P[2]+A,P[2]+B,P[1]+B,U);
    Quad(P[2]+A,P[3]+A,P[3]+B,P[2]+B,-V);
    Quad(P[3]+A,P[0]+A,P[0]+B,P[3]+B,-U);
  end;
begin
  Up:=Vector3(0,1,0);
  P[0]:=C-U*HalfW+V*HalfD;
  P[1]:=C+U*HalfW+V*HalfD;
  P[2]:=C+U*HalfW-V*HalfD;
  P[3]:=C-U*HalfW-V*HalfD;
  Top:=Up*H;
  Neck:=Up*(H-0.18);
  UV:=ArchitectureUV(Color,0.74,0.08,ARCH_ROOF_VENT);
  Sides(Vector3(0,0,0),Neck);
  UV:=ArchitectureUV($43494D,0.69,0.14,ARCH_ROOF_VENT);
  Sides(Neck,Top-Up*0.075);
  { Shallow metal cover with a small drip edge. The perimeter at the base
    of this strip meets the shaft, so there is no coplanar underside. }
  UV:=ArchitectureUV($777E81,0.64,0.19,ARCH_ROOF_VENT);
  for I:=0 to 3 do Caster.Corners[I]:=P[I];
  P[0]:=P[0]-U*0.075+V*0.075; P[1]:=P[1]+U*0.075+V*0.075;
  P[2]:=P[2]+U*0.075-V*0.075; P[3]:=P[3]-U*0.075-V*0.075;
  for I:=0 to 3 do begin
    Quad(Caster.Corners[I]+Top-Up*0.075,Caster.Corners[(I+1) mod 4]+Top-Up*0.075,
         P[(I+1) mod 4]+Top,P[I]+Top,((P[I]+P[(I+1) mod 4]-C*2.0).Normalize-Up).Normalize);
  end;
  UV:=ArchitectureUV($797F83,0.64,0.19,ARCH_ROOF_VENT);
  Quad(P[0]+Top,P[1]+Top,P[2]+Top,P[3]+Top,Up);
  for I:=0 to 3 do Caster.Corners[I]:=P[I];
  Caster.BaseY:=C.Y; Caster.MaxY:=C.Y+H;
  Caster.BlocksGround:=False;
end;

procedure EmitRoofServices(const Way:TOSMWay; Levels:Integer; EaveY:Single;
  const Outline:array of TVector3; const Holes:TArchitectureVoidRings;
  const Center,LongAxis:TVector2; Span,Depth:Single; Mesh:TMesh; out Casters:TArchCasters);
const
  Finishes:array[0..3] of Cardinal=($A9A69D,$909796,$AEA99F,$98978E);
var
  Key,Color:Cardinal;
  C,U,V,Origin:TVector3;
  Count,N,I,J:Integer;
  S,A,B,H,R2,T,Off:Single;
  function Fits:Boolean;
  var K:Integer;
  begin
    Result:=ClearOfRing(C,R2,Outline,True);
    if not Result then Exit;
    for K:=0 to High(Holes) do
      if not ClearOfRing(C,R2,Holes[K],False) then Exit(False);
  end;
begin
  Casters:=nil;
  if (Mesh=nil) or (Way=nil) or (Way.Id=0) or (Length(Outline)<3) or
     (Length(Outline)>512) or (Span<14) or (Span>185) or (Depth<8.5) or
     (Depth>105) or (Span*Depth<160) or (LongAxis.LengthSqr<0.98) then Exit;
  if not Eligible(Way.Tags,Levels) then Exit;
  Key:=Cardinal(Way.Id) xor Cardinal(Way.Id shr 32);
  if StableNoise(Key,1)<0.16 then Exit;
  U:=Vector3(LongAxis.X,0,LongAxis.Y).Normalize;
  if ((Abs(U.X)>Abs(U.Z)) and (U.X<0)) or
     ((Abs(U.X)<=Abs(U.Z)) and (U.Z<0)) then U:=-U;
  V:=Vector3(-U.Z,0,U.X);
  Origin:=Vector3(Center.X,EaveY,Center.Y);
  Color:=Finishes[Trunc(StableNoise(Key,2)*Length(Finishes))];
  { One row per building. The row can slide towards an intact wing when
    the centre is a courtyard. Longitudinal spacing prevents self-overlap. }
  N:=EnsureRange(Round(Round(Span*4)/(4*(17.0+9.0*StableNoise(Key,3)))),1,4);
  SetLength(Casters,N);
  Count:=0;
  T:=(StableNoise(Key,4)-0.5)*Min(6.0,Depth*0.36);
  for I:=0 to N-1 do begin
    S:=(I+0.38+0.24*StableNoise(Key,10+I))*Span/N-Span*0.5;
    A:=0.60+0.67*StableNoise(Key,20+I);
    B:=0.45+0.34*StableNoise(Key,30+I);
    H:=0.71+0.57*StableNoise(Key,40+I);
    if (I=N div 2) and (Levels>=8) and (StableNoise(Key,5)>0.26) then begin
      A:=1.73; B:=1.18; H:=1.86;
    end;
    R2:=Sqr(Hypot(A+0.075,B+0.075)+1.4);
    for J:=0 to 2 do begin
      case J of
        0: Off:=T;
        1: Off:=Depth*0.32;
        else Off:=-Depth*0.32;
      end;
      C:=Origin+U*S+V*Off;
      if Fits then begin
        EmitVent(Mesh,C,U,V,A,B,H,Color,Casters[Count]);
        Inc(Count);
        Break;
      end;
    end;
  end;
  SetLength(Casters,Count);
end;

end.
