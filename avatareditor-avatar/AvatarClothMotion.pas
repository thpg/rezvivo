unit AvatarClothMotion;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Math, fpjson, X3DNodes, X3DFields, CastleVectors, AvatarGlbIO,
  TripoRig, AvatarClothSolver, AvatarHemDynamics, RiderOcclusion, CastleImages;
type
  TClothRenderBinding = record
    Solver:TAvatarClothSolver;
    First,Count:Integer;
    Position,Normal:TFloatVertexAttributeNode;
    P,N:array of Single;
  end;
  TClothContactUniforms = record
    Solver:TAvatarClothSolver;
    A,B,Aspect:TMFVec4f;
    Floor:TSFFloat;
  end;
  TClothSurfaceBinding = record
    Source,Target:TFloatVertexAttributeNode;
    Map:array of TVector3;
  end;
  TSkirtFitVertex = record
    Index:Integer;
    Joints:TJointInf;
    Weights:TWeightInf;
  end;
  TSkirtFitSource = record
    Coord:TCoordinateNode;
    Vertices:array of TSkirtFitVertex;
  end;
  TClothSimulationState = record
    Time,Drive,Velocity,LastSpeed:Single;
    LocalFrame,WorldFrame:TMatrix4;
    Wind:TVector3;
    HasFrame:Boolean;
    LegA,LegB:array[0..3]of TVector3;
    LegValid:array[0..3]of Boolean;
    Build:Single;
    Hem:THemSimulationState;
  end;

  TAvatarClothMotion = class
  private
    FDoc: TGlbDoc;
    FRoot: TX3DNode;
    FMotions: array of TSFVec2f;
    FTime, FDrive, FVelocity, FLastSpeed: Single;
    FRig:TTripoRig;
    FSimulate:Boolean;
    FFabricSurfaces,FDenimSurfaces:Integer;
    FSolvers:array of TAvatarClothSolver;
    FBindings:array of TClothRenderBinding;
    FContacts:array of TClothContactUniforms;
    FSurfaceBindings:array of TClothSurfaceBinding;
    FHem:TAvatarHemDynamics;
    FHemTexture:TPixelTextureNode;
    FHemProfile:TVector4;
    FLocalFrame,FWorldFrame:TMatrix4;
    FWind:TVector3;
    FHasFrame:Boolean;
    FPelvis:Integer;
    FPelvisRest,FHipRadii:TVector3;
    FHipOffsetZ:Single;
    FLegA,FLegB:array[0..3]of TVector3;
    FLegValid:array[0..3]of Boolean;
    FBuild:Single;
    FSkinQuery:TRiderSkinQuery;
    FCageJoints:array[0..HemPoints-1]of TJointInf;
    FCageWeights:array[0..HemPoints-1]of TWeightInf;
    FCageFrames,FCageMetricFrames:array of TMatrix4;
    FLegEnvelope,FLegWidthEnvelope:TVector4;
    FLegInnerEnvelope:TVector4;
    FLegCentreOffset:Single;
    FSkirtSources:array of TSkirtFitSource;
    FSkirtHipFields:array of TMFVec3f;
    FSkirtRadiiFields:array of TSFVec4f;
    FSkirtOffsetFields:array of TSFVec2f;
    FSkirtScale:Single;
    FWaistPanels,FThighPanels:array of TCoordinateNode;
    FWaistScale:Single;
    procedure MeasureWaist;
    procedure BindSkirtFitSource(Coord:TCoordinateNode;Item:TJSONObject;PrimIndex:Integer);
    procedure RefreshSkirtFit;
    procedure MeasureLowerLayer;
    procedure BindGarmentCage(Item:TJSONObject);
    procedure UpdateGarmentPose;
    function HasHem:Boolean;
    function HemShader:string;
    function ShortSkirtShader:string;
    procedure AddRigParameters(Effect:TEffectNode);
    procedure Visit(Node: TX3DNode);
    procedure AttachPhysics(Shape:TShapeNode;Item:TJSONObject;PrimIndex:Integer);
    procedure UploadPhysics;
  public
    procedure CaptureSimulation(var State:TClothSimulationState);
    procedure RestoreSimulation(const State:TClothSimulationState);
    constructor Create(Root: TX3DNode; Doc: TGlbDoc;Rig:TTripoRig;Simulate:Boolean=True);
    destructor Destroy;override;
    procedure Update(Dt, Speed: Single;const Offset:TVector3;Reset:Boolean=False);
    procedure RefreshSurfaceBindings;
    procedure SetFrame(const Local,World:TMatrix4;const Wind:TVector3);
    procedure SetLegContact(Index:Integer;const A,B:TVector3;Valid:Boolean;Build:Single);
    procedure State(O:TJSONObject);
    function SurfaceCount: Integer;
    property Time: Single read FTime;
    property UsesHemPhysics:Boolean read HasHem;
    property SkinQuery:TRiderSkinQuery read FSkinQuery write FSkinQuery;
  end;
procedure AdvanceClothMotionState(var State:TClothSimulationState;Dt,Speed:Single);
implementation
uses GltfCore, AvatarWardrobe, AvatarWardrobeGeometry, AvatarGarmentPattern, AvatarFabricMaterial, AvatarDenimMaterial, AvatarWalkingShoeMaterial, AvatarGarmentDrape, RiderShaderSharing, CastleRenderOptions, RiderRuntimeAudit;

procedure AdvanceClothMotionState(var State:TClothSimulationState;Dt,Speed:Single);
var I,N:Integer;Step,Acceleration:Single;
begin
  Dt:=EnsureRange(Dt,0.0,0.1);if Dt<=0 then Exit;
  State.Time:=State.Time+Dt;Acceleration:=EnsureRange((Speed-State.LastSpeed)/Dt,-8.0,8.0);State.LastSpeed:=Speed;
  N:=Max(1,Ceil(Dt/0.01));Step:=Dt/N;
  for I:=1 to N do begin
    State.Velocity:=State.Velocity+(Speed*1.8+Acceleration*0.3-18*State.Drive-7*State.Velocity)*Step;
    State.Drive:=EnsureRange(State.Drive+State.Velocity*Step,-2.0,2.0);
  end;
end;

const
  ClothRigNames:array[0..10]of string=('Pelvis','R_Thigh','L_Thigh',
    'R_Calf','L_Calf','R_Foot','L_Foot','R_Forearm','L_Forearm','R_Hand','L_Hand');
  ClothRigGLSL='uniform vec4 acRigPoints[11];'+#10+
    'mat4 bodyJoint(int j);'+#10+
    'mat4 acRigJoint(int slot){return bodyJoint(int(acRigPoints[slot].w));}'+#10+
    'vec3 acRigPivot(int slot){return acRigPoints[slot].xyz;}'+#10;
  ClothVS =
    'attribute float avatarClothFree;' + #10 + '#ifndef GL_ES' + #10 + 'attribute vec4 castle_Vertex;' + #10 + '#endif' + #10 + ''+#10+
    'uniform vec2 acMotion;uniform vec4 acCloth;'+#10+
    '#ifndef AVATAR_HEM_UNIFORMS'+#10+'#define AVATAR_HEM_UNIFORMS'+#10+
    'uniform vec4 uGarmentHem;'+#10+'#endif'+#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n) {'+#10+
    ' float acTime=acMotion.x,acDrive=acMotion.y,acScale=acCloth.x,acFlutter=acCloth.y,acStiffness=acCloth.z,acWind=acCloth.w;'+#10+
    ' float free=avatarClothFree*avatarClothFree;'+#10+
    // The physical cage already has inertia and wind. Do not add a second
    // procedural wave after its collision correction.
    ' if(uGarmentHem.y>0.0)free=0.0;'+#10+
    ' float phase=acTime*(2.4+0.25*acWind)+castle_Vertex.x*13.0/acScale+castle_Vertex.y*7.0/acScale;'+#10+
    ' float ripple=sin(phase)+0.38*sin(phase*1.73+castle_Vertex.z*19.0/acScale);'+#10+
    ' float amplitude=acScale*acFlutter*(1.0-0.85*acStiffness)*free;'+#10+
    ' float wave=amplitude*(0.005+0.0025*acWind+0.01*abs(acDrive));'+#10+
    ' float billow=wave*(0.6+0.4*ripple);'+#10+
    // Outward displacement keeps the fitted shell clear of the body. The
    // tangential lag is deliberately bounded; this is a visual cloth model.
    ' p.xyz+=n*billow+vec3(0.12*sin(phase*0.61),0.0,0.25*acDrive)*wave;'+#10+
    ' vec3 grad=wave*vec3(13.0,7.0,0.0)/acScale*cos(phase)*0.4;'+#10+
    ' n=normalize(n-grad+n*dot(grad,n));'+#10+
    '#ifdef AVATAR_DYNAMIC_HEM'+#10+'acHemDeform(castle_Vertex.xyz,castle_Normal,p,n);'+#10+'#endif'+#10+
    '#ifdef AVATAR_SHORT_SKIRT'+#10+
    ' float lag=clamp(acDrive,-1.5,1.5)*.012*acScale;'+#10+
    ' p.z-=lag*free;p.x+=.0025*acScale*free*sin(acTime*2.1)*min(1.0,abs(acDrive));'+#10+
    ' n=normalize(n+vec3(0,-n.z*lag*6.0/acScale,0));'+#10+
    ' acSkirtContact(castle_Vertex.xyz,p,n);'+#10+'#endif'+#10+
    '}';

constructor TAvatarClothMotion.Create(Root: TX3DNode; Doc: TGlbDoc;Rig:TTripoRig;Simulate:Boolean);
var Bind:TTripoMat4;
begin
  inherited Create;FDoc:=Doc;FRoot:=Root;FRig:=Rig;FSimulate:=Simulate;
  FBuild:=1;
  SetLength(FCageFrames,Rig.JointCount);SetLength(FCageMetricFrames,Rig.JointCount);
  FPelvis:=Rig.JointIndexByName('Pelvis');
  if FPelvis>=0 then begin
    Bind:=Mat4Inverse(FRig.NativeInvBind[FPelvis]);
    FPelvisRest:=Vector3(Bind[12],Bind[13],Bind[14]);
  end;
  FRig.ClothingRadiusX:=0;FRig.ClothingRadiusZ:=0;
  MeasureLowerLayer;
  if Root<>nil then Root.EnumerateNodes(TShapeNode,@Visit,False);
  RefreshSurfaceBindings;
  { All runtime bindings and solver data now belong to the motion object.
    The game may release the large authoring document after construction. }
  FDoc:=nil;
  Update(0,0,TVector3.Zero,True);
end;

procedure TAvatarClothMotion.BindGarmentCage(Item:TJSONObject);
var Prims:TJSONArray;Attrs:TJSONObject;P,W,J:TWardrobeFloats;
  Best:array[0..HemPoints-1]of Single;I,K,V,N,C,L,Bone:Integer;D,Sum:Single;Q,R:TVector3;
begin
  for I:=0 to HemPoints-1 do Best[I]:=1e30;
  N:=IntOf(FDoc.NodeObj(Item.Get('node',-1)),'mesh',-1);
  Prims:=ArrOf(ObjAt(ArrOf(FDoc.Root,'meshes'),N),'primitives');
  for K:=0 to CountOf(Prims)-1 do begin
    Attrs:=ObjOf(ObjAt(Prims,K),'attributes');
    P:=WardrobeReadAcc(FDoc,IntOf(Attrs,'POSITION',-1),C);
    W:=WardrobeReadAcc(FDoc,IntOf(Attrs,'WEIGHTS_0',-1),C);
    J:=WardrobeReadAcc(FDoc,IntOf(Attrs,'JOINTS_0',-1),C);
    for I:=0 to HemPoints-1 do begin
      R:=FHem.RestPoint(I);
      for V:=0 to Length(P)div 3-1 do begin
        Q:=Vector3(P[V*3],P[V*3+1],P[V*3+2]);D:=(Q-R).LengthSqr;
        if D>=Best[I]then Continue;Sum:=0;
        for L:=0 to 3 do begin
          Bone:=Round(J[V*4+L]);
          if(Bone=FPelvis)or(Pos('Spine',FRig.JointName[Bone])>0)or(FRig.JointName[Bone]='Waist')then Sum:=Sum+W[V*4+L];
        end;
        if Sum<0.35 then Continue;
        Best[I]:=D;
        for L:=0 to 3 do begin
          Bone:=Round(J[V*4+L]);FCageJoints[I][L]:=Bone;FCageWeights[I][L]:=0;
          if(Bone=FPelvis)or(Pos('Spine',FRig.JointName[Bone])>0)or(FRig.JointName[Bone]='Waist')then FCageWeights[I][L]:=W[V*4+L]/Sum;
        end;
      end;
    end;
  end;
