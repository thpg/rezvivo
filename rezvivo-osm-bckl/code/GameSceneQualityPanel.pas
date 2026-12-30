unit GameSceneQualityPanel;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes, CastleUIControls, CastleControls, CastleImages, CastleKeysMouse, GameMenuTheme;
type
  TSceneElement=(seGround,seBuildings,seOther,seTrees,seGrass,seRiders,seCars);
  TSceneGlyph=(sgGround,sgBuildings,sgOther,sgTrees,sgGrass,sgRiders,sgCars,sgFog,sgBloom,sgTone,sgPoster,
    sgKuwa,sgHatch,sgAnim,sgShadow,sgPath,sgWorldShadow,sgOcclusion,sgTreeModel,sgSeason,sgTimeOfDay,sgTrip,sgAnime,sgVideo,
    sgCrane,sgAerial,sgFanShot,sgDogShot,sgWheelShot,sgFaceShot,sgRearShot,sgFrontShot);
  TSceneToolSection=(stsMain,stsAdvanced);
  TSceneQualityChange=procedure(Element:TSceneElement;Level:Integer)of object;
  TQualityTile=class(TMenuButton)
  private
    FColour,FGray:TCastleImageControl;
    FLabel,FLevelLabel:TMenuLabel;
    FLevel,FColourSteps:Integer;
    FShortShot,FShotTile:Boolean;
    procedure ShortShot(Value:Boolean);
    procedure LoadGlyph(Glyph:TSceneGlyph);
  public
    Element:TSceneElement;
    constructor Create(AOwner:TComponent);override;
    procedure Initialize(AElement:TSceneElement);
    procedure SetLevel(Value:Integer);
    procedure InitializeTool(Glyph:TSceneGlyph;const ControlName,Title:string);
    procedure ToolState(Active:Boolean;const State:string);
    procedure GLContextOpen;override;
    procedure Render;override;
    property Level:Integer read FLevel;
  end;
  TSceneQualityPanel=class(TCastleUserInterface)
  private
    FToggle,FClose,FAdvancedButton,FShotButton,FAutoCuts:TMenuButton;
    FTitle:TMenuLabel;
    FShots:TMenuScrollView;
    FShotTiles:array of TQualityTile;
    FShowingShots,FShotsAuto,FPeopleShown:Boolean;
    FVisibleShot,FPendingShot,FNextShot:Integer;
    FPanel:TMenuPanel;
    FScroll:TMenuScrollView;
    FContent:TCastleUserInterface;
    FAdvanced,FDiagnosticPanel:TCastleUserInterface;
    FTools:array of TQualityTile;
    FTiles:array[TSceneElement]of TQualityTile;
    FExpanded,FAdvancedOpen:Boolean;
    FViewWidth,FViewHeight,FLeft,FTop,FButtonWidth,FButtonHeight,FHudBottom:Single;
    procedure ShotPageClick(Sender:TObject);
    procedure ToggleAutoClick(Sender:TObject);
    procedure RefreshShots;
    procedure ChangePage(Shots:Boolean);
    procedure ToggleClick(Sender:TObject);
    procedure AdvancedClick(Sender:TObject);
    procedure TileClick(Sender:TObject);
    procedure Arrange;
    procedure PanelPress(const Sender:TCastleUserInterface;const Event:TInputPressRelease;var Handled:Boolean);
    procedure PanelMotion(const Sender:TCastleUserInterface;const Event:TInputMotion;var Handled:Boolean);
  public
    OnQualityChange:TSceneQualityChange;
    OnToggleAuto:TNotifyEvent;
    OnLayoutChanged:TNotifyEvent;
    constructor Create(AOwner:TComponent);override;
    procedure AttachAdvanced(Control,Diagnostics:TCastleUserInterface);
    procedure AddShot(Glyph:TSceneGlyph;const ControlName,Title:string;Mode:Integer;Click:TNotifyEvent);
    procedure IndicateShot(Active,Pending,Waiting:Integer;AutoCuts,PeopleShown:Boolean);
    procedure Dismiss;
    function AddTool(Glyph:TSceneGlyph;const ControlName,Title:string;Click:TNotifyEvent;
      Section:TSceneToolSection=stsAdvanced):TQualityTile;
    procedure Place(ViewWidth,ViewHeight,ALeft,ATop,ButtonWidth,ButtonHeight,HudBottom:Single);
    procedure SetLevel(Element:TSceneElement;Value:Integer);
    function Level(Element:TSceneElement):Integer;
    property Expanded:Boolean read FExpanded;
  end;
function SceneQualityIcon(Element:TSceneElement;Gray:Boolean):TRGBAlphaImage;
implementation
uses SysUtils, Math, CastleVectors, CastleRectangles, CastleGLImages, UiTranslations, Osm3dStudioSettings;
type TSceneLevels=set of 0..4;
const GlyphSize=128;
      Names:array[TSceneElement]of String=('Ground','Buildings','Other','Trees','Grass','Riders','Cars');
      Levels:array[0..4]of String=('Off','Low','Medium','High','Maximum');
      { Values remain the renderer's 0..4 codes. Only distinct public
        choices appear in the cycle; diagnostic layer switches stay usable. }
      Choices:array[TSceneElement] of TSceneLevels=(
        [0,4], [0,4], [4], [0,1,4], [0,4], [0..4], [0,1,4]);

function ElementTitle(Element:TSceneElement):String;
begin
  if Element=seRiders then Result:='People' else Result:=Names[Element];
end;

function AvailableLevels(Element:TSceneElement):TSceneLevels;
begin
  {$ifdef ANDROID}
  if Element=seBuildings then Exit([0,2,4]);
  {$endif}
  if (Element=seTrees) and not ProceduralVegetationActive then Result:=[0,4]
  else Result:=Choices[Element];
end;

{ One illustration per category, not four independent status lamps. The
  monochrome copy preserves the same image and is prepared with the colour
  copy; changing quality merely selects the source of each quadrant. }
