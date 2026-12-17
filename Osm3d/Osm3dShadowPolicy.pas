unit Osm3dShadowPolicy;

{$I castleconf.inc}

interface

type
  TShadowMode = (shOff, shRaster, shCachedTrees, shRayAtlas, shRayScreen);
  TShadowStatus = (ssDisabled, ssPreparing, ssReady, ssRasterFallback, ssFailed);
  TShadowPlan = record
    Mode: TShadowMode;
    Size, Filter, Distance: Integer;
    World, Reflections: Boolean;
  end;

const
  ShadowStatusNames: array[TShadowStatus] of string =
    ('disabled','preparing','ready','raster_fallback','failed');

function ShadowPlan(Enabled, World, Reflections:Boolean;
  Backend, Size, Filter, Distance:Integer):TShadowPlan;
function ShadowStatus(Mode:TShadowMode; RasterDone, ForestReady,
  RayReady, RayFailed, ScreenSubmitted:Boolean):TShadowStatus;

implementation

function ShadowPlan(Enabled, World, Reflections:Boolean;
  Backend, Size, Filter, Distance:Integer):TShadowPlan;
begin
  Result.Size:=Size;
  Result.Filter:=Filter;
  Result.Distance:=Distance;
  Result.World:=World and Enabled;
  if not Enabled then Result.Mode:=shOff
  else if not World then Result.Mode:=shRaster
  else case Backend of
    1: Result.Mode:=shCachedTrees;
    2: Result.Mode:=shRayAtlas;
    3: Result.Mode:=shRayScreen;
    else Result.Mode:=shRaster;
  end;
  Result.Reflections:=Reflections and (Result.Mode in [shRayAtlas,shRayScreen]);
end;

function ShadowStatus(Mode:TShadowMode; RasterDone, ForestReady,
  RayReady, RayFailed, ScreenSubmitted:Boolean):TShadowStatus;
begin
  Result:=ssPreparing;
  case Mode of
    shOff: Result:=ssDisabled;
    shRaster: if RasterDone then Result:=ssReady;
    shCachedTrees: if RasterDone and ForestReady then Result:=ssReady;
    shRayAtlas:
      if RasterDone then begin
        if RayFailed then Result:=ssRasterFallback
        else if RayReady then Result:=ssReady;
      end;
    shRayScreen:
      if RayFailed then Result:=ssFailed
      else if RayReady and ScreenSubmitted then Result:=ssReady;
  end;
end;

end.
