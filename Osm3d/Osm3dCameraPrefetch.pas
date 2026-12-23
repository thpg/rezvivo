unit Osm3dCameraPrefetch;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
const
  CameraPrefetchLeadSeconds = 5.0;
  CameraPrefetchTravelSeconds = 5.0;
  CameraPrefetchMaxViews = 22;
  CameraPrefetchViewCount = 11; { half-second samples over five seconds }
type
  TCameraPrefetchView = record
    Position, Direction, Up: TVector3;
  end;
  { A numeric request, not a second camera/render. The samples cover
    the cut and five seconds of subsequent travel. Consumers keep the live
    view authoritative and use their existing worker/upload budgets. }
  TCameraPrefetchRequest = record
    Owner: PtrUInt;
    Serial: QWord;
    SecondsToCut: Single;
    PlannedCut: Boolean;
    HasFollow, FollowOnly: Boolean;
    { A pending change between the two rear tracking heights can keep
      the live distant background. This never grants follow coverage. }
    RearLiftTransition: Boolean;
    Projection:TMatrix4;
    Views, FollowViews: array[0..CameraPrefetchViewCount-1] of TCameraPrefetchView;
  end;
  TCameraPrefetchKind = (cpTrees, cpGrass, cpTiles, cpResources);
  TCameraPrefetchWork = record
    Queued, Completed, Reused: QWord;
  end;
  TCameraPrefetchStats = array[TCameraPrefetchKind] of TCameraPrefetchWork;
  TCameraPrefetchPrepare = function(const Request:TCameraPrefetchRequest;out FollowReady:Boolean):Boolean of object;
  TCameraPrefetchSegment=record
    Origin,Delta:TVector3;
    InvLengthSquared:Single;
  end;
  TCameraPrefetchPath=record
    Count:Integer;
    Segments:array[0..CameraPrefetchMaxViews-3]of TCameraPrefetchSegment;
    Minimum,Maximum:TVector3;
  end;
{ The primary and live tracking paths must stay together at every sample. }
function CameraRiseTracksFollow(const Request:TCameraPrefetchRequest;
  const LivePosition,LiveDirection:TVector3):Boolean;
function CameraTileBeyondRise(const Path:TCameraPrefetchPath;
  const CornerA,CornerB:TVector3):Boolean;
{ Build once per planning pass; thousands of trees share these segments. }
function BuildCameraPrefetchPath(const Request:TCameraPrefetchRequest):TCameraPrefetchPath;
function CameraPrefetchPathDistance(const Path:TCameraPrefetchPath;const Position:TVector3):Single;
function CameraPrefetchPathNear(const Path:TCameraPrefetchPath;const Position:TVector3;Radius:Single;IgnoreHeight:Boolean=False):Boolean;
procedure PublishCameraPrefetch(const Request: TCameraPrefetchRequest);
procedure ClearCameraPrefetch(Owner: PtrUInt; KeepFollow:Boolean=False);
function ReadCameraPrefetch(Owner: PtrUInt; out Request: TCameraPrefetchRequest): Boolean;
procedure CountCameraPrefetch(Kind: TCameraPrefetchKind; Queued, Completed, Reused: QWord);
function CameraPrefetchStats: TCameraPrefetchStats;
procedure RegisterCameraPrefetch(const Handler:TCameraPrefetchPrepare);
procedure UnregisterCameraPrefetch(const Handler:TCameraPrefetchPrepare);
{ Called in the GL thread after the live view. Never renders a second world. }
function PrepareCameraPrefetch(Owner:PtrUInt;out FollowReady:Boolean):Boolean;
function CameraPrefetchPendingHandlers:string;
procedure SetCameraPrefetchReady(Owner:PtrUInt;Serial:QWord;Ready:Boolean);
function CameraPrefetchReady(Owner:PtrUInt;Serial:QWord):Boolean;
procedure SetCameraFollowPrefetchReady(Owner:PtrUInt;Serial:QWord;Ready:Boolean);
function CameraFollowPrefetchReady(const Request:TCameraPrefetchRequest):Boolean;
function CameraPrefetchTotalViews(const Request:TCameraPrefetchRequest):Integer;
function CameraPrefetchView(const Request:TCameraPrefetchRequest;Index:Integer):TCameraPrefetchView;
function CameraPrefetchCorridor(const Request:TCameraPrefetchRequest;Follow:Boolean):TCameraPrefetchRequest;
{ Distance to the whole future corridor, not just one future frame. }
function CameraPrefetchDistance(const Request: TCameraPrefetchRequest;
  const Position: TVector3): Single;
