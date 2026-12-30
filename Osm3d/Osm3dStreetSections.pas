unit Osm3dStreetSections;

{$mode objfpc}{$H+}

{ Hand-set cross-sections for divided streets with a known alignment.
  Resolve once on the block-local dataset. All consumers, including the
  traffic graph and the terrain profiles, must see the same total width. }
interface

uses Osm3dOsmData;
procedure ApplyStreetSections(Dataset:TOSMDataset);

implementation

uses SysUtils, Osm3dPhotoRoadProfile;

procedure ApplyStreetSections(Dataset:TOSMDataset);
type TSection=record
    Way:TOSMWay;
    Width,RunIn,StartW,RunOut,EndW:Double;
    Plan:TPhotoRoadPlan;
  end;
var F:TFormatSettings;Sections:array of TSection;K:Integer;
  function IndexOf(Id:Int64):Integer;
  var I:Integer;
  begin
    for I:=0 to High(Sections) do if Sections[I].Way.Id=Id then Exit(I);
    Result:=-1
  end;
  procedure Taper(FromId,ToId:Int64;SharedWidth,Before,After:Double);
  var I,J:Integer;
  begin
    I:=IndexOf(FromId);J:=IndexOf(ToId);
    if (I<0) or (J<0) then Exit;
    if Sections[I].Way.NodeRefs[High(Sections[I].Way.NodeRefs)]<>
       Sections[J].Way.NodeRefs[0] then Exit;
    Sections[I].RunOut:=Before;Sections[I].EndW:=SharedWidth;
    Sections[J].RunIn:=After;Sections[J].StartW:=SharedWidth;
  end;
  procedure Carriageway(Id,StartNode,EndNode:Int64;Lanes:Integer;Width:Double);
  var Way:TOSMWay;Base:Double;
  begin
    Way:=Dataset.FindWay(Id);
    if (Way=nil) or (Length(Way.NodeRefs)<2) or
       (Way.NodeRefs[0]<>StartNode) or
       (Way.NodeRefs[High(Way.NodeRefs)]<>EndNode) or
       Way.HasPhotoProfile or (Length(Way.PhotoWidths)>0) then Exit;
    with Way.Tags do begin
      if not HasKeyValue('highway','primary') or
         not HasKeyValue('oneway','yes') or
         (StrToIntDef(Get('lanes'),0)<>Lanes) or
         HasKey('width:lanes') or HasKey('width:lanes:forward') or
         HasKey('width:carriageway') or HasKey('rezvivo:road_profile') then Exit;
      { Guard the old bulk estimate (3.3 m per lane and two 30 cm edges).
        A new measured width, survey or edited topology takes precedence. }
      if HasKey('width') then begin
        Base:=StrToFloatDef(Get('width'),-1,F);
        if Abs(Base-(3.3*Lanes+0.6))>0.005 then Exit;
      end;
      Add('width',FloatToStrF(Width,ffFixed,9,2,F));
      SetLength(Sections,Length(Sections)+1);
      Sections[High(Sections)].Way:=Way;
      Sections[High(Sections)].Width:=Width;
    end;
  end;
begin
  if Dataset=nil then Exit;
  F:=DefaultFormatSettings; F.DecimalSeparator:='.';
  {$I landmarks/GardenRingSections.inc}
  { Validate all stations before committing either end of a shared kerb. }
  try
    for K:=0 to High(Sections) do with Sections[K] do
      if RunIn+RunOut>0 then begin
        Plan:=BuildLaneTaper(Way,Dataset,Width,RunIn,StartW,RunOut,EndW);
        if Plan=nil then Exit;
      end;
    for K:=0 to High(Sections) do with Sections[K] do
      if Plan<>nil then Plan.Apply(Dataset);
  finally
    for K:=0 to High(Sections) do Sections[K].Plan.Free;
  end;
end;

end.
