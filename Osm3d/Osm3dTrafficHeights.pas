unit Osm3dTrafficHeights;
{$mode objfpc}{$H+}
interface
uses Osm3dGeomRoads,Osm3dGeomBridges,Osm3dGeomTerrain,Osm3dGeoMath,
  Osm3dGroundSurfaceQuery,Osm3dJunctionGrades;
procedure ResolveTrafficHeights(var Roads:TRoadCenterlineSegArray;
  const Bridges,Tunnels:TBridgeSpecArray;Sampler:TTerrainSampler;
  Projection:TLocalProjection;Surface:TGroundSurfaceQuery;
  const Grades:TJunctionGrades=nil);
implementation
uses Math,Osm3dVehicleData,Osm3dGenerationProgress,Osm3dRoadSurface;

{ Intermediate nodes must agree across independently generated tiles.
  Use only source identifiers and the fraction, never local coordinates
  or sampled heights. Negative IDs cannot collide with OSM nodes. }
function IntermediateNode(const R:TRoadCenterlineSeg;K,Steps:Integer):Int64;
var Seed,LowPart,HighPart:QWord;
begin
  Seed:=(QWord(K) shl 32) or QWord(Steps);
  LowPart:=VehicleHash(QWord(R.Traffic.NodeA) xor Seed);
  HighPart:=VehicleHash(QWord(R.Traffic.NodeB) xor (LowPart shl 32));
  LowPart:=VehicleHash(QWord(R.WayId) xor (HighPart shl 32) xor LowPart);
  Result:=-1-Int64(((HighPart and $7FFFFFFF) shl 32) or LowPart)
end;

procedure ResolveTrafficHeights(var Roads:TRoadCenterlineSegArray;
  const Bridges,Tunnels:TBridgeSpecArray;Sampler:TTerrainSampler;
  Projection:TLocalProjection;Surface:TGroundSurfaceQuery;
  const Grades:TJunctionGrades=nil);
