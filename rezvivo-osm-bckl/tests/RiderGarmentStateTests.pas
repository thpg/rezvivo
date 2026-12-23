program RiderGarmentStateTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, fpjson, RiderGarmentState;
var P,Q:TRiderGarmentParameters;A,B,C:TGarmentRecipe;O:TJSONObject;
  I,X,Y:Integer;H,F,H2,F2,Energy,AfterEnergy,Variation:Double;
  HB,HF,HB2,HF2:Single;
  Broad,Fine:TGarmentHeights;
procedure Check(Ok:Boolean;const Message:string);
begin if not Ok then raise Exception.Create(Message)end;
begin
  { Place a broad wrinkle directly under the pocket rim in the same 1.8 m
    frame as riderFabricRest. Only the normal band may use its relief. }
  FillChar(A,SizeOf(A),0);
  for I:=0 to High(A)do begin
    A[I].Width:=0.012;A[I].Length:=0.06;
    A[I].X:=0.38;A[I].Y:=1.185;A[I].Broad:=True
  end;
  A[0].Height:=0.002;
  GarmentHeight(A,0.38,1.185,HB,HF);
  Check((Abs(HB)<1e-8)and(Abs(HF-0.002)<1e-6),'Pocket mouth crosses the support shell');
  Energy:=0;AfterEnergy:=0;Variation:=0;
  for I:=1 to 20 do begin
    P:=DefaultRiderGarment(I*7919);PrepareGarmentRecipe(P,A);PrepareGarmentRecipe(P,B);
    BakeGarmentHeight(A,Broad,Fine);
    for Y:=0 to GarmentAtlasHeight-1 do if Y mod 17=0 then
      for X:=0 to GarmentAtlasWidth-1 do if X mod 13=0 then begin
        GarmentHeight(A,((X+0.5)/GarmentAtlasWidth-0.5)*GarmentPanelCircumference,
          1+(Y+0.5)/GarmentAtlasHeight*0.48,HB,HF);
        Check(Abs(HB-Broad[Y*GarmentAtlasWidth+X])+Abs(HF-Fine[Y*GarmentAtlasWidth+X])<1e-6,'Fast bake differs from continuous cloth surface');
      end;
    Check(CompareByte(A,B,SizeOf(A))=0,'Non-deterministic garment');
    Q:=P;Inc(Q.Seed);PrepareGarmentRecipe(Q,C);
    Q:=P;Q.Revision:=1;Q.Adjusted:=True;PrepareGarmentRecipe(Q,B);
    Check(CompareByte(A[0],B[0],4*SizeOf(TGarmentFold))=0,'Pull redrew persistent upper creases');
    for Y:=0 to 70 do for X:=0 to 80 do begin
      GarmentHeight(A,-0.45+X*0.01125,1.02+Y*0.006,HB,HF);
      GarmentHeight(B,-0.45+X*0.01125,1.02+Y*0.006,HB2,HF2);
      H:=HB;F:=HF;H2:=HB2;F2:=HF2;
      Check(not IsNan(H+F+H2+F2),'Non-finite relief');
      Check(Abs(H)+Abs(F)<0.025,'Unbounded cloth relief');
      if Y<18 then begin Energy+=Abs(H)+Abs(F);AfterEnergy+=Abs(H2)+Abs(F2)end;
      GarmentHeight(C,-0.45+X*0.01125,1.02+Y*0.006,HB2,HF2);
      Variation+=Abs(H-HB2)+Abs(F-HF2);
    end;
    for Y:=0 to 70 do begin
      GarmentHeight(A,-0.45,1.02+Y*0.006,HB,HF);
      GarmentHeight(A,0.45,1.02+Y*0.006,HB2,HF2);
      Check(Abs(HB-HB2)+Abs(HF-HF2)<1e-7,'Discontinuous cloth seam');
    end;
    GarmentHeight(A,0.12,0.95,HB,HF);Check((HB=0)and(HF=0),'Cloth escaped its sewn hem');
    O:=WriteRiderGarment(Q);
    try P:=ReadRiderGarment(O,DefaultRiderGarment);
      Check((P.Seed=Q.Seed)and(P.Revision=Q.Revision)and P.Adjusted,'History did not survive serialization');
    finally O.Free end;
  end;
  Check(Variation>1,'Different garments look identical');
  Check(AfterEnergy<Energy*0.72,'Hem pull does not release lower gathers');
  Writeln('GARMENT_STATE_OK lower_relief_ratio=',AfterEnergy/Energy:0:4);
end.
