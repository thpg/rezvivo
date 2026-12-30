unit Osm3dLodTree;

{$Q-}{$R-}
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  Math, Osm3dTileSlotGrid;

type
  TLodCellId = record
    CX, CY: Integer;   { base-tile coords }
  end;

  { One base-tile cell. Abstract: the host subclasses it to build the real
    tile scene. The tree only drives visibility through SetVisible. }
  TLodCell = class
  protected
    FId:      TLodCellId;
    FVisible: Boolean;
    procedure DoSetVisible(AOn: Boolean); virtual; abstract;
  public
    constructor Create(const AId: TLodCellId); virtual;
    procedure SetVisible(AOn: Boolean);
    property Id:      TLodCellId read FId;
    property Visible: Boolean    read FVisible;
  end;

  TLodCellFactory = function(const AId: TLodCellId): TLodCell of object;

  { Owns the base ring. Optional mobile radii are in fractional tiles. }
  TLodTree = class
  private
    FRing:    TLodRing;
    FFactory: TLodCellFactory;
    procedure RingEnter(Sender: TObject; Slot: PTileSlot);
    procedure RingLeave(Sender: TObject; Slot: PTileSlot);
  public
    constructor Create(AFactory: TLodCellFactory; ARadius: Integer);
    destructor Destroy; override;
    { With no radii the entire ring stays visible. With radii, activate
      before the upload range and retire beyond a separate outer band. }
    procedure Update(ACamX, ACamY: Double; EnterTiles: Double = 0;
      LeaveTiles: Double = 0);
  end;

implementation

constructor TLodCell.Create(const AId: TLodCellId);
begin
  inherited Create;
  FId      := AId;
  FVisible := False;
end;

procedure TLodCell.SetVisible(AOn: Boolean);
begin
  if AOn = FVisible then Exit;
  FVisible := AOn;
  DoSetVisible(AOn);
end;

constructor TLodTree.Create(AFactory: TLodCellFactory; ARadius: Integer);
begin
  inherited Create;
  FFactory := AFactory;
  if ARadius < 1 then ARadius := 1;
  FRing := TLodRing.Create(ARadius, 1);
  FRing.OnSlotEnter := @RingEnter;
  FRing.OnSlotLeave := @RingLeave;
end;

destructor TLodTree.Destroy;
begin
  if FRing <> nil then
  begin
    FRing.Clear;            { fires OnSlotLeave -> frees the cells }
    FRing.Free;
  end;
  inherited Destroy;
end;

procedure TLodTree.RingEnter(Sender: TObject; Slot: PTileSlot);
var
  Id: TLodCellId;
begin
  Id.CX := Slot^.TX;
  Id.CY := Slot^.TY;
  if Assigned(FFactory) then
    Slot^.Data := FFactory(Id);
end;

procedure TLodTree.RingLeave(Sender: TObject; Slot: PTileSlot);
begin
  if Slot^.Data <> nil then
  begin
    Slot^.Data.Free;        { TLodCell destructor releases its scene }
    Slot^.Data := nil;
  end;
end;

procedure TLodTree.Update(ACamX, ACamY, EnterTiles, LeaveTiles: Double);
var
  GX, GY: Integer;
  P: PTileSlot;
  Cell: TLodCell;
  DX, DY, Inner2, Outer2: Double;
begin
  FRing.Recenter(Floor(ACamX), Floor(ACamY));
  Inner2 := Sqr(EnterTiles);
  Outer2 := Sqr(Max(LeaveTiles, EnterTiles));
  for GY := 0 to FRing.Size - 1 do
    for GX := 0 to FRing.Size - 1 do
    begin
      P := FRing.Slot(GX, GY);
      if (P = nil) or (P^.Data = nil) then Continue;
      Cell := TLodCell(P^.Data);
      if EnterTiles <= 0 then begin
        Cell.SetVisible(True);
        Continue;
      end;
      { Match the streamer's distance to the tile centre. Always cover
        the camera tile plus its eight neighbours, even at low latitude.
        A small margin on the square, too, prevents chatter at seams. }
      DX := Abs(P^.TX + 0.5 - ACamX);
      DY := Abs(P^.TY + 0.5 - ACamY);
      if Cell.Visible then
        Cell.SetVisible((Max(DX,DY) <= 1.65) or (Sqr(DX)+Sqr(DY) <= Outer2))
      else
        Cell.SetVisible((Max(DX,DY) <= 1.5) or (Sqr(DX)+Sqr(DY) <= Inner2));
    end;
end;

end.
