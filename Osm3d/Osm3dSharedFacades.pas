unit Osm3dSharedFacades;
{$mode objfpc}{$H+}

{ Stacked OSM multipolygons can share part of an exterior or courtyard.
  Pick one exterior skin on those segments before emitting the wall meshes.
  Never modify triangle ranges, roof outlines or building anchors afterwards. }
interface

uses Classes, SysUtils, Contnrs, CastleVectors, Osm3dOsmData, Osm3dBuildingParts;
type
  TWallOwnership = record
    Covered: Boolean;
    BottomY: Single;
  end;
  TWallOwnerships = array of TWallOwnership;

  TSharedFacades = class
  private type
    TClaim = record
      Id: Int64;
      Bottom, Eave: Single;
      Support: Integer;
    end;
    TFlatRoof = record
      Levels:Integer;
      Ring:array of TVector3;
    end;
  private
    FCandidates, FIndex: TFPHashList;
    FClaims: array of TClaim;
    FSupports: array of TFlatRoof;
    FSupportCount:Integer;
    FNeedsSupports: Boolean;
  public
    constructor Create(Dataset:TOSMDataset; Parts:TBuildingPartSelection; Shard,ShardCount:Integer);
    destructor Destroy;override;
    function Candidate(Rel:TOSMRelation):Boolean;
    function Any:Boolean;
    procedure RegisterWalls(Id:Int64;const Ring:array of TVector3;
      Bottom,Eave:Single;FlatLevels:Integer=0);
    function SupportedBase(Id:Int64;const Ring:array of TVector3;MinLevel:Integer;
      NominalY:Single;out BaseY:Single):Boolean;
    function Resolve(Id:Int64;const Ring:array of TVector3;Bottom:Single):TWallOwnerships;
  end;

implementation
uses Math, Osm3dCarveLattice;

constructor TSharedFacades.Create(Dataset:TOSMDataset; Parts:TBuildingPartSelection; Shard,ShardCount:Integer);
var
  Touched:TFPHashList;
  R,Other:TOSMRelation;
  W:TOSMWay;
  I,J,Pass:Integer;
  A,B:Int64;
  K:ShortString;
  Role:string;
  procedure IncludeCandidate(Rel:TOSMRelation);
  var Name:ShortString;
  begin
    Name:=IntToStr(Rel.Id);
    if Rel.Tags.HasKey('building:min_level') or Rel.Tags.HasKey('min_level') then
      FNeedsSupports:=True;
    if FCandidates.Find(Name)=nil then FCandidates.Add(Name,Rel);
  end;
begin
  inherited Create;
  FCandidates:=TFPHashList.Create;
  FIndex:=TFPHashList.Create;
  Touched:=TFPHashList.Create;
  try
    { Only plan rings that meet this shard, even when the neighbour is built
      by another worker. A shared node pair is a cheap candidate filter.
      The deciding test below uses directed, projected, sanitised edges. }
    for Pass:=0 to 1 do begin
      if (Pass=1) and (Touched.Count=0) then Break;
      for R in Dataset.Relations.Values do begin
        if (R=nil) or ((Pass=0) and (ShardCount>1) and (R.Id mod ShardCount<>Shard)) then Continue;
        if (R.Tags.GetLower('type')<>'multipolygon') or Parts.Hidden('relation',R.Id) or
           not (R.Tags.HasKey('building') or Parts.PartVisible('relation',R.Id)) then Continue;
        for I:=0 to R.MemberCount-1 do begin
          if R.Members[I].Kind<>omkWay then Continue;
          Role:=LowerCase(R.Members[I].Role);
          if (Role<>'outer') and (Role<>'inner') and (Role<>'') then Continue;
          W:=Dataset.FindWay(R.Members[I].Ref);
          if W=nil then Continue;
          for J:=1 to High(W.NodeRefs) do begin
            A:=W.NodeRefs[J-1]; B:=W.NodeRefs[J];
            if A=B then Continue;
            K:=IntToStr(Min(A,B))+':'+IntToStr(Max(A,B));
            Other:=TOSMRelation(Touched.Find(K));
            if Pass=0 then begin
              if Other=nil then Touched.Add(K,R);
            end else if (Other<>nil) and (Other<>R) then begin
              IncludeCandidate(Other);
              IncludeCandidate(R);
            end;
          end;
        end;
      end;
    end;
  finally Touched.Free end;
end;

destructor TSharedFacades.Destroy;
begin FIndex.Free;FCandidates.Free;inherited end;

function TSharedFacades.Candidate(Rel:TOSMRelation):Boolean;
begin Result:=FCandidates.Find(IntToStr(Rel.Id))<>nil end;

function TSharedFacades.Any:Boolean;
begin Result:=FCandidates.Count>0 end;

