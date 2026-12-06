unit GameRemoteBikeConfig;
{$mode objfpc}{$H+}
interface

{ Network configs are descriptions, never file-loading instructions. This
  CPU-only boundary is shared by public relay and private rooms. Local editor
  loading deliberately keeps its full file/model support. }
function SanitizeRemoteBikeConfig(const Input:string;out Output,ErrorText:string):Boolean;

implementation
uses BikeFamilies, RiderBodyParameters, SysUtils,Classes,Math,fpjson,jsonparser;

procedure Require(B:Boolean);
begin if not B then raise Exception.Create('Invalid remote bike configuration');end;

procedure CheckJSONBudget(const S:string);
var I,Depth:Integer;Quoted,Escaped:Boolean;
begin
  Require((Length(S)>0)and(Length(S)<=65536));
  Depth:=0;Quoted:=False;Escaped:=False;
  for I:=1 to Length(S)do
    if Quoted then begin
      if Escaped then Escaped:=False
      else if S[I]='\'then Escaped:=True
      else if S[I]='"'then Quoted:=False;
    end else case S[I]of
      '"':Quoted:=True;
      '{','[':begin Inc(Depth);Require(Depth<=12)end;
      '}',']':begin Dec(Depth);Require(Depth>=0)end;
    end;
  Require((Depth=0)and not Quoted);
end;

procedure CheckTree(D:TJSONData);
var I:Integer;Names:TStringList;V:Double;
begin
  if D is TJSONObject then begin
    Require(D.Count<=128);
    Names:=TStringList.Create;
    try
      Names.CaseSensitive:=False;Names.Sorted:=True;
      for I:=0 to D.Count-1 do begin
        Require(Names.IndexOf(TJSONObject(D).Names[I])<0);
        Names.Add(TJSONObject(D).Names[I]);CheckTree(D.Items[I]);
      end;
    finally Names.Free end;
  end else if D is TJSONArray then begin
    Require(D.Count<=128);
    for I:=0 to D.Count-1 do CheckTree(D.Items[I]);
  end else if D.JSONType=jtNumber then begin
    V:=D.AsFloat;Require(not IsNan(V)and not IsInfinite(V)and(Abs(V)<=4294967295.0));
  end;
end;

function ObjectAt(O:TJSONObject;const Key:string):TJSONObject;
var D:TJSONData;
begin
  Result:=nil;if O=nil then Exit;D:=O.Find(Key);
  if D<>nil then begin Require(D is TJSONObject);Result:=TJSONObject(D)end;
end;

procedure Numbers(Source,Dest:TJSONObject;const Keys:string;Lo,Hi:Double;Integers:Boolean=False);
var Names:TStringList;Key:string;D:TJSONData;V:Double;
begin
  if Source=nil then Exit;
  Names:=TStringList.Create;
  try
    Names.Delimiter:=',';Names.StrictDelimiter:=True;Names.DelimitedText:=Keys;
    for Key in Names do begin
      D:=Source.Find(Key);if D=nil then Continue;
      Require(D.JSONType=jtNumber);V:=D.AsFloat;
      Require(not IsNan(V)and not IsInfinite(V)and(V>=Lo)and(V<=Hi));
      if Integers then begin Require(Frac(V)=0);Dest.Add(Key,Round(V))end
      else Dest.Add(Key,V);
    end;
  finally Names.Free end;
end;

procedure Booleans(Source,Dest:TJSONObject;const Keys:string);
var Names:TStringList;Key:string;D:TJSONData;
begin
  if Source=nil then Exit;
  Names:=TStringList.Create;
  try
    Names.Delimiter:=',';Names.StrictDelimiter:=True;Names.DelimitedText:=Keys;
    for Key in Names do begin
      D:=Source.Find(Key);if D=nil then Continue;
      Require(D.JSONType=jtBoolean);Dest.Add(Key,D.AsBoolean);
    end;
  finally Names.Free end;
end;

procedure NumberArray(Source,Dest:TJSONObject;const Key:string;MaxCount:Integer;Lo,Hi:Double;Integers:Boolean=False);
var D:TJSONData;A:TJSONArray;I:Integer;V:Double;
begin
  D:=Source.Find(Key);if D=nil then Exit;
  Require((D is TJSONArray)and(D.Count<=MaxCount));A:=TJSONArray.Create;
  try
    for I:=0 to D.Count-1 do begin
      Require(D.Items[I].JSONType=jtNumber);V:=D.Items[I].AsFloat;
      Require(not IsNan(V)and not IsInfinite(V)and(V>=Lo)and(V<=Hi));
      if Integers then begin Require(Frac(V)=0);A.Add(Round(V))end else A.Add(V);
    end;
    Dest.Add(Key,A);A:=nil;
  finally A.Free end;
