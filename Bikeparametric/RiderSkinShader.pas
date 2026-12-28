unit RiderSkinShader;
{$mode objfpc}{$H+}
interface
uses RiderNailSurface, RiderShaderSharing, RiderBodyParameters, X3DNodes,X3DFields,CastleVectors;
const
  { Linear skin at the portrait/torso join before user colour choices. }
  RiderSkinReference:TVector3=(X:0.56;Y:0.355;Z:0.255);
type
  TSkinSimulationState = record
    Time:Double;
    LimbEffort:Single;
    LimbLast,KneeLoad:TVector2;
    DetailActive:Boolean;
  end;

  TRiderSkin=class
  private
    FScale,FHeadSurfaceOffset:Single;
    FTime:Double;
    FDiffusionTexture:TImageTextureNode;
    FLimbTexture:TImageTextureNode;
    FLimbFields,FKneeFields:array of TSFVec2f;
    FKneeLoad:TVector2;
    FLimbDefinition,FLimbEffort:Single;
    FLimbLast:TVector2;
    FFields,FBrowFields,FFacialHairFields:array of TSFVec4f;
    FPortraitFields,FAnimeLookFields:array of TSFVec4f;
    FIrisFields:array of TSFVec3f;
    FMouthFields:array of TSFFloat;
    FEyes,FEyeSkin,FIris:array[0..1]of TVector3;
    FMouth:TVector3;
    FPortraitMouthOffset:TVector3;
    FFaceValid,FAnatomicalPortrait:Boolean;
    FGeometricFace,FGeometricEyes,FDetailActive,FCyclingKit:Boolean;
    FNailBeds:TNailBeds;
    FFingerTone:TVector3;
    procedure CachePortraitMouth(Strength:Single);
    procedure BindLook(Eff:TEffectNode);
    procedure FindNails(Node:TX3DNode);
    procedure FindFingerJoints(Node:TX3DNode);
    procedure SeparateFingerSurface(Node:TX3DNode);
    procedure Visit(Node:TX3DNode);
    function PortraitPart(Eff:TEffectNode;Geo:TAbstractComposedGeometryNode):String;
    procedure VisitEye(Sh:TShapeNode);
    procedure VisitOral(Sh:TShapeNode);
    procedure SetTime(const Value:Double);
  public
    procedure CaptureSimulation(var State:TSkinSimulationState);
    procedure RestoreSimulation(const State:TSkinSimulationState;PublishValues:Boolean=False);
    constructor Create(Root:TX3DNode;Height:Single;const FaceFile:String;GeometricFace:Boolean=False;GeometricEyes:Boolean=False;CyclingKit:Boolean=False);
    { Strain already includes facial visibility and manual expression overrides. }
    function MouthBindOffset:TVector3;
    function PortraitAttachment(const BindPosition:TVector3):TVector4;
    procedure SetKneeFlexion(const LeftCos,RightCos:Single);
    procedure SetFacialHair(const Value:TVector4);
    procedure SetBodyProfile(const P:TRiderBodyParameters);
    procedure SetPortrait(const IrisLinear:TVector3;const Brow,AnimeLook:TVector4);
    procedure Update(Dt,Strain:Single;BreathPhase:Double=0;BreathLoad:Single=0;Detail:Single=1;LimbEffort:Single=0;Smile:Single=0;Jaw:Single=0;
      FaceBlink:Single=-1;RelaxLips:Single=0);
    property Time:Double read FTime write SetTime;
    property AnatomicalPortrait:Boolean read FAnatomicalPortrait;
  end;
{ Load-time installation; the shader uses bind coordinates, never a world hash. }
procedure ApplyRiderSkin(Root:TX3DNode;Height:Single);
implementation
uses RiderAnimePortrait,ActorScreenMaterial, SysUtils,Math,Classes,fpjson,jsonparser,CastleRenderOptions,CastleImages,RiderSurfaceMotion,RiderFace,RiderLimbRelief,SceneDaylight;
var SkinDiffusionImage:TRGBAlphaFloatImage;

function SkinDiffusionLut:TRGBAlphaFloatImage;
const Width=128;Height=32;Samples=65;
  Diffusion:array[0..2]of Double=(0.0018,0.00075,0.00040);
var Img:TRGBAlphaFloatImage;
  X,Y,C,K:Integer;NL,Curvature,T,Weight,Integral,Total,Theta:Double;Pixel:TVector4;
begin
  if SkinDiffusionImage<>nil then Exit(SkinDiffusionImage);
  { Integrate diffuse irradiance across a curved surface once. The three
    diffusion widths are an appearance approximation in metres. One linear
    data texture is shared by every avatar, with no screen-space pass. }
  Img:=TRGBAlphaFloatImage.Create(Width,Height);
  try
    for Y:=0 to Height-1 do for X:=0 to Width-1 do begin
      NL:=2*X/(Width-1)-1;Theta:=ArcCos(EnsureRange(NL,-1,1));
      Curvature:=200*Y/(Height-1);Pixel:=Vector4(0,0,0,1);
      for C:=0 to 2 do begin
        Integral:=0;Total:=0;
        for K:=0 to Samples-1 do begin
          T:=6*K/(Samples-1)-3;Weight:=Exp(-0.5*T*T);
          Integral:=Integral+Weight*Max(0,Cos(Theta+T*Diffusion[C]*Curvature));
          Total:=Total+Weight;
        end;
        Pixel.Data[C]:=Integral/Total;
      end;
      PVector4(Img.PixelPtr(X,Y))^:=Pixel;
    end;
    SkinDiffusionImage:=Img;Img:=nil;
  finally Img.Free end;
  Result:=SkinDiffusionImage;
end;

function CreateSkinDiffusionTexture:TImageTextureNode;
var Props:TTexturePropertiesNode;
begin
  { A texture node owns its renderer resource and must stay within one scene.
    Closing a preview/bot scene unprepares its nodes even if another scene
    still references them. Share the immutable pixels and the URL-keyed GPU
    cache instead: each scene then holds its own cache reference. }
  Result:=TImageTextureNode.Create;
  try
    Props:=TTexturePropertiesNode.Create;Props.GUITexture:=True;Props.GenerateMipMaps:=False;
    Props.FdMinificationFilter.Value:='AVG_PIXEL';Props.FdMagnificationFilter.Value:='AVG_PIXEL';
    Result.FdTextureProperties.Value:=Props;
    Result.RepeatS:=False;Result.RepeatT:=False;
    Result.LoadFromImage(SkinDiffusionLut,False,'castle-internal:/rider/skin-diffusion-v1');
  except Result.Free;raise end;