implementation
uses SysUtils, Math;
var Current: TCameraPrefetchRequest; PublishedAt: QWord;
    Stats: TCameraPrefetchStats;
    Handlers:array of TCameraPrefetchPrepare;
    ReadySerial:QWord;ReadyOwner:PtrUInt;ReadyValue:Boolean;
    ReadyRequest:TCameraPrefetchRequest;
    PendingHandlers:string;
    FollowValue:Boolean;FollowAt:QWord;FollowRequest:TCameraPrefetchRequest;
function FiniteVector(const V:TVector3):Boolean;
begin
  Result:=not(IsNan(V.X)or IsNan(V.Y)or IsNan(V.Z)or
    IsInfinite(V.X)or IsInfinite(V.Y)or IsInfinite(V.Z));
end;
procedure PublishCameraPrefetch(const Request:TCameraPrefetchRequest);
var I:Integer;V:TCameraPrefetchView;
begin
  if GetEnvironmentVariable('REZVIVO_CAMERA_PREFETCH')='0' then begin
    ClearCameraPrefetch(Request.Owner);Exit;
  end;
  if(Request.Owner=0)or(Request.Serial=0)then Exit;
  for I:=0 to CameraPrefetchTotalViews(Request)-1 do begin
    V:=CameraPrefetchView(Request,I);
    if not FiniteVector(V.Position)or not FiniteVector(V.Direction)then Exit;
  end;
  if FollowValue and(FollowRequest.Owner<>Request.Owner)then FollowValue:=False;
  if(Current.Owner<>Request.Owner)or(Current.Serial<>Request.Serial)then begin
    Stats:=Default(TCameraPrefetchStats);ReadyValue:=False;
  end;
  Current:=Request;PublishedAt:=GetTickCount64;
end;
procedure ClearCameraPrefetch(Owner:PtrUInt;KeepFollow:Boolean);
begin
  if(Owner=0)or(Current.Owner=Owner)then begin
    if KeepFollow and Current.HasFollow then begin
      { Keep retention/pins alive until the ordinary request TTL expires.
        A cancelled cut must not release the reserved return geometry. }
      Current.Views:=Current.FollowViews;Current.PlannedCut:=False;
      Current.SecondsToCut:=0;Current.FollowOnly:=False;Current.RearLiftTransition:=False;
    end else begin Current:=Default(TCameraPrefetchRequest);PublishedAt:=0 end;
    Stats:=Default(TCameraPrefetchStats);
    ReadyValue:=False;ReadySerial:=0;ReadyOwner:=0;
    PendingHandlers:='';
  end;
  if not KeepFollow and((Owner=0)or(FollowRequest.Owner=Owner))then FollowValue:=False;
end;
function ReadCameraPrefetch(Owner:PtrUInt;out Request:TCameraPrefetchRequest):Boolean;
begin
  Result:=(Current.Owner<>0)and((Owner=0)or(Current.Owner=Owner))and
    (GetTickCount64-PublishedAt<=1500);
  if Result then Request:=Current else Request:=Default(TCameraPrefetchRequest);
end;
procedure CountCameraPrefetch(Kind:TCameraPrefetchKind;Queued,Completed,Reused:QWord);
begin
  Inc(Stats[Kind].Queued,Queued);Inc(Stats[Kind].Completed,Completed);
  Inc(Stats[Kind].Reused,Reused);
