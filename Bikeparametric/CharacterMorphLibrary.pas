unit CharacterMorphLibrary;
{$mode objfpc}{$H+}

{ Immutable anatomical fields, shared by cyclists, walkers and runners.
  An instance keeps only array references and its own coefficients/results.
  Evicting a definition never invalidates a live character: FPC retains the
  referenced arrays. No scene nodes, GL objects or fitted vertices live here. }
interface
uses CastleVectors, RiderBodyParameters;
type
  TCharacterMorphVectors = array of TVector3;
  TCharacterMorphFields = array[0..RiderBodyTargetCount-1] of TCharacterMorphVectors;
  TCharacterMorphShape = record
    Name: string;
    First, Count: Integer;
    DeltaP, DeltaN: TCharacterMorphFields;
  end;
  TCharacterMorphDefinition = record
    VertexCount, TargetCount, InseamVertex: Integer;
    HasInseamPoint, ShinFit, FittedNeckline: Boolean;
    InseamPoint: TVector3;
    InseamDelta: array[0..RiderBodyTargetCount-1] of TVector3;
    HasSeatPoint: Boolean;
    SeatPoint: TVector3;
    SeatDelta: array[0..RiderBodyTargetCount-1] of TVector3;
    Shapes: array of TCharacterMorphShape;
  end;
  TCharacterMorphStats = record
    Requests, Hits, Parses, Evictions, ReadBytes, RetainedVectorBytes: QWord;
    Definitions: Integer;
  end;
function AcquireCharacterMorph(const Path: string;
  out Definition: TCharacterMorphDefinition): Boolean;
function CharacterMorphStatistics: TCharacterMorphStats;
procedure ClearCharacterMorphLibrary;

implementation
uses Classes, SysUtils, Math, fpjson, GltfCore, RiderCorrectiveData,
  CharacterResourceIdentity;
type
  TEntry = record
    Key: string;
    Definition: TCharacterMorphDefinition;
    Bytes, Used: QWord;
  end;
var
  Guard: TRTLCriticalSection;
  Entries: array of TEntry;
  Sequence: QWord;
  Stats: TCharacterMorphStats;
const
  MaximumDefinitions = 8;
  MaximumVectorBytes = 128*1024*1024;

function ReadDefinition(const Path: string; out D: TCharacterMorphDefinition;
  out Bytes: QWord): Boolean;
var Data: TMemoryStream; Info, Item: TJSONObject;
  Shapes, Targets, PointData, DeltaData: TJSONArray;
  I, K, First, Count: Integer;
