unit GameDogs;

{$mode objfpc}{$H+}

interface

uses CastleVectors, fpjson, GamePhysicalAgent, GamePath, GameSpectatorBehavior,
  GameRiderVisibility, GameCameraDetails, GameDogModels, GameDogMotion, GameDogBehavior,
  GameDogBatch, GameDogRender, GameDogRoute, Osm3dTravelRoads, Osm3dVergeObjects, GameLocalLightShadows;

type
  TDogHand = function(Owner: Integer; out Hand: TVector3): Boolean of object;
  TDogRoadQuery = function(const Position: TVector3; Radius: Single): TTravelRoads of object;
  TDogLeads = array[0..LeadCount-1] of TDogState;
  TDogSearch = record
    Active, Free: Boolean;
    Age, Width, Clearance, Detour: Single;
    Outer: TVector3;
    Station: TPathPosition;
    Center, Heading: TVector3;
  end;
  TDogReplay = record
    Leads: TDogLeads;
    Loose: TDogState;
    Trail: TDogTrail;
    Search: TDogSearch;
    Meter, NextAt: Single;
    Encounters, Attempts, Rejected, Walkers: Integer;
  end;

  TStreetDogs = class
  private
    FSeed: Cardinal;
    FState: TDogReplay;
    FSurface: TSpectatorSurfaceQuery;
    FViewEnabled: Boolean;
    FCamera: TVector3;
    FView: TRiderVisibilityContext;
    FQuery: TVergeQuery;
    FSurveyArea,FLooseArea: TDogVicinity;
    FWalkArea: array[0..LeadCount-1] of TDogVicinity;
    FModels: TDogCatalogue;
    FRender: TDogFramePipeline;
    FLod: array[0..LeadCount] of TDogDetail;
    function FootQuery(const Dog: TDogState): TSpectatorSurfaceQuery;
    function ContactsFor(const Dog: TDogState; var Area: TDogVicinity;
      var Contacts: TDogContacts): PDogContacts;
    function FindOwner(Owner: Integer): Integer;
    function Surface(const XZ: TVector3; Reference: Single; out P: TVector3): Boolean;
    function FreeRoad(const Roads: TTravelRoads; var Search: TDogSearch): Boolean;
    function NextStation(Avatar: TPhysicalAgent; const Roads: TTravelRoads): Boolean;
    procedure Survey(Avatar: TPhysicalAgent; Query: TDogRoadQuery; const Camera: TVector3; Dt: Single);
    procedure Offer(const Dog: TDogState; Slot: Integer; const Context: TRiderVisibilityContext;
      const Camera: TVector3; Hand: TDogHand; var Views: TDogViews);
  public
    constructor Create(Seed: Cardinal; Batch: TDogBatch);
    destructor Destroy; override;
    procedure Reset;
    procedure Restore(const Replay: TDogReplay);
    procedure Invalidate;
    procedure RemoveOwner(Index: Integer);
    procedure TryCompanion(Owner,Serial: Integer; A: TPhysicalAgent; Footway: Boolean);
    function OwnerWaiting(Index: Integer): Boolean;
    function OnLead(Index: Integer): Boolean; inline;
    procedure UpdateCompanion(Index: Integer; A: TPhysicalAgent; Footway: Boolean; Dt: Single);
    procedure UpdateLoose(Avatar: TPhysicalAgent; const Riders: TSpectatorPassers;
      Query: TDogRoadQuery; const Camera: TVector3; Dt: Single);
    procedure Draw(const Context: TRiderVisibilityContext; const Camera: TVector3;
      Enabled: Boolean; Hand: TDogHand);
    procedure OfferLocalShadows(Shadows: TLocalLightShadows);
    procedure OfferCameraDetails(var Search:TDetailSearch);
    function Diagnostics: TJSONObject;
    property VergeSurface: TSpectatorSurfaceQuery read FSurface write FSurface;
    property Replay: TDogReplay read FState;
    property ObstacleQuery: TVergeQuery read FQuery write FQuery;
  end;