end;

procedure TAvatarClothMotion.UpdateGarmentPose;
const Names:array[0..4]of string=('Pelvis','Waist','Spine','Spine01','Spine02');
var Frames:array[0..4]of TMatrix4;Y:array[0..4]of Single;
  Targets,Metric:THemPositions;I,J,K,R,C,Row,B:Integer;P:TVector3;
  M:TMatrix4;Bind:TTripoMat4;T:Single;
begin
  if FHem=nil then Exit;
  for I:=0 to 4 do begin
    J:=FRig.JointIndexByName(Names[I]);Frames[I]:=TMatrix4.Identity;Y[I]:=1+I*0.1;
    if J<0 then Continue;
    Bind:=Mat4Inverse(FRig.NativeInvBind[J]);Y[I]:=Bind[13];
    if not(Assigned(FSkinQuery)and FSkinQuery(Names[I],Frames[I]))then
      for C:=0 to 3 do for R:=0 to 3 do Frames[I].Data[C,R]:=FRig.SkinMatrix[J][C*4+R];
    FCageFrames[J]:=Frames[I];
    Bind:=Mat4Mul(FRig.BindWorld[J],FRig.NativeInvBind[J]);
    for C:=0 to 3 do for R:=0 to 3 do FCageMetricFrames[J].Data[C,R]:=Bind[C*4+R];
  end;
  for Row:=0 to HemRows-1 do begin
    P:=FHem.RestPoint(Row*HemRing);J:=0;
    if Row>=HemTorsoRows then
      T:=0.42*(1-GarmentSmooth(0,0.09,1.10-P.Y/FHemProfile.Z))
    else begin
      while(J<3)and(P.Y>Y[J+1])do Inc(J);
      T:=EnsureRange((P.Y-Y[J])/Max(0.001,Y[J+1]-Y[J]),0.0,1.0);
    end;
    M:=TMatrix4.Identity;
    for C:=0 to 3 do for R:=0 to 3 do M.Data[C,R]:=Frames[J].Data[C,R]*(1-T)+Frames[J+1].Data[C,R]*T;
    for K:=0 to HemRing-1 do begin
      I:=Row*HemRing+K;P:=FHem.RestPoint(I);Targets[I]:=TVector3.Zero;Metric[I]:=TVector3.Zero;
      for B:=0 to 3 do if FCageWeights[I][B]>0 then begin
        J:=FCageJoints[I][B];Targets[I]:=Targets[I]+FCageFrames[J].MultPoint(P)*FCageWeights[I][B];
        Metric[I]:=Metric[I]+FCageMetricFrames[J].MultPoint(P)*FCageWeights[I][B];
      end;
    end;
    if Row<=HemTorsoRows then FHem.SetBody(Row,M,FBuild);
  end;
  FHem.SetPose(Targets);FHem.SetMetric(Metric);
  FHem.SetHip(Frames[0],FPelvisRest+Vector3(0,0,FHipOffsetZ),FHipRadii*FBuild);
end;

procedure TAvatarClothMotion.MeasureLowerLayer;
var Items,Prims:TJSONArray;Item,Attrs:TJSONObject;I,J,V,K,L,C,Joint,N,Slot,Pass:Integer;
  P,W,Ids,Indices:TWardrobeFloats;A,B,Q,Axis,Lat,Front:TVector3;M:TTripoMat4;
  Scale,T,Weight,Denom,Lateral,Depth,RX,RZ,Metric:Single;Side,First,Last:string;
  Outer,Inner,Skirt:Boolean;
  procedure Expand(var Envelope:TVector4;Required:Single);
  var Extra:Single;
  begin
    Extra:=Required-(Envelope.Data[Slot]*(1-T)+Envelope.Data[Slot+1]*T);
    if Extra<=0 then Exit;
    Denom:=Sqr(1-T)+Sqr(T);
    Envelope.Data[Slot]:=Envelope.Data[Slot]+Extra*(1-T)/Denom;
    Envelope.Data[Slot+1]:=Envelope.Data[Slot+1]+Extra*T/Denom;
  end;
begin
  Scale:=WardrobeBindScale(FDoc);FLegEnvelope:=Vector4(0.113,0.079,0.083,0.060)*Scale;
  FLegWidthEnvelope:=Vector4(0.110,0.080,0.083,0.063)*Scale;
  FLegInnerEnvelope:=FLegWidthEnvelope;
  Items:=WardrobeItems(FDoc);
  Outer:=False;Skirt:=False;
  for I:=0 to CountOf(Items)-1 do begin
    Item:=ObjAt(Items,I);
    if not Item.Get('enabled',False)then Continue;
    Outer:=Outer or(Item.Get('slot','')='outer');
    Skirt:=Skirt or(Item.Get('preset','')='short_skirt');
  end;
  if not(Outer or Skirt)then Exit;
  FLegCentreOffset:=0;
  for I:=0 to CountOf(Items)-1 do begin
    Item:=ObjAt(Items,I);
    if Item.Get('enabled',False)and(Item.Get('preset','')='jeans')then begin
      { Denim is centred behind the leg bone, like the trouser pattern.
        Fitting a symmetric radius around the bone added the rear ease
        again at the front and started from an oversized lateral radius. }
      FLegCentreOffset:=0.015*Scale;
      FLegWidthEnvelope:=Vector4(0.060,0.052,0.050,0.040)*Scale;
      FLegInnerEnvelope:=FLegWidthEnvelope;
      FLegEnvelope:=Vector4(0.095,0.065,0.060,0.045)*Scale;
      Break;
    end;
  end;
  for Pass:=0 to 1 do for I:=0 to CountOf(Items)-1 do begin
    Item:=ObjAt(Items,I);
    if not Item.Get('enabled',False)or(Item.Get('slot','')<>'bottom')then Continue;
    N:=IntOf(ObjAt(ArrOf(FDoc.Root,'nodes'),Item.Get('node',-1)),'mesh',-1);
    Prims:=ArrOf(ObjAt(ArrOf(FDoc.Root,'meshes'),N),'primitives');
    for J:=0 to CountOf(Prims)-1 do begin
      if J=Item.Get('skirtPrimitive',-1)then Continue;
      Attrs:=ObjOf(ObjAt(Prims,J),'attributes');
      P:=WardrobeReadAcc(FDoc,IntOf(Attrs,'POSITION',-1),C);
      Ids:=WardrobeReadAcc(FDoc,IntOf(Attrs,'JOINTS_0',-1),C);
      W:=WardrobeReadAcc(FDoc,IntOf(Attrs,'WEIGHTS_0',-1),C);
      Indices:=WardrobeReadAcc(FDoc,IntOf(ObjAt(Prims,J),'indices',-1),C);
      for L:=0 to 3 do begin
        if L mod 2=0 then Side:='L_'else Side:='R_';
        if L<2 then begin First:='Thigh';Last:='Calf';Slot:=0 end
        else begin First:='Calf';Last:='Foot';Slot:=2 end;
        Joint:=FRig.JointIndexByName(Side+First);
        M:=Mat4Inverse(FRig.NativeInvBind[Joint]);A:=Vector3(M[12],M[13],M[14]);
        M:=Mat4Inverse(FRig.NativeInvBind[FRig.JointIndexByName(Side+Last)]);B:=Vector3(M[12],M[13],M[14]);Axis:=B-A;
        Lat:=Vector3(1,0,0)-Axis*(Axis.X/Max(Axis.LengthSqr,1e-8));Lat:=Lat.Normalize;
        Front:=TVector3.CrossProduct(Lat,Axis).Normalize;
        A:=A+Front*FLegCentreOffset;
        for K:=0 to High(Indices)do begin
          V:=Round(Indices[K]);Weight:=0;
          for N:=0 to 3 do if Round(Ids[V*4+N])=Joint then Weight:=Weight+W[V*4+N];
          if Weight<0.45 then Continue;
          Q:=Vector3(P[V*3],P[V*3+1],P[V*3+2])-A;
          T:=TVector3.DotProduct(Q,Axis)/Max(Axis.LengthSqr,1e-8);
          if(T<0.06)or(T>0.94)then Continue;
          Q:=Q-Axis*T;
          { Fit lateral and sagittal dimensions independently. A round
            collider sized for the buttocks gives the jacket a skirt flare. }
          Lateral:=TVector3.DotProduct(Q,Lat);if Side='R_'then Lateral:=-Lateral;
          Inner:=Lateral<0;Lateral:=Abs(Lateral);Depth:=Abs(TVector3.DotProduct(Q,Front));
          if Pass=0 then begin
            if Inner then Expand(FLegInnerEnvelope,Lateral+0.007*Scale)
            else Expand(FLegWidthEnvelope,Lateral+0.007*Scale);
            Expand(FLegEnvelope,Depth+0.007*Scale);
          end else begin
            { Fit the combined section, not only its axis extents. The
              medial crotch bridge has a rounded rectangular corner;
              the outside of the thigh retains its elliptical profile. }
            if Inner then RX:=FLegInnerEnvelope.Data[Slot]*(1-T)+FLegInnerEnvelope.Data[Slot+1]*T
            else RX:=FLegWidthEnvelope.Data[Slot]*(1-T)+FLegWidthEnvelope.Data[Slot+1]*T;
            RZ:=FLegEnvelope.Data[Slot]*(1-T)+FLegEnvelope.Data[Slot+1]*T;
            if Inner then Metric:=Sqrt(Sqrt(Sqr(Sqr(Lateral/Max(0.001,RX)))+Sqr(Sqr(Depth/Max(0.001,RZ)))))
            else Metric:=Sqrt(Sqr(Lateral/Max(0.001,RX))+Sqr(Depth/Max(0.001,RZ)));
            { Apply clearance to the measured point instead of inflating
              the front/back by the narrower lateral radius. }
            Metric:=Metric*(1+0.007*Scale/Max(0.001,Sqrt(Sqr(Lateral)+Sqr(Depth))));
            if Metric>1 then begin
              if Inner then Expand(FLegInnerEnvelope,RX*Metric)
              else Expand(FLegWidthEnvelope,RX*Metric);
              Expand(FLegEnvelope,RZ*Metric);
            end;
          end;
        end;
      end;
    end;
  end;
end;

destructor TAvatarClothMotion.Destroy;
var I:Integer;
begin
  for I:=0 to High(FSolvers) do FSolvers[I].Free;FHem.Free;
  if FHemTexture<>nil then begin FHemTexture.KeepExistingEnd;FHemTexture.FreeIfUnused end;
  inherited;
end;

procedure TAvatarClothMotion.SetFrame(const Local,World:TMatrix4;const Wind:TVector3);
begin FLocalFrame:=Local;FWorldFrame:=World;FWind:=Wind;FHasFrame:=True end;
function TAvatarClothMotion.HasHem:Boolean;
begin Result:=FHem<>nil end;
procedure TAvatarClothMotion.SetLegContact(Index:Integer;const A,B:TVector3;Valid:Boolean;Build:Single);
begin
  if(Index<0)or(Index>3)then Exit;
  FLegA[Index]:=A;FLegB[Index]:=B;FLegValid[Index]:=Valid;FBuild:=Build;
end;

procedure TAvatarClothMotion.AttachPhysics(Shape:TShapeNode;Item:TJSONObject;PrimIndex:Integer);
{ Apply the solved displacement after CGE's skin and the authored body
  correctives. Replacing the entire position with linear CPU skinning would
  undo the shoulder/wrist corrections and detach sleeves from the hands. }
