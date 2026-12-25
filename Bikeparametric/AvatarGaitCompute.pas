unit AvatarGaitCompute;
{$mode objfpc}{$H+}
interface
uses SysUtils, Math, TripoRig, AvatarGait;
const
  AvatarPoseComputeAbiVersion=3;
  AvatarPoseComputeHasGaitPhase=True; { shared with the tested GPU locomotion path }
  AvatarPoseComputeGaitMode=High(LongWord);
  AvatarPoseGaitFrameRows=14;
  AvatarPoseGaitFixedRows=32;
  AvatarPoseComputeMaxJoints=128;
  AvatarPoseRigJointRows=13; { parent/first/stop, local4, world4, native IBM4 }
  AvatarPosePaletteRows=5;   { mapped rig index, exact imported IBM4 }
  AvatarPoseOutputJointRows=6; { skin4, quaternion, local-delta Euler }
  apSetLocalQuaternion=1;
  apSetWorldQuaternion=2;
  apApplyWorldQuaternion=3;
  apSolveTwoBone=4; { non-stabilized, as current gait }
  apForearmTwist=5; { forearm, hand, twist1; twist2 in A.x }
  apFingerGrip=6; { joint, unused, unused; A=(bendDeg, spreadDeg, grip,0) }
type
  TAvatarComputeVec4=array[0..3]of Single;
  TAvatarComputeUInt4=array[0..3]of LongWord;
  TAvatarComputeRows=array of TAvatarComputeVec4;
  TAvatarComputeIndices=array of Integer;
  { std430: 176 bytes. All addresses below are vec4-row indices except
    OpBase/OpCount (operation records) and output base (vec4 rows). }
  TAvatarComputeActor=packed record
    Rig:TAvatarComputeUInt4; { jointBase, jointCount, topologicalOrderBase, paletteBase }
    Ops:TAvatarComputeUInt4; { opBase, opCount, outputBase, paletteCount }
    ModelOffset:TAvatarComputeVec4;
    PaletteLeft,JointSceneBasis:TTripoMat4;
  end;
  TAvatarComputeOperation=packed record
    Code:TAvatarComputeUInt4; { opcode, joint/upper, mid/hand, end/twist1 }
    A,B:TAvatarComputeVec4;
  end;
{ These helpers pack existing numeric rig data only, never scenes/GL/resources.
  App must supply EXACT imported palette IBM/order and explicit scene basis.
  Gait mode: Ops[1]=AvatarPoseComputeGaitMode, Ops[0]=prepared base,
  ModelOffset[3]=wrapped phase; output root row is solved gait Offset.
  GaitFrame follows palette output, 14 rows. Prepared size=32+JointCount.
  Shader source and numeric CPU reference remain separate parity paths. }
procedure PackAvatarComputeRig(R:TTripoRig;var Rows:TAvatarComputeRows;
  out JointBase,OrderBase:LongWord);
procedure PackAvatarComputePalette(const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;RigJointCount:Integer;
  var Rows:TAvatarComputeRows;out PaletteBase:LongWord);
procedure PackAvatarComputeGait(R:TTripoRig;const Prepared:TGaitPrepared;
  Speed:Single;Running:Boolean;RunBlend,GroundSlope:Single;
  var Rows:TAvatarComputeRows;out PreparedBase:LongWord);
{ Reuse a cold packed fitted rig; only phase-independent numeric gait rows change.
  Template and destination never alias. No joint lookup or mutable rig access. }
procedure RepackAvatarComputeGait(const Template:TAvatarComputeRows;TemplateBase:Integer;
  const Prepared:TGaitPrepared;out Rows:TAvatarComputeRows;out PreparedBase:LongWord);
procedure DecodeAvatarComputeGaitFrame(const Rows:TAvatarComputeRows;Base:Integer;
  const Prepared:TGaitPrepared;out Frame:TGaitFrame);
function AvatarComputeIdentityActor:TAvatarComputeActor;
function AvatarGaitComputeShaderSource:AnsiString;
{ CPU operation oracle uses the SAME rig operations, not an alternative gait.
  Mutates R pose (not fit); caller owns its evaluation scope/restore.
  Output is compact (row 0), regardless of Actor.Ops[2] GPU destination base. }
procedure EvaluateAvatarComputeOps(R:TTripoRig;const Ops:array of TAvatarComputeOperation;
  const Actor:TAvatarComputeActor;const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;out Output:TAvatarComputeRows);
procedure EvaluateAvatarComputeGaitReference(R:TTripoRig;
  Phase,Speed:Single;Running:Boolean;RunBlend,GroundSlope:Single;
  const Actor:TAvatarComputeActor;const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;out Frame:TGaitFrame;
  out Output:TAvatarComputeRows);