end;

procedure Component(const Name:string;Source,Dest:TJSONObject);
var S,O:TJSONObject;
begin
  S:=ObjectAt(Source,Name);if S=nil then Exit;
  O:=TJSONObject.Create;Dest.Add(Name,O);
  if Name='Frame'then begin
    Numbers(S,O,'SeatTubeLength,HeadTubeLength,ChainstayLength,Wheelbase,Stack,Reach,EffectiveTopTubeLength,SeatStayJctHeight',0,2000);
    Numbers(S,O,'SeatTubeAngle,HeadTubeAngle',30,100);
    Numbers(S,O,'BBDrop,TopTubeSlope',-150,150);
    Numbers(S,O,'TopTubeHTRatio,DownTubeHTRatio,TopTubeSeatRatio,SeatStayJctRatio',0,1.5);
    Numbers(S,O,'BBShellWidth,RearDropoutSpacing,FrontDropoutSpacing',20,300);
    Numbers(S,O,'DownTubeDia,SeatTubeDia,TopTubeDia,HeadTubeDia,ChainstayDia,SeatstayDia',1,150);
    Numbers(S,O,'RearTravel',0,300);Numbers(S,O,'AeroTubeRatio',1,2.5);
  end else if Name='Fork'then begin
    Numbers(S,O,'ForkAxleToCrown',100,1000);
    Numbers(S,O,'ForkRake,ForkTravel,HeadsetSpacer,StemLength',0,300);
    Numbers(S,O,'ForkBladeDia,ForkTipDia,StemDia',1,150);
    Numbers(S,O,'StemAngle',-85,85);
  end else if(Name='Seat')or(Name='DropBar')then begin
    Booleans(S,O,'UseModel');
    Numbers(S,O,'ModelScale',0.1,3);
    Numbers(S,O,'ModelOffsetX,ModelOffsetY,ModelOffsetZ',-500,500);
    Numbers(S,O,'ModelRotX,ModelRotY,ModelRotZ',-180,180);
    if Name='Seat'then begin
      Numbers(S,O,'SeatpostExtension',0,800);Numbers(S,O,'SaddleOffset',-300,300);
      Numbers(S,O,'SaddleLength,SaddleWidth',50,500);Numbers(S,O,'SeatpostDia',1,100);
      Booleans(S,O,'ModelHasPost,UseBoneAngle');
      O.Add('ModelURL','bike/seat.glb');O.Add('RodBone','seat_rod');
    end else begin
      Booleans(S,O,'ShowHoods,AeroBars');
      Numbers(S,O,'AeroRise',20,120);Numbers(S,O,'AeroReach',180,300);
      Numbers(S,O,'AeroSpacing',140,280);Numbers(S,O,'Flare',0,30);
      Numbers(S,O,'AeroGripAngle',15,65);Numbers(S,O,'AeroPadLength',80,150);
      Numbers(S,O,'AeroPadTilt',0,20);
      Numbers(S,O,'BarWidth',200,1000);Numbers(S,O,'BarDrop,BarReach,HoodLength',1,350);
      Numbers(S,O,'HoodAngle',-90,90);Numbers(S,O,'TapeColor',-1,$FFFFFF,True);
      { Only bundled models. Keep the model and presence of an integral stem
        together: accepting a foreign path with ModelHasStem=False used to
        produce two stems after falling back to the ordinary bundled bar. }
      if SameText(S.Get('ModelURL',''),'bike/dropbar-classic.glb')then begin
        O.Add('ModelURL','bike/dropbar-classic.glb');O.Add('ModelHasStem',False);
      end else begin
        O.Add('ModelURL','bike/dropbar.glb');O.Add('ModelHasStem',True);
      end;
      O.Add('ModelSteererBone','fork_stock');
    end;
  end else if Name='FlatBar'then begin
    Numbers(S,O,'FlatBarWidth',200,1200);Numbers(S,O,'FlatBarRise',0,300);
    Numbers(S,O,'FlatBarSweep',-85,85);Numbers(S,O,'GripColor',-1,$FFFFFF,True);
  end else if Name='Wheels'then begin
    Booleans(S,O,'DiscBrakes,RimBrakes,KnobbyTires,VBrakes');
    Numbers(S,O,'WheelRadius',100,600);Numbers(S,O,'TireWidth,FrontRimHeight,RearRimHeight,HubWidth',1,250);
    Numbers(S,O,'SpokeCount',4,64,True);
  end else if Name='Crankset'then begin
    Numbers(S,O,'CrankLength',80,250);Numbers(S,O,'ChainringRadius',10,150);
    Numbers(S,O,'ChainringTeeth,InnerChainringTeeth',10,80,True);Numbers(S,O,'QFactorHalf',30,150);
    Numbers(S,O,'PedalCenterOffset',10,100);Numbers(S,O,'Chainline',30,80);
    Booleans(S,O,'UseModels,SingleChainring');
    O.Add('ModelPathR','bike/cranks/crank_r.glb');O.Add('ModelPathL','bike/cranks/crank_l.glb');
    O.Add('CrankTexturePathR','');O.Add('CrankTexturePathL','');
  end else if Name='Drivetrain'then begin
    Booleans(S,O,'FixedGear');
    Numbers(S,O,'CassetteSprocketCount',1,13,True);Numbers(S,O,'CassetteWidth',1,80);
    NumberArray(S,O,'CassetteSprockets',13,10,150);NumberArray(S,O,'CassetteTeeth',13,5,80,True);
    O.Add('CassetteTexturePath','');
  end else if Name='Animation'then begin
    Numbers(S,O,'CrankCycleInterval',0.2,10);Numbers(S,O,'RiderWeight',20,250);
    Numbers(S,O,'BikeWeight',2,60);Numbers(S,O,'DragCoefficient',0.05,2);
    Numbers(S,O,'FrontalArea',0.05,2);Numbers(S,O,'RollingResistance',0.001,0.1);
  end;