const VS=
  'attribute vec4 acSolvedPosition;attribute vec3 acSolvedNormal;'+#10+
  'uniform float acScale,acFloor;'+#10+
  'uniform vec4 acCapsA[10],acCapsB[10],acCapsAspect[10];'+#10+
  'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'+#10+
  'p.xyz+=acSolvedPosition.xyz;n=normalize(n+acSolvedNormal);'+#10+
  'if(acSolvedPosition.w>0.5){for(int pass=0;pass<3;pass++){for(int i=0;i<10;i++){'+#10+
  'vec3 aspect=acCapsAspect[i].xyz;vec3 axis=(acCapsB[i].xyz-acCapsA[i].xyz)/aspect;'+#10+
  'vec3 d=(p.xyz-acCapsA[i].xyz)/aspect;float t=clamp(dot(d,axis)/max(dot(axis,axis),0.000001),0.0,1.0);'+#10+
  'vec3 q=d-axis*t;float len=length(q);float radius=mix(acCapsA[i].w,acCapsB[i].w,t)+0.009*acScale;'+#10+
  'if(len<radius && len>0.000001){vec3 centre=mix(acCapsA[i].xyz,acCapsB[i].xyz,t);'+#10+
  'p.xyz=centre+q*(radius/len)*aspect;n=normalize(mix(n,normalize(q/aspect),clamp((radius-len)*18.0,0.0,0.65)));}'+#10+
  '}}p.y=max(p.y,acFloor);} }' +#10;
var I,N,C:Integer;Solver:TAvatarClothSolver;Geo:TAbstractComposedGeometryNode;
  Eff:TEffectNode;V:TEffectPartNode;
  function Attribute(const Name:string;Components:Integer):TFloatVertexAttributeNode;
  var K:Integer;
  begin
    Result:=TFloatVertexAttributeNode.Create;Result.NameField:=Name;Result.NumComponents:=Components;
    for K:=0 to FBindings[N].Count*Components-1 do Result.FdValue.Items.Add(0);
    Geo.FdAttrib.Add(Result);
  end;
begin
  Solver:=nil;
  for I:=0 to High(FSolvers) do if FSolvers[I].Id=Item.Get('id','') then Solver:=FSolvers[I];
  if Solver=nil then begin
    Solver:=TAvatarClothSolver.Create(FDoc,Item,FRig);I:=Length(FSolvers);
    SetLength(FSolvers,I+1);FSolvers[I]:=Solver;
  end;
  if (PrimIndex<0) or (PrimIndex>=Length(Solver.Primitives)) then
    raise EReadError.Create('Cannot identify simulated clothing primitive');
  Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if TCoordinateNode(Geo.Coord).FdPoint.Count<>Solver.Primitives[PrimIndex].Count then
    raise EReadError.Create('Cloth render vertex count does not match the GLB');
  N:=Length(FBindings);SetLength(FBindings,N+1);
  FBindings[N].Solver:=Solver;FBindings[N].First:=Solver.Primitives[PrimIndex].First;
  FBindings[N].Count:=Solver.Primitives[PrimIndex].Count;
  FBindings[N].Position:=Attribute('acSolvedPosition',4);FBindings[N].Normal:=Attribute('acSolvedNormal',3);
  SetLength(FBindings[N].P,FBindings[N].Count*4);SetLength(FBindings[N].N,FBindings[N].Count*3);
  for I:=0 to Shape.Appearance.FdEffects.Count-1 do
    if Shape.Appearance.FdEffects[I].X3DName='AvatarSolvedCloth' then Exit;
  Eff:=TEffectNode.Create('AvatarSolvedCloth');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  C:=Length(FContacts);SetLength(FContacts,C+1);FContacts[C].Solver:=Solver;
  FContacts[C].A:=TMFVec4f.Create(Eff,True,'acCapsA',[]);Eff.AddCustomField(FContacts[C].A);
  FContacts[C].B:=TMFVec4f.Create(Eff,True,'acCapsB',[]);Eff.AddCustomField(FContacts[C].B);
  FContacts[C].Aspect:=TMFVec4f.Create(Eff,True,'acCapsAspect',[]);Eff.AddCustomField(FContacts[C].Aspect);
  FContacts[C].Floor:=TSFFloat.Create(Eff,True,'acFloor',0);Eff.AddCustomField(FContacts[C].Floor);
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'acScale',Max(0.1,FRig.JointBindPos(FRig.JointIndexByName('Head')).Y/1.58)));
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=VS;
  Eff.SetParts([V]);ShareRiderEffect(Eff);Shape.Appearance.FdEffects.Add(Eff);Eff.Scene:=FRoot.Scene;
end;

procedure TAvatarClothMotion.UploadPhysics;
var I,J,K:Integer;SampleP,SampleN:TTripoVec3;Cap:TClothCapsule;
  A,B,Aspects:array[0..9]of TVector4;
begin
  for I:=0 to High(FBindings) do with FBindings[I] do begin
    for J:=0 to Count-1 do begin
      K:=First+J;SampleP:=Solver.Offsets[K];SampleN:=Solver.NormalOffsets[K];
      FBindings[I].P[J*4]:=SampleP.X;FBindings[I].P[J*4+1]:=SampleP.Y;FBindings[I].P[J*4+2]:=SampleP.Z;
      FBindings[I].P[J*4+3]:=Solver.VertexMovable(K);
      FBindings[I].N[J*3]:=SampleN.X;FBindings[I].N[J*3+1]:=SampleN.Y;FBindings[I].N[J*3+2]:=SampleN.Z;
    end;
    Position.FdValue.Send(FBindings[I].P);Normal.FdValue.Send(FBindings[I].N);
  end;
  for I:=0 to High(FContacts) do begin
    for J:=0 to 9 do begin
      A[J]:=Vector4(0,-100,0,0);B[J]:=A[J];Aspects[J]:=Vector4(1,1,1,0);
      if J<FContacts[I].Solver.CapsuleCount then begin
        Cap:=FContacts[I].Solver.Capsule(J);SampleP:=FContacts[I].Solver.Offset;
        A[J]:=Vector4(Cap.A.X-SampleP.X,Cap.A.Y-SampleP.Y,Cap.A.Z-SampleP.Z,Cap.RA);
        B[J]:=Vector4(Cap.B.X-SampleP.X,Cap.B.Y-SampleP.Y,Cap.B.Z-SampleP.Z,Cap.RB);
        Aspects[J]:=Vector4(Cap.Aspect.X,Cap.Aspect.Y,Cap.Aspect.Z,0);
      end;
    end;
    FContacts[I].A.Send(A);FContacts[I].B.Send(B);FContacts[I].Aspect.Send(Aspects);
    FContacts[I].Floor.Send(0.003-FContacts[I].Solver.Offset.Y);
  end;
end;

procedure TAvatarClothMotion.BindSkirtFitSource(Coord:TCoordinateNode;Item:TJSONObject;PrimIndex:Integer);
var Mesh,Prim,Attrs:TJSONObject;Ids,W,Indices:TWardrobeFloats;
  Seen:array of Boolean;Source:TSkirtFitSource;I,J,V,N,C,Count,Bone:Integer;
begin
  { Keep only references and immutable skin influences, not the GLB document.
    Coord is the morphed rest surface when RefreshBody runs. The generated
    skirt itself must never participate in its own contact envelope. }
  if(Item.Get('preset','')<>'short_skirt')or(PrimIndex<0)or
    (PrimIndex=Item.Get('skirtPrimitive',-1))then Exit;
  Mesh:=ObjAt(ArrOf(FDoc.Root,'meshes'),IntOf(FDoc.NodeObj(Item.Get('node',-1)),'mesh',-1));
  Prim:=ObjAt(ArrOf(Mesh,'primitives'),PrimIndex);Attrs:=ObjOf(Prim,'attributes');
  Ids:=WardrobeReadAcc(FDoc,IntOf(Attrs,'JOINTS_0',-1),C);
  W:=WardrobeReadAcc(FDoc,IntOf(Attrs,'WEIGHTS_0',-1),C);
  Indices:=WardrobeReadAcc(FDoc,IntOf(Prim,'indices',-1),C);N:=Coord.FdPoint.Count;
  if(Length(Ids)<>N*4)or(Length(W)<>N*4)then raise EReadError.Create('Invalid skirt contact skin');
  Source:=Default(TSkirtFitSource);Source.Coord:=Coord;
  SetLength(Source.Vertices,N);SetLength(Seen,N);Count:=0;
  for I:=0 to High(Indices)do begin
    V:=Round(Indices[I]);if(V<0)or(V>=N)then raise EReadError.Create('Invalid skirt contact index');
    if Seen[V]then Continue;Seen[V]:=True;
    Source.Vertices[Count].Index:=V;
    for J:=0 to 3 do begin
      Bone:=Round(Ids[V*4+J]);
      if(Bone<0)or(Bone>=FRig.JointCount)then raise EReadError.Create('Invalid skirt contact joint');
      Source.Vertices[Count].Joints[J]:=Bone;Source.Vertices[Count].Weights[J]:=W[V*4+J];
    end;
    Inc(Count);
  end;
  if Count=0 then Exit;
  SetLength(Source.Vertices,Count);N:=Length(FSkirtSources);SetLength(FSkirtSources,N+1);
  FSkirtSources[N]:=Source;
end;

procedure TAvatarClothMotion.RefreshSkirtFit;
type TLegSample=record T,Width,Depth:Single;Inner:Boolean end;
var Palette:array of TTripoMat4;InverseHip:TTripoMat4;
  HipPoints:array of AvatarGlbIO.TVec3;
  Sections:array[0..SkirtHipSectionCount-1]of AvatarGlbIO.TVec3;
  Samples:array of TLegSample;
  A,Axis,Lat,Front:array[0..1]of TVector3;Thigh:array[0..1]of Integer;
  LegWidth,LegInner,LegDepth,LegPositive,LegNegative,LegOffset:TVector2;
  I,J,K,V,Side,N,HipCount,SampleCount,Waist,Bone,Pass:Integer;
  Source:^TSkirtFitSource;Vertex:^TSkirtFitVertex;Q,P,D:TVector3;R,Skinned:TTripoVec3;
  HipWeight,Weight,T,Lateral,Depth,RX,RZ,Metric,Positive,Negative,Centre,Extra:Single;
  function JointPoint(Joint:Integer):TVector3;
  var Rest:TTripoMat4;Point:TTripoVec3;
  begin
    Rest:=Mat4Inverse(FRig.NativeInvBind[Joint]);
    Point:=Mat4MulPoint(InverseHip,Mat4MulPoint(Palette[Joint],TripoRig.V3(Rest[12],Rest[13],Rest[14])));
    Result:=Vector3(Point.X,Point.Y,Point.Z);
  end;
  procedure Expand(var Radii:TVector2;Required:Single);
  var Extra,Denom:Single;
  begin
    Extra:=Required-(Radii.X*(1-T)+Radii.Y*T);if Extra<=0 then Exit;
    Denom:=Sqr(1-T)+Sqr(T);
    Radii.X:=Radii.X+Extra*(1-T)/Denom;Radii.Y:=Radii.Y+Extra*T/Denom;
  end;