implementation
function AvatarGaitComputeShaderSource:AnsiString;
begin
  Result:=
    '#version 430 core'#10 +
    '// ABI v3: subtree intervals in rig headers, joint/parent pairs in order rows, two finger poses.'#10 +
    '// Each invocation owns one actor; operations preserve serial joint dependencies.'#10 +
    'layout(local_size_x=32) in;'#10 +
    '#define MAX_JOINTS 128'#10 +
    'struct Actor {uvec4 rig;uvec4 ops;vec4 modelOffset;mat4 paletteLeft;mat4 jointSceneBasis;};'#10 +
    'struct Operation {uvec4 code;vec4 a;vec4 b;};'#10 +
    'layout(std430,binding=0) readonly buffer RigRows {vec4 rigRows[];};'#10 +
    'layout(std430,binding=1) readonly buffer Actors {Actor actors[];};'#10 +
    'layout(std430,binding=2) readonly buffer Operations {Operation operations[];};'#10 +
    'layout(std430,binding=3) writeonly buffer Results {vec4 results[];};'#10 +
    'uniform uint actorCount;'#10 +
    'mat4 delta[MAX_JOINTS],world[MAX_JOINTS];'#10 +
    'Actor actor;int jointCount;ivec2 gaitHands;'#10 +
    'const vec4 QI=vec4(0,0,0,1);'#10 +
    'vec3 norm3(vec3 v){float l=length(v);return l<1e-12?vec3(0):v*(1.0/l);}'#10 +
    'vec4 qnorm(vec4 q){float l=sqrt(dot(q,q));return l<1e-12?QI:q/l;}'#10 +
    'vec4 qconj(vec4 q){return vec4(-q.xyz,q.w);}'#10 +
    'vec4 qmul(vec4 a,vec4 b){return vec4(a.w*b.xyz+b.w*a.xyz+cross(a.xyz,b.xyz),a.w*b.w-dot(a.xyz,b.xyz));}'#10 +
    'vec3 qrot(vec4 q,vec3 v){vec3 t=2.0*cross(q.xyz,v);return v+q.w*t+cross(q.xyz,t);}'#10 +
    'vec4 qaxis(vec3 axis,float angle){float n=length(axis);if(n<1e-20)return QI;axis=axis/n;float h=angle*.5;return vec4(axis*sin(h),cos(h));}'#10 +
    'vec4 qfromto(vec3 f,vec3 t){'#10 +
    ' vec3 a=norm3(f),b=norm3(t);float d=dot(a,b);'#10 +
    ' if(d>=.999999)return QI;'#10 +
    ' if(d<=-.999999){vec3 axis=cross(vec3(1,0,0),a);if(length(axis)<1e-6)axis=cross(vec3(0,1,0),a);return vec4(norm3(axis),0);}'#10 +
    ' vec3 axis=cross(a,b);float s=sqrt((1.0+d)*2.0);return qnorm(vec4(axis*(1.0/s),s*.5));'#10 +
    '}'#10 +
    'mat4 qmatrix(vec4 q){'#10 +
    ' // TripoRig.Mat4FromQuat column-major convention.'#10 +
    ' float n=sqrt(dot(q,q));if(n<1e-20)return mat4(1);q=q/n;'#10 +
    ' float x=q.x,y=q.y,z=q.z,w=q.w;'#10 +
    ' return mat4(vec4(1-2*(y*y+z*z),2*(x*y+z*w),2*(x*z-y*w),0),'#10 +
    ' vec4(2*(x*y-z*w),1-2*(x*x+z*z),2*(y*z+x*w),0),'#10 +
    ' vec4(2*(x*z+y*w),2*(y*z-x*w),1-2*(x*x+y*y),0),vec4(0,0,0,1));'#10 +
    '}'#10 +
    'vec4 matrixq(mat4 m){'#10 +
    ' vec3 c0=norm3(m[0].xyz),c1=norm3(m[1].xyz),c2=norm3(m[2].xyz);vec4 q;float s,tr=c0.x+c1.y+c2.z;'#10 +
    ' if(tr>0){s=sqrt(tr+1.0)*2;q=vec4((c1.z-c2.y)/s,(c2.x-c0.z)/s,(c0.y-c1.x)/s,.25*s);}'#10 +
    ' else if(c0.x>c1.y&&c0.x>c2.z){s=sqrt(1+c0.x-c1.y-c2.z)*2;q=vec4(.25*s,(c1.x+c0.y)/s,(c2.x+c0.z)/s,(c1.z-c2.y)/s);}'#10 +
    ' else if(c1.y>c2.z){s=sqrt(1+c1.y-c0.x-c2.z)*2;q=vec4((c1.x+c0.y)/s,.25*s,(c2.y+c1.z)/s,(c2.x-c0.z)/s);}'#10 +
    ' else{s=sqrt(1+c2.z-c0.x-c1.y)*2;q=vec4((c2.x+c0.z)/s,(c2.y+c1.z)/s,.25*s,(c0.y-c1.x)/s);}'#10 +
    ' return qnorm(q);'#10 +
    '}'#10 +
    'vec4 paletteq(mat4 m){'#10 +
    ' vec3 c0=m[0].xyz,c1=m[1].xyz,c2=m[2].xyz;vec4 q;float s,tr=c0.x+c1.y+c2.z;'#10 +
    ' if(tr>0){s=sqrt(tr+1.0)*2;q=vec4((c1.z-c2.y)/s,(c2.x-c0.z)/s,(c0.y-c1.x)/s,.25*s);}'#10 +
    ' else if(c0.x>c1.y&&c0.x>c2.z){s=sqrt(max(1e-8,1+c0.x-c1.y-c2.z))*2;q=vec4(.25*s,(c1.x+c0.y)/s,(c2.x+c0.z)/s,(c1.z-c2.y)/s);}'#10 +
    ' else if(c1.y>c2.z){s=sqrt(max(1e-8,1+c1.y-c0.x-c2.z))*2;q=vec4((c1.x+c0.y)/s,.25*s,(c2.y+c1.z)/s,(c2.x-c0.z)/s);}'#10 +
    ' else{s=sqrt(max(1e-8,1+c2.z-c0.x-c1.y))*2;q=vec4((c2.x+c0.z)/s,(c2.y+c1.z)/s,.25*s,(c0.y-c1.x)/s);}'#10 +
    ' return qnorm(q);'#10 +
    '}'#10 +
    'mat4 readMatrix(uint at){return mat4(rigRows[at],rigRows[at+1],rigRows[at+2],rigRows[at+3]);}'#10 +
    'uint jointBase(int j){return actor.rig.x+uint(j)*13u;}'#10 +
    'int parent(int j){return int(rigRows[jointBase(j)].x);}'#10 +
    'mat4 bindLocal(int j){return readMatrix(jointBase(j)+1u);}'#10 +
    'mat4 bindWorld(int j){return readMatrix(jointBase(j)+5u);}'#10 +
    'vec3 bindPos(int j){return bindWorld(j)[3].xyz;}'#10 +
    'bool validJoint(int j){return j>=0&&j<jointCount;}'#10 +
    { The arm solve ends at the wrist. For a procedural gait, evaluate
      finger descendants once in gaitDigits. Operation batches retain
      the full subtree traversal for general parent dependencies. }
    'void fk(int root){'#10 +
    ' int first=0,stop=jointCount;'#10 +
    ' if(root>=0){ivec2 span=ivec2(rigRows[jointBase(root)].yz);first=span.x;stop=span.y;}'#10 +
    ' for(int i=first;i<stop;i++){'#10 +
    '  ivec2 edge=ivec2(rigRows[actor.rig.z+uint(i)].xy);int j=edge.x,p=edge.y;'#10 +
    '  world[j]=p<0?bindLocal(j)*delta[j]:(world[p]*bindLocal(j))*delta[j];'#10 +
    '  if(j==gaitHands.x||j==gaitHands.y)i=int(rigRows[jointBase(j)].z)-1;'#10 +
    ' }'#10 +
    '}'#10 +
    'void setWorld(int j,vec4 q,bool normalizeDelta){'#10 +
    ' if(!validJoint(j))return;int p=parent(j);vec4 pre=matrixq(bindLocal(j));if(p>=0)pre=qmul(matrixq(world[p]),pre);'#10 +
    ' vec4 d=qmul(qconj(pre),q);if(normalizeDelta)d=qnorm(d);delta[j]=qmatrix(d);fk(j);'#10 +
    '}'#10 +
    'vec3 solveJoint(vec3 root,vec3 target,float l1,float l2,vec3 hint){'#10 +
    ' vec3 rt=target-root;float d=length(rt);if(d<1e-6)return root+vec3(0,l1,0);'#10 +
    ' vec3 dir=rt*(1.0/d);if(d>l1+l2-1e-5)d=l1+l2-1e-5;if(d<abs(l1-l2)+1e-5)d=abs(l1-l2)+1e-5;'#10 +
    ' float a=(d*d+l1*l1-l2*l2)/(2*d),h=l1*l1-a*a;if(h<0)h=0;h=sqrt(h);'#10 +
    ' vec3 base=root+dir*a,perp=hint-dir*dot(dir,hint);'#10 +
    ' if(length(perp)<1e-6){perp=cross(dir,vec3(0,0,1));if(length(perp)<1e-6)perp=cross(dir,vec3(0,1,0));}'#10 +
    ' return base+norm3(perp)*h;'#10 +
    '}'#10 +
    'void twoBone(int upper,int mid,int end,vec3 target,vec3 hint){'#10 +
    ' if(!validJoint(upper)||!validJoint(mid)||!validJoint(end))return;'#10 +
    ' vec3 hip=world[upper][3].xyz;float l1=length(bindPos(mid)-bindPos(upper)),l2=length(bindPos(end)-bindPos(mid));'#10 +
    ' vec3 knee=solveJoint(hip,target,l1,l2,hint);int p=parent(upper);'#10 +
    ' vec4 pr=p<0?QI:matrixq(world[p]),cwr=qmul(pr,matrixq(bindLocal(upper)));'#10 +
    ' vec3 axis=norm3(qrot(qconj(matrixq(bindWorld(upper))),bindPos(mid)-bindPos(upper)));'#10 +
    ' vec3 dir=norm3(knee-hip),local=qrot(qconj(cwr),dir);delta[upper]=qmatrix(qfromto(axis,local));fk(upper);'#10 +
    ' vec3 mp=world[mid][3].xyz;p=parent(mid);pr=p<0?QI:matrixq(world[p]);cwr=qmul(pr,matrixq(bindLocal(mid)));'#10 +
    ' axis=norm3(qrot(qconj(matrixq(bindWorld(mid))),bindPos(end)-bindPos(mid)));'#10 +
    ' dir=norm3(target-mp);local=qrot(qconj(cwr),dir);delta[mid]=qmatrix(qfromto(axis,local));fk(mid);'#10 +
    '}'#10 +
    'void forearmTwist(int forearm,int hand,int t1,int t2){'#10 +
    ' // CPU packer must supply validated ForearmTwistJoints chain; no name search.'#10 +
    ' if(!validJoint(forearm)||!validJoint(hand)||!validJoint(t1)||!validJoint(t2))return;'#10 +
    ' vec3 axis=norm3(world[hand][3].xyz-world[forearm][3].xyz);'#10 +
    ' vec4 base=qmul(matrixq(world[forearm]),qconj(matrixq(bindWorld(forearm))));'#10 +
    ' vec4 natural=qmul(base,matrixq(bindWorld(hand))),hq=matrixq(world[hand]);'#10 +
    ' vec4 rel=qnorm(qmul(hq,qconj(natural)));if(rel.w<0)rel=-rel;'#10 +
    ' float angle=2*atan(dot(rel.xyz,axis),rel.w);'#10 +
    ' setWorld(t1,qmul(qaxis(axis,angle*.5),qmul(base,matrixq(bindWorld(t1)))),true);'#10 +
    ' setWorld(t2,qmul(qaxis(axis,angle),qmul(base,matrixq(bindWorld(t2)))),true);'#10 +
    ' setWorld(hand,hq,true);'#10 +
    '}'#10 +
    '// Faithful phase stage of AvatarGait.PoseAvatarGait. Phase-independent fits'#10 +
    '// are CPU-prepared once and occupy rigRows[gaitBase..].'#10 +
    'const float PI=3.14159265358979323846;'#10 +
    'uint gaitBase;float phase,scale,rate,amount,run,pace,runPace,duty,travel,startZ,runStart,halfWidth,supportBase,slope;'#10 +
    'vec3 lat,fwd,up,center,heel[2],toe[2],heelGround[2],toeGround[2],offset;'#10 +
    'vec4 footOrient[2],chestQ;float heights[32],pelvisYaw,shoulderYaw,velocity,acceleration,protraction[2];'#10 +
    'struct FootFrame {bool stance;float phase,pitch,knee,error,soleY,correction;vec3 ankle,contact;};'#10 +
    'FootFrame feet[2];'#10 +
    'float blend(float a,float b,float t){return a+(b-a)*clamp(t,0,1);}'#10 +
    'float ease(float t){t=clamp(t,0,1);return t*t*(3-2*t);}'#10 +
    'float hermite(float a,float b,float da,float db,float t){return (2*t*t*t-3*t*t+1)*a+(t*t*t-2*t*t+t)*da+(-2*t*t*t+3*t*t)*b+(t*t*t-t*t)*db;}'#10 +
    'int gi(int i){return int(rigRows[gaitBase+24u+uint(i/4)][i%4]);}'#10 +
    'int leg(int side,int part){return gi(6+side*4+part);}'#10 +
    'int armId(int side,int part){return gi(14+side*9+part);}'#10 +
    'float support(float p,float d){p=fract(p+2);d=clamp(d,.12,.75);return p<d?sin(PI*p/d)*PI/(4*d):0;}'#10 +
    'float integral1(float x,float d){return x<d?(1-cos(PI*x/d))*.25:.5;}'#10 +
    'float integral2(float x,float d){return x<d?x*.25-d*sin(PI*x/d)/(4*PI):x*.5-d*.25;}'#10 +
    'void vertical(float p,out float h,out float v,out float a){'#10 +
    ' p=fract(p*2+4)*.5;float d=clamp(duty,.12,.75),f=max(rate,.1),a0=integral1(.5,d),v0=-(.75-.5*d-a0);'#10 +
    ' h=9.81/(f*f)*(v0*p+integral2(p,d)+integral2(p+.5,d)-integral2(.5,d)-a0*p-.5*p*p);'#10 +
    ' v=9.81/f*(v0+integral1(p,d)+integral1(p+.5,d)-a0-p);a=9.81*(support(p,d)+support(p+.5,d)-1);'#10 +
    '}'#10 +
    'void bodyMotion(float p,out float h,out float v,out float a){'#10 +
    ' if(amount<=0){h=heights[0];v=0;a=0;return;}'#10 +
    ' if(run>=1){vertical(p,h,v,a);h*=amount;v*=amount;a*=amount;return;}'#10 +
    ' float t=fract(p+2)*32;int i=int(floor(t));t-=float(i);'#10 +
    ' float p0=heights[(i+31)%32],p1=heights[i%32],p2=heights[(i+1)%32],p3=heights[(i+2)%32];'#10 +
    ' float c0=(p0+4*p1+p2)/6,c1=(p2-p0)*.5,c2=(p0-2*p1+p2)*.5,c3=(-p0+3*p1-3*p2+p3)/6,w=32*rate;'#10 +
    ' h=c0+t*(c1+t*(c2+t*c3));v=(c1+t*(2*c2+t*3*c3))*w;a=(2*c2+t*6*c3)*w*w;'#10 +
    ' if(run<=0)return;float rh,rv,ra;vertical(p,rh,rv,ra);h=blend(h,rh*amount,run);v=blend(v,rv*amount,run);a=blend(a,ra*amount,run);'#10 +
    '}'#10 +
    { Same monotone Hermite keys and toe-off derivative as AvatarGait.
      WalkHeight is already constrained by the fitted CPU setup. }
    'float gaitSlope(float a,float b){return a*b>0.?2.*a*b/(a+b):0.;}'#10 +
    'float releaseSlope(bool running){return amount*(running?min(192.,travel/scale*203.):min(330.,travel/scale*305.));}'#10 +
    'float gaitCurve(float t,float u,float v,vec4 y,float first,float last){'#10 +
    ' float a=(y.y-y.x)/u,b=(y.z-y.y)/(v-u),c=(y.w-y.z)/(1.-v);'#10 +
    ' float l=gaitSlope(a,b),r=gaitSlope(b,c);'#10 +
    ' if(t<=u)return hermite(y.x,y.y,first*u,l*u,t/u);'#10 +
    ' if(t<=v)return hermite(y.y,y.z,l*(v-u),r*(v-u),(t-u)/(v-u));'#10 +
    ' return hermite(y.z,y.w,r*(1.-v),last*(1.-v),(t-v)/(1.-v));}'#10 +
    'float walkPitch(float t){'#10 +
    ' float w=amount*blend(.17,1.,ease((rigRows[gaitBase].x/scale-.15)/1.4));'#10 +
    ' if(t<.173)return gaitCurve(t/.44,.098/.44,.173/.44,w*vec4(-21.,-3.85,0.,0.),21.*13.*w*.44,0.);'#10 +
    ' if(t<=.44)return 0.;'#10 +
    ' float kick=releaseSlope(false),late=gaitSlope(6.05*w/.087,33.25*w/.171);'#10 +
    ' if(t<=.829)return gaitCurve((t-.44)/.389,.215/.389,.302/.389,w*vec4(0.,3.25,5.8,11.85),0.,late*.389);'#10 +
    ' return hermite(11.85*w,45.1*w,late*.171,kick*.171,(t-.829)/.171);'#10 +
    '}'#10 +
    'float walkRecovery(float t,float takeoff,float landing,float kick,float touch,float stride){'#10 +
    ' float lift=(7.+38.2*stride)*amount,level=(1.+2.*stride)*amount,heelUp=landing*1.50;'#10 +
    ' float around=gaitSlope((level-lift)/.257,(heelUp-level)/.331);'#10 +
    ' if(t<=.534)return gaitCurve(t/.534,.126/.534,.277/.534,vec4(takeoff,1.24*takeoff,lift,level),kick*.534,around*.534);'#10 +
    ' if(t<=.865)return hermite(level,heelUp,around*.331,0.,(t-.534)/.331);'#10 +
    ' return hermite(heelUp,landing,0.,touch*.135,(t-.865)/.135);'#10 +
    '}'#10 +
    'float runningPitch(float t){return gaitCurve(t,.18,.56,amount*vec4(-6.,0.,12.,blend(43.,53.,runPace)),0.,releaseSlope(true));}'#10 +
    'vec4 bodyRotation(float yaw,float tilt,float lean){return qmul(qaxis(vec3(0,1,0),radians(yaw)),qmul(qaxis(fwd,radians(tilt)),qaxis(lat,radians(lean))));}'#10 +
    'void orientBody(int id,float yaw,float tilt,float lean){int j=gi(id);if(validJoint(j))setWorld(j,qmul(bodyRotation(yaw,tilt,lean),matrixq(bindWorld(j))),false);' +
    '}'#10 +
    'void plant(int side,float along,float angle,float clearance,bool rollAnchor,out vec3 pos,out vec3 contact,out vec4 rotation){'#10 +
    ' vec4 rot=qaxis(lat,radians(angle)-atan(slope));vec3 h=qrot(rot,heel[side]),t=qrot(rot,toe[side]);'#10 +
    ' float hp=h.y-slope*dot(h,fwd),tp=t.y-slope*dot(t,fwd);'#10 +
    ' pos=center+(lat*((1-2*side)*halfWidth)+fwd*along);'#10 +
    ' vec3 correction=angle<0?heelGround[side]-h:toeGround[side]-t;'#10 +
    ' if(rollAnchor)pos+=fwd*dot(correction,fwd);'#10 +
    ' pos.y=slope*dot(pos,fwd)-min(hp,tp)+clearance;contact=angle<0?pos+h:pos+t;'#10 +
    ' rotation=qmul(rot,matrixq(bindWorld(leg(side,2))));'#10 +
    '}'#10 +
    'vec3 pelvisAngles(float c){'#10 +
    ' float yaw=-blend(blend(3.3,5.2,pace),blend(4,7,runPace),run)*amount*cos(c-.19*(1.-run));'#10 +
    ' float roll=blend(2.8,blend(2.5,3.2,runPace),run)*amount*sin(c-.21*(1.-run));'#10 +
    ' return vec3(yaw,roll,blend(3.5*amount,blend(2.,4.,runPace),run));'#10 +
    '}'#10 +
    'float lateralShift(float c){return blend(.023,.012,run)*scale*amount*sin(c-.18*(1.-run));}'#10 +
    'vec3 hipAtPhase(int side,float p){'#10 +
    ' int id=gi(0);vec3 origin=validJoint(id)?bindPos(id):(bindPos(leg(0,0))+bindPos(leg(1,0)))*.5;'#10 +
    ' float c=2*PI*p;vec3 angles=pelvisAngles(c);'#10 +
    ' vec4 rot=bodyRotation(angles.x,angles.y,angles.z);'#10 +
    ' vec3 result=origin+qrot(rot,bindPos(leg(side,0))-origin);result+=lat*lateralShift(c);'#10 +
    ' float h,v,a;bodyMotion(p,h,v,a);result.y+=supportBase+h;return result;'#10 +
    '}'#10 +
    'void footPath(int side,float p,bool running,out vec3 pos,out vec3 contact,out vec4 rotation,out float angle){'#10 +
    ' if(amount<.001){angle=0;plant(side,0,0,0,true,pos,contact,rotation);return;}'#10 +
    ' float along=running?runStart:startZ;'#10 +
    ' if(p<duty){angle=running?runningPitch(p/duty):walkPitch(p/duty);plant(side,along-travel*p/duty,angle,0,true,pos,contact,rotation);return;}'#10 +
    ' float takeoff=running?runningPitch(1):walkPitch(1),landing=running?runningPitch(0):walkPitch(0);'#10 +
    ' float t=(p-duty)/(1-duty),knots[5]=float[5](0,.305,.56,.82,1);'#10 +
    ' float stride=ease((rigRows[gaitBase].x/scale-.15)/1.53);'#10 +
    ' if(!running){knots[1]=.268;knots[2]=.475;knots[3]=.744;}'#10 +
    ' vec3 points[5],tangents[5],unused;vec4 unusedRot;'#10 +
    ' plant(side,along-travel,takeoff,0,true,points[0],unused,unusedRot);plant(side,along,landing,0,true,points[4],unused,unusedRot);'#10 +
    ' float upperLength=length(bindPos(leg(side,0))-bindPos(leg(side,1))),lowerLength=length(bindPos(leg(side,1))-bindPos(leg(side,2)));'#10 +
    ' for(int n=1;n<=3;n++){'#10 +
    '  float theta,knee;'#10 +
    '  if(running){if(n==1){theta=blend(-10,-3,runPace);knee=blend(103,132,runPace);}else if(n==2){theta=blend(29,47,runPace);' +
    'knee=blend(88,108,runPace);}else{theta=blend(30,45,runPace);knee=blend(38,56,runPace);}}'#10 +
    '  else{'#10 +
    '   if(n==1){theta=blend(6,7.8,stride)*amount;knee=blend(37,63.6,stride)*amount;}'#10 +
    '   else if(n==2){theta=blend(13,24,stride)*amount;knee=blend(29,56.8,stride)*amount;}'#10 +
    '   else{theta=blend(15,30,stride)*amount;knee=blend(4,23,stride)*amount;}'#10 +
    '  }'#10 +
    '  float atPhase=fract(duty+knots[n]*(1-duty)-side*.5+1);vec3 hip=hipAtPhase(side,atPhase);'#10 +
    '  if(amount<1)hip+=fwd*((1-amount)*dot(center-hip,fwd));'#10 +
    '  vec3 rel=fwd*(upperLength*sin(radians(theta))+lowerLength*sin(radians(theta-knee)));rel.y=-upperLength*cos(radians(theta))-lowerLength*cos(radians(theta-knee));'#10 +
    '  points[n]=hip+rel;points[n].y+=slope*dot(points[n],fwd);points[n]+=lat*(dot(center,lat)+(1-2*side)*halfWidth-dot(points[n],lat));'#10 +
    ' }'#10 +
    ' tangents[0]=fwd*(-travel*(1-duty)/duty);tangents[0].y=slope*dot(tangents[0],fwd);tangents[4]=tangents[0];'#10 +
    ' float kick=releaseSlope(running)*(1.-duty)/duty;'#10 +
    ' vec3 tip=qrot(qaxis(lat,radians(takeoff)-atan(slope)),toe[side]);'#10 +
    ' tangents[0]-=cross(lat,tip)*radians(kick);'#10 +
    ' float touch=-landing*13.*(1.-duty)/duty;'#10 +
    ' if(!running){'#10 +
    '  vec3 rear=qrot(qaxis(lat,radians(landing)-atan(slope)),heel[side]);'#10 +
    '  tangents[4]-=cross(lat,rear)*radians(touch);'#10 +
    ' }'#10 +
    ' for(int n=1;n<=3;n++)tangents[n]=(points[n+1]-points[n-1])*((running?.70:1.145)/(knots[n+1]-knots[n-1]));'#10 +
    ' int segment=0;while(segment<3&&t>knots[segment+1])segment++;float span=knots[segment+1]-knots[segment];t=(t-knots[segment])/span;'#10 +
    ' for(int axis=0;axis<3;axis++)pos[axis]=hermite(points[segment][axis],points[segment+1][axis],tangents[segment][axis]*span,tangents[segment+1][axis]*span,t);'#10 +
    ' float swing=(p-duty)/(1.-duty);'#10 +
    ' if(running)angle=gaitCurve(swing,.316,.70,vec4(takeoff,blend(99.,119.,runPace)*amount,26.*amount,landing),kick,0.);'#10 +
    ' else angle=walkRecovery(swing,takeoff,landing,kick,touch,stride);'#10 +
    ' plant(side,dot(pos-center,fwd),angle,0,false,unused,contact,rotation);pos.y=max(pos.y,unused.y);contact+=pos-unused;'#10 +
    '}'#10 +
    'void constrainSwing(int side){'#10 +
    ' if(feet[side].stance)return;vec3 hip=world[leg(side,0)][3].xyz+offset,before=feet[side].ankle,d=before-hip;'#10 +
    ' float la=length(bindPos(leg(side,1))-bindPos(leg(side,0))),lb=length(bindPos(leg(side,2))-bindPos(leg(side,1)));'#10 +
    ' float swing=clamp((feet[side].phase-duty)/(1.-duty),0.,1.),arch=4.*swing*(1.-swing);'#10 +
    ' float recovery=ease(swing/.30)*(1.-ease((swing-.30)/.67));'#10 +
    ' float guard=blend(2.+amount*(4.+4.*arch+blend(12.,34.,pace)*recovery),10.+9.*arch+68.*recovery,run);'#10 +
    ' float farReach=sqrt(la*la+lb*lb+2.*la*lb*cos(radians(guard))),nearReach=sqrt(la*la+lb*lb+2.*la*lb*cos(radians(142.))),distance=length(d);'#10 +
    ' float width=scale*(blend(.0073,.032,run)*arch+blend(.0005*amount,.014,run)),gap=max(0.,width-abs(distance-farReach));'#10 +
    ' float reach=min(distance,farReach)-.25*gap*gap/max(width,1e-6);'#10 +
    ' if(distance>.00001)d*=max(nearReach,reach)/distance;'#10 +
    ' vec4 rot=qmul(footOrient[side],qconj(matrixq(bindWorld(leg(side,2)))));vec3 h=qrot(rot,heel[side]),tip=qrot(rot,toe[side]);'#10 +
    ' float heightLimit=-min(h.y-slope*dot(h,fwd),tip.y-slope*dot(tip,fwd));vec3 n=fwd*(-slope)+up;float normalLength=length(n);n*=1.0/normalLength;'#10 +
    ' float plane=(heightLimit-hip.y+slope*dot(hip,fwd))/normalLength+scale*amount*blend(.0045+.0076*pace,.021,run)*arch*arch,along=dot(d,n);'#10 +
    ' width=.015*scale*arch;gap=max(0.,width-abs(along-plane));'#10 +
    ' if(along<plane||gap>0.){'#10 +
    '  plane=max(along,plane)+.25*gap*gap/max(width,1e-6);'#10 +
    '  vec3 t=d-n*along;distance=length(t);'#10 +
    '  if(distance>.00001)t*=min(1.,sqrt(max(0.,farReach*farReach-plane*plane))/distance);d=t+n*plane;}'#10 +
    ' feet[side].ankle=hip+d;feet[side].correction=length(feet[side].ankle-before);'#10 +
    ' feet[side].soleY=max(0,feet[side].ankle.y-slope*dot(feet[side].ankle,fwd)-heightLimit);feet[side].contact+=feet[side].ankle-before;'#10 +
    '}'#10 +
    'void clearGarment(inout vec3 point,float limbRadius,float side,vec3 armFwd,vec3 armLat){'#10 +
    ' vec4 supportData=rigRows[gaitBase+4u];if(supportData.y<=0)return;'#10 +
    ' vec3 origin=validJoint(gi(2))?world[gi(2)][3].xyz:vec3(0),local=point-origin;float z=dot(local,armFwd)-.025*scale,rz=(supportData.z+limbRadius)*scale;'#10 +
    ' float need=(supportData.y+limbRadius)*scale*(1.-.5*(z/rz)*(z/rz)),x=dot(local,armLat)*side;'#10 +
    ' float feather=.061*scale,soft=max(0.,feather-abs(need-x));point+=armLat*(side*(max(0.,need-x)+soft*soft/(4.*feather)));'#10 +
    '}'#10 +
    'void clearHangingHand(inout vec3 e,inout vec3 h,float side,float clearance){'#10 +
    ' float radius=rigRows[gaitBase+4u].y;if(radius<=0.||!validJoint(gi(0)))return;'#10 +
    ' vec3 local=h-world[gi(0)][3].xyz;float z=abs(dot(local,fwd)/scale-.017);'#10 +
    ' float fade=(1.-smoothstep(.040,.308,z))*(1.-smoothstep(.14,.36,local.y/scale));'#10 +
    ' float gap=radius+scale*(.038+.006*smoothstep(.203,.222,radius)+clearance)-side*dot(local,lat),soft=max(0.,.026*scale-abs(gap));'#10 +
    ' vec3 shift=lat*(side*fade*(max(0.,gap)+soft*soft/(.104*scale)));h+=shift;e+=.43*shift;'#10 +
    '}'#10 +
    'void gaitArm(int side,float chestLean){'#10 +
    ' int shoulder=armId(side,1),elbow=armId(side,2),hand=armId(side,3);if(!validJoint(shoulder)||!validJoint(elbow)||!validJoint(hand))return;'#10 +
    ' float armSide=1-2*side,p=fract(phase+side*.5),angleP=2*PI*p;'#10 +
    ' float la=length(bindPos(elbow)-bindPos(shoulder)),lb=length(bindPos(hand)-bindPos(elbow));'#10 +
    ' float reachBias=clamp(((la+lb)/max(.1,scale)-.586)*28.,-1.,1.);'#10 +
    ' float carry=19.2+armSide*.92+1.85*reachBias+amount*(2.6+1.25*pace-(4.9+3.6*pace)*cos(angleP-.54)+(1.17+1.3*pace)*cos(2*angleP-.82));'#10 +
    ' float swing=blend(chestLean-5.8-.71*reachBias+amount*(-.37-cos(angleP-.14-.10*cos(angleP))*blend(6.6,14.4,pace)*(1.-.054*reachBias)),-cos(angleP)*blend(25,39,runPace)*amount,run);'#10 +
    ' float flex=blend(carry,blend(78,88,runPace)+blend(9,15,runPace)*sin(angleP-.2),run);'#10 +
    ' float outward=.148+amount*(.022*sin(angleP-.67)+.01*cos(2*angleP-.5));'#10 +
    ' protraction[side]=(1.-run)*1.25-blend(3.45,blend(6,10,runPace),run)*amount*cos(2*PI*p-.12*run);float elevation=blend(-4.4+1.9*amount,.6,run)+amount*blend(.97,1.7,run)*sin(2*PI*p-.3);'#10 +
    ' int clavicle=armId(side,0);if(validJoint(clavicle)){vec4 cq=qmul(qaxis(up,radians(-armSide*protraction[side])),qaxis(fwd' +
    ',radians(armSide*elevation)));setWorld(clavicle,qmul(chestQ,qmul(cq,matrixq(bindWorld(clavicle)))),false);}'#10 +
    ' vec3 af=qrot(chestQ,fwd),al=qrot(chestQ,lat),au=qrot(chestQ,up);'#10 +
    ' vec3 d1=norm3((af*sin(radians(swing))+au*(-cos(radians(swing))))+al*(armSide*blend(outward,.17,run)));'#10 +
    ' vec3 d2=norm3((af*sin(radians(swing+flex))+au*(-cos(radians(swing+flex))))+al*(armSide*blend(-.027,-.18*max(0,sin(radians(swing+flex))),run)));'#10 +
    ' vec3 s=world[shoulder][3].xyz,e=s+d1*la,h=e+d2*lb;'#10 +
    ' float radius=rigRows[gaitBase+4u].y;'#10 +
    ' if(radius>0.){'#10 +
    '  float walk=1.-run,clearance=4.*run*walk*(.012+.017*smoothstep(.203,.222,radius));vec3 we=e,wh=h;'#10 +
    '  if(walk<1.){clearGarment(e,.052,armSide,af,al);clearGarment(h,blend(.055,.070,run),armSide,af,al);clearHangingHand(e,h,armSide,clearance);}'#10 +
    '  if(walk>0.&&validJoint(gi(0))){'#10 +
    '   vec3 local=wh-world[gi(0)][3].xyz;'#10 +
    '   float reach=abs(dot(local,fwd)/scale-.017),fade=1.-.34*smoothstep(0.,.29,reach);'#10 +
    '   float gap=radius+scale*(.043+clearance+(.010+.010*pace*pace)*smoothstep(.203,.222,radius))-armSide*dot(local,lat);'#10 +
    '   float soft=max(0.,.026*scale-abs(gap));'#10 +
    '   vec3 shift=lat*(armSide*fade*(max(0.,gap)+soft*soft/(.104*scale)));'#10 +
    '   we+=shift*.49;wh+=shift;'#10 +
    '   vec2 xz=we.xz-s.xz;we.y=s.y-sqrt(max(0.,la*la-xz.x*xz.x-xz.y*xz.y));'#10 +
    '   xz=wh.xz-we.xz;wh.y=we.y-sqrt(max(0.,lb*lb-xz.x*xz.x-xz.y*xz.y));'#10 +
    '   e+=(we-e)*walk;h+=(wh-h)*walk;'#10 +
    '  }'#10 +
    ' }'#10 +
    ' twoBone(shoulder,elbow,hand,h,e-s);vec3 axis=norm3(world[hand][3].xyz-world[elbow][3].xyz),bindAxis=norm3(bindPos(hand)-bindPos(elbow));'#10 +
    ' vec4 hq=qmul(qfromto(bindAxis,axis),matrixq(bindWorld(hand)));int index=armId(side,4),little=armId(side,5),middle=armId(side,6);'#10 +
    ' if(validJoint(index)&&validJoint(little)&&validJoint(middle)){'#10 +
    '  vec3 palm=norm3(cross(bindPos(index)-bindPos(little),bindPos(middle)-bindPos(hand)));palm*=armSide;'#10 +
    '  palm=qrot(qmul(hq,qconj(matrixq(bindWorld(hand)))),palm);palm=norm3(palm-axis*dot(palm,axis));'#10 +
    '  vec3 want=al*armSide+af*((1.-run)*(.37+amount*.201*cos(angleP-.98)));want=norm3(want-axis*dot(want,axis));float angle=a' +
    'tan(dot(axis,cross(palm,want)),dot(palm,want));hq=qmul(qaxis(axis,angle),hq);'#10 +
    ' }'#10 +
    ' if(run<1.){'#10 +
    '  hq=qmul(qaxis(lat,radians((1.-run)*(12.+amount*(6.7*sin(angleP-.58)-2.65)))),hq);'#10 +
    '  hq=qmul(qaxis(fwd,radians(armSide*(1.-run)*(2.6+amount*1.68*sin(angleP-.77)))),hq);'#10 +
    ' }'#10 +
    ' setWorld(hand,hq,false);forearmTwist(elbow,hand,armId(side,7),armId(side,8));'#10 +
    '}'#10 +
    'void gaitDigits(int side,float drift){'#10 +
    ' int hand=armId(side,3);if(!validJoint(hand))return;'#10 +
    ' ivec2 span=ivec2(rigRows[jointBase(hand)].yz);'#10 +
    ' float grip=.25+run*.39,curl=.94+(1-2*side)*drift;'#10 +
    ' // Propagate the final finger pose in parent order, including metacarpals.'#10 +
    ' for(int i=span.x+1;i<span.y;i++){'#10 +
    '  ivec2 edge=ivec2(rigRows[actor.rig.z+uint(i)].xy);int j=edge.x;'#10 +
    '  vec4 finger=rigRows[gaitBase+32u+uint(j)];'#10 +
    '  if(finger.x>=.5){'#10 +
    '   vec2 handAngles=radians(mix(finger.xy*grip,finger.zw*curl,1.-run));'#10 +
    '   delta[j]=qmatrix(qmul(qaxis(vec3(0,0,1),handAngles.y),qaxis(vec3(1,0,0),handAngles.x)));'#10 +
    '  }'#10 +
    '  world[j]=(world[edge.y]*bindLocal(j))*delta[j];'#10 +
    ' }'#10 +
    '}'#10 +
    'void gaitPhase(uint base,float inputPhase){'#10 +
    ' gaitBase=base;gaitHands=ivec2(armId(0,3),armId(1,3));phase=fract(inputPhase);vec4 r=rigRows[base+1u];scale=r.x;rate=r.y;amount=r.z;run=r.w;'#10 +
    ' r=rigRows[base+2u];pace=r.x;runPace=r.y;duty=r.w;r=rigRows[base+3u];travel=r.x;startZ=r.y;runStart=r.z;halfWidth=r.w;'#10 +
    ' supportBase=rigRows[base+4u].x;slope=rigRows[base].z;lat=rigRows[base+5u].xyz;fwd=rigRows[base+6u].xyz;up=vec3(0,1,0);center=rigRows[base+7u].xyz;'#10 +
    ' for(int i=0;i<2;i++){heel[i]=rigRows[base+8u+uint(i)].xyz;toe[i]=rigRows[base+10u+uint(i)].xyz;heelGround[i]=rigRows[base+12u+uint(i)].xyz;toeGround[i]=rigRows' +
    '[base+14u+uint(i)].xyz;protraction[i]=0;}'#10 +
    ' for(int i=0;i<32;i++)heights[i]=rigRows[base+16u+uint(i/4)][i%4];'#10 +
    ' float bob;bodyMotion(phase,bob,velocity,acceleration);offset=lat*lateralShift(2*PI*phase);offset.y=supportBase+bob;'#10 +
    ' for(int i=0;i<2;i++){'#10 +
    '  float p=fract(phase+.5*i),pitch;feet[i].phase=p;feet[i].stance=p<duty||amount<.001;feet[i].correction=0;'#10 +
    '  vec3 target,contact;vec4 orientation;footPath(i,p,run>=1,target,contact,orientation,pitch);'#10 +
    '  if(run>0&&run<1){vec3 rt,rc;vec4 rq;float rp;footPath(i,p,true,rt,rc,rq,rp);target=target*(1-run)+rt*run;pitch=blend(pitch,rp,run);}'#10 +
    '  vec4 q=qaxis(lat,radians(pitch)-atan(slope));vec3 a=qrot(q,heel[i]),b=qrot(q,toe[i]);float minY=min(a.y-slope*dot(a,fwd),b.y-slope*dot(b,fwd)),limitY=slope*do' +
    't(target,fwd)-minY;'#10 +
    '  target.y=feet[i].stance?limitY:max(target.y,limitY);feet[i].ankle=target;feet[i].contact=pitch<0?target+a:target+b;feet[i].pitch=pitch;feet[i].soleY=target.y-' +
    'limitY;footOrient[i]=qmul(q,matrixq(bindWorld(leg(i,2))));'#10 +
    ' }'#10 +
    ' float cycle=2*PI*phase;vec3 pelvis=pelvisAngles(cycle);pelvisYaw=pelvis.x;'#10 +
    ' float lag=radians(blend(blend(110.,206.,pace),blend(65.,165.,max(pace,run)),run));'#10 +
    ' shoulderYaw=-blend(blend(2.4,5.65,pace),blend(4.5,8,runPace),run)*amount*cos(cycle-lag);'#10 +
    ' float roll=pelvis.y,chestRoll=-roll*blend(.73,.45,run);'#10 +
    ' float chestLean=(1.-amount)*(1.-run)*7.4+amount*blend(11.15+pace*4.25,blend(3.5,7,runPace),run)+amount*blend(1.16,.7,run)*sin(2*cycle-.4);'#10 +
    ' orientBody(0,pelvisYaw,roll,pelvis.z);'#10 +
    ' orientBody(1,blend(pelvisYaw,shoulderYaw,.35),roll*.35,chestLean*.45);'#10 +
    ' orientBody(2,blend(pelvisYaw,shoulderYaw,.72),chestRoll*.5,chestLean*.78);'#10 +
    ' orientBody(3,shoulderYaw,chestRoll,chestLean);'#10 +
    ' chestQ=bodyRotation(shoulderYaw,chestRoll,chestLean);'#10 +
    ' orientBody(4,shoulderYaw*.28,chestRoll*.25,chestLean*blend(.58,.35,run));'#10 +
    ' orientBody(5,shoulderYaw*.08,chestRoll*(.05+.12*(1.-run)),amount*(.6+(1.-run)*(1.21+.73*sin(2*cycle-1.11)+.16*sin(cycle+.73))));'#10 +
    ' for(int i=0;i<2;i++){'#10 +
    '  constrainSwing(i);vec3 target=feet[i].ankle-offset,pole=fwd+lat*((1-2*i)*.025);twoBone(leg(i,0),leg(i,1),leg(i,2),target,pole);setWorld(leg(i,2),footOrient[i]' +
    ',false);'#10 +
    '  int tj=leg(i,3);if(validJoint(tj)){float pitch=-max(0,feet[i].pitch)*.72;if(!feet[i].stance)pitch*=1-ease((feet[i].phase-duty)/max(.001,(1-duty)*.16));'#10 +
    '   int p=parent(tj);vec4 pre=matrixq(bindLocal(tj));if(p>=0)pre=qmul(matrixq(world[p]),pre);delta[tj]=qmatrix(qmul(qmul(qconj(pre),qaxis(lat,radians(pitch))),pr' +
    'e));fk(tj);}'#10 +
    '  vec3 a=norm3(world[leg(i,0)][3].xyz-world[leg(i,1)][3].xyz),b=norm3(world[leg(i,2)][3].xyz-world[leg(i,1)][3].xyz);'#10 +
    '  feet[i].knee=180-degrees(acos(clamp(dot(a,b),-1,1)));feet[i].error=length(world[leg(i,2)][3].xyz-target);'#10 +
    ' }'#10 +
    ' gaitArm(0,chestLean);gaitArm(1,chestLean);'#10 +
    ' float drift=amount*.113*sin(2*PI*phase-.65);'#10 +
    ' gaitDigits(0,drift);gaitDigits(1,drift);'#10 +
    '}'#10 +
    'void writeGaitFrame(uint dest){'#10 +
    ' results[dest]=vec4(offset,phase);results[dest+1u]=vec4(fwd,amount);results[dest+2u]=vec4(lat,run);'#10 +
    ' results[dest+3u]=vec4(rigRows[gaitBase].x>0?120*rate:0,duty,rigRows[gaitBase].x/(2*rate),scale);'#10 +
    ' results[dest+4u]=vec4(pelvisYaw,shoulderYaw,velocity,acceleration);results[dest+5u]=vec4(protraction[0],protraction[1],0,0);'#10 +
    ' for(int i=0;i<2;i++){uint at=dest+6u+uint(i)*4u;results[at]=vec4(feet[i].stance?1:0,feet[i].phase,feet[i].pitch,feet[i].knee);results[at+1u]=vec4(feet[i].error' +
    ',feet[i].soleY,feet[i].correction,0);results[at+2u]=vec4(feet[i].ankle,0);results[at+3u]=vec4(feet[i].contact,0);}'#10 +
    '}'#10 +
    ''#10 +
    'void main(){'#10 +
    ' uint index=gl_GlobalInvocationID.x;if(index>=actorCount)return;actor=actors[index];jointCount=int(actor.rig.y);'#10 +
    ' // Invalid ABI must not scribble output; dispatch owner validates and reports it.'#10 +
    ' if(jointCount<=0||jointCount>MAX_JOINTS)return;'#10 +
    ' gaitHands=ivec2(-1);for(int j=0;j<jointCount;j++)delta[j]=mat4(1);fk(-1);'#10 +
    ' bool gaitMode=actor.ops.y==0xffffffffu;'#10 +
    ' if(gaitMode)gaitPhase(actor.ops.x,actor.modelOffset.w);'#10 +
    ' else for(uint i=0;i<actor.ops.y;i++){'#10 +
    '  Operation op=operations[actor.ops.x+i];int j=int(op.code.y);'#10 +
    '  if(op.code.x==1u&&validJoint(j)){delta[j]=qmatrix(op.a);fk(j);}'#10 +
    '  else if(op.code.x==2u)setWorld(j,op.a,false);'#10 +
    '  else if(op.code.x==3u&&validJoint(j)){'#10 +
    '   int p=parent(j);vec4 pr=p<0?QI:matrixq(world[p]);vec4 pre=qmul(pr,matrixq(bindLocal(j)));'#10 +
    '   vec4 local=qmul(qmul(qconj(pre),op.a),pre);delta[j]=qmatrix(local);fk(j);'#10 +
    '  }'#10 +
    '  else if(op.code.x==4u)twoBone(j,int(op.code.z),int(op.code.w),op.a.xyz,op.b.xyz);'#10 +
    '  else if(op.code.x==5u)forearmTwist(j,int(op.code.z),int(op.code.w),int(op.a.x));'#10 +
    '  else if(op.code.x==6u&&validJoint(j)){'#10 +
    '   float grip=clamp(op.a.z,0,1)*3.14159265358979323846/180;'#10 +
    '   delta[j]=qmatrix(qmul(qaxis(vec3(0,0,1),op.a.y*grip),qaxis(vec3(1,0,0),op.a.x*grip)));fk(j);'#10 +
    '  }'#10 +
    ' }'#10 +
    ' uint outBase=actor.ops.z;results[outBase]=gaitMode?vec4(offset,0):actor.modelOffset;'#10 +
    ' for(uint i=0;i<actor.ops.w;i++){'#10 +
    '  uint at=actor.rig.w+i*5u;int j=int(rigRows[at].x);if(!validJoint(j))continue;'#10 +
    '  mat4 skin=(actor.paletteLeft*actor.jointSceneBasis)*world[j]*readMatrix(at+1u);'#10 +
    '  uint dest=outBase+1u+i*6u;for(uint c=0;c<4u;c++)results[dest+c]=skin[c];'#10 +
    '  results[dest+4u]=paletteq(skin);mat4 d=delta[j];'#10 +
    '  results[dest+5u]=vec4(atan(d[1].z,d[2].z),atan(-d[0].z,sqrt(d[0].x*d[0].x+d[0].y*d[0].y)),atan(d[0].y,d[0].x),0);'#10 +
    ' }'#10 +
    ' if(gaitMode)writeGaitFrame(outBase+1u+actor.ops.w*6u);'#10 +
    '}'#10;