var I,Used:Integer;A,B:Single;Output:TRoadCenterlineSegArray;
  function Profile(const Specs:TBridgeSpecArray;Way:Int64;X,Z:Single;out Y:Single):Boolean;
  var S,J:Integer;DX,DZ,L,T,D,Best:Double;
  begin
    Result:=False;Best:=1e30;
    for S:=0 to High(Specs)do if Specs[S].WayId=Way then
      for J:=0 to High(Specs[S].Center)-1 do begin
        if Length(Specs[S].CenterY)<>Length(Specs[S].Center)then Continue;
        DX:=Specs[S].Center[J+1].X-Specs[S].Center[J].X;
        DZ:=Specs[S].Center[J+1].Z-Specs[S].Center[J].Z;L:=DX*DX+DZ*DZ;
        if L<0.0001 then Continue;
        T:=EnsureRange(((X-Specs[S].Center[J].X)*DX+(Z-Specs[S].Center[J].Z)*DZ)/L,0,1);
        D:=Sqr(X-Specs[S].Center[J].X-DX*T)+Sqr(Z-Specs[S].Center[J].Z-DZ*T);
        if(D<Best)and(D<Sqr(Specs[S].Width+5))then begin
          Best:=D;Y:=Specs[S].CenterY[J]*(1-T)+Specs[S].CenterY[J+1]*T;Result:=True;
        end;
      end;
  end;
  function Height(const R:TRoadCenterlineSeg;X,Z,T:Single;out Y:Single):Boolean;
  var Hit:TSurfaceHit;Ref:Single;
  begin
    if R.IsBridge then Exit(Profile(Bridges,R.WayId,X,Z,Y)or Profile(Tunnels,R.WayId,X,Z,Y));
    Result:=False;if(Surface=nil)or(Sampler=nil)then Exit;
    Ref:=JunctionHeight(Grades,I,T,Sampler.SampleAtXZ(Projection,X,Z));
    if Surface.Sample(X,Z,Hit,False,Ref)and(Abs(Hit.Position.Y-Ref)<12)then begin
      Y:=Hit.Position.Y;Result:=True;
    end;
  end;
  procedure Append(const R:TRoadCenterlineSeg);inline;
  begin
    if Used=Length(Output) then SetLength(Output,Used+Max(128,Used div 8));
    Output[Used]:=R;Inc(Used)
  end;

  { Resolve sharp vertical curves once at generation. The original
    nodes still own the right-of-way, stop and signal attributes. Only
    intermediate geometry samples have synthetic (negative) node ids. }
  function Refine(const R:TRoadCenterlineSeg):Boolean;
  const MaxSamples=128;
    VerticalError=0.13;
    StartMask=TRAFFIC_SIGNAL_A or TRAFFIC_STOP_A or TRAFFIC_YIELD_A;
    EndMask=TRAFFIC_SIGNAL_B or TRAFFIC_STOP_B or TRAFFIC_YIELD_B;
  var Alt:array[0..MaxSamples] of Single;
      Keep:array[0..MaxSamples] of Boolean;
      K,Steps,Start:Integer;Run,X,Z,T,U:Single;Prior:Int64;
      Part:TRoadCenterlineSeg;
    procedure SelectKnots(L,H:Integer);
    var J,M:Integer;Error,Delta,Peak:Double;
    begin
      if H<=L+1 then Exit;
      Peak:=VerticalError;M:=-1;Delta:=(Alt[H]-Alt[L])/(H-L);
      for J:=L+1 to H-1 do begin
        Error:=Abs(Alt[L]+(J-L)*Delta-Alt[J]);
        if Error>Peak then begin Peak:=Error;M:=J end
      end;
      if M<0 then Exit;
      Keep[M]:=True;
      SelectKnots(L,M);SelectKnots(M,H)
    end;
  begin
    Result:=False;
    { A private driveway has a physical profile even when no passing
      traffic is allowed. Refine its tunnel path without changing access. }
    if (not MotorRoad(R.Traffic) and (not R.IsBridge or
      ((R.Traffic.Flags and TRAFFIC_TUNNEL)=0))) or (R.Traffic.NodeA<=0) or (R.Traffic.NodeB<=0) or
      ((R.Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0) or
      (not R.IsBridge and ((I>=Length(Grades)) or (Length(Grades[I])<3))) then Exit;
    Run:=Hypot(R.X1-R.X0,R.Z1-R.Z0);if Run<12 then Exit;
    Steps:=Min(MaxSamples,Max(2,Round(Run/6)));
    Alt[0]:=R.Traffic.Y0;Alt[Steps]:=R.Traffic.Y1;
    FillChar(Keep,SizeOf(Keep),0);
    for K:=1 to Steps-1 do begin
      T:=K/Steps;X:=R.X0+T*(R.X1-R.X0);Z:=R.Z0+T*(R.Z1-R.Z0);
      if not Height(R,X,Z,T,Alt[K]) then Exit
    end;
    SelectKnots(0,Steps);
    Prior:=R.Traffic.NodeA;Start:=0;Keep[Steps]:=True;
    for K:=1 to Steps do if Keep[K] then begin
      if Start=0 then begin
        if K=Steps then Exit;
        if Length(Output)=0 then begin
          SetLength(Output,Length(Roads)+128);Used:=I;
          if Used>0 then Move(Roads[0],Output[0],Used*SizeOf(TRoadCenterlineSeg))
        end
      end;
      Part:=R;Part.Traffic.NodeA:=Prior;
      U:=Start/Steps;T:=K/Steps;
      if Start>0 then begin
        Part.X0:=R.X0+U*(R.X1-R.X0);Part.Z0:=R.Z0+U*(R.Z1-R.Z0);
        Part.Traffic.Flags:=Part.Traffic.Flags and not StartMask
      end;
      if K<Steps then begin
        Part.X1:=R.X0+T*(R.X1-R.X0);Part.Z1:=R.Z0+T*(R.Z1-R.Z0);
        Part.Traffic.Flags:=Part.Traffic.Flags and not EndMask;
        Part.Traffic.NodeB:=IntermediateNode(R,K,Steps)
      end;
      if (R.Surface.WidthStart>0) and (R.Surface.WidthEnd>0) then begin
        Part.Surface.WidthStart:=RoadWidthAt(R.Surface,R.Width,U);
        Part.Surface.WidthEnd:=RoadWidthAt(R.Surface,R.Width,T);
        Part.Width:=Max(Part.Surface.WidthStart,Part.Surface.WidthEnd)
      end;
      Part.Traffic.Y0:=Alt[Start];Part.Traffic.Y1:=Alt[K];
      Append(Part);Start:=K;Prior:=Part.Traffic.NodeB
    end;
    Result:=True
  end;
begin
  Used:=0;Output:=nil;
  for I:=0 to High(Roads)do begin
    if(I and 255)=0 then CheckGenerationCancelled;
    Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags and not TRAFFIC_HEIGHT_VALID;
    if Height(Roads[I],Roads[I].X0,Roads[I].Z0,0,A)and
      Height(Roads[I],Roads[I].X1,Roads[I].Z1,1,B)then begin
      Roads[I].Traffic.Y0:=A;Roads[I].Traffic.Y1:=B;
      Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags or TRAFFIC_HEIGHT_VALID;
    end;
    if not Refine(Roads[I]) and (Length(Output)>0) then Append(Roads[I])
  end;
  if Length(Output)>0 then begin SetLength(Output,Used);Roads:=Output end
end;
end.