begin
  if(Length(FSkirtHipFields)=0)or(Length(FSkirtSources)=0)or(FPelvis<0)then Exit;
  { Final static body morph AND skeleton fit, never the current animated pose.
    The shader works in the pelvis skin frame, so measure in that same frame.
    These existing uniform fields are captured/restored with each actor's
    immutable profile packet. No vertex scan or envelope fit runs per frame. }
  SetLength(Palette,FRig.JointCount);
  for J:=0 to High(Palette)do Palette[J]:=Mat4Mul(FRig.BindWorld[J],FRig.NativeInvBind[J]);
  InverseHip:=Mat4Inverse(Palette[FPelvis]);Waist:=FRig.JointIndexByName('Waist');
  Thigh[0]:=FRig.JointIndexByName('R_Thigh');Thigh[1]:=FRig.JointIndexByName('L_Thigh');
  for Side:=0 to 1 do begin
    A[Side]:=JointPoint(Thigh[Side]);
    if Side=0 then J:=FRig.JointIndexByName('R_Calf')else J:=FRig.JointIndexByName('L_Calf');
    Axis[Side]:=JointPoint(J)-A[Side];
    Lat[Side]:=(Vector3(1,0,0)-Axis[Side]*(Axis[Side].X/Max(Axis[Side].LengthSqr,1e-8))).Normalize;
    Front[Side]:=TVector3.CrossProduct(Lat[Side],Axis[Side]).Normalize;
  end;
  N:=0;for I:=0 to High(FSkirtSources)do Inc(N,Length(FSkirtSources[I].Vertices));
  SetLength(HipPoints,N);SetLength(Samples,N*2);HipCount:=0;SampleCount:=0;
  for I:=0 to High(FSkirtSources)do begin
    Source:=@FSkirtSources[I];
    for V:=0 to High(Source^.Vertices)do begin
      Vertex:=@Source^.Vertices[V];Q:=Source^.Coord.FdPoint.Items[Vertex^.Index];
      Skinned:=TripoRig.V3(0,0,0);HipWeight:=0;
      for K:=0 to 3 do begin
        Bone:=Vertex^.Joints[K];Weight:=Vertex^.Weights[K];if Weight<=0 then Continue;
        R:=Mat4MulPoint(Palette[Bone],TripoRig.V3(Q.X,Q.Y,Q.Z));
        Skinned:=V3Add(Skinned,V3Scale(R,Weight));
        if(Bone=FPelvis)or(Bone=Waist)then HipWeight:=HipWeight+Weight;
      end;
      R:=Mat4MulPoint(InverseHip,Skinned);P:=Vector3(R.X,R.Y,R.Z);
      if HipWeight>=0.45 then begin HipPoints[HipCount]:=AvatarGlbIO.V3(P.X,P.Y,P.Z);Inc(HipCount)end;
      for Side:=0 to 1 do begin
        Weight:=0;for K:=0 to 3 do if Vertex^.Joints[K]=Thigh[Side]then Weight:=Weight+Vertex^.Weights[K];
        if Weight<0.45 then Continue;
        D:=P-A[Side];T:=TVector3.DotProduct(D,Axis[Side])/Max(Axis[Side].LengthSqr,1e-8);
        if(T<0.06)or(T>0.94)then Continue;D:=D-Axis[Side]*T;
        Lateral:=TVector3.DotProduct(D,Lat[Side]);if Side=0 then Lateral:=-Lateral;
        Samples[SampleCount].T:=T;Samples[SampleCount].Width:=Abs(Lateral);
        Samples[SampleCount].Depth:=TVector3.DotProduct(D,Front[Side]);
        Samples[SampleCount].Inner:=Lateral<0;Inc(SampleCount);
      end;
    end;
  end;
  SetLength(HipPoints,HipCount);FitSkirtHipSections(HipPoints,FSkirtScale,Sections);
  for I:=0 to High(FSkirtHipFields)do begin
    FSkirtHipFields[I].Items.Clear;
    for J:=0 to High(Sections)do FSkirtHipFields[I].Items.Add(Vector3(Sections[J].X,Sections[J].Y,Sections[J].Z));
    FSkirtHipFields[I].Changed;
  end;
  if SampleCount=0 then Exit;
  LegWidth:=Vector2(0.03,0.02)*FSkirtScale;
  LegInner:=LegWidth;LegPositive:=LegWidth;LegNegative:=LegWidth;
  { The upper thigh is not centred on the bone: posterior gluteal tissue
    must not become extra volume at the front. Measure signed bounds, then
    enclose the section around their own centre. These are BODY extents;
    the shader adds the cloth clearance once, after fitting. }
  for Pass:=0 to 1 do for I:=0 to SampleCount-1 do begin
    T:=Samples[I].T;Lateral:=Samples[I].Width;Depth:=Samples[I].Depth;
    if Pass=0 then begin
      if Samples[I].Inner then Expand(LegInner,Lateral)else Expand(LegWidth,Lateral);
      if Depth>=0 then Expand(LegPositive,Depth)else Expand(LegNegative,-Depth);
    end else begin
      if Samples[I].Inner then RX:=LegInner.X*(1-T)+LegInner.Y*T
      else RX:=LegWidth.X*(1-T)+LegWidth.Y*T;
      Positive:=LegPositive.X*(1-T)+LegPositive.Y*T;
      Negative:=LegNegative.X*(1-T)+LegNegative.Y*T;
      Centre:=(Positive-Negative)*0.5;RZ:=(Positive+Negative)*0.5;Depth:=Depth-Centre;
      if Samples[I].Inner then Metric:=Sqrt(Sqrt(Sqr(Sqr(Lateral/Max(0.001,RX)))+Sqr(Sqr(Depth/Max(0.001,RZ)))))
      else Metric:=Sqrt(Sqr(Lateral/Max(0.001,RX))+Sqr(Depth/Max(0.001,RZ)));
      if Metric>1 then begin
        if Samples[I].Inner then Expand(LegInner,RX*Metric)else Expand(LegWidth,RX*Metric);
        { Equal expansion of both signed bounds preserves the measured
          centre, instead of drifting it while processing vertices. }
        Extra:=RZ*(Metric-1);Expand(LegPositive,Positive+Extra);Expand(LegNegative,Negative+Extra);
      end;
    end;
  end;
  LegDepth:=(LegPositive+LegNegative)*0.5;LegOffset:=(LegPositive-LegNegative)*0.5;
  for I:=0 to High(FSkirtRadiiFields)do FSkirtRadiiFields[I].Send(Vector4(LegWidth.X,LegWidth.Y,LegDepth.X,LegDepth.Y));
  for I:=0 to High(FSkirtOffsetFields)do FSkirtOffsetFields[I].Send(LegOffset);
end;

procedure TAvatarClothMotion.AddRigParameters(Effect:TEffectNode);
var Points:TMFVec4f;I,J:Integer;Rest:TTripoMat4;
begin
  Points:=TMFVec4f.Create(Effect,True,'acRigPoints',[]);
  Effect.AddCustomField(Points);
  for I:=0 to High(ClothRigNames)do begin
    J:=FRig.JointIndexByName(ClothRigNames[I]);
    if J<0 then raise EReadError.Create('Clothing rig joint missing: '+ClothRigNames[I]);
    Rest:=Mat4Inverse(FRig.NativeInvBind[J]);
    Points.Items.Add(Vector4(Rest[12],Rest[13],Rest[14],J));
  end;
end;

function TAvatarClothMotion.ShortSkirtShader:string;
var S:TStringList;I,J,K:Integer;
begin
  S:=TStringList.Create;
  try
    S.Add('#define AVATAR_SHORT_SKIRT');
    S.Add(ClothRigGLSL);S.Add('uniform float acSkirtScale;');
    { AvatarFabricMaterial owns these two uniforms. The extra flare is
      applied in hip space after fitting, keeping every fold outside the leg. }
    S.Add('uniform float rsAnimeFace;uniform vec4 raOutfit;');
    S.Add('attribute vec2 acSkirtParam;uniform vec4 acSkirtRadii;uniform vec2 acSkirtLegOffsets;');
    S.Add('uniform vec3 acSkirtHipSections['+IntToStr(SkirtHipSectionCount)+'];');
    { C1 upper envelope of two support distances. Do not mix contact
      points: switching from the left thigh to the right would also move
      a panel sideways by the separation of the legs. }
    S.Add('float acSkirtMax(float a,float b,float w){');
    S.Add(' float h=max(w-abs(a-b),0.0);return max(a,b)+(.25/w)*h*h;}');
    S.Add('void acSkirtContact(vec3 rest,inout vec4 p,inout vec3 n){');
    { A convex section spans both legs. An ellipse inscribed in their
      combined bounding box does not enclose the legs at its corners.
      Sample their actual support points instead, retaining the sewn row
      coordinates and the existing cached GPU deformation. }
    S.Add('float row=clamp(acSkirtParam.y,0.0,1.0),y=(1.025-0.30*row)*acSkirtScale;');
    S.Add('float freedom=1.0-smoothstep(0.879,1.025,y/acSkirtScale);if(freedom<0.0001)return;');
    S.Add('mat4 hip=acRigJoint(0);');
    S.Add('vec3 hx=hip[0].xyz,hy=hip[1].xyz,hz=hip[2].xyz,ix=cross(hy,hz),iy=cross(hz,hx),iz=cross(hx,hy);float det=dot(hx,ix);if(abs(det)<1e-8)return;mat3 invHip=transpose(mat3(ix,iy,iz))/det;');
    S.Add('vec3 a[2],b[2];');
    for I:=0 to 1 do begin
      J:=1+I;K:=3+I;
      S.Add('a['+IntToStr(I)+']=invHip*((acRigJoint('+IntToStr(J)+')*vec4(acRigPivot('+IntToStr(J)+'),1.0)).xyz-hip[3].xyz);');
      S.Add('b['+IntToStr(I)+']=invHip*((acRigJoint('+IntToStr(K)+')*vec4(acRigPivot('+IntToStr(K)+'),1.0)).xyz-hip[3].xyz);');
    end;
    { The common tangent between the two thighs tilts with the stride.
      Intersect their tapered contact volumes at this panel height. Keep
      the sewn U order around the waist and let each leg draw its own hem. }
    S.Add('float angle=fract(acSkirtParam.x)*6.283185307;vec2 dir=vec2(sin(angle),cos(angle));');
    S.Add('float side=smoothstep(-.72,.72,dir.x),hem=smoothstep(.24,1.0,row);');
    S.Add('vec2 lead=mix((b[0]-a[0]).xz,(b[1]-a[1]).xz,side)/acSkirtScale;');
    { As the thigh swings forwards, the available cloth length also
      limits its vertical drop. Recover the rise progressively, leaving
      the opposite side free to hang. No history or extra uniforms. }
    S.Add('float tension=clamp(dot(lead,dir),-.24,.46),pull=max(0.,tension);');
    S.Add('float lift=hem*(.046*tension+.51*pull*pull+.007*sin(3.*angle+.7+4.*tension));');
    S.Add('vec3 q=invHip*(p.xyz-hip[3].xyz);q.y+=acSkirtScale*lift;y+=acSkirtScale*lift;');
    S.Add('vec2 centre[2],radius[2],slope[2];');
    S.Add('for(int i=0;i<2;i++){');
    S.Add(' vec3 ab=b[i]-a[i],lateral=normalize(vec3(1.,0.,0.)-ab*(ab.x/max(dot(ab,ab),1e-8)));');
    S.Add(' vec3 depthAxis=normalize(cross(lateral,ab));');
    S.Add(' vec3 ca=a[i]+depthAxis*acSkirtLegOffsets.x,cb=b[i]+depthAxis*acSkirtLegOffsets.y;');
    S.Add(' ab=cb-ca;float drop=max(.03*acSkirtScale,-ab.y),t=clamp((ca.y-y)/drop,.04,.90);');
    S.Add(' centre[i]=ca.xz+ab.xz*t;slope[i]=clamp(ab.xz/drop,vec2(-1.3),vec2(1.3));');
    S.Add(' radius[i]=mix(acSkirtRadii.xz,acSkirtRadii.yw,t);}');
    S.Add('vec2 span=centre[1]-centre[0];float legMix=smoothstep(.22,.68,row);');
    S.Add('float shear=clamp(span.y/max(.12*acSkirtScale,span.x),-1.25,1.25)*legMix;');
    S.Add('vec2 sn=vec2(dir.x*(.27+.48*abs(dir.x)),dir.y);');
    S.Add('sn=normalize(vec2(sn.x-shear*sn.y*sn.y*sn.y,sn.y));');
    S.Add('float sectionRow=row*'+IntToStr(SkirtHipSectionCount-1)+'.0;int sectionIndex=min('+IntToStr(SkirtHipSectionCount-2)+',int(floor(sectionRow)));');
    S.Add('vec3 hs=mix(acSkirtHipSections[sectionIndex],acSkirtHipSections[sectionIndex+1],sectionRow-float(sectionIndex));');
    S.Add('float spread=.083*acSkirtScale*smoothstep(.12,.68,row);');
    S.Add('float contact=length((hs.xy-vec2(spread,0.))*sn)+spread*abs(sn.x)+hs.z*sn.y;');
    S.Add('for(int i=0;i<2;i++){');
    S.Add(' vec2 r=radius[i]*sn;float tilt=dot(r,slope[i])*legMix;');
    S.Add(' float h=dot(sn,centre[i])+sqrt(dot(r,r)+tilt*tilt);');
    S.Add(' contact=mix(contact,acSkirtMax(contact,h,.020*acSkirtScale),legMix);}');
    S.Add('float phase=5.*angle+.7*row+2.6*tension;');
    S.Add('float flute=9.*angle-.8*row-.5+1.4*tension;');
    S.Add('float ease=.004+hem*(.009+.006*sin(phase)+.0035*sin(flute));');
    S.Add('ease-=.25*max(0.,acSkirtParam.y-1.);');
    S.Add('float bound=contact+ease*acSkirtScale,height=dot(sn,q.xz);');
    S.Add('float push=acSkirtMax(bound,height,.023*acSkirtScale)-height;');
    S.Add('float pleat=rsAnimeFace*raOutfit.w*hem;');
    S.Add('push+=pleat*acSkirtScale*(.053+.008*cos(20.*angle));');
    S.Add('q.xz+=sn*(freedom*push);p.xyz=(hip*vec4(q,1.)).xyz;');
    S.Add('vec2 tangent=vec2(sn.y,-sn.x);');
    S.Add('float fall=dot(sn,mix(slope[0],slope[1],side));');
    S.Add('vec2 grain=sn-tangent*((.15*cos(phase)+.16*cos(flute))*hem-.29*sin(20.*angle)*pleat);');
    S.Add('vec3 outward=normalize(transpose(invHip)*vec3(grain.x,fall*hem+.05,grain.y));');
    S.Add('n=normalize(mix(n,outward,(.45-.16*hem)*freedom));}');
    Result:=S.Text;
  finally S.Free end;