function QualityGlyph(Glyph:TSceneGlyph;Gray:Boolean;GrayCopy:TRGBAlphaImage=nil):TRGBAlphaImage;
const Size=GlyphSize;
var I,J,A,B:Integer;X,Y,L:Single;C,Sum:TVector4;
  function Disk(CX,CY,R:Single):Boolean;
  begin Result:=Sqr(X-CX)+Sqr(Y-CY)<Sqr(R)end;
  function Box(X0,Y0,X1,Y1:Single):Boolean;
  begin Result:=(X>=X0)and(X<X1)and(Y>=Y0)and(Y<Y1)end;
  function Line(X0,Y0,X1,Y1,W:Single):Boolean;
  var T:Single;
  begin
    T:=EnsureRange(((X-X0)*(X1-X0)+(Y-Y0)*(Y1-Y0))/Max(0.0001,Sqr(X1-X0)+Sqr(Y1-Y0)),0.0,1.0);
    Result:=Sqr(X-X0-T*(X1-X0))+Sqr(Y-Y0-T*(Y1-Y0))<Sqr(W);
  end;
  procedure Paint(R,G,B:Single);
  begin C:=Vector4(R,G,B,1)end;
  procedure RoadRider(Centre,Bottom,Scale:Single);
  var OldX,OldY:Single;
  begin
    OldX:=X;OldY:=Y;
    X:=(OldX-Centre)/Scale+0.5;Y:=(OldY-Bottom)/Scale;
    if Disk(0.50,0.69,0.125) or Line(0.50,0.08,0.50,0.31,0.040)
      or Line(0.36,0.44,0.64,0.44,0.029) then Paint(0.12,0.21,0.31);
    if Line(0.50,0.36,0.50,0.51,0.113) or Line(0.41,0.56,0.31,0.39,0.041)
      or Line(0.59,0.56,0.69,0.39,0.041) then Paint(0.08,0.69,0.72);
    if (Glyph=sgFrontShot) and Disk(0.5,0.65,0.094) then Paint(1,0.73,0.47);
    if Disk(0.5,0.75,0.126) and (Y>0.70) then Paint(0.98,0.98,0.98);
    if Disk(0.5,0.32,0.061) then begin
      if Glyph<>sgFrontShot then Paint(1,0.23,0.17) else Paint(1,0.93,0.63);
    end;
    X:=OldX;Y:=OldY;
  end;
