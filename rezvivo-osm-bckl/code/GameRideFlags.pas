unit GameRideFlags;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils;
const
  {$I GameRideFlagDesigns.inc}
  UciFlag = 0;
type
  { A 5-degree tile contains clipped land polygons with their interior rings.
    Unassigned land, water and the neutral masks have no national design. }
  TRideFlagMap = class
  private const Cols=72; Rows=36;
  private
    FOffsets:array[0..Cols*Rows] of Cardinal;
    FData:TBytes;
  public
    constructor Create(Source:TStream);
    function At(const Latitude,Longitude:Double):Byte;
  end;

implementation
uses Math;

constructor TRideFlagMap.Create(Source:TStream);
var Signature:array[0..3]of AnsiChar;Code:array[0..1]of AnsiChar;I:Integer;
begin
  inherited Create;
  Source.ReadBuffer(Signature,SizeOf(Signature));
  if Signature<>'RVF1' then raise EReadError.Create('Invalid ride flag map');
  for I:=1 to LastFlagDesign do begin
    Source.ReadBuffer(Code,SizeOf(Code));
    if (UpCase(Code[0])<>FlagCode[I][1]) or (UpCase(Code[1])<>FlagCode[I][2]) then
      raise EReadError.Create('Ride flag map and atlas have different designs');
  end;
  Source.ReadBuffer(FOffsets,SizeOf(FOffsets));
  if (FOffsets[0]<>0) or (FOffsets[Cols*Rows]>16*1024*1024) or
     (FOffsets[Cols*Rows]<>Source.Size-Source.Position) then raise EReadError.Create('Invalid flag tile directory');
  for I:=0 to High(FOffsets)-1 do
    if FOffsets[I]>FOffsets[I+1] then raise EReadError.Create('Invalid flag tile offset');
  SetLength(FData,FOffsets[Cols*Rows]);
  if Length(FData)>0 then Source.ReadBuffer(FData[0],Length(FData));
end;

function TRideFlagMap.At(const Latitude,Longitude:Double):Byte;
var Col,Row,Tile,Cursor,Limit,Design,Rings,R,N,I,Start:Integer;
  X,Y:Double;X1,Y1,X2,Y2:Integer;Inside:Boolean;
  function WordAt(P:Integer):Integer;inline;
  begin Result:=FData[P] or (Integer(FData[P+1]) shl 8) end;
begin
  Result:=UciFlag;
  if IsNan(Latitude) or IsNan(Longitude) then Exit;
  if not ((Latitude>=-90) and (Latitude<90) and (Longitude>=-180) and (Longitude<180)) then Exit;
  Col:=Floor((Longitude+180)/5); Row:=Floor((Latitude+90)/5);
  if (Col>=Cols) or (Row>=Rows) then Exit;
  X:=(Longitude+180-Col*5)*10000; Y:=(Latitude+90-Row*5)*10000;
  Tile:=Row*Cols+Col; Cursor:=FOffsets[Tile]; Limit:=FOffsets[Tile+1];
  while Cursor<Limit do begin
    if Limit-Cursor<3 then Exit(UciFlag);
    Design:=FData[Cursor]; Rings:=WordAt(Cursor+1); Inc(Cursor,3);
    if (Design=0) or (Design>LastFlagDesign) or (Rings=0) then Exit(UciFlag);
    Inside:=False;
    for R:=1 to Rings do begin
      if Limit-Cursor<2 then Exit(UciFlag);
      N:=WordAt(Cursor); Inc(Cursor,2);
      if (N<3) or (N>(Limit-Cursor) div 4) then Exit(UciFlag);
      Start:=Cursor+(N-1)*4; X1:=WordAt(Start); Y1:=WordAt(Start+2);
      for I:=1 to N do begin
        X2:=WordAt(Cursor); Y2:=WordAt(Cursor+2); Inc(Cursor,4);
        if ((Y1>Y)<>(Y2>Y)) and (X<X1+(Y-Y1)*(X2-X1)/(Y2-Y1)) then Inside:=not Inside;
        X1:=X2; Y1:=Y2;
      end;
    end;
    if Inside then begin
      if (Result<>UciFlag) and (Result<>Design) then Exit(UciFlag);
      Result:=Design;
    end;
  end;
end;
end.