end;

function TAvatarClothMotion.HemShader:string;
var S:TStringList;I,J,K:Integer;
  function Num(X:Single):string;
  begin Str(X:0:9,Result) end;
begin
  S:=TStringList.Create;
  try
    S.Add('#define AVATAR_DYNAMIC_HEM');
    S.Add(ClothRigGLSL);
    S.Add('#ifndef AVATAR_HEM_UNIFORMS');S.Add('#define AVATAR_HEM_UNIFORMS');
    S.Add('uniform vec4 uGarmentHem;uniform sampler2D uGarmentMotion;');S.Add('#endif');
    S.Add('uniform vec4 uGarmentClearance,uGarmentLegRadii,uGarmentLegWidths,uGarmentLegInnerWidths;uniform float uGarmentSlack,uGarmentLegOffset;');
    S.Add(RiderBodyProfileGLSL);
    S.Add(RiderTissueAttributeGLSL);
    S.Add('#ifndef GL_ES');
    S.Add('mat4 skinMatrix;attribute vec3 castle_Normal;');
    S.Add('#endif');
    S.Add('mat4 garmentHip;mat3 garmentHipInverse;vec3 garmentA[4],garmentB[4],garmentX[4],garmentArmA[2],garmentArmB[2],garmentRadii,garmentOut;float garmentBuild,garmentFreedom,garmentArmContact;');
    S.Add('void acGarmentPrepare(){garmentHip=acRigJoint(0);');
    { Body proportions can scale the skin frame. Transpose alone is not
      its inverse and inflated contact around the pelvis on scaled riders. }
    S.Add('vec3 hx=garmentHip[0].xyz,hy=garmentHip[1].xyz,hz=garmentHip[2].xyz;vec3 ix=cross(hy,hz),iy=cross(hz,hx),iz=cross(hx,hy);float det=dot(hx,ix);');
    S.Add('garmentHipInverse=abs(det)>1e-8?transpose(mat3(ix,iy,iz))/det:mat3(1.0);');
    S.Add('garmentBuild=clamp(1.0+0.18*uBodyProfile.x+0.09*uBodyProfile.y,0.88,1.27);garmentRadii=uGarmentClearance.xyz*garmentBuild;');
    for I:=0 to 3 do begin
      J:=I+1;K:=I+3;
      S.Add('garmentA['+IntToStr(I)+']=(acRigJoint('+IntToStr(J)+')*vec4(acRigPivot('+IntToStr(J)+'),1)).xyz;');
      S.Add('garmentB['+IntToStr(I)+']=(acRigJoint('+IntToStr(K)+')*vec4(acRigPivot('+IntToStr(K)+'),1)).xyz;');
      S.Add('garmentX['+IntToStr(I)+']=normalize(mat3(acRigJoint('+IntToStr(J)+'))*vec3(1,0,0));');
      S.Add('{vec3 offset=normalize(cross(garmentX['+IntToStr(I)+'],garmentB['+IntToStr(I)+']-garmentA['+IntToStr(I)+']))*uGarmentLegOffset*garmentBuild;garmentA['+IntToStr(I)+']+=offset;garmentB['+IntToStr(I)+']+=offset;}');
    end;
    for I:=0 to 1 do begin
      J:=7+I;K:=9+I;
      S.Add('garmentArmA['+IntToStr(I)+']=(acRigJoint('+IntToStr(J)+')*vec4(acRigPivot('+IntToStr(J)+'),1)).xyz;');
      S.Add('garmentArmB['+IntToStr(I)+']=(acRigJoint('+IntToStr(K)+')*vec4(acRigPivot('+IntToStr(K)+'),1)).xyz;');
      S.Add('garmentArmB['+IntToStr(I)+']+=normalize(garmentArmB['+IntToStr(I)+']-garmentArmA['+IntToStr(I)+'])*0.065*uGarmentHem.z;');
    end;
    S.Add('}');
    S.Add(OuterwearSectionGLSL);
    { One continuous cage spans torso and hem. Smooth interpolation keeps
      the armhole seam pinned. There is no artificial hinge at the waist. }
    S.Add('vec3 acMotionPoint(int i){return texture2D(uGarmentMotion,vec2((float(i-18*(i/18))+0.5)/18.0,(float(i/18)+0.5)/8.0)).xyz;}');
    S.Add('vec3 acHemRing(int r,int side,int j,float f,float sewn){if(r==0)return vec3(0);int base=(r-1)*18;vec3 p=mix(acMotionPoint(base+side+j),acMotionPoint(base+side+j+1),f);');
    S.Add('if(sewn>0.0001){int other=9-side;p=mix(p,mix(acMotionPoint(base+other+j),acMotionPoint(base+other+j+1),f),sewn);}return p;}');
    S.Add('vec3 acHemOffset(vec3 rest){float t=clamp((uGarmentHem.x-rest.y)/max(uGarmentHem.y,0.001),0.0,1.0);');
    S.Add('float front=(0.014+0.12*smoothstep(0.05,0.6,t))*uGarmentHem.w,back=0.10*smoothstep(0.66,1.0,t)*uGarmentHem.w;');
    S.Add('vec3 section=acGarmentSection(rest.y/uGarmentHem.z,uGarmentSlack,uGarmentClearance.w)*uGarmentHem.z;vec2 q=vec2(rest.x,rest.z-section.z)/section.xy;float exponent=acGarmentSectionExponent(rest.y/uGarmentHem.z);q=sign(q)*pow(abs(q),vec2(1.0/exponent));float angle=abs(atan(q.x,q.y));');
    S.Add('float c=clamp((angle-front)/(3.14159265-front-back)*8.0,0.0,8.0);int j=int(min(floor(c),7.0)),side=rest.x<0.0?9:0;float f=c-float(j);');
    S.Add('float sewn=0.5*smoothstep(0.82,1.0,c/8.0)*(1.0-smoothstep(0.66,0.84,t)*uGarmentHem.w);');
    S.Add('sewn=max(sewn,0.5*(1.0-smoothstep(0.0,0.18,c/8.0))*(1.0-uGarmentHem.w));');
    S.Add('float v=rest.y>uGarmentHem.x?clamp((1.43*uGarmentHem.z-rest.y)/(0.33*uGarmentHem.z),0.0,1.0)*4.0:4.0+t*4.0;int row=int(min(floor(v),7.0));v-=float(row);vec3 a=acHemRing(row,side,j,f,sewn),b=acHemRing(row+1,side,j,f,sewn);');
    { Hermite tangents are derivatives with respect to actual rest height.
      Torso rows span 33 cm; hem rows span the preset's different length.
      Equal-index tangents introduced a shading crease at their join. }
    S.Add('float upper=0.33*uGarmentHem.z,lower=max(uGarmentHem.y,0.001),dy=row<4?upper:lower,previous=row<5?upper:lower,next=row<3?upper:lower;');
    S.Add('vec3 da=row==0?vec3(0):(b-acHemRing(row-1,side,j,f,sewn))*(dy/(previous+dy)),db=row==7?b-a:(acHemRing(row+2,side,j,f,sewn)-a)*(dy/(dy+next));');
    S.Add('float influence=(1.0-smoothstep(1.41,1.47,rest.y/uGarmentHem.z))*(1.0-smoothstep(0.19,0.275,abs(rest.x)/uGarmentHem.z));return influence*((2.0*v*v*v-3.0*v*v+1.0)*a+(v*v*v-2.0*v*v+v)*da+(-2.0*v*v*v+3.0*v*v)*b+(v*v*v-v*v)*db);}');
    S.Add('vec3 acLinedOffset(vec3 rest,vec3 n){vec3 d=acHemOffset(rest);float lining=smoothstep(1.08,1.16,rest.y/uGarmentHem.z);return d-n*min(0.0,dot(d,n)+0.010*uGarmentHem.z)*lining;}');
    S.Add('void acGarmentDrape(vec3 rest,vec3 normal,mat4 skin,inout vec3 p,inout vec3 n){');
    S.Add('vec3 d=acLinedOffset(rest,garmentOut);vec3 a=normalize(cross(normal,abs(normal.y)<0.9?vec3(0,1,0):vec3(1,0,0))),b=cross(normal,a);float e=0.0005;');
    S.Add('vec3 ta=mat3(skin)*a+(acLinedOffset(rest+a*e,garmentOut)-acLinedOffset(rest-a*e,garmentOut))/(2.0*e);');
    S.Add('vec3 tb=mat3(skin)*b+(acLinedOffset(rest+b*e,garmentOut)-acLinedOffset(rest-b*e,garmentOut))/(2.0*e);');
    S.Add('vec3 area=cross(ta,tb);if(dot(area,area)>1e-12)n=normalize(area);p+=d;}');
    S.Add('vec3 acGarmentPush(vec3 p){vec3 start=p;if(uGarmentClearance.x<0.001)return vec3(0);vec3 hc=acRigPivot(0)+vec3(0.0,0.0,(-0.012+0.010*uGarmentClearance.w)*uGarmentHem.z);');
    S.Add('if(garmentFreedom>0.001)for(int pass=0;pass<2;pass++){vec3 q=garmentHipInverse*(p-garmentHip[3].xyz)-hc;float d=pow(dot(pow(abs(q/garmentRadii),vec3('+Num(OuterwearHipPower)+')),vec3(1.0)),'+Num(1/OuterwearHipPower)+');if(d<1.04&&d>0.001){float depth=d<0.96?1.0-d:(1.04-d)*(1.04-d)/0.16;p+=mat3(garmentHip)*(q*(depth/d));}');
    S.Add('for(int i=0;i<4;i++){vec3 a=garmentA[i],ab=garmentB[i]-a;float t=clamp(dot(p-a,ab)/max(dot(ab,ab),1e-5),0.025,0.99);vec3 q=p-a-ab*t;vec3 ay=normalize(ab),ax=normalize(garmentX[i]-ay*dot(garmentX[i],ay)),az=cross(ax,ay);');
    S.Add('float rz=(i<2?mix(uGarmentLegRadii.x,uGarmentLegRadii.y,t):mix(uGarmentLegRadii.z,uGarmentLegRadii.w,t))*garmentBuild,rx=(i<2?mix(uGarmentLegWidths.x,uGarmentLegWidths.y,t):mix(uGarmentLegWidths.z,uGarmentLegWidths.w,t))*garmentBuild;');
    S.Add('float ri=(i<2?mix(uGarmentLegInnerWidths.x,uGarmentLegInnerWidths.y,t):mix(uGarmentLegInnerWidths.z,uGarmentLegInnerWidths.w,t))*garmentBuild,side=(i==0||i==2)?1.0:-1.0;');
    { Use the same fitted section as the cage. Clearance is measured from
      the lower garment once; do not add it again to every rendered vertex. }
    S.Add('float ry=max(rx,rz);if(i<2&&dot(q,ay)<0.0)ry=min(ry,0.035*uGarmentHem.z*garmentBuild);vec3 section=vec3(dot(q,ax),dot(q,ay),dot(q,az)),local=section/vec3(rx,ry,rz);float d=length(local);if(section.x*side>0.0&&ri>rx+0.0001){local.x=section.x/ri;d=sqrt(length(local.xz*local.xz)+local.y*local.y);}float margin=0.025+0.085*uGarmentClearance.w;if(d<1.0+margin&&d>0.001){');
    { The cage carries sided contact and panel motion. The dense mesh
      receives only a continuous residual correction, without an alternate
      outward ray that could pull neighbouring vertices apart. }
    S.Add('float depth=d<1.0-margin?1.0-d:(1.0+margin-d)*(1.0+margin-d)/(4.0*margin);vec3 radial=q*(depth/d);');
    S.Add('p+=radial;}}');
    S.Add('}p=mix(start,p,garmentFreedom);');
    S.Add('if(garmentArmContact>0.001)for(int i=0;i<2;i++){vec3 a=garmentArmA[i],ab=garmentArmB[i]-a;float t=clamp(dot(p-a,ab)/max(dot(ab,ab),1e-5),0.0,1.0);vec3 q=p-a-ab*t;float d=length(q),r=mix(0.061,0.047,t)*uGarmentHem.z*garmentBuild;');
    S.Add('if(d<r&&d>0.001)p+=q*(min(0.035*uGarmentHem.z,r-d)/d)*garmentArmContact;}return p-start;}');

    S.Add('void acHemDeform(vec3 rest,vec3 restN,inout vec4 vertex,inout vec3 n){');
    S.Add('if(riderTissue.z<2.5)return;float y=rest.y/uGarmentHem.z,x=abs(rest.x)/uGarmentHem.z;');
    { Contact must use the outside of the garment panel. A hem/seam normal
      may point down or sideways and can push adjacent vertices onto
      opposite sides of a leg, tearing an otherwise continuous panel. }
    S.Add('vec3 section=acGarmentSection(y,uGarmentSlack,uGarmentClearance.w)*uGarmentHem.z;vec2 outside=vec2(rest.x,rest.z-section.z)/section.xy;');
    { The return sewn inside the waistband follows its skin weights.
      Projecting it onto the thighs turns it inside out when sitting. }
    S.Add('if(uGarmentClearance.w>0.5&&y<1.0&&dot(outside,outside)<0.60){');
    S.Add('n=normalize(mat3(skinMatrix)*vec3(outside.x,-0.16,outside.y));return;}');
    S.Add('outside=sign(outside)*pow(abs(outside),vec2(2.0/acGarmentSectionExponent(y)-1.0))/section.xy;garmentOut=normalize(mat3(skinMatrix)*vec3(outside.x,0,outside.y));');
    S.Add('garmentFreedom=1.0-smoothstep(1.12,1.26,y);garmentArmContact=(1.0-smoothstep(0.18,0.27,x))*(1.0-smoothstep(1.29,1.38,y));');
    S.Add('if(y>1.48||x>0.28)return;acGarmentPrepare();vec3 p=vertex.xyz;');
    S.Add('acGarmentDrape(rest,restN,skinMatrix,p,n);vec3 push=acGarmentPush(p);');
    S.Add('if(dot(push,push)>1e-16){vec3 t=normalize(cross(n,abs(n.y)<0.9?vec3(0,1,0):vec3(1,0,0))),b=cross(n,t);float e=0.0005;');
    S.Add('vec3 dt=t+(acGarmentPush(p+t*e)-acGarmentPush(p-t*e))/(2.0*e),db=b+(acGarmentPush(p+b*e)-acGarmentPush(p-b*e))/(2.0*e);');
    S.Add('n=normalize(cross(dt,db));p+=push;}vertex.xyz=p;}');
    Result:=S.Text;
  finally S.Free end;
