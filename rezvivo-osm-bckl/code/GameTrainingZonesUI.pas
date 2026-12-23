unit GameTrainingZonesUI;

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses GameMenuTheme, Classes, SysUtils, CastleUIControls, CastleControls, fpjson;

type
  TTrainingZonesEditor = class(TCastleUserInterface)
  private
    FRowsOwner: TComponent;
    FHead,FEmpty:array[0..1]of TCastleLabel;
    FNumber:array[0..1,0..9]of TCastleLabel;
    FActions:array[0..1,0..1]of TMenuButton;
    FLastFtp:String;
    FNames, FMax: array[0..1, 0..9] of TCastleEdit;
    FRanges: array[0..1, 0..9] of TCastleLabel;
    FCount: array[0..1] of Integer;
    FData: TJSONObject;
    FFtp: TCastleEdit;
    FOriginal: String;
    procedure BuildRows;
    procedure ChangeCount(Sender: TObject);
    procedure Capture;
    procedure Changed(Sender: TObject);
    procedure InputEdited(Sender:TObject);
  public
    OnEdited:TNotifyEvent;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Load(const AJSON: String; AFtp: TCastleEdit);
    function ReadChanges: String;
    procedure Arrange;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
  end;

implementation

uses UiTranslations,Math,jsonparser,GameMenuKit;

const Keys: array[0..1] of String = ('heart_rate', 'power');

constructor TTrainingZonesEditor.Create(AOwner: TComponent);
begin
  inherited;
  Width := 800;
  Height := 360;
end;

destructor TTrainingZonesEditor.Destroy;
begin
  FreeAndNil(FData);
  inherited;
end;

procedure TTrainingZonesEditor.Load(const AJSON: String; AFtp: TCastleEdit);
var G: Integer;
begin
  FreeAndNil(FData);
  if AJSON <> '' then FData := GetJSON(AJSON) as TJSONObject
  else FData := TJSONObject.Create;
  for G := 0 to 1 do
    if not (FData.Find(Keys[G]) is TJSONArray) then
    begin
      FData.Delete(Keys[G]);
      FData.Add(Keys[G], TJSONArray.Create);
    end;
  FFtp := AFtp;
  BuildRows;
  Capture;
  FOriginal := FData.AsJSON;
end;

procedure TTrainingZonesEditor.Arrange;
var G,I:Integer;W,CW,X,Y,YMax,NameW,BW,DY:Single;Side,Wrap:Boolean;
begin
  if FRowsOwner=nil then Exit;
  W:=Max(150,Width);Side:=W>=748;
  CW:=IfThen(Side,(W-26)/2,W);Wrap:=CW<326;
  BW:=Min(144,(CW-6)/2);
  NameW:=Min(200,CW-36-68-IfThen(Wrap,0,108));
  X:=0;Y:=0;YMax:=0;
  for G:=0 to 1 do begin
    if(G=1)and Side then begin X:=CW+26;Y:=0 end;
    FHead[G].MaxWidth:=CW;AtTop(FHead[G],X,Y);Y:=Y+FHead[G].EffectiveHeight+12;
    if FCount[G]=0 then begin
      FEmpty[G].MaxWidth:=CW;AtTop(FEmpty[G],X,Y);
      Y:=Y+FEmpty[G].EffectiveHeight+12;
    end;
    for I:=0 to FCount[G]-1 do begin
      AtTop(FNumber[G,I],X,Y+10);
      FNames[G,I].Width:=NameW;AtTop(FNames[G,I],X+32,Y);
      FMax[G,I].Width:=62;AtTop(FMax[G,I],X+40+NameW,Y);
      DY:=Max(FNames[G,I].EffectiveHeight,FMax[G,I].EffectiveHeight);
      if Wrap then begin
        AtTop(FRanges[G,I],X+32,Y+DY+4);
        Y:=Y+DY+28;
      end else begin
        AtTop(FRanges[G,I],X+108+NameW,Y+10);
        Y:=Y+DY+8;
      end;
    end;
    for I:=0 to 1 do begin
      FActions[G,I].FontSize:=IfThen(BW<112,13,15);
      Place(FActions[G,I],X+I*(BW+6),Y,BW,44);
    end;
    Y:=Y+64;YMax:=Max(Y,YMax);
  end;
  Height:=YMax;
end;

procedure TTrainingZonesEditor.BuildRows;
var
  G,I:Integer;
  A:TJSONArray;
  O:TJSONObject;
  B:TMenuButton;
  function TextLabel(const S:String;Size:Single;Strong:Boolean=False):TCastleLabel;
  begin
    Result:=TMenuLabel.Create(FRowsOwner);Result.FontSize:=Size;Result.Caption:=S;
    if Strong then Result.CustomFont:=MenuFont(True)else Result.Color:=MenuMuted;
    InsertFront(Result);
  end;
  function Edit(const Id,Value:String):TCastleEdit;
  begin
    Result:=TMenuEdit.Create(FRowsOwner);Result.Name:=Id;Result.FontSize:=15;
    Result.PaddingHorizontal:=6;Result.Text:=Value;
    Result.OnChange:=@InputEdited;InsertFront(Result);
  end;