end;
const
  OralVS=
    'varying vec4 roEnamel;'+#10+
    'void PLUG_vertex_eye_space(const vec4 v,const vec3 n){roEnamel=riderEnamel;}';
  OralFS=
    'varying vec4 roEnamel;uniform float rsAnimeFace;'+#10+
    { Material state also reaches a cached pose when the expression
      weights have already been applied to the vertex buffer. }
    'uniform float riderSurfaceAmount;'+#10+
    'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){'+#10+
    // The tongue colour is carried by the animated mandibular arch.
    // Keep a single strip of enamel lit under the top lip.
    ' float x=abs(roEnamel.y),lower=roEnamel.w,upper=1.-lower;'+#10+
    ' float exposure=1.-smoothstep(.012,.024,x);'+#10+
    ' // Moving lips shade the enamel long before they cover it. Keep the'+#10+
    ' // response continuous at the changeover to the breath control.'+#10+
    ' float reveal=smoothstep(.02,.33,max(0.,riderSurfaceAmount));'+#10+
    ' float openLight=mix(.045,1.,reveal);'+#10+
    ' openLight=mix(openLight,.66,smoothstep(.00,.90,-riderSurfaceAmount));'+#10+
    ' if(rsAnimeFace>.5){'+#10+
    '   float rim=roEnamel.z-1.6*x*x;'+#10+
    '   float px=clamp(fwidth(rim)*.58,.00024,.0018);'+#10+
    '   float edge=smoothstep(-.0038-px,-.0038+px,rim);'+#10+
    '   float tongue=1.-smoothstep(.0022-px,.0033+px,roEnamel.z+4.9*x*x);'+#10+
    '   vec3 smile=mix(vec3(.48,.37,.37),vec3(.935,.868,.815),exposure)*(.70+.30*openLight);'+#10+
    '   vec3 inside=mix(vec3(.129,.022,.028),vec3(.529,.106,.091),tongue*lower);'+#10+
    { While breathing, the tongue rests below the opening. Leave just
      a muted arc of colour in shadow behind the lower lip. }
    '   float breath=clamp(-riderSurfaceAmount,0.,1.);'+#10+
    '   float tip=1.-smoothstep(-.0039-px,-.0005+px,roEnamel.z+7.*x*x);'+#10+
    '   vec3 recess=mix(vec3(.019,.005,.012),vec3(.125,.029,.041),tip*tongue);'+#10+
    '   inside=mix(inside,recess,lower*breath);'+#10+
    '   c.rgb=mix(inside,smile,upper*edge*roEnamel.x);'+#10+
    ' }else{'+#10+
    '   // The upper lip shades the roots of the incisors. The translucent'+#10+
    '   // biting edge picks up the darker, warmer colour inside the mouth.'+#10+
    '   float arch=roEnamel.z+2.8*x*x;'+#10+
    '   float rim=1.-smoothstep(-.00195,-.00051,arch);'+#10+
    '   float lip=smoothstep(.00046,.0041,arch);'+#10+
    '   float light=openLight*(1.-.43*lip-.24*rim);'+#10+
    '   float rear=smoothstep(.007,.021,x);'+#10+
    '   vec3 tint=mix(vec3(1.,.955,.897),vec3(.987,.862,.777),rear);'+#10+
    '   tint+=rim*vec3(-.052,-.026,.041);'+#10+
    '   c.rgb*=(1.-.54*lower)*mix(vec3(1.),tint*(.112+.888*light)*(1.-.24*rear),roEnamel.x);'+#10+
    '   c.rgb+=vec3(.059,.026,.021)*lower*exposure;'+#10+
    '   c.rgb+=vec3(.171,.145,.12)*upper*exposure*roEnamel.x*light;}}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r){m=0.0;r=mix(0.78,0.46,roEnamel.x);}'+#10+
    // The lining is inside the lips, not an exposed skin surface. Ambient
    // occlusion also applies to the shared rider sky-light approximation.
    // The upper incisors face the opening. The rest of the arch receives
    // less light under the cheeks even when the head turns towards the sky.
    'void PLUG_material_occlusion(inout vec4 light){'+#10+
    ' float opening=1.-smoothstep(.004,.023,abs(roEnamel.y));'+#10+
    ' light.rgb*=mix(.079,.21+.51*opening,roEnamel.x);}';
  EyeVS=
    'attribute vec2 riderEyeUV;varying vec2 reUV;'+#10+
    'void PLUG_vertex_eye_space(const vec4 v,const vec3 n){reUV=riderEyeUV*2.0-1.0;}';
  EyeFS=PortraitEyeFS+#10+
    'varying vec2 reUV;uniform vec3 reIris;float reR=0.0;'+#10+
    'vec3 direction_eye_to_world_space(vec3 direction_eye);'+#10+
    'void PLUG_fragment_eye_space(const vec4 v,inout vec3 n){'+#10+
    // Eye UV -1..1 spans the iris. Bend the optical normal more sharply
    // than the underlying sclera, then blend back outside the limbus.
    // The uv gradient follows the skinned gaze, including on tilted heads.
    ' if(rsAnimeFace>.5)return;'+#10+
    ' vec3 N=normalize(n),dx=dFdx(v.xyz),dy=dFdy(v.xyz);'+#10+
    ' vec3 a=cross(dy,N),b=cross(N,dx);float det=dot(dx,a);'+#10+
    ' vec2 p=reUV,du=dFdx(p),dv=dFdy(p);'+#10+
    ' float slope=.00197*(1.-smoothstep(.72,1.19,length(p)));'+#10+
    ' vec3 tangent=(a*dot(du,p)+b*dot(dv,p))*(slope*sign(det)/max(abs(det),1.e-12));'+#10+
    ' n=normalize(N+tangent*min(1.,.51/max(.01,length(tangent))));}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' if(rsAnimeFace>.5){rePigment=rePaint(reUV,reIris);c.rgb=vec3(.39);return;}'+#10+
    ' vec2 p=reUV;float r=length(p);reR=r;float fw=max(fwidth(r)*.62,0.015);float a=atan(p.y,p.x+1e-7);'+#10+
    // Match the angular frequency to the resolvable radius. Filter each
    // octave independently so the iris retains broad radial striations.
    ' float da=min(fwidth(a),1.0),w=da*da;'+#10+
    ' float ridges=sin(a*17.+1.8*sin(a*6.)+r*3.)*exp2(-47.*w);'+#10+
    ' float spokes=sin(a*47.+4.*sin(a*13.)+r*9.)*exp2(-354.*w);'+#10+
    ' vec3 iris=mix(reIris,vec3(dot(reIris,vec3(.32,.55,.13))),.205)*(1.36+.255*ridges+.27*spokes);iris*=mix(1.,.32,smoothstep(.74,.97,r));'+#10+
    ' iris*=mix(vec3(1.48,1.09,.73),vec3(1.),smoothstep(.39,.72,r));'+#10+
    ' iris=mix(vec3(0.0025,0.003,0.004),iris,smoothstep(0.37-fw,0.37+fw,r));'+#10+
    ' vec3 white=mix(vec3(.457,.408,.38),vec3(.246,.108,.096),smoothstep(.97,2.06,abs(p.x)));'+#10+
    ' float rim=max(fw,.080);c.rgb=mix(iris,white,smoothstep(.98-rim,1.04+rim,r));'+#10+
    ' c.rgb*=1.-.49*smoothstep(-.35,.67,p.y)-.112*smoothstep(.22,.91,-p.y); }'+#10+
    // Reflection of a bright sky opening on the cornea. Filter against
    // pixel size and keep it within the shared, occluded ambient lighting.
    'void PLUG_rider_environment_surface(inout vec3 d,inout vec3 s,const vec3 base,const vec3 N,const vec3 V,const vec3 sky){'+#10+
    ' if(rsAnimeFace>.5){s=vec3(0.);return;}'+#10+
    ' vec3 R=normalize(direction_eye_to_world_space(reflect(-V,N)));'+#10+
    ' vec3 delta=R-vec3(.377,.718,-.585);float e=dot(delta,delta);'+#10+
    ' delta=R-vec3(-.251,.412,.876);e=min(e,dot(delta,delta));'+#10+
    // A broken upper-sky reflection in the cornea stays in world space.
    // Broaden sub-pixel highlights while preserving their integrated energy.
    ' delta=R-vec3(-.818,.542,-.193);e=min(e,dot(delta,delta));'+#10+
    ' delta=R-vec3(.881,.404,.248);e=min(e,dot(delta,delta));'+#10+
    // Use first derivatives of UV, never take derivatives of a bumped normal.
    ' float footprint=2.1*(dot(dFdx(reUV),dFdx(reUV))+dot(dFdy(reUV),dFdy(reUV)));float lens=.008+.19*footprint;'+#10+
    ' float glint=.014/lens*exp(-e/lens);'+#10+
    ' float openSky=smoothstep(-.095,.27,R.y)*(1.-smoothstep(.69,.97,R.y));'+#10+
    ' float canopy=.62+.18*sin(R.x*23.+R.z*9.)+.16*sin(R.z*31.-R.x*12.);'+#10+
    // Fine, broken light through canopy near the skyline. R is the
    // reflected direction, so the sheen follows view and eye rotation.
    ' float az=atan(R.z,R.x+1e-7);float fragment=fract(az*1.9098593+.5)-.5;'+#10+
    ' float level=R.y-.115-.056*sin(az*3.);float spread=.005+.16*footprint;'+#10+
    ' float fleck=.005/spread*exp(-(level*level+.21*fragment*fragment)/spread);'+#10+
    ' float cover=mix(canopy,.62,smoothstep(.006,.065,footprint));'+#10+
    ' // A curved horizon strip remains readable in a front-facing eye even'+#10+
    ' // when all four concentrated sky glints fall under the upper eyelid.'+#10+
    ' float strip=.0045+.27*footprint;'+#10+
    ' float skyLine=R.y-.191-.054*R.x;'+#10+
    ' float band=(.0045/strip)*exp(-skyLine*skyLine/strip);'+#10+
    ' float broken=.53+.25*sin(az*13.+.91)+.17*sin(az*23.-1.83);'+#10+
    ' // Reduce the reflected panorama to a few broad features once the'+#10+
    ' // iris is small. A low opening can still reach a downturned eye.'+#10+
    ' float resolved=1.-smoothstep(.013,.18,footprint);'+#10+
    ' broken=mix(.49,broken,resolved);'+#10+
    ' float low=R.y+.206+.094*R.x;'+#10+
    ' float blurLow=.006+.21*footprint;'+#10+
    ' float bounce=.006/blurLow*exp(-low*low/blurLow)*(.55+.4*sin(az*5.-.62));'+#10+
    ' float glass=1.-smoothstep(.75,1.37,reR);'+#10+
    ' s*=mix(1.,.24,smoothstep(.70,1.15,reR));'+#10+
    ' d*=mix(2.03,1.53,smoothstep(.86,1.17,reR));'+#10+
    ' float highlights=.071*openSky*cover+.255*broken*band+1.23*glint;'+#10+
    ' highlights+=.375*fleck*(.49+.46*resolved*sin(R.x*19.+R.y*4.+R.z*7.));'+#10+
    ' s+=sky*glass*(vec3(highlights)+vec3(.165,.157,.148)*bounce);}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r){m=0.0;r=mix(0.10,0.24,smoothstep(0.95,1.12,reR));}';
  SkinVS=
    '#ifdef RIDER_KNEE_FOLD'+#10+
    'uniform vec2 rsKneeLoad;'+#10+
    '#endif'+#10+
    '#ifndef RIDER_PORTRAIT_LIDS'+#10+
    'attribute vec4 riderSkinRest;'+#10+
    '#endif'+#10+
    'varying vec3 rsPosition;varying float rsSkinMark;'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    'attribute vec4 riderNailFrame;'+#10+
    'varying vec4 rsNailFrame;'+#10+
    '#endif'+#10+
    'void PLUG_vertex_eye_space(const vec4 v,const vec3 n){'+#10+
    ' rsPosition=riderSkinRest.xyz;rsSkinMark=riderSkinRest.w;'+#10+
    '#ifdef RIDER_KNEE_FOLD'+#10+
    ' if(rsSkinMark > 0.0) rsSkinMark *= (rsPosition.x > 0.0 ? rsKneeLoad.x : rsKneeLoad.y);'+#10+
    '#endif'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    ' rsNailFrame=riderNailFrame;'+#10+
    '#endif'+#10+
    '}';
  SkinFS=
    '#ifdef RIDER_FINGERTIPS'+#10+
    'varying vec4 rsNailFrame;'+#10+
    '#endif'+#10+
    'uniform float rsWinterKit;float rsThermal=0.0;'+#10+
    'varying vec3 rsPosition;varying float rsSkinMark;uniform float rsPortrait,rsFaceValid,rsGeometricEyes,rsCleanPortrait;uniform vec4 rsFace,rsBrow;'+#10+
    'uniform sampler2D rsDiffusion;vec3 rsSmoothNormal=vec3(0.0,1.0,0.0);float rsCurvature=0.0;'
    +#10+'float rsTissueSpan=0.;'+#10+
    'uniform vec3 rsEyeL,rsEyeR,rsSkinL,rsSkinR,rsIrisL,rsIrisR,rsMouth;uniform float riderSurfaceAmount,rsHeadSurfaceOffset;'+#10+
    'vec3 rsAlbedo=vec3(0.4);float rsPores=0.0,rsOrbit=0.0,rsFilm=0.0,rsThin=0.0,rsEye=0.0,rsCrease=0.0,rsLip=0.0,rsBodyTone=0.0,rsJointTone=0.0,rsInnerTone=0.0;'+#10+
    // Face files label eyes in the model's anatomical frame. Older rigs
    // have the opposite ordering. Resolve this once per portrait on load.
    'vec3 rsEyeOffset(){return rsPosition-(rsPosition.x<0.0?rsEyeL:rsEyeR);}'+#10+
    'float rsEyeArea(vec3 q){vec2 radius=mix(vec2(0.014,0.0070),vec2(0.018,0.010),rsFace.x);float e=length(q.xy/radius);return (1.0-smoothstep(mix(0.90,0.55,rsFace.x),1.04,e))*(1.0-smoothstep(0.008,0.016,abs(q.z)))*rsFaceValid*rsPortrait;}'+#10+
    'float rsBand(float x,float a,float b,float c,float d){return smoothstep(a,b,x)*(1.0-smoothstep(c,d,x));}'+#10+
    RiderLimbReliefGLSL+#10+
    // pow with a negative base is undefined in GLSL, even for exponent 2.
    'float rsSquare(float d){return d*d;}'+#10+
    'float rsFurrow(float d,float width){float w=max(width,fwidth(d));return exp(-rsSquare(d/w))*width/w;}'+#10+
    'vec2 rsLidMargins(vec3 q){float arc=sqrt(max(1.0-rsSquare(q.x/0.0129),0.0));float tilt=0.0005*q.x/0.0129*sign(rsPosition.x);return vec2(0.0046*arc,-0.0038*arc)+tilt;}'+#10+
    'void rsApplySkinTone(inout vec4 c){'+#10+
    ' /* PLUG: rider_skin_tint (c) */'+#10+
    '}'+#10+
    PortraitSkinFS+#10+
    'float rsMoist=0.,rsExertion=0.,rsSoftFold=0.,rsHollow=0.,rsLipLines=0.,rsComplexion=0.;'+#10+
    'float rsTension(vec3 p){'+#10+
    ' vec3 mid=(rsEyeL+rsEyeR)*0.5;vec3 b=p-mid;vec3 m=p-rsMouth;'+#10+
    ' float front=smoothstep(0.025,0.055,p.z);'+#10+
    ' float brow=rsFurrow(abs(b.x)-(0.004+0.14*max(b.y-0.010,0.0)),0.0011)*rsBand(b.y,0.004,0.010,0.024,0.034);'+#10+
    ' float cheek=rsFurrow(abs(m.x)-(0.014+0.016*sqrt(clamp((0.028-m.y)/0.050,0.0,1.0))),0.0013)*rsBand(m.y,-0.014,-0.004,0.025,0.039);'+#10+
    ' // The brow and the outer lid compress under different loads. A smile'+#10+
    ' // need not furrow the glabella. Corners follow the moving cheek loops.'+#10+
    ' float effort=smoothstep(.04,.51,rsFace.w);'+#10+
    ' float smile=rsGeometricEyes*smoothstep(.095,.79,rsFace.y);'+#10+
    ' vec3 q=rsEyeOffset();float x=q.x*sign(p.x);'+#10+
    ' float edge=rsBand(x,.009,.014,.024,.031);'+#10+
    ' float eyeFold=rsFurrow(q.y+.0038+.42*(x-.013),.00094)*edge;'+#10+
    ' float lid=rsFurrow(q.y+.0086-.0016*rsSquare((x-.001)/.017),.0014)*rsBand(x,-.011,-.004,.012,.020);'+#10+
    ' float f=rsBand(b.y,.008,.014,.029,.037);'+#10+
    ' float centre=rsFurrow(b.x+.0008,.0022)*f;'+#10+
    ' float fine=1.-smoothstep(.0012,.0038,max(length(dFdx(p)),length(dFdy(p))));'+#10+
    ' rsSoftFold=(effort*(.55*brow+.25*centre+.19*lid)+smile*(.27*lid+.31*eyeFold))*front*fine;'+#10+
    ' return rsSoftFold+(effort*.26+smile*.44)*cheek*front*fine; }'+#10+
    // Two bands in rest metres. The finer one carries surface relief, the
    // broader one carries small pigment changes. Both fade at the pixel
    // footprint, including on an oblique limb and on distant spectators.
    'float rsGrain=0.0,rsBlush=0.0;'+#10+
    'vec4 rsCell4(float cell){'+#10+
    ' vec4 h=fract((cell+vec4(0.,1.,59.,60.))*.1031);'+#10+
    ' h*=h+31.71;'+#10+
    ' return fract(h*(h+11.17));}'+#10+
    'float rsCells(vec3 q){'+#10+
    ' vec3 f=fract(q);f=f*f*(3.-2.*f);'+#10+
    ' float cell=dot(floor(q),vec3(1.,59.,113.));'+#10+
    ' vec4 a=mix(rsCell4(cell),rsCell4(cell+113.),f.z);'+#10+
    ' vec2 b=mix(a.xz,a.yw,f.x);'+#10+
    ' return 2.*mix(b.x,b.y,f.y)-1.;}'+#10+
    'float rsMicro(vec2 p){'+#10+
    { At this footprint the filtered contribution is below 1/16384.
      Evaluate the procedural pores only on surfaces close enough to resolve them. }
    ' vec2 q=p/0.00065,fw=fwidth(q);float spread=dot(fw,fw);if(spread>2.34)return 0.0;'+#10+
    ' return sin(q.x*6.283185+sin(q.y*3.1))*sin(q.y*5.7+sin(q.x*2.3))*exp2(-6.0*spread); }'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    'float rsPlate=0.,rsRim=0.,rsCuticle=0.,rsLunula=0.,rsFolds=0.,rsFlex=0.;'+#10+
    'float rsFingertip(){'+#10+
    ' vec3 q=rsNailFrame.xyz;'+#10+
    ' vec2 p=vec2(1.08*(q.x-.061),q.y/max(.74,.97+.044*q.x));'+#10+
    ' float side2=p.y*p.y;'+#10+
    ' vec2 edge=abs(p)-vec2(.29,.375);'+#10+
    ' float border=length(max(edge,vec2(0.)))+min(max(edge.x,edge.y),0.)-.596+.146*q.z*q.z;'+#10+
    ' float w=clamp(.65*fwidth(border),.039,.52);'+#10+
    ' float visible=(1.-rsThermal)*(1.-smoothstep(.26,.64,w));'+#10+
    ' rsPlate=(1.-smoothstep(-w,w,border))*visible;'+#10+
    ' rsRim=smoothstep(.70-w,.76+w,p.x+.12*side2);'+#10+
    ' rsCuticle=rsFurrow(border-.046,.067)*visible;'+#10+
    ' rsLunula=(1.-smoothstep(.34-w,.39+w,length(vec2(p.x+1.05,p.y*.57))));'+#10+
    ' float dome=rsPlate*(.00012+.00016*max(0.,1.-.52*p.x*p.x-.74*side2));'+#10+
    ' float t=(rsSkinMark+.8)/.45;'+#10+
    ' float side=rsNailFrame.w;'+#10+
    ' float dorsal=smoothstep(-.35,.67,side);'+#10+
    ' float across=1.-min(1.,side*side);'+#10+
    ' float joint=t+1.012-.104*across+.038*rsBlush+.013*rsGrain;'+#10+
    ' float endJoint=t+.15-.068*across-.018*rsGrain-.036*rsBlush;'+#10+
    ' float clarity=1.-smoothstep(.055,.175,fwidth(t));'+#10+
    ' float cover=smoothstep(.094,.91,abs(side))*(1.-rsThermal)*clarity;'+#10+
    ' rsFlex=cover*(.8*rsFurrow(joint,.227)+.57*rsFurrow(endJoint,.153));'+#10+
    ' rsFolds=(.61*rsFurrow(joint,.026)+.33*rsFurrow(joint+.075+.044*across,.016)+.35*rsFurrow(joint-.082+.041*across,.019)'+#10+
    '   +.46*rsFurrow(endJoint,.023)+.29*rsFurrow(endJoint+.054+.041*across,.016))*(1.-rsPlate)*cover;'+#10+
    ' return dome-.000045*rsCuticle+mix(-.00020,.00055,dorsal)*rsFlex-.00021*rsFolds;'+#10+
    '}'+#10+
    '#endif'+#10+
    ' // Patella, elbow and the thinner skin on the flexor side of each'+#10+
    ' // joint use the same bind coordinates as the anatomical relief atlas.'+#10+
    ' // Continuous height, never the projected width of a crease, drives'+#10+
    ' // the normal. Leave the low frequency shape to the skinned mesh.'+#10+
    ' float rsFlexion=0.,rsFlush=0.;'+#10+
    ' float rsSkinPleat(float d,float w){'+#10+
    '   float t=clamp(d/w,-5.,5.);'+#10+
    '   return exp2(-1.51*t*t);'+#10+
    ' }'+#10+
    ' float rsJointRelief(vec3 p){'+#10+
    '   float x=abs(p.x);'+#10+
    '   if(p.y<.72 && p.y>.32){'+#10+
    '     float u=x-.115,v=p.y-.521;'+#10+
    '     float front=smoothstep(-.033,.022,p.z);'+#10+
    '     float foot=rsBand(p.y,.392,.457,.564,.639)*smoothstep(.021,.071,x);'+#10+
    '     float cap=rsSkinPleat((v-.007)+.15*u,.049)*rsSkinPleat(u,.042);'+#10+
    '     float rim=rsSkinPleat(v+.036-6.1*u*u,.0062)*rsSkinPleat(u,.037);'+#10+
    '     float below=rsSkinPleat(v+.046-.13*u-4.1*u*u,.0036)*rsSkinPleat(u-.007,.032);'+#10+
    '     float back=1.-smoothstep(-.091,-.046,p.z);'+#10+
    '     float fold=rsSkinPleat(v+.007-.23*u-.8*u*u,.0048)'+#10+
    '       +.62*rsSkinPleat(v+.019+.17*u,.0035);'+#10+
    '     rsFlush=foot*(.27+.73*cap)*front;'+#10+
    '     rsFlexion=foot*(front*(.79*rim+.42*below)+.91*back*fold);'+#10+
    '     return foot*(front*(.00085*cap-.00055*rim-.00026*below)-.00064*back*fold);'+#10+
    '   }'+#10+
    '   if(x>.29 && x<.574 && p.y>1.24 && p.y<1.53){'+#10+
    '     float u=x-.449,v=p.y-1.395,w=p.z+.102-.17*u;'+#10+
    '     float side=rsBand(x,.345,.403,.484,.544)*rsBand(p.y,1.26,1.32,1.455,1.508);'+#10+
    '     float point=rsSkinPleat(u-.004-.21*v,.038)*rsSkinPleat(v,.042);'+#10+
    '     float outer=1.-smoothstep(-.031,.010,w),inner=smoothstep(.011,.041,w);'+#10+
    '     float groove=u+.003+.11*v-1.8*v*v;'+#10+
    '     float folds=rsSkinPleat(groove,.0038)+.59*rsSkinPleat(groove+.009+.18*v,.0022);'+#10+
    '     float dry=rsSkinPleat(u-.010-.18*v,.0028)+.48*rsSkinPleat(u+.003-.09*v,.0022);'+#10+
    '     rsFlexion=side*(inner*folds+.36*outer*point*dry);'+#10+
    '     rsFlush=side*point*outer;'+#10+
    '     return .00057*rsFlush-.00055*rsFlexion;'+#10+
    '   }'+#10+
    '   return 0.;'+#10+
    ' }'+#10+
    'void PLUG_fragment_eye_space(const vec4 v,inout vec3 n){'+#10+
    // Retain compatibility with older imported portraits. The anatomical
    // head has consistently wound, single-sided eyelid and lip loops.
    '#ifndef CASTLE_BUGGY_FRONT_FACING'+#10+
    ' if(rsPortrait>0.5 && rsCleanPortrait<0.5){if(gl_FrontFacing){}else n=-n;}'+#10+
    '#endif'+#10+
    ' rsSmoothNormal=normalize(n);'+#10+
    { Simplify pores on exposed skin, preserving glove, nail and warmer detail. }
    '#if defined(RIDER_PORTRAIT_SHAPE) || (defined(RIDER_ANIME_BODY) && !defined(RIDER_FINGERTIPS))'+#10+
    ' if(rsAnimeFace>.5 && rsWinterKit<.5){rsCurvature=18.;return;}'+#10+
    '#endif'+#10+
    // Estimate curvature before pore/facial detail so micro normals cannot
    // make the skin glow. Clamp the small, noisy end of the pixel footprint.
    ' float dP=max(dot(dFdx(v.xyz),dFdx(v.xyz))+dot(dFdy(v.xyz),dFdy(v.xyz)),1e-10);'+#10+
    // Project the tissue radius using the same eye-space footprint as
    // curvature. Grazing angles and distant surfaces naturally need less.
    ' rsTissueSpan=(.00235+.00042*rsPortrait)*inversesqrt(.5*dP);'+#10+
    ' float dN=dot(dFdx(rsSmoothNormal),dFdx(rsSmoothNormal))+dot(dFdy(rsSmoothNormal),dFdy(rsSmoothNormal));'+#10+
    ' rsCurvature=clamp(sqrt(dN/dP),0.0,200.0);'+#10+
    ' vec3 p=rsPosition;vec3 w=abs(cross(dFdx(p),dFdy(p)));w/=max(w.x+w.y+w.z,1e-12);'+#10+
    ' rsPores=dot(w,vec3(rsMicro(p.yz),rsMicro(p.xz),rsMicro(p.xy)));'+#10+
    ' float footprint=sqrt(max(dot(dFdx(p),dFdx(p)),dot(dFdy(p),dFdy(p))));'+#10+
    ' if(footprint<.0075){'+#10+
    '   rsBlush=rsCells(p*117.)*(1.-smoothstep(.0022,.0075,footprint));'+#10+
    '   if(footprint<.0026)rsGrain=rsCells(p*382.+vec3(.0,.37,4.1))*(1.-smoothstep(.00057,.0026,footprint));'+#10+
    ' }'+#10+
    // Broad, low-contrast variation in bind space survives the pore LOD.
    // Multipliers preserve chosen skin colour, including darker skin tones.
    ' float body=1.0-rsPortrait;'+#10+
    ' rsBodyTone=body*(0.60*rsBand(p.y,0.30,0.37,0.49,0.56)*smoothstep(-0.04,0.035,p.z)+0.40*rsBand(abs(p.x),0.35,0.40,0.52,0.59));'+#10+
    ' float knee=rsBand(p.y,0.40,0.46,0.55,0.61)*smoothstep(-0.01,0.05,p.z);'+#10+
    ' float elbow=rsBand(abs(p.x),0.36,0.40,0.46,0.50)*rsBand(p.y,1.26,1.32,1.43,1.49);'+#10+
    ' rsJointTone=body*max(knee,elbow);'+#10+
    { Differentiating a bent, skinned normal gives one curvature per
      triangle. Regularize the diffusion radius on the limbs, keeping
      the local measurements on ears, lips and eyelids. }
    ' float softTissue=body*(1.-smoothstep(.59,.68,abs(p.x)));'+#10+
    ' float radius=mix(13.5,20.0,max(elbow,knee));'+#10+
    ' rsCurvature=mix(rsCurvature,mix(radius,min(35.,rsCurvature),.28),softTissue);'+#10+
    // Broad exposure differences survive the pore LOD without painting veins
    // or a repeating noise pattern onto every limb.
    ' float arm=rsBand(abs(p.x),0.27,0.36,0.59,0.65);'+#10+
    ' float armAxis=1.43-(abs(p.x)-0.22)*0.105;'+#10+
    ' rsInnerTone=body*arm*(1.0-smoothstep(armAxis-0.022,armAxis+0.016,p.y));'+#10+
    ' vec3 h=p-vec3(0.0,1.612+rsHeadSurfaceOffset,-0.040);'+#10+
    ' rsThin=rsPortrait*smoothstep(0.063,0.082,abs(h.x))*rsBand(h.y,-0.025,-0.005,0.050,0.075);'+#10+
    ' vec3 lip=p-rsMouth;float lipY=lip.y-0.0012*rsSquare(lip.x/0.030);'+#10+
    ' rsLip=(1.0-smoothstep(0.75,1.1,length(vec2(lip.x/0.029,lipY/0.007))))*smoothstep(0.04,0.075,p.z)*rsPortrait*rsFaceValid;'+#10+
    ' float area=0.0,cornea=0.0;'+#10+
    ' if(rsPortrait>0.5 && rsFaceValid>0.5)rsCrease=rsTension(p);'+#10+
    ' if(rsCleanPortrait>.5 && footprint<.0036){'+#10+
    '   // The short furrows of the vermilion border follow the lip loops.'+#10+
    '   // Preserve the eye whites and the unpigmented neck blend.'+#10+
    '   float x=lip.x*(1.+5.9*lipY)-.07*lipY;'+#10+
    '   float cut=rsCells(vec3(x*782.,lipY*116.,.73));'+#10+
    '   float nearLip=1.-smoothstep(.00050,.00175,footprint);'+#10+
    '   rsLipLines=rsLip*nearLip*cut*(1.-smoothstep(.004,.008,abs(lipY)));'+#10+
    '   float noise=rsCells(p*968.+vec3(.39,.55,2.7));'+#10+
    '   rsComplexion=noise*(1.-smoothstep(.00038,.00165,footprint))*(1.-rsLip);'+#10+
    ' }'+#10+
    ' if(rsPortrait>0.5 && rsFaceValid>0.5 && rsGeometricEyes<0.5){'+#10+
    ' vec3 eye=rsEyeOffset();area=rsEyeArea(eye);'+#10+
    ' float curve=clamp(rsSquare(eye.x/0.014),0.0,1.0);float edge=max(fwidth(eye.y),0.00045);'+#10+
    ' float openY=(0.0065-rsFace.w*(0.0040+0.0020*curve))*(1.0-rsFace.x);'+#10+
    ' float lid=smoothstep(openY-edge,openY+edge,eye.y+rsFace.x*0.0074);'+#10+
    ' float lowY=-0.0060+rsFace.w*(0.0030+0.0020*curve);'+#10+
    ' float lower=mix(1.0,smoothstep(lowY-edge,lowY+edge,eye.y),rsFace.w);'+#10+
    ' rsEye=area*(1.0-lid)*lower;'+#10+
    ' cornea=max(1.0-dot(eye.xy/vec2(0.012,0.006),eye.xy/vec2(0.012,0.006)),0.0); }'+#10+
    ' float fold=0.0;if(rsGeometricEyes>0.5 && rsPortrait>0.5 && rsCleanPortrait<0.5){vec3 q=rsEyeOffset();vec2 margin=rsLidMargins(q);fold=rsFurrow(q.y-margin.x-0.0035,0.0007)*(1.0-smoothstep(0.010,0.017,abs(q.x)))*(1.0-smoothstep(0.016,0.025,abs(q.z)));}'+#10+
    // The existing exposed limb surfaces take close-fitting warmers.
    // Bind-space cuffs stay attached through skinning, including long gloves.
    ' rsThermal=rsWinterKit*max(1.-step(.96,p.y),step(.23,abs(p.x))*step(1.09,p.y));'+#10+
    ' float limbHeight=0.0;if(rsPortrait<0.5)limbHeight=rsLimbHeight(p)*(1.-.6*rsThermal);'+#10+
    ' if(rsPortrait<.5 && rsThermal<.5 && footprint<.039){'+#10+
    '   limbHeight+=rsJointRelief(p)*(1.-smoothstep(.007,.026,footprint));'+#10+
    '   rsFlexion*=1.-smoothstep(.0012,.006,footprint);'+#10+
    '   rsFlush*=1.-smoothstep(.007,.032,footprint);'+#10+
    ' }'+#10+
    ' // The exposed midriff is a continuous piece of the donor skin.'+#10+
    ' // Define the umbilical depression in the normalised 1.8 metre pose,'+#10+
    ' // then let the same skinning as the abdomen carry it through a twist.'+#10+
    ' if(rsPortrait<.5 && p.y>.976 && p.y<1.175 && p.z>.032 && abs(p.x)<.136){'+#10+
    '    float foldY=p.y-1.071-.031*p.x;'+#10+
    '    float belly=smoothstep(.033,.064,p.z)*rsBand(p.y,.978,1.019,1.116,1.172);'+#10+
    '    float hollow=exp2(-1.43*(rsSquare(p.x/.0051)+rsSquare((foldY-.0012)/.0083)));'+#10+
    '    float rim=exp2(-1.43*(rsSquare(p.x/.0105)+rsSquare((foldY+.001)/.012)));'+#10+
    '    float groove=exp2(-1.43*rsSquare(p.x/.017));'+#10+
    '    rsHollow=belly*(.43*hollow+.064*rim+.031*groove)*(1.-smoothstep(.006,.021,footprint));'+#10+
    '    limbHeight+=belly*(.00069*rim-.0029*hollow-.00088*groove);'+#10+
    ' }'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    ' limbHeight+=rsFingertip();'+#10+
    '#endif'+#10+
    ' // Keep activity in the same time domain as muscle tone. The low-pass'+#10+
    ' // signal survives individual pedal strokes and is restored on a seek.'+#10+
    ' rsExertion=smoothstep(.49,.99,rsLimbRelief.y)*(1.-rsThermal);'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    ' // A small amount of light passes through the exposed fingers.'+#10+
    ' rsThin=max(rsThin,(1.-rsPlate)*.64*(1.-rsThermal));'+#10+
    '#endif'+#10+
    ' float height=.000098*rsLipLines+.000031*rsComplexion+(rsPores*0.000024+rsGrain*0.000058)*(1.0-area)*(1.0-0.7*rsLip)+rsEye*cornea*0.00020-rsCrease*0.00016-fold*0.00025;vec3 N=normalize(n),dx=dFdx(v.xyz),dy=dFdy(v.xyz);'+#10+
    ' vec3 a=cross(dy,N),b=cross(N,dx);float det=dot(dx,a);'+#10+
    ' if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){'+#10+
    ' vec3 limbGradient=(a*dFdx(limbHeight)+b*dFdy(limbHeight))/det;'+#10+
    { A smooth limit avoids saturation ridges when the relief atlas folds
      in a bent joint or the sample footprint approaches the silhouette. }
    ' float gain=1.-softTissue*(.12+.26*rsJointTone);'+#10+
    ' float limit=mix(.28,.164-.037*rsJointTone,softTissue);'+#10+
    ' limbGradient*=gain*inversesqrt(1.+dot(limbGradient,limbGradient)/(limit*limit));'+#10+
    // Macroscopic anatomical relief turns the diffuse lobe as well. Keep
    // its curvature estimate independent of micro detail to avoid skin glow.
    ' rsSmoothNormal=normalize(N-limbGradient);'+#10+
    ' vec3 g=(a*dFdx(height)+b*dFdy(height))/det;n=normalize(N-limbGradient-g*min(1.0,mix(0.139,0.34,rsFace.w)/max(length(g),1e-6)));}'+#10+
    '}'+#10+
    '#ifdef RIDER_PORTRAIT_SHAPE'+#10+
    {$I RiderFacialHair.glsl.inc} + #10 +
    '#endif'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    '#ifdef RIDER_PORTRAIT_SHAPE'+#10+
    ' if(rsAnimeFace>.5){raSkin(c);rsBeardShade(c.rgb,rsPosition,rsPosition.y-rsMouth.y,0.,true);rsAlbedo=c.rgb;return;}'+#10+
    '#elif defined(RIDER_ANIME_BODY)'+#10+
    ' if(rsAnimeFace>.5 && rsThermal<.5){'+#10+
    '   raBody(c);return;}'+#10+
    '#endif'+#10+
    ' c.rgb*=vec3(1.)-rsHollow*vec3(.81,.98,1.01);'+#10+
    ' c.rgb*=vec3(1.0)+vec3(0.045,0.028,0.014)*rsBodyTone+vec3(0.070,-0.026,-0.038)*rsJointTone+vec3(0.038,0.032,0.024)*rsInnerTone;'+#10+
    ' c.rgb*=vec3(1.0)+vec3(0.11,0.045,0.022)*rsLimbPigment;'+#10+
    ' c.rgb*=vec3(1.)+vec3(.078,-.136,-.147)*rsFlush*(.87+.28*rsBlush)'+#10+
    '   -vec3(.099,.172,.177)*rsFlexion;'+#10+
    ' // Warm the more exposed portions first. Keep palms, lips and cloth'+#10+
    ' // independent from the dry skin treatment.'+#10+
    ' float exposure=rsExertion*(1.-rsPortrait)*(.46+.39*rsJointTone+.19*rsBodyTone);'+#10+
    ' c.rgb*=vec3(1.)+exposure*vec3(.113,-.062,-.058);'+#10+
    ' rsMoist=exposure*clamp(.53+.31*rsBlush+.21*rsGrain,.15,.78);'+#10+
    ' float textureGain=mix(1.,.56,rsPortrait)*(1.0-rsEye);'+#10+
    ' c.rgb*=vec3(1.)+textureGain*(vec3(.034,.059,.067)*rsBlush+vec3(.041,.045,.051)*rsGrain);'+#10+
    ' if(rsCleanPortrait>0.5){'+#10+
    ' vec3 p=rsPosition;vec3 skin=(rsSkinL+rsSkinR)*0.5;'+#10+
    // The CC0 scan contains shaved scalp stubble. The base scalp is bald;
    // visible hair belongs exclusively to the selected groom.
    ' float scalpY=p.y-rsHeadSurfaceOffset;'+#10+
    ' float scalp=max(smoothstep(1.714,1.755,scalpY),(1.0-smoothstep(-0.035,0.020,p.z))*smoothstep(1.58,1.68,scalpY));'+#10+
    ' scalp=max(scalp,smoothstep(0.047,0.069,abs(p.x))*smoothstep(1.678,1.722,scalpY));'+#10+
    ' c.rgb=mix(c.rgb,skin*(0.99+0.01*rsPores),scalp);'+#10+
    // Fine brow strands use rest-space coordinates, so they follow the same
    // deformed loops as the brow surface, without another draw or atlas.
    ' float t=(abs(p.x)-0.0108)/0.047;float eyeY=(rsEyeL.y+rsEyeR.y)*0.5;'+#10+
    ' float arch=rsBrow.x;float along=clamp(t,0.,1.);'+#10+
    ' float bend=along*(.69+.31*along);'+#10+
    ' float line=eyeY+rsBrow.y+(.0022+.0042*arch)*sin(bend*3.141593)-.0040*t+.00042*sign(p.x)+.00154*(1.-along);'+#10+
    ' float thick=rsBrow.z*mix(.00355,.00094,along*along);'+#10+
    ' float u=abs(p.x);float q=p.y-line;float turn=mix(.17,2.0,smoothstep(.03,.76,along));'+#10+
    ' float fw=max(.84*fwidth(q),.00041);'+#10+
    // At the inner end the hairs point up. Two narrow crossing fields
    // flatten towards the temple and feather the outside of the arch.
    ' float fibre=(u-q*turn+.00038*sin(q*960.+u*167.))*1570.+rsBrow.x*7.+rsBrow.z*4.;'+#10+
    ' float detail=1.-smoothstep(.42,1.84,fwidth(fibre));'+#10+
    ' float strand=0.;if(detail>0. && abs(q)<.007){'+#10+
    '   float a=rsCells(vec3(fibre+sin(u*441.)*.74,q*213.,p.z*140.));'+#10+
    '   float b=rsCells(vec3((u-q*(turn+.71))*1969.,q*183.,p.z*102.));'+#10+
    '   strand=detail*(.86*a+.78*b);'+#10+
    ' }'+#10+
    ' thick*=max(.60,1.29+.48*strand);'+#10+
    ' float brow=(1.-smoothstep(.21*thick-fw,thick+fw,abs(q-.00033*strand)))*rsBand(t,-.12,.17,.81,1.093)*smoothstep(.034,.059,p.z);'+#10+
    ' float cheek=exp(-dot((vec3(abs(p.x),p.y,p.z)-vec3(.047,eyeY-.030,.073))*vec3(35,48,35),'+#10+
    ' (vec3(abs(p.x),p.y,p.z)-vec3(.047,eyeY-.030,.073))*vec3(35,48,35)));'+#10+
    ' float zone=(.20+.13*cheek)*(1.-rsLip)*smoothstep(.030,.064,p.z);'+#10+
    ' c.rgb=mix(c.rgb,skin*vec3(.96,.91,.94),zone*smoothstep(.22,.55,dot(c.rgb,vec3(.44,.48,.08))));'+#10+
    ' c.rgb*=vec3(1.)+cheek*vec3(.061,-.016,-.024)+rsLip*vec3(.016,.004,-.034);'+#10+
    // Pigment stays on the rest surface at every expression and fades
    // once the footprint of a fragment exceeds a couple of millimetres.
    ' float facePx=max(length(dFdx(p)),length(dFdy(p)));'+#10+
    ' float bridge=exp(-rsSquare(p.x/.019)-rsSquare((p.y-eyeY+.025)/.020))*smoothstep(.073,.092,p.z);'+#10+
    ' float temple=smoothstep(.026,.043,p.y-eyeY)*(1.-smoothstep(.049,.067,p.y-eyeY))*smoothstep(.05,.074,p.z);'+#10+
    ' float freckle=clamp(.19*smoothstep(-.003,.045,p.z)+.89*cheek+.8*bridge+.46*temple,0.,1.)*(1.-rsLip);'+#10+
    ' if(facePx<.0026 && freckle>.015){'+#10+
    // Cylindrical arc length follows both cheekbones. A flat projection
    // has a singularity on just one temple and turns spots into streaks.
    '   vec2 surface=vec2(.078*atan(p.x,p.z-.014),p.y);'+#10+
    '   vec2 loc=mat2(233.,-173.,173.,233.)*surface+rsBrow.xz*43.;'+#10+
    '   loc+=.28*sin(loc.yx*.66+loc*.45)+.16*cos(loc*1.14);vec2 id=floor(loc);'+#10+
    '   vec4 v=rsCell4(dot(id,vec2(1.,137.)));'+#10+
    '   float r=.081+.136*v.z*v.z;'+#10+
    ' vec2 spot=(fract(loc)-mix(vec2(r),vec2(1.-r),v.xy))*vec2(.86+.31*v.y,1.1-.21*v.x);'+#10+
    ' float a=length(spot)+.066*rsGrain;'+#10+
    '   float w=.076+facePx*164.;float mark=(1.-smoothstep(r-w,r+w,a))*min(1.,r/w);'+#10+
    '   mark*=smoothstep(.31,.91,v.w)*(1.-smoothstep(.00085,.0026,facePx));'+#10+
    '   c.rgb*=vec3(1.)-freckle*(vec3(.212,.324,.37)*mark+vec3(.011,.049,.067)*max(rsGrain,0.));'+#10+
    ' }'+#10+
    // The scan includes baked red eye sockets behind the separate cornea.
    // Keep lid folds and the lash margin, let the mesh cast their shadow.
    ' vec3 lid=rsEyeOffset();float orbit=length(lid.xy/vec2(.024,.014));'+#10+
    ' float weight=(1.-smoothstep(.72,1.39,orbit))*(1.-smoothstep(.014,.030,abs(lid.z)))*rsFaceValid;'+#10+
    ' float m=rsLip; float wet=rsSquare(1.-smoothstep(.0,.0045,abs(p.y-rsMouth.y)));'+#10+
    ' float red=clamp(1.75*(c.r-c.g),0.,1.);'+#10+
    ' vec3 lipTone=vec3(dot(c.rgb,vec3(.48,.37,.15)));'+#10+
    ' c.rgb=mix(c.rgb,lipTone,m*red*.21)*(1.-m*wet*.184);'+#10+
    ' // Soft cheek and perioral variation persists as pore detail recedes.'+#10+
    ' // Retain pigment in the lip and a cool, finer lower-lid margin.'+#10+
    ' float below=lid.y+.0083-.0017*rsSquare(lid.x/.014);'+#10+
    ' float socket=rsSkinPleat(below,.0047)*weight;'+#10+
    ' float soft=rsSkinPleat(below,.00108)*weight*(1.-smoothstep(.0012,.0038,facePx));'+#10+
    ' float cheekSide=smoothstep(.023,.055,abs(p.x))*rsBand(p.y-eyeY,-.092,-.069,-.041,-.015);'+#10+
    ' float jaw=rsBand(p.y-rsMouth.y,-.086,-.043,.010,.030)*smoothstep(.02,.062,p.z);'+#10+
    ' c.rgb*=vec3(1.)+vec3(.063,.078,.082)*rsComplexion'+#10+
    '  +vec3(.156,.18,.186)*rsLipLines+vec3(.019,-.041,-.029)*rsLip'+#10+
    '  -vec3(.124,.226,.194)*socket-vec3(.087,.137,.127)*soft'+#10+
    '  +vec3(.076,-.049,-.059)*cheekSide-vec3(.093,.068,.036)*jaw*(1.-rsLip);'+#10+
    ' // Outside the canthi the analytic lid arc is flat. Fade both relief'+#10+
    ' // and tint before its tangent can continue across the nose.'+#10+
    ' float lidSpan=1.-smoothstep(.0096,.0139,abs(lid.x));'+#10+
    ' float lidShade=1.-.28*rsFurrow(lid.y-rsLidMargins(lid).y+.00065,.00091)*weight*lidSpan;'+#10+
    ' c.rgb*=lidShade;'+#10+
    ' rsOrbit=weight;rsFilm=max(bridge,max(.58*cheek,max(rsLip,.64*smoothstep(.017,.041,p.y-eyeY)*smoothstep(.046,.066,p.z))));'+#10+
    ' // Perfusion and surface moisture affect different regions. Colour stays'+#10+
    ' // under the moving highlight, the reflection follows the camera.'+#10+
    ' float forehead=rsBand(p.y-eyeY,.016,.034,.063,.085)*smoothstep(.040,.068,p.z);'+#10+
    ' float ridge=bridge*(1.-.52*cheek);'+#10+
    ' float rush=clamp(.93*cheek+.67*rsThin+.61*ridge+.33*forehead,0.,1.);'+#10+
    ' float activity=max(rsExertion,smoothstep(.087,.44,rsFace.w)*.82);'+#10+
    ' float glisten=clamp(.86*forehead+.78*ridge+.46*cheek+.11,0.,1.);'+#10+
    ' float patches=clamp(.79+.49*rsBlush+.23*rsGrain,.28,1.);'+#10+
    ' rsMoist=activity*glisten*patches*(1.-weight)*(1.-rsLip);'+#10+
    ' c.rgb*=vec3(1.)+vec3(.205,-.128,-.129)*rush*activity+vec3(.087,-.098,-.091)*rsThin+vec3(.059,-.070,-.066)*ridge;'+#10+
    ' c.rgb*=vec3(1.)-rsSoftFold*vec3(.126,.172,.181);'+#10+
    ' float lashes=1.-smoothstep(.0012,.0038,abs(lid.y-rsLidMargins(lid).x));lashes*=lidSpan;'+#10+
    ' float tone=clamp(dot(c.rgb,vec3(.36,.52,.12))/.55,.26,1.14);'+#10+
    ' c.rgb=mix(c.rgb,skin*vec3(1.,.90,.84)*(.63+.37*tone),weight*(.53-.23*lashes));'+#10+
    ' float lowerRim=rsFurrow(lid.y-rsLidMargins(lid).y+.00055,.00094)*weight*lidSpan;'+#10+
    ' float lidCover=smoothstep(.0008,.005,lid.y)*(1.-smoothstep(.008,.015,lid.y))*weight;'+#10+
    ' c.rgb*=vec3(1.)-vec3(.127,.36,.33)*lowerRim-vec3(.085,.116,.133)*lidCover;'+#10+
    ' rsFilm=max(rsFilm,lowerRim*.89);'+#10+
    ' float x=lid.x*sign(p.x);float lineY=.00418+.000084*x*1000.-rsSquare((x-.0019)/.012)*.00372;'+#10+
    ' float edge=rsFurrow(lid.y-lineY,.00057)*rsBand(x,-.011,-.006,.010,.013)*weight;'+#10+
    ' c.rgb=mix(c.rgb,c.rgb*vec3(.22,.15,.13),edge*.79);'+#10+
    ' float lashY=.00432-.00385*rsSquare((x-.0016)/.012)+.000079*x*1000.;'+#10+
    ' float lashRoot=rsFurrow(lid.y-lashY,.00124)*rsBand(x,-.0118,-.0081,.0097,.013)*weight;'+#10+
    ' c.rgb*=vec3(1.)-vec3(.72,.79,.80)*lashRoot;'+#10+
    // Corner of the eye, upper fold and cheeks use the measured surface
    // of each head. Preserve the pores in the underlying scan.
    ' float arc=rsFurrow(lid.y-lineY-.0044,.00103)*rsBand(x,-.014,-.008,.009,.018)*weight;'+#10+
    ' c.rgb*=vec3(1.)-vec3(.224,.286,.302)*arc;'+#10+
    // The lower eyelid and the mouth corner rise together. Add a soft
    // fold on the outside of each cheek only as that motion builds.
    ' float joy=smoothstep(.097,.82,rsFace.y)*(1.-smoothstep(.0012,.0038,facePx));'+#10+
    ' float outer=rsBand(x,.010,.014,.025,.030);'+#10+
    ' float crinkle=rsFurrow(lid.y+.0022+.23*(x-.013),.00062)*outer;'+#10+
    ' crinkle+=.67*rsFurrow(lid.y+.0047+.59*(x-.011),.00067)*outer;'+#10+
    ' float my=p.y-rsMouth.y;float crease=u-.0285+.34*my+7.2*my*my;'+#10+
    ' float fold=rsFurrow(crease,.00155)*rsBand(my,-.009,-.001,.014,.022);'+#10+
    ' float facet=rsFurrow(crease-.0037,.0031)*rsBand(my,-.007,.0,.013,.024);'+#10+
    ' float smile=joy*smoothstep(.032,.068,p.z);'+#10+
    ' c.rgb*=vec3(1.)+smile*(.14*facet-vec3(.215,.261,.29)*(.84*fold+crinkle));'+#10+
    ' c.rgb*=vec3(1.)+(vec3(.086,.004,-.016)+vec3(.076,-.035,-.028)*joy)*cheek;'+#10+
    ' c.rgb*=vec3(1.)+vec3(.101,.044,.017)*smoothstep(1.532,1.606,p.y);'+#10+
    ' c.rgb=mix(c.rgb,skin*vec3(.116,.083,.061),brow*clamp(rsBrow.w+.224+.46*strand,.04,.995));'+#10+
    '#ifdef RIDER_PORTRAIT_SHAPE'+#10+
    ' rsBeardShade(c.rgb,p,my,facePx,false);'+#10+
    '#endif'+#10+
    // The head and exposed torso meet in the lower 4 cm of the neck.
    // Convert scanned albedo to the body reference and blend out only the
    // scan here. Both meshes receive the same user dye and scattering.
    ' vec3 collar=vec3(.56,.355,.255)*(vec3(1.)+vec3(.034,.059,.067)*rsBlush+vec3(.041,.045,.051)*rsGrain);'+#10+
    ' c.rgb=mix(collar,c.rgb*vec3(.56,.355,.255)/vec3(.75,.42,.28),smoothstep(1.490,1.557,p.y)); }'+#10+
    ' if(rsPortrait>0.5 && rsFaceValid>0.5 && rsGeometricEyes>0.5 && rsCleanPortrait<0.5){'+#10+
    ' vec3 q=rsEyeOffset();float lid=(1.0-smoothstep(0.94,1.22,length(q.xy/vec2(0.019,0.014))))*(1.0-smoothstep(0.016,0.025,abs(q.z)));'+#10+
    ' vec3 skin=rsPosition.x<0.0?rsSkinL:rsSkinR;skin*=0.97+0.03*rsPores;'+#10+
    ' c.rgb=mix(c.rgb,skin,lid);vec2 margin=rsLidMargins(q);float span=1.0-smoothstep(0.0122,0.0134,abs(q.x));'+#10+
    ' float lash=rsFurrow(q.y-margin.x,0.00025)*span*lid;float wet=rsFurrow(q.y-margin.y,0.00032)*span*lid;'+#10+
    ' c.rgb=mix(c.rgb,vec3(0.030,0.016,0.011),lash*0.72);c.rgb=mix(c.rgb,skin*vec3(0.87,0.64,0.62),wet*0.65); }'+#10+
    ' if(rsPortrait>0.5 && rsFaceValid>0.5 && rsGeometricEyes<0.5){'+#10+
    ' vec3 q=rsEyeOffset();float area=rsEyeArea(q);'+#10+
    ' vec2 gaze=rsFace.yz;float r=length(q.xy-gaze)/0.0055;float fw=max(fwidth(r),0.03);'+#10+
    ' vec3 iris=rsPosition.x<0.0?rsIrisL:rsIrisR;float a=atan(q.y-gaze.y,q.x-gaze.x);'+#10+
    ' iris*=0.72+0.18*sin(a*37.0+r*13.0)*exp2(-4.0*fwidth(a*37.0)*fwidth(a*37.0));'+#10+
    ' iris=mix(iris*0.20,iris,1.0-smoothstep(0.85,1.0,r));'+#10+
    ' iris=mix(vec3(0.004),iris,smoothstep(0.35-fw,0.35+fw,r));'+#10+
    ' vec3 eye=mix(iris,vec3(0.37,0.35,0.33),smoothstep(1.0-fw,1.0+fw,r));'+#10+
    ' eye*=1.0-0.32*smoothstep(0.0,0.005,q.y);'+#10+
    ' eye=mix(c.rgb,eye,0.22*(1.0-smoothstep(0.75,1.05,r)));'+#10+
    ' vec3 skin=rsPosition.x<0.0?rsSkinL:rsSkinR;'+#10+
    ' float crease=exp(-rsSquare((q.y+0.0030-0.003*rsSquare(q.x/0.018))/0.00038));skin*=1.0-0.24*crease*rsFace.x;'+#10+
    ' float curve=clamp(rsSquare(q.x/0.014),0.0,1.0);'+#10+
    ' float tensionLid=rsFurrow(q.y-(0.0065-rsFace.w*(0.0040+0.0020*curve))-0.0008,0.0018);'+#10+
    ' skin*=1.0-(0.16+0.14*tensionLid)*rsFace.w*(1.0-rsFace.x);'+#10+
    ' float openFraction=area>0.001?rsEye/area:0.0;'+#10+
    ' c.rgb=mix(c.rgb,mix(skin,eye,openFraction),area);'+#10+
    ' vec3 m=rsPosition-rsMouth;float mw=max(1.0-rsSquare(m.x/0.030),0.0);'+#10+
    ' float gap=(0.0002+0.0026*riderSurfaceAmount)*mw;float edge=max(fwidth(m.y),0.00015);'+#10+
    ' float cavity=(1.0-smoothstep(gap-edge,gap+edge,abs(m.y+0.0005)))*smoothstep(0.035,0.065,rsPosition.z)*mw*rsFaceValid*rsPortrait;'+#10+
    ' cavity*=smoothstep(0.08,0.30,riderSurfaceAmount);c.rgb=mix(c.rgb,vec3(0.018,0.006,0.006),cavity); }'+#10+
    ' rsApplySkinTone(c);'+#10+
    '#ifdef RIDER_FINGERTIPS'+#10+
    ' c.rgb*=vec3(1.)+vec3(.067,-.039,-.055)*rsFlex-vec3(.21,.235,.222)*rsFolds-vec3(.092,.13,.14)*rsCuticle;'+#10+
    ' vec3 keratin=c.rgb*vec3(1.025,.904,.959)+vec3(.104,.074,.072);'+#10+
    ' keratin+=vec3(.188,.2,.17)*(rsRim+.58*rsLunula);'+#10+
    ' c.rgb=mix(c.rgb,keratin,rsPlate);'+#10+
    ' rsFilm=max(rsFilm,rsPlate*.94);'+#10+
    '#else'+#10+
    ' float nail=smoothstep(.15,.80,-rsSkinMark)*(1.-rsPortrait);'+#10+
    ' c.rgb=mix(c.rgb,c.rgb*vec3(1.05,.86,.92)+vec3(.105,.066,.059),nail);'+#10+
    '#endif'+#10+
    // A ribbon is often thinner than a pixel. Use a coverage-weighted
    // lid colour towards the tip, with sparser hairs on the lower lid.
    ' if(rsSkinMark< -1.5){'+#10+
    ' float t=clamp((-rsSkinMark-2.12)/.88,0.,1.);vec3 q=rsEyeOffset();'+#10+
    ' float top=smoothstep(-.001,.001,q.y);'+#10+
    ' float coverage=(.18+.41*top)*(1.-.69*t);'+#10+
    ' vec3 rim=(rsSkinL+rsSkinR)*.5*mix(vec3(.71,.65,.60),vec3(.63,.51,.428),top);'+#10+
    ' c.rgb=mix(rim,vec3(.019,.011,.007),coverage);}'+#10+
    ' if(rsWinterKit>0.){'+#10+
    '   float arm=step(1.09,rsPosition.y); float s=mix(rsPosition.y,abs(rsPosition.x),arm);'+#10+
    '   float hem=s-mix(.337,.622,arm); float aa=clamp(fwidth(s),.00065,.035);'+#10+
    '   float cuff=1.-smoothstep(.013,.019+aa,abs(hem));'+#10+
    '   float tape=(1.-smoothstep(.001,.004+aa,abs(hem)))*min(1.,.005/aa);'+#10+
    '   float knit=1.+.07*rsGrain+.045*rsBlush+.065*rsJointTone;'+#10+
    '   float join=mix(rsPosition.z+0.049,rsPosition.y-1.365,arm);'+#10+
    '   float seam=1.-smoothstep(.0012,.0038+aa,abs(join));'+#10+
    '   float overlap=mix(1.-smoothstep(.262,.298,rsPosition.y),smoothstep(.636,.674,s),arm);'+#10+
    '   vec3 cloth=mix(vec3(.024,.031,.044),vec3(.030,.038,.054),arm);'+#10+
    '   cloth*=knit*(1.-.32*cuff+.13*seam-.20*overlap);'+#10+
    '   cloth+=tape*vec3(.10,.125,.14);'+#10+
    '   c.rgb=mix(c.rgb,cloth,rsThermal);'+#10+
    ' }'+#10+
    ' rsAlbedo=c.rgb;'+#10+
    '}'+#10+
    // Model a thin film on exposed skin under direct light. The broad sky
    // reflection stays energy-limited, including at a grazing angle.
    'void PLUG_material_metallic_roughness(inout float m,inout float r){'+#10+
    ' m=0.;r=mix(max(.326,mix(.54,.55,rsPortrait)+.037*rsBlush+.044*rsGrain-.112*rsFilm-.121*rsMoist),.22,rsEye);r=mix(r,.86,rsThermal);}'+#10+
    'void PLUG_physical_light_surface(inout vec3 diff,inout vec3 spec,const vec3 L,const vec3 N,const vec3 V){'+#10+
    ' float scale=smoothstep(.105,.43,dot(rsSmoothNormal,L))*(mix(.59,.54,rsPortrait)+.20*rsFilm+.26*rsMoist);'+#10+
    ' spec=mix(min(spec,vec3(.062+.066*rsFilm+.074*rsMoist))*scale,spec,rsEye)*step(-1.5,rsSkinMark)*(1.-.72*rsThermal);}'+#10+
    // Diffuse bounce from the cheek under the brow and from the ground
    // below the chin. Apply before indirect occlusion and daylight scaling.
    'void PLUG_rider_environment_surface(inout vec3 d,inout vec3 s,const vec3 base,const vec3 N,const vec3 V,const vec3 sky){'+#10+
    '#if defined(RIDER_PORTRAIT_SHAPE) || defined(RIDER_ANIME_BODY)'+#10+
    ' raSky=clamp((sky.g-.5225)/.3375,-1.,1.);'+#10+
    '#endif'+#10+
    ' float skin=(1.-rsThermal)*step(-1.5,rsSkinMark)*(1.-rsEye);'+#10+
    ' vec3 bounce=vec3(.100,.076,.057)+max(vec3(.56,.51,.45)-sky,vec3(0.))*(.29+.65*rsOrbit);'+#10+
    // Diffuse tissue scatter also raises the shadow floor on deep
    // pigmentation without returning a grey dielectric reflection.
    ' float pigment=1.-smoothstep(.06,.32,dot(base,vec3(.28,.62,.10)));'+#10+
    ' bounce+=vec3(.18,.16,.110)*pigment;'+#10+
    ' float head=rsPortrait*smoothstep(1.49,1.557,rsPosition.y);'+#10+
    '#ifdef RIDER_PORTRAIT_SHAPE'+#10+
    ' if(rsAnimeFace>.5)head=0.;'+#10+
    '#endif'+#10+
    ' bounce+=head*vec3(.110,.090,.061);d+=base*bounce*(skin/3.14159265);'+#10+
    ' s=s*rsEye+min(s*(.46+.33*rsMoist),vec3(.006+.006*rsMoist))*(skin*(1.-.61*rsOrbit));}'+#10+
    // CGE calls material_occlusion after all luminous contributions.
    // Apply posterior compression once. A second directed-light loss
    // on the same vertices made the contact read as a black slit.
    'void PLUG_material_occlusion(inout vec4 light){'+#10+
    ' light.rgb*=1.-vec3(.62,.705,.75)*max(0.,rsSkinMark);'+#10+
    '}'+#10+
    'void PLUG_rider_shadow_diffusion(inout float pixels){'+#10+
    ' pixels=rsTissueSpan*(1.-rsThermal)*(1.-rsEye)*step(-.01,rsSkinMark);'+#10+
    '}'+#10+
    'void PLUG_physical_light_contribution(inout vec3 light,const vec3 L,const vec3 N,const vec3 V){'+#10+
    ' float nl=dot(rsSmoothNormal,L);vec2 uv=vec2(nl*0.5+0.5,rsCurvature/200.0);'+#10+
    ' uv=uv*vec2(127.0/128.0,31.0/32.0)+vec2(0.5/128.0,0.5/32.0);'+#10+
    ' vec3 integrated=texture2D(rsDiffusion,uv).rgb;'+#10+
    // Replace part of the Lambert lobe; do not add an unrelated red glow.
    // Shadow attenuation is still applied by the enclosing light code.
    ' light+=rsAlbedo*(1.-rsThermal)*(1.0-rsEye)*0.80*(integrated-vec3(max(nl,0.0)))/3.14159265;'+#10+
    ' light+=rsAlbedo*(1.-rsThermal)*vec3(1.0,0.38,0.21)*(rsThin*0.12*pow(max(-nl,0.0),2.0))/3.14159265;'+#10+
    '}';
{ Cornea and oral cavity follow the same deformation as the head.
  Set it up once, before the mesh enters the pose cache. }
