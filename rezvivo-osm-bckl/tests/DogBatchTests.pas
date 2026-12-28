program DogBatchTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, CastleFilesUtils, RiderFrameWorkers,
  GameDogModels, GameDogMotion, GameDogBatch, GameDogRender, GameDogShadow, GameDogLead;

var
  Assertions: Integer;
  Frame: QWord;
  Dogs: TDogCatalogue;
  Pipeline: TDogFramePipeline;
  Batch: TDogBatch;
  G: TDogGeometry;

procedure Check(OK: Boolean; const Msg: String);
begin
  Inc(Assertions);
  if not OK then raise Exception.Create(Msg);
end;

function Animal(ID: Integer; Breed: TDogBreed; Detail: TDogDetail; Lead: Boolean): TDogView;
begin
  Result:=Default(TDogView);
  Result.Serial:=ID;
  Result.OnLead:=Lead;
  Result.Breed:=Breed;
  Result.Detail:=Detail;
  Result.Position:=Vector3(1.0*Ord(Breed),0,1.3);
  Result.Hand:=Result.Position+Vector3(-0.74,0.87,-0.36);
  Result.Forward:=Vector3(0,0,1);
  Result.Motion.Speed:=1.3;
  Result.Motion.Phase:=0.184;
  Result.Motion.Clock:=1;
end;

procedure Tick(const V: TDogViews);
begin
  Inc(Frame);
  Pipeline.Present(V,Frame);
end;

procedure Take(const V: TDogViews);
var K: Integer;
begin
  for K:=0 to 900 do begin
    Tick(V);
    if Pipeline.LastView.Count=V.Count then Exit;
    Sleep(1);
  end;
  Check(False,'no prepared frame reached the renderer');
end;

procedure PaletteTests;
var
  Breed: TDogBreed; Detail: TDogDetail; V: TDogViews;
  Pose: TDogPose; A: TVector3; J,K: Integer;
begin
  V:=Default(TDogViews);
  V.Count:=1;
  for Breed:=Low(Breed) to High(Breed) do
    for Detail:=Low(Detail) to High(Detail) do begin
      V.Items[0]:=Animal(3,Breed,Detail,False);
      V.Items[0].Forward:=Vector3(0.8,0,0.6);
      for K:=0 to 4 do with V.Items[0] do begin
        Motion.Speed:=K*2;
        Motion.Phase:=K*0.19;
        Motion.Look:=K*0.55-1.10;
        if K=4 then Position:=Vector3(-8192,264.5,16270);
        G.Build(Dogs,V);
        PoseDog(Dogs.Models[Breed],Motion,Pose);
        PlaceDog(Pose.Bones,TVector3.Zero,Forward);
        with Dogs.Models[Breed].Mesh[Detail] do begin
          Check(Length(Palette)<Length(Vertices),'identical joints not reused');
          for J:=0 to High(Vertices) do begin
            A:=DogWeightedPoint(Pose.Bones,Palette[Vertices[J].Blend],Vertices[J].Position)+Position;
            if K=4 then Check((A-G.Point(J)).Length<0.0011,'distant pose drift')
            else Check((A-G.Point(J)).Length<0.000002,'cached bone mismatch');
          end;
        end;
      end;
    end;
end;

procedure CheckCatalogueChange(const Path: String);
var
  V: TDogViews;
  Source: TStream;
  Other: TDogCatalogue;
  Full: Integer;
begin
  { Same view, different vertex and index buffers. Reusing the cached
    topology when going from the coarse model back to the full one
    would write past the end of the worker arrays. }
  V:=Default(TDogViews);
  V.Count:=1;
  V.Items[0]:=Animal(1,dbShepherd,ddMedium,False);
  G.Build(Dogs,V);
  Full:=G.VertexCount;
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Other:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    with Other.Models[dbShepherd] do Mesh[ddMedium]:=Mesh[ddFar];
    G.Build(Other,V);
    Check(G.VertexCount<Full,'catalogue change kept the old vertex count');
    Check(G.TriangleCount=Length(Other.Models[dbShepherd].Mesh[ddFar].Indices) div 3,
      'catalogue change kept the old indices');
    G.Build(Dogs,V);
    Check(G.VertexCount=Full,'full model was truncated on return');
  finally Other.Free end;
