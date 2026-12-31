unit Osm3dAttributeRuns;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}
{$pointermath on}

{ Unmodified render-only vertex attributes. Collapse repeated vectors on
  the worker and expand in place in the renderer's interleaved layout.
  This changes no GL input, sampling precision, tile or cache format. }

interface

uses SysUtils, Classes, X3DNodes, CastleInternalArraysGenerator, Osm3dStaticGeometry;

{$if defined(WINDOWS) and declared(TCastleFloatAttributeStream)}
  {$define HAS_ATTRIBUTE_STREAM}
{$endif}

type
  TAttributeRuns = record
  private
    FWords: array of LongInt;
    FCount, FWidth: Integer;
  public
    class operator Initialize(var Item: TAttributeRuns);
    function Pack(var Src: TStaticFloatArray; Width: Integer): Boolean;
    function Bytes: SizeInt;
    procedure WriteTo(Dest: Pointer; Stride: SizeInt);
    property Count: Integer read FCount;
  end;

  TStaticFloatAttribute = class({$ifdef HAS_ATTRIBUTE_STREAM}TCastleFloatAttributeStream{$else}TFloatVertexAttributeNode{$endif})
  private
    FRuns: TAttributeRuns;
  protected
    function DeepCopyCore(CopyState: TX3DNodeDeepCopyState): TX3DNode; override;
  public
    procedure Attach(const Runs: TAttributeRuns; var Data: TStaticFloatArray; Consume: Boolean);
    {$ifdef HAS_ATTRIBUTE_STREAM}
    function StreamCount: SizeInt; override;
    {$if declared(TCastleFloatStreamSnapshot)}
    function StaticSnapshot:TCastleFloatStreamSnapshot; override;
    {$endif}
    procedure WriteStream(const Dest: Pointer; const Stride: SizeInt); override;
    {$endif}
  end;

function UseAttributeRuns: Boolean; inline;

implementation

type
  TVectorBits = packed record
    Lo,Hi: QWord;
  end;
  PVectorBits = ^TVectorBits;

function UseAttributeRuns: Boolean;
begin
  Result := {$ifdef HAS_ATTRIBUTE_STREAM}True{$else}False{$endif};
end;

class operator TAttributeRuns.Initialize(var Item: TAttributeRuns);
begin
  Item.FCount:=0;
  Item.FWidth:=0;
end;

function TAttributeRuns.Bytes: SizeInt;
begin
  Result := Length(FWords) * SizeOf(LongInt);
end;

function SameItem(A, B: PLongInt; Width: Integer): Boolean; inline;
begin
  { Compare the original bits, including signed zeros. }
  if Width = 1 then Exit(A^ = B^);
  Result := (PVectorBits(A)^.Lo = PVectorBits(B)^.Lo) and
            (PVectorBits(A)^.Hi = PVectorBits(B)^.Hi);
end;

function TAttributeRuns.Pack(var Src: TStaticFloatArray; Width: Integer): Boolean;
var N: Integer; Data: PLongInt; Needed: SizeInt;
  { Positive header = literal vector count. Negative = repeat one vector.
    Record boundaries are aligned to 32 bits. Count first so the worker
    never briefly holds a second full stream of incompressible data. }
  function Encode(Output: PLongInt): SizeInt;
  var I, Start, Last, Literal: Integer;
  begin
    Result := 0;
    I := 0; Literal := 0;
    while I < N do begin
      Start := I;
      Inc(I);
      if (I >= N) or not SameItem(@Data[Start*Width],@Data[I*Width],Width) then Continue;
      repeat Inc(I) until (I >= N) or not SameItem(@Data[Start*Width],@Data[I*Width],Width);
      if (Width = 1) and (I-Start < 4) then Continue;
      Last := Start-Literal;
      if Last > 0 then begin
        if Output <> nil then begin
          Output[Result] := Last;
          Move(Data[Literal*Width],Output[Result+1],SizeInt(Last)*Width*4);
        end;
        Inc(Result,1+Last*Width);
      end;
      if Output <> nil then begin
        Output[Result] := Start-I;
        Move(Data[Start*Width],Output[Result+1],Width*4);
      end;
      Inc(Result,1+Width);
      Literal := I;
    end;
    Last := N-Literal;
    if Last>0 then begin
      if Output<>nil then begin
        Output[Result] := Last;
        Move(Data[Literal*Width],Output[Result+1],SizeInt(Last)*Width*4);
      end;
      Inc(Result,1+Last*Width);
    end;
  end;
