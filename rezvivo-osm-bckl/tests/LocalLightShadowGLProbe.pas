program LocalLightShadowGLProbe;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleFilesUtils, CastleWindow, CastleViewport, CastleCameras, CastleProjection,
  CastleScene, CastleVectors, CastleImages, CastleLog, CastleRenderOptions,
  CastleTransform, X3DNodes, X3DFields, SceneDaylight, Osm3dFixedLights, GameScreenFX, GamePedestrianShadow,
  GameLocalLightShadows, Osm3dGroundContacts, GameDogModels, GameDogMotion, GameDogShadow;

type
  TSample=record Left,Right,Contact,Clear:Integer end;
var
  Window:TCastleWindow;
  View:TCastleViewport;
  Camera:TCastleCamera;
  FX:TScreenFX;
  Root:TX3DRootNode;
  Scene:TCastleScene;
  Output:string;
  Animal:TDogShadow;

procedure Box(const Size,Position:TVector3;Floor:Boolean;WallAngle:Single=0);
var T:TTransformNode; S:TShapeNode; A:TAppearanceNode; B:TBoxNode;
  E:TEffectNode; P:TEffectPartNode;Lamps:TFixedLampPoints;Walls:TBeamWalls;
begin
  T:=TTransformNode.Create;T.Translation:=Position;Root.AddChildren(T);
  S:=TShapeNode.Create;T.AddChildren(S);B:=TBoxNode.Create;S.Geometry:=B;
  B.Size:=Size;
  A:=TAppearanceNode.Create;S.Appearance:=A;A.Material:=TMaterialNode.Create;
  E:=TEffectNode.Create;E.Language:=slGLSL;A.FdEffects.Add(E);
  P:=TEffectPartNode.Create;P.ShaderType:=stFragment;
  P.Contents:='void PLUG_fragment_end(inout vec4 c){c.rgb=vec3(0.39);}';
  E.SetParts([P]);
  if WallAngle<>0 then begin
    T.Rotation:=Vector4(0,1,0,WallAngle);
    SetLength(Walls,1);
    Walls[0].A:=Vector3(0,-Size.Y/2,-Size.Z/2);
    Walls[0].B:=Vector3(0,-Size.Y/2, Size.Z/2);
    Walls[0].HeightA:=Size.Y;Walls[0].HeightB:=Size.Y;
    RegisterBeamWalls(S,Walls);
  end;
  if Floor then begin
    SetLength(Lamps,2);
    Lamps[0]:=Vector4(-2.4,3.05,0,6);
    Lamps[1]:=Vector4( 2.4,3.05,0,6);
    RegisterFixedLamps(S,Lamps);
  end;
end;

procedure Check(Condition:Boolean;const Reason:string);
begin if not Condition then raise Exception.Create(Reason) end;

procedure AddPerson(Shift:Single);
var Pose:TPersonShadowPose;I,J:Integer;X:Single;
begin
  { The feet straddle the clear floor sample for two opposing lamps.
    No mesh in this spot can supply a shadow through the depth buffer. }
  Pose.Scale:=1;
  Pose.Point[1]:=Vector3(0,0.93,-1.31);
  Pose.Point[2]:=Vector3(0,1.47,-1.31);
  Pose.Point[3]:=Vector3(0,1.60,-1.31);
  for I:=0 to 1 do begin
    J:=4+7*I;X:=0.11*(2*I-1);
    Pose.Point[J]:=Vector3(1.7*X,1.40,-1.31);
    Pose.Point[J+1]:=Vector3(2*X,1.12,-1.31);
    Pose.Point[J+2]:=Vector3(2*X,0.85,-1.31);
    Pose.Point[J+3]:=Vector3(X,0.89,-1.31);
    Pose.Point[J+4]:=Vector3(X,0.48,-1.29);
    Pose.Point[J+5]:=Vector3(X,0.09,-1.31);
    Pose.Point[J+6]:=Vector3(X,0.05,-1.45);
  end;
  for I:=1 to PersonShadowJoints do Pose.Point[I].X+=Shift;
  FinishPersonShadow(Pose);
  FX.LocalShadows.ConsiderPerson(TMatrix4.Identity,Pose);
end;

{ Channel 1 is the bike, 2 the car, 3 both, 4 car plus a local bot. }
function Sample(const Name:string;Lights:Integer;Shadows:Boolean;Channel:Integer=0;People:Integer=0;Foot:Boolean=False;Dog:Boolean=False;
  Pressure:Single=1;Underside:Boolean=False):TSample;