end;

procedure AppendMatrix(const M:TTripoMat4;var Rows:TAvatarComputeRows);
var N,C,K:Integer;
begin
  N:=Length(Rows);SetLength(Rows,N+4);
  for C:=0 to 3 do for K:=0 to 3 do Rows[N+C][K]:=M[C*4+K];
end;
procedure PackAvatarComputeRig(R:TTripoRig;var Rows:TAvatarComputeRows;
  out JointBase,OrderBase:LongWord);
var J,N,P,Count:Integer;
  FirstChild,NextSibling:array[0..AvatarPoseComputeMaxJoints-1]of Integer;
  procedure Visit(Index:Integer);
  var Child,Header:Integer;
  begin
    Header:=JointBase+Index*AvatarPoseRigJointRows;
    Rows[Header][1]:=Count;
    Rows[OrderBase+Count][0]:=Index;
    Rows[OrderBase+Count][1]:=R.JointParent[Index];
    Inc(Count);
    Child:=FirstChild[Index];
    while Child>=0 do begin
      Visit(Child);
      Child:=NextSibling[Child];
    end;
    Rows[Header][2]:=Count;
  end;
begin
  if(R=nil)or(R.JointCount<=0)or(R.JointCount>AvatarPoseComputeMaxJoints)then
    raise EArgumentException.Create('Compute rig joint count unsupported');
  { A preorder traversal puts each subtree in one contiguous interval.
    Store its half-open range in spare components of the joint header.
    No extra rows or per-frame CPU hierarchy traversal are required. }
  FillChar(FirstChild,SizeOf(FirstChild),$FF);
  for J:=R.JointCount-1 downto 0 do begin
    P:=R.JointParent[J];
    if P>=R.JointCount then
      raise EArgumentException.Create('Compute rig hierarchy invalid');
    if P>=0 then begin
      NextSibling[J]:=FirstChild[P];
      FirstChild[P]:=J;
    end;
  end;
  JointBase:=Length(Rows);
  for J:=0 to R.JointCount-1 do begin
    N:=Length(Rows);SetLength(Rows,N+1);Rows[N]:=Default(TAvatarComputeVec4);
    Rows[N][0]:=R.JointParent[J];
    AppendMatrix(R.BindLocal[J],Rows);AppendMatrix(R.BindWorld[J],Rows);
    AppendMatrix(R.NativeInvBind[J],Rows);
  end;
  OrderBase:=Length(Rows);SetLength(Rows,Length(Rows)+R.JointCount);
  Count:=0;
  for J:=0 to R.JointCount-1 do
    if R.JointParent[J]<0 then Visit(J);
  { A joint has a single parent. A cycle cannot be reached from a root. }
  if Count<>R.JointCount then begin
    SetLength(Rows,JointBase);
    raise EArgumentException.Create('Compute rig hierarchy invalid');
  end;