end;

procedure TAvatarClothMotion.Visit(Node: TX3DNode);
var Sh: TShapeNode; App: TAppearanceNode; Mat: TPhysicalMaterialNode;
  Geo: TAbstractComposedGeometryNode; Coord: TCoordinateNode;
  Attr,Contact: TFloatVertexAttributeNode; Eff: TEffectNode; VS: TEffectPartNode;
  Items,Origins,TintMaterials,SourceMaps: TJSONArray; Item: TJSONObject; I,J,PrimIndex: Integer; Name,Id,MaterialName: string;
  SourceShape: TShapeNode; SourceGeo: TAbstractComposedGeometryNode;
  YMin,YMax,Freedom,Scale: Single; P: TVector3; Motion: TSFVec2f;
  HasDonor,IsFabric,Outer,Denim,Trousers:Boolean;K,Mask:Integer;Marker,Value,Slack,Density:Single;
  TextureField:TSFNode;Pixels:TRGBAlphaFloatImage;Props:TTexturePropertiesNode;
  Pattern:TOuterwearPattern;
  SkirtUV:TWardrobeFloats;SkirtPrim:TJSONObject;UVComponents:Integer;
  HipSections:array[0..SkirtHipSectionCount-1]of AvatarGlbIO.TVec3;HipField:TMFVec3f;
  RawMap:TWardrobeFloats;Map:array of TVector3;MapComponents,MapIndex,A,B:Integer;
  procedure ZeroAttribute(const Name:string;Components:Integer);
  var A:TFloatVertexAttributeNode;K:Integer;
  begin
    for K:=0 to Geo.FdAttrib.Count-1 do
      if(Geo.FdAttrib[K]is TFloatVertexAttributeNode)and(TFloatVertexAttributeNode(Geo.FdAttrib[K]).NameField=Name)then Exit;
    A:=TFloatVertexAttributeNode.Create;A.NameField:=Name;A.NumComponents:=Components;
    for K:=1 to Coord.FdPoint.Count*Components do A.FdValue.Items.Add(0);
    Geo.FdAttrib.Add(A);
  end;
