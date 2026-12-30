program JoinedDeckTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,Osm3dGeoMath,Osm3dGeomBridges,Osm3dBridgeDetails,Osm3dJoinedDecks;

var D:TBridgeSpecArray;Checks:Integer;
procedure Check(B:Boolean;const MessageText:string);
begin
  if not B then raise Exception.Create(MessageText);
  Inc(Checks);
end;

function Pt(X,Z:Double):TXZ;
begin Result.X:=X;Result.Z:=Z end;

procedure Span(Index,NodeA,NodeB:Integer;X0,Z0,X1,Z1,Y0,Y1,W:Single;N:Integer);
var I,Dir:Integer;T:Double;
begin
  with D[Index] do begin
    WayId:=Index+1;EndNodes[0]:=NodeA;EndNodes[1]:=NodeB;
    case Index of
      0,3:OneWayLanes:=3;
      1,4:OneWayLanes:=2;
      else OneWayLanes:=5;
    end;
    Layer:=1;Width:=W;Details.PositiveRail:=brConcrete;Details.NegativeRail:=brMetal;
    SetLength(Center,N);SetLength(CenterY,N);SetLength(Sections,N);
    Dir:=Sign(X1-X0);
    for I:=0 to N-1 do begin
      T:=I/(N-1);
      Center[I]:=Pt(X0+(X1-X0)*T,Z0+(Z1-Z0)*T);
      CenterY[I]:=Y0+(Y1-Y0)*T;
      Sections[I].Positive:=Pt(Center[I].X,Center[I].Z-Dir*0.5*W);
      Sections[I].Negative:=Pt(Center[I].X,Center[I].Z+Dir*0.5*W);
    end;
  end;
end;

procedure Setup;
begin
  D:=nil;SetLength(D,7);
  Span(0,10,12,0,7,30,7.5,137,137,10.5,9);
  Span(1,11,12,0,11,30,7.5,137,137,7.2,9);
  Span(2,12,13,30,7.5,610,8,137,130,17,112);
  Span(3,14,15,26,-7.5,0,-7,135,135,10.5,8);
  Span(4,14,16,26,-7.5,0,-11,135,135,7.2,8);
  Span(5,17,14,80,-8,26,-7.5,135,135,17,10);
  Span(6,18,17,600,-8,80,-8,130.1,135,17,102);
  D[6].Sections[0].OpenSide:=-1;
  D[6].Sections[1].HasTip:=True;D[6].Sections[1].Tip:=Pt(595,-10);
end;

function Fit:Boolean;
begin Result:=JoinDeckPair(D,1,2,3,4,5,6,7) end;

function Same(const A,B:TXZ):Boolean;
begin Result:=(A.X=B.X) and (A.Z=B.Z) end;

procedure Verify;
var I,K,J,J2:Integer;Edge:TXZ;M,H,Prev:Double;
begin
  Setup;
  Check(Fit,'intact deck group not fitted');
  Check((D[0].Details.PositiveRail=brNone) and (D[1].Details.NegativeRail=brMetal),
    'median rail left in a lane or outside rail lost');
  Check((D[2].MedianWith=7) and (D[6].MedianWith=3),'missing common edge');
  Check((D[6].Sections[0].OpenSide=-1) and D[6].Sections[1].HasTip and
    Same(D[6].Sections[1].Tip,Pt(595,-10)),'far fork lost');
  for K in [0,3] do for I:=0 to High(D[K].Center) do begin
    Check(Same(D[K].Sections[I].Negative,D[K+1].Sections[I].Positive),'disjoint merge edges');
    Check(D[K].CenterY[I]=D[K+1].CenterY[I],'fork heights differ');
    Check(Abs((D[K].Sections[I].Negative.Z-D[K].Sections[I].Positive.Z)*5-
      (D[K+1].Sections[I].Negative.Z-D[K].Sections[I].Positive.Z)*3)<0.0001,
      'merge stripe changes lanes');
    Check(D[K].JoinedTaper[Ord(K=3)] and not D[K+1].JoinedTaper[Ord(K=3)],
      'approach narrowing not assigned to the through road');
    if I<High(D[K].Center) then begin
      Check((D[K].Sections[I].OpenSide=-1) and (D[K+1].Sections[I].OpenSide=1),
        'guard rail crosses merge');
      Check(D[K+1].Sections[I].Negative.Z<=D[K+1].Sections[I+1].Negative.Z+0.0001,
        'outer kerb changes direction');
    end;
  end;
  Prev:=0;
  for K in [0,2] do for I:=0 to High(D[K].Center) do begin
    Edge:=D[K].Sections[I].Positive;H:=D[K].CenterY[I];
    if Edge.X>600.001 then Continue;
    M:=1e6;
    for J:=3 to 6 do if J<>4 then with D[J] do
      if (Edge.X>=Center[High(Center)].X-0.01) and (Edge.X<=Center[0].X+0.01) then begin
        for J2:=0 to High(Center) do
          if Same(Sections[J2].Positive,Edge) then M:=Min(M,Abs(CenterY[J2]-H));
      end;
    Check(M=0,'misaligned row or elevation');
    if I>0 then begin
      Check(D[K].AccumLen[I]>D[K].AccumLen[I-1],'texture run reversed');
      Check(Abs(H-Prev)<0.06*(D[K].AccumLen[I]-D[K].AccumLen[I-1]),'deck step');
    end;
    Prev:=H;
  end;
  Check(not Fit,'already joined road was altered twice');
end;

begin
  Verify;
  Setup;SetLength(D,6);Check(not Fit,'incomplete group accepted');
  Check(D[0].Details.PositiveRail=brConcrete,'partial write');
  Setup;D[4].OneWayLanes:=1;Check(not Fit,'incompatible lane counts');
  Setup;D[2].OneWayLanes:=0;Check(not Fit,'two-way road treated as one-way');
  Setup;D[5].Layer:=2;Check(not Fit,'mixed layers');
  Setup;D[4].EndNodes[0]:=99;Check(not Fit,'different fork node');
  Setup;D[2].Center[2]:=D[2].Center[0];Check(not Fit,'folded span');
  Setup;D[3].CenterY[High(D[3].Center)]:=122;Check(not Fit,'split-level roads forced together');
  Setup;D[6].Sections[3].OpenSide:=1;Check(not Fit,'median fork hidden');
  Setup;D[1].Sections:=nil;Check(not Fit,'missing ramp sections');
  WriteLn('PASS ',Checks,' shared deck checks');
end.
