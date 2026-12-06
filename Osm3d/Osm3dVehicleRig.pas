unit Osm3dVehicleRig;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
const MaxVehicleWheels=6;
type
  TVehicleWheelDefinition=record
    Pivot:TVector3;
    Radius:Single;
    Steerable:Boolean;
    GeometryName:string;
  end;
  TVehicleRigDefinition=record
    Count:Integer;
    BodyName:string;
    FrontZ,RearZ,Wheelbase,MaxRadius:Single;
    Wheels:array[0..MaxVehicleWheels-1]of TVehicleWheelDefinition;
  end;
function ReadVehicleRig(const Url:string):TVehicleRigDefinition;
implementation
uses Classes,SysUtils,Math,fpjson,jsonparser,CastleDownload,CastleLog;
function ReadVehicleRig(const Url:string):TVehicleRigDefinition;
var Stream:TStream;Data:TJSONData;Obj,W:TJSONObject;Rows,P:TJSONArray;I,RearCount:Integer;RearSum:Single;
begin
  Result:=Default(TVehicleRigDefinition);Stream:=nil;Data:=nil;
  try
    try
      Stream:=Download(Url);Data:=GetJSON(Stream);
      if not(Data is TJSONObject)then raise Exception.Create('Object expected');
      Obj:=TJSONObject(Data);
      if Obj.Get('version',0)<>1 then raise Exception.Create('Unsupported wheel rig version');
      Rows:=Obj.Arrays['wheels'];
      if(Rows.Count<4)or(Rows.Count>MaxVehicleWheels)then raise Exception.Create('Invalid wheel count');
      Result.BodyName:=Obj.Get('body','RV_BodyGeometry');Result.Count:=Rows.Count;
      Result.FrontZ:=-1e10;Result.RearZ:=1e10;RearSum:=0;RearCount:=0;
      for I:=0 to Rows.Count-1 do begin
        W:=Rows.Objects[I];P:=W.Arrays['pivot'];
        if P.Count<>3 then raise Exception.Create('Invalid axle pivot');
        Result.Wheels[I].Pivot:=Vector3(P.Floats[0],P.Floats[1],P.Floats[2]);
        Result.Wheels[I].Radius:=W.Get('radius',0.0);
        Result.Wheels[I].Steerable:=W.Get('steerable',False);
        Result.Wheels[I].GeometryName:=W.Get('geometry','');
        if not InRange(Result.Wheels[I].Radius,0.1,1.5)or
          (Result.Wheels[I].GeometryName='')or
          IsNan(Result.Wheels[I].Pivot.X)or IsInfinite(Result.Wheels[I].Pivot.X)or
          IsNan(Result.Wheels[I].Pivot.Y)or IsInfinite(Result.Wheels[I].Pivot.Y)or
          IsNan(Result.Wheels[I].Pivot.Z)or IsInfinite(Result.Wheels[I].Pivot.Z)or
          (Result.Wheels[I].Pivot.Length>15)then raise Exception.Create('Invalid wheel dimensions');
        Result.FrontZ:=Max(Result.FrontZ,Result.Wheels[I].Pivot.Z);
        Result.RearZ:=Min(Result.RearZ,Result.Wheels[I].Pivot.Z);
        Result.MaxRadius:=Max(Result.MaxRadius,Result.Wheels[I].Radius);
        if not Result.Wheels[I].Steerable then begin
          RearSum:=RearSum+Result.Wheels[I].Pivot.Z;Inc(RearCount);
        end;
      end;
      { A multi-axle bogie turns about its centre; paired tyres keep the same Z. }
      if RearCount>0 then Result.RearZ:=RearSum/RearCount;
      Result.Wheelbase:=Result.FrontZ-Result.RearZ;
      if Result.Wheelbase<0.5 then raise Exception.Create('Invalid wheelbase');
    except on E:Exception do begin
      WritelnWarning('Vehicle rig',Url+': '+E.Message);
      Result:=Default(TVehicleRigDefinition);
    end end;
  finally Data.Free;Stream.Free end;
end;
end.