end;
function CameraPrefetchStats:TCameraPrefetchStats;
begin Result:=Stats end;
procedure RegisterCameraPrefetch(const Handler:TCameraPrefetchPrepare);
var N:Integer;
begin N:=Length(Handlers);SetLength(Handlers,N+1);Handlers[N]:=Handler end;
procedure UnregisterCameraPrefetch(const Handler:TCameraPrefetchPrepare);
var I,J:Integer;
begin
  for I:=High(Handlers)downto 0 do
    if(TMethod(Handlers[I]).Code=TMethod(Handler).Code)and
      (TMethod(Handlers[I]).Data=TMethod(Handler).Data)then begin
      for J:=I to High(Handlers)-1 do Handlers[J]:=Handlers[J+1];
      SetLength(Handlers,Length(Handlers)-1);
    end;
end;
function PrepareCameraPrefetch(Owner:PtrUInt;out FollowReady:Boolean):Boolean;
var R:TCameraPrefetchRequest;I:Integer;HandlerOwner:TObject;F,P:Boolean;
begin
  PendingHandlers:='';FollowReady:=False;
  Result:=False;if not ReadCameraPrefetch(Owner,R)then begin
    PendingHandlers:='stale request';Exit;
  end;
  Result:=True;FollowReady:=R.HasFollow;
  for I:=0 to High(Handlers)do begin
    F:=False;P:=Handlers[I](R,F);FollowReady:=FollowReady and F;
    if not P then begin
      Result:=False;
      if PendingHandlers<>'' then PendingHandlers:=PendingHandlers+', ';
      HandlerOwner:=TObject(TMethod(Handlers[I]).Data);
      if HandlerOwner<>nil then PendingHandlers:=PendingHandlers+HandlerOwner.ClassName
      else PendingHandlers:=PendingHandlers+'handler '+IntToStr(I);
    end;
  end;
end;
function CameraPrefetchPendingHandlers:string;
begin Result:=PendingHandlers end;
procedure SetCameraPrefetchReady(Owner:PtrUInt;Serial:QWord;Ready:Boolean);
begin
  ReadyOwner:=Owner;ReadySerial:=Serial;ReadyValue:=Ready;
  if Ready then ReadyRequest:=Current;
end;
function CameraPrefetchReady(Owner:PtrUInt;Serial:QWord):Boolean;
var I:Integer;
begin
  Result:=(Owner=ReadyOwner)and(Serial=ReadySerial)and ReadyValue and
    (Current.RearLiftTransition=ReadyRequest.RearLiftTransition)and
    (GetTickCount64-PublishedAt<=1500)and
    CompareMem(@Current.Projection,@ReadyRequest.Projection,SizeOf(Current.Projection));
  if Result then for I:=0 to High(Current.Views)do
    if((Current.Views[I].Position-ReadyRequest.Views[I].Position).Length>4)or
      (TVector3.DotProduct(Current.Views[I].Direction,ReadyRequest.Views[I].Direction)<0.99)then Exit(False);
end;
procedure SetCameraFollowPrefetchReady(Owner:PtrUInt;Serial:QWord;Ready:Boolean);
begin
  if not Ready then begin
    if(Owner=0)or(FollowRequest.Owner=Owner)then FollowValue:=False;
    Exit;
  end;
  if(Current.Owner<>Owner)or(Current.Serial<>Serial)or not Current.HasFollow then Exit;
  FollowRequest:=Current;FollowValue:=True;FollowAt:=GetTickCount64;