begin
  Result:=TRGBAlphaImage.Create(Size,Size);
  for J:=0 to Size-1 do for I:=0 to Size-1 do begin
    Sum:=TVector4.Zero;
    for B:=0 to 1 do for A:=0 to 1 do begin
      X:=(I+(A+0.5)*0.5)/Size;Y:=(J+(B+0.5)*0.5)/Size;
      Paint(0.76,0.90,0.96);
      if Y<0.25 then Paint(0.36,0.59,0.33);
      case Glyph of
        sgGround:begin
          if Y<0.54+0.14*Sin(X*6) then Paint(0.37,0.64,0.36);
          if Y<0.36+0.12*Sin(X*7+1) then Paint(0.63,0.74,0.36);
          if Abs(X-(0.35+0.15*Sin(Y*6)))<(0.08+0.16*(1-Y)) then Paint(0.68,0.56,0.39);
          if(Y<0.56)and(Abs(X-(0.35+0.15*Sin(Y*6)))<0.045+0.11*(1-Y))then Paint(0.42,0.48,0.53);
          if Disk(0.79,0.80,0.075)then Paint(1,0.77,0.32);
        end;
        sgBuildings:begin
          if Box(0.10,0.22,0.45,0.75)then Paint(0.79,0.50,0.31);
          if Box(0.42,0.22,0.89,0.59)then Paint(0.94,0.77,0.50);
          if Box(0.08,0.73,0.47,0.81)or Box(0.40,0.58,0.91,0.64)then Paint(0.22,0.34,0.40);
          if(Y>0.29)and(Y<0.69)and(X>0.15)and(X<0.4)and
            (Frac((X-0.15)*8)<0.55)and(Frac((Y-0.29)*7)<0.55)then Paint(0.20,0.42,0.57);
          if(Y>0.32)and(Y<0.53)and(X>0.49)and(X<0.85)and(Frac((X-0.49)*8)<0.55)then Paint(0.23,0.46,0.60);
          if Box(0.60,0.22,0.72,0.41)then Paint(0.30,0.26,0.24);
        end;
        sgOther:begin
          if Box(0.17,0.24,0.21,0.85)then Paint(0.24,0.33,0.37);
          if Box(0.15,0.82,0.51,0.86)then Paint(0.26,0.36,0.40);
          if Box(0.42,0.77,0.55,0.83)then Paint(1,0.74,0.27);
          if Box(0.32,0.24,0.36,0.46)or Box(0.79,0.24,0.83,0.46)then Paint(0.29,0.34,0.33);
          if Box(0.28,0.43,0.88,0.50)or Box(0.32,0.54,0.85,0.61)then Paint(0.79,0.48,0.25);
          if Box(0.87,0.25,0.91,0.60)then Paint(0.27,0.35,0.40);
          if Disk(0.89,0.66,0.075)then Paint(0.85,0.31,0.26);
        end;
        sgTrees:begin
          if Box(0.45,0.19,0.53,0.73)or Box(0.75,0.20,0.80,0.52)then Paint(0.47,0.31,0.21);
          if Disk(0.48,0.73,0.21)or Disk(0.31,0.60,0.16)or Disk(0.63,0.59,0.19)then Paint(0.18,0.48,0.31);
          if Disk(0.43,0.75,0.15)or Disk(0.30,0.61,0.12)then Paint(0.37,0.64,0.34);
          if(Y>0.33)and(Y<0.73)and(Abs(X-0.78)<(0.73-Y)*0.42)then Paint(0.15,0.41,0.34);
        end;
        sgGrass:begin
          if Line(0.16,0.23,0.12,0.60,0.015)or Line(0.27,0.22,0.38,0.60,0.018)or
             Line(0.38,0.23,0.28,0.78,0.017)or Line(0.51,0.23,0.49,0.67,0.018)or
             Line(0.63,0.23,0.72,0.77,0.017)or Line(0.76,0.23,0.87,0.58,0.017)then Paint(0.25,0.54,0.28);
          if Line(0.14,0.23,0.25,0.44,0.018)or Line(0.52,0.23,0.63,0.45,0.023)or
             Line(0.76,0.23,0.62,0.53,0.021)then Paint(0.47,0.65,0.28);
          if Disk(0.28,0.78,0.055)or Disk(0.49,0.67,0.050)then Paint(0.93,0.68,0.27);
          if Disk(0.72,0.77,0.055)then Paint(0.72,0.42,0.67);
        end;
        sgRiders:begin
          if (Abs(Sqrt(Sqr(X-0.24)+Sqr(Y-0.32))-0.15)<0.022) or
             (Abs(Sqrt(Sqr(X-0.77)+Sqr(Y-0.32))-0.15)<0.022) then Paint(0.16,0.24,0.29);
          if Line(0.24,0.32,0.43,0.57,0.018)or Line(0.43,0.57,0.54,0.33,0.018)or
             Line(0.54,0.33,0.24,0.32,0.018)or Line(0.54,0.33,0.68,0.55,0.018)or
             Line(0.68,0.55,0.77,0.32,0.018)then Paint(0.18,0.51,0.76);
          if Line(0.44,0.69,0.60,0.78,0.060)then Paint(0.85,0.35,0.27);
          if Line(0.44,0.67,0.54,0.50,0.044)then Paint(0.21,0.28,0.33);
          if Line(0.54,0.50,0.50,0.30,0.033)or Line(0.61,0.74,0.70,0.56,0.027)then Paint(0.80,0.57,0.40);
          if Disk(0.67,0.83,0.068)then Paint(0.80,0.57,0.40);
          if(Y>0.85)and Disk(0.66,0.85,0.08)then Paint(0.95,0.96,0.94);
        end;
        sgCars:begin
          if Box(0.10,0.30,0.90,0.54)then Paint(0.16,0.50,0.74);
          if(Y>=0.54)and(Y<0.72)and(X>0.25+(Y-0.54)*0.6)and(X<0.77-(Y-0.54)*0.45)then Paint(0.23,0.61,0.84);
          if(Y>0.55)and(Y<0.68)and(X>0.31+(Y-0.55)*0.55)and(X<0.71-(Y-0.55)*0.45)then Paint(0.17,0.32,0.42);
          if Box(0.51,0.54,0.54,0.70)then Paint(0.23,0.61,0.84);
          if Disk(0.28,0.31,0.093)or Disk(0.74,0.31,0.093)then Paint(0.16,0.23,0.28);
          if Disk(0.28,0.31,0.047)or Disk(0.74,0.31,0.047)then Paint(0.67,0.76,0.80);
          if Box(0.84,0.43,0.91,0.48)then Paint(1,0.86,0.57);
          if Box(0.10,0.41,0.14,0.47)then Paint(0.86,0.27,0.22);
        end;
        sgFog,sgBloom,sgTone,sgPoster,sgKuwa,sgHatch:begin
          { The same landscape illustrates each screen-space operation. }
          if Y<0.47+0.19*Sin(5*X+0.2) then Paint(0.21,0.46,0.49);
          if Y<0.31+0.15*Sin(6*X+1.3) then Paint(0.37,0.62,0.37);
          if Disk(0.73,0.73,0.10) then Paint(1,0.77,0.33);
          case Glyph of
            sgFog:begin
              if Y<0.56 then C:=C*(0.42+Y*0.38)+Vector4(0.80,0.86,0.87,1)*(0.58-Y*0.38);
              if Line(0.11,0.36,0.72,0.36,0.025) or Line(0.32,0.48,0.91,0.48,0.025) or
                Line(0.20,0.59,0.52,0.59,0.020) then Paint(0.94,0.96,0.95);
            end;
            sgBloom:begin
              L:=Max(0,1-Sqrt(Sqr(X-0.73)+Sqr(Y-0.73))/0.31);
              C:=C*(1-L*0.75)+Vector4(1,0.90,0.62,1)*(L*0.75);
              if Line(0.46,0.73,0.98,0.73,0.018) or Line(0.73,0.47,0.73,0.98,0.018) or
                Line(0.57,0.57,0.89,0.89,0.013) then Paint(1,0.98,0.83);
            end;
            sgTone:begin
              if X<0.50 then C:=Vector4(C.X*0.62,C.Y*0.68,C.Z*0.77,1)
              else C:=Vector4(Min(1,C.X*1.10+0.10),Min(1,C.Y*1.03),C.Z*0.78,1);
              if Disk(0.50,0.54,0.19) then
                if X<0.50 then Paint(0.18,0.29,0.35) else Paint(1,0.88,0.62);
            end;
            sgPoster:begin C.X:=Round(C.X*3)/3;C.Y:=Round(C.Y*3)/3;C.Z:=Round(C.Z*3)/3 end;
            sgKuwa:if (Y<0.52) and (Frac(X*9+Int(Y*10)*0.31)<0.7) and (Frac(Y*10)<0.42) then
              C:=C*0.75+Vector4(0.84,0.73,0.42,1)*0.25;
            sgHatch:if (Y<0.59) and (Frac((X+Y)*12)<0.22) then Paint(0.17,0.28,0.34);
          end;
        end;
        sgAnim:begin
          if Line(0.10,0.59,0.35,0.59,0.018) or Line(0.15,0.47,0.33,0.47,0.013) then Paint(0.36,0.56,0.63);
          if Line(0.47,0.47,0.61,0.67,0.065) then Paint(0.85,0.35,0.27);
          if Disk(0.65,0.80,0.078) then Paint(0.74,0.49,0.34);
          if Line(0.62,0.64,0.76,0.54,0.032) or Line(0.76,0.54,0.88,0.62,0.03) then Paint(0.74,0.49,0.34);
          if Line(0.49,0.47,0.32,0.30,0.047) or Line(0.32,0.30,0.14,0.35,0.043) or
             Line(0.49,0.47,0.63,0.30,0.047) or Line(0.63,0.30,0.51,0.13,0.043) then Paint(0.19,0.31,0.40);
        end;
        sgShadow,sgWorldShadow,sgOcclusion:begin
          if Disk(0.18,0.79,0.085) then Paint(1,0.75,0.27);
          if (Y>0.16) and (Y<0.30) and (X>0.30) and (X<0.96-(Y-0.16)*1.8) then Paint(0.22,0.32,0.37);
          if Glyph=sgShadow then begin
            if Line(0.37,0.28,0.43,0.65,0.055) then Paint(0.76,0.37,0.27);
            if Disk(0.46,0.75,0.073) then Paint(0.35,0.32,0.27);
          end else begin
            if Box(0.38,0.27,0.69,0.67) then Paint(0.84,0.59,0.35);
            if Box(0.45,0.43,0.55,0.55) then Paint(0.21,0.37,0.45);
            if (Glyph=sgOcclusion) and Box(0.18,0.20,0.47,0.57) then Paint(0.22,0.42,0.51);
          end;
        end;
        sgPath:begin
          if Y<0.68 then Paint(0.38,0.61,0.36);
          L:=0.48+0.20*Sin(Y*6+0.8);
          if (Y<0.67) and (Abs(X-L)<0.045+0.16*(1-Y)) then Paint(0.34,0.43,0.48);
          if (Y<0.67) and (Abs(X-L)<0.014) and (Frac(Y*7)<0.6) then Paint(1,0.85,0.54);
          if Disk(0.67,0.62,0.13) then Paint(0.82,0.30,0.23);
          if Disk(0.67,0.62,0.057) then Paint(1,0.92,0.76);
        end;
        sgAnime:begin
          { Cut-paper sun, inked peaks and two planes of light on a golden hill. }
          Paint(0.27+0.38*(1-Y),0.60+0.22*(1-Y),0.75+0.10*(1-Y));
          if Disk(0.70,0.70,0.19) then Paint(1,0.84,0.62);
          if Box(0.54,0.68,0.94,0.71) or Box(0.07,0.80,0.34,0.84) then Paint(1,0.95,0.84);
          if Y<0.58-Abs(X-0.77)*0.63 then Paint(0.17,0.37,0.50);
          if Y<0.75-Abs(X-0.36)*0.78 then begin
            Paint(0.08,0.22,0.29);
            if (X>0.36)and(Y>0.32)then Paint(0.22,0.57,0.61);
            if Y>0.48+Abs(X-0.35)*0.54 then Paint(1,0.94,0.79);
          end;
          if Y<0.15+X*0.26 then Paint(0.97,0.69,0.21);
          if Y<0.33-X*0.31 then Paint(0.04,0.14,0.18);
          if Line(0.08,0.37,0.36,0.75,0.016)or Line(0.36,0.75,0.78,0.42,0.016)
            then Paint(0.04,0.14,0.18);
          if Line(0.55,0.25,0.88,0.33,0.015)then Paint(1,0.91,0.64);
          if Line(0.11,0.12,0.88,0.12,0.017)then Paint(0.11,0.18,0.25);
        end;
        sgTrip:begin
          { Ringed planet over a luminous, winding road. }
          Paint(0.13+0.38*(1-Y),0.08,0.35+0.29*(1-Y));
          if Disk(0.16,0.81,0.022) or Disk(0.86,0.90,0.016) or Disk(0.78,0.49,0.021) then
            Paint(0.93,0.98,1);
          L:=Y-0.64-0.29*(X-0.50);
          if Sqr((X-0.50)/0.42)+Sqr(L/0.084)<1 then Paint(0.28,0.89,0.94);
          if Sqr((X-0.50)/0.35)+Sqr(L/0.052)<1 then Paint(0.27,0.11,0.47);
          if Disk(0.50,0.64,0.244) then Paint(1,0.32+0.48*(L+0.3)*1.6,0.60-0.35*L);
          if (L<0) and (Sqr((X-0.50)/0.42)+Sqr(L/0.084)<1) and
             (Sqr((X-0.50)/0.35)+Sqr(L/0.052)>1) then Paint(0.56,1,1);
          if Y<0.44-0.25*Sin(Pi*X) then Paint(0.10,0.07,0.32);
          if Y<0.28 then begin
            L:=Abs(X-0.50-0.12*Sin(Y*21));
            if L<0.05+0.98*(0.28-Y) then Paint(0.13,0.84,0.96);
            if L<0.022+0.77*(0.28-Y) then Paint(0.45,0.13,0.72);
            if L<0.012+0.26*(0.28-Y) then Paint(1,0.28,0.62);
          end;
        end;
        sgTimeOfDay:begin
          if Disk(0.50,0.53,0.33) then Paint(0.20,0.28,0.47);
          if Disk(0.50,0.53,0.27) then Paint(0.51,0.44,0.54);
          if Disk(0.53,0.51,0.17) then Paint(1,0.76,0.40);
          if (Y<0.50) and Disk(0.50,0.53,0.27) then Paint(0.24,0.36,0.48);
          if Line(0.15,0.49,0.85,0.49,0.018) then Paint(0.94,0.67,0.40);
          if Disk(0.31,0.72,0.024) or Disk(0.70,0.66,0.017) then Paint(0.92,0.96,1);
        end;
        sgTreeModel,sgSeason:begin
          if Box(0.43,0.20,0.54,0.65) then Paint(0.44,0.32,0.23);
          if Disk(0.35,0.56,0.18) or Disk(0.49,0.71,0.21) or Disk(0.65,0.57,0.17) then begin
            if (Glyph=sgSeason) and (X>0.50) then Paint(0.88,0.51,0.21)
            else Paint(0.20+0.16*X,0.48+0.14*Y,0.31);
          end;
        end;
        sgAerial:begin
          if Y<0.44+0.12*Sin(X*7) then Paint(0.27,0.54,0.36);
          if Y<0.34+0.15*Cos(X*5) then Paint(0.39,0.64,0.36);
          if (Y<0.46) and (Abs(X-0.31-0.14*Sin(12*Y))<0.14-0.27*Y) then Paint(0.35,0.43,0.49);
          if Disk(0.22,0.77,0.115) then Paint(1,0.73,0.23);
          if Line(0.36,0.64,0.85,0.64,0.04) or Box(0.31,0.64,0.36,0.75) or
             Box(0.85,0.64,0.90,0.75) or Disk(0.605,0.61,0.117) or
             Box(0.20,0.74,0.47,0.78) or Box(0.74,0.74,0.99,0.78) then Paint(0.09,0.24,0.36);
          if Disk(0.605,0.58,0.057) then Paint(0.2,0.81,0.86);
        end;
        sgCrane:begin
          if Y<0.53+0.053*Sin(X*9) then Paint(0.33,0.58,0.34);
          if (Y<0.52) and (Abs(X-0.35)<0.42-0.65*Y) then Paint(0.40,0.48,0.54);
          if Disk(0.14,0.83,0.087) then Paint(1,0.73,0.23);
          if Line(0.59,0.22,0.73,0.39,0.042) or Line(0.73,0.39,0.80,0.58,0.042)
            or Line(0.80,0.58,0.80,0.86,0.042) or Line(0.65,0.70,0.80,0.86,0.041)
            or Line(0.80,0.86,0.95,0.70,0.041) then Paint(0.08,0.25,0.41);
          RoadRider(0.35,0.04,0.82);
        end;
        sgFanShot:begin
          if Line(0.12,0.11,0.33,0.52,0.105) or Line(0.86,0.11,0.68,0.51,0.105) then Paint(1,0.51,0.19);
          if Disk(0.31,0.62,0.112) or Disk(0.70,0.61,0.112) then Paint(0.63,0.36,0.22);
          if Box(0.37,0.08,0.63,0.48) or Line(0.41,0.38,0.12,0.79,0.057)
             or Line(0.59,0.38,0.88,0.79,0.057) then Paint(0.07,0.37,0.59);
          if Disk(0.50,0.62,0.155) then Paint(0.13,0.20,0.29);
          if Disk(0.50,0.56,0.132) or Disk(0.10,0.84,0.061) or Disk(0.90,0.84,0.061) then Paint(1,0.73,0.44);
          if Box(0.39,0.20,0.61,0.25) then Paint(0.16,0.78,0.78);
        end;
        sgDogShot:begin
          if Disk(0.5,0.51,0.35) then Paint(0.84,0.51,0.21);
          if Line(0.31,0.72,0.18,0.44,0.123) or Line(0.69,0.72,0.82,0.44,0.123) then Paint(0.44,0.25,0.17);
          if Disk(0.50,0.39,0.184) or (Abs(X-0.5)<0.045) and (Y>0.38) and (Y<0.842) then Paint(1,0.86,0.64);
          if Disk(0.50,0.41,0.082) or Disk(0.347,0.54,0.047) or Disk(0.653,0.54,0.047) then Paint(0.11,0.17,0.24);
          if Line(0.5,0.26,0.5,0.20,0.060) then Paint(0.94,0.33,0.32);
        end;
        sgWheelShot:begin
          if Disk(0.46,0.45,0.39) and not Disk(0.46,0.45,0.33) then Paint(0.1,0.21,0.32);
          if Line(0.46,0.11,0.46,0.79,0.009) or Line(0.12,0.45,0.8,0.45,0.009)
             or Line(0.22,0.21,0.70,0.69,0.009) or Line(0.22,0.69,0.70,0.21,0.009) then Paint(0.34,0.44,0.53);
          if Line(0.46,0.45,0.66,1,0.038) or Line(0.65,0.96,1,0.65,0.046) then Paint(0.10,0.43,0.75);
          if Disk(0.46,0.45,0.063) then Paint(0.11,0.19,0.24);
        end;
        sgFaceShot:begin
          if Disk(0.5,-0.16,0.47) then Paint(0.07,0.46,0.61);
          if Disk(0.5,0.51,0.286) then Paint(1,0.72,0.47);
          if Disk(0.5,0.59,0.34) and (Y>0.63) then Paint(0.98,0.99,1);
          if Line(0.22,0.59,0.78,0.59,0.035) or Disk(0.366,0.54,0.103) or Disk(0.634,0.54,0.103) then Paint(0.10,0.22,0.39);
          if Disk(0.39,0.57,0.03) or Disk(0.66,0.57,0.03) then Paint(0.47,0.86,0.98);
          if Disk(0.50,0.424,0.11) and (Y<0.361) then Paint(0.61,0.22,0.16);
        end;
        sgRearShot,sgFrontShot:begin
          if Y<0.54 then Paint(0.33,0.58,0.34);
          if (Y<0.54) and (Abs(X-0.5)<0.45-0.67*Y) then Paint(0.40,0.48,0.54);
          RoadRider(0.5,0,1);
        end;
        sgVideo:begin
          if Box(0.13,0.30,0.67,0.72) or ((X>0.65) and (X<0.88) and
             (Abs(Y-0.51)<0.06+(X-0.65)*0.69)) then Paint(0.18,0.33,0.43);
          if Disk(0.36,0.52,0.10) then Paint(0.90,0.33,0.25);
          if Disk(0.32,0.56,0.022) then Paint(1,0.72,0.55);
        end;
      end;
      Sum:=Sum+C*0.25;
    end;
    if Gray or (GrayCopy<>nil) then begin
      L:=Sum.X*0.2126+Sum.Y*0.7152+Sum.Z*0.0722;
      C:=Vector4(L*0.65+0.16,L*0.65+0.17,L*0.65+0.18,1);
      if GrayCopy<>nil then GrayCopy.Colors[I,J,0]:=C;
      if Gray then Sum:=C;
    end;
    Result.Colors[I,J,0]:=Sum;
  end;
