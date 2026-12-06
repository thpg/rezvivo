unit CharacterPoseComputePost;
{$mode objfpc}{$H+}
{ GPU post-pose constants. Numeric packing and scalar reference only here;
  app owns dispatch/publication. No production readback or mutable scene access. }
interface
uses SysUtils,Math,CastleVectors,AvatarGaitCompute,RiderBodyDeformation,
  RiderPoseCorrectives,RiderPosePreparation,RiderGarmentSupport;
type
  TCharacterPosePostActor=packed record
    Data:TAvatarComputeUInt4; { profileBase,frameBase,poseBase,paletteCount }
    OutputRange:TAvatarComputeUInt4; { outputBase,bodyRowCount,psdControlCount,0 }
  end;
  TCharacterPosePostLayout=record
    BodyRows,PsdRows,GarmentOffset,TotalRows:Integer;
  end;
{ Bindings: 0 immutable profile vec4 rows,1 per-actor frame vec4 rows,
  2 AvatarGaitCompute output vec4 rows,3 PostActor records,4 result vec4 rows.
  Output base: body vec4 rows; packed PSD floats (xyzw); nine garment vectors.
  Caller submits one program per authored PSD source/model generation, not
  one compile per profile. All matrix inputs retain the native palette basis. }
function CharacterPosePostLayout(const Profile:TBodyComputeProfile;PsdCount:Integer):TCharacterPosePostLayout;
procedure PackCharacterPosePostProfile(const Profile:TBodyComputeProfile;
  var Rows:TAvatarComputeRows;out Base:LongWord);
procedure PackCharacterPosePostFrame(const Frame:TBodyComputeFrame;const Face:TVector4;
  var Rows:TAvatarComputeRows;out Base:LongWord);
function CharacterPosePostShaderSource(const AuthoredPsdWeights:string):AnsiString;
{ Diagnostic scalar oracle: compares the same pure Body and expression
  evaluators. PsdAvailable=False explicitly identifies authored GLSL fallback.
  No graph Send/events or GPU calls occur. PoseRows is a diagnostic CPU copy,
  never a requirement of production dispatch. }
procedure EvaluateCharacterPosePostReference(const Profile:TBodyComputeProfile;
  const Frame:TBodyComputeFrame;const Face:TVector4;Correctives:TRiderPoseCorrectives;
  const PoseRows:TAvatarComputeRows;PoseBase:Integer;PsdCount:Integer;
  out Output:TAvatarComputeRows;out PsdAvailable:Boolean);
implementation
function CharacterPosePostTemplate:AnsiString;forward;
function CharacterPosePostShaderSource(const AuthoredPsdWeights:string):AnsiString;
var Weights:string;
begin
  Weights:=AuthoredPsdWeights;
  if Weights=''then Weights:='float riderPsdWeight(int id){return 0.0;}';
  Result:=StringReplace(CharacterPosePostTemplate,'/*__PSD_EXPRESSIONS__*/',Weights,[]);
end;
function CharacterPosePostLayout(const Profile:TBodyComputeProfile;PsdCount:Integer):TCharacterPosePostLayout;
begin
  if PsdCount<0 then raise EArgumentException.Create('Negative PSD count');
  Result.BodyRows:=Length(Profile.Muscles)*2+2+Length(Profile.Thighs)*2;
  Result.PsdRows:=(PsdCount+3)div 4;Result.GarmentOffset:=Result.BodyRows+Result.PsdRows;
  Result.TotalRows:=Result.GarmentOffset+9;
end;
procedure PackCharacterPosePostProfile(const Profile:TBodyComputeProfile;
  var Rows:TAvatarComputeRows;out Base:LongWord);
var I,K,B,At,GarmentAt:Integer;M:TRiderPoseMuscle;T:TRiderPoseThigh;
  procedure Row(N:Integer;const V:TVector4);
  var C:Integer;
  begin for C:=0 to 3 do Rows[B+N][C]:=V.Data[C] end;
  procedure Vec(N:Integer;const V:TVector3;W:Single);
  begin Row(N,Vector4(V,W)) end;
  procedure Joint(J:Integer);
  begin if(J<0)or(J>=Profile.JointCount)then raise EArgumentException.Create('Post profile joint invalid') end;