function TRiderSkin.PortraitPart(Eff:TEffectNode;Geo:TAbstractComposedGeometryNode):String;
var Coord:TCoordinateNode;Morph:TFloatVertexAttributeNode;I:Integer;P:TVector3;
begin
  Result:='';BindLook(Eff);
  if FFaceValid and FGeometricEyes and (Geo.Coord is TCoordinateNode)then begin
    Coord:=TCoordinateNode(Geo.Coord);
    Morph:=AddRiderSurfaceAttribute(Geo);
    if Morph.FdValue.Count=0 then
      for I:=0 to Coord.FdPoint.Count-1 do begin
        P:=Coord.FdPoint.Items[I]*FScale;
        AddPortraitDelta(Morph,P,FEyes[Ord(P.X>=0)],FMouth,FScale);
      end;
    BindAnimePortrait(Eff);Result:=PortraitShapePrefix+RiderSurfaceMotionVS;
  end else Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsAnimeFace',0));
end;

procedure TRiderSkin.VisitEye(Sh:TShapeNode);
var Geo:TAbstractComposedGeometryNode;UV:TX3DNode;Tex:TTextureCoordinateNode;
  Attr:TFloatVertexAttributeNode;App:TAppearanceNode;Eff:TEffectNode;V,F:TEffectPartNode;I:Integer;
  Prefix:String;
