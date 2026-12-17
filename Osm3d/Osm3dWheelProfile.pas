unit Osm3dWheelProfile;

{ A wheel follows the upper envelope of the reachable road and its own
  lower semicircle. The cache holds measured ground, never the displacement
  of another wheel. Different radii, steering angles and axle spacings can
  therefore share a track. All storage is local to the moving actor. }
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
interface
uses CastleVectors;

const
  WheelPointRadius=Single(0.05); { world metres, circular footprint in the XZ plane }
  WheelPointRadiusSquared=Single(WheelPointRadius*WheelPointRadius);
  WheelRayHeightTolerance=Single(0.45); { reference level of a one-floor ray hit }
  WheelMaxRayPoints=128;
  WheelHistorySize=8;
  WheelHistoryCapacity=256; { per retained array, not a cut-off for the live surface }
  WheelTrackTolerance=Single(0.00045); { numerical alignment of two sections }
  WheelHistoryDistanceSquared=Single(8*8);

type
  TWheelRay = function(X,Z,ReferenceY:Single;out Height:Single):Boolean of object;

  TWheelTriangle = record
    A,B,C:TVector3;
  end;

  { A narrow corridor of the existing spatial index, centred on one wheel.
    XZ positions are relative to Origin, heights remain in world units. }
  TWheelPatch = record
    Origin,Forward:TVector3;
    MinX,MaxX,MinZ,MaxZ,Back,Ahead,Width:Single;
    { Cache world origins only within the owning resident tile. }
    ValidMinX,ValidMaxX,ValidMinZ,ValidMaxZ:Single;
    Count:Integer;
    Faces:array of TWheelTriangle;
    procedure BeginAt(const P,D:TVector3;R:Single;RayMode:Boolean);
    procedure AddFace(const A,B,C,LocalOrigin:TVector3);
  end;

  PWheelPatch=^TWheelPatch;
  TWheelCollect = function(var Patch:TWheelPatch):Boolean of object;
  TWheelEpoch = function:QWord of object;
  TWheelSurface = record
    Collect:TWheelCollect;
    Epoch:TWheelEpoch;
    Ray:TWheelRay; { conventional colliders or an analytic world }
    function Active:Boolean;inline;
  end;

  TWheelRayPoint = record
    Point:TVector3;
    Reference:Single;
  end;
  PWheelRayCache = ^TWheelRayCache;
  TWheelRayCache = record
  private
    Samples:array of TWheelRayPoint;
    Next:Integer;
  public
    Count:Integer;
    procedure Clear;
    procedure RecordHit(const P:TVector3;RefY:Single);
    procedure Trim(const P:TVector3);
    function Lookup(const P,D:TVector3;out Height,SideDistance:Single):Boolean;
  end;

  TWheelSpan = record
    First,Last,Y,Grade,Peak:Single;
  end;
  TWheelSection = record
    Origin,Forward:TVector3;
    Count:Integer;
    Spans:array of TWheelSpan;
    procedure Add(S0,Y0,S1,Y1:Single);
    procedure Cut(const Patch:TWheelPatch;const P,D:TVector3;Tilt:Single=0);
    procedure Probe(const Patch:TWheelPatch;Ray:TWheelRay;
      var Cache:TWheelRayCache;Leader:PWheelRayCache;var Queries,Hits:QWord);
  end;
  PWheelSection = ^TWheelSection;

  TWheelTouch = record
    Point:TVector3; { actual road support, including the corner of a step }
    AxleY,Grade:Single;
  end;

  { Short-lived view. Valid until the next scan of this wheel or the
    supplying wheel. Orient the hub several times without any new queries. }
  TWheelRun = record
    Profile:PWheelSection;
    Mesh:PWheelPatch;
    Along,Radius,GroundY,Limit:Single;
    function BeginAt(const P:TVector3;R:Single;Data:PWheelSection):Boolean;
    function Support(Shift:Single;out T:TWheelTouch;VerticalScale:Single=1):Boolean;
  end;

  TWheelHistoryItem = record
    Patch:TWheelPatch;
    Profile:TWheelSection;
  end;
  TWheelHistory = array[0..WheelHistorySize-1] of TWheelHistoryItem;
  TWheelProfileStats = record
    Sweeps,Raycasts,PointHits,OwnHits,FrontHits,Sections,Misses:QWord;
  end;
  PWheelTrack = ^TWheelTrack;
  TWheelTrack = record
  private
    FSlots:TWheelHistory;
    FRays:TWheelRayCache;
    FTrimAt:TVector3;
    FNext,FCount:Integer;
    FRecent,FLastDirection:TVector3;
    FRevision:QWord;
    FSource:TWheelSurface;
    FSection:TWheelSection;
    procedure Trim(const P:TVector3);
    function Reuse(const P,D:TVector3;R:Single;var Active:TWheelSection;
      out Run:TWheelRun;var Fresh:Boolean;FromFront:Boolean):Boolean;
  public
    Stats:TWheelProfileStats;
    function CachedPoints:Integer;inline;
    function CachedStrips:Integer;
    procedure Clear;
    procedure AlignDisc(var Run:TWheelRun;const P,D:TVector3;Tilt:Single);
    function Scan(const Source:TWheelSurface;const P,Forward:TVector3;
      R:Single;Front:PWheelTrack;out Run:TWheelRun):Boolean;
  end;

