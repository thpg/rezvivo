unit RiderSurfaceMotion;
{$mode objfpc}{$H+}
interface
uses X3DNodes,CastleVectors;
const
  RiderSurfaceMotionVS=
    '#define RIDER_SURFACE_MOTION'+#10+
    { Pack horizontal displacement and two normal slopes in ONE attribute.
      No extra attribute slot, texture fetch or CPU mesh walk per frame. }
    'attribute vec4 riderSurfaceDelta;uniform float riderSurfaceAmount;'+#10+
    '#ifndef GL_ES'+#10+'attribute vec3 castle_Normal;'+#10+'#endif'+#10+
    '#ifdef RIDER_SURFACE_NATIVE_SKIN'+#10+
    '' + #10 + '#ifndef GL_ES' + #10 + 'mat4 skinMatrix;' + #10 + '#endif' + #10 + ''+#10+
    '#endif'+#10+
    '#ifdef RIDER_GARMENT_SHAPE'+#10+'void riderGarmentDeform(inout vec3 p,inout vec3 n,mat3 frame);'+#10+'#endif'+#10+
    '#ifdef RIDER_PORTRAIT_LIDS'+#10+
    'void riderPortraitNormal(inout vec3 n,mat3 frame);'+#10+
    '#endif'+#10+
    'void riderSurfaceDeform(inout vec3 p,inout vec3 n,mat3 frame){'+#10+
    '#if defined(RIDER_PORTRAIT_LIDS) && (!defined(CASTLE_SHADOW_DEPTH) || defined(CASTLE_CACHE_DEFORMATION))'+#10+
    ' riderPortraitNormal(n,frame);'+#10+
    '#endif'+#10+
    '#ifdef RIDER_GARMENT_SHAPE'+#10+
    'riderGarmentDeform(p,n,frame);'+#10+'#endif'+#10+'}'+#10+
    '#ifdef RIDER_PORTRAIT_SHAPE'+#10+
    'uniform float rsAnimeFace;uniform vec4 raLook;'+#10+
    '#ifdef RIDER_PORTRAIT_LIDS'+#10+
    'uniform vec4 rsFace;'+#10+
    'attribute vec4 riderSkinRest;'+#10+
    'uniform vec3 rsMouth,rsEyeL;'+#10+
    '#endif'+#10+
    'vec3 riderSurfaceOffset(){vec3 v=riderSurfaceDelta.xyz;'+#10+
    '#ifdef RIDER_PORTRAIT_LIDS'+#10+
    ' bool lip=riderSkinRest.y<rsMouth.y+.022;'+#10+
    { Use the lip roll only as the mouth opens. A negative value
      carries relaxation and effort for the cyclist. }
    ' float roll=max(rsFace.z,0.);'+#10+
    ' vec3 rest=vec3(0.);'+#10+
    { Compress only the outer vermilion towards the mouth lining.
      The incisors and the inner seal remain at their authored depth. }
    ' if(rsFace.z<0. && lip){'+#10+
    '   vec3 q=riderSkinRest.xyz-rsMouth;'+#10+
    '   float w=(1.-smoothstep(.012,.029,abs(q.x)))*(1.-smoothstep(.008,.018,abs(q.y)));'+#10+
    '   rest.z=max(-1.,rsFace.z)*.62*w*max(q.z-.0004,0.);'+#10+
    { As the jaw drops during hard breathing, the lip corners draw
      inward and follow it partway. Keep the centre and nose in place. }
    '   if(rsFace.z< -1.){'+#10+
    '     float x=abs(q.x);'+#10+
    '     float breath=(-1.-rsFace.z)*smoothstep(.002,.026,x)*(1.-smoothstep(.026,.050,x));'+#10+
    '     breath*=(1.-smoothstep(.007,.022,abs(q.y)))*smoothstep(-.032,-.011,q.z);'+#10+
    '     rest.xy-=vec2(sign(q.x)*.00365,.00520)*breath;'+#10+
    '   }'+#10+
    ' }'+#10+
    ' if(rsAnimeFace<.5){'+#10+
    '   vec3 q=riderSkinRest.xyz-rsMouth;'+#10+
    '   if(!lip){'+#10+
    '     if(rsFace.x<=.08)return vec3(0.);'+#10+
    '     // Roll the upper rim over the lower lid. Relieve the pinch near'+#10+
    '     // the tear duct and follow the curve with the free lash tips.'+#10+
    '     float x=abs(q.x);'+#10+
    '     float nasal=1.-smoothstep(.00041,.0063,abs(x-.0217));'+#10+
    '     float lid=smoothstep(.060,.064,q.y)*(1.-smoothstep(.067,.075,q.y))*smoothstep(-.018,-.012,q.z);'+#10+
    '     float closing=smoothstep(.08,1.,rsFace.x);'+#10+
    '     float hairs=clamp((-riderSkinRest.w-2.12)/.88,0.,1.);'+#10+
    '     float tips=.00135*hairs*smoothstep(.060,.064,q.y);'+#10+
    '     float centre=1.-smoothstep(.004,.012,abs(x-.030));'+#10+
    '     return vec3(0.,.00174*nasal*lid+tips,(.0003*nasal+.00078*centre)*lid)*closing;'+#10+
    '   }'+#10+
    '   float x=abs(q.x);'+#10+
    '   float lift=smoothstep(.005,.023,x)*(1.-smoothstep(.028,.046,x));'+#10+
    '   lift*=smoothstep(-.015,-.004,q.z)*(1.-smoothstep(.003,.022,abs(q.y)));'+#10+
    '   rest+=vec3(.00067*sign(q.x),.00234,0.)*(rsFace.y*lift);'+#10+
    '   float rollField=riderSurfaceDelta.w;'+#10+
    '   float rim=max(rollField,0.)*.52-min(rollField,0.)*1.72;'+#10+
    '   return rest+vec3(0.,rim*roll,0.);'+#10+
    ' }'+#10+
    ' float weight=lip?roll:rsFace.x;'+#10+
    ' v.y-=(lip ? -abs(riderSurfaceDelta.w) : riderSurfaceDelta.w)*weight;'+#10+
    ' v+=rest;'+#10+
    '#elif defined(RIDER_PORTRAIT_ENAMEL)'+#10+
    ' if(rsAnimeFace<.5){'+#10+
    '   // The lateral incisors are shorter than the central pair. Ease the'+#10+
    '   // cutting edge towards each corner without moving the gum or tongue.'+#10+
    '   float x=abs(riderEnamel.y);'+#10+
    '   float side=smoothstep(.0042,.0101,x);'+#10+
    '   float roundEdge=smoothstep(.0012,.00375,abs(riderSurfaceDelta.w)*6.25);'+#10+
    '   float y=.00068*side+.00039*roundEdge-.00035*smoothstep(.010,.015,x);'+#10+
    '   y*=riderEnamel.x*(1.-riderEnamel.w)*(1.-smoothstep(-.0014,.0025,riderEnamel.z));'+#10+
    '   // Seat both arches behind the lips as they turn back towards the cheeks.'+#10+
    '   float depth=.0002+.00193*smoothstep(.008,.019,x);'+#10+
    '   return riderSurfaceDelta.w*vec3(1.,0.,-37.*riderEnamel.y)+vec3(0.,y,-depth);'+#10+
    ' }'+#10+
    '#endif'+#10+
    ' return v*(vec3(1.)+raLook.w*vec3(.11,.285,.145))*rsAnimeFace;}'+#10+
    '#ifdef RIDER_PORTRAIT_LIDS'+#10+
    '// Sculpt the planes in the rest pose. Both live and cached skinning'+#10+
    '// will turn them with the head, including the actual moving jaw.'+#10+
    'void riderPortraitNormal(inout vec3 n,mat3 frame){'+#10+
    ' if(rsAnimeFace<.5)return;'+#10+
    ' vec3 p=riderSkinRest.xyz;'+#10+
    ' float y=p.y-rsMouth.y;'+#10+
    ' float u=p.x/.068;'+#10+
    ' float jaw=1.-smoothstep(-.044,.034,y);'+#10+
    ' float cheek=1.-smoothstep(.0,.046,abs(y-.032));'+#10+
    ' float weight=smoothstep(.002,.064,p.z)*smoothstep(-.066,-.036,y);'+#10+
    ' weight*=1.-smoothstep(.065,.092,p.y-rsEyeL.y);'+#10+
    ' // Wider by the zygoma, taper towards the chin. Curve the underside'+#10+
    ' // up to the ear rather than drawing a fixed line across the cheek.'+#10+
    ' float side=u*(.55+.53*u*u+.34*jaw-.12*cheek);'+#10+
    ' float chin=y+.044+.005*smoothstep(.064,.072,rsEyeL.y-rsMouth.y)-.039*u*u;'+#10+
    ' float below=1.-smoothstep(-.004,.016,chin);'+#10+
    ' float lift=.14+.36*(y-.025)/.083-.09*jaw-.94*below;'+#10+
    ' float front=max(.10,(p.z-.013)*12.6-.32*below);'+#10+
    ' vec3 plane=normalize(vec3(side,lift,front));'+#10+
    ' // Preserve the animated mouth position but leave the smile creases'+#10+
    ' // out of the paint. Do this after the joint weight gradients.'+#10+
    ' n=normalize(mix(n,normalize(frame*plane),weight*(.996-.4*below)));'+#10+
    '}'+#10+
    '#endif'+#10+
    'vec3 riderSurfaceNormalOffset(){return vec3(0.0);}'+#10+
    '#elif defined(RIDER_SURFACE_RESPIRATION)'+#10+
    'vec3 riderSurfaceOffset(){return vec3(riderSurfaceDelta.x,0.0,riderSurfaceDelta.y)*riderSurfaceAmount;}'+#10+
    'vec3 riderSurfaceNormalOffset(){vec3 n=normalize(castle_Normal);'+#10+
    'vec3 t=normalize(cross(n,abs(n.y)<0.9?vec3(0,1,0):vec3(1,0,0)));'+#10+
    'return (t*riderSurfaceDelta.z+cross(n,t)*riderSurfaceDelta.w)*riderSurfaceAmount;}'+#10+
    '#else'+#10+
    'vec3 riderSurfaceOffset(){return riderSurfaceDelta.xyz*riderSurfaceAmount;}'+#10+
    'vec3 riderSurfaceNormalOffset(){return vec3(0.0);}'+#10+'#endif'+#10+
    { CGE calls the native skin plug first. Legacy avatars consume this offset
      through that palette. Shared-body deformation reads the bind attribute
      directly and applies breathing once through its own deformation map. }
    'void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n){'+#10+
    '#ifdef RIDER_SURFACE_NATIVE_SKIN'+#10+
    'p.xyz+=mat3(skinMatrix)*riderSurfaceOffset();'+#10+
    '#if !defined(CASTLE_SHADOW_DEPTH) || defined(CASTLE_CACHE_DEFORMATION)'+#10+
    'n+=mat3(skinMatrix)*riderSurfaceNormalOffset();'+#10+
    '#ifdef RIDER_PORTRAIT_LIDS'+#10+
    'riderPortraitNormal(n,mat3(skinMatrix));'+#10+
    '#endif'+#10+
    '#endif'+#10+
    '#ifdef RIDER_GARMENT_SHAPE'+#10+
    'riderGarmentDeform(p.xyz,n,mat3(skinMatrix));'+#10+'#endif'+#10+
    '#endif'+#10+
    '}'+#10;