end;

procedure CheckPin;
var V,U: TDogViews; I,Start,Stop,K: Integer; A,B: TVector3;
begin
  V:=Default(TDogViews);
  V.Count:=2;
  V.Items[0]:=Animal(3,dbCollie,ddNear,False);
  V.Items[1]:=Animal(4,dbCorgi,ddNear,True);
  G.Build(Dogs,V);
  Start:=Length(Dogs.Models[dbCollie].Mesh[ddNear].Vertices)+Length(Dogs.Models[dbCorgi].Mesh[ddNear].Vertices);
  K:=0;
  A:=G.Point(Start);
  for I:=Start to G.VertexCount-1 do
    if (G.Point(I)-V.Items[1].Hand).Length<0.008 then Inc(K);
  Check(K>=4,'lead stops short of the palm');
  U:=V;
  U.Items[1].Hand:=V.Items[1].Hand+Vector3(0.095,0.036,0.072);
  B:=G.Point(Start-1);
  G.PinHands(V,U);
  Check((G.Point(Start)-A).Length<0.00001,'collar displaced by palm correction');
  Check((G.Point(Start-1)-B).Length<0.00001,'skin displaced by palm correction');
  Stop:=K;
  K:=0;
  for I:=Start to G.VertexCount-1 do
    if (G.Point(I)-U.Items[1].Hand).Length<0.008 then Inc(K);
  Check(K=Stop,'palm moved without lead');
end;

procedure CheckLeadMotion;
var
  V: TDogViews;
  I,Start: Integer;
  A,B: TLeadLine;
  Fit: TLeadFit;
  Prev: array[0..124] of TVector3;
begin
  V:=Default(TDogViews);
  V.Count:=1;
  V.Items[0]:=Animal(20,dbLabrador,ddNear,True);
  with V.Items[0] do
  begin
    Position:=Vector3(-0.49,0,0.78);
    Hand:=Vector3(-0.29,0.95,0.16);
    TrackLead(Guide,TVector3.Zero,Vector3(0,0,1),Position);
    G.Build(Dogs,V);
    Start:=G.VertexCount-Length(Prev);
    for I:=0 to High(Prev) do Prev[I]:=G.Point(Start+I);
    Forward:=Vector3(1,0,0);
    G.Build(Dogs,V);
    for I:=0 to High(Prev) do Check((Prev[I]-G.Point(Start+I)).Length<1e-5,
      'handle twisted with the turning animal');
    Fit.Ring:=Position+Vector3(0,0.61,0);
    Fit.Nose:=Position+Vector3(0,0.68,0.21);
    Fit.Withers:=0.59;
    Fit.Crown:=0.76;
    ShapeLead(Guide,Fit,Hand,Vector3(0.20,0,-0.6199).Normalize,LeadSteps,A);
    ShapeLead(Guide,Fit,Hand,Vector3(0.20,0,-0.6201).Normalize,LeadSteps,B);
    for I:=0 to LeadSteps do Check((A[I]-B[I]).Length<0.0002,
      'strap flipped when hand and collar aligned');
  end;
end;

procedure ContactTests;
var
  M: ^TDogModel; S: TDogShadow; Pose: TDogPose;
  Breed: TDogBreed; Motion: TDogMotion;
  K,I,J,Air,Stance: Integer;
  Detail: TDogDetail;
  P: TVector3;
