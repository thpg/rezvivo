program UrbanParkingTests;

{$mode objfpc}{$H+}

uses SysUtils, Math, Osm3dGeoMath, Osm3dOsmData, Osm3dOsmIndex, Osm3dParking;
var
  Data:TOSMDataset;
  Proj:TLocalProjection;
  Idx:TOsmRoadIndex;
  A,B,C,D:Single;

procedure Road(Id:Integer; Kind:string; Z:Single; Bridge:Boolean=False);
var W:TOSMWay;
begin
  Data.AddNode(TOSMNode.Create(Id,Proj.Unproject(-30,Z)));
  Data.AddNode(TOSMNode.Create(Id+1,Proj.Unproject(30,Z)));
  W:=TOSMWay.Create(Id); W.Tags.Add('highway',Kind);
  if Bridge then W.Tags.Add('bridge','yes');
  W.NodeRefs:=[Int64(Id),Id+1]; Data.AddWay(W)
end;

procedure Check(OK:Boolean; const Msg:string);
begin
  if not OK then raise Exception.Create(Msg)
end;

procedure Grade;
var M,K:Integer; P:TCarFootprint; H:TContactHeights; Y,A,B:Single;
begin
  for M:=0 to High(ParkedFootprints) do begin
    P:=ParkedFootprints[M];
    for K:=0 to 3 do H[K]:=142+0.07*P[K].Z+0.09*P[K].X;
    Check(FitParkedAxles(P,H,Y,A,B),'plane fit');
    Check((Abs(Y-141.997)<0.001) and (Abs(Tan(A)+0.07)<0.0001)
      and (Abs(Tan(B)/Cos(A)-0.09)<0.0001),'slope mismatch');
    H[0]+=0.22;
    Check(not FitParkedAxles(P,H,Y,A,B),'one wheel suspended')
  end
end;

begin
  Grade;
  Data:=TOSMDataset.Create;
  Proj:=TLocalProjection.Create(TLatLon.Make(49,12));
  try
    Road(10,'track',0);
    Road(20,'cycleway',14);
    Road(30,'footway',28);
    Road(40,'secondary',42);
    Road(50,'path',56,True);
    Idx:=TOsmRoadIndex.Build(Data,Proj);
    try
      Check(Idx.VehicularSegCount=1,'footways affect transit stops');
      Check(not Idx.NearestVehicularSeg(0,0,10,A,B,C,D),'bus stop on track');
      Check(Idx.NearestVehicularSeg(0,42,10,A,B,C,D),'lost bus stop');
      Check(Idx.BlocksParking(0,3.8,0,1,2.4,1,True),'bumper over track');
      Check(Idx.BlocksParking(0,14,0.6,0.8,2.4,1,True),'diagonal cycleway');
      Check(Idx.BlocksParking(0,28,1,0,2.4,1,False),'footway in street bay');
      Check(Idx.BlocksParking(0,42,1,0,2.4,1,True),'motor lane blocked');
      Check(not Idx.BlocksParking(0,42,1,0,2.4,1,False),'explicit lane lost');
      Check(not Idx.BlocksParking(0,56,1,0,2.4,1,True),'path on bridge');
      Check(not Idx.BlocksParking(0,7,0,1,2.4,1,True),'legal parking area lost')
    finally Idx.Free end
  finally Proj.Free; Data.Free end;
  WriteLn('PASS parking clearances')
end.