function AddRiderSurfaceAttribute(Geo:TAbstractComposedGeometryNode):TFloatVertexAttributeNode;
{ Legacy mouth surface uses a full xyz displacement, not respiratory packing. }
procedure AddRiderSurfaceDelta(Attr:TFloatVertexAttributeNode;const Delta:TVector3);
procedure AddRiderSurfaceSample(Attr:TFloatVertexAttributeNode;const P,N:TVector3;
  PositionScale:Single;Enabled:Boolean=True);
procedure RefreshRiderRespiration(Geo:TAbstractComposedGeometryNode;CanonicalScale:Single);
{ Canonical 1.8 m thoracoabdominal excursion, from a relaxed expiration.
  Lower ribs and abdomen move in phase; neither is permanently pulled in.
  Amplitudes are an authored visual fit, not clinical measurements. }
function RiderRespiratoryExpansion(const P:TVector3):TVector3;
function RiderRespiratorySample(const P,N:TVector3;PositionScale:Single):TVector4;
implementation
uses Math;
function Smooth(A,B,V:Single):Single;
begin Result:=EnsureRange((V-A)/(B-A),0,1);Result:=Result*Result*(3-2*Result)end;
function RiderRespiratoryExpansion(const P:TVector3):TVector3;
var Abdomen,LowerRibs,UpperRibs,Trunk,Front,Back:Single;
begin
  Abdomen:=Smooth(0.96,1.055,P.Y)*(1-Smooth(1.12,1.28,P.Y));
  LowerRibs:=Smooth(1.08,1.20,P.Y)*(1-Smooth(1.30,1.43,P.Y));
  UpperRibs:=Smooth(1.23,1.33,P.Y)*(1-Smooth(1.39,1.46,P.Y));
  Trunk:=1-Smooth(0.17,0.235,Abs(P.X));
  Front:=Smooth(-0.025,0.08,P.Z);Back:=1-Smooth(-0.12,-0.035,P.Z);
  Result:=Vector3(P.X*(0.028*Abdomen+0.040*LowerRibs+0.012*UpperRibs),0,
    (0.012*Abdomen+0.008*LowerRibs+0.003*UpperRibs)*Front-
    (0.001*Abdomen+0.002*LowerRibs+0.001*UpperRibs)*Back)*Trunk;