end;

function SceneQualityIcon(Element:TSceneElement;Gray:Boolean):TRGBAlphaImage;
begin Result:=QualityGlyph(TSceneGlyph(Ord(Element)),Gray) end;

procedure TQualityTile.LoadGlyph(Glyph:TSceneGlyph);
var GrayImage:TRGBAlphaImage;
begin
  GrayImage:=TRGBAlphaImage.Create(GlyphSize,GlyphSize);
  try FColour.Image:=QualityGlyph(Glyph,False,GrayImage)
  except GrayImage.Free;raise end;
  FGray.Image:=GrayImage;
end;

procedure TQualityTile.InitializeTool(Glyph:TSceneGlyph;const ControlName,Title:string);
begin
  Name:=ControlName;Caption:='';
  LoadGlyph(Glyph);
  BindUiText(FLabel,Title);
  BindUiText(Self,Title,'Tooltip');
  ToolState(True,'');
end;

procedure TQualityTile.ToolState(Active:Boolean;const State:string);
begin
  if Active then begin FColourSteps:=4;FLabel.Color:=MenuText end
  else begin FColourSteps:=0;FLabel.Color:=MenuMuted end;
  BindUiText(FLevelLabel,State);
end;

constructor TQualityTile.Create(AOwner:TComponent);
begin
  inherited;AutoSize:=False;AutoIcon:=False;Caption:='';Width:=90;Height:=90;
  FColour:=TCastleImageControl.Create(Self);FGray:=TCastleImageControl.Create(Self);
  FLabel:=TMenuLabel.Create(Self);FLabel.FontSize:=11;FLabel.Anchor(hpMiddle);FLabel.Anchor(vpBottom,17);InsertFront(FLabel);
  FLevelLabel:=TMenuLabel.Create(Self);FLevelLabel.FontSize:=9;FLevelLabel.Color:=MenuMuted;
  FLevelLabel.Anchor(hpMiddle);FLevelLabel.Anchor(vpBottom,4);InsertFront(FLevelLabel);