end;
procedure PackAvatarComputePalette(const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;RigJointCount:Integer;
  var Rows:TAvatarComputeRows;out PaletteBase:LongWord);
var J,N:Integer;
begin
  if Length(Mapping)<>Length(ImportedInverseBind)then
    raise EArgumentException.Create('Compute palette IBM count mismatch');
  for J:=0 to High(Mapping)do
    if(Mapping[J]<0)or(Mapping[J]>=RigJointCount)then
      raise EArgumentException.Create('Compute palette mapping invalid');
  PaletteBase:=Length(Rows);
  for J:=0 to High(Mapping)do begin
    N:=Length(Rows);SetLength(Rows,N+1);Rows[N]:=Default(TAvatarComputeVec4);
    Rows[N][0]:=Mapping[J];AppendMatrix(ImportedInverseBind[J],Rows);
  end;
end;
function AvatarComputeIdentityActor:TAvatarComputeActor;
begin
  Result:=Default(TAvatarComputeActor);
  Result.PaletteLeft:=Mat4Identity;Result.JointSceneBasis:=Mat4Identity;
end;

procedure CaptureAvatarComputeOutput(R:TTripoRig;const Actor:TAvatarComputeActor;
  const Mapping:array of Integer;const ImportedInverseBind:array of TTripoMat4;
  out Output:TAvatarComputeRows);