end;
function RiderRespiratorySample(const P,N:TVector3;PositionScale:Single):TVector4;
const E=0.0002;
var Normal,T,B,DT,DB,M,D:TVector3;Along:Single;
begin
  Normal:=N;if Normal.LengthSqr<1e-10 then Normal:=Vector3(0,0,1);
  Normal:=Normal.Normalize;
  if Abs(Normal.Y)<0.9 then T:=Vector3(0,1,0)else T:=Vector3(1,0,0);
  T:=TVector3.CrossProduct(Normal,T).Normalize;B:=TVector3.CrossProduct(Normal,T);
  { Differentiate the actual displacement at author/load time. Store the
    endpoint normal in the rest tangent frame; interpolation of its slopes
    follows the small respiratory excursion without an extra normal effect. }
  DT:=T+(RiderRespiratoryExpansion(P+T*E)-RiderRespiratoryExpansion(P-T*E))*(0.5/E);
  DB:=B+(RiderRespiratoryExpansion(P+B*E)-RiderRespiratoryExpansion(P-B*E))*(0.5/E);
  M:=TVector3.CrossProduct(DT,DB);Along:=Max(0.1,TVector3.DotProduct(M,Normal));
  D:=RiderRespiratoryExpansion(P)*PositionScale;
  Result:=Vector4(D.X,D.Z,TVector3.DotProduct(M,T)/Along,TVector3.DotProduct(M,B)/Along);