end;

procedure Choice(Source,Dest:TJSONObject;const Key,Allowed,DefaultValue:string);
var Value:string;D:TJSONData;
begin
  Value:=DefaultValue;D:=Source.Find(Key);
  if D<>nil then begin Require(D.JSONType=jtString);Value:=D.AsString end;
  Require((Length(Value)<=32)and(Pos('|',Value)=0)and(Pos('|'+Value+'|',Allowed)>0));
  Dest.Add(Key,Value);
end;
procedure AppearanceConfig(Root,Safe:TJSONObject);
const Slots:array[0..4]of string=('top','bottom','outer','feet','head');
  Options:array[0..4]of string=('||tshirt|sweatshirt|tank_top|crop_top|','||trousers|jeans|shorts|short_skirt|',
    '||jacket|coat|loose_jacket|raincoat|','||sneakers|boots|loafers|','||beanie|cap|bucket|');
var S,O,W,T:TJSONObject;D:TJSONData;A,B:TJSONArray;I:Integer;Hex:string;Ch:Char;
begin
  S:=ObjectAt(Root,'appearance');if S=nil then Exit;
  O:=TJSONObject.Create;Safe.Add('appearance',O);
  W:=ObjectAt(S,'wardrobe');if W<>nil then begin
    T:=TJSONObject.Create;O.Add('wardrobe',T);
    for I:=0 to High(Slots)do Choice(W,T,Slots[I],Options[I],'');
  end;
  Choice(S,O,'hair','|bald|short|swept|curly|ponytail|buzz|parted|coils|medium|braid|long_braid|double_braids|dreadlocks|','short');
  Choice(S,O,'headwear','|none|helmet|bandana|cap|','helmet');
  Choice(S,O,'beard','|none|stubble|short|full|goatee|','none');
  Choice(S,O,'mustache','|none|pencil|classic|handlebar|','none');
  D:=S.Find('dyes');if D<>nil then begin
    Require((D is TJSONArray)and(D.Count<=7));A:=TJSONArray(D);B:=TJSONArray.Create;O.Add('dyes',B);
    for I:=0 to A.Count-1 do begin
      Require(A.Items[I].JSONType=jtString);Hex:=A.Strings[I];
      Require((Hex='')or(Length(Hex)=6));
      for Ch in Hex do Require(Ch in['0'..'9','a'..'f','A'..'F']);
      B.Add(Hex);
    end;
  end;
end;

