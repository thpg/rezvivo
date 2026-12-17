unit Osm3dTreeShadows;

{$I castleconf.inc}

interface

uses CastleBoxes, CastleVectors, CastleTransform, TreeRenderer, TreeModel;

type
  { Enumeration can span multiple frames. The source owns instances and LOD
    data. The sink controls the spatial query and remaining work budget. }
  TTreeShadowSink = class abstract
  public
    function Intersects(const Box:TBox3D):Boolean;virtual;abstract;
    function AddTree(const Instance:TreeModel.TTreeInstance;const Profile:TTreeParams;
      const Position:TVector3;Shared:TTreeRenderer):Boolean;virtual;abstract;
    function TimeAvailable:Boolean;virtual;abstract;
    procedure DeferTrees(Count:Integer);virtual;abstract;
  end;

  TTreeShadowSource = class abstract(TCastleTransform)
  protected
    function GetShadowCacheRevision:QWord;virtual;abstract;
    function GetShadowAtlasRevision:QWord;virtual;abstract;
  public
    function CollectRtxTrees(Cache:TTreeShadowSink;var CellIndex,EntryIndex:Integer):Boolean;virtual;abstract;
    property ShadowCacheRevision:QWord read GetShadowCacheRevision;
    property ShadowAtlasRevision:QWord read GetShadowAtlasRevision;
  end;

implementation
end.