var I,J,N:Integer;M,D:TTripoMat4;Q:TTripoVec4;T,S:Single;
begin
  SetLength(Output,1);Output[0]:=Actor.ModelOffset;
  for I:=0 to High(Mapping)do begin
    J:=Mapping[I];if(J<0)or(J>=R.JointCount)then
      raise EArgumentException.Create('Compute CPU palette joint invalid');
    M:=Mat4Mul(Mat4Mul(Mat4Mul(Actor.PaletteLeft,Actor.JointSceneBasis),R.WorldPose[J]),ImportedInverseBind[I]);
    AppendMatrix(M,Output);
    { RiderPoseQuaternion contract: DO NOT normalize matrix basis columns. }
    T:=M[0]+M[5]+M[10];
    if T>0 then begin
      S:=Sqrt(T+1)*2;Q.X:=(M[6]-M[9])/S;Q.Y:=(M[8]-M[2])/S;
      Q.Z:=(M[1]-M[4])/S;Q.W:=S*0.25;
    end else if(M[0]>M[5])and(M[0]>M[10])then begin
      S:=Sqrt(Max(1e-8,1+M[0]-M[5]-M[10]))*2;
      Q.X:=S*0.25;Q.Y:=(M[4]+M[1])/S;Q.Z:=(M[8]+M[2])/S;Q.W:=(M[6]-M[9])/S;
    end else if M[5]>M[10]then begin
      S:=Sqrt(Max(1e-8,1+M[5]-M[0]-M[10]))*2;
      Q.X:=(M[4]+M[1])/S;Q.Y:=S*0.25;Q.Z:=(M[9]+M[6])/S;Q.W:=(M[8]-M[2])/S;
    end else begin
      S:=Sqrt(Max(1e-8,1+M[10]-M[0]-M[5]))*2;
      Q.X:=(M[8]+M[2])/S;Q.Y:=(M[9]+M[6])/S;Q.Z:=S*0.25;Q.W:=(M[1]-M[4])/S;
    end;
    Q:=QuatNormalize(Q);N:=Length(Output);SetLength(Output,N+2);
    Output[N][0]:=Q.X;Output[N][1]:=Q.Y;Output[N][2]:=Q.Z;Output[N][3]:=Q.W;
    D:=R.Delta[J];Output[N+1][0]:=ArcTan2(D[6],D[10]);
    Output[N+1][1]:=ArcTan2(-D[2],Sqrt(Sqr(D[0])+Sqr(D[1])));
    Output[N+1][2]:=ArcTan2(D[1],D[0]);Output[N+1][3]:=0;
  end;