{ Hub coordinates include the rotation of the wheelbase and the radius
  about the model's bottom-centre pivot. The upright bicycle touches both
  supports simultaneously on slopes as well as over a kerb. }
function BicycleSupport(const Front,Rear:TWheelRun;HalfSpan:Single;
  out Base,Pitch:Single;out FrontTouch,RearTouch:TWheelTouch):Boolean;

implementation
uses Math;

function TWheelSurface.Active:Boolean;
begin
  Result:=Assigned(Collect) or Assigned(Ray);
end;

procedure TWheelPatch.BeginAt(const P,D:TVector3;R:Single;RayMode:Boolean);
var X0,Z0,X1,Z1:Single;
begin
  Origin:=P;Forward:=D;Count:=0;
  Width:=0.22;
  ValidMinX:=-1e20;ValidMaxX:=1e20;ValidMinZ:=-1e20;ValidMaxZ:=1e20;
  Back:=R+0.29;
  Ahead:=R+1.70;
  if RayMode then begin
    Width:=0.001;
    Back:=R+0.23;
    Ahead:=R+0.72;
  end;
  X0:=-Back*D.X;Z0:=-Back*D.Z;
  X1:=Ahead*D.X;Z1:=Ahead*D.Z;
  MinX:=Min(X0,X1)-Width;MaxX:=Max(X0,X1)+Width;
  MinZ:=Min(Z0,Z1)-Width;MaxZ:=Max(Z0,Z1)+Width;
end;

procedure TWheelPatch.AddFace(const A,B,C,LocalOrigin:TVector3);
var X0,X1,X2,Z0,Z1,Z2,H,I,J:Single;
begin
  X0:=A.X-LocalOrigin.X;X1:=B.X-LocalOrigin.X;X2:=C.X-LocalOrigin.X;
  if (Min(X0,Min(X1,X2))>MaxX)or(Max(X0,Max(X1,X2))<MinX)then Exit;
  Z0:=A.Z-LocalOrigin.Z;Z1:=B.Z-LocalOrigin.Z;Z2:=C.Z-LocalOrigin.Z;
  if (Min(Z0,Min(Z1,Z2))>MaxZ)or(Max(Z0,Max(Z1,Z2))<MinZ)then Exit;
  H:=X0*Forward.Z-Z0*Forward.X;I:=X1*Forward.Z-Z1*Forward.X;
  J:=X2*Forward.Z-Z2*Forward.X;
  if(Min(H,Min(I,J))>Width)or(Max(H,Max(I,J))< -Width)then Exit;
  if Abs((X0-X2)*(Z1-Z2)-(Z0-Z2)*(X1-X2))<1e-9 then Exit;
  if Count=Length(Faces)then SetLength(Faces,Max(8,Count*2));
  Faces[Count].A:=Vector3(X0,A.Y,Z0);
  Faces[Count].B:=Vector3(X1,B.Y,Z1);
  Faces[Count].C:=Vector3(X2,C.Y,Z2);
  Inc(Count);