begin
  if(Profile.JointCount<=0)or(Profile.JointCount>AvatarPoseComputeMaxJoints)then
    raise EArgumentException.Create('Post profile joint count invalid');
  if not Profile.PsdContactValid then raise EArgumentException.Create('Post profile requires actual corrective contact thresholds');
  GarmentAt:=5+Length(Profile.Muscles)*4+Length(Profile.Thighs)*2;
  Base:=Length(Rows);B:=Base;SetLength(Rows,B+GarmentAt+88);
  for I:=B to High(Rows)do Rows[I]:=Default(TAvatarComputeVec4);
  Row(0,Vector4(Length(Profile.Muscles),Length(Profile.Thighs),GarmentAt,Ord(Profile.Garment.Ready)));
  Vec(1,Profile.BellyCentre,Profile.ThighRadius);Vec(2,Profile.BellyRadii,0);Row(3,Profile.Profile);Vec(4,Profile.PsdContact,0);
  At:=5;
  for I:=0 to High(Profile.Muscles)do begin
    M:=Profile.Muscles[I];Joint(M.JA);Joint(M.JB);
    if M.Channel>7 then raise EArgumentException.Create('Post muscle dynamics channel invalid');
    Vec(At,M.A,M.JA);Vec(At+1,M.B,M.JB);Row(At+2,M.Response);
    Row(At+3,Vector4(M.RestLength,M.Channel,Ord(M.BroadAttachment),0));Inc(At,4);
  end;
  for I:=0 to High(Profile.Thighs)do begin
    T:=Profile.Thighs[I];Joint(T.JA);Joint(T.JB);Vec(At,T.A,T.JA);Vec(At+1,T.B,T.JB);Inc(At,2);
  end;
  if Profile.Garment.Ready then begin
    for I:=0 to 15 do begin
      At:=GarmentAt+I*4;
      Vec(At,Profile.Garment.Anchors[I].P,Profile.Garment.Anchors[I].Blend);
      Vec(At+1,Profile.Garment.Anchors[I].C,0);
      for K:=0 to 3 do begin
        if Profile.Garment.Anchors[I].W[K]>0 then Joint(Profile.Garment.Anchors[I].J[K]);
        Rows[B+At+2][K]:=Profile.Garment.Anchors[I].J[K];Rows[B+At+3][K]:=Profile.Garment.Anchors[I].W[K];
      end;
    end;
    for I:=0 to 11 do begin Vec(GarmentAt+64+I,Profile.Garment.RestU[I],0);Vec(GarmentAt+76+I,Profile.Garment.RestV[I],0) end;
  end;
end;
procedure PackCharacterPosePostFrame(const Frame:TBodyComputeFrame;const Face:TVector4;
  var Rows:TAvatarComputeRows;out Base:LongWord);
var I,K,B,Count:Integer;
begin
  Base:=Length(Rows);B:=Base;Count:=Max(4,Length(Frame.Dynamics));SetLength(Rows,B+2+Count);
  for I:=B to High(Rows)do Rows[I]:=Default(TAvatarComputeVec4);
  Rows[B][0]:=Frame.Frame.X;Rows[B][1]:=Frame.Frame.Y;Rows[B][2]:=Count;
  for K:=0 to 3 do Rows[B+1][K]:=Face.Data[K];
  for I:=0 to High(Frame.Dynamics)do for K:=0 to 3 do Rows[B+2+I][K]:=Frame.Dynamics[I].Data[K];
end;
procedure EvaluateCharacterPosePostReference(const Profile:TBodyComputeProfile;
  const Frame:TBodyComputeFrame;const Face:TVector4;Correctives:TRiderPoseCorrectives;
  const PoseRows:TAvatarComputeRows;PoseBase:Integer;PsdCount:Integer;
  out Output:TAvatarComputeRows;out PsdAvailable:Boolean);
