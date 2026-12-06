unit GameGraphicsUI;

{$mode objfpc}{$H+}

interface

uses Classes, CastleUIControls, CastleControls, GameMenuTheme, GameGraphicsOptions,
  GameGraphicsAuto, GameGraphicsBenchmarkScene;

type
  TGraphicsPreview = class(TCastleUserInterface)
  private
    FScene: TGraphicsBenchmarkScene;
    FTitle, FHint: TCastleLabel;
    FRevision: Cardinal;
    FSuspended: Boolean;
    FToggle: TMenuButton;
    FMode: Integer;
    FWindow: TCastleView;
    FIsWindow: Boolean;
    function GetExpanded: Boolean;
    procedure TogglePreview(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure ReleaseScene;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean); override;
    property Expanded:Boolean read GetExpanded;
    property Suspended:Boolean read FSuspended write FSuspended;
  end;

  TGraphicsPanel = class(TCastleUserInterface)
  private
    FTitle, FIntro: TCastleLabel;
    FAutoButton: TMenuButton;
    FPresetFlow: TMenuFlow;
    FPresetButtons: array[TGraphicsPreset] of TMenuButton;
    FPresetHint: TCastleLabel;
    procedure ClickPreset(Sender:TObject);
  private
    FAutoHint, FAutoResult: TCastleLabel;
    FAutoRun: TGraphicsAutoRun;
    FRows: array[TGraphicsOption] of TCastleUserInterface;
    FLabels, FHints: array[TGraphicsOption] of TCastleLabel;
    FChoices: array[TGraphicsOption] of TMenuFlow;
    FButtons: array[TGraphicsOption] of array of TMenuButton;
    FRevision: Cardinal;
    FLastAtlasSize,FMaxSamples: Integer;
    FSmallViewport, FSampleLimitKnown: Boolean;
    FPreview: TGraphicsPreview;
    FUpscaleSmoothing: TCastleCheckbox;
    function SmallViewport: Boolean;
    procedure ClickUpscaleSmoothing(Sender: TObject);
    procedure ClickChoice(Sender: TObject);
    procedure ClickAuto(Sender: TObject);
    procedure LanguageChanged(Sender:TObject);
    procedure Arrange;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure GLContextOpen; override;
    procedure Refresh;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    property Preview:TGraphicsPreview read FPreview write FPreview;
  end;

implementation

uses {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif}, CastleGLUtils, Osm3dRenderProfile, GameNeuralRiders, CastleKeysMouse, Math, SysUtils, AppSettings, UiTranslations, CastleColors, Osm3dVegetationQuality;

type
  TGraphicsPreviewWindow=class(TCastleView)
  private FPreview:TGraphicsPreview;
  public
    constructor Create(AOwner:TComponent);override;
    procedure Stop;override;
    function Press(const Event:TInputPressRelease):Boolean;override;
  end;
constructor TGraphicsPreviewWindow.Create(AOwner:TComponent);
var Background:TMenuPanel;
begin
  inherited;
  Background:=TMenuPanel.Create(Self);Background.FullSize:=True;
  Background.Color:=MenuBackground;InsertFront(Background);
  FPreview:=TGraphicsPreview.Create(Self);FPreview.FullSize:=True;
  FPreview.FIsWindow:=True;FPreview.FMode:=1;
  BindUiText(FPreview.FToggle,'Back');FPreview.FToggle.Anchor(hpLeft,12);
  FPreview.FToggle.Anchor(vpTop,-4);InsertFront(FPreview);
end;
procedure TGraphicsPreviewWindow.Stop;
begin FPreview.ReleaseScene;inherited end;
function TGraphicsPreviewWindow.Press(const Event:TInputPressRelease):Boolean;
begin
  if Event.IsKey(keyEscape) then begin Container.PopView(Self);Exit(True) end;
  Result:=inherited;
end;