end;

procedure TWheelRayCache.Clear;
begin
  Samples:=nil;Next:=0;Count:=0;
end;

procedure TWheelRayCache.RecordHit(const P:TVector3;RefY:Single);
begin
  { Only real casts go into the ring. A hit reused 4 cm away must never
    become a new sample and propagate the old height indefinitely. }
  if Length(Samples)=0 then SetLength(Samples,WheelMaxRayPoints);
  Samples[Next].Point:=P;
  Samples[Next].Reference:=RefY;
  Next:=(Next+1)mod WheelMaxRayPoints;
  if Count<WheelMaxRayPoints then Inc(Count);
end;

procedure TWheelRayCache.Trim(const P:TVector3);
var I,J,K,Kept:Integer;
begin
  { Walk newest to oldest and compact towards Next, also across the wrap.
    No extra allocation and no assumption about the direction of travel. }
  I:=Next;J:=Next;Kept:=0;
  for K:=1 to Count do begin
    I:=(I+WheelMaxRayPoints-1)mod WheelMaxRayPoints;
    with Samples[I].Point do
      if Sqr(X-P.X)+Sqr(Z-P.Z)>WheelHistoryDistanceSquared then Continue;
    J:=(J+WheelMaxRayPoints-1)mod WheelMaxRayPoints;
    if I<>J then Samples[J]:=Samples[I];
    Inc(Kept);
  end;
  Count:=Kept;
end;

function TWheelRayCache.Lookup(const P,D:TVector3;out Height,SideDistance:Single):Boolean;
var I,K:Integer;DX,DZ,U,V,A,B,DA,DB,HA,HB,SideA,SideB:Single;
begin
  Result:=False;
  DA:=1e10;DB:=1e10;A:=0;B:=0;HA:=0;HB:=0;
  SideA:=0;SideB:=0;I:=Next;
  for K:=1 to Count do begin
    I:=(I+WheelMaxRayPoints-1)mod WheelMaxRayPoints;
    with Samples[I] do begin
      DX:=Point.X-P.X;DZ:=Point.Z-P.Z;
      V:=DX*DX+DZ*DZ;
      if(V>WheelPointRadiusSquared)or(Abs(Reference-P.Y)>WheelRayHeightTolerance)then Continue;
      if V<=1e-8 then begin Height:=Point.Y;SideDistance:=0;Exit(True) end;
      U:=DX*D.X+DZ*D.Z;
      if U<0 then begin
        if V<DA then begin A:=U;HA:=Point.Y;DA:=V;SideA:=Abs(DX*D.Z-DZ*D.X) end;
      end else if V<DB then begin B:=U;HB:=Point.Y;DB:=V;SideB:=Abs(DX*D.Z-DZ*D.X) end;
    end;
  end;
  { A hit within the disc on just one side cannot justify extending a
    height past the end of the known road. Nor do we bridge a sharp edge. }
  if(DA>1)or(DB>1)or(B-A<0.0001)or
    (Abs(HB-HA)>Max(0.004,(B-A)*0.45))then Exit;
  SideDistance:=Max(SideA,SideB);
  Height:=HA-A*(HB-HA)/(B-A);
  Result:=True;
end;


procedure TWheelSection.Add(S0,Y0,S1,Y1:Single);
var V,DX:Single;
begin
  if S0>S1 then begin V:=S0;S0:=S1;S1:=V;V:=Y0;Y0:=Y1;Y1:=V end;
  if Count=Length(Spans)then SetLength(Spans,Max(8,Count*2));
  DX:=S1-S0;
  with Spans[Count] do begin
    First:=S0;Last:=S1;Y:=Y0;
    if DX>0.000005 then begin
      Grade:=(Y1-Y0)/DX;
      Peak:=(Y1-Y0)/Sqrt(Sqr(DX)+Sqr(Y1-Y0));
    end else begin
      Grade:=0;Peak:=0;Y:=Max(Y0,Y1);
    end;
  end;
  Inc(Count);