var J,C,R,I,B:Integer;M:TMatrix4;Joints:TMatrix4List;Values,Dynamics:TVector4List;
  Angles:array of TVector3;Weights:TCorrectiveComputeWeights;Garment:TRiderGarmentSupport;
  Stretch:TGarmentPanelStretch;Layout:TCharacterPosePostLayout;
begin
  Layout:=CharacterPosePostLayout(Profile,PsdCount);
  if(PoseBase<0)or(QWord(PoseBase)+1+QWord(Profile.JointCount)*6>QWord(Length(PoseRows)))then
    raise EArgumentException.Create('Post reference pose range invalid');
  SetLength(Output,Layout.TotalRows);for I:=0 to High(Output)do Output[I]:=Default(TAvatarComputeVec4);
  Joints:=TMatrix4List.Create;Values:=TVector4List.Create;Dynamics:=TVector4List.Create;
  try
    Joints.Count:=Profile.JointCount;Values.Count:=Layout.BodyRows;
    SetLength(Angles,Profile.JointCount);
    for J:=0 to Profile.JointCount-1 do begin
      B:=PoseBase+1+J*6;
      for C:=0 to 3 do for R:=0 to 3 do M.Data[C,R]:=PoseRows[B+C][R];Joints[J]:=M;
      Angles[J]:=Vector3(PoseRows[B+5][0],PoseRows[B+5][1],PoseRows[B+5][2]);
    end;
    Dynamics.Count:=Max(4,Length(Frame.Dynamics));for I:=0 to Dynamics.Count-1 do Dynamics[I]:=Vector4(0,0,0,0);
    for I:=0 to High(Frame.Dynamics)do Dynamics[I]:=Frame.Dynamics[I];
    RiderPoseBody(Joints,Profile.Muscles,Profile.Thighs,Profile.Profile,Frame.Frame,Dynamics,
      Profile.BellyCentre,Profile.BellyRadii,Profile.ThighRadius,Values);
    for I:=0 to Values.Count-1 do for C:=0 to 3 do Output[I][C]:=Values[I].Data[C];
    PsdAvailable:=PsdCount=0;
    if Correctives<>nil then begin
      PsdAvailable:=Correctives.EvaluateComputeWeights(Angles,Face,Weights);
      if PsdAvailable then begin
        if Length(Weights)<>PsdCount then raise EArgumentException.Create('Post reference PSD count mismatch');
        for I:=0 to High(Weights)do Output[Layout.BodyRows+I div 4][I mod 4]:=Weights[I];
      end;
    end;
    Garment:=TRiderGarmentSupport.Create;
    try Garment.RestoreFit(Profile.Garment);Stretch:=Garment.Evaluate(Joints)
    finally Garment.Free end;
    for I:=0 to 8 do for C:=0 to 3 do Output[Layout.GarmentOffset+I][C]:=Stretch[I].Data[C];
  finally Dynamics.Free;Values.Free;Joints.Free end;
