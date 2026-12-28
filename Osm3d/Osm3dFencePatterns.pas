unit Osm3dFencePatterns;

{$mode objfpc}{$H+}
{ Shape identity and material order shared by the composite renderer and
  ray queries. No dependency on scene assembly or an OpenGL context. }
interface

uses Osm3dBuildingTextures;

const
  FirstOpenFence = 1;
  LastOpenFence = 2;
  FencePatternCount = 6;
  OpenFenceShape='WorldCaster_FenceOpen';
  SolidFenceShape='WorldCaster_FenceSolid';

  { Fence textures live under textures/surfaces/ (wood_fence_*.png, ...). }
  FENCE_TEX_DIR = BUILDING_TEX_ROOT + 'surfaces/';

  { Base file name (without _diffuse/_normal/_mask.png) per material. }
  FENCE_TEX_BASE: array[0..FencePatternCount - 1] of string = (
    'wood_fence',
    'chainlink_fence',
    'metal_fence',
    'concrete_fence',
    'hedge',
    'stone_wall');

implementation
end.