end;

procedure TWheelSection.Cut(const Patch:TWheelPatch;const P,D:TVector3;Tilt:Single);
var I:Integer;X,Z,H0,H1,H2,S0,S1,Y0,Y1:Double;

  function Side(const A:TVector3):Double;inline;
  begin Result:=(A.X-X)*D.Z-(A.Z-Z)*D.X+(A.Y-P.Y)*Tilt end;

  procedure Edge(const A,B:TVector3;HA,HB:Double);inline;
  var F,S,H:Double;
  begin
    if (HA*HB>0)or(HA=HB)then Exit;
    F:=HA/(HA-HB);
    S:=(A.X-X+(Double(B.X)-A.X)*F)*D.X+(A.Z-Z+(Double(B.Z)-A.Z)*F)*D.Z;
    H:=A.Y+(Double(B.Y)-A.Y)*F;
    if S<S0 then begin S0:=S;Y0:=H end;
    if S>S1 then begin S1:=S;Y1:=H end;
  end;

begin
  Origin:=P;Forward:=D;Count:=0;
  X:=P.X-Patch.Origin.X;Z:=P.Z-Patch.Origin.Z;
  for I:=0 to Patch.Count-1 do with Patch.Faces[I] do begin
    H0:=Side(A);H1:=Side(B);H2:=Side(C);
    if ((H0>0)and(H1>0)and(H2>0))or((H0<0)and(H1<0)and(H2<0))then Continue;
    S0:=1e20;S1:=-1e20;
    Edge(A,B,H0,H1);Edge(B,C,H1,H2);Edge(C,A,H2,H0);
    if S1>=S0 then Add(S0,Y0,S1,Y1);
  end;
end;

procedure TWheelSection.Probe(const Patch:TWheelPatch;Ray:TWheelRay;
  var Cache:TWheelRayCache;Leader:PWheelRayCache;var Queries,Hits:QWord);
var I,N:Integer;Prev,Hit,AllowNearby,CenterHit:Boolean;
    S,H,Last,LastH,Step,CenterHeight:Single;

  function OnTrack(const Points:TWheelRayCache;const P:TVector3;out H:Single):Boolean;inline;
  var SideDistance:Single;
  begin
    { A 5 cm hit need not lie on this wheel plane. A short adjacent lip
      can be entirely between the centre and the farthest forward ray.
      Unlike a mesh strip, isolated points cannot be cut in a new plane. }
    Result:=Points.Lookup(P,Forward,H,SideDistance) and (SideDistance<=WheelTrackTolerance);
  end;

  function ReadY(X:Single;out Height:Single;Exact:Boolean=False):Boolean;
  var P:TVector3;Known:Single;HasPoint:Boolean;
  begin
    P:=Origin+Forward*X;
    HasPoint:=not Exact and AllowNearby and
      (((Leader<>nil) and OnTrack(Leader^,P,Known)) or OnTrack(Cache,P,Known));
    { Check the first ray ahead and the centre against a parallel track.
      A lateral move across a step invalidates that approximation. }
    if HasPoint and (X<>0)and(Count<>0)then begin
      Inc(Hits);Height:=Known;Exit(True);
    end;
    Inc(Queries);
    Result:=Ray(P.X,P.Z,Origin.Y,Height)and not(IsNan(Height)or IsInfinite(Height));
    if HasPoint and (not Result or(Abs(Height-Known)>0.008))then AllowNearby:=False;
    if Result then begin P.Y:=Height;Cache.RecordHit(P,Origin.Y) end
    else begin AllowNearby:=False;Cache.Clear end;
  end;

  procedure Join(A,YA,B,YB:Single);
  var C,YC:Single;
  begin
    { Resolve a curb edge to 2 mm. Never interpolate across a ray miss. }
    if (B-A>0.002) and (Abs(YB-YA)>Max(0.004,(B-A)*0.45)) then begin
      C:=(A+B)*0.5;
      if ReadY(C,YC,True) then begin Join(A,YA,C,YC);Join(C,YC,B,YB) end;
    end else Add(A,YA,B,YB);
  end;