var Beams:TRideBeams;Bots:TBotHeadlights;Img:TRGBImage;Count,Offered:Integer;
  function Red(X,Z:Single):Integer;
  var I,J,T:Integer;
  begin
    T:=0;
    for I:=-3 to 3 do for J:=-3 to 3 do
      Inc(T,Img.PixelPtr(Round(Img.Width*(0.5+X/8))+I,Round(Img.Height*(0.5+Z/5))+J)^.X);
    Result:=T div 49;
  end;
begin
  Beams:=Default(TRideBeams);Bots:=Default(TBotHeadlights);
  Count:=0;
  if Channel<>0 then begin
    Beams[0].Origin:=Vector3(-4.0,0.92,-1.85);
    Beams[0].Direction:=Vector3(1,0,0);
    Beams[0].Power:=0.8;
    Beams[1].Origin:=Vector3(4.0,0.92,-1.85);
    Beams[1].Direction:=Vector3(-1,0,0);
    Beams[1].Power:=0.8;
    if Channel=4 then begin Bots[0]:=Beams[0];Count:=1 end;
    if Channel in [2,4] then Beams[0].Power:=0;
    if Channel=1 then Beams[1].Power:=0;
  end;
  FX.ProbeLampLimit:=Lights;
  FX.UpdateDaylight(Beams,Bots,Count);
  FX.BeginLocalShadows(Shadows,True,Beams,Bots,Count);
  for Offered:=0 to People-1 do AddPerson(Offered*0.25);
  if Dog then FX.LocalShadows.ConsiderBody(Animal.Body);
  if Foot then FX.LocalShadows.Ground.Offer(Vector3(0,0,-1.35),0.14,TVector3.Zero,Pressure);
  if Underside then FX.LocalShadows.Ground.ShadeBody(Vector3(0,0,-1.35),Vector3(1,0,0),0.45,0.17);
  FX.LocalShadows.Publish;
  Check(FX.LocalShadows.GroundCount=(Ord(Foot)+Ord(Underside))*Ord(Shadows),'stale ground contact in '+Name);
  Check(FX.LocalShadows.PersonCount=Ord(Shadows)*Min(People+Ord(Dog),PersonShadowLimit),
    'stale or truncated pedestrian shadow list');
  Img:=Window.SaveScreen;Img.Free;
  Img:=Window.SaveScreen;
  try
    SaveImage(Img,Output+Name+'.png');
    if Channel=0 then begin
      Result.Left:=Red(-1.06,0);
      Result.Right:=Red(1.06,0);
    end else begin
      Result.Left:=Red(-1.06,1.85);
      Result.Right:=Red(1.06,1.85);
    end;
    Result.Clear:=Red(0,1.35);
    Result.Contact:=Red(0.31,0);
    Writeln(Name,' ',Result.Left,' ',Result.Right,' ',Result.Clear,' ',Result.Contact);
  finally Img.Free end;
end;

{ A headlight grazing a ten-centimetre parapet. The far side used to
  contain 5-19 bright stripes per scanline depending on camera height. }
procedure Parapet;
var H,X,Y,NearLit,Behind,Leaked,Base:Integer;Dark,Flat,Cast:TRGBImage;
  function Draw(Power:Single;Shadows:Boolean):TRGBImage;
  var Beams:TRideBeams;Bots:TBotHeadlights;Deadline:QWord;
  begin
    Beams:=Default(TRideBeams);Bots:=Default(TBotHeadlights);
    Beams[1].Origin:=Vector3(0,1.15,0);
    Beams[1].Direction:=Vector3(0,0,-1);
    Beams[1].Power:=Power;
    FX.ProbeLampLimit:=0;
    Deadline:=GetTickCount64+2500;
    repeat
      FX.UpdateDaylight(Beams,Bots,0,Shadows);
      FX.BeginLocalShadows(Shadows,True,Beams,Bots,0);
      FX.LocalShadows.Publish;
      if FX.LocalShadows.WallCount=Ord(Shadows and (Power>0)) then Break;
      Check(GetTickCount64<Deadline,'worker failed to publish transformed wall');
      Sleep(1);
    until False;
    Result:=Window.SaveScreen;Result.Free;
    Result:=Window.SaveScreen;
  end;
