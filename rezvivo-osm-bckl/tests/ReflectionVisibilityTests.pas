program ReflectionVisibilityTests;
{$mode objfpc}{$H+}
uses SysUtils,CastleVectors,Osm3dReflectionVisibility;
var B:TReceiverBlocks;C:TReflectionCoverage;
  E,D:TVector3;I:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin
  if not Value then raise Exception.Create(Msg);
end;
begin
  B:=Default(TReceiverBlocks);
  C:=CountReflectionCoverage(B);
  Check(not SignificantReflection(C,True),'empty view must sleep immediately');
  Check(SizeOf(B)=480,'std430 ticket stride');
  B[5].Liquid:=256;
  C:=CountReflectionCoverage(B);
  Check((C.Water=256) and (C.NearCount=0) and (C.Middle=0) and (C.Film=0) and
    SignificantReflection(C,False),'open water');
  B[5].Liquid:=40;C:=CountReflectionCoverage(B);
  Check(not SignificantReflection(C,False) and SignificantReflection(C,True),'water hysteresis');
  B[5].Liquid:=17 shl 16;C:=CountReflectionCoverage(B);
  Check((C.Film=17) and not SignificantReflection(C,True),'distant wet asphalt');
  B[5].Liquid:=33 shl 16;C:=CountReflectionCoverage(B);
  Check(not SignificantReflection(C,False) and SignificantReflection(C,True),'film hysteresis');
  B[5].Liquid:=(33 shl 16)+21;C:=CountReflectionCoverage(B);
  Check(SignificantReflection(C,False),'combined water and puddle');
  B[5].Liquid:=17 shl 16;B[5].Solid:=7;C:=CountReflectionCoverage(B);
  Check(not SignificantReflection(C,False) and SignificantReflection(C,True),'tiny pane and wet road');
  B[5].Solid:=8;C:=CountReflectionCoverage(B);
  Check(SignificantReflection(C,False),'near glazing and water film');
  for I:=0 to High(B) do B[I].Solid:=4 shl 16;
  C:=CountReflectionCoverage(B);
  Check((C.Peak=4) and (C.Middle=240) and not SignificantReflection(C,True),
    'isolated glints do not qualify as one nearby surface');
  B[4].Solid:=29 shl 16;C:=CountReflectionCoverage(B);
  Check(SignificantReflection(C,False),'a single coherent reflective patch');
  for I:=0 to High(B) do begin
    B[I].Liquid:=105+(37 shl 16);B[I].Solid:=28+(86 shl 16);
  end;
  C:=CountReflectionCoverage(B);
  Check((C.Water=6300) and (C.NearCount=1680) and (C.Middle=5160) and
    (C.Film=2220) and (C.FilmBlocks=60) and (C.GlossBlocks=60) and (C.Peak=86),'decode all counters');
  E:=Vector3(-8430,184,396);D:=Vector3(1,0,0);
  Check(SameReflectionView(E,E+Vector3(0,0,1),D,D),'ordinary travel');
  Check(not SameReflectionView(E,E,D,-D),'reverse camera');
  Check(not SameReflectionView(E,E+Vector3(2,0,8),D,D),'teleport');
  Writeln('PASS visible receiver area, proximity, hysteresis, scattered glints, camera cuts');
end.
