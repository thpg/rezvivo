unit CharacterStateExtension;
{$mode objfpc}{$H+}
interface
type
  { An optional activity evaluator belongs to the prepared definition. Its
    mutable numeric state belongs to each actor, just like cloth and gait. }
  TCharacterStateExtension=class
  public
    { Activity is a numeric evaluator input, never a shader/mesh replacement. }
    procedure SetNativePose(Value:Boolean);virtual;
    { Shared evaluators publish one final deformation after all pose, face and
      cloth inputs are ready. This hook must not advance simulation time. }
    procedure SetDeferredPublication(Value:Boolean);virtual;
    function BeginPublication:Boolean;virtual;
    procedure PrepareForPublication;virtual;
    procedure PrepareProfile;virtual;
    procedure CaptureProfile(var State:TObject);virtual;
    procedure RestoreProfile(const State:TObject);virtual;
    procedure CaptureState(var State:TObject);virtual;abstract;
    procedure RestoreState(const State:TObject);virtual;abstract;
  end;
implementation
procedure TCharacterStateExtension.SetDeferredPublication(Value:Boolean);
begin end;
{ True when the native scene transforms were flushed while taking the inputs. }
function TCharacterStateExtension.BeginPublication:Boolean;
begin Result:=False end;
procedure TCharacterStateExtension.PrepareForPublication;
begin end;
procedure TCharacterStateExtension.PrepareProfile;
begin end;
procedure TCharacterStateExtension.CaptureProfile(var State:TObject);
begin end;
procedure TCharacterStateExtension.RestoreProfile(const State:TObject);
begin end;
procedure TCharacterStateExtension.SetNativePose(Value:Boolean);
begin end;
end.
