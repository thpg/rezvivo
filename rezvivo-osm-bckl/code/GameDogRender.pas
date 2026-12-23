unit GameDogRender;

{$mode objfpc}{$H+}

interface

uses CastleVectors, RiderFrameWorkers, GameDogModels, GameDogBatch, GameDogShadow;

type
  { One bounded job for the visible pack. FBatch owns the published
    arrays. Only the worker touches FGeometry until TryTake succeeds. }
  TDogFramePipeline = class
  private
    FTask: TRiderFrameTask;
    FGeometry: TDogGeometry;
    FModels: TDogCatalogue;
    FBatch: TDogBatch;
    FSubmitted,FPresented: TDogViews;
    FShadows: array[0..DogCapacity-1] of TDogShadow;
    FEpoch,FSubmittedEpoch: Cardinal;
    FPublished,FDropped,FTriangles: Integer;
    procedure Calculate;
    procedure Cull(const Current: TDogViews);
    procedure Publish(const Current: TDogViews);
  public
    constructor Create(Models: TDogCatalogue; Batch: TDogBatch);
    destructor Destroy; override;
    procedure Invalidate;
    procedure ReadShadow(Index: Integer; out Pose: TDogShadow);
    procedure Present(const Views: TDogViews; Frame: QWord);
    function IsCurrent(const Views: TDogViews): Boolean;
    property Published: Integer read FPublished;
    property Dropped: Integer read FDropped;
    property Triangles: Integer read FTriangles;
    property LastView: TDogViews read FPresented;
  end;

implementation

uses SysUtils;

function SameDog(const A,B: TDogView): Boolean; inline;
begin
  Result:=(A.Serial=B.Serial) and (A.OnLead=B.OnLead) and (A.Breed=B.Breed) and
    ((A.Position-B.Position).LengthSqr<=4.0);
end;

function SameActors(const A,B: TDogViews): Boolean;
var I: Integer;
begin
  if A.Count<>B.Count then Exit(False);
  for I:=0 to A.Count-1 do
    if not SameDog(A.Items[I],B.Items[I]) then Exit(False);
  Result:=True;
end;

function SameFrame(const A,B: TDogViews): Boolean;
var I: Integer;
begin
  if not SameActors(A,B) then Exit(False);
  for I:=0 to A.Count-1 do
    if (A.Items[I].Detail<>B.Items[I].Detail) or
       (A.Items[I].Motion.Clock<>B.Items[I].Motion.Clock) or
       ((A.Items[I].Position-B.Items[I].Position).LengthSqr>1e-8) or
       ((A.Items[I].Forward-B.Items[I].Forward).LengthSqr>1e-8) or
       ((A.Items[I].Hand-B.Items[I].Hand).LengthSqr>1e-8) or
       (A.Items[I].OnLead and ((A.Items[I].Guide.Angle<>B.Items[I].Guide.Angle) or
         ((A.Items[I].Guide.Origin-B.Items[I].Guide.Origin).LengthSqr>1e-8) or
         ((A.Items[I].Guide.Forward-B.Items[I].Guide.Forward).LengthSqr>1e-8))) then Exit(False);
  Result:=True;
end;

constructor TDogFramePipeline.Create(Models: TDogCatalogue; Batch: TDogBatch);
begin
  inherited Create;
  PrepareFrameWorkers;
  FModels:=Models;
  FBatch:=Batch;
  FTask:=TRiderFrameTask.Create;
  FGeometry:=TDogGeometry.Create;
end;

destructor TDogFramePipeline.Destroy;
begin
  FTask.Free;
  FGeometry.Free;
  inherited;
end;

procedure TDogFramePipeline.Invalidate;
begin
  Inc(FEpoch);
  FPresented.Count:=0;
  FTriangles:=0;
  FBatch.Visible:=False;
end;

procedure TDogFramePipeline.Calculate;
begin
  FGeometry.Build(FModels,FSubmitted);
end;

procedure TDogFramePipeline.ReadShadow(Index: Integer; out Pose: TDogShadow);
begin
  Assert((Index>=0) and (Index<FPresented.Count));
  Pose:=FShadows[Index];
end;

procedure TDogFramePipeline.Publish(const Current: TDogViews);
var I: Integer;
begin
  FGeometry.PinHands(FSubmitted,Current);
  FBatch.Publish(FGeometry);
  FPresented:=FSubmitted;
  for I:=0 to FPresented.Count-1 do begin
    FPresented.Items[I].Hand:=Current.Items[I].Hand;
    FShadows[I]:=FGeometry.Shadows[I];
  end;
  FTriangles:=FGeometry.TriangleCount;
  Inc(FPublished);
end;

procedure TDogFramePipeline.Cull(const Current: TDogViews);
var I,J,OldCount,Keep,N: Integer;
begin
  { Different actors can share a serial when one is on a lead. Their
    positions in the visible list can change on either side of the
    frustum. Never blank a still-visible dog while a job is pending. }
  OldCount:=FPresented.Count;
  N:=0;
  Keep:=0;
  for I:=0 to OldCount-1 do
    for J:=0 to Current.Count-1 do
      if SameDog(FPresented.Items[I],Current.Items[J]) then begin
        Keep:=Keep or (1 shl I);
        if I<>N then begin
          FPresented.Items[N]:=FPresented.Items[I];
          FShadows[N]:=FShadows[I];
        end;
        Inc(N);
        Break;
      end;
  if N=OldCount then Exit;
  if N=0 then begin Invalidate; Exit end;
  FTriangles:=FBatch.Retain(OldCount,Keep);
  FPresented.Count:=N;
end;

function TDogFramePipeline.IsCurrent(const Views: TDogViews): Boolean;
begin
  Result:=SameFrame(FPresented,Views);
end;

procedure TDogFramePipeline.Present(const Views: TDogViews; Frame: QWord);
begin
  if FTask.Pending and FTask.TryTake(Frame) then
  begin
    if FTask.Failed or (FSubmittedEpoch<>FEpoch) or not SameActors(FSubmitted,Views) then
    begin
      Inc(FDropped);
      RejectFrameResult;
    end else Publish(Views);
  end;
  if FPresented.Count>0 then Cull(Views);
  if (Views.Count=0) or FTask.Pending or IsCurrent(Views) then Exit;
  FSubmitted:=Views;
  FSubmittedEpoch:=FEpoch;
  if FutureFramesEnabled then
  begin
    { Busy pool: keep the previous drawing. Never finish a queued job
      synchronously during a ride. }
    FTask.TrySubmit(fwSpectator,Frame,@Calculate);
  end else begin
    { Editor and explicit single-thread diagnostics only. }
    Calculate;
    Publish(Views);
  end;
end;

end.