end;

procedure TQualityTile.Initialize(AElement:TSceneElement);
begin
  Element:=AElement;Name:='Quality'+Names[Element];Caption:='';
  LoadGlyph(TSceneGlyph(Ord(Element)));
  BindUiText(FLabel,ElementTitle(Element));Exists:=Choices[Element]<>[4];SetLevel(4);
end;

procedure TQualityTile.SetLevel(Value:Integer);
var I,Rank,Highest:Integer;DisplayValue:String;
begin
  FLevel:=EnsureRange(Value,0,4);
  if not Exists then Exit;
  { Older presets may specify a detail between two public choices. Keep the
    enabled state visible and select the next supported quality. }
  while (FLevel<4) and not (FLevel in AvailableLevels(Element)) do Inc(FLevel);
  Highest:=-1;Rank:=0;
  for I:=0 to 4 do if I in AvailableLevels(Element) then begin
    Inc(Highest);if I<=FLevel then Rank:=Highest;
  end;
  FColourSteps:=Round(4*Rank/Max(1,Highest));
  if (Highest=1) and (Rank=1) then DisplayValue:=UiText('On')
  else DisplayValue:=UiText(Levels[FLevel]);
  FLevelLabel.Caption:=DisplayValue+' '+IntToStr(Rank)+'/'+IntToStr(Highest);
  Tooltip:=UiText(ElementTitle(Element))+': '+DisplayValue+'. '+UiText('Click to cycle quality; 0 hides this category.');
  if FLevel=0 then FLabel.Color:=MenuMuted else FLabel.Color:=MenuText;