end;
procedure EvaluateAvatarComputeOps(R:TTripoRig;const Ops:array of TAvatarComputeOperation;
  const Actor:TAvatarComputeActor;const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;out Output:TAvatarComputeRows);
var I,J,N,T1,T2:Integer;Op:TAvatarComputeOperation;Q,DQ:TTripoVec4;
  M,D:TTripoMat4;T,S:Single;
  function V(const A:TAvatarComputeVec4):TTripoVec3;
  begin Result:=V3(A[0],A[1],A[2]) end;
  function QV(const A:TAvatarComputeVec4):TTripoVec4;
  begin Result.X:=A[0];Result.Y:=A[1];Result.Z:=A[2];Result.W:=A[3] end;
  procedure SetWorld(Index:Integer;const Rotation:TTripoVec4);
  var Parent:Integer;Base:TTripoVec4;
  begin
    Parent:=R.JointParent[Index];Base:=Mat4ToQuat(R.BindLocal[Index]);
    if Parent>=0 then Base:=QuatMul(R.JointWorldRot(Parent),Base);
    R.SetJointDeltaQuat(Index,QuatMul(QuatConj(Base),Rotation));R.ComputePose;
  end;
begin
  if(R=nil)or(R.JointCount<=0)or(R.JointCount>AvatarPoseComputeMaxJoints)then
    raise EArgumentException.Create('Compute CPU rig count unsupported');
  if Length(Mapping)<>Length(ImportedInverseBind)then
    raise EArgumentException.Create('Compute CPU palette count mismatch');
  if(QWord(Actor.Ops[0])+Actor.Ops[1]>QWord(Length(Ops)))or
    (Actor.Ops[3]<>LongWord(Length(Mapping)))then
    raise EArgumentException.Create('Compute CPU actor range invalid');
  R.ResetPose;R.ComputePose;
  for I:=Integer(Actor.Ops[0])to Integer(QWord(Actor.Ops[0])+Actor.Ops[1])-1 do begin
    Op:=Ops[I];J:=Op.Code[1];
    if(J<0)or(J>=R.JointCount)then
      raise EArgumentException.Create('Compute CPU operation joint invalid');
    case Op.Code[0]of
      apSetLocalQuaternion:begin R.SetJointDeltaQuat(J,QV(Op.A));R.ComputePose end;
      apSetWorldQuaternion:SetWorld(J,QV(Op.A));
      apApplyWorldQuaternion:R.ApplyWorldRotationByIndex(J,QV(Op.A));
      apSolveTwoBone:R.SolveTwoBone(J,Op.Code[2],Op.Code[3],V(Op.A),V(Op.B),False);
      apForearmTwist:begin
        { Existing numeric solver validates actual chain by the rig's authored
          names; shader requires the packer to have validated the same chain. }
        if not R.ForearmTwistJoints(J,Op.Code[2],T1,T2)or
          (T1<>Integer(Op.Code[3]))or(T2<>Round(Op.A[0]))then
          raise EArgumentException.Create('Compute CPU twist chain invalid');
        R.DistributeForearmTwist(Copy(R.JointName[J],1,2));
      end;
      apFingerGrip:begin
        S:=EnsureRange(Op.A[2],0,1)*Pi/180;
        DQ:=QuatMul(QuatFromAxisAngle(0,0,1,Op.A[1]*S),
          QuatFromAxisAngle(1,0,0,Op.A[0]*S));
        R.SetJointDeltaQuat(J,DQ);R.ComputePose;
      end;
      else raise EArgumentException.Create('Compute CPU opcode unsupported');
    end;
  end;
  CaptureAvatarComputeOutput(R,Actor,Mapping,ImportedInverseBind,Output);
