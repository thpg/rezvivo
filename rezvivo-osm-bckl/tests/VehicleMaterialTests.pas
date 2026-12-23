program VehicleMaterialTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,CastleVectors,CastleUriUtils,X3DNodes,X3DFields,X3DLoad,
 Osm3dVehicleData,Osm3dVehicleMaterial,Osm3dRtxMaterials;
type TVisitor=class
 Count,BodyCount,MarkedLenses,Panels:Integer;Remove:Boolean;Seen:TFPList;ExpectedLive:Single;Repaint:Boolean;
 procedure Visit(N:TX3DNode);
 procedure CheckAndStripRuntime(N:TX3DNode);
end;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S)end;
procedure TVisitor.CheckAndStripRuntime(N:TX3DNode);
var G:TAbstractGeometryNode;Attrs:TMFNode;I,K,Found,Fields:Integer;
    Attr:TFloatVertexAttributeNode;Value:Single;HasEnd:Boolean;
begin
  if Seen.IndexOf(N)>=0 then Exit;
  Seen.Add(N);
  G:=TAbstractGeometryNode(N);
  if not (G.Field('attrib') is TMFNode) then Exit;
  Attrs:=TMFNode(G.Field('attrib'));Found:=0;Fields:=0;
  for I:=Attrs.Count-1 downto 0 do begin
    if not (Attrs[I] is TFloatVertexAttributeNode) then Continue;
    Attr:=TFloatVertexAttributeNode(Attrs[I]);
    if Attr.NameField='vehicleLocal' then begin
      Inc(Fields);Inc(Panels);
      Check((Attr.NumComponents=3) and (Attr.FdValue.Count>0) and
        (Attr.FdValue.Count mod 3=0),'missing vehicle coordinates');
      for K:=0 to Attr.FdValue.Count-1 do begin
        Value:=Attr.FdValue.Items[K];
        Check(Abs(Value)<12,'expected rig-local metres');
      end;
      Attrs.Delete(I);Continue;
    end;
    if Attr.NameField<>'lampLongitudinal' then Continue;
    Inc(Found);Inc(MarkedLenses);
    Check(Attr.NumComponents=1,'lamp channel must be scalar');
    HasEnd:=False;
    for K:=0 to Attr.FdValue.Count-1 do begin
      Value:=Attr.FdValue.Items[K];
      Check((Value=0)or(Value=1)or(Value=-1),'invalid longitudinal lamp sign');
      HasEnd:=HasEnd or (Value<>0);
    end;
    Check(HasEnd,'empty lamp attribute');
    Attrs.Delete(I);
  end;
  Check(Fields<=1,'repeated preparation duplicated panel coordinates');
  Check(Found<=1,'repeated preparation duplicated lamp attribute');
end;
procedure TVisitor.Visit(N:TX3DNode);
var A:TAppearanceNode;I,Found:Integer;E:TX3DNode;Body:Boolean;Name:string;
begin
 if Seen.IndexOf(N)>=0 then Exit;Seen.Add(N);
 A:=TAppearanceNode(N);if not(A.Material is TPhysicalMaterialNode)then Exit;
 Name:=LowerCase(A.X3DName);Body:=(Name='body')or(Pos('body_',Name)=1)or(Pos('bodyappearance',Name)=1);
 if Body then Inc(BodyCount);
 Found:=0;
 for I:=A.FdEffects.Count-1 downto 0 do if A.FdEffects[I].Field('rz_vehicle_material')<>nil then begin
  Inc(Found);E:=A.FdEffects[I];Check(E.Field('rz_capture')<>nil,'missing live binding');
  Check(TSFFloat(E.Field('vehicle_live')).Value=ExpectedLive,'wrong static/dynamic receiver identity');
  if Name<>'' then
    Check(TSFFloat(E.Field('vehicle_glass')).Value=Ord((Pos('glass',Name)<>0)or(Pos('window',Name)<>0)),
      'vehicle glass flag mismatch: '+Name);
  Check(TSFFloat(E.Field('vehicle_paint')).Value=Ord(Body and Repaint),
   'body-only paint mask mismatch: '+A.X3DName);
  Check(TVector4.Equals(TSFVec4f(E.Field('vehicle_tone')).Value,VehicleTone(0)), 'wrong default group tone');
  if Remove then begin Check(TSFFloat(E.Field('rz_capture')).Value=1,'live copied effect was not synchronized');A.FdEffects.Delete(I) end;
 end;
 Check(Found=1,'appearance effect must be exactly once');Inc(Count);
 { Preparation intentionally adds renderer category/instancing metadata.
   Strip this test-owned diagnostic annotation before authored graph comparison. }
 if Remove then TSFNode(A.Field('metadata')).Value:=nil;
end;
function Encode(N:TX3DRootNode):string;
var S:TStringStream;
begin S:=TStringStream.Create('');try SaveNode(N,S,'model/x3d+xml');Result:=S.DataString finally S.Free end end;
var I,K:Integer;Src,PrivateRoot:TX3DRootNode;Before,PrivateBefore:string;V:TVisitor;Rev:QWord;Path,Schema:string;
 Tone:TEffectNode;T,L:TVector4;Code:Integer;