begin
  Motion:=Default(TDogMotion);
  Motion.Speed:=6;
  Motion.Pitch:=0.208;
  Motion.Bank:=-0.057;
  for Breed:=Low(Breed) to High(Breed) do begin
    M:=@Dogs.Models[Breed];
    Air:=0; Stance:=0;
    for I:=0 to 3 do begin
      J:=DogFirstLeg+I*DogLegBones+3;
      P:=M^.Rest[J];
      Check((M^.PadRadius[I]>0.14*M^.Withers) and (M^.PadRadius[I]<0.256*M^.Withers),
        'missing or excessive footprint');
      Check(M^.PadRadius[I]>1.82*Abs(M^.Rest[J+1].Z-P.Z),'toe contact too short');
      Motion.Ground[I]:=Motion.Pitch*P.Z+Motion.Bank*P.X;
    end;
    for K:=0 to 95 do begin
      Motion.Phase:=K/96;
      Motion.Clock:=2+0.125*K;
      PoseDog(M^,Motion,Pose);
      PlaceDog(Pose.Bones,Vector3(46,8,232),Vector3(0,0,1));
      ReadDogShadow(M^,Pose,Motion,8,S);
      P:=DogWeightedPoint(Pose.Bones,M^.TagBind,M^.TagPivot);
      Check((P-DogPoint(Pose.Bones[DogTagBone],M^.TagPivot)).Length<0.0001,
        'pendant detached from collar');
      Check((Abs(Pose.Bones[DogTagBone].Y.LengthSqr-1)<0.0001)
        and (Pose.Bones[DogTagBone].Y.Y>0.82),'pendant stretched or upside down');
      Check((M^.Breed=Breed) and (S.Body.TailMidRadius>0.02),'missing tail profile');
      for J:=0 to 1 do
      begin
        I:=9+2*J;
        P:=DogPoint(Pose.Bones[I],M^.Rest[I]);
        Check((P-S.Body.TailBend[J]).Length<0.0001,'tail joint mismatch');
        with M^.Mesh[ddNear] do with Vertices[M^.Crown[J+1]] do
          P:=DogWeightedPoint(Pose.Bones,Palette[Blend],Position);
        Check((P-S.Body.EarTip[J]).Length<0.0001,'ear tip mismatch');
      end;
      for J:=0 to 3 do
        Check((S.Body.Part[4+2*J].B-S.Body.Part[5+2*J].A).Length<0.0001,
          'discontinuous limb in packed shadow');
      { A vertex outside this cylinder or sphere is seen a second time
        by screen-space shadow rays. Check the real fur in each LOD. }
      if K mod 6=0 then
        for Detail:=Low(Detail) to High(Detail) do with M^.Mesh[Detail] do
        begin
          for J:=0 to High(Vertices) do with Vertices[J] do
          begin
            P:=DogWeightedPoint(Pose.Bones,Palette[Blend],Position)-S.Body.Center;
            Check((P.LengthSqr<Sqr(S.Body.Radius)) and (Abs(P.Y)<S.Body.HalfHeight)
              and (Sqr(P.X)+Sqr(P.Z)<Sqr(S.Body.HalfWidth)), 'second shadow on coat');
          end;
        end;
      Check((S.AmbientRadius>0.24) and (Abs(S.AmbientAxis.Length-1)<0.0001)
        and (Abs(S.AmbientCenter.Y-8)<0.00001) and (S.AmbientStrength>0.05),'torso support');
      for I:=0 to 3 do with S.Pad[I] do begin
        Check((Pressure>=0) and (Pressure<=1),'foot pressure range');
        Check(Abs(Center.Y-8-Motion.Pitch*Pose.Paw[I].Z-Motion.Bank*Pose.Paw[I].X)<0.00001,
          'ground contact on wrong plane');
        if Pose.Stance[I] then begin
          Check(Radius>0.039,'no contact during stance');
          Check(Abs(Radius-M^.PadRadius[I])<0.00001,'pad size changes between steps');
          Check((Abs(Direction.Length-1)<0.0001) and
            ((Direction-Pose.Bones[DogFirstLeg+DogLegBones*I+3].Z).Length<0.0001),
            'contact axis differs from planted pose');
          Inc(Stance);
        end;
        if Radius=0 then begin
          Check(not Pose.Stance[I],'airborne support');
          Inc(Air);
        end;
      end;
      for I:=0 to High(S.Body.Part) do with S.Body.Part[I] do begin
        Check((Radius>0) and ((B-A).Length>0.005),'degenerate shadow');
        Check(((A-S.Body.Center).Length+Radius<=S.Body.Radius+0.0001) and
          ((B-S.Body.Center).Length+Radius<=S.Body.Radius+0.0001) and
          (S.Body.Radius<1.96),'clipped capsule');
      end;
    end;
    Check((Air>0) and (Stance>0),'suspended foot casts a permanent contact');
  end;
end;