begin
  Origin:=Patch.Origin;Forward:=Patch.Forward;Count:=0;
  N:=Ceil(Patch.Ahead/0.045);
  Step:=Patch.Ahead/N;
  { Sample in front of the axle first. Alignment ensures a ray through
    the current centre too, including a stationary start on a step. }
  AllowNearby:=True;Last:=N*Step;LastH:=0;
  Prev:=ReadY(Last,LastH);
  CenterHit:=ReadY(0,CenterHeight);
  if Prev then Add(Last,LastH,Last,LastH);
  for I:=N-1 downto -Ceil(Patch.Back/Step)do begin
    S:=I*Step;
    if I=0 then begin Hit:=CenterHit;H:=CenterHeight end
    else Hit:=ReadY(S,H);
    if Hit then begin
      if Prev then Join(S,H,Last,LastH) else Add(S,H,S,H);
      Last:=S;LastH:=H;
    end;
    Prev:=Hit;
  end;
end;

function TWheelRun.BeginAt(const P:TVector3;R:Single;Data:PWheelSection):Boolean;
var I:Integer;HighY,LowY,H:Single;
begin
  Profile:=nil;Radius:=R;
  Along:=(P.X-Data^.Origin.X)*Data^.Forward.X+(P.Z-Data^.Origin.Z)*Data^.Forward.Z;
  LowY:=1e20;HighY:=-1e20;
  for I:=0 to Data^.Count-1 do with Data^.Spans[I]do begin
    if (First>Along+0.00015)or(Last<Along-0.00015)then Continue;
    H:=Y+Grade*(EnsureRange(Along,First,Last)-First);
    LowY:=Min(LowY,H);
    if H<=P.Y+0.75 then HighY:=Max(HighY,H);
  end;
  Result:=LowY<1e19;
  if not Result then Exit;
  Profile:=Data;
  if HighY> -1e19 then GroundY:=HighY else GroundY:=LowY;
  { Choose the same floor as the centre query. Other decks and very high
    obstacles must not lift a wheel travelling through a tunnel. }
  Limit:=Min(Max(P.Y+0.75,GroundY+0.0001),GroundY+R);
end;

function TWheelRun.Support(Shift:Single;out T:TWheelTouch;VerticalScale:Single):Boolean;
var I:Integer;X,H,Best,AtS,YRoad,DX,Up,Lo,Hi,Bound,R2,MaxDX:Single;
begin
  Result:=False;
  if Profile=nil then Exit;
  X:=Along+Shift;R2:=Radius*Radius;Best:=-1e20;
  AtS:=0;YRoad:=0;MaxDX:=0;
  { On a linear height segment the maximum of y(s)+sqrt(r^2-(s-x)^2)
    occurs at the exact tangent or a segment endpoint. At a sharp curb
    the winning endpoint stays fixed while the hub rolls over its arc. }
  for I:=0 to Profile^.Count-1 do with Profile^.Spans[I]do begin
    if (First>X+Radius)or(Last<X-Radius)then Continue;
    Lo:=First;Hi:=Last;
    if Grade=0 then begin
      if Y>Limit then Continue;
    end else begin
      Bound:=First+(Limit-Y)/Grade;
      if Grade>0 then Hi:=Min(Hi,Bound)else Lo:=Max(Lo,Bound);
      if (Lo>Hi)or(Lo>X+Radius)or(Hi<X-Radius)then Continue;
    end;
    if (VerticalScale=1)or(Grade=0)then Bound:=X+Radius*Peak
    else Bound:=X+Radius*Grade/Sqrt(Sqr(Grade)+Sqr(VerticalScale));
    Bound:=EnsureRange(Bound,Lo,Hi);
    DX:=Bound-X;
    H:=Y+Grade*(Bound-First);
    if H+Radius<Best then Continue;
    Up:=VerticalScale*Sqrt(Max(0.0,R2-DX*DX));
    if H+Up>Best then begin
      Best:=H+Up;AtS:=Bound;YRoad:=H;
      MaxDX:=Sqr(VerticalScale)*DX/Max(0.0001,Up);
    end;
  end;
  if Best< -1e19 then Exit;
  T.Point:=Profile^.Origin+Profile^.Forward*AtS;
  T.Point.Y:=YRoad;T.AxleY:=Best;T.Grade:=MaxDX;
  Result:=True;