begin
  Scene.Exists:=False;Root:=TX3DRootNode.Create;
  Box(Vector3(96,0.10,104),Vector3(0,-0.05,0),False);
  Box(Vector3(0.10,1,68),Vector3(3.90,0.50,0),False,0.371);
  Scene:=TCastleScene.Create(Window);Scene.Load(Root,True);View.Items.Add(Scene);
  Camera.ProjectionType:=ptPerspective;Camera.Perspective.FieldOfView:=Pi/4;
  for H in [4,6,9,13] do begin
    Camera.SetView(Vector3(16,H,16.7),Vector3(-16,-H,-31),Vector3(0,1,0));
    Dark:=nil;Flat:=nil;Cast:=nil;
    try
      Dark:=Draw(0,True);Flat:=Draw(1,False);Cast:=Draw(1,True);
      NearLit:=0;Behind:=0;Leaked:=0;
      for Y:=0 to Integer(Cast.Height)-1 do
        for X:=0 to Integer(Cast.Width)-1 do begin
          Base:=Dark.PixelPtr(X,Y)^.X;
          if X<Cast.Width*0.417 then begin
            if Cast.PixelPtr(X,Y)^.X>Base+20 then Inc(NearLit);
          end else if X>Cast.Width*0.54 then begin
            if Flat.PixelPtr(X,Y)^.X>Base+16 then Inc(Behind);
            if Cast.PixelPtr(X,Y)^.X>Base+7 then Inc(Leaked);
          end;
        end;
      Writeln('parapet ',H,' m, lit ',NearLit,' open ',Behind,' leaked ',Leaked);
      Check((NearLit>200) and (Behind>300),'missing reference headlight');
      Check(Leaked<=3,'striped light behind solid wall');
      SaveImage(Cast,Output+'parapet-'+IntToStr(H)+'.png');
    finally Dark.Free;Flat.Free;Cast.Free end;
  end;
end;

{ A porch casts onto its own wall even when its thin overhang has
  already left the depth buffer. The fixture sits 8 cm from the right end. }
procedure Porch;
var P,B:TFixedLampPoints;Wall:TShapeNode;Flat,Cast,Off:TRGBImage;
    Shadow,Open,Direct,Side,Dark,Shift:Integer;
  function Draw(Count:Integer;Shadows:Boolean):TRGBImage;
  var Beams:TRideBeams;Bots:TBotHeadlights;UntilTick:QWord;
  begin
    Beams:=Default(TRideBeams);Bots:=Default(TBotHeadlights);
    FX.ProbeLampLimit:=Count;
    UntilTick:=GetTickCount64+2500;
    repeat
      FX.UpdateDaylight(Beams,Bots,0,Shadows);
      FX.BeginLocalShadows(Shadows,True,Beams,Bots,0);
      FX.LocalShadows.Publish;
      Result:=Window.SaveScreen;
      if (Count=0) or (Result.PixelPtr(400,187)^.X>36) then Exit;
      Result.Free;
      Check(GetTickCount64<UntilTick,'porch light missing');
      Sleep(2);
    until False;
  end;
begin
  Scene.Exists:=False;Root:=TX3DRootNode.Create;
  Box(Vector3(11,7,0.10),Vector3(0,2,-0.05),False);
  Wall:=TTransformNode(Root.FdChildren[0]).FdChildren[0] as TShapeNode;
  SetLength(P,1);P[0]:=Vector4(0,0,0.22,-4.6);
  SetLength(B,1);B[0]:=Vector4(0,0.26,1.01,2);
  RegisterFixedLamps(Wall,P,B);
  Scene:=TCastleScene.Create(Window);Scene.Load(Root,True);View.Items.Add(Scene);
  Camera.ProjectionType:=ptOrthographic;Camera.Orthographic.Origin:=Vector2(0.5,0.5);
  Camera.Orthographic.Width:=8;Camera.Orthographic.Height:=5;
  Camera.SetView(Vector3(0,2,7),Vector3(0,0,-1),Vector3(0,1,0));
  Off:=nil;Flat:=nil;Cast:=nil;
  try
    Off:=Draw(0,True);Flat:=Draw(1,False);Cast:=Draw(1,True);
    SaveImage(Cast,Output+'porch.png');
    Dark:=Off.PixelPtr(345,325)^.X;
    Shadow:=Cast.PixelPtr(345,325)^.X;
    Open:=Flat.PixelPtr(345,325)^.X;
    Direct:=Cast.PixelPtr(345,192)^.X;
    Side:=Cast.PixelPtr(506,325)^.X;
    Writeln('porch ',Dark,' ',Shadow,' ',Open,' ',Direct,' ',Side);
    Check(Shadow<=Dark+6,'porch leaks onto upper floor');
    Check((Open>=Dark+12)and(Side>=Dark+10)and(Direct>=Dark+28),'lost porch illumination');
    for Shift:=1 to 25 do
      Check(Cast.PixelPtr(386+Shift*3,325)^.X+2>=Cast.PixelPtr(383+Shift*3,325)^.X,
        'porch penumbra reverses direction');
  finally Off.Free;Flat.Free;Cast.Free end;