constructor TGraphicsPreview.Create(AOwner:TComponent);
begin
  inherited;
  Name:='GraphicsPreview';
  FTitle:=TMenuLabel.Create(Self);BindUiText(FTitle,'Live preview');
  FToggle:=TMenuButton.Create(Self);FToggle.Name:='ToggleGraphicsPreview';
  FToggle.AutoIcon:=False;FToggle.FontSize:=16;FToggle.MinHeight:=44;
  FToggle.OnClick:=@TogglePreview;FToggle.Anchor(hpLeft);FToggle.Anchor(vpTop);
  BindUiText(FToggle,'Live preview');InsertFront(FToggle);
  FTitle.Exists:=False;
  FTitle.FontSize:=22;FTitle.Anchor(hpLeft);FTitle.Anchor(vpTop);InsertFront(FTitle);
  FHint:=TMenuLabel.Create(Self);
  BindUiText(FHint,'Preview FPS depends on its size. Auto tests the same scene at full window size.');
  FHint.FontSize:=14;FHint.Color:=MenuMuted;
  FHint.Anchor(hpLeft);FHint.Anchor(vpBottom);InsertFront(FHint);
end;

function TGraphicsPreview.GetExpanded:Boolean;
begin
  Result:=FMode=1;
  {$ifndef ANDROID}
  if (FMode=0) and (Container<>nil) then
    Result:=(Container.UnscaledWidth>=1180) and (Container.UnscaledHeight>=690);
  {$endif}
end;
procedure TGraphicsPreview.TogglePreview(Sender:TObject);
begin
  if FIsWindow then begin Container.PopView(FWindow);Exit end;
  if (Container<>nil) and (Container.UnscaledHeight<600) then begin
    if FWindow=nil then begin
      FWindow:=TGraphicsPreviewWindow.Create(Self);
      TGraphicsPreviewWindow(FWindow).FPreview.FWindow:=FWindow;
    end;
    Container.PushView(FWindow);Exit;
  end;
  if GetExpanded then FMode:=2 else FMode:=1;
  if not GetExpanded then ReleaseScene;
end;

procedure TGraphicsPreview.ReleaseScene;
begin
  FreeAndNil(FScene);
end;

procedure TGraphicsPreview.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var Values:TGraphicsValues;O:TGraphicsOption;
begin
  inherited;
  if FSuspended then Exit;
  FHint.Exists:=GetExpanded;
  SelectMenuButton(FToggle,GetExpanded);
  if not GetExpanded then begin ReleaseScene;Exit end;
  FHint.MaxWidth:=Max(180,EffectiveWidth);
  if FScene=nil then begin
    FScene:=TGraphicsBenchmarkScene.Create(Self);
    FScene.Name:='GraphicsPreviewScene';
    InsertBack(FScene);FRevision:=Settings.GraphicsRevision-1;
  end;
  FScene.Border.Top:=52;FScene.Border.Bottom:=FHint.EffectiveHeight+10;
  if FRevision<>Settings.GraphicsRevision then begin
    for O:=Low(O) to High(O) do Values[O]:=Settings.GetGraphicsOption(Ord(O));
    FScene.ApplyProfile(Values);FRevision:=Settings.GraphicsRevision;
  end;
end;