begin
  Result := False; Bytes := 0;
  D := Default(TCharacterMorphDefinition);
  Data := OpenRiderEmbeddedData(Path, 'riderBodyShape', Info);
  if Data = nil then Exit;
  try
    if not (Info.Get('version',0) in [1,2]) then
      raise EReadError.Create('Unsupported rider body shape version');
    Shapes := ArrOf(Info,'shapes'); Targets := ArrOf(Info,'targets');
    D.VertexCount := Info.Get('vertices',0);
    D.ShinFit := Info.Get('shinFit',0)=1;
    D.FittedNeckline := Info.Get('cervicalProfileRevision',0)>=1;
    if (Shapes=nil) or (Targets=nil) or
      not (Targets.Count in [5,RiderBodyTargetCount]) or (D.VertexCount<=0) then
      raise EReadError.Create('Invalid rider body shape header');
    D.TargetCount := Targets.Count;
    for K := 0 to D.TargetCount-1 do
      if Targets.Strings[K]<>RiderBodyTargetNames[K] then
        raise EReadError.Create('Unknown rider body target');
    if Data.Size<>Int64(D.VertexCount)*D.TargetCount*2*SizeOf(TVector3) then
      raise EReadError.Create('Invalid rider body shape length');
    D.InseamVertex := Info.Get('inseamVertex',-1);
    if (D.InseamVertex<0) or (D.InseamVertex>=D.VertexCount) then
      raise EReadError.Create('Invalid rider inseam reference');
    PointData := ArrOf(Info,'inseamPoint'); DeltaData := ArrOf(Info,'inseamDeltas');
    if (PointData<>nil) or (DeltaData<>nil) then begin
      if (PointData=nil) or (PointData.Count<>3) or (DeltaData=nil) or
        (DeltaData.Count<>D.TargetCount) then
        raise EReadError.Create('Invalid rider anatomical inseam point');
      D.InseamPoint := Vector3(PointData.Floats[0],PointData.Floats[1],PointData.Floats[2]);
      for K := 0 to D.TargetCount-1 do begin
        PointData := DeltaData.Arrays[K];
        if PointData.Count<>3 then
          raise EReadError.Create('Invalid rider anatomical inseam delta');
        D.InseamDelta[K] := Vector3(PointData.Floats[0],PointData.Floats[1],PointData.Floats[2]);
      end;
      D.HasInseamPoint := True;
    end;
    { Seated support is authored from the posed cloth surface. The old
      upright marker is retained as a fallback for models without this
      optional metadata. Fields are immutable and shared like body morphs. }
    PointData := ArrOf(Info,'seatPoint'); DeltaData := ArrOf(Info,'seatDeltas');
    if (PointData<>nil) or (DeltaData<>nil) then begin
      if (PointData=nil) or (PointData.Count<>3) or (DeltaData=nil) or
        (DeltaData.Count<>D.TargetCount) then
        raise EReadError.Create('Invalid rider seated support point');
      for I := 0 to 2 do begin
        D.SeatPoint.Data[I] := PointData.Floats[I];
        if IsNan(D.SeatPoint.Data[I]) or IsInfinite(D.SeatPoint.Data[I]) then
          raise EReadError.Create('Non-finite rider seated support point');
      end;
      for K := 0 to D.TargetCount-1 do begin
        PointData := DeltaData.Arrays[K];
        if PointData.Count<>3 then raise EReadError.Create('Invalid rider seated support delta');
        for I := 0 to 2 do begin
          D.SeatDelta[K].Data[I] := PointData.Floats[I];
          if IsNan(D.SeatDelta[K].Data[I]) or IsInfinite(D.SeatDelta[K].Data[I]) then
            raise EReadError.Create('Non-finite rider seated support delta');
        end;
      end;
      D.HasSeatPoint := True;
    end;
    SetLength(D.Shapes,Shapes.Count); First := 0;
    for I := 0 to Shapes.Count-1 do begin
      Item := Shapes.Objects[I]; Count := Item.Get('vertices',0);
      if (Count<=0) or (Count>D.VertexCount-First) or
        (Item.Get('first',-1)<>First) then
        raise EReadError.Create('Invalid rider body vertex range');
      D.Shapes[I].Name := Item.Get('name','');
      if D.Shapes[I].Name='' then raise EReadError.Create('Missing rider body mesh name');
      D.Shapes[I].First := First; D.Shapes[I].Count := Count; Inc(First,Count);
      for K := 0 to D.TargetCount-1 do begin
        SetLength(D.Shapes[I].DeltaP[K],Count); SetLength(D.Shapes[I].DeltaN[K],Count);
        Data.ReadBuffer(D.Shapes[I].DeltaP[K][0],Count*SizeOf(TVector3));
        Data.ReadBuffer(D.Shapes[I].DeltaN[K][0],Count*SizeOf(TVector3));
      end;
    end;
    if (First<>D.VertexCount) or (Data.Position<>Data.Size) then
      raise EReadError.Create('Incomplete rider body shape');
    Bytes := Data.Size;
    Result := True;
  finally Info.Free; Data.Free end;
end;

procedure Evict(const Index: Integer);
begin
  Dec(Stats.RetainedVectorBytes,Entries[Index].Bytes);
  Entries[Index] := Entries[High(Entries)];
  SetLength(Entries,Length(Entries)-1);
  Inc(Stats.Evictions);
end;

function AcquireCharacterMorph(const Path: string;
  out Definition: TCharacterMorphDefinition): Boolean;
var Key: string; I, Oldest: Integer; Bytes: QWord;
begin
  Definition := Default(TCharacterMorphDefinition);
  Key := CharacterResourceStamp(Path);
  EnterCriticalSection(Guard);
  try
    Inc(Stats.Requests); Inc(Sequence);
    for I := 0 to High(Entries) do if Entries[I].Key=Key then begin
      Entries[I].Used := Sequence; Definition := Entries[I].Definition;
      Inc(Stats.Hits); Exit(True);
    end;
    Result := ReadDefinition(Path,Definition,Bytes);
    if not Result then Exit;
    Inc(Stats.Parses); Inc(Stats.ReadBytes,Bytes);
    { Oversized assets can be used without displacing the whole library. }
    if Bytes>MaximumVectorBytes then Exit;
    while (Length(Entries)>=MaximumDefinitions) or
      (Stats.RetainedVectorBytes+Bytes>MaximumVectorBytes) do begin
      Oldest := 0;
      for I := 1 to High(Entries) do
        if Entries[I].Used<Entries[Oldest].Used then Oldest := I;
      Evict(Oldest);
    end;
    I := Length(Entries); SetLength(Entries,I+1);
    Entries[I].Key := Key; Entries[I].Definition := Definition;
    Entries[I].Bytes := Bytes; Entries[I].Used := Sequence;
    Inc(Stats.RetainedVectorBytes,Bytes);
  finally LeaveCriticalSection(Guard) end;
end;

function CharacterMorphStatistics: TCharacterMorphStats;
begin
  EnterCriticalSection(Guard);
  try Result := Stats; Result.Definitions := Length(Entries)
  finally LeaveCriticalSection(Guard) end;
end;

procedure ClearCharacterMorphLibrary;
begin
  EnterCriticalSection(Guard);
  try SetLength(Entries,0); Stats.RetainedVectorBytes := 0
  finally LeaveCriticalSection(Guard) end;
end;

initialization InitCriticalSection(Guard);
finalization
  ClearCharacterMorphLibrary;
  DoneCriticalSection(Guard);
end.