end;
function CharacterPosePostTemplate:AnsiString;
begin
  Result:=
    '#version 430 core'#10 +
    '// Generated authored PSD expressions are injected at the marked position.'#10 +
    'layout(local_size_x=32) in;'#10 +
    'struct PostActor {uvec4 data;uvec4 outputRange;};'#10 +
    'layout(std430,binding=0) readonly buffer ProfileData {vec4 profileRows[];};'#10 +
    'layout(std430,binding=1) readonly buffer FrameData {vec4 frameRows[];};'#10 +
    'layout(std430,binding=2) readonly buffer PoseData {vec4 poseRows[];};'#10 +
    'layout(std430,binding=3) readonly buffer ActorData {PostActor actors[];};'#10 +
    'layout(std430,binding=4) writeonly buffer PostResults {vec4 outputRows[];};'#10 +
    'uniform uint actorCount;'#10 +
    'PostActor actor;uint profileBase,frameBase,poseBase;'#10 +
    'vec4 uRiderFaceShape;'#10 +
    'vec3 uRiderPsdContact;'#10 +
    'mat4 joint(int j){uint p=poseBase+1u+uint(j)*6u;return mat4(poseRows[p],poseRows[p+1u],poseRows[p+2u],poseRows[p+3u]);}'#10 +
    'vec4 jointQuat(int j){return poseRows[poseBase+1u+uint(j)*6u+4u];}'#10 +
    'float riderPsdComponent(int j,int axis){return poseRows[poseBase+1u+uint(j)*6u+5u][axis];}'#10 +
    '/*__PSD_EXPRESSIONS__*/'#10 +
    'vec3 garmentPoint(uint base){'#10 +
    ' vec4 pBlend=profileRows[base],c=profileRows[base+1u],indices=profileRows[base+2u],weights=profileRows[base+3u];'#10 +
    ' int d=0;for(int i=1;i<4;i++)if(weights[i]>weights[d])d=i;'#10 +
    ' vec4 ref=jointQuat(int(indices[d])),q=vec4(0);vec3 linear=vec3(0),centre=vec3(0);'#10 +
    ' for(int i=0;i<4;i++)if(weights[i]>0){'#10 +
    '  mat4 m=joint(int(indices[i]));vec4 h=m*vec4(pBlend.xyz,1);linear+=h.xyz*weights[i];'#10 +
    '  h=m*vec4(c.xyz,1);centre+=h.xyz*weights[i];vec4 qi=jointQuat(int(indices[i]));if(dot(qi,ref)<0)qi=-qi;q+=qi*weights[i];'#10 +
    ' }'#10 +
    ' float l=sqrt(dot(q,q));if(l<1e-8)return linear;q*=1.0/l;'#10 +
    ' vec3 v=pBlend.xyz-c.xyz,axis=q.xyz;v+=cross(axis,cross(axis,v)+v*q.w)*2;'#10 +
    ' return linear*(1-pBlend.w)+(v+centre)*pBlend.w;'#10 +
    '}'#10 +
    'vec3 strain(vec3 restU,vec3 restV,vec3 u,vec3 v){'#10 +
    ' float e=dot(restU,restU),f=dot(restU,restV),g=dot(restV,restV),height=g-f*f/max(e,1e-12);'#10 +
    ' if(e<1e-10||height<1e-10)return vec3(1,1,0);'#10 +
    ' vec3 du=u/sqrt(e),dv=(v-u*(f/e))/sqrt(height);'#10 +
    ' return vec3(clamp(length(dv),.55,1.45),clamp(length(du),.55,1.45),clamp(dot(du,dv),-.65,.65));'#10 +
    '}'#10 +
    'void main(){'#10 +
    ' uint index=gl_GlobalInvocationID.x;if(index>=actorCount)return;actor=actors[index];profileBase=actor.data.x;frameBase=actor.data.y;poseBase=actor.data.z;'#10 +
    ' vec4 counts=profileRows[profileBase],profile=profileRows[profileBase+3u];int muscleCount=int(counts.x),thighCount=int(counts.y);uint outBase=actor.outputRange.' +
    'x;'#10 +
    ' vec2 frame=frameRows[frameBase].xy;uRiderFaceShape=frameRows[frameBase+1u];uRiderPsdContact=profileRows[profileBase+4u].xyz;'#10 +
    ' float share=clamp(.28+.16*profile.y-.12*profile.x,.10,.52);'#10 +
    ' for(int i=0;i<muscleCount;i++){'#10 +
    '  uint p=profileBase+5u+uint(i)*4u;vec4 pa=profileRows[p],pb=profileRows[p+1u],response=profileRows[p+2u],meta=profileRows[p+3u];'#10 +
    '  vec3 a=(joint(int(pa.w))*vec4(pa.xyz,1)).xyz,b=(joint(int(pb.w))*vec4(pb.xyz,1)).xyz,axis=b-a;'#10 +
    '  float len=max(length(axis),.001);axis=axis/len;float tissue=0,activation;int channel=int(meta.y);'#10 +
    '  if(frameRows[frameBase+2u+3u].w>.5){'#10 +
    '   if(channel>=0){int side=channel/4,part=channel-4*side;activation=frameRows[frameBase+2u+uint(side)][part];if(part==0)tissue=frameRows[frameBase+4u][side];els' +
    'e if(part==1)tissue=frameRows[frameBase+4u][2+side];}'#10 +
    '   else activation=clamp(frame.x*.12,0.0,.35);'#10 +
    '  }else{float wave=max(0,cos(6.2831853*(frame.y-response.x)));activation=clamp(frame.x*.5,0.0,1.0)*((1-response.y)+(.08+.92*wave*wave)*response.y);}'#10 +
    '  float stretch=(clamp(sqrt(meta.x/len),.90,1.12)-1)*response.w+response.z*activation;'#10 +
    '  outputRows[outBase+uint(i)*2u]=vec4(a,len);outputRows[outBase+uint(i)*2u+1u]=vec4(axis,stretch*share+tissue);'#10 +
    ' }'#10 +
    ' uint base=outBase+uint(muscleCount)*2u;float soft=clamp(.45+.22*profile.x-.12*profile.y,.25,.8);'#10 +
    ' vec3 c=profileRows[profileBase+1u].xyz,r=profileRows[profileBase+2u].xyz;'#10 +
    ' c.z+=.035*profile.x;r.x*=1+.35*profile.x;r.z*=1+.65*profile.x;'#10 +
    ' float radius=profileRows[profileBase+1u].w*(1+.28*profile.x+.24*profile.y);'#10 +
    ' outputRows[base]=vec4(c,soft);outputRows[base+1u]=vec4(r,radius);'#10 +
    ' for(int i=0;i<thighCount;i++){'#10 +
    '  uint p=profileBase+5u+uint(muscleCount)*4u+uint(i)*2u;vec4 pa=profileRows[p],pb=profileRows[p+1u];'#10 +
    '  vec3 a=(joint(int(pa.w))*vec4(pa.xyz,1)).xyz,b=(joint(int(pb.w))*vec4(pb.xyz,1)).xyz-a;'#10 +
    '  outputRows[base+2u+uint(i)*2u]=vec4(a,max(dot(b,b),.0001));outputRows[base+3u+uint(i)*2u]=vec4(b,0);'#10 +
    ' }'#10 +
    ' uint psdBase=outBase+actor.outputRange.y,psdRows=(actor.outputRange.z+3u)/4u;'#10 +
    ' for(uint row=0;row<psdRows;row++){vec4 weights=vec4(0);for(uint lane=0;lane<4u;lane++){uint id=row*4u+lane;if(id<actor.outputRange.z)weights[lane]=riderPsdWeig' +
    'ht(int(id));}outputRows[psdBase+row]=weights;}'#10 +
    ' uint garmentBase=psdBase+psdRows;vec4 values[9];for(int i=0;i<6;i++)values[i]=vec4(1);for(int i=6;i<9;i++)values[i]=vec4(0);'#10 +
    ' if(counts.w>.5){'#10 +
    '  uint gbase=profileBase+uint(counts.z);vec3 points[16];for(int i=0;i<16;i++)points[i]=garmentPoint(gbase+uint(i)*4u);'#10 +
    '  for(int i=0;i<3;i++)for(int k=0;k<4;k++){'#10 +
    '   int left=(k+3)%4,right=(k+1)%4;vec3 u=(points[i*4+right]-points[i*4+left]+points[(i+1)*4+right]-points[(i+1)*4+left])*.25,v=points[(i+1)*4+k]-points[i*4+k];'#10 +
    '   uint n=uint(i*4+k);vec3 s=strain(profileRows[gbase+64u+n].xyz,profileRows[gbase+76u+n].xyz,u,v);'#10 +
    '   values[i][k]=s.x;values[i+3][k]=s.y;values[i+6][k]=s.z;'#10 +
    '  }'#10 +
    ' }'#10 +
    ' for(uint i=0;i<9u;i++)outputRows[garmentBase+i]=values[i];'#10 +
    '}'#10;
end;
end.