begin
  if FCount <> 0 then raise EInvalidOperation.Create('Attribute already packed');
  Result:=False;
  if not (Width in [1,4]) or (Length(Src)<16384) or
     (Length(Src)>High(Integer) div 2) or (Length(Src) mod Width <> 0) then Exit;
  N:=Length(Src) div Width;
  Data:=PLongInt(Pointer(Src));
  Needed:=Encode(nil);
  if Needed > Length(Src)-Length(Src) div 5 then Exit;
  SetLength(FWords,Needed);
  if Encode(@FWords[0]) <> Needed then raise EInvalidOperation.Create('Changed attribute stream');
  FWidth:=Width;
  FCount:=N;
  Src:=nil;
  Result:=True;
end;

procedure TAttributeRuns.WriteTo(Dest: Pointer; Stride: SizeInt);
var At,N,J: Integer; P: PByte; Values: PLongInt;
begin
  if (FCount<=0) or (Dest=nil) or (Stride<FWidth*4) then
    raise EArgumentException.Create('Invalid packed attribute destination');
  At:=0;P:=PByte(Dest);
  while At<Length(FWords) do begin
    N:=FWords[At];Inc(At);
    Values:=@FWords[At];
    if N<0 then begin
      if FWidth=1 then
        for J:=1 to -N do begin PLongInt(P)^:=Values^;Inc(P,Stride) end
      else
        for J:=1 to -N do begin PVectorBits(P)^:=PVectorBits(Values)^;Inc(P,Stride) end;
      Inc(At,FWidth);
    end else begin
      if FWidth=1 then
        for J:=1 to N do begin PLongInt(P)^:=Values^;Inc(Values);Inc(P,Stride) end
      else
        for J:=1 to N do begin PVectorBits(P)^:=PVectorBits(Values)^;Inc(Values,4);Inc(P,Stride) end;
      Inc(At,N*FWidth);
    end;
  end;
  Assert((P-PByte(Dest))=SizeInt(FCount)*Stride);
end;

function TStaticFloatAttribute.DeepCopyCore(CopyState: TX3DNodeDeepCopyState): TX3DNode;
begin
  Result:=inherited;
  TStaticFloatAttribute(Result).FRuns:=FRuns;
end;

procedure TStaticFloatAttribute.Attach(const Runs: TAttributeRuns;
  var Data: TStaticFloatArray; Consume: Boolean);
begin
  if Runs.Count>0 then begin
    if not UseAttributeRuns or (NumComponents<>Runs.FWidth) or (Length(Data)<>0) then
      raise EInvalidOperation.Create('Mismatched attribute attachment');
    FRuns:=Runs;
  end else if Consume then ConsumeStaticField(FdValue,Data)
  else AssignStaticField(FdValue,Data);
end;

{$ifdef HAS_ATTRIBUTE_STREAM}
{$if declared(TCastleFloatStreamSnapshot)}
type
  TRetainedRuns=class(TCastleFloatStreamSnapshot)
    Runs:TAttributeRuns;
    procedure WriteStream(const Dest:Pointer;const Stride:SizeInt);override;
  end;

procedure TRetainedRuns.WriteStream(const Dest:Pointer;const Stride:SizeInt);
begin
  Runs.WriteTo(Dest,Stride);
end;

function TStaticFloatAttribute.StaticSnapshot:TCastleFloatStreamSnapshot;
begin
  Result:=TRetainedRuns.Create;
  TRetainedRuns(Result).Runs:=FRuns;
end;
{$endif}

function TStaticFloatAttribute.StreamCount: SizeInt;
begin
  Result:=FRuns.Count;
end;

procedure TStaticFloatAttribute.WriteStream(const Dest: Pointer; const Stride: SizeInt);
begin
  FRuns.WriteTo(Dest,Stride);
end;
{$endif}

end.