end;

{ Both the initial GPU template and its per-speed updates consume the
  same fitted stride as the CPU solver. The stance and step lengths
  are fitted together, including the ground slope. }
procedure SetPreparedMotion(var Rows:TAvatarComputeRows;Base:Integer;
  const P:TGaitPrepared;Running:Boolean);
  procedure Row(K:Integer;X,Y,Z,W:Single);
  begin
    Rows[Base+K][0]:=X;Rows[Base+K][1]:=Y;
    Rows[Base+K][2]:=Z;Rows[Base+K][3]:=W;
  end;
begin
  Row(0,P.Speed,P.RunBlend,P.GroundSlope,Ord(Running));
  Row(1,P.Scale,P.Rate,P.Amount,P.Run);
  Row(2,P.Pace,P.RunPace,P.RunDuty,P.Duty);
  Row(3,P.Travel,P.StartZ,P.RunStart,P.HalfWidth);
end;

procedure PackAvatarComputeGait(R:TTripoRig;const Prepared:TGaitPrepared;
  Speed:Single;Running:Boolean;RunBlend,GroundSlope:Single;
  var Rows:TAvatarComputeRows;out PreparedBase:LongWord);
const Names:array[0..31]of string=(
 'Pelvis','Waist','Spine01','Spine02','NeckTwist01','Head',
 'L_Thigh','L_Calf','L_Foot','L_ToeBase','R_Thigh','R_Calf','R_Foot','R_ToeBase',
 'L_Clavicle','L_Upperarm','L_Forearm','L_Hand','L_Index1','L_Little1','L_Middle1','L_ForearmTwist01','L_ForearmTwist02',
 'R_Clavicle','R_Upperarm','R_Forearm','R_Hand','R_Index1','R_Little1','R_Middle1','R_ForearmTwist01','R_ForearmTwist02');
var Id:array[0..31]of Integer;I,J,B,N,Segment,Digit,T1,T2:Integer;
  LegLength:Single;
  Lat,Fwd,Center,H,T:TTripoVec3;Q:TTripoVec4;S:string;
  function Pos(K:Integer):TTripoVec3;
  begin Result:=R.JointBindPos(Id[K]) end;
  procedure Row(K:Integer;X,Y,Z,W:Single);
  begin Rows[B+K][0]:=X;Rows[B+K][1]:=Y;Rows[B+K][2]:=Z;Rows[B+K][3]:=W end;
  procedure Vec(K:Integer;const V:TTripoVec3);
  begin Row(K,V.X,V.Y,V.Z,0) end;
