unit Osm3dDeckLighting;
{$mode objfpc}{$H+}

{ Place lamps on the final deck, never at the highest or lowest terrain
  sample at the same XZ. The POI batch supplies both the body and lens. }
interface

uses Osm3dGeomBridges, Osm3dGeomPOI;

procedure AppendDeckLamps(const Spans:TBridgeSpecArray;var Fixtures:TPOIInstanceArray);

implementation
uses Math, CastleVectors, Osm3dGeoMath, Osm3dBridgeDetails;

procedure AppendDeckLamps(const Spans:TBridgeSpecArray;var Fixtures:TPOIInstanceArray);
var
  N,I:Integer;
  function Occupied(const P:TVector3):Boolean;
  var K:Integer;D:TVector3;
  begin
    for K:=0 to N-1 do if TPOIBuilderExt.IsLamp(Fixtures[K].Kind) then begin
      D:=P-Fixtures[K].Position;
      if (Abs(D.Y)<1.9) and (Sqr(D.X)+Sqr(D.Z)<Sqr(5.5)) then Exit(True);
    end;
    Result:=False;
  end;

  procedure Place(const S:TBridgeSpec);
  var
    J,Side,Count,Row,Last:Integer;
    Total,Step,D,Len,T,Start,DX,DZ,Pitch,First,Inset,LampH:Double;
    Twin:Boolean;
    function LengthXZ(K:Integer):Double;
    begin
      Result:=Hypot(S.Center[K+1].X-S.Center[K].X,S.Center[K+1].Z-S.Center[K].Z);
    end;
    function OpenEdge:Boolean;
    begin
      Result:=False;
      if Length(S.Sections)<>Length(S.Center) then Exit;
      with S.Sections[J] do Result:=(OpenSide=Side) or
        ((Side>0) and WalkPositive) or ((Side<0) and WalkNegative);
    end;
    function Edge(K:Integer):TXZ;
    var NX,NZ:Double;
    begin
      if Length(S.Sections)=Length(S.Center) then begin
        if Side>0 then Exit(S.Sections[K].Positive);
        Exit(S.Sections[K].Negative);
      end;
      PerpAt(S.Center,K,NX,NZ);
      Result.X:=S.Center[K].X+NX*Side*S.Width*0.5;
      Result.Z:=S.Center[K].Z+NZ*Side*S.Width*0.5;
    end;
    procedure Append;
    var A,B:TXZ;P:TVector3;NX,NZ:Double;
    begin
      if OpenEdge then Exit;
      if S.Details.Suspension then begin
        if (S.Details.Side<>0) and (Side<>S.Details.Side) then Exit;
        if (Abs(D-First)<3.1) or (Abs(D-Total+First)<3.1) then Exit;
      end else if Twin and (((Side>0) and (S.Details.PositiveRail=brNone)) or
        ((Side<0) and (S.Details.NegativeRail=brNone))) then Exit;
      A:=Edge(J);B:=Edge(J+1);
      NX:=Side*DZ;NZ:=-Side*DX;
      P:=Vector3(A.X+T*(B.X-A.X)-NX*Inset,
        S.CenterY[J]+T*(S.CenterY[J+1]-S.CenterY[J]),
        A.Z+T*(B.Z-A.Z)-NZ*Inset);
      if Twin and (Inset<0) then P.Y+=0.14;
      if Occupied(P) then Exit;
      if N=Length(Fixtures) then SetLength(Fixtures,N+32);
      with Fixtures[N] do begin
        if Twin then Kind:=pkxLampBridge else Kind:=pkxLampCurved;
        Position:=P;Height:=LampH;
        Rotation:=ArcTan2(-NX,-NZ);
      end;
      Inc(N);
    end;
  begin
    Twin:=S.Details.Suspension or
      ((S.Details.DeckGroup<>'') and (S.Width>=8.5) and (S.Details.DeckOffset=0));
    Pitch:=S.Details.LampSpacing;LampH:=S.Details.LampHeight;Inset:=S.Details.LampInset;
    if Twin and (Pitch=0) then begin
      Pitch:=31;LampH:=13.2;Inset:=-0.37;
    end;
    Last:=High(S.Center);
    if (Last<1) or (High(S.CenterY)<>Last) or (S.Width<1.0) or
       (Pitch<8) or (LampH<3) or
       (Inset>=S.Width*0.5) then Exit;
    Total:=0;
    for J:=0 to Last-1 do Total:=Total+LengthXZ(J);
    if (Total<Max(8.0,0.42*Pitch)) or (Twin and ((Total<32) or (S.Width<7))) then Exit;
    First:=0.5*(Total-Min(S.Details.MainSpan,Total*0.85));
    Count:=Max(1,Round(Total/Pitch));
    Step:=Total/Count;
    J:=0;Start:=0;Len:=LengthXZ(J);
    { Half a pitch at either end. Adjacent spans do not double a post at
      the joint. Walk each polyline just once, including zero-length joins. }
    for Row:=0 to Count-1 do begin
      D:=(Row+0.5)*Step;
      while (J<Last-1) and ((Len<0.001) or (Start+Len<D)) do begin
        Start:=Start+Len;Inc(J);Len:=LengthXZ(J);
      end;
      if Len<0.001 then Exit;
      T:=EnsureRange((D-Start)/Len,0.0,1.0);
      DX:=(S.Center[J+1].X-S.Center[J].X)/Len;
      DZ:=(S.Center[J+1].Z-S.Center[J].Z)/Len;
      for Side:=-1 to 1 do if (Side<>0) and
        ((S.Details.LampSide=0) or (Side=S.Details.LampSide)) and
        ((S.CurbSign=0) or (Side=-S.CurbSign)) then Append;
    end;
  end;
begin
  N:=Length(Fixtures);
  for I:=0 to High(Spans) do with Spans[I].Details do
    if (LampSpacing>0) or Suspension or (DeckGroup<>'') then Place(Spans[I]);
  if Length(Fixtures)<>N then SetLength(Fixtures,N);
end;

end.
