unit CharacterGpuProgramPreparation;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses RiderTripo;

type
  TCharacterProgramPreparation = record
  private
    FCharacter:TCharacterInstance;
    FStage:Integer;
    FSource:AnsiString;
  public
    function Advance(Character:TCharacterInstance;Wait:Boolean=False):Boolean;
    procedure Reset;
    function StageName:String;
  end;

{ Preparation only, with a current GL context. Does not create actors, advance
  animation, dispatch compute, change a pose or read anything back from GPU. }
procedure PrepareCharacterGpuPrograms(Character: TCharacterInstance);

implementation

uses CastleTimeUtils, AvatarGaitCompute, AvatarGaitComputeGL, CharacterGpuPoseBinding,
  CharacterPoseComputePost, CastleComputeProgramCache, RiderHairComputeGL,
  CharacterMotionComputeGL, CastleInstanceMatrixCompute, CastleInstanceParameterCompute;

procedure TCharacterProgramPreparation.Reset;
begin
  FCharacter:=nil;
  FSource:='';
  FStage:=0;
end;

function TCharacterProgramPreparation.StageName:String;
const Names:array[0..7] of String=('gait','pose scatter','pose correctives','hair',
  'body motion','instance matrices','instance parameters','ready');
begin
  Result:=Names[FStage];
end;

function TCharacterProgramPreparation.Advance(Character:TCharacterInstance; Wait:Boolean):Boolean;
var Reason,Psd:String;PsdCount:Integer;Ready:Boolean;
  Started:TTimerResult;
  Matrices: TInstanceMatrixCompute;
  Parameters: TInstanceParameterCompute;
begin
  if Character<>FCharacter then begin Reset;FCharacter:=Character end;
  if (Character=nil) or (FStage=7) then Exit(True);
  if (FStage=0) and not TAvatarGaitComputeGL.Supported(Reason) then begin
    FStage:=7;Exit(True);
  end;
  Started:=Timer;
  repeat
    Ready:=False;
    case FStage of
      0..2:begin
        if FSource='' then
          case FStage of
            0:FSource:=AvatarGaitComputeShaderSource;
            1:FSource:=CharacterPoseScatterShaderSource;
            2:begin
              Psd:=Character.Correctives.ComputeWeightsSource(PsdCount);
              FSource:=CharacterPosePostShaderSource(Psd);
            end;
          end;
        if Wait then Ready:=AcquireComputeProgram(FSource,StageName)<>0
        else Ready:=PrepareComputeProgram(FSource,StageName);
      end;
      3:Ready:=PrepareHairGpuProgram(Wait);
      4:Ready:=PrepareMotionGpuProgram(Wait);
      5:begin
        Matrices:=TInstanceMatrixCompute.Create;
        try Ready:=Matrices.PrepareProgram(Wait) finally Matrices.Free end;
      end;
      6:begin
        Parameters:=TInstanceParameterCompute.Create;
        try Ready:=Parameters.PrepareProgram(Wait) finally Parameters.Free end;
      end;
    end;
    if Ready then begin Inc(FStage);FSource:='' end;
  until not Ready or (FStage=7) or (TimerSeconds(Timer,Started)>=0.004);
  Result:=FStage=7;
end;

procedure PrepareCharacterGpuPrograms(Character:TCharacterInstance);
var Preparation:TCharacterProgramPreparation;
begin
  Preparation.Reset;
  while not Preparation.Advance(Character,True) do ;
end;

end.
