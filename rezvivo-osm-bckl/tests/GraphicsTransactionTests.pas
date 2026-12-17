program GraphicsTransactionTests;

{$mode objfpc}{$H+}

uses SysUtils, AppSettings, GameGraphicsOptions, Osm3dRenderProfile;

type
  TObserver = class
    Calls: Integer;
    Options: TGraphicsOptions;
    Values: TGraphicsValues;
    Revision: Cardinal;
    procedure Changed(Sender: TObject; Changes: TGraphicsOptions);
  end;

procedure TObserver.Changed(Sender: TObject; Changes: TGraphicsOptions);
begin
  Inc(Calls);
  Options := Changes;
  Values := TAppSettings(Sender).GraphicsSnapshot(Revision);
end;

procedure Check(Condition: Boolean; const Msg: string);
begin
  if not Condition then raise Exception.Create(Msg);
end;

procedure Exercise(const FileName: string);
var
  S: TAppSettings;
  Observer: TObserver;
  Start, Trial, Saved: TGraphicsValues;
  Revision: Cardinal;
begin
  S := TAppSettings.Create(FileName);
  Observer := TObserver.Create;
  try
    S.ApplyGraphicsPreset(gpEconomy);
    Start := S.GraphicsSnapshot(Revision);
    S.OnGraphicsChanged := @Observer.Changed;
    S.BeginGraphicsPreview;
    Trial := GraphicsPresetValues(gpHigh, Start);
    S.ApplyGraphicsProfile(Trial);
    Check(Observer.Calls = 1, 'One trial should deliver one notification');
    Check(Observer.Revision = Revision + 1, 'Expected one new revision');
    Check(GraphicsChanges(Observer.Values, Trial) = [], 'Partial profile seen in callback');
    Check([goShadowSize, goTrees, goGrass] <= Observer.Options, 'Lost a changed option');
    S.EndGraphicsPreview(False);
    Check(Observer.Calls = 2, 'Cancel should notify once');
    Check(GraphicsChanges(Observer.Values, Start) = [], 'Cancel did not restore initial profile');
    S.BeginGraphicsPreview;
    S.ApplyGraphicsPreset(gpHigh);
    S.EndGraphicsPreview(True);
    Check(Observer.Calls = 3, 'Commit should not notify twice');
    Check(GraphicsChanges(S.GraphicsSnapshot, Trial) = [], 'Preset and trial differ');
    if FullRendererSupported then begin
      S.BeginGraphicsPreview;
      S.SetGraphicsOption(Ord(goShadowFilter), 4);
      S.SetGraphicsOption(Ord(goWorldShadows), 3);
      Saved := S.GraphicsSnapshot;
      Check(Saved[goShadowFilter] = 16, 'Screen filter mismatch');
      Trial := Saved;
      Trial[goWorldShadows] := 0;
      S.ApplyGraphicsProfile(Trial);
      Check(S.GetGraphicsOption(Ord(goShadowFilter)) = 16, 'Backend change exposed a stale filter');
      S.ApplyGraphicsProfile(Saved);
      SetRenderProfile(orpUniversal);
      Trial := S.GraphicsSnapshot;
      Check(Trial[goWorldShadows] = 0, 'Universal profile accepted RTX');
      Trial[goGrass] := 1 - Trial[goGrass];
      S.ApplyGraphicsProfile(Trial);
      SetRenderProfile(orpFull);
      Check(S.GetGraphicsOption(Ord(goWorldShadows)) = 3, 'Masked desktop preference lost');
      S.EndGraphicsPreview(False);
    end;
    Saved := S.GraphicsSnapshot;
  finally
    S.OnGraphicsChanged := nil;
    Observer.Free;
    S.Free;
  end;
  S := TAppSettings.Create(FileName);
  try
    Check(GraphicsChanges(Saved, S.GraphicsSnapshot) = [], 'Reload differs from commit');
  finally
    S.Free;
  end;
end;

var Id: TGUID; Path: string; OldProfile: TOsmRenderProfile;
begin
  if CreateGUID(Id) <> 0 then raise Exception.Create('Temporary settings name unavailable');
  Path := IncludeTrailingPathDelimiter(GetTempDir(False)) + GUIDToString(Id) + '.json';
  OldProfile := RenderProfile;
  try
    SetRenderProfile(orpFull);
    Exercise(Path);
    WriteLn('PASS graphics transactions, callback snapshots, preview, reset and reload');
  finally
    SetRenderProfile(OldProfile);
    if FileExists(Path) then DeleteFile(Path);
  end;
end.
