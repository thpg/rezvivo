unit Osm3dRailPower;
{$mode objfpc}{$H+}
{ Overhead equipment for explicit electrified=contact_line. Constructed
  against the final carved surface, in the existing road furniture mesh. }
interface

uses Osm3dRailGrades, Osm3dGroundSurfaceQuery, Osm3dBuildingObstacleIndex, Osm3dGeomMesh;

function AppendRailPower(const Ribbons:TRailRibbons;Ground:TGroundSurfaceQuery;
  Obstacles:TBuildingObstacleIndex;var Mesh:TMesh):Integer;

implementation

uses Math, CastleVectors, Osm3dGeomTerrain, Osm3dGroundComposite,
  Osm3dRoadFurniture, Osm3dGenerationProgress;
const
  ContactM=5.85;
  CarrierM=1.12;
  MastM=7.85;
  IntervalM=46.0;
  Shifts:array[0..6] of Single=(0,4,-4,8,-8,12,-12);
type
  TSupport=record
    S:Single;
    Foot,Contact,Across:TVector3
  end;

function AxisAt(const E:TRibbonEdgePointArray;S:Single;out Point,Across:TVector3):Boolean;
var I,J,M:Integer;T,D:Single;L,R:TVector3;
begin
  Result:=False;
  I:=0;J:=High(E);
  if (J<1) or (S<E[I].AccumLen) or (S>E[J].AccumLen) then Exit;
  while J>I+1 do begin
    M:=(I+J) div 2;
    if E[M].AccumLen<S then I:=M else J:=M
  end;
  D:=E[J].AccumLen-E[I].AccumLen;if D<0.01 then Exit;
  T:=(S-E[I].AccumLen)/D;
  L:=Vector3(E[I].Left.X*(1-T)+E[J].Left.X*T,0,E[I].Left.Z*(1-T)+E[J].Left.Z*T);
  R:=Vector3(E[I].Right.X*(1-T)+E[J].Right.X*T,0,E[I].Right.Z*(1-T)+E[J].Right.Z*T);
  Point:=(L+R)*0.5;
  Across:=L-R;
  if Across.Length<1.6 then Exit;
  Across:=Across.Normalize;Result:=True
end;

function AppendRailPower(const Ribbons:TRailRibbons;Ground:TGroundSurfaceQuery;
  Obstacles:TBuildingObstacleIndex;var Mesh:TMesh):Integer;