begin
 V:=TVisitor.Create;V.Seen:=TFPList.Create;
 try
 T:=VehicleTone(0);Check(TVector4.Equals(T,Vector4(1,0,1,1)),'tone0 must preserve authored paint');
 Schema:='';
 for K:=0 to 11 do begin
  T:=VehicleTone(K);
  L:=VehicleLivery(K,753391);Code:=-Round(L.Z);
  Check((Code>0) and (Abs((Code div 256)*0.001-T.Z)<0.00001)
    and (Abs((Code mod 256)*0.01-T.W)<0.00001),'keyed paint value');
  Check((L.X=T.X) and (L.Y=T.Y),'keyed paint hue');
  Check((L.W>=0) and (L.W<1022976) and (L.W=VehicleLivery(0,753391).W)
    and (L.W<>VehicleLivery(K,753392).W),'registration seed');
  Tone:=CreateVehicleToneEffect(K,753391);
  try
    Check(TVector4.Equals(TSFVec4f(Tone.Field('vehicle_tone')).Value,L),'registration binding');
    Check(Tone.FdParts.Count=0,'unique registration program');
  finally Tone.Free end;
  Tone:=CreateVehicleToneEffect(K);
  try
   Check(Tone.FdParts.Count=0,'palette override must not add GLSL');
   Check(TVector4.Equals(TSFVec4f(Tone.Field('vehicle_tone')).Value,VehicleTone(K)),'palette field mismatch');
   Check(TVector4.Equals(VehicleTone(K),VehicleTone(K+12)),'palette wrap mismatch');
  finally Tone.Free end;
 end;
 for I:=0 to VEHICLE_MODEL_COUNT-1 do begin
  Path:=StringReplace(VehicleAsset(I),'castle-data:/',IncludeTrailingPathDelimiter(ParamStr(1)),[]);
  Src:=LoadNode(FilenameToURISafe(Path));
  try
   Before:=Encode(Src);PrivateRoot:=Src.DeepCopy as TX3DRootNode;
   try
    PrivateBefore:=Encode(PrivateRoot);Rev:=RtxMaterialRevision;
    V.Repaint:=I<VEHICLE_PASSENGER_COUNT;
    PrepareVehicleMaterials(PrivateRoot,False,V.Repaint);Check(RtxMaterialRevision>Rev,'no registered effects');
    Rev:=RtxMaterialRevision;PrepareVehicleMaterials(PrivateRoot,False,V.Repaint);
    Check(RtxMaterialRevision=Rev,'repeat preparation added bindings');
    Check(Encode(Src)=Before,'source graph changed');
    V.Count:=0;V.BodyCount:=0;V.Seen.Clear;V.Remove:=False;PrivateRoot.EnumerateNodes(TAppearanceNode,@V.Visit,False);
    Check(V.Count>0,'no physical materials verified');
    if I<VEHICLE_PASSENGER_COUNT then Check(V.BodyCount>0,'actual working GLB body appearance missing');
    SetRtxMaterialPass(True,0,Vector4(0,0,128,128));
    V.Seen.Clear;V.Remove:=True;PrivateRoot.EnumerateNodes(TAppearanceNode,@V.Visit,False);
    V.Seen.Clear;V.MarkedLenses:=0;V.Panels:=0;
    PrivateRoot.EnumerateNodes(TAbstractGeometryNode,@V.CheckAndStripRuntime,False);
    Check(V.MarkedLenses=0,'stationary vehicle uses live lenses');
    if I<VEHICLE_PASSENGER_COUNT then Check(V.Panels>0,'missing panel coordinates');
    if Encode(PrivateRoot)<>PrivateBefore then begin
      with TStringList.Create do try Text:=PrivateBefore;SaveToFile(ExtractFilePath(ParamStr(0))+'vehicle-before.xml');
       Text:=Encode(PrivateRoot);SaveToFile(ExtractFilePath(ParamStr(0))+'vehicle-after.xml')finally Free end;
    end;
    Check(Encode(PrivateRoot)=PrivateBefore,'authored material/channel graph changed');
    if I=0 then begin
     PrepareVehicleMaterials(PrivateRoot,True);V.ExpectedLive:=1;V.Seen.Clear;V.Remove:=False;
     PrivateRoot.EnumerateNodes(TAppearanceNode,@V.Visit,False);
     Rev:=RtxMaterialRevision;PrepareVehicleMaterials(PrivateRoot,True);
     Check(RtxMaterialRevision=Rev,'dynamic repeated preparation added bindings');
     SetRtxMaterialPass(True,0,Vector4(0,0,128,128));V.Seen.Clear;V.Remove:=True;
     PrivateRoot.EnumerateNodes(TAppearanceNode,@V.Visit,False);
     { Only remove verified runtime channels before byte comparison. }
     V.Seen.Clear;V.MarkedLenses:=0;V.Panels:=0;
     PrivateRoot.EnumerateNodes(TAbstractGeometryNode,@V.CheckAndStripRuntime,False);
     Check(V.Panels>0,'missing moving panel coordinates');
     Check(V.MarkedLenses>0,'missing runtime lamp channel');
     Check(Encode(PrivateRoot)=PrivateBefore,'dynamic preparation altered authored graph');
     V.ExpectedLive:=0;
    end;
   finally PrivateRoot.Free end;
   SetRtxMaterialPass(False,0,Vector4(0,0,256,256));
   Writeln('PASS model=',I,' appearances=',V.Count);
  finally Src.Free end;
 end;
 finally V.Seen.Free;V.Free end;
 Writeln('PASS VehicleMaterialTests 20 models source isolation, idempotency, authored graph preservation, binding destruction');
end.