end;

procedure TWheelTrack.Clear;
begin
  FCount:=0;FNext:=0;
  FSource:=Default(TWheelSurface);FRevision:=0;
  FRays.Clear;
  FSection:=Default(TWheelSection);
  FSlots:=Default(TWheelHistory);
end;

function TWheelTrack.CachedPoints:Integer;
begin Result:=FRays.Count end;

function TWheelTrack.CachedStrips:Integer;
var I:Integer;
begin
  Result:=0;
  for I:=0 to High(FSlots)do if FSlots[I].Profile.Count<>0 then Inc(Result);
end;

procedure TWheelTrack.Trim(const P:TVector3);
var I:Integer;
begin
  { Cull distant geometry by distance travelled. Oversized history is
    handled on every replacement, even when only the heading changes. }
  if(FCount>0)and(Sqr(P.X-FTrimAt.X)+Sqr(P.Z-FTrimAt.Z)<1)then Exit;
  FTrimAt:=P;
  if FRays.Count>0 then FRays.Trim(P);
  for I:=0 to High(FSlots)do with FSlots[I]do
    if(Profile.Count>0)and(Sqr(P.X-Patch.Origin.X)+Sqr(P.Z-Patch.Origin.Z)>WheelHistoryDistanceSquared)then
      FSlots[I]:=Default(TWheelHistoryItem);
  if Length(FSection.Spans)>WheelHistoryCapacity then FSection:=Default(TWheelSection);
end;

function TWheelTrack.Reuse(const P,D:TVector3;R:Single;var Active:TWheelSection;
  out Run:TWheelRun;var Fresh:Boolean;FromFront:Boolean):Boolean;