var J,N,I,K,Direction:Integer;E:TRibbonEdgePointArray;
    Last,Current:TSupport;Valid,HaveLast,Emitted:Boolean;Saved:Int64;
    Up:TVector3;Run,Gap:Single;
  function Obstructed(X,Z:Single):Boolean;
  var Lo,Hi:Single;
  begin
    Result:=(Obstacles<>nil) and Obstacles.TryPushOutXZ(X,Z,Lo,Hi,0.65)
  end;

  function Support(S:Single;Side,Stagger:Integer;out P:TSupport):Boolean;
  var A,R,U:TVector3;Rail,Base:TSurfaceHit;T:Integer;
  begin
    Result:=False;
    if not AxisAt(E,S,A,R) or not Ground.Sample(A.X,A.Z,Rail) or
       (Rail.MaterialId<>GROUND_MAT_ROAD_RAILWAY) then Exit;
    P.S:=S;P.Across:=R*Side;
    P.Contact:=Rail.Position+Up*ContactM+R*(Stagger*0.16);
    U:=A+P.Across*3.35;
    if Obstructed(U.X,U.Z) then Exit;
    for T:=0 to 4 do begin
      case T of
        0:P.Foot:=U;
        1:P.Foot:=U+Vector3(0.58,0,0);
        2:P.Foot:=U-Vector3(0.58,0,0);
        3:P.Foot:=U+Vector3(0,0,0.58);
        else P.Foot:=U-Vector3(0,0,0.58)
      end;
      if not Ground.Sample(P.Foot.X,P.Foot.Z,Base) or
        not (Base.MaterialId in [GROUND_MAT_TERRAIN..GROUND_MAT_GRAVEL,GROUND_MAT_CONSTRUCTION]) or
        (Abs(Base.Position.Y-Rail.Position.Y)>1.35) then Exit;
      if T=0 then U.Y:=Base.Position.Y
    end;
    P.Foot:=U;
    { Keep the whole cantilever out from underneath a skewed abutment. }
    for T:=1 to 3 do begin
      U:=A+P.Across*(0.89*T);
      if not Ground.Sample(U.X,U.Z,Base) or (Base.Position.Y>Rail.Position.Y+1.5)
        or Obstructed(U.X,U.Z) then Exit
    end;
    Result:=True
  end;

  function OpenSpan(const A,B:TSupport):Boolean;
  var At,Center,R:TVector3;Q,Top:TSurfaceHit;T,Count:Integer;F:Single;
  begin
    Result:=False;
    if (B.S-A.S<15) or (B.S-A.S>68) then Exit;
    Count:=Ceil((B.S-A.S)/2.5);
    for T:=1 to Count-1 do begin
      F:=T/Count;
      At:=A.Contact*(1-F)+B.Contact*F;
      if not AxisAt(E,A.S+(B.S-A.S)*F,Center,R) or
        (Sqr(At.X-Center.X)+Sqr(At.Z-Center.Z)>Sqr(0.57)) or
        Obstructed(At.X,At.Z) or
        not Ground.Sample(At.X,At.Z,Top) then Exit;
      if Top.Position.Y>=At.Y then begin
        if (Top.Position.Y-At.Y<CarrierM+1.12) or
           not Ground.Sample(At.X,At.Z,Q,False,At.Y-ContactM) then Exit
      end else Q:=Top;
      if (Abs(At.Y-ContactM-Q.Position.Y)>0.94) or
        (Q.MaterialId=GROUND_MAT_WATER) then Exit
    end;
    Result:=True
  end;

  procedure Mast(const P:TSupport);
  var Axis,Tip,Eye:TVector3;
  begin
    Axis:=P.Foot;Axis.Y:=P.Contact.Y;
    Tip:=Axis+Up*(MastM-ContactM);
    FurnitureTube(Mesh,P.Foot-Up*0.37,Tip,0.139,7,True,SIGN_METAL);
    FurnitureTube(Mesh,P.Foot-Up*0.34,P.Foot+Up*0.44,0.205,7,True,SIGN_RUBBER);
    Eye:=P.Contact+Up*CarrierM;
    FurnitureTube(Mesh,Axis-Up*0.14,Eye-P.Across*0.38,0.052,5);
    FurnitureTube(Mesh,Tip-Up*0.10,Eye,0.038,5,False,SIGN_RUBBER);
    FurnitureTube(Mesh,Eye,Eye+P.Across*0.31,0.08,6,True,SIGN_RUBBER);
    FurnitureTube(Mesh,Axis+Up*0.19,P.Contact+P.Across*0.45,0.042,5);
    FurnitureTube(Mesh,P.Contact+P.Across*0.45,P.Contact,0.029,5,False,SIGN_RUBBER)
  end;

  procedure Wires(const A,B:TSupport);
  var At,H,Previous:TVector3;F,Sag:Single;Q,T:Integer;
  begin
    FurnitureTube(Mesh,A.Contact,B.Contact,0.021,4,False,SIGN_RUBBER);
    Previous:=A.Contact+Up*CarrierM;
    Q:=Max(3,Ceil((B.S-A.S)/10));
    Sag:=Min(0.70,0.00031*Sqr(B.S-A.S));
    for T:=1 to Q do begin
      F:=T/Q;At:=A.Contact*(1-F)+B.Contact*F;
      H:=At+Up*(CarrierM-4*F*(1-F)*Sag);
      FurnitureTube(Mesh,Previous,H,0.017,4,False,SIGN_RUBBER);
      if T<Q then FurnitureTube(Mesh,H,At,0.012,3,False,SIGN_RUBBER);
      Previous:=H
    end
  end;
begin
  Result:=0;
  if Ground=nil then Exit;
  Last:=Default(TSupport);Up:=Vector3(0,1,0);
  for J:=0 to High(Ribbons) do begin
    if not Ribbons[J].Overhead then Continue;
    CheckGenerationCancelled;
    E:=Ribbons[J].Edges;if Length(E)<2 then Continue;
    Run:=E[High(E)].AccumLen-E[0].AccumLen;
    if (Run<26) or (Run>500000) then Continue;
    N:=Max(1,Round((Run-6)/IntervalM));Gap:=(Run-6)/N;
    HaveLast:=False;Emitted:=False;
    for I:=0 to N do begin
      if (I and 255)=0 then CheckGenerationCancelled;
      Valid:=False;
      for K:=0 to High(Shifts) do begin
        for Direction:=0 to 1 do begin
          if not Support(E[0].AccumLen+3+Gap*I+Shifts[K],1-2*Direction,
            1-2*(I and 1),Current) then Continue;
          if HaveLast and (Current.S-Last.S<24) and (I<N) then Continue;
          Valid:=True;Break
        end;
        if Valid then Break
      end;
      if not Valid then begin HaveLast:=False;Emitted:=False;Continue end;
      if HaveLast and OpenSpan(Last,Current) then begin
        if Mesh=nil then Mesh:=TMesh.Create('road_furniture');
        Saved:=Mesh.CurrentOsmId;
        try
          Mesh.CurrentOsmId:=Ribbons[J].WayId;
          if not Emitted then begin Mast(Last);Inc(Result) end;
          Mast(Current);Inc(Result);Wires(Last,Current);
          Emitted:=True
        finally Mesh.CurrentOsmId:=Saved end
      end else Emitted:=False;
      Last:=Current;HaveLast:=True
    end
  end
end;
end.