end;

procedure CheckLimits;
var I,Used,N:Integer;Contacts:TGroundContacts;Grass:TGrassContactFrame;
    Rows:array[0..LocalShadowBaseRows-1] of TVector4;
begin
  Check(LocalShadowBikeRows(LocalShadowSmallBikes,LocalShadowBaseRows)+PersonShadowStride<=LocalShadowBaseRows,
    'mobile shadow budget');
  for I:=1 to LocalShadowBikeLimit do
    Check(LocalShadowBikeRows(I,512)-LocalShadowBikeRows(I-1,512)=
      IfThen(I<=LocalShadowDetailedBikes,LocalShadowStride,LocalShadowCompactStride),'bike pose offset');
  Contacts.Start(1,Vector3(8000,12,9),TMatrix4.Identity,True);
  Contacts.Offer(Vector3(8000,12,90),1);
  Contacts.Offer(Vector3(8000,12,10),0.1);
  Contacts.Offer(Vector3(8000,12,-99),0.1);
  Used:=0;Contacts.Publish(Grass,Rows,Used,N);
  Check((N=0) and (Grass.Count=0) and (Used=0),'behind camera or distant contact');
  for I:=32 downto 1 do Contacts.Offer(Vector3(8000,12,9-I*0.25),0.11);
  Used:=Length(Rows)-8;Contacts.Publish(Grass,Rows,Used,N);
  Check((N=3) and (Used=Length(Rows)) and (Grass.Count=GroundContactLimit),'short uniform budget');
  Check((Grass.Rows[2].Z=-0.25) and (Rows[High(Rows)-1].Z=-0.75),'nearest contacts');
  Contacts.Publish(Grass,Rows,Used,N);
  Check((N=0) and (Grass.Count=GroundContactLimit),'full lighting budget must preserve grass');
  Contacts.Start(1,Vector3(8000,12,9),TMatrix4.Identity,True);
  Contacts.ShadeBody(Vector3(8000,12,7),Vector3(1,0,0),0.37,0.16);
  Used:=0;Contacts.Publish(Grass,Rows,Used,N);
  Check((N=1) and (Used=4) and (Grass.Count=0) and (Rows[3].W<0),'floating body bent grass');
  Contacts.Offer(Vector3(8000,12,7),0.10,Vector3(1,0,0),0.2);
  Used:=0;Contacts.Publish(Grass,Rows,Used,N);
  Check((N=2) and (Used=6) and (Grass.Count=1) and (Abs(Grass.Rows[2].W-0.02)<0.0001)
    and (Abs(Rows[2].W-0.1)<0.0001) and (Abs(Rows[3].W-0.2)<0.0001)
    and (Rows[5].W<0),'lifted foot shrank the penumbra');
  Used:=Length(Rows)-4;Contacts.Publish(Grass,Rows,Used,N);
  Check((N=1) and (Rows[High(Rows)].W>0),'foot has priority over soft shading');
  Contacts.Reset;Contacts.Publish(Grass,Rows,Used,N);
  Check((Grass.Camera=0) and (Grass.Count=0) and (N=0),'stale camera');
end;

procedure CheckPressure(const Reference:TSample);
var S,Mid:TSample;
begin
  S:=Sample('firm',0,True,0,0,True);
  Mid:=Sample('light',0,True,0,0,True,False,0.4);
  Check((Mid.Clear>S.Clear+3) and (Mid.Clear<Reference.Clear-3),'paw pressure response');
  S:=Sample('soft',0,True,0,0,False,False,1,True);
  Check((S.Clear<Reference.Clear-3) and (S.Left>=Reference.Left-2)
    and (S.Right>=Reference.Right-2),'body contact limits');