constructor TGraphicsPanel.Create(AOwner: TComponent);
var O: TGraphicsOption; I: Integer; B: TMenuButton; P:TGraphicsPreset;
begin
  inherited;
  Name := 'GraphicsSettings';
  Width := 800;
  FTitle := TMenuLabel.Create(Self);
  BindUiText(FTitle, 'Graphics');
  FTitle.FontSize := 26;
  FTitle.Anchor(hpLeft); FTitle.Anchor(vpTop);
  InsertFront(FTitle);
  FIntro := TMenuLabel.Create(Self);
  BindUiText(FIntro, 'Saved automatically on this computer. Changes apply immediately unless noted.');
  FIntro.FontSize := 15; FIntro.Color := MenuMuted;
  FIntro.Anchor(hpLeft); FIntro.Anchor(vpTop, -36);
  InsertFront(FIntro);
  FPresetFlow:=TMenuFlow.Create(Self);FPresetFlow.WidthFraction:=0;
  FPresetFlow.Spacing:=8;InsertFront(FPresetFlow);
  for P:=Low(P) to High(P) do begin
    B:=TMenuButton.Create(Self);B.Name:='GraphicsPreset_'+IntToStr(Ord(P));
    B.Tag:=Ord(P);B.AutoIcon:=False;B.FontSize:=17;B.MinHeight:=44;
    BindUiText(B,GraphicsPresetTitles[P]);B.OnClick:=@ClickPreset;
    FPresetButtons[P]:=B;FPresetFlow.InsertFront(B);
  end;
  FPresetHint:=TMenuLabel.Create(Self);FPresetHint.FontSize:=14;FPresetHint.Color:=MenuMuted;
  InsertFront(FPresetHint);
  FAutoButton := TMenuButton.Create(Self);
  FAutoButton.Name := 'GraphicsAuto'; FAutoButton.AutoIcon := False;
  BindUiText(FAutoButton, 'Auto'); FAutoButton.FontSize := 18;
  FAutoButton.OnClick := @ClickAuto; InsertFront(FAutoButton);
  FAutoHint := TMenuLabel.Create(Self); FAutoHint.FontSize := 15;
  FAutoHint.Color := MenuMuted;
  BindUiText(FAutoHint, 'Test rendering and available GPU memory to choose settings.');
  InsertFront(FAutoHint);
  FAutoResult := TMenuLabel.Create(Self); FAutoResult.FontSize := 15;
  FAutoResult.Name := 'GraphicsAutoResult'; FAutoResult.Color := MenuMuted;
  FAutoResult.Caption := '';
  InsertFront(FAutoResult);
  for O := Low(TGraphicsOption) to High(TGraphicsOption) do
  begin
    if O in [goWorldCache,goUpscaleSmoothing] then Continue; { Diagnostic-only cache, inline AA checkbox. }
    FRows[O] := TCastleUserInterface.Create(Self);
    InsertFront(FRows[O]);
    FLabels[O] := TMenuLabel.Create(Self);
    BindUiText(FLabels[O], GraphicsTitles[O]);
    FLabels[O].FontSize := 18;
    FLabels[O].Anchor(hpLeft); FLabels[O].Anchor(vpTop, -8);
    FRows[O].InsertFront(FLabels[O]);
    FChoices[O] := TMenuFlow.Create(Self);
    FChoices[O].WidthFraction := 0;
    FChoices[O].Spacing := 7;
    FRows[O].InsertFront(FChoices[O]);
    SetLength(FButtons[O], GraphicsChoiceCount(O));
    for I := 0 to High(FButtons[O]) do
    begin
      B := TMenuButton.Create(Self);
      B.Name := 'Graphics_' + GraphicsKeys[O] + '_' + IntToStr(I);
      B.AutoIcon := False;
      B.FontSize := 16;
      B.PaddingHorizontal := 12; B.PaddingVertical := 8;
      B.MinWidth := 45;
      BindUiText(B, GraphicsChoiceCaption(O, I));
      B.Tag := Ord(O)*16 + I;
      B.OnClick := @ClickChoice;
      FButtons[O][I] := B;
      FChoices[O].InsertFront(B);
    end;
    FHints[O] := TMenuLabel.Create(Self);
    FHints[O].FontSize := 14; FHints[O].Color := MenuMuted;
    if O<>goTrees then BindUiText(FHints[O], GraphicsHints[O]);
    FRows[O].InsertFront(FHints[O]);
  end;
  FUpscaleSmoothing := TCastleCheckbox.Create(Self);
  FUpscaleSmoothing.Name := 'GraphicsUpscaleSmoothing';
  BindUiText(FUpscaleSmoothing, 'Smooth upscaling');
  FUpscaleSmoothing.FontSize := 16;
  FUpscaleSmoothing.TextColor := MenuText;
  FUpscaleSmoothing.CheckboxColor := MenuText;
  FUpscaleSmoothing.OnChange := @ClickUpscaleSmoothing;
  FChoices[goAntialiasing].InsertFront(FUpscaleSmoothing);
  ObserveUiLanguage(Self,@LanguageChanged);
  Refresh;
end;

destructor TGraphicsPanel.Destroy;
begin
  FreeAndNil(FAutoRun);
  inherited;
end;

