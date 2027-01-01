program BrakeBatterySceneTests;

{$mode objfpc}{$H+}

uses SysUtils, X3DNodes, GameBrakeBatteries;

procedure Check(Ok:Boolean;const Msg:String);
begin
  if not Ok then raise Exception.Create(Msg);
end;

{ Garden Ring, 0.8.5. The first brake credit activates an initially
  empty Switch after the shader library is sealed. A scene volume flag
  alone does not exclude this shape from camera and depth passes. }
procedure CheckCells(Count:Integer);
var Scene:TBrakeBatteries; I:Integer; Switch:TSwitchNode; Mount:TTransformNode;
    Shape:TShapeNode; Mesh:TIndexedTriangleSetNode;
begin
  Scene:=TBrakeBatteries.CreateForRiders(nil,Count);
  try
    Check(not Scene.Exists,'empty accumulator visible on startup');
    Check(not Scene.CastShadows,'indicator casts shadow volumes');
    Check(Scene.RootNode.FdChildren.Count=Count,'wrong local cell count');
    Mesh:=nil;
    for I:=0 to Count-1 do begin
      Switch:=Scene.RootNode.FdChildren[I] as TSwitchNode;
      Check(Switch.WhichChoice=-1,'cell visible before the first deposit');
      Switch.WhichChoice:=0;
      Mount:=Switch.FdChildren[0] as TTransformNode;
      Shape:=Mount.FdChildren[0] as TShapeNode;
      Check(not (Shape.Appearance as TAppearanceNode).ShadowCaster,
        'battery requested a depth shader on first charge');
      if Mesh=nil then Mesh:=Shape.Geometry as TIndexedTriangleSetNode;
      Check(Shape.Geometry=Mesh,'per-rider cell mesh duplication');
      Switch.WhichChoice:=-1;
    end;
  finally
    Scene.Free;
  end;
end;

begin
  CheckCells(0);CheckCells(1);CheckCells(4);
  WriteLn('PASS battery activation, shared cell geometry and shadow exclusion');
end.