end;

procedure CheckDog(const Reference:TSample);
var Models:TDogCatalogue;Pose:TDogPose;Motion:TDogMotion;S:TSample;
  Neutral,Changed:TRGBImage;
  Saved:TDogShadow;
  procedure CheckSilhouette(const Name:string);
  var X,Y,N:Integer;
  begin
    Sample(Name,2,True,0,0,False,True);
    Changed:=Window.SaveScreen;
    try
      N:=0;
      for Y:=0 to Integer(Neutral.Height)-1 do
        for X:=0 to Integer(Neutral.Width)-1 do
          if Abs(Integer(Neutral.PixelPtr(X,Y)^.X)-Integer(Changed.PixelPtr(X,Y)^.X))>8 then Inc(N);
      WriteLn(Name,' changed pixels ',N);
      Check(N>6,'missing articulated shadow of '+Name);
      Check(N<Integer(Neutral.Width*Neutral.Height) div 50,'unrelated shadow changed with '+Name);
    finally Changed.Free end;
    Animal:=Saved;
  end;
begin
  Models:=TDogCatalogue.Create;
  try
    Motion:=Default(TDogMotion);
    PoseDog(Models.Models[dbShepherd],Motion,Pose);
    PlaceDog(Pose.Bones,Vector3(0,0,-1.15),Vector3(1,0,0));
    ReadDogShadow(Models.Models[dbShepherd],Pose,Motion,0,Animal);
  finally Models.Free end;
  S:=Sample('dog',2,True,0,0,False,True);
  Check(S.Clear<Reference.Clear-15,'missing dog shadow under lamps');
  Check((Abs(S.Left-Reference.Left)<=3) and (Abs(S.Right-Reference.Right)<=3),
    'dog shadow affected unrelated pixels');
  { Keep the body, endpoints and lamps fixed. A straight cylinder
    from root to tip cannot respond to either of these changes. }
  Saved:=Animal;
  Neutral:=Window.SaveScreen;
  try
    Animal.Body.TailBend[0].Z+=0.12;
    Animal.Body.TailBend[1].Z+=0.16;
    CheckSilhouette('tail-bend');
    Animal.Body.EarTip[0].Z-=0.115;
    Animal.Body.EarTip[1].Z+=0.115;
    CheckSilhouette('ears');
  finally Neutral.Free end;
  Sample('walkers',2,True,0,3,False,True);
  S:=Sample('departed',2,True);
  Check(Abs(S.Clear-Reference.Clear)<=2,'dog shadow after leaving');
end;

var Bare,Planted,Empty,Unblocked,One,Two,Restored,Player,Car,Pair,BotPair,PlayerOpen,CarOpen:TSample;
    Person,Vacant:TSample;Img:TRGBImage;
