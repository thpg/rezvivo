unit GameVideoClock;
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
interface

const VideoFramesPerSecond = 30;
      VideoFrameSeconds = 1.0 / VideoFramesPerSecond;

type
  { Exactly one simulation step per saved frame. Rendering and disk I/O may take
    arbitrarily long. Extra updates wait; extra renders cannot duplicate frames. }
  TOfflineVideoClock = record
  private
    FRedrawRequested: Boolean;
    FRedraws: Byte;
  public
    Active, Pending: Boolean;
    Frames: Int64;
    procedure Start;
    procedure Stop;
    function BeginFrame: Single;
    { Allow a future-frame job to publish on a later render of the same
      simulation step. Never block the render thread or stall the encoder. }
    procedure RequestRedraw;
    function TakeRedrawRequest: Boolean;
    procedure FrameSaved;
    function Seconds: Double;
  end;

var OfflineVideoClock: TOfflineVideoClock;

implementation

procedure TOfflineVideoClock.Start;
begin
  Active:=True; Pending:=False; Frames:=0;
  FRedraws:=0; FRedrawRequested:=False;
end;
procedure TOfflineVideoClock.Stop;
begin Active:=False; Pending:=False; FRedrawRequested:=False end;
function TOfflineVideoClock.BeginFrame: Single;
begin
  Result:=0;
  if not Active or Pending then Exit;
  Pending:=True; FRedraws:=0;
  Result:=VideoFrameSeconds;
end;
procedure TOfflineVideoClock.RequestRedraw;
begin
  if Pending then FRedrawRequested:=True;
end;
function TOfflineVideoClock.TakeRedrawRequest: Boolean;
const MaxRedraws = 2;
begin
  Result:=Pending and FRedrawRequested and (FRedraws<MaxRedraws);
  FRedrawRequested:=False;
  if Result then Inc(FRedraws);
end;
procedure TOfflineVideoClock.FrameSaved;
begin
  if not Active or not Pending then Exit;
  Inc(Frames); Pending:=False; FRedrawRequested:=False;
end;
function TOfflineVideoClock.Seconds: Double;
begin Result:=(Frames+Ord(Pending))/VideoFramesPerSecond end;
end.