end;

procedure TQualityTile.ShortShot(Value:Boolean);
begin
  if FShortShot=Value then Exit;
  FShortShot:=Value;
  if Value then begin
    FLabel.Anchor(vpBottom,12);FLevelLabel.Anchor(vpBottom,1);
  end else begin
    FLabel.Anchor(vpBottom,17);FLevelLabel.Anchor(vpBottom,4);
  end;
end;

procedure TQualityTile.Render;
var R,D,S:TFloatRectangle;Q,X,Y:Integer;DrawImage:TDrawableImage;Size,Inset:Single;
begin
  inherited;
  R:=RenderRect;
  if FShortShot then begin
    Inset:=3*UIScale;Size:=Min(R.Width-12*UIScale,R.Height-27*UIScale);
  end else begin
    Inset:=6*UIScale;Size:=Min(R.Width-12*UIScale,R.Height-34*UIScale);
  end;
  { Camera controls select one view. Their icons have no quality levels. }
  if FShotTile then begin
    Size:=Max(1,Size-2*UIScale);
    D:=FloatRectangle(R.Left+(R.Width-Size)*0.5,R.Top-Inset-Size,Size,Size);
    if Enabled then DrawImage:=FColour.DrawableImage else DrawImage:=FGray.DrawableImage;
    DrawImage.Draw(D,FloatRectangle(0,0,GlyphSize,GlyphSize));
    Exit;
  end;
  for Q:=0 to 3 do begin
    X:=Q mod 2;Y:=1-Q div 2;
    D:=FloatRectangle(R.Left+(R.Width-Size)*0.5+X*(Size*0.5),R.Top-Inset-Size+Y*(Size*0.5),Size*0.5,Size*0.5);
    S:=FloatRectangle(X*64,Y*64,64,64);
    if Q<FColourSteps then DrawImage:=FColour.DrawableImage else DrawImage:=FGray.DrawableImage;
    DrawImage.Draw(D.Grow(-0.5*UIScale),S);
  end;
end;

procedure TQualityTile.GLContextOpen;
begin
  inherited;
  FColour.DrawableImage.PrepareResources;FGray.DrawableImage.PrepareResources;
end;

constructor TSceneQualityPanel.Create(AOwner:TComponent);
var E:TSceneElement;
begin
  inherited;FullSize:=True;
  FToggle:=TMenuButton.Create(Self);FToggle.Name:='SceneQuality';FToggle.AutoSize:=False;
  BindUiText(FToggle,'Graphics');FToggle.OnClick:=@ToggleClick;InsertFront(FToggle);
  FPanel:=TMenuPanel.Create(Self);FPanel.Name:='SceneQualityPanel';FPanel.Exists:=False;InsertFront(FPanel);
  FPanel.OnPress:=@PanelPress;FPanel.OnMotion:=@PanelMotion;
  FTitle:=TMenuLabel.Create(Self);FTitle.FontSize:=16;FTitle.CustomFont:=MenuFont(True);
  BindUiText(FTitle,'Scene detail');FTitle.Anchor(hpLeft,14);FTitle.Anchor(vpTop,-12);FPanel.InsertFront(FTitle);
  FVisibleShot:=-1;FPendingShot:=-1;FNextShot:=-1;
  FShotButton:=TMenuButton.Create(Self);FShotButton.Name:='CameraShots';
  FShotButton.AutoSize:=False;FShotButton.AutoIcon:=False;FShotButton.Exists:=False;
  FShotButton.Height:=30;FShotButton.Width:=94;FShotButton.FontSize:=12;
  FShotButton.Anchor(hpRight,-46);FShotButton.Anchor(vpTop,-6);
  BindUiText(FShotButton,'Angles');FShotButton.OnClick:=@ShotPageClick;
  FPanel.InsertFront(FShotButton);
  FShotsAuto:=True;FPeopleShown:=True;
  FAutoCuts:=TMenuButton.Create(Self);FAutoCuts.Name:='CameraAutoCuts';
  FAutoCuts.AutoSize:=False;FAutoCuts.AutoIcon:=False;FAutoCuts.Exists:=False;
  FAutoCuts.Height:=30;FAutoCuts.FontSize:=12;FAutoCuts.Anchor(vpTop,-6);
  FAutoCuts.OnClick:=@ToggleAutoClick;FPanel.InsertFront(FAutoCuts);
  FShots:=TMenuScrollView.Create(Self);FShots.Exists:=False;
  FShots.Anchor(hpLeft,8);FShots.Anchor(vpTop,-44);FPanel.InsertFront(FShots);
  FClose:=TMenuButton.Create(Self);FClose.Name:='SceneQualityClose';FClose.AutoIcon:=False;FClose.AutoSize:=False;
  FClose.Caption:='−';FClose.Tooltip:=UiText('Collapse');FClose.Width:=32;FClose.Height:=30;
  FClose.Anchor(hpRight,-8);FClose.Anchor(vpTop,-6);FClose.OnClick:=@ToggleClick;FPanel.InsertFront(FClose);
  FScroll:=TMenuScrollView.Create(Self);FScroll.Anchor(hpLeft,8);FScroll.Anchor(vpTop,-44);FPanel.InsertFront(FScroll);
  FContent:=FScroll.ScrollArea;
  for E:=Low(E)to High(E)do begin FTiles[E]:=TQualityTile.Create(Self);
    FTiles[E].Initialize(E);FTiles[E].OnClick:=@TileClick;FContent.InsertFront(FTiles[E])end;
  FAdvancedButton:=TMenuButton.Create(Self);FAdvancedButton.Name:='SceneQualityMore';FAdvancedButton.AutoSize:=False;FAdvancedButton.AutoIcon:=False;
  FAdvancedButton.Height:=28;FAdvancedButton.FontSize:=12;BindUiText(FAdvancedButton,'More controls');
  FAdvancedButton.OnClick:=@AdvancedClick;FContent.InsertFront(FAdvancedButton);
end;

procedure TSceneQualityPanel.AddShot(Glyph:TSceneGlyph;const ControlName,Title:string;
  Mode:Integer;Click:TNotifyEvent);