begin
  ClearControls;
  FreeAndNil(FRowsOwner);
  FRowsOwner:=TComponent.Create(Self);
  FillChar(FNames,SizeOf(FNames),0);FillChar(FMax,SizeOf(FMax),0);
  FillChar(FRanges,SizeOf(FRanges),0);
  for G:=0 to 1 do begin
    A:=FData.Arrays[Keys[G]];FCount[G]:=Min(A.Count,10);
    if G=0 then FHead[G]:=TextLabel(UiText('Heart rate zones · up to, bpm'),15,True)
    else FHead[G]:=TextLabel(UiText('Power zones · up to, % FTP'),15,True);
    for I:=0 to FCount[G]-1 do begin
      O:=A.Objects[I];
      FNumber[G,I]:=TextLabel('Z'+IntToStr(I+1),14);
      FNames[G,I]:=Edit('ZoneName'+IntToStr(G)+'_'+IntToStr(I+1),O.Get('name','Z'+IntToStr(I+1)));
      if(G=1)and(I=FCount[G]-1)then begin
        FMax[G,I]:=Edit('ZoneMax'+IntToStr(G)+'_'+IntToStr(I+1),'∞');
        FMax[G,I].Enabled:=False;
      end else FMax[G,I]:=Edit('ZoneMax'+IntToStr(G)+'_'+IntToStr(I+1),IntToStr(O.Get('max',0)));
      FRanges[G,I]:=TextLabel('',13);
    end;
    if FCount[G]=0 then FEmpty[G]:=TextLabel(UiText('No zones configured yet'),14);
    for I:=0 to 1 do begin
      B:=TMenuButton.Create(FRowsOwner);FActions[G,I]:=B;
      B.Name:='ZoneCount'+IntToStr(G)+'_'+IntToStr(I);
      B.Tag:=G*2+I;B.AutoSize:=False;B.AutoIcon:=False;
      if I=0 then BindUiText(B,'+ Zone')else BindUiText(B,'− Last');
      B.Enabled:=((I=0)and(FCount[G]<10))or((I=1)and(FCount[G]>0));
      B.OnClick:=@ChangeCount;
      InsertFront(B);
    end;
  end;
  Changed(nil);Arrange;
end;

procedure TTrainingZonesEditor.Capture;
var G,I,V: Integer; A: TJSONArray;
begin
  for G:=0 to 1 do
  begin
    A := FData.Arrays[Keys[G]];
    A.Clear;
    for I:=0 to FCount[G]-1 do
    begin
      if (G=1) and (I=FCount[G]-1) then V:=0
      else V:=StrToIntDef(Trim(FMax[G,I].Text),-1);
      A.Add(TJSONObject.Create(['name',Trim(FNames[G,I].Text),'max',V]));
    end;
  end;
end;

procedure TTrainingZonesEditor.ChangeCount(Sender: TObject);
var G,Op,N,V: Integer; A: TJSONArray;
begin
  Capture;
  G := (Sender as TCastleButton).Tag div 2;
  Op := (Sender as TCastleButton).Tag mod 2;
  A := FData.Arrays[Keys[G]];
  N := A.Count;
  if Op=1 then
  begin
    if N<=2 then A.Clear else A.Delete(N-1);
    if (G=1) and (A.Count>0) then A.Objects[A.Count-1].Integers['max']:=0;
  end
  else if N<10 then
  begin
    if N=0 then
    begin
      if G=0 then V:=100 else V:=55;
      A.Add(TJSONObject.Create(['name','Z1','max',V]));
      N:=1;
    end;
    if G=1 then
    begin
      if N>1 then A.Objects[N-1].Integers['max']:=A.Objects[N-2].Get('max',55)+10;
      V:=0;
    end
    else V:=A.Objects[N-1].Get('max',100)+10;
    A.Add(TJSONObject.Create(['name','Z'+IntToStr(N+1),'max',V]));
  end;
  BuildRows;if Assigned(OnEdited)then OnEdited(Self);
end;

procedure TTrainingZonesEditor.Changed(Sender: TObject);
var G,I,Prev,V,Ftp: Integer; S: String;
begin
  if FFtp=nil then Exit;
  FLastFtp:=FFtp.Text;Ftp:=StrToIntDef(FLastFtp,0);
  for G:=0 to 1 do
  begin
    Prev:=0;
    for I:=0 to FCount[G]-1 do
    begin
      V:=StrToIntDef(FMax[G,I].Text,0);
      if G=1 then V:=Floor(Ftp*V/100);
      if (G=1) and (I=FCount[G]-1) then S:=IntToStr(Prev+1)+'+'
      else begin
        if I=0 then S:='0' else S:=IntToStr(Prev+1);
        S:=S+'–'+IntToStr(V);
      end;
      if G=1 then begin
        if Ftp<=0 then S:='FTP?'
        else S:=S+UiText(' W');
      end;
      FRanges[G,I].Caption:=S;
      Prev:=V;
    end;
  end;
end;

function TTrainingZonesEditor.ReadChanges: String;
var G,I,Prev,V,Limit: Integer;
begin
  Capture;
  for G:=0 to 1 do
  begin
    Prev:=0;
    if G=0 then Limit:=250 else Limit:=1000;
    for I:=0 to FCount[G]-1 do
    begin
      if Trim(FNames[G,I].Text)='' then raise Exception.Create(UiText('Enter a name for each zone.'));
      if (G=1) and (I=FCount[G]-1) then Continue;
      V:=FData.Arrays[Keys[G]].Objects[I].Get('max',-1);
      if (V<=Prev) or (V>Limit) then
        raise Exception.Create(UiText('Zone limits must increase. Maximum: ')+IntToStr(Limit)+'.');
      Prev:=V;
    end;
  end;
  Result:=FData.AsJSON;
  if Result=FOriginal then Result:='';
end;

procedure TTrainingZonesEditor.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  if(FFtp<>nil)and(FLastFtp<>FFtp.Text)then Changed(nil);
end;

procedure TTrainingZonesEditor.InputEdited(Sender:TObject);
begin Changed(Sender);if Assigned(OnEdited)then OnEdited(Self);end;

end.
