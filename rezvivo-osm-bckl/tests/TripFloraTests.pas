{ Regressions for planting on clipped grass and for the shared 3D meshes.
  No GL context, simulator or map download needed. }
program TripFloraTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, GrassModel, CastleVectors, Osm3dTripFlora, Osm3dTripPlantMesh;

procedure Check(OK:Boolean; const MessageText:string);
begin
  if not OK then raise Exception.Create(MessageText);
end;

function Field(Origin:Integer; Reverse:Boolean; Test:Integer):TTripSites;
var
  M:TTripMeadow;
  I,J,X,Z:Integer;
  P:TGrassPatch;
begin
  M.Start(Origin,Origin,128);
  for I:=0 to 127 do for J:=0 to 127 do
  begin
    X:=Origin+I; Z:=Origin+J;
    if Reverse then begin X:=Origin+127-I; Z:=Origin+127-J end;
    P:=WholeGrassPatch(X,Z,2);
    P.Base.Y:=2+0.07*X;
    P.SlopeX:=0.07;
    P.Reserved:=0.99;
    if Abs(P.Base.X)<3 then Continue;
    case Test of
      1: P.Reserved:=-2.2;
      2: P.SlopeX:=1;
      3: begin P.AX:=0.2;P.BX:=0.4;P.CX:=0.5 end;
    end;
    M.Cover(P,X,Z);
  end;
  Result:=M.Finish;
end;

procedure CheckSites;
var
  A,B,C:TTripSites;
  I,J:Integer;
  S:TTripSpecies;
  Species:set of TTripSpecies;
  X,Y,Z:Single;
  Found:Boolean;
begin
  A:=Field(-64,False,0); B:=Field(-64,True,0); C:=Field(-53,False,0);
  Check((Length(A)>200) and (Length(A)<675),'plant density');
  Check(Length(A)=Length(B),'different site counts');
  Species:=[];
  for I:=0 to High(A) do
  begin
    S:=A[I].Species;
    Include(Species,S);
    Check((S=B[I].Species) and CompareMem(@A[I].Plant,@B[I].Plant,SizeOf(TTripPlant)),
      'order dependent planting');
    X:=A[I].Plant.Root.X;Y:=A[I].Plant.Root.Y;Z:=A[I].Plant.Root.Z;
    Check(Abs(Y-2-0.07*Floor(X)+0.045)<0.0001,'not on the surface');
    Check(Abs(X)>=3+TripPlantRadius[S]*A[I].Plant.Root.W,'crown overlaps a road');
    if (Abs(X)>48) or (Abs(Z)>48) then Continue;
    Found:=False;
    for J:=0 to High(C) do
      if (C[J].Plant.Root.X=X) and (C[J].Plant.Root.Z=Z) then
      begin
        Check((C[J].Species=S) and CompareMem(@A[I].Plant,@C[J].Plant,SizeOf(TTripPlant)),
          'species or size changed in a moving window');
        Found:=True; Break;
      end;
    Check(Found,'plant disappeared in the next window');
  end;
  Check(Species=[Low(TTripSpecies)..High(TTripSpecies)],'missing species');
  for I:=1 to 3 do Check(Length(Field(-64,False,I))=0,'unsuitable soil accepted');
  WriteLn('Trip: ',Length(A),' stable sites, road clear');
end;

procedure CheckMeshes;
var
  S:TTripSpecies;
  Fine:Boolean;
  M:TTripMesh;
  I,N,Insect:Integer;
  Height,Width:Single;
begin
  for S:=Low(S) to High(S) do
  begin
    N:=0;
    for Fine:=False to True do
    begin
      M:=BuildTripMesh(S,Fine);
      Check((Length(M.Indices)>N) and (Length(M.Indices) mod 3=0),'missing LOD');
      N:=Length(M.Indices);
      Height:=0; Width:=0; Insect:=0;
      for I:=0 to High(M.Indices) do Check(M.Indices[I]<Length(M.Vertices),'index range');
      for I:=0 to High(M.Vertices) do with M.Vertices[I] do
      begin
        Check(Abs(Normal.LengthSqr-1)<0.001,'invalid normal');
        Height:=Max(Height,Position.Y);
        Width:=Max(Width,Sqrt(Sqr(Position.X)+Sqr(Position.Z)));
        Check((Position.Y>=-1.10) and (Position.Y<=TripPlantHeight[S]),'height bound');
        if (Surface.Z=0) and (Surface.Y=0) and (Position.Y<0) then
          Check(-Position.Y>=0.07+0.73*Sqrt(Sqr(Position.X)+Sqr(Position.Z)),'floating root');
        if Surface.Z>=9 then
        begin
          Inc(Insect);
          Check((Bloom.X>0) and (Bloom.Y>0),'missing butterfly orbit');
        end;
        Check((Surface.X>=0) and (Surface.X<=1) and (Surface.Y>=0) and (Surface.Y<=1),'UVs');
      end;
      Check((Insect>0)=(Fine and (S in [tsLotus,tsBells,tsFern])),'butterfly LOD');
      WriteLn(S,' ',Fine,' ',N div 3,' triangles, height ',Height:0:2,', radius ',Width:0:2);
      Check((Width<=TripPlantRadius[S]) and (Height>2.5),'size of '+IntToStr(Ord(S)));
    end;
  end;
end;

begin
  CheckSites;
  CheckMeshes;
  WriteLn('TRIP_FLORA_OK');
end.