function SanitizeRemoteBikeConfig(const Input:string;out Output,ErrorText:string):Boolean;
const CompNames:array[0..8]of string=('Frame','Fork','DropBar','FlatBar','Seat','Wheels','Crankset','Drivetrain','Animation');
  ColorNames:array[0..12]of string=('Frame','FrameSpec','Chrome','ChromeSpec','Dark','Tire','Seat','Tape','Spoke','Rim','RimSpec','TireSpec','FrameAccent');
var Data:TJSONData;Root,Safe,S,O,C:TJSONObject;Name,Preset,Path,Color:string;Ch:Char;Garment:TJSONObject;
begin
  Output:='';ErrorText:='';Result:=False;Data:=nil;Safe:=nil;
  try
    try
      CheckJSONBudget(Input);Data:=GetJSON(Input);Require(Data is TJSONObject);CheckTree(Data);
      Root:=TJSONObject(Data);Safe:=TJSONObject.Create;Safe.Add('version',2);
      S:=ObjectAt(Root,'params');Preset:='road';
      if S<>nil then begin
        Preset:=LowerCase(S.Get('Preset','road'));
        if not IsKnownBikePreset(Preset)then Preset:='road';
      end;
      Safe.Add('params',TJSONObject.Create(['Preset',Preset]));
      S:=ObjectAt(Root,'colors');
      if S<>nil then begin
        O:=TJSONObject.Create;Safe.Add('colors',O);
        Booleans(S,O,'FrameAccentOn');
        Numbers(S,O,'FramePaintPattern',0,2,True);
        for Name in ColorNames do begin
          if S.Find(Name)=nil then Continue;
          Require((S.Find(Name)is TJSONArray)and(S.Find(Name).Count=3));
          NumberArray(S,O,Name,3,0,1);
        end;
      end;
      S:=ObjectAt(Root,'components');C:=TJSONObject.Create;Safe.Add('components',C);
      for Name in CompNames do Component(Name,S,C);
      S:=ObjectAt(Root,'tripoRider');
      if S<>nil then begin
        O:=TJSONObject.Create;Safe.Add('tripoRider',O);
        { Never resolve the sender's path. The basename only migrates the old
          sex preset; all remote bodies use the fixed packaged shared model. }
        Path:=StringReplace(S.Get('path',''), '\','/',[rfReplaceAll]);
        Path:=Copy(Path,LastDelimiter('/',Path)+1,MaxInt);
        O.Add('path','castle-data:/avatars/RIDER.glb');
        O.Add('body',WriteRiderBody(ReadRiderBody(ObjectAt(S,'body'),
          DefaultRiderBody(Ord(SameText(Path,'FEM.glb'))))));
        Garment:=ObjectAt(S,'garment');if Garment<>nil then begin
          C:=TJSONObject.Create;O.Add('garment',C);
          Numbers(Garment,C,'seed,revision',0,4294967295.0,True);
          Numbers(Garment,C,'ease,length_ease',-1,1);Booleans(Garment,C,'adjusted');
        end;
        Numbers(S,O,'scale',0.5,1.5);Numbers(S,O,'yaw',-180,180);Numbers(S,O,'pedalDir',-1,1,True);
        Booleans(S,O,'showRider');Numbers(S,O,'ankleOffX,ankleOffY,ankleOffZ',-100,100);
        Numbers(S,O,'stanceHalf',0,250);Numbers(S,O,'footYawDeg',-45,45);
        Numbers(S,O,'bulk,belly',-0.5,1);Numbers(S,O,'heightScale',-0.4,0.4);
        Numbers(S,O,'legLen,armLen,shoulderWidth,pelvisWidth,torsoLen',0,1.5);
        Numbers(S,O,'roughnessK,metallicK',0,5);Numbers(S,O,'helmetPitchX',-60,60);
        if S.Find('helmetColor')<>nil then begin
          Color:=S.Get('helmetColor','');Require(Length(Color)<=7);
          for Ch in Color do Require(Ch in['#','$','0'..'9','a'..'f','A'..'F']);
          O.Add('helmetColor',Color);
        end;
      end;
      AppearanceConfig(Root,Safe);
      S:=ObjectAt(Root,'hud');
      if S<>nil then begin O:=TJSONObject.Create;Safe.Add('hud',O);Numbers(S,O,'ftp',0,2000) end;
      Output:=Safe.AsJSON;Result:=True;
    except
      ErrorText:='Invalid remote bike configuration';Output:='';
    end;
  finally Safe.Free;Data.Free end;
end;
end.