procedure TGraphicsPanel.ClickPreset(Sender:TObject);
begin
  if (FAutoRun<>nil) and not FAutoRun.Completed then Exit;
  Settings.ApplyGraphicsPreset(TGraphicsPreset(TComponent(Sender).Tag));
  Refresh;
end;

procedure TGraphicsPanel.ClickAuto(Sender: TObject);
begin
  if (FAutoRun <> nil) and not FAutoRun.Completed then Exit;
  { Release its GPU resources before Auto queries memory. Hidden preview
    textures must not bias memory selection or consume a second render. }
  if FPreview<>nil then begin FPreview.Suspended:=True;FPreview.ReleaseScene end;
  FreeAndNil(FAutoRun);
  FAutoResult.Caption := '';
  FAutoRun := TGraphicsAutoRun.Create(Self);
  try FAutoRun.BeginRun(Container);
  except
    FreeAndNil(FAutoRun);
    if FPreview<>nil then FPreview.Suspended:=False;
    FAutoResult.Caption := UiText('Automatic setup failed. Previous settings restored.');
  end;
end;

procedure TGraphicsPanel.LanguageChanged(Sender:TObject);
begin Refresh end;

procedure TGraphicsPanel.GLContextOpen;
begin
  inherited;
  FMaxSamples:=0;
  if GLFeatures.FBOMultiSampling then glGetIntegerv(GL_MAX_SAMPLES,@FMaxSamples);
  FSampleLimitKnown:=True;
  if FUpscaleSmoothing <> nil then Refresh;
end;

function TGraphicsPanel.SmallViewport: Boolean;
begin
  Result := (Container <> nil) and (Container.PixelsWidth > 0) and
    (Container.PixelsHeight > 0) and
    (Int64(Container.PixelsWidth) * Container.PixelsHeight <= 1600 * 900);
end;