end;
function AddRiderSurfaceAttribute(Geo:TAbstractComposedGeometryNode):TFloatVertexAttributeNode;
var I:Integer;
begin
  for I:=0 to Geo.FdAttrib.Count-1 do
    if(Geo.FdAttrib[I]is TFloatVertexAttributeNode)and
      (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField='riderSurfaceDelta')then
        Exit(TFloatVertexAttributeNode(Geo.FdAttrib[I]));
  Result:=TFloatVertexAttributeNode.Create;Result.NameField:='riderSurfaceDelta';Result.NumComponents:=4;
  Geo.FdAttrib.Add(Result);
end;
procedure AddRiderSurfaceSample(Attr:TFloatVertexAttributeNode;const P,N:TVector3;
  PositionScale:Single;Enabled:Boolean);
var Sample:TVector4;I:Integer;
begin
  Sample:=Vector4(0,0,0,0);
  if Enabled then Sample:=RiderRespiratorySample(P,N,PositionScale);
  for I:=0 to 3 do Attr.FdValue.Items.Add(Sample.Data[I]);
end;
procedure AddRiderSurfaceDelta(Attr:TFloatVertexAttributeNode;const Delta:TVector3);
begin
  Attr.FdValue.Items.Add(Delta.X);Attr.FdValue.Items.Add(Delta.Y);
  Attr.FdValue.Items.Add(Delta.Z);Attr.FdValue.Items.Add(0);
end;
procedure RefreshRiderRespiration(Geo:TAbstractComposedGeometryNode;CanonicalScale:Single);
var Attr:TFloatVertexAttributeNode;Coord:TCoordinateNode;I:Integer;N:TVector3;
begin
  if not(Geo.Coord is TCoordinateNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);Attr:=AddRiderSurfaceAttribute(Geo);
  Attr.NumComponents:=4;Attr.FdValue.Items.Clear;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    N:=Vector3(0,0,1);
    if(Geo.Normal is TNormalNode)and(I<TNormalNode(Geo.Normal).FdVector.Count)then
      N:=TNormalNode(Geo.Normal).FdVector.Items[I];
    AddRiderSurfaceSample(Attr,Coord.FdPoint.Items[I]*CanonicalScale,N,1/CanonicalScale);
  end;
  Attr.FdValue.Changed;
end;
end.