begin
  if FileExists('data/props/dogs.bin') then
    ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExpandFileName('data'));
  Output:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));ForceDirectories(Output);
  LogFileName:=Output+'render.log';InitializeLog;
  CheckLimits;
  Window:=TCastleWindow.Create(nil);
  try
    Window.Visible:=False;Window.Width:=800;Window.Height:=500;
    if ParamCount>1 then Window.MultiSampling:=StrToInt(ParamStr(2));
    View:=TCastleViewport.Create(Window);View.FullSize:=True;Window.Controls.InsertFront(View);
    Camera:=TCastleCamera.Create(Window);View.Items.Add(Camera);View.Camera:=Camera;
    Camera.ProjectionType:=ptOrthographic;Camera.Orthographic.Origin:=Vector2(0.5,0.5);
    Camera.Orthographic.Width:=8;Camera.Orthographic.Height:=5;
    Camera.SetView(Vector3(0,7,0),Vector3(0,-1,0),Vector3(0,0,-1));
    Root:=TX3DRootNode.Create;
    Box(Vector3(9,0.10,6),Vector3(0,-0.05,0),True);
    Box(Vector3(0.38,1.05,1),Vector3(0,0.525,0),False);
    Box(Vector3(0.35,0.46,0.50),Vector3(0,0.23,-1.85),False);
    Scene:=TCastleScene.Create(Window);Scene.Load(Root,True);View.Items.Add(Scene);
    FX:=TScreenFX.Create(View);
    try
      FX.Enabled:=False;Window.Open;
      Img:=Window.SaveScreen;Img.Free;
      SetDaylightHour(23);
      Check(SunShadowWeight=0,'solar shadow at night');
      Empty:=Sample('none',0,True);
      Unblocked:=Sample('flat',2,False);
      One:=Sample('one',1,True);
      Two:=Sample('both',2,True);
      Restored:=Sample('restored',2,False);
      Check(Unblocked.Clear>Empty.Clear+50,'missing light');
      { In this linear reference scene a floor sample 3 metres below the
        lamps reads 154. Treating drFar as drFull moves the floor to 3.3 m
        and produces 146. Allow a few levels for texel centres and rounding. }
      Check(Abs(Unblocked.Clear-154)<=4,'world depth reconstructed in the wrong range');
      Check(Min(One.Left,One.Right)<Empty.Left+10,'first lamp shines through obstacle');
      Check(Max(One.Left,One.Right)>Empty.Left+25,'first lamp lost lit side');
      Check((Two.Left<Unblocked.Left-12) and (Two.Right<Unblocked.Right-12),'missing opposing shadows');
      Check((Two.Left>Empty.Left+25) and (Two.Right>Empty.Right+25),'one shadow removed both lights');
      Check(Two.Contact<Unblocked.Contact-25,'shadow detached from caster');
      Check(Abs(Two.Clear-Unblocked.Clear)<=3,'flat surface self-shadow');
      Check((Abs(Two.Left-Two.Right)<=4) and (Abs(Restored.Right-Unblocked.Right)<=2),'stale light state');
      PlayerOpen:=Sample('bike-open',0,False,1);
      CarOpen:=Sample('car-open',0,False,2);
      Player:=Sample('bike',0,True,1);
      Car:=Sample('car',0,True,2);
      Pair:=Sample('bike-car',0,True,3);
      BotPair:=Sample('bot-car',0,True,4);
      Check((PlayerOpen.Right>Player.Right+35) and (CarOpen.Left>Car.Left+35),'weak beam shadow');
      Check((Abs(PlayerOpen.Left-Player.Left)<=2) and (Abs(CarOpen.Right-Car.Right)<=2),'blocked source side');
      Check((Player.Left>Player.Right+14) and (Car.Right>Car.Left+14),'beam passed through obstacle');
      Check((Pair.Left>Car.Left+14) and (Pair.Right>Player.Right+14),'lost opposite beam');
      Check((Abs(Pair.Left-BotPair.Left)<3) and (Abs(Pair.Right-BotPair.Right)<3),'bot beam differs');
      CheckDog(Two);
      Person:=Sample('person',2,True,0,1);
      { Also fill the short uniform array used before a context is available. }
      Sample('crowd',2,True,0,PersonShadowLimit+2);
      Vacant:=Sample('clear',2,True);
      Check(Person.Clear<Two.Clear-35,'missing person shadow between feet');
      Check((Abs(Person.Left-Two.Left)<=3) and (Abs(Person.Right-Two.Right)<=3),
        'person shadow affected unrelated pixels');
      Check(Abs(Vacant.Clear-Two.Clear)<=2,'person shadow after leaving');
      FX.SetWorldSun(Vector3(0,1,0),True);FX.Enabled:=True;
      SetDaylightHour(12);
      Bare:=Sample('day-empty',0,True);
      CheckPressure(Bare);
      Planted:=Sample('day-foot',0,True,0,0,True);
      Check(Planted.Clear<Bare.Clear-15,'missing contact in daylight');
      Check(Abs(Planted.Left-Bare.Left)<2,'ground contact outside footprint');
      Vacant:=Sample('day-clear',0,True);
      Check(Abs(Vacant.Clear-Bare.Clear)<=2,'contact after leaving');
      Vacant:=Sample('day-disabled',0,False,0,0,True);
      Check(Abs(Vacant.Clear-Bare.Clear)<=2,'contact with shadows disabled');
      FX.Enabled:=False;FX.SetWorldSun(Vector3(0,1,0),False);SetDaylightHour(23);
      Parapet;
    Porch;
      SetDaylightHour(17.75);Check((SunShadowWeight>0) and (SunShadowWeight<1),'missing fade');
      SetDaylightHour(18);Check(SunShadowWeight=0,'evening horizon');
      SetDaylightHour(6);Check(SunShadowWeight=0,'morning horizon');
      SetDaylightHour(12);Check(SunShadowWeight=1,'noon shadow missing');
      Window.Close;
    finally FX.Free end;
  finally Window.Free end;
end.