begin
  if not(Sh.Geometry is TAbstractComposedGeometryNode)then Exit;
  App:=TAppearanceNode(Sh.Appearance);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='RiderEyeSurface'then Exit;
  Geo:=TAbstractComposedGeometryNode(Sh.Geometry);UV:=Geo.TexCoord;
  if(UV is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(UV).FdTexCoord.Count>0)then UV:=TMultiTextureCoordinateNode(UV).FdTexCoord[0];
  if not(UV is TTextureCoordinateNode)then Exit;Tex:=TTextureCoordinateNode(UV);
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='riderEyeUV';Attr.NumComponents:=2;
  for I:=0 to Tex.FdPoint.Count-1 do begin Attr.FdValue.Items.Add(Tex.FdPoint.Items[I].X);Attr.FdValue.Items.Add(Tex.FdPoint.Items[I].Y) end;
  Geo.FdAttrib.Add(Attr);App:=TAppearanceNode(Sh.Appearance);
  Eff:=TEffectNode.Create('RiderEyeSurface');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  SetLength(FIrisFields,Length(FIrisFields)+1);
  FIrisFields[High(FIrisFields)]:=TSFVec3f.Create(Eff,True,'reIris',(FIris[0]+FIris[1])*0.5);
  Eff.AddCustomField(FIrisFields[High(FIrisFields)]);
  Prefix:=PortraitPart(Eff,Geo);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=Prefix+EyeVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=EyeFS+PortraitDetailSurfaceFS;
  Eff.SetParts([V,F]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;
procedure TRiderSkin.VisitOral(Sh:TShapeNode);
var Geo:TAbstractComposedGeometryNode;Colors:TColorRGBANode;Coord:TCoordinateNode;
  Attr:TFloatVertexAttributeNode;App:TAppearanceNode;Eff:TEffectNode;V,F:TEffectPartNode;
  I:Integer;C:TVector4;Prefix:String;
  Morph:TFloatVertexAttributeNode;MouthField:TSFFloat;
const
  { 4 rings with 8 vertices and 2 centre vertices per crown. }
  CrownVertices=34;
  JawVertices=CrownVertices*12+112;
  procedure JoinCrown(const Vertex:Integer);
  var Local,Center:Integer;D,X2,Arch:Single;
  begin
    Local:=Vertex mod JawVertices;
    if Local>=CrownVertices*12 then begin
      { The lining shares the portrait offset, but does not widen with
        the crowns. Clear the lip-roll channel computed by PortraitPart. }
      Morph.FdValue.Items[4*Vertex+3]:=0;
      Exit;
    end;
    Center:=Vertex-Local mod CrownVertices+CrownVertices-2;
    D:=Coord.FdPoint.Items[Vertex].X-Coord.FdPoint.Items[Center].X;
    { Natural crowns taper towards their biting edges and were leaving
      gaps all the way to the gum. Widen them along the dental arch.
      The unused fourth channel stores the lateral shift for this pass.
      Use a stronger, separate adjustment in the painted smile. }
    Morph.FdValue.Items[4*Vertex+3]:=0.16*D;
    Morph.FdValue.Items[4*Vertex]:=Morph.FdValue.Items[4*Vertex]+0.32*D;
    { Preserve one continuous painted incisor edge in the middle.
      The rounded tongue rides with the lower jaw. Its centre sits
      slightly ahead of the molars, behind the inner lip. }
    X2:=Sqr(Coord.FdPoint.Items[Vertex].X*FScale);
    Arch:=Max(0.0,1.0-X2/Sqr(0.021));
    if Vertex>=JawVertices then begin
      Morph.FdValue.Items[4*Vertex+1]:=Morph.FdValue.Items[4*Vertex+1]+
        (0.0026-8.3*X2)/FScale;
      Morph.FdValue.Items[4*Vertex+2]:=Morph.FdValue.Items[4*Vertex+2]+0.0017*Arch/FScale;
    end else
      Morph.FdValue.Items[4*Vertex+1]:=Morph.FdValue.Items[4*Vertex+1]+0.00014*Arch/FScale;
  end;
begin
  App:=TAppearanceNode(Sh.Appearance);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='RiderOralSurface'then Exit;
  Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
  if not(Geo.FdColor.Value is TColorRGBANode)or not(Geo.Coord is TCoordinateNode)then Exit;
  Colors:=TColorRGBANode(Geo.FdColor.Value);Coord:=TCoordinateNode(Geo.Coord);
  if Colors.FdColor.Count<>Coord.FdPoint.Count then Exit;
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='riderEnamel';Attr.NumComponents:=4;
  // Crowns and lining already have separate vertices in the one oral mesh.
  // Classify their authored vertex colours once, without another draw call.
  for I:=0 to Colors.FdColor.Count-1 do begin
    C:=Colors.FdColor.Items[I];
    Attr.FdValue.Items.Add(Ord((C.Y>0.70*C.X)and(C.Z>0.55*C.X)));
    Attr.FdValue.Items.Add(Coord.FdPoint.Items[I].X*FScale);
    Attr.FdValue.Items.Add(Coord.FdPoint.Items[I].Y*FScale-FMouth.Y);
    { rebuild_rider_head.oral emits the upper dental arch, then the
      lower one. Classify them at bind time: the overbite overlaps
      by almost 4 mm, so a Y threshold splits both sets of incisors. }
    Attr.FdValue.Items.Add(Ord(I*2>=Colors.FdColor.Count));
  end;
  Geo.FdAttrib.Add(Attr);
  Eff:=TEffectNode.Create('RiderOralSurface');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  { A geometry can be shared by multiple appearances. Adjust only a
    newly populated shape, keeping repeated bindings idempotent. }
  Morph:=nil;
  if FFaceValid and FGeometricEyes and (Coord.FdPoint.Count=2*JawVertices) then begin
    Morph:=AddRiderSurfaceAttribute(Geo);
    if Morph.FdValue.Count<>0 then Morph:=nil;
  end;
  Prefix:=PortraitPart(Eff,Geo);
  if Morph<>nil then
    for I:=0 to Coord.FdPoint.Count-1 do JoinCrown(I);
  if Coord.FdPoint.Count=2*JawVertices then
    Prefix:='#define RIDER_PORTRAIT_ENAMEL'#10+Prefix;
  MouthField:=TSFFloat.Create(Eff,True,'riderSurfaceAmount',0);
  Eff.AddCustomField(MouthField);
  SetLength(FMouthFields,Length(FMouthFields)+1);
  FMouthFields[High(FMouthFields)]:=MouthField;
  Prefix:='attribute vec4 riderEnamel;'#10+Prefix;
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=Prefix+OralVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=OralFS+PortraitDetailSurfaceFS;
  Eff.SetParts([V,F]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;
procedure TRiderSkin.FindNails(Node:TX3DNode);
var Sh:TShapeNode;
begin
  Sh:=TShapeNode(Node);
  if (Sh.Geometry is TIndexedTriangleSetNode) and (Sh.Appearance<>nil) and
    (Sh.Appearance.Material is TPhysicalMaterialNode) and
    (Pos('natural nail',LowerCase(Sh.Appearance.X3DName+' '+Sh.Appearance.Material.X3DName))>0)then
    AppendNailBeds(FNailBeds,TIndexedTriangleSetNode(Sh.Geometry));
end;

procedure TRiderSkin.FindFingerJoints(Node:TX3DNode);
begin
  LocateFingerJoints(FNailBeds,TSkinNode(Node));
end;

procedure TRiderSkin.SeparateFingerSurface(Node:TX3DNode);
var Sh:TShapeNode;Original,Digits:TAppearanceNode;I:Integer;
begin
  { The GLB reuses the same appearance on arms, legs and hands.
    Separate its effect list before adding any skin program. All body
    parameters, deformation effects and material data remain shared. }
  Sh:=TShapeNode(Node);
  if (Pos('hands',LowerCase(Sh.X3DName))=0) or
    not (Sh.Appearance is TAppearanceNode) or
    not (Sh.Appearance.Material is TPhysicalMaterialNode) then Exit;
  Original:=TAppearanceNode(Sh.Appearance);
  if (Pos('RiderDigitSkin_',Original.X3DName)=1) or
    (Pos('warm neutral',LowerCase(Original.X3DName+' '+Original.Material.X3DName))=0)then Exit;
  FFingerTone:=TPhysicalMaterialNode(Original.Material).BaseColor;
  Digits:=TAppearanceNode.Create('RiderDigitSkin_'+Original.X3DName);
  Digits.Material:=Original.Material;
  for I:=0 to Original.FdEffects.Count-1 do Digits.FdEffects.Add(Original.FdEffects[I]);
  Sh.Appearance:=Digits;
end;

{ One resting occlusion weight per vertex in the skin mark already used
  for cavities. Positions are in the same 1.8 m space as rsJointRelief. }
function PosteriorKneeWeight(const P:TVector3):Single;
  function Ease(const X:Single):Single;inline;
  var T:Single;
  begin T:=EnsureRange(X,0.0,1.0);Result:=T*T*(3.0-2.0*T) end;
var Rear,Span:Single;
begin
  if (P.Y<0.364) or (P.Y>0.67) or (P.Z> -0.035) then Exit(0);
  Rear:=Ease((-P.Z-0.035)/0.052);
  Span:=Abs(P.Y-0.522);
  Result:=Rear*(0.39*Ease((0.145-Span)/0.107)+0.29*Ease((0.061-Span)/0.055));
end;

procedure TRiderSkin.Visit(Node:TX3DNode);
var Sh:TShapeNode;App:TAppearanceNode;Mat:TPhysicalMaterialNode;
  Geo:TAbstractComposedGeometryNode;Coord:TCoordinateNode;Attr:TFloatVertexAttributeNode;
  Eff:TEffectNode;V,F:TEffectPartNode;Nm:String;P,Delta:TVector3;I:Integer;Portrait:Boolean;FaceField:TSFVec4f;
  Morph:TFloatVertexAttributeNode;MouthField:TSFFloat;Weight:Single;
  DiffusionField,LimbTextureField:TSFNode;LimbField:TSFVec2f;
  NailFrame:TFloatVertexAttributeNode; FingerCoord,Dorsal:TVector3;Normals:TNormalNode; EffectName,Prefix:string;
  SkinUV:TX3DNode;SkinTex:TTextureCoordinateNode;Mark:Single;TexP:TVector2;BareHands,NailPanel,Digit,KneeFold:Boolean;
begin
  Sh:=TShapeNode(Node);
  if not(Sh.Appearance is TAppearanceNode)or not(Sh.Appearance.Material is TPhysicalMaterialNode)
    or not(Sh.Geometry is TAbstractComposedGeometryNode)then Exit;
  App:=TAppearanceNode(Sh.Appearance);Mat:=TPhysicalMaterialNode(App.Material);
  Nm:=LowerCase(App.X3DName+' '+Mat.X3DName);
  if(Pos('mouth',Nm)>0)and(Pos('enamel',Nm)>0)then begin VisitOral(Sh);Exit end;
  if(Pos('eye_surface',Nm)>0)or(Pos('eye surface',Nm)>0)then begin VisitEye(Sh);Exit end;
  Portrait:=Pos('portrait',Nm)>0;
  if Pos('anatomicalportrait',Nm)>0 then FAnatomicalPortrait:=True;
  NailPanel:=Pos('natural nail',Nm)>0;
  if not Portrait and not NailPanel and(Pos('skin -',Nm)=0)and(Pos('part_skin',Nm)=0)then Exit;
  Digit:=NailPanel or (Pos('RiderDigitSkin_',App.X3DName)=1);
  if NailPanel then Mat.BaseColor:=FFingerTone;
  Geo:=TAbstractComposedGeometryNode(Sh.Geometry);if not(Geo.Coord is TCoordinateNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);Attr:=nil;
  BareHands:=Pos('wardrobe hands',Nm)>0;
  Digit:=Digit and not BareHands and (Length(FNailBeds)>0);
  { Wardrobe hands can have a separate nail mask without a digit frame.
    Their negative marks must never be replaced or scaled by knee flexion. }
  KneeFold:=FCyclingKit and not (Portrait or Digit or BareHands or NailPanel);
  for I:=0 to Geo.FdAttrib.Count-1 do
    if(Geo.FdAttrib[I]is TFloatVertexAttributeNode)and
      (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField='riderSkinRest')then Attr:=TFloatVertexAttributeNode(Geo.FdAttrib[I]);
  if Attr=nil then begin
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='riderSkinRest';Attr.NumComponents:=4;
    NailFrame:=nil;Normals:=nil;
    if Digit then begin
      NailFrame:=TFloatVertexAttributeNode.Create;
      NailFrame.NameField:='riderNailFrame';NailFrame.NumComponents:=4;
      Geo.FdAttrib.Add(NailFrame);
      if (Geo.Normal is TNormalNode) and
         (TNormalNode(Geo.Normal).FdVector.Count=Coord.FdPoint.Count) then
        Normals:=TNormalNode(Geo.Normal);
    end;
    SkinUV:=Geo.TexCoord;SkinTex:=nil;
    if(SkinUV is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(SkinUV).FdTexCoord.Count>0)then
      SkinUV:=TMultiTextureCoordinateNode(SkinUV).FdTexCoord[0];
    if SkinUV is TTextureCoordinateNode then SkinTex:=TTextureCoordinateNode(SkinUV);
    for I:=0 to Coord.FdPoint.Count-1 do begin
      P:=Coord.FdPoint.Items[I]*FScale;
      Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
      Mark:=0;
      if (SkinTex<>nil) and (I<SkinTex.FdPoint.Count) then begin
        TexP:=SkinTex.FdPoint.Items[I];
        if BareHands then Mark:=-EnsureRange(TexP.X,0.0,1.0)
        { U=2..3 on the separate close-up lash strips, from root to tip.
          They use the existing material and cached pose of the portrait. }
        else if Portrait and (TexP.X>=2.0) then Mark:=-TexP.X
        else if (Pos('anatomicalportrait',Nm)>0) and (TexP.X>0.75) and
          (TexP.X<0.93) and ((TexP.Y<0.14) or (TexP.Y>0.86)) then Mark:=1;
      end;
      if KneeFold then Mark:=PosteriorKneeWeight(P);
      if Digit then begin
        FingerCoord:=NailCoordinates(FNailBeds,Coord.FdPoint.Items[I]);
      { Fingertips reserve the middle of (-1.5,0), between lash strips
        and positive cavity occlusion. Reuse the same vec4 vertex slot. }
      Mark:=-0.80+0.45*FingerJointCoordinate(FNailBeds,Coord.FdPoint.Items[I]);
        NailFrame.FdValue.Items.Add(FingerCoord.X);
        NailFrame.FdValue.Items.Add(FingerCoord.Y);
        NailFrame.FdValue.Items.Add(FingerCoord.Z);
      { A triangle normal changes abruptly across a joint. Interpolate
        dorsal weight from smooth rest normals instead. }
      if Normals<>nil then begin
        Dorsal:=Vector3(0.50*Sign(P.X),0.11,-0.86);
        NailFrame.FdValue.Items.Add(TVector3.DotProduct(Normals.FdVector.Items[I],Dorsal));
      end else NailFrame.FdValue.Items.Add(0.0);
      end else if NailPanel then Mark:=-0.80;
      Attr.FdValue.Items.Add(Mark);
    end;
    Geo.FdAttrib.Add(Attr);
  end;
  Mat.Metallic:=0;Mat.Roughness:=1;Mat.MetallicRoughnessTexture:=nil;
  Morph:=AddRiderSurfaceAttribute(Geo);
  { Upper and lower lip loops meet at the same height in the closed
    mouth. Only the lower rim faces upwards. Carry this distinction in
    the existing signed roll channel. No new vertex stream is needed. }
  Normals:=nil;
  if Portrait and (Geo.Normal is TNormalNode) and
     (TNormalNode(Geo.Normal).FdVector.Count=Coord.FdPoint.Count) then
    Normals:=TNormalNode(Geo.Normal);
  if Morph.FdValue.Count=0 then for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I]*FScale;Delta:=TVector3.Zero;
    if Portrait and FFaceValid and FGeometricEyes then begin
      AddPortraitDelta(Morph,P,FEyes[Ord(P.X>=0)],FMouth,FScale,
        Attr.FdValue.Items[4*I+3]< -1.5);
      if (Normals<>nil) and (P.Y<FMouth.Y+0.005) and
         (Normals.FdVector.Items[I].Y>0.33) then
        Morph.FdValue.Items[4*I+3]:=Abs(Morph.FdValue.Items[4*I+3]);
      Continue;
    end;
    if Portrait and FFaceValid and not FGeometricFace then begin
      Weight:=(1-EnsureRange((P.Y-FMouth.Y+0.004)/0.007,0,1))*
        EnsureRange((P.Y-FMouth.Y+0.09)/0.05,0,1)*
        (1-EnsureRange((Abs(P.X)-0.035)/0.035,0,1))*EnsureRange((P.Z-0.015)/0.040,0,1);
      Delta:=Vector3(0,-0.0048,-0.0009)*(Weight/FScale);
    end;
    AddRiderSurfaceDelta(Morph,Delta);
  end;
  EffectName:='RiderSkinSurface';Prefix:='';
  if Digit then begin
    EffectName:='RiderFingertipSurface';
    Prefix:='#define RIDER_FINGERTIPS'+#10;
  end;
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName=EffectName then Exit;
  Eff:=TEffectNode.Create(EffectName);Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  { Keep the existing shared limb program. Hand-only materials use the
    negative half of the mark and do not need an animated uniform. }
  if FCyclingKit and not (Portrait or Digit) then begin
    Prefix:=Prefix+'#define RIDER_KNEE_FOLD'+#10;
    LimbField:=TSFVec2f.Create(Eff,True,'rsKneeLoad',FKneeLoad);
    Eff.AddCustomField(LimbField);
    if KneeFold then begin
      SetLength(FKneeFields,Length(FKneeFields)+1);
      FKneeFields[High(FKneeFields)]:=LimbField;
    end;
  end;
  if FCyclingKit and not Portrait then BindWinterKit(Eff)
  else Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsWinterKit',0));
  DiffusionField:=TSFNode.Create(Eff,True,'rsDiffusion',[TImageTextureNode]);
  if FDiffusionTexture=nil then FDiffusionTexture:=CreateSkinDiffusionTexture;
  DiffusionField.Value:=FDiffusionTexture;Eff.AddCustomField(DiffusionField);
  LimbTextureField:=TSFNode.Create(Eff,True,'rsLimbAtlas',[TImageTextureNode]);
  if FLimbTexture=nil then FLimbTexture:=CreateRiderLimbReliefTexture;
  LimbTextureField.Value:=FLimbTexture;Eff.AddCustomField(LimbTextureField);
  LimbField:=TSFVec2f.Create(Eff,True,'rsLimbRelief',Vector2(FLimbDefinition,0));Eff.AddCustomField(LimbField);
  { The portrait and limbs share the same filtered workload. The packed
    instance layout already carries this pair for both materials. }
  SetLength(FLimbFields,Length(FLimbFields)+1);
  FLimbFields[High(FLimbFields)]:=LimbField;
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsPortrait',Ord(Portrait)));
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsCleanPortrait',Ord(Pos('anatomicalportrait',Nm)>0)));
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsFaceValid',Ord(FFaceValid and Portrait)));
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsGeometricEyes',Ord(FGeometricEyes)));
  MouthField:=TSFFloat.Create(Eff,True,'riderSurfaceAmount',0);Eff.AddCustomField(MouthField);
  if Portrait then begin SetLength(FMouthFields,Length(FMouthFields)+1);FMouthFields[High(FMouthFields)]:=MouthField end;
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsMouth',FMouth));
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rsHeadSurfaceOffset',FHeadSurfaceOffset));
  FaceField:=TSFVec4f.Create(Eff,True,'rsBrow',Vector4(0.6,0.020,1,0.62));Eff.AddCustomField(FaceField);
  if Portrait then begin SetLength(FBrowFields,Length(FBrowFields)+1);FBrowFields[High(FBrowFields)]:=FaceField end;
  FaceField:=TSFVec4f.Create(Eff,True,'rsFace',TVector4.Zero);Eff.AddCustomField(FaceField);
  if Portrait then begin SetLength(FFields,Length(FFields)+1);FFields[High(FFields)]:=FaceField end;
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsEyeL',FEyes[0]));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsEyeR',FEyes[1]));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsSkinL',FEyeSkin[0]));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsSkinR',FEyeSkin[1]));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsIrisL',FIris[0]));
  Eff.AddCustomField(TSFVec3f.Create(Eff,True,'rsIrisR',FIris[1]));
  if Portrait and FFaceValid and FGeometricEyes then begin
    BindAnimePortrait(Eff);BindLook(Eff);Prefix:=Prefix+PortraitLidsPrefix;
    FaceField:=TSFVec4f.Create(Eff,True,'rsBeard',TVector4.Zero);Eff.AddCustomField(FaceField);
    SetLength(FFacialHairFields,Length(FFacialHairFields)+1);FFacialHairFields[High(FFacialHairFields)]:=FaceField;
    FaceField:=TSFVec4f.Create(Eff,True,'raFeatures',Vector4(0.5,0,0,0));
    Eff.AddCustomField(FaceField);
    SetLength(FPortraitFields,Length(FPortraitFields)+1);
    FPortraitFields[High(FPortraitFields)]:=FaceField;
  end else if FFaceValid and FGeometricEyes then begin
    { Match the colour across the interchangeable head and torso. The
      tag is attached to exposed skin only, never to the winter kit. }
    BindAnimePortrait(Eff);BindLook(Eff);
    Prefix:=Prefix+'#define RIDER_ANIME_BODY'+#10;
  end;
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=Prefix+RiderSurfaceMotionVS+SkinVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
  if FFaceValid and FGeometricEyes then
    F.Contents:=Prefix+SkinFS+PortraitSkinSurfaceFS
  else F.Contents:=Prefix+SkinFS+ActorSurfaceFS;
  Eff.SetParts([V,F]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;
procedure ExchangeEyes(var A,B:TVector3);inline;
var Temp:TVector3;
begin Temp:=A;A:=B;B:=Temp end;

constructor TRiderSkin.Create(Root:TX3DNode;Height:Single;const FaceFile:String;GeometricFace:Boolean;GeometricEyes:Boolean;CyclingKit:Boolean);
var Source:TFileStream;Data:TJSONData;Eyes:TJSONArray;I:Integer;
  function Vec(Obj:TJSONData;const Key:String;Linear:Boolean):TVector3;
  var A:TJSONArray;K:Integer;C:Single;
  begin
    A:=TJSONObject(Obj).Arrays[Key];if A.Count<>3 then raise Exception.Create('Invalid face landmark');
    for K:=0 to 2 do begin C:=A.Floats[K];
      if IsNan(C)or IsInfinite(C)then raise Exception.Create('Invalid face coordinate');
      if Linear then begin C:=EnsureRange(C,0,1);if C<=0.04045 then C:=C/12.92 else C:=Power((C+0.055)/1.055,2.4) end;
      Result.Data[K]:=C;
    end;
  end;
begin
  inherited Create;FCyclingKit:=CyclingKit;FGeometricFace:=GeometricFace;FGeometricEyes:=GeometricEyes;FScale:=1.8/Max(Height,0.5);FTime:=Random*5.7;
  FLimbDefinition:=1;FLimbLast:=Vector2(-1,-1);
  if FileExists(FaceFile)then begin
    Data:=nil;Source:=nil;
    try
      try
        Source:=TFileStream.Create(FaceFile,fmOpenRead or fmShareDenyWrite);Data:=GetJSON(Source);
        Eyes:=TJSONObject(Data).Arrays['eyes'];if Eyes.Count<>2 then raise Exception.Create('Invalid eyes');
        FMouth:=Vec(Data,'mouth',False);
        FHeadSurfaceOffset:=TJSONObject(Data).Get('surface_offset_y',0.0);
        for I:=0 to 1 do begin
          FEyes[I]:=Vec(Eyes.Items[I],'center',False);
          FEyeSkin[I]:=Vec(Eyes.Items[I],'skin_rgb',True);FIris[I]:=Vec(Eyes.Items[I],'iris_rgb',True);
        end;
        if FEyes[0].X>FEyes[1].X then begin
          ExchangeEyes(FEyes[0],FEyes[1]);
          ExchangeEyes(FEyeSkin[0],FEyeSkin[1]);
          ExchangeEyes(FIris[0],FIris[1]);
        end;
        FFaceValid:=True;
        CachePortraitMouth(0);
      except on E:Exception do FFaceValid:=False end;
    finally Data.Free;Source.Free end;
  end;
  if Root<>nil then begin
    Root.EnumerateNodes(TShapeNode,@FindNails,False);
    FFingerTone:=RiderSkinReference;
    if Length(FNailBeds)>0 then begin
      Root.EnumerateNodes(TSkinNode,@FindFingerJoints,False);
      Root.EnumerateNodes(TShapeNode,@SeparateFingerSurface,False);
    end;
    Root.EnumerateNodes(TShapeNode,@Visit,False);
    FNailBeds:=nil;
  end;
  Update(0,0);
end;
procedure TRiderSkin.BindLook(Eff:TEffectNode);
var Field:TSFVec4f;
begin
  Field:=TSFVec4f.Create(Eff,True,'raLook',TVector4.Zero);
  Eff.AddCustomField(Field);
  SetLength(FAnimeLookFields,Length(FAnimeLookFields)+1);
  FAnimeLookFields[High(FAnimeLookFields)]:=Field;
end;

function TRiderSkin.PortraitAttachment(const BindPosition:TVector3):TVector4;
var P:TVector3;
begin
  if not (FFaceValid and FGeometricEyes) then Exit(TVector4.Zero);
  P:=BindPosition*FScale;
  Result:=PortraitDelta(P,FEyes[Ord(P.X>=0)],FMouth);
  Result.W:=Abs(Result.W);
end;

procedure TRiderSkin.CachePortraitMouth(Strength:Single);
var Shift:TVector4;
begin
  { Same rest point, portrait shape and raLook.w scale as the lip seam in
    RiderSurfaceMotion. Store the result in author units before head FK. }
  Shift:=PortraitAttachment(FMouth/FScale);
  FPortraitMouthOffset:=Vector3(Shift.X*(1+0.11*Strength),
    Shift.Y*(1+0.285*Strength),Shift.Z*(1+0.145*Strength))/FScale;
end;

function TRiderSkin.MouthBindOffset:TVector3;
begin
  if AnimePortraitsActive then Result:=FPortraitMouthOffset
  else Result:=TVector3.Zero;
end;

procedure TRiderSkin.SetFacialHair(const Value:TVector4);
var I:Integer;
begin
  for I:=0 to High(FFacialHairFields)do FFacialHairFields[I].Send(Value);
end;

procedure TRiderSkin.SetPortrait(const IrisLinear:TVector3;const Brow,AnimeLook:TVector4);
var I:Integer;
begin
  { These values are captured in the actor's initial material block. They
    stay independent of animation time and are never updated by a pose. }
  CachePortraitMouth(AnimeLook.W);
  for I:=0 to High(FAnimeLookFields)do FAnimeLookFields[I].Send(AnimeLook);
  for I:=0 to High(FIrisFields)do FIrisFields[I].Send(IrisLinear);
  for I:=0 to High(FBrowFields)do FBrowFields[I].Send(Brow);
end;

procedure TRiderSkin.SetBodyProfile(const P:TRiderBodyParameters);
var Fat,Muscle,Lean:Single;I:Integer;
begin
  for I:=0 to High(FPortraitFields)do
    FPortraitFields[I].Send(Vector4(P.HeadShape,P.EyeTilt,P.LipFullness,P.JawBreadth));
  RiderBodyShapeWeights(P,Fat,Muscle,Lean);
  { Same composition coefficients as the anatomical mesh. More subcutaneous
    tissue softens relief; sex by itself does not turn muscle detail off. }
  FLimbDefinition:=EnsureRange(1+0.40*Muscle+0.20*Lean-0.68*Max(0,Fat),0.18,1.45);
end;
procedure TRiderSkin.SetKneeFlexion(const LeftCos,RightCos:Single);
  function Pressure(const Cosine:Single):Single;inline;
  var T:Single;
  begin
    { Ease from a relaxed knee to a closed fold at the top of a stroke. }
    T:=EnsureRange((0.87-Cosine)/1.44,0.0,1.0);
    Result:=T*T*(3.0-2.0*T);
  end;
var I:Integer;Value:TVector2;
begin
  if Length(FKneeFields)=0 then Exit;
  Value:=Vector2(Pressure(LeftCos),Pressure(RightCos));
  if (Abs(Value.X-FKneeLoad.X)<0.0005) and (Abs(Value.Y-FKneeLoad.Y)<0.0005) then Exit;
  FKneeLoad:=Value;
  for I:=0 to High(FKneeFields) do FKneeFields[I].Send(Value);
end;

procedure TRiderSkin.Update(Dt,Strain:Single;BreathPhase:Double;BreathLoad:Single;Detail:Single;LimbEffort:Single;Smile,Jaw,FaceBlink,RelaxLips:Single);
var Blink,Gaze,OpenMouth,Exhale,FaceAperture:Single;Value:TVector4;LimbValue:TVector2;I:Integer;
begin
  { Body detail is independent of face visibility. Deformation supplies the
    local flex/twist; effort changes tonus smoothly, without a second pedal
    oscillator that could disagree with the skeletal/soft-tissue solver. }
  if Dt<=0 then FLimbEffort:=EnsureRange(LimbEffort/1.25,0.0,1.0)
  else FLimbEffort:=FLimbEffort+(EnsureRange(LimbEffort/1.25,0.0,1.0)-FLimbEffort)*
    (1-Exp(-EnsureRange(Dt,0.0,0.25)*5));
  LimbValue:=Vector2(FLimbDefinition,FLimbEffort);
  if(Abs(LimbValue.X-FLimbLast.X)>0.0001)or(Abs(LimbValue.Y-FLimbLast.Y)>0.0005)then begin
    for I:=0 to High(FLimbFields)do FLimbFields[I].Send(LimbValue);
    FLimbLast:=LimbValue;
  end;
  FTime:=FTime+EnsureRange(Dt,0.0,0.25);if not FFaceValid then Exit;
  if Detail<=0 then begin
    if FDetailActive then begin
      for I:=0 to High(FFields)do FFields[I].Send(TVector4.Zero);
      for I:=0 to High(FMouthFields)do FMouthFields[I].Send(0);
    end;
    FDetailActive:=False;Exit;
  end;
  FDetailActive:=True;
  if FaceBlink>=0 then Blink:=FaceBlink else Blink:=RiderFaceBlink(FTime)*Detail;
  { Geometric eyes already turn with the rig. The spare gaze components
    now drive cheek creases and the lip roll while cheering. }
  { The anatomical head uses the authored expression fields, not the
    corner joints. Drive the breath correction with the visible jaw
    and strain so a restored or manually reconstructed pose agrees. }
  Exhale:=EnsureRange((Jaw-0.015)/0.415,0.0,1.0)*EnsureRange((Strain-0.13)/0.27,0.0,1.0);
  Exhale:=Exhale*Exhale*(3-2*Exhale);
  FaceAperture:=EnsureRange(Jaw+0.047*Smile,0.0,1.0);
  Jaw:=EnsureRange((Jaw-0.17)/0.31,0.0,1.0);
  { Reuse the same signed component. Positive values roll the upper
    lip during a cheer, 0 to -1 relax the lips and -1 to -2 add heavy
    breathing. Intermediate visibility fades all three together. }
  Value:=Vector4(Blink,Smile*Detail,Jaw*Jaw*(3-2*Jaw)*Max(0,Detail-RelaxLips)-RelaxLips*(1+Exhale),EnsureRange(Strain,0,1));
  if not FGeometricEyes then begin
    Gaze:=Sin(FTime*0.31)*Sin(FTime*0.73);
    Value.Y:=0.0010*Gaze*Detail;
    Value.Z:=0.00035*Sin(FTime*0.43)*Detail;
  end;
  for I:=0 to High(FFields)do FFields[I].Send(Value);
  { On a geometric mouth positive values now give light access to
    the enamel. Negative values remain reserved for relaxed lips. }
  OpenMouth:=EnsureRange(FaceAperture-RelaxLips,0.0,1.0)*Detail-RelaxLips;
  if not FGeometricFace then OpenMouth:=Detail*EnsureRange((BreathLoad-0.20)/1.15,0,1)*(0.68+0.32*(0.5+0.5*Sin(BreathPhase*2*Pi)));
  for I:=0 to High(FMouthFields)do FMouthFields[I].Send(OpenMouth);
end;
procedure TRiderSkin.SetTime(const Value:Double);
begin FTime:=Max(Value,0) end;
procedure ApplyRiderSkin(Root:TX3DNode;Height:Single);
var Skin:TRiderSkin;
begin Skin:=TRiderSkin.Create(Root,Height,'');Skin.Free end;
procedure TRiderSkin.CaptureSimulation(var State:TSkinSimulationState);
begin
  State.Time:=FTime;
  State.LimbEffort:=FLimbEffort;
  State.LimbLast:=FLimbLast;
  State.KneeLoad:=FKneeLoad;
  State.DetailActive:=FDetailActive;
end;

procedure TRiderSkin.RestoreSimulation(const State:TSkinSimulationState;PublishValues:Boolean);
var I:Integer;
begin
  FTime:=State.Time;
  FLimbEffort:=State.LimbEffort;
  FLimbLast:=State.LimbLast;
  FKneeLoad:=State.KneeLoad;
  FDetailActive:=State.DetailActive;
  if PublishValues then begin
    for I:=0 to High(FLimbFields)do FLimbFields[I].Send(FLimbLast);
    for I:=0 to High(FKneeFields)do FKneeFields[I].Send(FKneeLoad);
    if not FDetailActive then begin
      for I:=0 to High(FFields)do FFields[I].Send(TVector4.Zero);
      for I:=0 to High(FMouthFields)do FMouthFields[I].Send(0);
    end;
  end;
end;

finalization
  FreeAndNil(SkinDiffusionImage);

end.