function DirectedKey(const A,B:TVector3):ShortString;
  function Bits(const V:Single):string;
  var U:Cardinal;
  begin
    if V=0 then U:=0 else Move(V,U,SizeOf(U));
    Result:=IntToHex(U,8);
  end;
begin Result:=Bits(A.X)+Bits(A.Z)+Bits(B.X)+Bits(B.Z) end;

procedure TSharedFacades.RegisterWalls(Id:Int64;const Ring:array of TVector3;
  Bottom,Eave:Single;FlatLevels:Integer);
var I,J,Support:Integer;K:ShortString;
begin
  Support:=-1;
  if FNeedsSupports and (FlatLevels>0) and (Length(Ring)>=3) then begin
    Support:=FSupportCount;
    if Support>=Length(FSupports) then SetLength(FSupports,Max(4,Support*2));
    Inc(FSupportCount);
    FSupports[Support].Levels:=FlatLevels;
    SetLength(FSupports[Support].Ring,Length(Ring));
    for I:=0 to High(Ring) do FSupports[Support].Ring[I]:=Ring[I]
  end;
  for I:=0 to High(Ring) do begin
    K:=DirectedKey(Ring[I],Ring[(I+1) mod Length(Ring)]);
    J:=FIndex.FindIndexOf(K);
    if J<0 then begin
      J:=FIndex.Add(K,Self); { TFPHashList only indexes assigned values }
      if J>=Length(FClaims) then SetLength(FClaims,Max(32,Length(FClaims)*2));
      FClaims[J].Id:=Id;
      FClaims[J].Bottom:=Bottom;
      FClaims[J].Eave:=Eave;FClaims[J].Support:=Support;
    end else begin
      { These are ground-based walls sharing the same two terrain samples.
        Cover the full height including the lower of the foundations. }
      FClaims[J].Bottom:=Min(FClaims[J].Bottom,Bottom);
      if (Eave>FClaims[J].Eave) or ((Eave=FClaims[J].Eave) and (Id<FClaims[J].Id)) then begin
        FClaims[J].Id:=Id;
        FClaims[J].Eave:=Eave;FClaims[J].Support:=Support;
      end;
    end;
  end;
end;

function TSharedFacades.SupportedBase(Id:Int64;const Ring:array of TVector3;
  MinLevel:Integer;NominalY:Single;out BaseY:Single):Boolean;
var I,J,K:Integer;
  { Outer rings use clockwise XZ coordinates. Require the whole upper
    footprint to lie on a convex, solid lower roof. A matching party wall
    on a neighbouring building is not sufficient. }
  function Supports(const Lower:array of TVector3):Boolean;
  var A,B,Q:Integer;DX,DZ,Limit:Double;
    function Inside(const V:TVector3):Boolean;
    begin
      Result:=DX*(V.Z-Lower[A].Z)-DZ*(V.X-Lower[A].X)<=Limit
    end;
  begin
    Result:=False;
    for A:=0 to High(Lower) do begin
      B:=(A+1) mod Length(Lower);
      DX:=Lower[B].X-Lower[A].X;DZ:=Lower[B].Z-Lower[A].Z;
      { Independently snapped collinear nodes can fall on opposite
        sides of the common line. Allow one lattice step for containment.
        The supporting edge key remains exact in both coordinates. }
      Limit:=LATTICE_M_PER_UNIT*Hypot(DX,DZ);
      if not Inside(Lower[(B+1) mod Length(Lower)]) then Exit;
      for Q:=0 to High(Ring) do if not Inside(Ring[Q]) then Exit
    end;
    Result:=True
  end;
begin
  Result:=False;BaseY:=0;
  if (FSupportCount=0) or (Length(Ring)<3) or (MinLevel<=0) then Exit;
  for I:=0 to High(Ring) do begin
    J:=FIndex.FindIndexOf(DirectedKey(Ring[I],Ring[(I+1) mod Length(Ring)]));
    if (J<0) or (FClaims[J].Id=Id) then Continue;
    K:=FClaims[J].Support;
    if (K<0) or (FSupports[K].Levels<>MinLevel) or
       (Abs(FClaims[J].Eave-NominalY)>1) then Continue;
    if not Supports(FSupports[K].Ring) then Continue;
    BaseY:=FClaims[J].Eave;
    Exit(True)
  end
end;

function TSharedFacades.Resolve(Id:Int64;const Ring:array of TVector3;Bottom:Single):TWallOwnerships;
var I,J:Integer;
begin
  Result:=nil;
  if FIndex.Count=0 then Exit;
  SetLength(Result,Length(Ring));
  for I:=0 to High(Ring) do begin
    Result[I].BottomY:=Bottom;
    J:=FIndex.FindIndexOf(DirectedKey(Ring[I],Ring[(I+1) mod Length(Ring)]));
    if J<0 then Continue;
    Result[I].Covered:=FClaims[J].Id<>Id;
    Result[I].BottomY:=Min(Bottom,FClaims[J].Bottom);
  end;
end;
end.