var Tile:TQualityTile;
begin
  Tile:=TQualityTile.Create(Self);
  Tile.InitializeTool(Glyph,ControlName,Title);
  Tile.FShotTile:=True;Tile.Tag:=Mode;Tile.OnClick:=Click;
  if Glyph in [sgRiders,sgFaceShot,sgFanShot,sgDogShot,sgWheelShot] then Tile.Element:=seRiders;
  SetLength(FShotTiles,Length(FShotTiles)+1);
  FShotTiles[High(FShotTiles)]:=Tile;
  FShots.ScrollArea.InsertFront(Tile);
  FShotButton.Exists:=True;
end;

procedure TSceneQualityPanel.RefreshShots;
var Tile:TQualityTile;HintText:string;
begin
  if FShotsAuto then BindUiText(FAutoCuts,'Auto cuts on')
  else BindUiText(FAutoCuts,'Auto cuts off');
  for Tile in FShotTiles do begin
    Tile.Enabled:=FPeopleShown or (Tile.Element<>seRiders);
    HintText:='';
    if not Tile.Enabled then HintText:='People off'
    else if Tile.Tag=FPendingShot then HintText:='Preparing shot'
    else if Tile.Tag=FNextShot then HintText:='Waiting · cancel'
    else if Tile.Tag=FVisibleShot then HintText:='On screen'
    else if (Tile.Name='ShotSpectator') or (Tile.Name='ShotDog') then HintText:='When nearby';
    Tile.ToolState(Tile.Enabled,HintText);
    { Keep the current shot highlighted while another one is being prepared.
      Reflect the actual camera, independently of focus or the last click. }
    if Tile.Enabled and (Tile.Tag=FVisibleShot) then begin
      if Tile.Style<>mbPrimary then Tile.Style:=mbPrimary;
      Tile.FLabel.Color:=MenuSurface;Tile.FLevelLabel.Color:=MenuSurface;
    end else begin
      if Tile.Style<>mbSecondary then Tile.Style:=mbSecondary;
      if Tile.Enabled and ((Tile.Tag=FPendingShot) or (Tile.Tag=FNextShot)) then
        Tile.FLevelLabel.Color:=MenuWarning
      else Tile.FLevelLabel.Color:=MenuMuted;
    end;
  end;
end;

procedure TSceneQualityPanel.IndicateShot(Active,Pending,Waiting:Integer;AutoCuts,PeopleShown:Boolean);
begin
  if (FVisibleShot=Active) and (FPendingShot=Pending) and (FNextShot=Waiting) and
     (FShotsAuto=AutoCuts) and (FPeopleShown=PeopleShown) then Exit;
  FShotsAuto:=AutoCuts;FPeopleShown:=PeopleShown;
  FVisibleShot:=Active;FPendingShot:=Pending;FNextShot:=Waiting;
  if FShowingShots then RefreshShots;
end;

procedure TSceneQualityPanel.ChangePage(Shots:Boolean);
begin
  if FShowingShots=Shots then Exit;
  FShowingShots:=Shots;FAutoCuts.Exists:=Shots;
  FScroll.Exists:=not Shots;FShots.Exists:=Shots;
  if Shots then begin
    BindUiText(FTitle,'Camera shots');BindUiText(FShotButton,'Graphics');
    RefreshShots;
  end else begin
    BindUiText(FTitle,'Scene detail');BindUiText(FShotButton,'Angles');
  end;
  Arrange;
  if Shots then FShots.Scroll:=0;
end;

procedure TSceneQualityPanel.ToggleAutoClick(Sender:TObject);
begin
  if Assigned(OnToggleAuto) then OnToggleAuto(Self);
end;

procedure TSceneQualityPanel.ShotPageClick(Sender:TObject);
begin
  ChangePage(not FShowingShots);
end;

procedure TSceneQualityPanel.Dismiss;
begin
  if FExpanded then ToggleClick(Self);
end;

procedure TSceneQualityPanel.AttachAdvanced(Control,Diagnostics:TCastleUserInterface);
begin
  FAdvanced:=Control;FDiagnosticPanel:=Diagnostics;
  FContent.InsertFront(Control);Control.Exists:=False;Arrange;
end;

function TSceneQualityPanel.AddTool(Glyph:TSceneGlyph;const ControlName,Title:string;Click:TNotifyEvent;
  Section:TSceneToolSection):TQualityTile;
begin
  Result:=TQualityTile.Create(Self);
  Result.InitializeTool(Glyph,ControlName,Title);Result.OnClick:=Click;
  SetLength(FTools,Length(FTools)+1);FTools[High(FTools)]:=Result;
  if Section=stsMain then FContent.InsertFront(Result) else FAdvanced.InsertFront(Result);
  Arrange;
end;

procedure TSceneQualityPanel.PanelPress(const Sender:TCastleUserInterface;
  const Event:TInputPressRelease;var Handled:Boolean);
begin Handled:=Handled or(Event.EventType in[itMouseButton,itMouseWheel])end;
procedure TSceneQualityPanel.PanelMotion(const Sender:TCastleUserInterface;
  const Event:TInputMotion;var Handled:Boolean);
begin Handled:=True end;

procedure TSceneQualityPanel.ToggleClick(Sender:TObject);
begin
  FExpanded:=not FExpanded;FPanel.Exists:=FExpanded;
  if not FExpanded then ChangePage(False);
  Arrange;
  if Assigned(OnLayoutChanged)then OnLayoutChanged(Self);
end;

procedure TSceneQualityPanel.AdvancedClick(Sender:TObject);
begin
  FAdvancedOpen:=not FAdvancedOpen;Arrange;
  { On a short display the new controls can be entirely below the fold. }
  if FAdvancedOpen then FScroll.Scroll:=-FAdvancedButton.Translation.Y
  else FScroll.Scroll:=0;
end;

procedure TSceneQualityPanel.TileClick(Sender:TObject);
var B:TQualityTile;V:Integer;
begin
  B:=TQualityTile(Sender);V:=B.Level;
  repeat V:=(V+4) mod 5 until V in AvailableLevels(B.Element);
  B.SetLevel(V);
  if Assigned(OnQualityChange)then OnQualityChange(B.Element,B.Level);
end;

procedure TSceneQualityPanel.SetLevel(Element:TSceneElement;Value:Integer);
begin FTiles[Element].SetLevel(Value)end;
function TSceneQualityPanel.Level(Element:TSceneElement):Integer;
begin Result:=FTiles[Element].Level end;

procedure TSceneQualityPanel.Place(ViewWidth,ViewHeight,ALeft,ATop,ButtonWidth,ButtonHeight,HudBottom:Single);
begin
  if(FViewWidth=ViewWidth)and(FViewHeight=ViewHeight)and(FLeft=ALeft)and(FTop=ATop)and
    (FButtonWidth=ButtonWidth)and(FButtonHeight=ButtonHeight)and(FHudBottom=HudBottom)then Exit;
  FHudBottom:=HudBottom;
  FViewWidth:=ViewWidth;FViewHeight:=ViewHeight;FLeft:=ALeft;FTop:=ATop;
  FButtonWidth:=ButtonWidth;FButtonHeight:=ButtonHeight;Arrange;