procedure Transitions;
var A,B,C,D,E: TDogViews; I,Count,Alone: Integer; P: TVector3; S: TDogShadow;
begin
  A:=Default(TDogViews);
  A.Count:=1;
  A.Items[0]:=Animal(1,dbShepherd,ddNear,True);
  Tick(A);
  if FutureFramesEnabled then begin
    Check(not Batch.Visible,'issued job visible in same frame');
    Check(not Pipeline.IsCurrent(A),'submitted pose counted as published');
    Sleep(5);
    Pipeline.Present(A,Frame);
    Check(not Batch.Visible,'issued job consumed in same frame');
  end;
  Take(A);
  Check(Batch.Visible,'first dog missing');
  Check(Pipeline.IsCurrent(A),'published pose marked stale');
  B:=A;
  B.Items[0].Motion.Clock:=B.Items[0].Motion.Clock+1/30;
  Check(not Pipeline.IsCurrent(B),'motion step ignored by capture');
  Alone:=Pipeline.Triangles;
  Check(Alone>Length(Dogs.Models[dbShepherd].Mesh[ddNear].Indices) div 3,'missing lead triangles');
  Count:=Pipeline.Published;
  for I:=1 to 5 do Tick(A);
  Check(Count=Pipeline.Published,'unchanged frame was rebuilt');
  B:=A;
  B.Count:=3;
  B.Items[1]:=B.Items[0];
  B.Items[0]:=Animal(5,dbCorgi,ddMedium,True);
  B.Items[2]:=Animal(1,dbLabrador,ddFar,False);
  Tick(B);
  Check(Batch.Visible and (Pipeline.LastView.Count>=1),'adding an actor blanks the pack');
  Take(B);
  G.Build(Dogs,B);
  Check(G.TriangleCount=Pipeline.Triangles,'stale topology for a mixed pack');
  C:=B;
  C.Items[0]:=B.Items[1];
  C.Items[1]:=B.Items[2];
  C.Count:=2;
  Tick(C);
  G.Build(Dogs,C);
  Check(Batch.Visible,'removing one dog blanks the pack');
  Check(Pipeline.LastView.Count=2,'culled dog still displayed');
  for I:=0 to 1 do begin
    Pipeline.ReadShadow(I,S);
    Check((S.Body.Center-G.Shadows[I].Body.Center).Length<0.0001,'wrong shadow after removal');
  end;
  Check(Pipeline.Triangles=G.TriangleCount,'previous actor indices left after cull');
  Tick(A);
  Check(Batch.Visible and (Pipeline.LastView.Count=1),'removed a dog with the same serial in the other role');
  Check(Pipeline.Triangles=Alone,'removing loose dog removed lead indices');
  A.Items[0].Motion.Clock:=2;
  Tick(A);
  D:=A;
  P:=D.Items[0].Position+Vector3(21,0,0);
  D.Items[0].Position:=P;
  D.Items[0].Hand:=D.Items[0].Hand+Vector3(21,0,0);
  Tick(D);
  if FutureFramesEnabled then Check(not Batch.Visible,'old location lingered after teleport');
  Take(D);
  Check((Pipeline.LastView.Items[0].Position-P).Length<0.001,'teleport revived old pose');
  D.Items[0].Motion.Clock:=3;
  Tick(D);
  Pipeline.Invalidate;
  E:=Default(TDogViews);
  Sleep(10);
  Tick(E);
  Check(not Batch.Visible and (Pipeline.Triangles=0),'stale job survived invalidation');
  Take(B);
  Tick(E);
  Check(not Batch.Visible and (Pipeline.Triangles=0),'hidden pack draws triangles');
  Count:=Pipeline.Published;
  for I:=1 to 90 do Tick(E);
  Check(Count=Pipeline.Published,'empty pack submitted geometry');
end;

var Source: TStream; Path: String;
begin
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExpandFileName(ExtractFilePath(Path)+'..'));
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Dogs:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    Batch:=TDogBatch.Create(nil);
    Pipeline:=TDogFramePipeline.Create(Dogs,Batch);
    G:=TDogGeometry.Create;
    ContactTests;
    PaletteTests;
    CheckCatalogueChange(Path);
    CheckPin;
    CheckLeadMotion;
    Transitions;
    Writeln('PASS dog batch ',Assertions,' checks, async=',FutureFramesEnabled,
      ', published=',Pipeline.Published,', rejected=',Pipeline.Dropped);
  finally Pipeline.Free; Batch.Free; G.Free; Dogs.Free end;
end.