implementation

uses Math, SysUtils, CastleTimeUtils, GameVideoClock, GameDogShadow, Osm3dSnowPrints, Osm3dSceneLighting, Osm3dVehicleData;

constructor TStreetDogs.Create(Seed: Cardinal; Batch: TDogBatch);
begin
  inherited Create;
  FSeed:=Seed;
  FModels:=TDogCatalogue.Create;
  FRender:=TDogFramePipeline.Create(FModels,Batch);
  Reset;
end;

destructor TStreetDogs.Destroy;
begin
  ClearSnowPrints;
  FRender.Free;
  FModels.Free;
  inherited;
end;

procedure TStreetDogs.Invalidate;
begin
  ClearSnowPrints;
  FRender.Invalidate;
end;

procedure TStreetDogs.Reset;
var I: Integer;
begin
  Invalidate;
  FLooseArea:=Default(TDogVicinity);
  FSurveyArea:=Default(TDogVicinity);
  for I:=0 to High(FWalkArea) do FWalkArea[I]:=Default(TDogVicinity);
  FState:=Default(TDogReplay);
  FState.NextAt:=36+DogRoll(FSeed,0,9) mod 73;
end;

procedure TStreetDogs.Restore(const Replay: TDogReplay);
begin
  Reset;
  FState:=Replay;
end;

function TStreetDogs.FindOwner(Owner: Integer): Integer;
var I: Integer;
begin
  for I:=0 to High(FState.Leads) do
    if (FState.Leads[I].Action=daWalking) and (FState.Leads[I].Owner=Owner) then Exit(I);
  Result:=-1;
end;

function TStreetDogs.OnLead(Index: Integer): Boolean;
begin
  Result:=FindOwner(Index)>=0;
end;

function TStreetDogs.OwnerWaiting(Index: Integer): Boolean;
var I: Integer;
begin
  I:=FindOwner(Index);
  Result:=(I>=0) and FState.Leads[I].Blocked;
end;

function TStreetDogs.ContactsFor(const Dog: TDogState; var Area: TDogVicinity;
  var Contacts: TDogContacts): PDogContacts;
var I: Integer;
  procedure Add(const Other: TDogState);
  begin
    if (Other.Action=daAbsent) or (Other.Owner=Dog.Owner) or
       ((Other.Position-Dog.Position).LengthSqr>Sqr(3.0)) then Exit;
    with Contacts.Others[Contacts.Count] do begin
      DogBody(FModels.Models[Other.Breed],Other.Position,Other.Forward,Body);
      OnLead:=Other.Owner>=0;
      if OnLead then Handler:=Other.Guide.Origin;
    end;
    Inc(Contacts.Count);
  end;
begin
  Result:=nil;
  if not FViewEnabled or
     ((Dog.Position-FCamera).LengthSqr>Sqr(DogContactRange+4*Ord(Dog.Blocked))) then Exit;
  { A companion shares the handler's local obstacle list. Only a nearby
    runner needs a separate query. No per-frame tile or mesh traversal. }
  if Dog.Owner<0 then RefreshVicinity(Area,FQuery,Dog.Position);
  Contacts.Nearby:=@Area;
  Contacts.Count:=0;
  for I:=0 to High(FState.Leads) do Add(FState.Leads[I]);
  Add(FState.Loose);
  if (Contacts.Count>0) or (Length(Area.Objects)>0) then Result:=@Contacts;
end;

procedure TStreetDogs.RemoveOwner(Index: Integer);
var I: Integer;
begin
  I:=FindOwner(Index);
  if I>=0 then FState.Leads[I]:=Default(TDogState);
end;

function TStreetDogs.Surface(const XZ: TVector3; Reference: Single; out P: TVector3): Boolean;
var Y: Single; Available: Boolean;
begin
  P:=XZ;
  Result:=Assigned(FSurface) and FSurface(XZ.X,XZ.Z,Reference,True,Y,Available)
    and Available and (Abs(Y-Reference)<0.57);
  if Result then P.Y:=Y;