var I,J:Integer;X,Z,Along,Side,Dot,Cross,Reach,Covered:Single;Line:PWheelSection;
begin
  Result:=False;
  Reach:=R+Min(0.22,0.06+0.44*R);
  for I:=1 to FCount do begin
    J:=(FNext+Length(FSlots)-I)mod Length(FSlots);
    with FSlots[J]do begin
      if Profile.Count=0 then Continue;
      { Unlike a mesh strip with all decks, a set of rays represents just
        one level. The fast path must honour the same reference height as
        individual point lookups, including a section from another axle. }
      if not Assigned(FSource.Collect) and
         (Abs(P.Y-Patch.Origin.Y)>WheelRayHeightTolerance) then Continue;
      if (P.X<Patch.ValidMinX)or(P.X>Patch.ValidMaxX)or
         (P.Z<Patch.ValidMinZ)or(P.Z>Patch.ValidMaxZ)then Continue;
      X:=P.X-Patch.Origin.X;Z:=P.Z-Patch.Origin.Z;
      Along:=X*Patch.Forward.X+Z*Patch.Forward.Z;
      if (Along-Reach< -Patch.Back)or(Along+Reach>Patch.Ahead)then Continue;
      Dot:=D.X*Patch.Forward.X+D.Z*Patch.Forward.Z;
      if Dot<0.976 then Continue;
      Cross:=Abs(D.X*Patch.Forward.Z-D.Z*Patch.Forward.X);
      Side:=Abs(X*Patch.Forward.Z-Z*Patch.Forward.X);
      Covered:=Side+Reach*Cross;
      if Covered>Patch.Width then Continue;
      { Use a previous axle only along the same straight track. The
        lateral bound applies to the whole disc, not just its hub. }
      { A mesh section is a continuum of measured points. The closest
        point on it is the perpendicular projection. The whole wheel must
        stay inside the 5 cm neighbourhood to borrow the leading track. }
      if FromFront and ((Cross>0.013)or(Covered>WheelPointRadius))then Continue;
      if Covered<=WheelTrackTolerance then Line:=@Profile
      else begin
        { A small change of heading can cross a sharp edge. Re-intersect
          actual triangles, never interpolate a parallel wheel's heights. }
        if Patch.Count=0 then Continue;
        Active.Cut(Patch,P,D);
        Fresh:=True;
        Line:=@Active;
      end;
      if Run.BeginAt(P,R,Line)then begin Run.Mesh:=@Patch;Exit(True) end;
    end;
  end;
end;

procedure TWheelTrack.AlignDisc(var Run:TWheelRun;const P,D:TVector3;Tilt:Single);
var Shift:TVector3;Line:PWheelSection;Along:Single;
begin
  if (Run.Mesh=nil)or(Run.Mesh^.Count=0)then Exit;
  { Intersect the actual suspension plane after springs have moved the
    mount. All points on that plane share the same section at any travel. }
  Line:=Run.Profile;
  Shift:=P-Line^.Origin;
  Along:=Shift.X*Line^.Forward.X+Shift.Z*Line^.Forward.Z;
  if (Abs(Tilt)<0.00005)and
     (Abs(Shift.X*Line^.Forward.Z-Shift.Z*Line^.Forward.X)<0.00003)and
     (Abs(D.X*Line^.Forward.Z-D.Z*Line^.Forward.X)<0.00003)then begin
    Run.Along:=Along;Exit;
  end;
  FSection.Cut(Run.Mesh^,P,D,Tilt);
  Run.Profile:=@FSection;Run.Along:=0;
  Inc(Stats.Sections);
end;

function SameMethod(const A,B:TMethod):Boolean;inline;
begin Result:=(A.Code=B.Code)and(A.Data=B.Data)end;

function SameSource(const A,B:TWheelSurface):Boolean;inline;
begin
  Result:=SameMethod(TMethod(A.Collect),TMethod(B.Collect)) and
    SameMethod(TMethod(A.Ray),TMethod(B.Ray)) and
    SameMethod(TMethod(A.Epoch),TMethod(B.Epoch));
end;

function TWheelTrack.Scan(const Source:TWheelSurface;const P,Forward:TVector3;
  R:Single;Front:PWheelTrack;out Run:TWheelRun):Boolean;
var D:TVector3;L:Single;Revision:QWord;Fresh,Loaded,CanBorrow:Boolean;
    Leader:PWheelRayCache;Previous:Integer;
begin
  Result:=False;Run.Profile:=nil;Run.Mesh:=nil;
  if (not Source.Active)or(R<0.05)or(R>1.5)then begin
    Clear;Exit;
  end;
  L:=Sqr(Forward.X)+Sqr(Forward.Z);
  if L<1e-8 then Exit;
  L:=1/Sqrt(L);D:=Vector3(Forward.X*L,0,Forward.Z*L);
  Revision:=0;
  if Assigned(Source.Epoch)then Revision:=Source.Epoch();
  if (FCount>0)and((FRevision<>Revision)or not SameSource(FSource,Source)or
      (Sqr(P.X-FRecent.X)+Sqr(P.Z-FRecent.Z)>16)or(Abs(P.Y-FRecent.Y)>1.5))then Clear;
  FRevision:=Revision;FRecent:=P;FLastDirection:=D;FSource:=Source;
  Trim(P);
  Fresh:=False;
  CanBorrow:=(Front<>nil)and(Front^.FRevision=Revision)and SameSource(Front^.FSource,Source)
    and (TVector3.DotProduct(Front^.FLastDirection,D)>0.99991);
  if CanBorrow and Front^.Reuse(P,D,R,FSection,Run,Fresh,True)then begin
    Inc(Stats.FrontHits);if Fresh then Inc(Stats.Sections);
    Exit(True);
  end;
  if Reuse(P,D,R,FSection,Run,Fresh,False)then begin
    Inc(Stats.OwnHits);if Fresh then Inc(Stats.Sections);
    Exit(True);
  end;
  { Reserve the oldest slot only after trying the cached road. Invalidate
    it on failure, so an unavailable tile cannot become a flat sample. }
  { A very dense junction still needs all triangles for the current tyre.
    Reuse that allocation for the next sweep instead of rotating it into
    history. The caller has finished with the previous short-lived run. }
  if FCount>0 then begin
    Previous:=(FNext+High(FSlots))mod Length(FSlots);
    with FSlots[Previous]do
      if(Length(Patch.Faces)>WheelHistoryCapacity)or
        (Length(Profile.Spans)>WheelHistoryCapacity)then begin
        FNext:=Previous;Dec(FCount);
      end;
  end;
  if FCount=Length(FSlots)then Dec(FCount);
  Inc(Stats.Sweeps);
  with FSlots[FNext]do begin
    Patch.BeginAt(P,D,R,not Assigned(Source.Collect));
    if Assigned(Source.Collect)then begin
      Loaded:=Source.Collect(Patch);
      if Loaded then begin
        Profile.Cut(Patch,P,D);
        Inc(Stats.Sections);
      end;
    end else begin
      Leader:=nil;
      if CanBorrow then Leader:=@Front^.FRays;
      Profile.Probe(Patch,Source.Ray,FRays,Leader,Stats.Raycasts,Stats.PointHits);
      Loaded:=True;
    end;
    if(Length(Patch.Faces)>WheelHistoryCapacity)and(Patch.Count<=WheelHistoryCapacity)then
      SetLength(Patch.Faces,Max(8,Patch.Count));
    if(Length(Profile.Spans)>WheelHistoryCapacity)and(Profile.Count<=WheelHistoryCapacity)then
      SetLength(Profile.Spans,Max(8,Profile.Count));
    Result:=Loaded and Run.BeginAt(P,R,@Profile);
    if Result then Run.Mesh:=@Patch;
  end;
  if Result then begin
    FNext:=(FNext+1)mod Length(FSlots);
    Inc(FCount);
  end else begin
    FSlots[FNext]:=Default(TWheelHistoryItem);
    { Rays behind a missing centre can still have hit the road. They do
      not constitute a confirmed profile and must not seed a retry. }
    if FRays.Count<>0 then FRays.Clear;
    Inc(Stats.Misses);
  end;
end;

function BicycleSupport(const Front,Rear:TWheelRun;HalfSpan:Single;
  out Base,Pitch:Single;out FrontTouch,RearTouch:TWheelTouch):Boolean;
const Limit=Pi/6;
var L,H,A,S,C,Error,Slope,NextA,FrontY,RearY,R:Single;I:Integer;
begin
  Result:=False;
  if (Front.Profile=nil)or(Rear.Profile=nil)or(HalfSpan<0.1)then Exit;
  R:=Front.Radius;
  L:=-Limit;H:=Limit;
  A:=EnsureRange(ArcTan2(Front.GroundY-Rear.GroundY,2*HalfSpan),L,H);
  { Newton with a bracket. The contact can jump from the pavement to
    a corner during the solve, so a derivative alone is not reliable. }
  for I:=0 to 11 do begin
    SinCos(A,S,C);
    if not Front.Support(HalfSpan*(C-1)-R*S,FrontTouch) or
       not Rear.Support(HalfSpan*(1-C)-R*S,RearTouch)then Exit;
    FrontY:=FrontTouch.AxleY-HalfSpan*S-R*C;
    RearY:=RearTouch.AxleY+HalfSpan*S-R*C;
    Error:=FrontY-RearY;
    if Abs(Error)<0.00004 then Break;
    if Error>0 then L:=A else H:=A;
    if H-L<0.00002 then Break;
    Slope:=2*HalfSpan*C+FrontTouch.Grade*(HalfSpan*S+R*C)
      +RearTouch.Grade*(HalfSpan*S-R*C);
    if Slope>0.05 then NextA:=A+Error/Slope else NextA:=(L+H)*0.5;
    if(NextA<=L)or(NextA>=H)then NextA:=(L+H)*0.5;
    if I<11 then A:=NextA;
  end;
  Base:=Max(FrontY,RearY);
  Pitch:=A;
  Result:=True;
end;
end.