procedure TGraphicsPanel.Refresh;
var O: TGraphicsOption; I,V,Choice,Choices: Integer; Applies,ScreenShadows,Shadows,OffersScale: Boolean; Detail:TVegetationDetail;Values:TGraphicsValues;P:TGraphicsPreset;Selected:Integer;PresetValues:TGraphicsValues;
begin
  FSmallViewport := SmallViewport;
  OffersScale := False;
  Shadows := Settings.GetGraphicsOption(Ord(goShadowSize)) <> 0;
  ScreenShadows:=Settings.GetGraphicsOption(Ord(goWorldShadows))=3;
  if Shadows then FLastAtlasSize:=Settings.GetGraphicsOption(Ord(goShadowSize))
  else if FLastAtlasSize=0 then FLastAtlasSize:=2048;
  if ScreenShadows then begin
    BindUiText(FLabels[goShadowSize],'Shadows');
    BindUiText(FHints[goShadowSize],'Screen shadows use the current render resolution.');
  end else begin
    BindUiText(FLabels[goShadowSize],GraphicsTitles[goShadowSize]);
    BindUiText(FHints[goShadowSize],GraphicsHints[goShadowSize]);
  end;
  for O := Low(TGraphicsOption) to High(TGraphicsOption) do
  begin
    if FRows[O] = nil then Continue;
    V := Settings.GetGraphicsOption(Ord(O));
    Applies:=GraphicsOptionAvailable(O);
    if O in [goShadowFilter,goShadowDistance,goWorldShadows,goRtxReflections] then Applies:=Applies and Shadows;
    if O=goVegetationAdaptive then Applies:=Applies and (Settings.GraphicsTrees>0);
    if O in [goVegetationCache,goVegetationComplexity] then
      Applies:=Applies and ((Settings.GraphicsTrees>0) or (Settings.GraphicsGrass<>0));
    if O=goShadowDistance then Applies:=Applies and not ScreenShadows;
    if O=goRtxReflections then Applies:=Applies and (Settings.GraphicsWorldShadows in [2,3]);
    Choices:=0;
    for I := 0 to High(FButtons[O]) do
    begin
      Choice:=GraphicsChoiceValue(O,I);
      SelectMenuButton(FButtons[O][I], V=Choice);
      FButtons[O][I].Exists:=EffectiveGraphicsValue(O,Choice)=Choice;
      if (O=goAntialiasing) and (Choice<0) then begin
        FButtons[O][I].Exists := FButtons[O][I].Exists and
          OfferRenderScale(Choice,V,not UniversalRenderer,ScreenShadows and Shadows,FSmallViewport);
        if FButtons[O][I].Exists then OffersScale:=True;
      end;
      { Preserve an existing 4x framebuffer preference. Full-renderer users
        choosing a new MSAA level get the low and high sample counts. }
      if (O=goAntialiasing) and (Choice>0) and FSampleLimitKnown then begin
        if Choice>FMaxSamples then FButtons[O][I].Exists:=False;
        if (Choice=4) and (V<>4) and (FMaxSamples>=8) and
          (EffectiveGraphicsValue(O,8)=8) then FButtons[O][I].Exists:=False;
      end;
      if (O=goSoftening) and (Choice=1) then BindUiText(FButtons[O][I],'On');
      if O=goShadowFilter then begin
        if ScreenShadows then begin
          FButtons[O][I].Exists:=Choice=ShadowFilterForBackend(Choice,3);
          if Choice=16 then BindUiText(FButtons[O][I],'Soft');
        end else BindUiText(FButtons[O][I],GraphicsChoiceCaption(O,I));
      end;
      if O=goShadowSize then
        if ScreenShadows and (Choice>0) then begin
          FButtons[O][I].Exists:=Choice=FLastAtlasSize;
          BindUiText(FButtons[O][I],'On');
        end else BindUiText(FButtons[O][I],GraphicsChoiceCaption(O,I));
      if FButtons[O][I].Exists then Inc(Choices);
    end;
    FRows[O].Exists:=Applies and (Choices>1);
  end;
  FUpscaleSmoothing.Exists := Settings.GraphicsMSAA < 0;
  FUpscaleSmoothing.Checked := Settings.GraphicsUpscaleSmoothing <> 0;
  if OffersScale then begin
    BindUiText(FLabels[goAntialiasing], GraphicsTitles[goAntialiasing]);
    BindUiText(FHints[goAntialiasing], GraphicsHints[goAntialiasing]);
  end else begin
    BindUiText(FLabels[goAntialiasing], 'Anti-aliasing');
    BindUiText(FHints[goAntialiasing], 'MSAA smooths edges. Takes effect after restarting the game.');
  end;
  if FUpscaleSmoothing.Exists then
    FHints[goAntialiasing].Caption := FHints[goAntialiasing].Caption + #10 +
      UiText(GraphicsHints[goUpscaleSmoothing]);
  for O:=Low(O) to High(O) do Values[O]:=Settings.GetGraphicsOption(Ord(O));
  Selected:=MatchingGraphicsPreset(Values);
  for P:=Low(P) to High(P) do begin
    { The previous Light profile remains identifiable in existing settings. }
    FPresetButtons[P].Exists:=UniversalRenderer or (P<>gpLight) or (Ord(P)=Selected);
    SelectMenuButton(FPresetButtons[P],Ord(P)=Selected);
    PresetValues:=GraphicsPresetValues(P,Values);
    FPresetButtons[P].Enabled:=MatchingGraphicsPreset(PresetValues)=Ord(P);
  end;
  if Selected<0 then FPresetHint.Caption:=UiText('Custom settings')
  else if (Selected=Ord(gpBalanced)) and not UniversalRenderer then
    FPresetHint.Caption:=UiText('Procedural vegetation and detailed materials with dynamic shadows off.')
  else FPresetHint.Caption:=UiText(GraphicsPresetHints[TGraphicsPreset(Selected)]);
  Detail:=VegetationPreset(Settings.GetGraphicsOption(Ord(goTrees)));
  FHints[goTrees].Caption:=UiText(GraphicsHints[goTrees]);
  if Settings.GetGraphicsOption(Ord(goTrees))<>0 then
    FHints[goTrees].Caption:=FHints[goTrees].Caption+#10+
      Format(UiText('Trees: up to %d m; grass blades: up to %d m; tree cache: up to %d MiB.'),
        [Round(Detail.TreeDistance),Round(Detail.Grass.BladeEnd),Detail.TreeCacheMiB]);
  FRevision := Settings.GraphicsRevision;