end;

function WalkingWidth(A: TPhysicalAgent; Footway: Boolean): Single;
var Width,Offset: Single; P,F: TVector3;
begin
  if not Footway then Exit(0.94);
  Width:=A.Path.RoadWidthAt(A.Path.Position);
  P:=A.Path.RoadCenterAt(A.Path.Position);
  F:=A.Path.FollowDirectionXZ(A.Path.Position);
  Offset:=TVector3.DotProduct(A.State.WorldPosition-P,DogRight(F));
  Result:=EnsureRange(Width*0.5-Offset-0.18,0.27,0.94);
end;

function Obstructed(A: TPhysicalAgent; const P,Q: TVector3): Boolean;
var Test: TVector3;
begin
  Test:=Q;
  Result:=Assigned(A.State.PositionConstraint) and
    A.State.PositionConstraint(P,DogHeading(Q-P),Vector3(0.19,0.34,0.36),Test);
end;

function SelectBreed(const State: TDogReplay; Seed: Cardinal; OnLead: Boolean): TDogBreed;
var Seen: set of TDogBreed; I,Choices: Integer;
begin
  Seen:=[];
  Choices:=Ord(High(TDogBreed))+1;
  for I:=0 to High(State.Leads) do
    if State.Leads[I].Action<>daAbsent then Include(Seen,State.Leads[I].Breed);
  if OnLead then begin
    if State.Loose.Action<>daAbsent then Include(Seen,State.Loose.Breed);
  end else Dec(Choices);
  Result:=TDogBreed(Seed mod Cardinal(Choices));
  for I:=1 to Choices do begin
    if not (Result in Seen) then Exit;
    Result:=TDogBreed((Ord(Result)+1) mod Choices);
  end;
end;

procedure TStreetDogs.TryCompanion(Owner,Serial: Integer; A: TPhysicalAgent; Footway: Boolean);
var I: Integer; B: TDogBreed; F,P: TVector3; Dog: TDogState; Width,Gap: Single;
    Contacts: TDogContacts;
begin
  Inc(FState.Walkers);
  if (DogRoll(FSeed,Serial,1) mod 100<69) or OnLead(Owner) then Exit;
  for I:=0 to High(FState.Leads) do if FState.Leads[I].Action=daAbsent then
  begin
    B:=SelectBreed(FState,DogRoll(FSeed,Serial,2),True);
    F:=A.Path.FollowDirectionXZ(A.Path.Position);
    FWalkArea[I].Valid:=False;
    RefreshVicinity(FWalkArea[I],FQuery,A.State.WorldPosition);
    Width:=HandlerClearance(FWalkArea[I],A.State.WorldPosition,F,DogRight(F),WalkingWidth(A,Footway));
    StartCompanion(Dog,Serial,Owner,B,A.State.WorldPosition,F,Width);
    if not DogRouteClear(FWalkArea[I],A.State.WorldPosition,Dog.Position,Gap) then Exit;
    if (ContactsFor(Dog,FWalkArea[I],Contacts)<>nil) and
       not DogStepClear(Contacts,FModels.Models[B],Dog.Position,F,Dog.Position,F) then Exit;
    if not DogRouteClear(FWalkArea[I],Dog.Position-F*0.36,Dog.Position+F*0.48,Gap) then Exit;
    if not Surface(Dog.Position,A.State.WorldPosition.Y,P) or
      Obstructed(A,A.State.WorldPosition,P) then Exit;
    Dog.Position:=P;
    Dog.Height:=P.Y;
    Dog.SamplePoint:=P;
    FState.Leads[I]:=Dog;
    Exit;
  end;
end;