end;
function CameraFollowPrefetchReady(const Request:TCameraPrefetchRequest):Boolean;
var I:Integer;A,B,D,V:TVector3;T,L:Single;
begin
  Result:=False;
  if not FollowValue or not Request.HasFollow or(Request.Owner<>FollowRequest.Owner)or
    (GetTickCount64-FollowAt>6500)or
    not CompareMem(@Request.Projection,@FollowRequest.Projection,SizeOf(Request.Projection))then Exit;
  { Return entry may advance along the certified corridor. Its newly extended
    tail is not a prerequisite for returning to an already prepared view. }
  for I:=0 to CameraPrefetchViewCount-2 do begin
    A:=FollowRequest.FollowViews[I].Position;B:=FollowRequest.FollowViews[I+1].Position;D:=B-A;
    L:=D.LengthSqr;T:=0;
    if L>0.0001 then T:=EnsureRange(TVector3.DotProduct(Request.FollowViews[0].Position-A,D)/L,0,1);
    V:=FollowRequest.FollowViews[I].Direction*(1-T)+FollowRequest.FollowViews[I+1].Direction*T;
    if(V.LengthSqr>0.0001)and((Request.FollowViews[0].Position-(A+D*T)).Length<=4)and
      (TVector3.DotProduct(Request.FollowViews[0].Direction,V.Normalize)>=0.99)then Exit(True);
  end;
end;
function CameraPrefetchTotalViews(const Request:TCameraPrefetchRequest):Integer;
begin
  Result:=CameraPrefetchViewCount;
  if Request.HasFollow and not Request.FollowOnly then Result:=CameraPrefetchMaxViews;
end;
function CameraPrefetchView(const Request:TCameraPrefetchRequest;Index:Integer):TCameraPrefetchView;
begin
  if Request.FollowOnly then Result:=Request.FollowViews[Index]
  else if Index<CameraPrefetchViewCount then Result:=Request.Views[Index]
  else Result:=Request.FollowViews[Index-CameraPrefetchViewCount];
end;
function CameraPrefetchCorridor(const Request:TCameraPrefetchRequest;Follow:Boolean):TCameraPrefetchRequest;
begin
  Result:=Request;Result.HasFollow:=False;Result.FollowOnly:=False;Result.RearLiftTransition:=False;
  if Follow then Result.Views:=Request.FollowViews;
end;
function CameraRiseTracksFollow(const Request:TCameraPrefetchRequest;
  const LivePosition,LiveDirection:TVector3):Boolean;
var I:Integer;
  function CloseView(const P,D:TVector3;const V:TCameraPrefetchView):Boolean;
  begin
    Result:=((P-V.Position).LengthSqr<=Sqr(4.0)) and
      (TVector3.DotProduct(D,V.Direction)>=0.90);
  end;
begin
  Result:=False;
  if not Request.RearLiftTransition or not Request.PlannedCut or
     (Request.SecondsToCut<>0) or not Request.HasFollow or Request.FollowOnly then Exit;
  if not CloseView(LivePosition,LiveDirection,Request.Views[0]) or
     not CloseView(LivePosition,LiveDirection,Request.FollowViews[0]) then Exit;
  for I:=0 to High(Request.Views) do
    if not CloseView(Request.Views[I].Position,Request.Views[I].Direction,
      Request.FollowViews[I]) then Exit;
  Result:=True;
end;

function CameraTileBeyondRise(const Path:TCameraPrefetchPath;
  const CornerA,CornerB:TVector3):Boolean;
const GuardM=1000.0;
begin
  { Use the rectangular bounds of both five-second paths, including
    intervening segments. A large tile can extend right under the lens
    even though its centre is several kilometres from the rider. }
  Result:=(Path.Count>0) and
    ((Min(CornerA.X,CornerB.X)>Path.Maximum.X+GuardM) or
     (Max(CornerA.X,CornerB.X)<Path.Minimum.X-GuardM) or
     (Min(CornerA.Z,CornerB.Z)>Path.Maximum.Z+GuardM) or
     (Max(CornerA.Z,CornerB.Z)<Path.Minimum.Z-GuardM));
end;