begin
  Sh:=TShapeNode(Node);
  if not (Sh.Appearance is TAppearanceNode) or not (Sh.Geometry is TAbstractComposedGeometryNode) then Exit;
  App:=TAppearanceNode(Sh.Appearance);
  if not (App.Material is TPhysicalMaterialNode) then Exit;
  Mat:=TPhysicalMaterialNode(App.Material);Name:=LowerCase(Sh.X3DName+' '+Mat.X3DName+' '+App.X3DName);
  if Pos('avatarcloth_',Name)=0 then Exit;
  Items:=WardrobeItems(FDoc);Item:=nil;
  for I:=0 to CountOf(Items)-1 do begin
    Id:=ObjAt(Items,I).Get('id','');
    if Pos('avatarcloth_'+Id,Name)>0 then begin Item:=ObjAt(Items,I);Break end;
  end;
  if Item=nil then Exit;
  { Fabric belongs only on fabric, not on buttons, soles or metal trim.
    Imported cloth without a tint list uses its declared material list. }
  TintMaterials:=ArrOf(Item,'tintMaterials');
  if TintMaterials=nil then TintMaterials:=ArrOf(Item,'materials');
  IsFabric:=False;
  for I:=0 to CountOf(TintMaterials)-1 do begin
    MaterialName:=StrOf(ObjAt(ArrOf(FDoc.Root,'materials'),TintMaterials.Integers[I]),'name','');
    if(MaterialName<>'')and((App.X3DName=MaterialName)or(Mat.X3DName=MaterialName))then begin
      IsFabric:=True;
      if ApplyAvatarFabric(Sh,Item.Get('preset',''),WardrobeBindScale(FDoc),FDoc)then Inc(FFabricSurfaces);
      ApplyGarmentDrape(Sh,FRig,Item.Get('preset',''),WardrobeBindScale(FDoc));
      Break;
    end;
  end;
  if (Item.Get('preset','')='sneakers') or (Item.Get('preset','')='boots') then
    ApplyWalkingShoe(Sh,FRig,IsFabric);
  if not Item.Get('cloth',True) then Exit;
  Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
  if not (Geo.Coord is TCoordinateNode) then Exit;
  Coord:=TCoordinateNode(Geo.Coord);if Coord.FdPoint.Count=0 then Exit;
  { Preset garments retain the donor's vertex ordering. Share its authored
    corrective attributes so the sewn edges stay together during bending. }
  Outer:=Item.Get('slot','')='outer';Denim:=Item.Get('preset','')='jeans';
  Trousers:=Denim or(Item.Get('preset','')='trousers');
  HasDonor:=False;Origins:=ArrOf(Item,'sourceShapes');I:=Pos('_Primitive',Sh.X3DName);
  SourceMaps:=ArrOf(Item,'sourceMaps');
  PrimIndex:=StrToIntDef(Copy(Sh.X3DName,I+10,MaxInt),-1);
  BindSkirtFitSource(Coord,Item,PrimIndex);
  if not Outer and not Trousers and (I>0) and (PrimIndex>=0) and (PrimIndex<CountOf(Origins))and
    (Origins.Strings[PrimIndex]<>'')then begin
    SourceShape:=FRoot.FindNode(TShapeNode,Origins.Strings[PrimIndex],[fnNilOnMissing]) as TShapeNode;
    if (SourceShape<>nil) and (SourceShape.Geometry is TAbstractComposedGeometryNode) then begin
      SourceGeo:=TAbstractComposedGeometryNode(SourceShape.Geometry);
      if(PrimIndex<CountOf(SourceMaps))and(SourceMaps.Integers[PrimIndex]>=0)and
        (SourceGeo.Coord is TCoordinateNode)then begin
        RawMap:=WardrobeReadAcc(FDoc,SourceMaps.Integers[PrimIndex],MapComponents);
        if(MapComponents<>3)or(Length(RawMap)<>Coord.FdPoint.Count*3)then
          raise EReadError.Create('Invalid cut cloth deformation map');
        SetLength(Map,Coord.FdPoint.Count);
        for MapIndex:=0 to High(Map)do begin
          A:=Round(RawMap[MapIndex*3]);B:=Round(RawMap[MapIndex*3+1]);
          if(A<0)or(B<0)or(A>=TCoordinateNode(SourceGeo.Coord).FdPoint.Count)or
            (B>=TCoordinateNode(SourceGeo.Coord).FdPoint.Count)then
            raise EReadError.Create('Cut cloth source vertex outside donor');
          Map[MapIndex]:=Vector3(A,B,RawMap[MapIndex*3+2]);
        end;
        HasDonor:=True;
        for J:=0 to SourceGeo.FdAttrib.Count-1 do
          if SourceGeo.FdAttrib[J]is TFloatVertexAttributeNode then begin
            Attr:=TFloatVertexAttributeNode(SourceGeo.FdAttrib[J]);
            if Pos('rider',Attr.NameField)<>1 then Continue;
            { Weight derivatives refer to the donor's joint ordering. Cut
              vertices merge that ordering, so use the base CoR normal. }
            if Pos('riderGradient',Attr.NameField)=1 then begin ZeroAttribute(Attr.NameField,4);Continue end;
            Contact:=TFloatVertexAttributeNode.Create;
            Contact.NameField:=Attr.NameField;Contact.NumComponents:=Attr.NumComponents;
            for MapIndex:=1 to Coord.FdPoint.Count*Attr.NumComponents do Contact.FdValue.Items.Add(0);
            Geo.FdAttrib.Add(Contact);
            MapIndex:=Length(FSurfaceBindings);SetLength(FSurfaceBindings,MapIndex+1);
            FSurfaceBindings[MapIndex].Source:=Attr;FSurfaceBindings[MapIndex].Target:=Contact;
            FSurfaceBindings[MapIndex].Map:=Map;
          end;
      end else if (SourceGeo.Coord is TCoordinateNode) and
        (TCoordinateNode(SourceGeo.Coord).FdPoint.Count=Coord.FdPoint.Count) then begin
        HasDonor:=True;
        for J:=0 to SourceGeo.FdAttrib.Count-1 do
          if SourceGeo.FdAttrib[J] is TFloatVertexAttributeNode then Geo.FdAttrib.Add(SourceGeo.FdAttrib[J]);
      end;
    end;
  end;
  if not HasDonor then begin
    { Missing vec4 attributes have GL's default w=1. A generated panel has
      no body CoR or atlas span; make this explicit instead of deforming it
      around the origin or reading an unrelated corrective entry. }
    ZeroAttribute('riderCentre',4);ZeroAttribute('riderTissue',4);
    ZeroAttribute('riderContactRest',4);ZeroAttribute('riderGradient0',4);
    ZeroAttribute('riderGradient1',4);ZeroAttribute('riderGradient2',4);
    ZeroAttribute('riderPsdSpan',3);ZeroAttribute('riderSurfaceDelta',3);
  end;
  { Sewn hardware shares the same displacement as its cloth panel. Other
    accessories keep their skin weights without a garment cage. }
  if not IsFabric and not Outer then Exit;
  { The relaxed gait and gestures need the envelope of the cut trousers
    even when no dynamic coat or skirt is present. }
  if (Item.Get('slot','')='bottom') and IsFabric then begin
    FWaistScale:=WardrobeBindScale(FDoc);
    SetLength(FThighPanels,Length(FThighPanels)+1);
    FThighPanels[High(FThighPanels)]:=Coord;
    FRig.ClothingRadiusX:=Max(FRig.ClothingRadiusX,0.203);
    FRig.ClothingRadiusZ:=Max(FRig.ClothingRadiusZ,0.143);
  end;
  if IsFabric and (Outer or (Item.Get('slot','')='top')) then begin
    FWaistScale:=WardrobeBindScale(FDoc);
    SetLength(FWaistPanels,Length(FWaistPanels)+1);
    FWaistPanels[High(FWaistPanels)]:=Coord;
  end;
  if Outer or Trousers then begin
    Scale:=WardrobeBindScale(FDoc);
    for J:=0 to Geo.FdAttrib.Count-1 do
      if(Geo.FdAttrib[J]is TFloatVertexAttributeNode)and
        (TFloatVertexAttributeNode(Geo.FdAttrib[J]).NameField='riderTissue')then begin
        Attr:=TFloatVertexAttributeNode(Geo.FdAttrib[J]);
        Contact:=TFloatVertexAttributeNode.Create;Contact.NameField:='riderTissue';Contact.NumComponents:=4;
        for I:=0 to Coord.FdPoint.Count-1 do begin
          { Tailored clothing has its own envelope and connected cage;
            muscle bulges and jersey PSDs do not belong on it. }
          Marker:=4;if(PrimIndex>=0)and(Item.Get('tailPrimitive',-1)=PrimIndex)then Marker:=3;
          for K:=0 to 3 do begin
            Value:=Attr.FdValue.Items[I*4+K];
            if Marker>0 then begin
              if K=1 then Value:=0 else if K=2 then Value:=Marker
              else if K=3 then begin Mask:=Round(Value)or 3;Value:=Mask end;
            end;
            Contact.FdValue.Items.Add(Value);
          end;
        end;
        Geo.FdAttrib.Add(Contact);Geo.FdAttrib.Remove(Attr);Break;
      end;
  end;
  if Trousers and IsFabric then begin
    ApplyAvatarDenim(Sh,FRig,FDoc,not(FSimulate and Item.Get('simulation',False)),Denim);
    if FSimulate and Item.Get('simulation',False)then AttachPhysics(Sh,Item,PrimIndex)
    else Inc(FDenimSurfaces);
    { Preserve the editor's optional full cloth solver. The runtime uses
      cached pose folds instead of wind billowing for this heavy fabric. }
    Exit;
  end;
  { Tops use strain-driven drape above. Wind billow biased the entire torso
    outwards and cannot represent either a seam or a compressed fold. }
  if IsFabric and((Item.Get('preset','')='crop_top')or(Item.Get('preset','')='tank_top')or
    (Item.Get('preset','')='tshirt')or(Item.Get('preset','')='sweatshirt'))then Exit;
  { Shorts have their own strain pass. The fitted liner is attached to
    the thigh, with exactly one wind response on the outer skirt. }
  if IsFabric and not FSimulate and ((Item.Get('preset','')='shorts')or
    ((Item.Get('preset','')='short_skirt')and(Item.Get('skirtPrimitive',-1)<>PrimIndex)))then Exit;
  if FSimulate and Item.Get('simulation',False)and(Item.Get('slot','')<>'outer')then begin AttachPhysics(Sh,Item,PrimIndex);Exit end;
  YMin:=Coord.FdPoint.Items[0].Y;YMax:=YMin;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    YMin:=Min(YMin,Coord.FdPoint.Items[I].Y);YMax:=Max(YMax,Coord.FdPoint.Items[I].Y);
  end;
  YMin:=Item.Get('pinBottom',Double(YMin));YMax:=Item.Get('pinTop',Double(YMax));
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='avatarClothFree';Attr.NumComponents:=1;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I];Freedom:=EnsureRange((YMax-P.Y)/Max(YMax-YMin,0.001),0.0,1.0);
    Freedom:=EnsureRange((Freedom-0.08)/0.72,0.0,1.0);Freedom:=Freedom*Freedom*(3-2*Freedom);Attr.FdValue.Items.Add(Freedom);
  end;
  Geo.FdAttrib.Add(Attr);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='AvatarFreeCloth' then Exit;
  Eff:=TEffectNode.Create('AvatarFreeCloth');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  Eff.InternalCacheVertexAnimation:=True;
  Motion:=TSFVec2f.Create(Eff,True,'acMotion',Vector2(0,0));Eff.AddCustomField(Motion);
  SetLength(FMotions,Length(FMotions)+1);FMotions[High(FMotions)]:=Motion;
  Scale:=Max(0.1,FDoc.MeshExtentY/1.8);
  Eff.AddCustomField(TSFVec4f.Create(Eff,True,'acCloth',Vector4(Scale,
    Item.Get('flutter',0.65)*Ord(IsFabric),Item.Get('stiffness',0.4),Item.Get('wind',1.5))));
  if Item.Get('tailPrimitive',-1)>=0 then begin
    Scale:=WardrobeBindScale(FDoc);
    Pattern:=OuterwearPattern(Item.Get('preset',''));
    if Pattern.Banded then FHipRadii:=Vector3(0.182,0.106,0.115)*Scale
    else FHipRadii:=Vector3(0.193,0.108,0.137)*Scale;
    FHipOffsetZ:=(-0.012+0.010*Ord(Pattern.Banded))*Scale;
    Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentClearance',Vector4(FHipRadii.X,FHipRadii.Y,FHipRadii.Z,Ord(Pattern.Banded))));
    Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentLegRadii',FLegEnvelope));
    Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentLegWidths',FLegWidthEnvelope));
    Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentLegInnerWidths',FLegInnerEnvelope));
    Eff.AddCustomField(TSFFloat.Create(Eff,True,'uGarmentLegOffset',FLegCentreOffset));
    Eff.AddCustomField(TSFFloat.Create(Eff,True,'uGarmentSlack',Pattern.Slack));
    if FHem=nil then begin
      Slack:=Pattern.Slack;Density:=Pattern.Density;
      FHemProfile:=Vector4(1.10*Scale,Pattern.HemLength*Scale,Scale,Ord(Pattern.LongHem));
      FHem:=TAvatarHemDynamics.Create(Scale,FHemProfile.Y/Scale,Density,Slack,FHemProfile.W>0,Pattern.Banded);
      BindGarmentCage(Item);
      FHemTexture:=TPixelTextureNode.Create;FHemTexture.KeepExistingBegin;
      Props:=TTexturePropertiesNode.Create;Props.GUITexture:=True;Props.GenerateMipMaps:=False;
      Props.FdMinificationFilter.Value:='NEAREST_PIXEL';Props.FdMagnificationFilter.Value:='NEAREST_PIXEL';
      FHemTexture.FdTextureProperties.Value:=Props;FHemTexture.RepeatS:=False;FHemTexture.RepeatT:=False;
      Pixels:=TRGBAlphaFloatImage.Create(HemRing,HemRows-1);
      FillChar(Pixels.RawPixels^,HemMovingPoints*SizeOf(TVector4),0);FHemTexture.FdImage.Value:=Pixels;
      { The short jacket ends above the hanging fingers. Its side
        seam should clear the wrist without flaring like a long coat. }
      if Item.Get('preset','')='jacket' then
        FRig.ClothingRadiusX:=Max(FRig.ClothingRadiusX,0.197+Slack)
      else FRig.ClothingRadiusX:=Max(FRig.ClothingRadiusX,0.218+Slack);
      FRig.ClothingRadiusZ:=Max(FRig.ClothingRadiusZ,0.148+Slack);
    end;
    Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentHem',FHemProfile));
    TextureField:=TSFNode.Create(Eff,True,'uGarmentMotion',[TPixelTextureNode]);
    TextureField.Value:=FHemTexture;Eff.AddCustomField(TextureField);
  end else Eff.AddCustomField(TSFVec4f.Create(Eff,True,'uGarmentHem',Vector4(0,0,0,0)));
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;VS.Contents:=ClothVS;
  if Item.Get('tailPrimitive',-1)>=0 then VS.Contents:=HemShader+ClothVS;
  if(Item.Get('skirtPrimitive',-1)>=0)and(Item.Get('skirtPrimitive',-1)=PrimIndex)then begin
    { The shared gait solver already keeps wrists/elbows outside clothing.
      Give it the skirt envelope as well; it applies body scale itself and
      carries these rest parameters into both CPU and GPU actor profiles. }
    FRig.ClothingRadiusX:=Max(FRig.ClothingRadiusX,0.222);
    FRig.ClothingRadiusZ:=Max(FRig.ClothingRadiusZ,0.15);
    FSkirtScale:=WardrobeBindScale(FDoc);
    Eff.AddCustomField(TSFFloat.Create(Eff,True,'acSkirtScale',FSkirtScale));
    K:=Length(FSkirtRadiiFields);SetLength(FSkirtRadiiFields,K+1);
    FSkirtRadiiFields[K]:=TSFVec4f.Create(Eff,True,'acSkirtRadii',Vector4(
      FLegWidthEnvelope.X,FLegWidthEnvelope.Y,FLegEnvelope.X,FLegEnvelope.Y));
    Eff.AddCustomField(FSkirtRadiiFields[K]);
    K:=Length(FSkirtOffsetFields);SetLength(FSkirtOffsetFields,K+1);
    FSkirtOffsetFields[K]:=TSFVec2f.Create(Eff,True,'acSkirtLegOffsets',Vector2(0,0));
    Eff.AddCustomField(FSkirtOffsetFields[K]);
    MeasureSkirtHipSections(FDoc,Item,HipSections);
    HipField:=TMFVec3f.Create(Eff,True,'acSkirtHipSections',[]);
    for I:=0 to High(HipSections)do HipField.Items.Add(Vector3(HipSections[I].X,HipSections[I].Y,HipSections[I].Z));
    Eff.AddCustomField(HipField);
    K:=Length(FSkirtHipFields);SetLength(FSkirtHipFields,K+1);FSkirtHipFields[K]:=HipField;
    { Fabric can replace the render UV node with MultiTextureCoordinate.
      The sewn row coordinates belong to the source mesh, not those material
      mappings (the glTF loader may also flip their vertical coordinate). }
    SkirtPrim:=ObjAt(ArrOf(ObjAt(ArrOf(FDoc.Root,'meshes'),
      IntOf(FDoc.NodeObj(Item.Get('node',-1)),'mesh',-1)),'primitives'),PrimIndex);
    SkirtUV:=WardrobeReadAcc(FDoc,IntOf(ObjOf(SkirtPrim,'attributes'),'TEXCOORD_0',-1),UVComponents);
    if(UVComponents<>2)or(Length(SkirtUV)<>Coord.FdPoint.Count*2)then
      raise EReadError.Create('Skirt requires its sewn panel coordinates');
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='acSkirtParam';Attr.NumComponents:=2;
    for I:=0 to Coord.FdPoint.Count-1 do begin
      Attr.FdValue.Items.Add(SkirtUV[I*2]);
      Attr.FdValue.Items.Add(SkirtUV[I*2+1]);
    end;
    Geo.FdAttrib.Add(Attr);
    VS.Contents:=ShortSkirtShader+ClothVS;
  end;
  if(Item.Get('tailPrimitive',-1)>=0)or
    ((Item.Get('skirtPrimitive',-1)>=0)and(Item.Get('skirtPrimitive',-1)=PrimIndex))then
    AddRigParameters(Eff);
  Eff.SetParts([VS]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);Eff.Scene:=FRoot.Scene;