begin
  if(R=nil)or(R.JointCount<=0)or(R.JointCount>AvatarPoseComputeMaxJoints)then
    raise EArgumentException.Create('Compute gait rig unsupported');
  for I:=0 to High(Id)do Id[I]:=R.JointIndexByName(Names[I]);
  for I:=0 to 1 do begin
    for J:=0 to 2 do if Id[6+I*4+J]<0 then
      raise EArgumentException.Create('Compute gait leg missing');
    if not R.ForearmTwistJoints(Id[16+I*9],Id[17+I*9],T1,T2)then begin
      Id[21+I*9]:=-1;Id[22+I*9]:=-1;
    end;
  end;
  GroundSlope:=EnsureRange(GroundSlope,-1,1);Speed:=Max(0,Speed);
  if RunBlend<0 then RunBlend:=Ord(Running);
  if(Speed<>Prepared.Speed)or(RunBlend<>Prepared.RunBlend)or(GroundSlope<>Prepared.GroundSlope)then
    raise EArgumentException.Create('Compute gait setup/input mismatch');
  Lat:=Prepared.Lateral;Fwd:=Prepared.Forward;
  LegLength:=V3Len(V3Sub(Pos(6),Pos(7)))+V3Len(V3Sub(Pos(7),Pos(8)));
  Center:=V3Scale(V3Add(Pos(8),Pos(12)),0.5);
  PreparedBase:=Length(Rows);B:=PreparedBase;N:=Length(Rows);SetLength(Rows,N+AvatarPoseGaitFixedRows+R.JointCount);
  for I:=B to High(Rows)do Rows[I]:=Default(TAvatarComputeVec4);
  SetPreparedMotion(Rows,B,Prepared,Running);
  Row(4,Prepared.SupportBase,R.ClothingRadiusX,R.ClothingRadiusZ,LegLength);
  Vec(5,Lat);Vec(6,Fwd);Vec(7,Center);
  for I:=0 to 1 do begin
    AvatarGaitSole(R,Id[8+I*4],Fwd,H,T);Vec(8+I,H);Vec(10+I,T);
    Q:=QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,-ArcTan(GroundSlope));Vec(12+I,QuatRotateV3(Q,H));Vec(14+I,QuatRotateV3(Q,T));
  end;
  for I:=0 to 31 do begin Rows[B+16+I div 4][I mod 4]:=Prepared.WalkHeight[I];Rows[B+24+I div 4][I mod 4]:=Id[I] end;
  { Two angle pairs per finger. The sign of the mirrored spread is baked once. }
  if R.JointIndexByName('L_IndexMetacarpal')>=0 then
    for J:=0 to R.JointCount-1 do begin
      S:=R.JointName[J];if(Length(S)<4)or not(S[Length(S)]in['1'..'3'])then Continue;
      Segment:=Ord(S[Length(S)])-Ord('1');
      if System.Pos('_Index',S)>0 then Digit:=0
      else if System.Pos('_Middle',S)>0 then Digit:=1
      else if System.Pos('_Ring',S)>0 then Digit:=2
      else if System.Pos('_Little',S)>0 then Digit:=3
      else if System.Pos('_Thumb',S)>0 then Digit:=4
      else Continue;
      H.Y:=0;H.Z:=0;
      if Segment=0 then begin
        H.Y:=GaitClosedHand[Digit,3];H.Z:=GaitLooseHand[Digit,3];
        if Copy(S,1,2)='L_'then begin H.Y:=-H.Y;H.Z:=-H.Z end;
      end;
      Row(32+J,GaitClosedHand[Digit,Segment],H.Y,GaitLooseHand[Digit,Segment],H.Z);
    end;
end;
procedure RepackAvatarComputeGait(const Template:TAvatarComputeRows;TemplateBase:Integer;
  const Prepared:TGaitPrepared;out Rows:TAvatarComputeRows;out PreparedBase:LongWord);
var I,J,N:Integer;Speed,RunBlend,GroundSlope:Single;
  Lat,H,T:TTripoVec3;Q:TTripoVec4;
  procedure Row(K:Integer;X,Y,Z,W:Single);
  begin Rows[K][0]:=X;Rows[K][1]:=Y;Rows[K][2]:=Z;Rows[K][3]:=W end;
  function Vec(K:Integer):TTripoVec3;
  begin Result:=V3(Rows[K][0],Rows[K][1],Rows[K][2]) end;
  procedure Put(K:Integer;const V:TTripoVec3);
  begin Row(K,V.X,V.Y,V.Z,0) end;
begin
  if(TemplateBase<0)or(Length(Template)-TemplateBase<AvatarPoseGaitFixedRows)then
    raise EArgumentException.Create('Incomplete immutable GPU gait template');
  N:=Length(Template)-TemplateBase;SetLength(Rows,N);
  for I:=0 to N-1 do Rows[I]:=Template[TemplateBase+I];PreparedBase:=0;
  Speed:=Prepared.Speed;RunBlend:=Prepared.RunBlend;GroundSlope:=Prepared.GroundSlope;
  if IsNan(Speed)or IsInfinite(Speed)or IsNan(RunBlend)or IsInfinite(RunBlend)or
    IsNan(GroundSlope)or IsInfinite(GroundSlope)then raise EArgumentException.Create('Non-finite GPU gait setup');
  SetPreparedMotion(Rows,0,Prepared,Speed>2.5);
  Rows[4][0]:=Prepared.SupportBase;Lat:=Vec(5);
  for I:=0 to 1 do begin
    H:=Vec(8+I);T:=Vec(10+I);
    Q:=QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,-ArcTan(GroundSlope));
    Put(12+I,QuatRotateV3(Q,H));Put(14+I,QuatRotateV3(Q,T));
  end;
  for I:=0 to 31 do begin J:=16+I div 4;Rows[J][I mod 4]:=Prepared.WalkHeight[I] end;
end;
procedure DecodeAvatarComputeGaitFrame(const Rows:TAvatarComputeRows;Base:Integer;
  const Prepared:TGaitPrepared;out Frame:TGaitFrame);
var I,N:Integer;
  function V(K:Integer):TTripoVec3;
  begin Result:=V3(Rows[Base+K][0],Rows[Base+K][1],Rows[Base+K][2]) end;
begin
  if(Base<0)or(Base+AvatarPoseGaitFrameRows>Length(Rows))then
    raise EArgumentException.Create('Compute gait frame range invalid');
  Frame:=Default(TGaitFrame);Frame.FootContactsValid:=True;Frame.WalkHeight:=Prepared.WalkHeight;
  Frame.Offset:=V(0);Frame.Phase:=Rows[Base][3];Frame.Forward:=V(1);Frame.Amount:=Rows[Base+1][3];
  Frame.Lateral:=V(2);Frame.Run:=Rows[Base+2][3];
  Frame.Cadence:=Rows[Base+3][0];Frame.Duty:=Rows[Base+3][1];Frame.StepLength:=Rows[Base+3][2];Frame.Scale:=Rows[Base+3][3];
  Frame.PelvisYaw:=Rows[Base+4][0];Frame.ShoulderYaw:=Rows[Base+4][1];Frame.VerticalVelocity:=Rows[Base+4][2];Frame.VerticalAcceleration:=Rows[Base+4][3];
  Frame.ShoulderProtraction[0]:=Rows[Base+5][0];Frame.ShoulderProtraction[1]:=Rows[Base+5][1];
  for I:=0 to 1 do begin
    N:=6+I*4;Frame.Feet[I].Stance:=Rows[Base+N][0]>0.5;Frame.Feet[I].Phase:=Rows[Base+N][1];
    Frame.Feet[I].Pitch:=Rows[Base+N][2];Frame.Feet[I].KneeFlexion:=Rows[Base+N][3];
    Frame.Feet[I].Error:=Rows[Base+N+1][0];Frame.Feet[I].SoleY:=Rows[Base+N+1][1];Frame.Feet[I].SwingCorrection:=Rows[Base+N+1][2];
    Frame.Feet[I].Ankle:=V(N+2);Frame.Feet[I].Contact:=V(N+3);
  end;
end;

procedure EvaluateAvatarComputeGaitReference(R:TTripoRig;
  Phase,Speed:Single;Running:Boolean;RunBlend,GroundSlope:Single;
  const Actor:TAvatarComputeActor;const Mapping:array of Integer;
  const ImportedInverseBind:array of TTripoMat4;out Frame:TGaitFrame;
  out Output:TAvatarComputeRows);
var A:TAvatarComputeActor;B,N,I:Integer;
  procedure Row(K:Integer;X,Y,Z,W:Single);
  begin Output[B+K][0]:=X;Output[B+K][1]:=Y;Output[B+K][2]:=Z;Output[B+K][3]:=W end;
  procedure Vec(K:Integer;const V:TTripoVec3;W:Single);
  begin Row(K,V.X,V.Y,V.Z,W) end;
begin
  if Length(Mapping)<>Length(ImportedInverseBind)then
    raise EArgumentException.Create('Compute reference palette count mismatch');
  PoseAvatarGait(R,Phase,Speed,Running,Frame,RunBlend,GroundSlope);
  A:=Actor;A.ModelOffset[0]:=Frame.Offset.X;A.ModelOffset[1]:=Frame.Offset.Y;
  A.ModelOffset[2]:=Frame.Offset.Z;A.ModelOffset[3]:=0;
  CaptureAvatarComputeOutput(R,A,Mapping,ImportedInverseBind,Output);
  B:=Length(Output);SetLength(Output,B+AvatarPoseGaitFrameRows);
  Vec(0,Frame.Offset,Frame.Phase);Vec(1,Frame.Forward,Frame.Amount);Vec(2,Frame.Lateral,Frame.Run);
  Row(3,Frame.Cadence,Frame.Duty,Frame.StepLength,Frame.Scale);
  Row(4,Frame.PelvisYaw,Frame.ShoulderYaw,Frame.VerticalVelocity,Frame.VerticalAcceleration);
  Row(5,Frame.ShoulderProtraction[0],Frame.ShoulderProtraction[1],0,0);
  for I:=0 to 1 do begin
    N:=6+I*4;Row(N,Ord(Frame.Feet[I].Stance),Frame.Feet[I].Phase,Frame.Feet[I].Pitch,Frame.Feet[I].KneeFlexion);
    Row(N+1,Frame.Feet[I].Error,Frame.Feet[I].SoleY,Frame.Feet[I].SwingCorrection,0);
    Vec(N+2,Frame.Feet[I].Ankle,0);Vec(N+3,Frame.Feet[I].Contact,0);
  end;
end;
end.