function BuildCameraPrefetchPath(const Request:TCameraPrefetchRequest):TCameraPrefetchPath;
var I,J,K:Integer;A,B:TVector3;L:Single;
begin
  Result:=Default(TCameraPrefetchPath);
  Result.Minimum:=Vector3(MaxSingle,MaxSingle,MaxSingle);
  Result.Maximum:=Vector3(-MaxSingle,-MaxSingle,-MaxSingle);
  for J:=0 to Ord(Request.HasFollow and not Request.FollowOnly)do
    for I:=0 to CameraPrefetchViewCount-2 do begin
      if Request.FollowOnly or(J=1)then begin
        A:=Request.FollowViews[I].Position;B:=Request.FollowViews[I+1].Position;
      end else begin A:=Request.Views[I].Position;B:=Request.Views[I+1].Position end;
      K:=Result.Count;Inc(Result.Count);
      Result.Segments[K].Origin:=A;Result.Segments[K].Delta:=B-A;
      L:=(B-A).LengthSqr;
      if L>0.0001 then Result.Segments[K].InvLengthSquared:=1/L;
      Result.Minimum.X:=Min(Result.Minimum.X,Min(A.X,B.X));
      Result.Minimum.Y:=Min(Result.Minimum.Y,Min(A.Y,B.Y));
      Result.Minimum.Z:=Min(Result.Minimum.Z,Min(A.Z,B.Z));
      Result.Maximum.X:=Max(Result.Maximum.X,Max(A.X,B.X));
      Result.Maximum.Y:=Max(Result.Maximum.Y,Max(A.Y,B.Y));
      Result.Maximum.Z:=Max(Result.Maximum.Z,Max(A.Z,B.Z));
    end;
end;
function CameraPrefetchPathNear(const Path:TCameraPrefetchPath;const Position:TVector3;Radius:Single;IgnoreHeight:Boolean):Boolean;
var X,Y,Z:Single;
begin
  X:=Max(0,Max(Path.Minimum.X-Position.X,Position.X-Path.Maximum.X));
  Y:=Max(0,Max(Path.Minimum.Y-Position.Y,Position.Y-Path.Maximum.Y));
  if IgnoreHeight then Y:=0;
  Z:=Max(0,Max(Path.Minimum.Z-Position.Z,Position.Z-Path.Maximum.Z));
  Result:=X*X+Y*Y+Z*Z<=Radius*Radius;
end;
function CameraPrefetchPathDistance(const Path:TCameraPrefetchPath;const Position:TVector3):Single;
var I:Integer;X,Y,Z,T,D:Single;
begin
  Result:=MaxSingle;
  for I:=0 to Path.Count-1 do with Path.Segments[I]do begin
    X:=Position.X-Origin.X;Y:=Position.Y-Origin.Y;Z:=Position.Z-Origin.Z;
    T:=EnsureRange((X*Delta.X+Y*Delta.Y+Z*Delta.Z)*InvLengthSquared,0,1);
    X:=X-Delta.X*T;Y:=Y-Delta.Y*T;Z:=Z-Delta.Z*T;
    D:=X*X+Y*Y+Z*Z;if D<Result then Result:=D;
  end;
  Result:=Sqrt(Result);
end;
function CameraPrefetchDistance(const Request:TCameraPrefetchRequest;
  const Position:TVector3):Single;
var I,J:Integer;A,D:TVector3;X,Y,Z,T,L:Single;
begin
  Result:=MaxSingle;
  for J:=0 to Ord(Request.HasFollow and not Request.FollowOnly)do
    for I:=0 to CameraPrefetchViewCount-2 do begin
      if Request.FollowOnly or(J=1)then begin
        A:=Request.FollowViews[I].Position;D:=Request.FollowViews[I+1].Position-A;
      end else begin A:=Request.Views[I].Position;D:=Request.Views[I+1].Position-A end;
      X:=Position.X-A.X;Y:=Position.Y-A.Y;Z:=Position.Z-A.Z;T:=0;L:=D.LengthSqr;
      if L>0.0001 then T:=EnsureRange((X*D.X+Y*D.Y+Z*D.Z)/L,0,1);
      X:=X-D.X*T;Y:=Y-D.Y*T;Z:=Z-D.Z*T;
      L:=X*X+Y*Y+Z*Z;if L<Result then Result:=L;
    end;
  Result:=Sqrt(Result);
end;
end.