function TStreetDogs.FootQuery(const Dog: TDogState): TSpectatorSurfaceQuery;
begin
  { The route and all four footprints continue on the coarse surface
    when off screen. Reserve edge samples for near, visible feet. }
  Result:=nil;
  if FViewEnabled and ((Dog.Position-FCamera).LengthSqr<Sqr(24+4*Ord(Dog.Footing.Ready))) and
    (not RiderVisibilityEnabled or FView.Visible(Dog.Position,3.8)) then Result:=FSurface;
end;

procedure TStreetDogs.UpdateCompanion(Index: Integer; A: TPhysicalAgent; Footway: Boolean; Dt: Single);
var I: Integer; F,P,Q,Test,V: TVector3; Width,Y,GroundGrade,T,Span: Single;
    Contacts: TDogContacts;
begin
  I:=FindOwner(Index);
  if (I<0) or (Dt<=0) then Exit;
  F:=DogHeading(A.State.ForwardDir);
  P:=A.State.WorldPosition;
  { UpdateOffline has already advanced the walker's visible position
    through the remaining fraction of a physics tick. Use the same XZ
    for the lead, keeping the surface query's original reference height. }
  if Assigned(A.Actor) and Assigned(A.Actor.Transform) then begin
    V:=A.Actor.Transform.Translation;
    P.X:=V.X;
    P.Z:=V.Z;
  end;
  RefreshVicinity(FWalkArea[I],FQuery,P);
  with FState.Leads[I] do begin
    Width:=HandlerClearance(FWalkArea[I],P,F,DogRight(F),WalkingWidth(A,Footway));
    SampleIn:=SampleIn-Dt;
    if SampleIn<=0 then begin
      if (Speed<0.035) and (Abs(A.State.CurrentSpeed)<0.035)
        and (Abs(Motion.TurnRate)<0.12) then SampleIn:=0.39
      else SampleIn:=0.070;
      Test:=P+F*(Offset+0.38)+DogRight(F)*Min(0.78,Width);
      if not Surface(Test,P.Y,Q) or Obstructed(A,P,Test) then
        Escape:=0.50 else Escape:=0;
      if Surface(Position,P.Y,Q) then begin
        { A successive centre sample provides the fallback slope without
          two more height queries in front and beside each dog. }
        V:=Position-SamplePoint;
        Span:=V.X*Forward.X+V.Z*Forward.Z;
        if (Span>0.045) and (Span<0.40) then
          Grade:=Grade+0.65*(EnsureRange((Q.Y-Height)/Span,-0.28,0.28)-Grade)
        else if Span<0 then Grade:=0;
        Height:=Q.Y;
      end else begin
        Height:=P.Y;
        Grade:=0;
      end;
      SamplePoint:=Position;
    end;
    if Escape>0 then Width:=Min(Width,0.30);
    T:=Min(1.0,Dt*23);
    { Project the current position onto the cached plane, then let
      WalkCompanion integrate the distance moved during this step. }
    GroundGrade:=FState.Leads[I].Grade;
    V:=Position-SamplePoint;
    V.Y:=0;
    Y:=Height+GroundGrade*TVector3.DotProduct(V,Forward)
      -CrossGrade*TVector3.DotProduct(V,DogRight(Forward));
    Y:=Position.Y+(Y-Position.Y)*T;
  end;
  WalkCompanion(FState.Leads[I],FModels.Models[FState.Leads[I].Breed],
    P,F,Abs(A.State.CurrentSpeed),Width,Y,GroundGrade,Dt,FootQuery(FState.Leads[I]),
    ContactsFor(FState.Leads[I],FWalkArea[I],Contacts));
end;

function TStreetDogs.FreeRoad(const Roads: TTravelRoads; var Search: TDogSearch): Boolean;
var I: Integer; Best,Score,U: Single; F,P,Q,G: TVector3;
begin
  Result:=False;
  Best:=Sqr(0.53);
  if FState.Trail.Count=0 then Best:=36;
  for I:=0 to High(Roads) do begin
    if Roads[I].Bridge or ((Roads[I].Traffic.Flags and TRAFFIC_TUNNEL)<>0) or
       (Roads[I].Width<1.6) or (Roads[I].Width>11.5) then Continue;
    F:=DogHeading(Roads[I].B-Roads[I].A);
    if TVector3.DotProduct(F,Search.Heading)<0 then F:=-F;
    if TVector3.DotProduct(F,Search.Heading)<0.88 then Continue;
    P:=RoadProjection(Search.Center,Roads[I],U);
    Score:=RoadDistanceSq(Search.Center,P);
    if Score>=Best then Continue;
    Result:=True;
    Q:=P; G:=F;
    Best:=Score;
    Search.Width:=Roads[I].Width;
  end;
  if Result then begin
    Search.Center:=Q;
    Search.Heading:=G;
  end;
end;
function TStreetDogs.NextStation(Avatar: TPhysicalAgent; const Roads: TTravelRoads): Boolean;
var N: Integer; S: ^TDogSearch; F,P,V,Outer,Prev: TVector3;
    Margin,Ref,Gap,OuterGap: Single;
begin
  Result:=False;
  S:=@FState.Search;
  N:=FState.Trail.Count;
  if S^.Free then begin
    if not FreeRoad(Roads,S^) then Exit;
  end else begin
    if (Avatar.Path.PointCount<3) or (S^.Station.Segment>=Avatar.Path.PointCount) then Exit;
    if Avatar.Path.WalledVergeAt(S^.Station) then Exit;
    S^.Center:=Avatar.Path.RoadCenterAt(S^.Station);
    S^.Heading:=Avatar.Path.FollowDirectionXZ(S^.Station);
    S^.Width:=Avatar.Path.RoadWidthAt(S^.Station);
  end;
  if (S^.Width<1.6) or (S^.Width>11.5) then Exit;
  F:=DogRight(S^.Heading)*FState.Trail.Side;
  { Come out of the grass on a shallow diagonal and stay off the
    carriageway. Reserve the outside half metre for passing a group. }
  if N=0 then begin
    Ref:=S^.Center.Y;
    if Abs(Ref-Avatar.State.WorldPosition.Y)>35 then Ref:=Avatar.State.WorldPosition.Y;
    if not Avatar.State.GroundQuery(S^.Center.X,S^.Center.Z,Ref,P.Y) then Exit;
    Ref:=P.Y;
  end else begin
    Prev:=FState.Trail.Points[N-1];
    Ref:=Prev.Y;
  end;
  V:=S^.Center+F*(0.5*S^.Width);
  V.Y:=Ref;
  RefreshVicinity(FSurveyArea,FQuery,V);
  Margin:=DogRunMargin(FSurveyArea,V,S^.Heading,F,N*StationStep);
  if Margin>4.65 then Exit;
  V:=V+F*Margin;
  if not Surface(V,Ref,P) or not Surface(V+F*0.52,P.Y,Outer) or
    (Abs(Outer.Y-P.Y)>0.21) then Exit;
  if N=0 then begin Prev:=P; S^.Outer:=Outer end
  else if Obstructed(Avatar,Prev,P) or Obstructed(Avatar,S^.Outer,Outer) then Exit;
  if not DogRouteClear(FSurveyArea,Prev,P,Gap) or
     not DogRouteClear(FSurveyArea,S^.Outer,Outer,OuterGap) then Exit;
  if not AddDogStation(FState.Trail,P) then Exit;
  S^.Clearance:=Min(S^.Clearance,Min(Gap,OuterGap));
  S^.Detour:=Max(S^.Detour,Margin-DogRunIn(N*StationStep));
  S^.Outer:=Outer;
  FState.Trail.CrossGrade[N]:=EnsureRange((Outer.Y-P.Y)/0.52,-0.28,0.28);
  if S^.Free then S^.Center:=S^.Center+S^.Heading*StationStep
  else Avatar.Path.AdvanceFollow(S^.Station,StationStep);
  Result:=True;
end;

procedure TStreetDogs.Survey(Avatar: TPhysicalAgent; Query: TDogRoadQuery;
  const Camera: TVector3; Dt: Single);
const MinSamples = 24;
var N,I,Side: Integer; S: ^TDogSearch; Roads: TTravelRoads;
    P: TVector3; Ahead: Single; B: TDogBreed;
begin
  if not Assigned(FSurface) or not Assigned(Avatar.State.GroundQuery) then Exit;
  S:=@FState.Search;
  if not S^.Active then begin
    if (FState.Meter<FState.NextAt) or (Abs(Avatar.State.CurrentSpeed)<1) then Exit;
    if Avatar.State.FreeTravel then begin
      if not Assigned(Query) then Exit;
    end else if Avatar.Path.PointCount<3 then Exit;
    Inc(FState.Attempts);
    FState.NextAt:=FState.Meter+19+DogRoll(FSeed,FState.Attempts,5) mod 14;
    FState.Trail:=Default(TDogTrail);
    Side:=1;
    { Prefer the outside of the rider's lane. On a failed survey
      try the other side without forcing every dog across the road. }
    if (FState.Attempts mod 3=2) then Side:=-1;
    FState.Trail.Side:=Side;
    S^:=Default(TDogSearch);
    S^.Clearance:=1000;
    FSurveyArea.Valid:=False;
    S^.Active:=True;
    S^.Free:=Avatar.State.FreeTravel;
    Ahead:=95+DogRoll(FSeed,FState.Attempts,4) mod 22;
    if S^.Free then begin
      S^.Heading:=DogHeading(Avatar.State.ForwardDir);
      S^.Center:=Avatar.State.WorldPosition+S^.Heading*Ahead;
    end else begin
      S^.Station:=Avatar.Path.Position;
      Avatar.Path.AdvanceFollow(S^.Station,Ahead);
    end;
  end;
  if S^.Free<>Avatar.State.FreeTravel then begin S^.Active:=False;Exit end;
  if S^.Free then begin
    if not Assigned(Query) then begin S^.Active:=False;Exit end;
    Roads:=Query(S^.Center,10);
  end;
  S^.Age:=S^.Age+Dt;
  for I:=1 to 3 do begin
    if (FState.Trail.Count>=TrailSamples) or (S^.Age>2.7) or not NextStation(Avatar,Roads) then
    begin
      N:=FState.Trail.Count;
      S^.Active:=False;
      P:=FState.Trail.Points[0];
      if (N<MinSamples) or ((P-Avatar.State.WorldPosition).LengthSqr<Sqr(52)) or
        ((P-Avatar.State.WorldPosition).LengthSqr>Sqr(142)) or ((P-Camera).LengthSqr<Sqr(65)) then begin
        Inc(FState.Rejected);
        Exit;
      end;
      Inc(FState.Encounters);
      { The smaller, shorter-striding breed usually walks on a lead. }
      B:=SelectBreed(FState,DogRoll(FSeed,FState.Encounters,6),False);
      StartLooseDog(FState.Loose,FState.Encounters,B,FState.Trail,
        4.65+0.01*(DogRoll(FSeed,FState.Encounters,7) mod 325));
      FState.NextAt:=FState.Meter+695+DogRoll(FSeed,FState.Encounters,8) mod 776;
      Exit;
    end;
  end;
end;

procedure TStreetDogs.UpdateLoose(Avatar: TPhysicalAgent; const Riders: TSpectatorPassers;
  Query: TDogRoadQuery; const Camera: TVector3; Dt: Single);
var N,I: Integer; P: TVector3; Probe: TSpectatorSurfaceQuery;
    Contacts: TDogContacts;
begin
  if (Avatar=nil) or (Dt<=0) then Exit;
  FCamera:=Camera;
  Dt:=Min(Dt,0.50);
  { A dismount removes this target from the passers. Finish any
    pursuit already in view, including the return along the verge. }
  if not Avatar.State.Walking then
    FState.Meter:=FState.Meter+Min(40,Abs(Avatar.State.CurrentSpeed))*Dt;
  if FState.Loose.Action=daAbsent then begin
    if not Avatar.State.Walking then Survey(Avatar,Query,Camera,Dt);
    Exit;
  end;
  P:=FState.Loose.Position;
  if ((Avatar.State.WorldPosition-P).LengthSqr>Sqr(215)) and
    ((Camera-P).LengthSqr>Sqr(140)) then begin
    FState.Loose:=Default(TDogState);
    Exit;
  end;
  Probe:=FootQuery(FState.Loose);
  N:=Max(1,Ceil(Dt*40));
  for I:=1 to N do
    StepLooseDog(FState.Loose,FModels.Models[FState.Loose.Breed],FState.Trail,Riders,Dt/N,Probe,
      ContactsFor(FState.Loose,FLooseArea,Contacts));
end;

procedure TStreetDogs.Offer(const Dog: TDogState; Slot: Integer; const Context: TRiderVisibilityContext;
  const Camera: TVector3; Hand: TDogHand; var Views: TDogViews);
var Dist: Single; V: ^TDogView; P: TVector3;
begin
  if Dog.Action=daAbsent then Exit;
  Dist:=(Camera-Dog.Position).Length;
  if (Dist>124) or (RiderVisibilityEnabled and not Context.Visible(Dog.Position,1.3)) then Exit;
  if Dog.Action=daWalking then begin
    if not Assigned(Hand) or not Hand(Dog.Owner,P) then Exit;
  end else P:=TVector3.Zero;
  V:=@Views.Items[Views.Count];
  Inc(Views.Count);
  V^.OnLead:=Dog.Action=daWalking;
  V^.Hand:=P;
  V^.Guide:=Dog.Guide;
  V^.Serial:=Dog.Serial;
  V^.Position:=Dog.Position;
  V^.Forward:=Dog.Forward;
  V^.Breed:=Dog.Breed;
  V^.Motion:=Dog.Motion;
  if Dist<12+2*Ord(FLod[Slot]=ddNear) then V^.Detail:=ddNear
  else if Dist<DogContactRange+4*Ord(FLod[Slot]=ddMedium) then V^.Detail:=ddMedium
  else V^.Detail:=ddFar;
  FLod[Slot]:=V^.Detail;
end;

procedure TStreetDogs.Draw(const Context: TRiderVisibilityContext; const Camera: TVector3;
  Enabled: Boolean; Hand: TDogHand);
var Views: TDogViews; I: Integer; Prints:TSnowPrintList;
  procedure Trace(const Dog: TDogState);
  var J:Integer; R:Single;
  begin
    if (Dog.Action=daAbsent) or (Dog.MarkCount=0) then Exit;
    R:=0.012+FModels.Models[Dog.Breed].Withers*0.047;
    for J:=0 to Dog.MarkCount-1 do Prints.Offer(Dog.Marks[J],R);
  end;
begin
  FViewEnabled:=Enabled;
  FCamera:=Camera;
  FView:=Context;
  Prints.BeginFrame(Camera);
  if Enabled and (WorldSnowCover>0.05) then begin
    for I:=0 to High(FState.Leads) do Trace(FState.Leads[I]);
    Trace(FState.Loose);
  end;
  Prints.Publish;
  Views:=Default(TDogViews);
  if Enabled then begin
    for I:=0 to High(FState.Leads) do
      Offer(FState.Leads[I],I,Context,Camera,Hand,Views);
    Offer(FState.Loose,LeadCount,Context,Camera,nil,Views);
  end;
  FRender.Present(Views,TFramesPerSecond.RenderFrameId);
  { Offline recording has a fixed time step. A previously published pose
    would otherwise move twice on the next captured frame. }
  if OfflineVideoClock.Pending and not FRender.IsCurrent(Views) then
    OfflineVideoClock.RequestRedraw;
end;

procedure TStreetDogs.OfferCameraDetails(var Search:TDetailSearch);
var I:Integer;
  procedure Consider(const Dog:TDogState);
  var C:TDetailSubject;
  begin
    if Dog.Action=daAbsent then Exit;
    C:=Default(TDetailSubject);C.Kind:=dkDog;C.OnLead:=Dog.Owner>=0;
    { Serial numbers are independent for walkers and loose dogs. }
    C.Id:=QWord(Cardinal(Dog.Serial))*2+1+Ord(C.OnLead);
    C.Position:=Dog.Position;C.Facing:=Dog.Forward;
    C.Velocity:=Dog.Forward*Dog.Motion.Speed;
    C.Height:=FModels.Models[Dog.Breed].Withers;
    C.Excited:=Dog.Action in [daListening,daRunning,daSlowing];
    OfferDetail(Search,C);
  end;
begin
  if not FViewEnabled or (Search.Wanted=dkFan) then Exit;
  Consider(FState.Loose);
  for I:=0 to High(FState.Leads) do Consider(FState.Leads[I]);
end;

procedure TStreetDogs.OfferLocalShadows(Shadows: TLocalLightShadows);
var I,J: Integer; Pose: TDogShadow;
begin
  if not (Shadows.World or Shadows.Ground.Active) then Exit;
  for I:=0 to FRender.LastView.Count-1 do begin
    FRender.ReadShadow(I,Pose);
    if Shadows.World then Shadows.ConsiderBody(Pose.Body);
    if Shadows.Ground.Active then begin
      for J:=0 to High(Pose.Pad) do with Pose.Pad[J] do
        if Radius>0 then Shadows.Ground.Offer(Center,Radius,Direction,Pressure);
      Shadows.Ground.ShadeBody(Pose.AmbientCenter,Pose.AmbientAxis,Pose.AmbientRadius,Pose.AmbientStrength);
    end;
  end;
end;

function TStreetDogs.Diagnostics: TJSONObject;
var Rows: TJSONArray; V: TDogViews; I: Integer;
  procedure AddDog(const Dog: TDogState);
  var O: TJSONObject; J: Integer;
  begin
    if Dog.Action=daAbsent then Exit;
    O:=TJSONObject.Create(['breed',DogBreedName[Dog.Breed],'state',DogActionName[Dog.Action],
      'serial',Dog.Serial,'owner',Dog.Owner,'target',UIntToStr(Dog.Target),'speed',Dog.Motion.Speed,
      'phase',Dog.Motion.Phase,'clock',Dog.Motion.Clock,'look',Dog.Motion.Look,'sniff',Dog.Motion.Sniff,
      'station',Dog.Station,'side',Dog.Side,'x',Dog.Position.X,'y',Dog.Position.Y,'z',Dog.Position.Z,
      'dx',Dog.Forward.X,'dz',Dog.Forward.Z,'blocked',Dog.Blocked]);
    Rows.Add(O);
    for J:=0 to V.Count-1 do
      if (V.Items[J].Serial=Dog.Serial) and (V.Items[J].OnLead=(Dog.Owner>=0)) then begin
        O.Add('detail',Ord(V.Items[J].Detail));
        if V.Items[J].OnLead then O.Add('hand',TJSONArray.Create(
          [V.Items[J].Hand.X,V.Items[J].Hand.Y,V.Items[J].Hand.Z]));
      end;
  end;
begin
  V:=FRender.LastView;
  Result:=TJSONObject.Create(['issued',FState.Attempts,'rejected',FState.Rejected,'walkers',FState.Walkers,
    'encounters',FState.Encounters,'meter',FState.Meter,'next',FState.NextAt,
    'stations',FState.Trail.Count,'clearance',FState.Search.Clearance,'detour',FState.Search.Detour,
    'visible',V.Count,'triangles',FRender.Triangles,
    'published',FRender.Published,'discarded',FRender.Dropped]);
  Rows:=TJSONArray.Create;
  Result.Add('animals',Rows);
  for I:=0 to High(FState.Leads) do AddDog(FState.Leads[I]);
  AddDog(FState.Loose);
end;

end.
