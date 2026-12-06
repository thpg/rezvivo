unit CharacterRenderView;
{$mode objfpc}{$H+}
interface
uses CastleRenderOptions;

type
  { Small view history, separate from the immutable geometry and simulation.
    Each published packet has its own pose inputs and view state. }
  TCharacterRenderView = class
  public
    procedure CapturePose(Source: TObject); virtual; abstract;
    procedure InheritHistory(Previous: TCharacterRenderView); virtual;
    procedure ApplyFeedback(Source: TObject); virtual;
    function RenderValue: TObject; virtual;
    procedure PrepareRender(const Options: TCastleRenderOptions); virtual;
  end;
  TCharacterRenderViewClass = class of TCharacterRenderView;

implementation
function TCharacterRenderView.RenderValue: TObject;
begin Result:=Self end;
procedure TCharacterRenderView.PrepareRender(const Options: TCastleRenderOptions);
begin end;
procedure TCharacterRenderView.InheritHistory(Previous: TCharacterRenderView);
begin end;
procedure TCharacterRenderView.ApplyFeedback(Source: TObject);
begin end;
end.