end;

procedure TSceneQualityPanel.Arrange;
const Header=44;Footer=40;
var Cols,Rows,I,N,ToolCols,MainCols:Integer;
  W,H,X,Y,Tile,TileHeight,GridHeight,MaxH,Offset,Gap,ShotHeader:Single;
  BesideButton:Boolean;E:TSceneElement;

  procedure PlaceTile(Button:TQualityTile);
  begin
    if not Button.Exists then Exit;
    Button.Width:=Tile;Button.Height:=TileHeight;
    Button.Anchor(hpLeft,(N mod Cols)*(Tile+Gap));
    Button.Anchor(vpTop,-Offset-(N div Cols)*(TileHeight+Gap));Inc(N);
  end;

begin
  if FViewWidth<=0 then Exit;
  Gap:=6;ShotHeader:=Header;
  FToggle.Width:=FButtonWidth;FToggle.Height:=FButtonHeight;FToggle.FontSize:=12;
  FToggle.Anchor(hpLeft,FLeft);FToggle.Anchor(vpTop,-FTop);
  { Keep the time, season and the two art styles together. No orphan car
    tile when a fourth style control appears in the first row. }
  W:=Min(412,Min(Max(313,0.405*FViewWidth),Max(180,FViewWidth-2*FLeft)));
  ToolCols:=2;
  if W>=398 then ToolCols:=4;
  MainCols:=Max(2,Min(3,Floor((W-22)/94)));
  X:=FLeft;Y:=FTop+FButtonHeight+Gap;
  BesideButton:=FLeft+FButtonWidth+8+W<=FViewWidth;
  MaxH:=FViewHeight-Y-12;
  if BesideButton then MaxH:=MaxH+FButtonHeight;
  MaxH:=Max(120,MaxH);
  { Preserve label width. Shorten only the icons to fit three rows between
    the metrics and the replay bar. Smaller viewports retain scrolling. }
  Cols:=ToolCols;
  Tile:=(W-22-(Cols-1)*Gap)/Cols;
  TileHeight:=Min(93,Max(66,Floor((MaxH-Header-Footer)/(4 div ToolCols+6 div MainCols))-Gap));
  N:=0;Offset:=0;
  for I:=0 to High(FTools) do if FTools[I].Parent=FContent then PlaceTile(FTools[I]);
  Offset:=((N+Cols-1) div Cols)*(TileHeight+Gap);
  N:=0;Cols:=MainCols;
  Tile:=(W-22-(Cols-1)*Gap)/Cols;
  for E:=Low(E) to High(E) do PlaceTile(FTiles[E]);
  Rows:=(N+Cols-1) div Cols;
  GridHeight:=Offset+Rows*(TileHeight+Gap);H:=Header+GridHeight+Footer;
  Offset:=0;
  if FAdvanced<>nil then begin
    N:=0;
    for I:=0 to High(FTools) do if FTools[I].Parent=FAdvanced then PlaceTile(FTools[I]);
    FAdvanced.Width:=W-22;FAdvanced.Height:=((N+Cols-1) div Cols)*(TileHeight+Gap);
    if FDiagnosticPanel<>nil then begin
      FDiagnosticPanel.Anchor(hpLeft,0);FDiagnosticPanel.Anchor(vpTop,-FAdvanced.Height);
      FAdvanced.Height:=FAdvanced.Height+FDiagnosticPanel.Height;
    end;
    if FAdvancedOpen then H:=H+FAdvanced.Height+6;
  end;
  FContent.Width:=W-22;FContent.Height:=H-Header;
  if FShotButton.Exists then begin
    FTitle.Exists:=(W>=268) and (not FShowingShots or (W>=390));
    FShotButton.Width:=Min(94,Max(55,Floor((W-60)*0.43)));
    FAutoCuts.Width:=W-60-FShotButton.Width;
    if FTitle.Exists then FAutoCuts.Width:=Min(118,FAutoCuts.Width);
    FAutoCuts.Anchor(hpRight,-52-FShotButton.Width);
    if W<266 then FAutoCuts.FontSize:=9 else FAutoCuts.FontSize:=12;
    if (W<350) or (FShowingShots and (W<406)) then FTitle.FontSize:=13 else FTitle.FontSize:=16;
  end;
  if FShowingShots then begin
    { The replay bar uses the bottom of a short screen. When docked
      beside the buttons, use the space up to the actual sensor strip.
      Keep large tap targets and the scroll area on still smaller screens. }
    if BesideButton and (FHudBottom>0) and (MaxH<295) then
      MaxH:=Max(MaxH,Min(295,FViewHeight-FHudBottom-18));
    if MaxH<269 then begin Gap:=4;ShotHeader:=40 end;
    FShots.Anchor(vpTop,-ShotHeader);
    N:=0;Cols:=MainCols;Offset:=0;
    Tile:=(W-22-(Cols-1)*Gap)/Cols;
    Rows:=(Length(FShotTiles)+Cols-1) div Cols;
    TileHeight:=Min(107,Max(46,Floor((MaxH-ShotHeader-6+Gap)/Max(Rows,1))-Gap));
    for I:=0 to High(FShotTiles) do begin
      FShotTiles[I].ShortShot(TileHeight<68);PlaceTile(FShotTiles[I]);
    end;
    FShots.ScrollArea.Width:=W-22;
    FShots.ScrollArea.Height:=Rows*(TileHeight+Gap)-Gap;
    H:=ShotHeader+FShots.ScrollArea.Height+6;
  end;
  H:=Min(H,MaxH);
  if Y+H>FViewHeight-12 then begin
    Y:=Max(12,FViewHeight-H-12);
    if BesideButton then X:=FLeft+FButtonWidth+8;
  end;
  FPanel.Width:=W;FPanel.Height:=H;FPanel.Anchor(hpLeft,X);FPanel.Anchor(vpTop,-Y);
  FScroll.Width:=W-16;FScroll.Height:=H-Header-8;
  FShots.Width:=FScroll.Width;FShots.Height:=H-ShotHeader-6;
  FAdvancedButton.Width:=W-22;FAdvancedButton.Anchor(hpLeft,0);FAdvancedButton.Anchor(vpTop,-GridHeight);
  if FAdvanced<>nil then begin
    FAdvanced.Exists:=FAdvancedOpen;FAdvanced.Anchor(hpLeft,0);FAdvanced.Anchor(vpTop,-GridHeight-34);
  end;
end;
end.