end;

procedure TAvatarClothMotion.MeasureWaist;
var Panel:TCoordinateNode;I:Integer;P:TVector3;
begin
  { The same garment can dress very different bodies. Measure the sewn
    side and front on the fitted rest surface, after the body morph.
    Sleeves and the lower leg envelope do not define either contact. }
  FRig.WaistSide:=0;FRig.WaistFront:=0;FRig.ThighSide:=0;
  if FWaistScale<=0 then Exit;
  { The fingertips pass the outside of the upper thigh, below the
    waistband. Measure the actual side seam before adding any padding. }
  for Panel in FThighPanels do
    for I:=0 to Panel.FdPoint.Count-1 do begin
      P:=Panel.FdPoint.Items[I]/FWaistScale;
      if (P.Y>0.71) and (P.Y<0.94) then
        FRig.ThighSide:=Max(FRig.ThighSide,Abs(P.X));
    end;
  for Panel in FWaistPanels do
    for I:=0 to Panel.FdPoint.Count-1 do begin
      P:=Panel.FdPoint.Items[I]/FWaistScale;
      if Abs(P.X)>0.242 then Continue;
      if (P.Y>1.115) and (P.Y<1.190) then
        FRig.WaistSide:=Max(FRig.WaistSide,Abs(P.X));
      if (P.Y>1.050) and (P.Y<1.125) then
        FRig.WaistFront:=Max(FRig.WaistFront,P.Z);
    end;
end;

procedure TAvatarClothMotion.RefreshSurfaceBindings;
var I,V,K,A,B,C,Near:Integer;T,Value:Single;Binding:^TClothSurfaceBinding;
  Discrete:Boolean;
begin
  RefreshSkirtFit;
  MeasureWaist;
  { These are rest-surface fields. Transfer them only when body parameters
    change, not every pose. Animation still uses the shared GPU skin path. }
  for I:=0 to High(FSurfaceBindings)do begin
    Binding:=@FSurfaceBindings[I];C:=Binding^.Source.NumComponents;
    Discrete:=(Binding^.Source.NameField='riderPsdSpan')or(Binding^.Source.NameField='riderTissue');
    for V:=0 to High(Binding^.Map)do begin
      A:=Round(Binding^.Map[V].X);B:=Round(Binding^.Map[V].Y);T:=Binding^.Map[V].Z;
      Near:=A;if T>0.5 then Near:=B;
      for K:=0 to C-1 do begin
        if Discrete then Value:=Binding^.Source.FdValue.Items[Near*C+K]
        else Value:=Binding^.Source.FdValue.Items[A*C+K]*(1-T)+Binding^.Source.FdValue.Items[B*C+K]*T;
        Binding^.Target.FdValue.Items[V*C+K]:=Value;
      end;
    end;
    Binding^.Target.FdValue.Changed;
  end;
end;

procedure TAvatarClothMotion.Update(Dt,Speed: Single;const Offset:TVector3;Reset:Boolean);
var I,K: Integer;
  Local,World,Inverse,ToParent:TMatrix4;Forward,Wind,Gravity:TVector3;
  Offsets:THemOffsets;
  GpuOffsets:array[0..HemMovingPoints-1]of TVector4;
  Numeric:TClothSimulationState;
  Stamp:TCharacterCpuStamp;
begin
  for I:=0 to High(FSolvers) do FSolvers[I].Update(Dt,Speed,TripoRig.V3(Offset.X,Offset.Y,Offset.Z),Reset);
  if Length(FSolvers)>0 then UploadPhysics;
  if FHem<>nil then begin
    BeginCharacterCpu(Stamp);
    if Reset then FHem.Reset;
    Local:=TMatrix4.Identity;Local.Data[3,0]:=Offset.X;Local.Data[3,1]:=Offset.Y;Local.Data[3,2]:=Offset.Z;
    World:=Local;
    if FHasFrame then begin Local:=FLocalFrame;World:=FWorldFrame end;
    UpdateGarmentPose;
    ToParent:=TMatrix4.Identity;if World.TryInverse(Inverse)then ToParent:=Local*Inverse;
    Forward:=World.MultDirection(Vector3(0,0,1));
    if Forward.LengthSqr>1e-8 then Forward:=Forward.Normalize;
    Wind:=ToParent.MultDirection(FWind-Forward*Max(0,Speed));
    Gravity:=ToParent.MultDirection(Vector3(0,-9.81,0));
    if Local.TryInverse(Inverse)then for I:=0 to 3 do begin
      K:=0;if I>=2 then K:=2;
      if FLegValid[I]then FHem.SetLegSection(I,Inverse.MultPoint(FLegA[I]),Inverse.MultPoint(FLegB[I]),
        FLegWidthEnvelope.Data[K]*FBuild,FLegEnvelope.Data[K]*FBuild,
        FLegWidthEnvelope.Data[K+1]*FBuild,FLegEnvelope.Data[K+1]*FBuild,FLegCentreOffset*FBuild,
        FLegInnerEnvelope.Data[K]*FBuild,FLegInnerEnvelope.Data[K+1]*FBuild)
      else FHem.SetLeg(I,TVector3.Zero,TVector3.Zero,0);
    end;
    EndCharacterCpu(ccClothPose,Stamp);
    BeginCharacterCpu(Stamp);
    FHem.Advance(Dt,Local,Gravity,Wind,ToParent.MultDirection(Forward),Speed);
    EndCharacterCpu(ccClothHem,Stamp);
    BeginCharacterCpu(Stamp);
    FHem.Offsets(Offsets);
    for I:=0 to HemMovingPoints-1 do GpuOffsets[I]:=Vector4(Offsets[I].X,Offsets[I].Y,Offsets[I].Z,0);
    { Update one tiny float texture in place, shared by all panels and
      render passes. Keep the CPU image current for first upload/context
      recreation; no scene/geometry invalidation or texture reallocation. }
    Move(GpuOffsets,FHemTexture.FdImage.Value.RawPixels^,SizeOf(GpuOffsets));
    if FHemTexture.InternalRendererResource<>nil then
      FHemTexture.InternalRendererResource.UpdateTextureContentsRgbaFloat(HemRing,HemRows-1,@GpuOffsets[0]);
    EndCharacterCpu(ccClothUpload,Stamp);
  end;
  Dt:=EnsureRange(Dt,0.0,0.1);if Dt<=0 then Exit;
  Numeric:=Default(TClothSimulationState);
  Numeric.Time:=FTime;Numeric.Drive:=FDrive;Numeric.Velocity:=FVelocity;Numeric.LastSpeed:=FLastSpeed;
  AdvanceClothMotionState(Numeric,Dt,Speed);
  FTime:=Numeric.Time;FDrive:=Numeric.Drive;FVelocity:=Numeric.Velocity;FLastSpeed:=Numeric.LastSpeed;
  for I:=0 to High(FMotions) do FMotions[I].Send(Vector2(FTime,FDrive));
end;

function TAvatarClothMotion.SurfaceCount: Integer;
begin Result:=Length(FMotions)+Length(FBindings)+FDenimSurfaces end;

procedure TAvatarClothMotion.State(O:TJSONObject);
var A:TJSONArray;I,EdgeA,EdgeB:Integer;Error:Single;S:TJSONObject;
begin
  O.Add('fabric_surfaces',FFabricSurfaces);
  O.Add('fabric_material','procedural_weave_relief');
  if FDenimSurfaces>0 then O.Add('denim_deformation','gpu_pose_folds');
  if FHem<>nil then begin
    FHem.StretchPeak(EdgeA,EdgeB,Error);
    O.Add('hem_dynamics',TJSONObject.Create([
    'particles',HemPoints,'free_particles',HemMovingPoints,'time',FHem.SimulatedTime,
    'max_displacement_m',FHem.MaxDisplacement,'max_velocity_mps',FHem.MaxSpeed,
    'max_stretch_m',Abs(Error),'torso_displacement_m',FHem.TorsoDisplacement,
    'strain_edge_a',EdgeA,'strain_edge_b',EdgeB,'strain_error_m',Error,
    'strain_travel_a_m',FHem.PointDisplacement(EdgeA),'strain_travel_b_m',FHem.PointDisplacement(EdgeB),
    'support','armhole_seam','solver','xpbd_drape','mesh_deformation','gpu']));
  end;
  if FHem<>nil then O.Add('lower_layer_contact_radii',TJSONArray.Create([
    FLegEnvelope.X,FLegEnvelope.Y,FLegEnvelope.Z,FLegEnvelope.W]));
  if FHem<>nil then O.Add('lower_layer_contact_widths',TJSONArray.Create([
    FLegWidthEnvelope.X,FLegWidthEnvelope.Y,FLegWidthEnvelope.Z,FLegWidthEnvelope.W]));
  if FHem<>nil then O.Add('lower_layer_contact_inner_widths',TJSONArray.Create([
    FLegInnerEnvelope.X,FLegInnerEnvelope.Y,FLegInnerEnvelope.Z,FLegInnerEnvelope.W]));
  A:=TJSONArray.Create;O.Add('cloth_physics',A);
  for I:=0 to High(FSolvers) do begin S:=TJSONObject.Create;FSolvers[I].State(S);A.Add(S) end;
end;

procedure TAvatarClothMotion.CaptureSimulation(var State:TClothSimulationState);
begin
  State.Time:=FTime;
  State.Drive:=FDrive;
  State.Velocity:=FVelocity;
  State.LastSpeed:=FLastSpeed;
  State.LocalFrame:=FLocalFrame;
  State.WorldFrame:=FWorldFrame;
  State.Wind:=FWind;
  State.HasFrame:=FHasFrame;
  State.LegA:=FLegA;
  State.LegB:=FLegB;
  State.LegValid:=FLegValid;
  State.Build:=FBuild;
  if FSimulate and(Length(FSolvers)>0)then
    raise EInvalidOperation.Create('Shared actors require the reduced garment cage');
  if FHem<>nil then FHem.CaptureSimulation(State.Hem);
end;

procedure TAvatarClothMotion.RestoreSimulation(const State:TClothSimulationState);
begin
  FTime:=State.Time;
  FDrive:=State.Drive;
  FVelocity:=State.Velocity;
  FLastSpeed:=State.LastSpeed;
  FLocalFrame:=State.LocalFrame;
  FWorldFrame:=State.WorldFrame;
  FWind:=State.Wind;
  FHasFrame:=State.HasFrame;
  FLegA:=State.LegA;
  FLegB:=State.LegB;
  FLegValid:=State.LegValid;
  FBuild:=State.Build;
  if FHem<>nil then FHem.RestoreSimulation(State.Hem);
end;
end.