end;

procedure TGraphicsPanel.ClickChoice(Sender: TObject);
var O: TGraphicsOption; Index: Integer;
begin
  Index := (Sender as TMenuButton).Tag;
  O := TGraphicsOption(Index div 16);
  Settings.SetGraphicsOption(Ord(O), GraphicsChoiceValue(O, Index mod 16));
  Refresh;
end;

procedure TGraphicsPanel.ClickUpscaleSmoothing(Sender: TObject);
begin
  Settings.GraphicsUpscaleSmoothing := Ord(FUpscaleSmoothing.Checked);
  Refresh;
end;

procedure TGraphicsPanel.Arrange;
var O: TGraphicsOption; Y, X, Top, H, W: Single;
begin
  W := Max(200, EffectiveWidth);
  FIntro.MaxWidth := W;
  Y := 36 + FIntro.EffectiveHeight + 22;
  FPresetFlow.Width:=W;FPresetFlow.Anchor(hpLeft);FPresetFlow.Anchor(vpTop,-Y);FPresetFlow.Arrange;
  Y:=Y+FPresetFlow.Height+10;FPresetHint.MaxWidth:=W;
  FPresetHint.Anchor(hpLeft);FPresetHint.Anchor(vpTop,-Y);
  Y:=Y+FPresetHint.EffectiveHeight+18;
  FAutoButton.Anchor(hpLeft); FAutoButton.Anchor(vpTop, -Y);
  FAutoHint.MaxWidth := Max(100, W - FAutoButton.EffectiveWidth - 18);
  FAutoHint.Anchor(hpLeft, FAutoButton.EffectiveWidth + 18);
  FAutoHint.Anchor(vpTop, -Y - 5);
  Y := Y + Max(FAutoButton.EffectiveHeight, FAutoHint.EffectiveHeight + 10) + 10;
  FAutoResult.MaxWidth := W;
  FAutoResult.Anchor(hpLeft); FAutoResult.Anchor(vpTop, -Y);
  if FAutoResult.Caption <> '' then Y := Y + FAutoResult.EffectiveHeight + 14;
  for O in GraphicsDisplayOrder do
  begin
    if FRows[O] = nil then Continue;
    if not FRows[O].Exists then Continue;
    FRows[O].Width := W;
    FRows[O].Anchor(hpLeft); FRows[O].Anchor(vpTop, -Y);
    if W >= 680 then begin X := 240; Top := 0 end
    else begin X := 0; Top := 34 end;
    FLabels[O].MaxWidth := IfThen(X > 0, X-12, W);
    if X=0 then Top:=Max(Top,8+FLabels[O].EffectiveHeight+8);
    FChoices[O].Width := W-X;
    FChoices[O].Anchor(hpLeft, X); FChoices[O].Anchor(vpTop, -Top);
    FChoices[O].Arrange;
    H := Max(8+FLabels[O].EffectiveHeight,Top+Max(36,FChoices[O].EffectiveHeight))+8;
    FHints[O].MaxWidth := W;
    FHints[O].Anchor(hpLeft); FHints[O].Anchor(vpTop, -H);
    FRows[O].Height := H + FHints[O].EffectiveHeight + 22;
    Y := Y + FRows[O].Height;
  end;
  Height := Y;
end;

procedure TGraphicsPanel.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  if (FAutoRun <> nil) and FAutoRun.Completed then
  begin
    FAutoResult.Caption := FAutoRun.ResultText;
    FreeAndNil(FAutoRun);
    if FPreview<>nil then FPreview.Suspended:=False;
    Refresh;
  end;
  if (FRevision <> Settings.GraphicsRevision) or (FSmallViewport <> SmallViewport) then Refresh;
  if GraphicsOptionAvailable(goNeuralRiders) then begin
    FHints[goNeuralRiders].Caption:=UiText(GraphicsHints[goNeuralRiders]);
    if NeuralRiderStatus<>''then FHints[goNeuralRiders].Caption:=FHints[goNeuralRiders].Caption+#10+NeuralRiderStatus;
  end;
  Arrange;
end;

end.
