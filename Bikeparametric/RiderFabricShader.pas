unit RiderFabricShader;
{$mode objfpc}{$H+}
interface
uses RiderShaderSharing, X3DNodes, X3DFields, CastleVectors, CastleImages, RiderGarmentState, RiderGarmentSupport, CharacterRenderView, CastleRenderOptions;
type
  IGarmentAtlas = interface
    ['{6AA56C8A-7ED8-4977-8701-99092D5E31E1}']
    function Image:TRGBAlphaFloatImage;
    function Key:string;
    function Texture(Properties:TTexturePropertiesNode):TImageTextureNode;
  end;
  TGarmentAtlasTexture = class(TImageTextureNode)
  private
    FGeneration:IGarmentAtlas;
    FShared:Boolean;
  public
    procedure UseGeneration(const Value:IGarmentAtlas);
    property Generation:IGarmentAtlas read FGeneration;
    property Shared:Boolean read FShared write FShared;
  end;
  TFabricAtlasView = class(TCharacterRenderView)
  private
    FTexture:TImageTextureNode;
    FGeneration:IGarmentAtlas;
  public
    destructor Destroy;override;
    procedure CapturePose(Source:TObject);override;
    procedure InheritHistory(Previous:TCharacterRenderView);override;
    function RenderValue:TObject;override;
    procedure PrepareRender(const Options:TCastleRenderOptions);override;
  end;
  TFabricSimulationState = record
    Atlas:IGarmentAtlas;
    Garment:TRiderGarmentParameters;
    Recipe:TGarmentRecipe;
    GarmentBlend,HemPull,StartHemPull,AdjustTime:Single;
    AdjustActive,GarmentExplicit:Boolean;
    LastGarment:TVector4;
    Stretch:TGarmentPanelStretch;
  end;

  TRiderFabric = class
  private
    FBreathFields:array of TSFFloat;
    FScale: Single;
    FGarment:TRiderGarmentParameters;
    FGarmentTexture:TGarmentAtlasTexture;
    FConstructionTexture:TImageTextureNode;
    FGarmentFields:array of TSFVec4f;
    FDrapeFields:array of TSFVec4f;
    FRecipe:TGarmentRecipe;
    FAtlas:TRGBAlphaFloatImage; { borrowed from FGarmentTexture }
    FGarmentBlend,FHemPull,FStartHemPull,FAdjustTime:Single;
    FAdjustActive:Boolean;
    FGarmentExplicit:Boolean;
    FLastGarment:TVector4;
    FStretch:TGarmentPanelStretch;
    FStretchValues:TVector4List;
    FStretchFields:array of TMFVec4f;
    FPrintShape:array[0..1] of TShapeNode; { borrowed during construction only }
    FPrinted,FJerseyFront:Boolean;
    procedure UploadGarment(PreviousBlend:Single;Reset:Boolean);
    procedure PublishGarment(Force:Boolean=False);
    procedure AddGarmentFields(Eff:TEffectNode;Enabled:Boolean);
    procedure FindKitLayers(Node:TX3DNode);
    function BindPrints(Eff:TEffectNode):String;
    procedure Visit(Node:TX3DNode);
    procedure RefreshRespiratoryShape(Node:TX3DNode);
  public
    procedure CaptureSimulation(var State:TFabricSimulationState);
    procedure RestoreSimulation(const State:TFabricSimulationState);
    procedure RepublishGarment;
    constructor Create(Root:TX3DNode;Height:Single);
    destructor Destroy;override;
    procedure ConfigureGarment(const Params:TRiderGarmentParameters;Immediate:Boolean=True);
    procedure RecalculateGarment(PullHem:Boolean=True);
    procedure SetBodySeed(Seed:Cardinal);
    function AdjustReach:Single;
    procedure SetPanelStretch(const Value:TGarmentPanelStretch);
    procedure RefreshRespiration(Root:TX3DNode);
    property AtlasTexture:TGarmentAtlasTexture read FGarmentTexture;
    property Garment:TRiderGarmentParameters read FGarment;
    property PanelStretch:TGarmentPanelStretch read FStretch;
    function OwnsBreathField(const Source:TObject):Boolean;
    procedure Update(BreathPhase:Double=0;BreathLoad:Single=0;
      Dt:Single=0);
  end;
{ Attach once, before GPU skinning. Runtime-only material changes. }
procedure ApplyRiderFabric(Root: TX3DNode);

implementation
uses ActorScreenMaterial, SceneDaylight, RenderComplexity, SysUtils, Math, RiderLod, RiderSurfaceMotion,RiderConstructionAtlas,RiderShoeMaterial,
  CharacterTextureIdentity, CastleInternalRenderer;
type
  TGarmentAtlas = class(TInterfacedObject,IGarmentAtlas)
  private
    FPixels:TRGBAlphaFloatImage;
    FKey:string;
    FTexture:TImageTextureNode;
  public
    constructor Create(Pixels:TRGBAlphaFloatImage);
    destructor Destroy;override;
    function Image:TRGBAlphaFloatImage;
    function Key:string;
    function Texture(Properties:TTexturePropertiesNode):TImageTextureNode;
  end;
constructor TGarmentAtlas.Create(Pixels:TRGBAlphaFloatImage);
begin
  inherited Create;FPixels:=Pixels;
  FKey:=CharacterTextureKey('garment-rgba32f-v3',Pixels.Width,Pixels.Height,
    Pixels.RawPixels,Pixels.Size);
end;
destructor TGarmentAtlas.Destroy;
begin
  if FTexture<>nil then begin
    TTextureResources.Unprepare(FTexture);FTexture.KeepExistingEnd;FTexture.FreeIfUnused;
  end;
  FPixels.Free;inherited;
end;
function TGarmentAtlas.Image:TRGBAlphaFloatImage;
begin Result:=FPixels end;
function TGarmentAtlas.Key:string;
begin Result:=FKey end;
procedure TGarmentAtlasTexture.UseGeneration(const Value:IGarmentAtlas);
begin
  if FGeneration=Value then Exit;
  if Value=nil then Exit;
  { Load first: it releases the previous image/cache before its lease ends. }
  if not FShared then LoadFromImage(Value.Image,False,Value.Key);
  FGeneration:=Value;
end;
function TGarmentAtlas.Texture(Properties:TTexturePropertiesNode):TImageTextureNode;
begin
  if FTexture=nil then begin
    FTexture:=TImageTextureNode.Create;FTexture.KeepExistingBegin;
    FTexture.TextureProperties:=Properties;
    FTexture.RepeatS:=True;FTexture.RepeatT:=False;
    FTexture.LoadFromImage(FPixels,False,FKey);
  end;
  Result:=FTexture;
end;
destructor TFabricAtlasView.Destroy;
begin FTexture:=nil;FGeneration:=nil;inherited end;
procedure TFabricAtlasView.CapturePose(Source:TObject);
var S:TGarmentAtlasTexture;
begin
  S:=TGarmentAtlasTexture(Source);
  FGeneration:=S.Generation;
  FTexture:=FGeneration.Texture(S.FdTextureProperties.Value as TTexturePropertiesNode);
end;
function TFabricAtlasView.RenderValue:TObject;
begin Result:=FTexture end;
procedure TFabricAtlasView.InheritHistory(Previous:TCharacterRenderView);
begin
  FGeneration:=TFabricAtlasView(Previous).FGeneration;
  FTexture:=TFabricAtlasView(Previous).FTexture;
end;
procedure TFabricAtlasView.PrepareRender(const Options:TCastleRenderOptions);
begin if FTexture<>nil then TTextureResources.Prepare(Options,FTexture) end;

const
  GarmentCoordinatesGLSL=
    'vec2 rfPanel(vec3 p){'+#10+
    ' vec2 q=vec2(p.x/0.16,(p.z+0.025)/0.11);'+#10+
    ' return vec2(0.5+atan(q.x,q.y)/6.2831853,(p.y-1.0)/0.48);'+#10+
    '}'+#10;
  GarmentStateGLSL=GarmentCoordinatesGLSL+
    'uniform vec4 rfDrape,rfGarment;uniform vec4 rfStretch[9];'+#10+
    'float rfPanelMetric(vec3 p,int offset){'+#10+
    ' vec4 spans=mix(rfStretch[offset],rfStretch[offset+1],smoothstep(1.095,1.22,p.y));'+#10+
    ' spans=mix(spans,rfStretch[offset+2],smoothstep(1.22,1.345,p.y));'+#10+
    ' vec2 q=vec2(p.x/0.16,(p.z+0.025)/0.11);'+#10+
    ' vec4 sides=max(vec4(q.y,q.x,-q.y,-q.x),vec4(0.0));sides*=sides;'+#10+
    ' return dot(spans,sides)/max(dot(q,q),0.01);'+#10+
    '}'+#10+
    'vec3 rfStrain(vec3 p){return vec3(rfPanelMetric(p,0),rfPanelMetric(p,3),rfPanelMetric(p,6));}'+#10+
    'vec2 rfFoldUV(vec3 p){'+#10+
    ' vec2 uv=rfPanel(p);float shear=rfPanelMetric(p,6);'+#10+
    ' uv.x+=clamp(shear,-0.4,0.4)*0.055*sin(uv.y*3.14159265);return uv;'+#10+
    '}'+#10+
    'float rfGain(vec3 p,vec2 crossFold){'+#10+
    ' float lower=1.0-smoothstep(1.13,1.31,p.y);'+#10+
    ' vec2 q=vec2(p.x/0.16,(p.z+0.025)/0.11);float total=max(dot(q,q),0.01);'+#10+
    // A cycling pattern is cut for a bent torso: the back has more material
    // length than the front. Body rest length alone incorrectly pulled even
    // roomy jerseys completely flat. This is rest cut, not a pose gain.
    ' float back=max(-q.y,0.0);float cut=mix(0.020,0.055,lower)*back*back/total+0.012*q.x*q.x/total;'+#10+
    ' float materialLength=1.015+cut+0.045*rfDrape.x+lower*(0.035*rfDrape.y-0.025*rfDrape.z);'+#10+
    ' vec3 strain=rfStrain(p);float across=1.012+0.035*rfDrape.x;'+#10+
    ' vec2 slack=vec2(across-strain.y,materialLength-strain.x);'+#10+
    // Only compression across a fold can sustain that fold. Taking the
    // maximum principal slack kept horizontal folds alive even while the
    // back was stretched, just because the shirt was loose transversely.
    ' crossFold*=inversesqrt(max(dot(crossFold,crossFold),1e-20));'+#10+
    ' float slackAcross=dot(slack,crossFold*crossFold)-strain.z*crossFold.x*crossFold.y;'+#10+
    ' return sqrt(clamp(slackAcross,0.0,0.16)/0.04);'+#10+
    '}'+#10;
  GarmentShapeVS=
    '#define RIDER_GARMENT_SHAPE'+#10+
    'attribute vec3 riderFabricRest;'+#10+
    'uniform sampler2D rfFoldAtlas;'+#10+
    'vec2 rfPanel(vec3 p);'+#10+
    'vec2 rfClothHeights(vec2 uv){'+#10+
    ' vec4 h=texture2D(rfFoldAtlas,vec2(uv.x,clamp(uv.y,0.0,1.0)));'+#10+
    ' return mix(h.xy,h.zw,rfGarment.x);'+#10+
    '}'+#10+
    'void riderGarmentDeform(inout vec3 p,inout vec3 n,mat3 frame){'+#10+
    ' if(rfDrape.w==0.0)return;'+#10+
    ' vec3 rest=riderFabricRest;'+#10+
    ' float lower=(1.0-smoothstep(1.13,1.31,rest.y));'+#10+
    ' float sewn=smoothstep(1.005,1.04,rest.y)*(1.0-smoothstep(1.38,1.455,rest.y));'+#10+
    ' vec2 uv=rfFoldUV(rest);'+#10+
    ' vec2 height=rfClothHeights(uv);'+#10+
    ' vec2 dh=vec2(rfClothHeights(uv+vec2(0.001953125,0)).x-height.x,'+#10+
    '               rfClothHeights(uv+vec2(0,0.0026041667)).x-height.x);'+#10+
    ' vec2 across=dh*vec2(512.0/0.90,384.0/0.48);'+#10+
    ' if(dot(across,across)<1e-16)across=vec2(0,1);'+#10+
    ' float gain=rfGain(rest,across);'+#10+
    ' float broad=height.x*gain;'+#10+
    ' float clearance=0.008*max(rfDrape.x,0.0)*lower*sewn*min(gain,1.0);'+#10+
    ' vec3 supportNormal=n;'+#10+
    ' vec3 outward=normalize(frame*vec3(rest.x/(0.16*0.16),0,(rest.z+0.025)/(0.11*0.11)));'+#10+
    ' p+=outward*((broad+clearance)/rfDrape.w);'+#10+
    ' p-=frame*vec3(0,1,0)*(sewn*lower*(0.010*rfDrape.y+0.006*rfDrape.z)/rfDrape.w);'+#10+
    ' // The broad height changes positions AND normals; fine atlas relief is'+#10+
    ' // reserved for the fragment stage, so neither band is applied twice.'+#10+
    ' dh*=vec2(512.0,384.0/0.48)*gain;'+#10+
    ' vec2 q=vec2(rest.x/0.16,(rest.z+0.025)/0.11);'+#10+
    ' float den=max(dot(q,q),0.05)*6.2831853;'+#10+
    ' vec3 gradient=vec3(dh.x*q.y/(0.16*den),dh.y,-dh.x*q.x/(0.11*den));'+#10+
    ' gradient=frame*gradient;gradient-=supportNormal*dot(supportNormal,gradient);'+#10+
    ' n=normalize(supportNormal-gradient);'+#10+
    '}'+#10;
  FabricVS =
    'attribute vec2 riderFabricUV;' + #10 +
    'attribute vec3 riderFabricMetric;' + #10 + '#ifndef GL_ES' + #10 + 'uniform mat4 castle_ModelViewMatrix;' + #10 + '#endif' + #10 + '' + #10 +
    'varying vec2 rfUV;' + #10 +
    'varying vec3 rfPosition;' + #10 +
    'varying vec3 rfRestMetric;' + #10 +
    'void PLUG_vertex_eye_space(const vec4 v, const vec3 n) {' + #10 +
    '  rfPosition=riderFabricRest;rfUV=riderFabricUV;' + #10 +
    '  rfRestMetric=mat3(castle_ModelViewMatrix)*riderFabricMetric;' + #10 +
    '}';
  FabricFS = GarmentStateGLSL+
    'uniform float rz_complexity;' + #10 +
    'varying vec3 rfPosition;' + #10 +
    'varying vec3 rfRestMetric;' + #10 +
    'varying vec2 rfUV;uniform float rfRegion,rfAnime;' + #10 +
    'uniform vec4 rfProfile; // spacing, height, roughness, weave kind' + #10 +
    'uniform sampler2D rfFoldAtlas,rfConstruction;' + #10 +
    '#ifdef RF_CHEST_PRINT' + #10 +
    'uniform sampler2D rfChestPrint;' + #10 +
    '#endif' + #10 +
    '#ifdef RF_BACK_PRINT' + #10 +
    'uniform sampler2D rfBackPrint;' + #10 +
    '#endif' + #10 +
    'vec3 rfTangent=vec3(0.0);float rfRoughness=0.6;' + #10 +
    'float rfDetail=0.0,rfMeso=0.0,rfBibsPattern=0.0,rfSeam=0.0,rfPanelTone=0.0;' + #10 +
    'float rfCuff=0.0,rfGloveKnit=0.0,rfPiping=0.0;' + #10 +
    'float rfRib=0.0,rfBand=0.0,rfTailor=0.0;' + #10 +
    'float rfBell(float x){return exp2(-1.442695*x*x);}' + #10 +
    'vec2 rfCrossFold(vec2 uv,float h){' + #10 +
    ' vec2 dx=dFdx(uv)*vec2(0.90,0.48),dy=dFdy(uv)*vec2(0.90,0.48);' + #10 +
    ' float det=dx.x*dy.y-dx.y*dy.x;' + #10 +
    ' vec2 g=vec2(dy.y*dFdx(h)-dx.y*dFdy(h),dx.x*dFdy(h)-dy.x*dFdx(h));' + #10 +
    ' if(abs(det)<1e-12 || dot(g,g)<1e-24 || abs(dx.x)+abs(dy.x)>0.1)return vec2(0,1);' + #10 +
    ' return g;' + #10 +
    '}' + #10 +
    'float rfFold(float phase) {' + #10 +
    '  float footprint=fwidth(phase);' + #10 +
    '  return sin(phase)*exp2(-0.35*footprint*footprint);' + #10 +
    '}' + #10 +
    'float rfRidge(float d,float width){' + #10 +
    '  float w=sqrt(width*width+fwidth(d)*fwidth(d));' + #10 +
    '  return rfBell(d/w)*width/w;' + #10 +
    '}' + #10 +
    'float rfWeave(vec2 p) {' + #10 +
    '  vec2 q=p/rfProfile.x;' + #10 +
    '  vec2 fade=exp2(-10.0*fwidth(q)*fwidth(q));' + #10 +
    '  vec2 wave=sin(6.2831853*q)*fade;' + #10 +
    '  if(rfProfile.w<0.5) return 0.5*(wave.x+wave.y);' + #10 +
    '  if(rfProfile.w<1.5) return wave.x*(0.7+0.3*wave.y);' + #10 +
    '  if(rfProfile.w<2.5) return wave.x*0.85+wave.y*0.15;' + #10 +
    '  return (wave.x+wave.y+wave.x*wave.y)*0.33;' + #10 +
    '}' + #10 +
    'float rfFastener(vec3 p){' + #10 +
    '  return smoothstep(.003,.018,p.z)*smoothstep(.995,1.005,p.y)*(1.-smoothstep(1.465,1.483,p.y));' + #10 +
    '}' + #10 +
    'vec2 rfKnit(vec3 p,vec2 chart,bool sleeve){' + #10 +
    '  // Match the metric of the construction atlas. Both yarn frequencies' + #10 +
    '  // have integer turns around the seam at the back of a panel.' + #10 +
    '  float arc=sleeve?.280:.900;' + #10 +
    '  float count=2.*max(1.,floor(.5+.5*arc/rfProfile.x));' + #10 +
    '  float along=(sleeve?.30:.48)/rfProfile.x;' + #10 +
    '  vec2 q=vec2(count*(chart.x-.5),along*chart.y);' + #10 +
    '  vec2 drift=sin(vec2(dot(p,vec3(165.,-78.,89.)),dot(p,vec3(-92.,116.,-157.))));' + #10 +
    '  q+=.29*drift;' + #10 +
    '  vec4 thread=vec4(q,q*vec2(.5,.38)+drift.yx*.37);' + #10 +
    '  vec4 dx=dFdx(thread),dy=dFdy(thread);' + #10 +
    '  vec2 turns=vec2(count,.5*count);' + #10 +
    '  dx.xz-=turns*floor(dx.xz/turns+.5);' + #10 +
    '  dy.xz-=turns*floor(dy.xz/turns+.5);' + #10 +
    '  // Stop before two samples per cycle. Compute the height slope' + #10 +
    '  // analytically, without differentiating a triangle-dependent filter.' + #10 +
    '  vec4 f2=dx*dx+dy*dy;' + #10 +
    '  vec4 weight=exp2(-14.*f2)*clamp(vec4(6.)-28.*f2,0.,1.);' + #10 +
    '  vec4 phase=6.2831853*thread;' + #10 +
    '  float warp=rfProfile.w>1.5?.87:(rfProfile.w>.5?.54:.69);' + #10 +
    '  weight*=vec4(warp,1.-warp,.60,.40);' + #10 +
    '  vec4 dye=weight*sin(phase);' + #10 +
    '  rfDetail=dye.x+dye.y;' + #10 +
    '  rfMeso=dye.z+dye.w;' + #10 +
    '  vec4 g=weight*cos(phase)*vec4(.76,.76,.31,.31);' + #10 +
    '  return (6.2831853*rfProfile.y)*vec2(dot(g,dx),dot(g,dy));' + #10 +
    '}' + #10 +
    {$I RiderKitFolds.glsl.inc} + #10 +
    'void PLUG_fragment_eye_space(const vec4 v, inout vec3 n) {' + #10 +
    '  if(rz_complexity<0.5)return;' + #10 +
    '  if(rz_complexity<1.5){rfDetail=rfWeave(rfUV);return;}' + #10 +
    // Generalized metric eigenvalues give in-plane stretch without a CPU
    // cloth solve. The rest metric carries the same world/body scale; camera
    // rotation and rigid limb motion cannot create compression wrinkles.
    '  float compression=0.0;' + #10 +
    '  if(rfRegion>=0.5 && rfRegion<2.5){' + #10 +
    '  vec3 dx=dFdx(v.xyz),dy=dFdy(v.xyz),rx=dFdx(rfRestMetric),ry=dFdy(rfRestMetric);' + #10 +
    '  float e=dot(rx,rx),f=dot(rx,ry),g=dot(ry,ry),area=e*g-f*f;' + #10 +
    '  if(area>1e-8*e*g && e*g>1e-24){' + #10 +
    '    float E=dot(dx,dx),F=dot(dx,dy),G=dot(dy,dy);' + #10 +
    '    float trace=(E*g+G*e-2.0*F*f)/area;' + #10 +
    '    float determinant=max(E*G-F*F,0.0)/area;' + #10 +
    '    float stretch=sqrt(max(0.5*(trace-sqrt(max(trace*trace-4.0*determinant,0.0))),0.0));' + #10 +
    '    compression=smoothstep(0.025,0.22,1.0-stretch);' + #10 +
    '  }' + #10 +
    '  }' + #10 +
    '  vec2 knitSlope=vec2(0.);' + #10 +
    '  float h=0.;' + #10 +
    '  if(rfRegion>=1.5){' + #10 +
    '    rfDetail=rfWeave(rfUV);' + #10 +
    '    vec2 yarn=rfUV/(rfProfile.x*3.7);' + #10 +
    '    rfMeso=0.6*rfFold(6.2831853*yarn.x)+0.4*rfFold(6.2831853*yarn.y+0.7);' + #10 +
    '    h=rfProfile.y*(rfDetail+0.65*rfMeso);' + #10 +
    '  }' + #10 +
    '  vec3 p=rfPosition;float fold=0.0,compressedFold=0.0,rfGarmentGain=1.0;float ax=abs(p.x);' + #10 +
    '  if(rfRegion<2.5){' + #10 +
    '    vec2 chart=rfPanel(p);float offset=0.0,rows=512.0;' + #10 +
    '    if(rfRegion<1.5 && (rfRegion>.5 || (ax>.163 && p.y>1.331))){' + #10 +
    '      vec3 a=vec3(ax,p.y,p.z)-vec3(0.165001,1.434600,-0.084599);' + #10 +
    '      vec3 axis=normalize(vec3(0.283588,-0.039295,-0.017460));' + #10 +
    '      vec3 up=normalize(vec3(0,1,0)-axis*axis.y);' + #10 +
    '      chart=vec2(0.5+atan(dot(a,cross(axis,up)),dot(a,up))/6.2831853,dot(a,axis)/0.30);offset=512.0;rows=256.0;' + #10 +
    '    }else if(rfRegion>1.5){chart.y=(p.y-0.65)/0.39;offset=768.0;rows=256.0;}' + #10 +
    '    if(rfRegion<1.5) knitSlope=rfKnit(p,chart,offset>.5);' + #10 +
    '    vec2 cuv=vec2(chart.x,(offset+0.5+clamp(chart.y,0.0,1.0)*(rows-1.0))/1024.0);' + #10 +
    '    vec4 construction=texture2D(rfConstruction,cuv);' + #10 +
    '    h+=dot(construction.rg,vec2(256.0,1.0))*(0.008/257.0)-0.002;' + #10 +
    '    rfSeam=construction.b;rfPanelTone=construction.a-0.5;' + #10 +
    '  }' + #10 +
    '  if(rfRegion<0.5){' + #10 +
    // Geometry already carries the broad band. This is the residual fine
    // field in the SAME periodic material coordinates and strain state.
    '    // The construction chart already has a centre seam. Add just the' + #10 +
    '    // raised narrow chain and its puller, in the same rest coordinates.' + #10 +
    '    float zip=rfFastener(p);' + #10 +
    '    float chain=rfRidge(p.x,.0018);' + #10 +
    '    float pull=rfRidge(p.x,.0038)*rfRidge(p.y-1.446,.009);' + #10 +
    '    h+=zip*(.00068*chain+.00122*pull);' + #10 +
    '    vec2 atlasUV=rfFoldUV(p);' + #10 +
    '    vec4 layouts=texture2D(rfFoldAtlas,vec2(atlasUV.x,clamp(atlasUV.y,0.0,1.0)));' + #10 +
    '    fold=mix(layouts.y,layouts.w,rfGarment.x);' + #10 +
    '    rfGarmentGain=rfGain(p,rfCrossFold(atlasUV,fold));' + #10 +
    '    // The thin rear pockets have a rigid carrier and a folded lip.' + #10 +
    '    // Use the canonical chart for the binding; only the loose cloth can slide.' + #10 +
    '    float arc=0.9*abs(rfPanel(p).x-0.5);' + #10 +
    '    float rear=smoothstep(.285,.330,arc);' + #10 +
    '    float across=arc-.402;' + #10 +
    '    float rim=p.y-1.185;' + #10 +
    '    float opening=rfRidge(rim-.0038,.0030),tape=rfRidge(rim+.005,.0046);' + #10 +
    '    float pocket=smoothstep(1.024,1.046,p.y)*(1.-smoothstep(1.184,1.19,p.y));' + #10 +
    '    float low=rfRidge(p.y-1.032,.010);' + #10 +
    '    rfTailor=rear*(.116*tape-.32*opening+.090*pocket-.18*pocket*rfRidge(across,.0045))-.115*low;' + #10 +
    '    h+=.00062*rear*(tape-.47*opening);' + #10 +
    '    vec3 strain=rfStrain(p);' + #10 +
    '    float hem=p.y-1.067+.39*(arc-.325)+.076*strain.z;' + #10 +
    '    float gather=rfRidge(hem,.009)-.52*rfRidge(hem-.016,.011);' + #10 +
    '    h+=.00131*rfBell((arc-.307)/.060)*gather;' + #10 +
    '    rfGarmentGain*=(1.0+.11*rear)*(1.-.18*rfBell((p.y-1.11)/.099));' + #10 +
    '  }else if(rfRegion<1.5){' + #10 +
    '    float axilla=(1.0-smoothstep(0.24,0.36,abs(p.x)))*(1.0-smoothstep(1.40,1.45,p.y));' + #10 +
    '    float sleeve=p.y+ax*0.45;' + #10 +
    '    compressedFold=0.0022*axilla*(rfRidge(sleeve-1.43,0.010)-0.45*rfRidge(sleeve-1.45,0.013));' + #10 +
    '  }else if(rfRegion<2.5){' + #10 +
    // Same rest-space wrap as rider_bibs_fit.py. This is the outer stitching
    // of a permanent garment insert, not a saddle/contact decal. Derivative
    // filtering keeps the seam's mean coverage after individual stitches fade.
    '    float s=0.102*atan(p.z+0.030,0.925-p.y);' + #10 +
    '    float width=0.060+0.045*rfBell((s+0.110)/0.065)+0.006*rfBell((s-0.100)/0.060);' + #10 +
    '    vec2 panel=vec2(p.x/width,s/0.181);' + #10 +
    '    float drop=max(0.0,0.840-p.y)/0.026;' + #10 +
    '    float edge=(sqrt(dot(panel,panel)+drop*drop)-1.0)*width;' + #10 +
    '    float perimeter=atan(panel.x,panel.y);' + #10 +
    '    float zigzag=0.0008*rfFold(perimeter*180.0);' + #10 +
    '    float padSeam=rfRidge(edge+0.001,0.0035);rfSeam=max(rfSeam,padSeam);' + #10 +
    '    h+=0.0006*padSeam+0.00025*rfRidge(edge+0.001-zigzag,0.00055);' + #10 +
    '    rfBibsPattern=rfFold(6.2831853*(rfUV.x+0.38*rfUV.y)/0.007)*(0.5+0.5*rfFold(6.2831853*rfUV.y/0.014));' + #10 +
    '    h+=0.000007*rfBibsPattern;' + #10 +
    '    float hip=smoothstep(0.81,0.87,p.y)*(1.0-smoothstep(0.98,1.025,p.y))*smoothstep(0.015,0.075,p.z);' + #10 +
    '    float hipLine=p.y+0.22*ax;' + #10 +
    '    compressedFold=0.00095*hip*(rfRidge(hipLine-0.898,0.012)-0.45*rfRidge(hipLine-0.931,0.017));' + #10 +
    '    // A diagonal pair of short folds at the outside hip, below the waistband.' + #10 +
    '    // Only the flexing side can develop compression. Its discontinuous' + #10 +
    '    // triangle strain is applied after differentiating the smooth relief.' + #10 +
    '    float flank=smoothstep(.105,.156,ax)*rfBell((p.z+.004)/.074);' + #10 +
    '    float dart=p.y-.871-.44*p.z+.54*(ax-.162);' + #10 +
    '    compressedFold+=.00145*flank*(rfRidge(dart,.009)-.48*rfRidge(dart+.011,.010)+.66*rfRidge(dart-.028-.2*p.z,.012));' + #10 +
    '    rfTailor=.094*smoothstep(.11,.164,ax)-.048*rfRidge(p.y-.688,.012);' + #10 +
    // No painted crotch AO or rest-pose buttock crease. As the thigh rises,
    // those patches remain on the cloth and read as dirt. The deformed
    // surface supplies the large-scale volume; keep only weave and stitching.
    '  }' + #10 +
    // Centers of the ankle and cuff in the 1.8 m fabric rest frame.
    // Continuous ribbing around the shin. The derivative of the angular
    // coordinate comes from its tangent, avoiding a seam along atan's cut.
    '  if(rfRegion>2.5 && rfRegion<3.5){' + #10 +
    '    float ankle=smoothstep(.100,.208,p.y);' + #10 +
    '    vec2 w=vec2(ax-mix(.135,.133,ankle),(p.z+mix(.050,.058,ankle))*.76);' + #10 +
    '    float r2=max(.0001,dot(w,w));' + #10 +
    '    vec2 tangent=vec2(-w.y,w.x)/r2;' + #10 +
    '    float spread=abs(dot(tangent,dFdx(w)))+abs(dot(tangent,dFdy(w)));' + #10 +
    '    float a=atan(w.y,w.x+1e-8);' + #10 +
    '    float band=smoothstep(.239,.244,p.y),edge=rfRidge(p.y-.242,.0011);' + #10 +
    '    float crown=rfRidge(p.y-.270,.0018);' + #10 +
    '    float zone=smoothstep(.099,.134,p.y);' + #10 +
    '    float sag=.0022*sin(2.*a)+.0015*sin(5.*a+.9);' + #10 +
    '    float freq=mix(1.,.52,band);' + #10 +
    '    float ribs=sin(52.*a+.27*sin(7.*a)+sag*80.)*exp2(-.27*52.*52.*spread*spread);' + #10 +
    '    float ribFine=sin(104.*a)*exp2(-.27*104.*104.*spread*spread);' + #10 +
    '    float foldY=p.y-sag;' + #10 +
    '    float bunch=rfRidge(foldY-.126,.0036)-.58*rfRidge(foldY-.132,.003);' + #10 +
    '    bunch+=.46*rfRidge(p.y+1.24*sag-.145,.0058);' + #10 +
    '    rfRib=zone*mix(.103*ribs+.031*ribFine,.132*ribFine,band);' + #10 +
    '    // Darker, denser double-knit at the elastic. Preserve its mean' + #10 +
    '    // coverage at riding distance when the individual ribs disappear.' + #10 +
    '    float welt=smoothstep(.210,.257,p.y);' + #10 +
    '    float courses=rfRidge(p.y-.248,.00135)+.68*rfRidge(p.y-.252,.0013);' + #10 +
    '    rfBand=.062*band+.147*edge+.14*crown+.194*welt+.084*courses+.043*zone;' + #10 +
    '    rfRib+=.085*ribs*band;' + #10 +
    '    h+=.00024*courses;' + #10 +
    '    h+=.00010*zone*(ribs*freq+.14*ribFine)+.00044*(crown-.69*edge)+.00069*bunch;' + #10 +
    '  }' + #10 +
    // Back panel and wrist binding in the original forearm frame. Knit
    // and stitching share a metric pitch and the same pixel filter as the
    // jersey. They stay attached through finger flexion and bar changes.
    '  if(rfRegion>3.5 && rfRegion<4.5){' + #10 +
    '    vec3 w=vec3(ax,p.y,p.z)-vec3(.660737,1.386307,.000286);' + #10 +
    '    float t=dot(w,vec3(.913382,0,.407104));' + #10 +
    '    float face=1.-smoothstep(-.012,.013,dot(w,vec3(-.407104,0,.913382)));' + #10 +
    '    float across=w.y-.125*t;' + #10 +
    '    float aa=max(fwidth(t),.00055);' + #10 +
    '    float bend=.0055*rfBell((across+.008)/.020);' + #10 +
    '    float edge=t+.011-bend*face;' + #10 +
    '    rfCuff=1.-smoothstep(-aa,aa,edge);' + #10 +
    '    float binding=rfRidge(t+.030,.00086);' + #10 +
    '    float stitch=rfRidge(edge-.002,.00066)*(.65+.35*rfFold(2070.*across));' + #10 +
    '    float panel=abs(across+.003)-.027-.005*rfFold(46.*t);' + #10 +
    '    float flap=rfRidge(panel,.0011)*smoothstep(.0,.022,t)*(1.-smoothstep(.063,.093,t))*face;' + #10 +
    '    float braid=rfFold(1680.*(t+.27*across))*rfFold(1510.*(across-.21*t));' + #10 +
    '    float knit=rfFold(2060.*t-1120.*across)*rfFold(2060.*t+1120.*across);' + #10 +
    '    float mesh=face*(1.-rfCuff)*(1.-smoothstep(-.004,.003,panel));' + #10 +
    '    rfGloveKnit=mix(braid,knit,mesh);' + #10 +
    '    rfPiping=.32*binding+.41*stitch+.26*flap;' + #10 +
    '    h+=.000085*rfGloveKnit+.00055*(binding+stitch)+.00085*flap-.0006*rfRidge(edge,.00155);' + #10 +
    { Fingerless glove. The four knuckles sit on an arc in the
      hand bind frame. Move the fabric with that frame, right through
      a transfer. Fade the double seam before it aliases. }
    '    if(rfAnime<.5){' + #10 +
    '      float y=w.y-.004;' + #10 +
    '      float knuckle=t-.095+11.1*y*y;' + #10 +
    '      float bridge=face*smoothstep(.011,.026,t)*(1.-smoothstep(.096,.117,t));' + #10 +
    '      float knuckles=rfBell(knuckle/.014)*bridge;' + #10 +
    '      float finger=rfFold(288.*(y+.003*t)-2.94);' + #10 +
    '      float knurl=knuckles*(.48+.52*finger);' + #10 +
    '      float knurlGap=rfRidge(knuckle+.013,.0034)*(.64-.36*finger)*bridge;' + #10 +
    '      float axle=across+.025+.12*t;' + #10 +
    '      float cord=face*rfRidge(axle,.00105)*(1.-smoothstep(.050,.083,t));' + #10 +
    '      float ridge=knuckle+.025+.21*y;' + #10 +
    '      float row=bridge*(rfRidge(ridge,.0011)+.67*rfRidge(ridge+.004,.00075));' + #10 +
    '      float cut=smoothstep(.001,.036,t)*(1.-smoothstep(.047,.079,t))*face;' + #10 +
    '      float pinch=rfPleat(t-.017+.81*y,.0044)*cut+.54*rfPleat(t-.030-.48*y,.0038)*cut;' + #10 +
    '      float thumb=face*rfRidge(t-.016-.92*across,.002)*smoothstep(.013,.029,across);' + #10 +
    '      float scallop=rfRidge(knuckle-.007+.0019*finger,.0014)*bridge;' + #10 +
    '      h+=.00134*knurl-.00081*knurlGap+.00037*(cord+row+scallop)+.00076*pinch;' + #10 +
    '      rfPiping+=.145*row+.24*cord;' + #10 +
    '      float close=1.-smoothstep(.0008,.0043,max(aa,fwidth(across)));' + #10 +
    '      rfTailor+=close*(.16*knurl-.20*knurlGap-.26*scallop+.14*pinch-.20*thumb-.13*mesh);' + #10 +
    '      rfTailor-=.19*smoothstep(.073,.106,t);' + #10 +
    '    }' + #10 +
    '  }' + #10 +
    '  if(rfAnime<.5 && rfRegion<2.5)' + #10 +
    '    rfKitRelief(p,compression,h,compressedFold);' + #10 +
    '  vec3 dpdx=dFdx(v.xyz), dpdy=dFdy(v.xyz), N=normalize(n);' + #10 +
    // The yarn direction follows the deformed UV surface, including cached
    // GPU poses. No new tangent buffer or bone transform is required.
    '  if(rfRegion>1.5 && rfRegion<2.5){' + #10 +
    '    vec2 ux=dFdx(rfUV),uy=dFdy(rfUV);rfTangent=dpdx*uy.y-dpdy*ux.y;' + #10 +
    '  }' + #10 +
    '  vec3 r1=cross(dpdy,N), r2=cross(N,dpdx);' + #10 +
    '  float det=dot(dpdx,r1);' + #10 +
    // Strain is constant on each deformed triangle. Differentiating that
    // discontinuous amplitude creates false creases on the mesh diagonals.
    // Differentiate the smooth cloth relief, then apply the local strain.
    '  vec2 dh=knitSlope+vec2(dFdx(h),dFdy(h))+rfGarmentGain*vec2(dFdx(fold),dFdy(fold))+compression*vec2(dFdx(compressedFold),dFdy(compressedFold));' + #10 +
    '  vec3 grad=r1*dh.x+r2*dh.y;' + #10 +
    '  if(det*det>1e-12*dot(dpdx,dpdx)*dot(dpdy,dpdy)) {' + #10 +
    '    grad/=det; grad*=inversesqrt(1.+dot(grad,grad)/.2025);' + #10 +
    '    n=normalize(N-grad);' + #10 +
    '  }' + #10 +
    '}' + #10 +
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n) {' + #10 +
    '#if defined(RF_CHEST_PRINT) || defined(RF_BACK_PRINT)' + #10 +
    '  // The main jersey panel is parameterized in 1.80 m rest coordinates.' + #10 +
    '  // This follows the skin and the same panel strain, breathing and drape.' + #10 +
    '  bool front=rfPosition.z>-.015;' + #10 +
    '  vec2 sz=front ? vec2(5.,-18.52) : vec2(-3.85,-14.5);' + #10 +
    '  vec2 uv=vec2(.5)+(rfPosition.xy-vec2(0.,front?1.335:1.345))*sz;' + #10 +
    '  vec2 px=max(fwidth(uv),vec2(.0001));' + #10 +
    '  vec2 coverage=clamp(min(uv,1.-uv)/px+.5,0.,1.);' + #10 +
    '  vec4 ink=vec4(0.);' + #10 +
    '  vec2 st=clamp(uv,0.,1.);' + #10 +
    '#ifdef RF_CHEST_PRINT' + #10 +
    '  vec4 chest=texture2D(rfChestPrint,st);' + #10 +
    '  if(front)ink=chest;' + #10 +
    '#endif' + #10 +
    '#ifdef RF_BACK_PRINT' + #10 +
    '  vec4 back=texture2D(rfBackPrint,st);' + #10 +
    '  if(!front)ink=back;' + #10 +
    '#endif' + #10 +
    // Match the material texture transfer in the lit program. The depth
    // and simplified shaders have no tone-mapping library.
    '#ifdef CASTLE_GAMMA_CORRECTION' + #10 +
    '  ink.rgb=pow(max(ink.rgb,vec3(0.)),vec3(2.2));' + #10 +
    '#endif' + #10 +
    '  c.rgb=mix(c.rgb,ink.rgb,ink.a*coverage.x*coverage.y);' + #10 +
    '#endif' + #10 +
    '  if(rfRegion>1.5 && rfRegion<2.5){' + #10 +
    '    // Compression knit uses a dark dyed yarn around a lighter elastic core.' + #10 +
    '    // Keep the side satin distinguishable even in skylight. Change diffuse' + #10 +
    '    // reflectance, never add radiance in the dark or a neutral specular rim.' + #10 +
    '    float satin=1.-smoothstep(.505,.555,rfProfile.z);' + #10 +
    '    float dark=1.-smoothstep(.022,.115,dot(c.rgb,vec3(.2126,.7152,.0722)));' + #10 +
    '    c.rgb+=vec3(.009,.011,.014)*dark*(1.+.42*satin);' + #10 +
    '    c.rgb*=.99+.125*satin;' + #10 +
    '  }' + #10 +
    '  c.rgb*=1.0+0.042*rfDetail+0.019*rfMeso+0.033*rfBibsPattern+0.188*rfSeam-0.38*rfPanelTone+rfTailor;' + #10 +
    { Keep the closure in the deformed cloth, including on the collar.
      Pixel coverage replaces individual teeth before they become subpixel. }
    '  if(rfRegion<.5){' + #10 +
    '    vec2 pixel=clamp(fwidth(rfPosition.xy),vec2(.00008),vec2(.05));' + #10 +
    '    float px=pixel.x;' + #10 +
    '    float x=abs(rfPosition.x),y=rfPosition.y;' + #10 +
    '    float closure=rfFastener(rfPosition);' + #10 +
    '    if(closure>0. && x<.009+px){' + #10 +
    '      float tape=clamp(.5+(.0046-x)/px,0.,1.)*min(1.,.0092/px);' + #10 +
    '      float tooth=clamp(.5+(.00141-x)/px,0.,1.)*min(1.,.00282/px);' + #10 +
    '      float thread=(1.-smoothstep(.00024,.00058+px,abs(x-.0033)))*min(1.,.0009/px);' + #10 +
    '      float stepPx=pixel.y/.0027;' + #10 +
    '      float links=cos(2327.1057*y)*exp2(-14.*stepPx*stepPx)*clamp(5.-10.*stepPx,0.,1.);' + #10 +
    '      float tab=(1.-smoothstep(.0022,.0030+px,x))*(1.-smoothstep(.006,.009+pixel.y,abs(y-1.446)));' + #10 +
    '      tab*=min(1.,.0055/px)*min(1.,.015/pixel.y);' + #10 +
    '      c.rgb*=1.+closure*(.21*thread-.208*tape);' + #10 +
    '      c.rgb=mix(c.rgb,vec3(.047,.054,.064)*(1.+.38*links),.74*tooth*closure);' + #10 +
    '      c.rgb=mix(c.rgb,vec3(.087,.102,.114),.83*tab*closure);' + #10 +
    '    }' + #10 +
    '  }' + #10 +
    // Ink the raglan seam and gather the fabric over the clavicle. The
    // stripe stops at the shoulder and never covers a custom chest print.
    '  if(rfAnime>.5 && rfRegion<1.5){' + #10 +
    '    vec3 p=rfPosition;float x=abs(p.x);' + #10 +
    '    float aa=clamp(.65*fwidth(p.y)+.4*fwidth(x),.0004,.018);' + #10 +
    '    float fade=smoothstep(.102,.133,x)*(1.-smoothstep(.247,.312,x));' + #10 +
    '    float shoulder=p.y-1.446+.69*(x-.112)+.18*(p.z-.029);' + #10 +
    '    float tape=1.-smoothstep(.015-aa,.015+aa,abs(shoulder));' + #10 +
    '    float piping=1.-smoothstep(.0022-aa,.0022+aa,abs(shoulder-.019));' + #10 +
    '    c.rgb=mix(c.rgb,c.rgb*.31+vec3(.002,.007,.024),tape*fade);' + #10 +
    '    c.rgb+=fade*piping*vec3(.075,.12,.16);' + #10 +
    '    float line=p.y-1.423-.22*x+.12*p.z;' + #10 +
    '    float dart=1.-smoothstep(.002-aa,.005+aa,abs(line));' + #10 +
    '    float ridge=1.-smoothstep(.003-aa,.008+aa,abs(line-.009));' + #10 +
    '    float fold=smoothstep(.039,.080,x)*(1.-smoothstep(.146,.178,x));' + #10 +
    '    c.rgb*=1.+fold*smoothstep(-.012,.03,p.z)*(.53*ridge-.38*dart);' + #10 +
    '  }' + #10 +
    '  if(rfRegion>2.5 && rfRegion<3.5)c.rgb*=1.+rfRib-rfBand;' + #10 +
    '  if(rfRegion>3.5 && rfRegion<4.5){' + #10 +
    '    c.rgb*=mix(1.,.52,rfCuff)*(1.+.21*rfGloveKnit);' + #10 +
    '    c.rgb=mix(c.rgb,vec3(.335,.349,.362),min(.47,rfPiping));' + #10 +
    '  }' + #10 +
    '}' + #10 +
    'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){' + #10 +
    '  if(rfAnime>.5 && rfRegion<1.5){' + #10 +
    '    float side=abs(dot(n,normalize(v.xyz)));' + #10 +
    '    float edge=smoothstep(.037,.184,side)*(1.-smoothstep(.214,.403,side));' + #10 +
    '    c.rgb*=1.24+.80*edge-.44*(1.-smoothstep(.036,.101,side));' + #10 +
    '  }' + #10 +
    '}' + #10 +
    'void PLUG_material_metallic_roughness(inout float m,inout float r) {' + #10 +
    '  m=0.0; r=clamp(rfProfile.z+0.025*rfDetail+0.022*rfMeso+0.020*rfBibsPattern+0.05*rfSeam+rfPanelTone,0.38,0.96);' + #10 +
    '  rfRoughness=r;' + #10 +
    '}' + #10 +
    // Integrated Charlie/Neubelt lobe for constant incident radiance, fitted
    // over NdotV=0..1 and perceptual roughness=.5..1 (the direct lobe's clamp).
    // Unlike a GGX DFG this integrates the actual cloth BRDF. Max absolute
    // error <.005 against independent hemisphere quadrature; see
    // tests/RiderFabricLightingTest.py. Polynomial: no LUT/texture or pass.
    'float rfCharlieIntegral(float nv,float roughness){' + #10 +
    '  float x=sqrt(sqrt(clamp(nv,0.0,1.0)));' + #10 +
    '  float y=2.0*clamp(roughness,0.5,1.0)-1.0;' + #10 +
    '  float c0=((-0.178859651*y+0.509647210)*y-0.631971288)*y+0.933185148;' + #10 +
    '  float c1=((0.023797705*y-0.093194898)*y+0.101566756)*y+0.062359660;' + #10 +
    '  float c2=((-0.325338387*y+1.004243195)*y-1.029499514)*y-0.121617661;' + #10 +
    '  float c3=((2.127296090*y-5.764811133)*y+5.894266322)*y-2.645058287;' + #10 +
    '  float c4=((-1.669714823*y+4.346960509)*y-4.202342169)*y+1.804028470;' + #10 +
    '  return clamp((((c4*x+c3)*x+c2)*x+c1)*x+c0,0.0,1.0);' + #10 +
    '}' + #10 +
    'float rfFibreStrength(){return mix(0.75,0.90,smoothstep(0.50,0.85,rfProfile.z));}' + #10 +
    'vec3 rfFibreColor(vec3 linearDiffuse){return sqrt(clamp(linearDiffuse,vec3(0.0),vec3(1.0)));}' + #10 +
    'void PLUG_rider_environment_surface(inout vec3 diff,inout vec3 spec,const vec3 diffuseColor,const vec3 N,const vec3 V,const vec3 irradiance){' + #10 +
    '  if(rfRegion>4.5)return;' + #10 +
    '  float strength=rfFibreStrength();' + #10 +
    '  float dg=rfCharlieIntegral(max(dot(N,V),0.0),rfProfile.z);' + #10 +
    // A broad sky illuminates the dyed weave. Bound its grazing response
    // relative to the lit dye so dark panels cannot acquire a silver rim.
    '  diff*=1.0-0.04*strength;' + #10 +
    '  spec=diff*(0.12*strength*dg);' + #10 +
    '}' + #10 +
    // Charlie NDF (Estevez/Kulla 2017), Neubelt visibility; see Filament cloth model.
    // A modest fiber lobe suits cycling synthetics, rather than velvet.
    'void PLUG_physical_light_surface(inout vec3 diff,inout vec3 spec,const vec3 L,const vec3 N,const vec3 V) {' + #10 +
    '  if(rfRegion>4.5)return;' + #10 +
    '  float nl=max(dot(N,L),0.0),nv=max(dot(N,V),0.0);' + #10 +
    // A convex fold can face the camera with its interpolated normal
    // pointing behind it. Never return CGE's unmodified dielectric lobe.
    '  if(nl<=0.0 || nv<=0.0){spec=vec3(0.0);return;}' + #10 +
    '  vec3 H=L+V;H*=inversesqrt(max(dot(H,H),1e-8));float nh=clamp(dot(N,H),0.0,1.0);' + #10 +
    // Tight synthetic bibs reflect along the knit, rather than forming one
    // uniformly blurred highlight. Anisotropic GGX + correlated Smith masking
    // (equations documented in Filament, section Anisotropic specular BRDF).
    // Replace the isotropic lobe; adding another would brighten black fabric.
    '  if(rfRegion>1.5 && rfRegion<2.5 && rz_complexity>=2.5){' + #10 +
    '    vec3 t=rfTangent-N*dot(rfTangent,N);float tt=dot(t,t);' + #10 +
    '    if(tt>1e-20){' + #10 +
    '      t*=inversesqrt(tt);vec3 b=cross(N,t);' + #10 +
    '      float alpha=rfRoughness*rfRoughness,at=alpha*1.35,ab=alpha*0.65;' + #10 +
    '      vec3 hLocal=vec3(dot(t,H)/at,dot(b,H)/ab,nh);float ellipse=dot(hLocal,hLocal);' + #10 +
    '      float ndf=1.0/max(3.14159265*at*ab*ellipse*ellipse,1e-6);' + #10 +
    '      float shadowV=nl*length(vec3(at*dot(t,V),ab*dot(b,V),nv));' + #10 +
    '      float shadowL=nv*length(vec3(at*dot(t,L),ab*dot(b,L),nl));' + #10 +
    '      float visibilityAniso=0.5/max(shadowV+shadowL,1e-5);' + #10 +
    '      float fresnel=0.04+0.96*pow(1.0-clamp(dot(V,H),0.0,1.0),5.0);' + #10 +
    '      float brdf=fresnel*ndf*visibilityAniso;spec=vec3(brdf/(1.+3.7*brdf));' + #10 +
    '    }' + #10 +
    '  }' + #10 +
    '  float invAlpha=1.0/max(rfProfile.z*rfProfile.z,0.25);' + #10 +
    '  float D=(2.0+invAlpha)*pow(max(1.0-nh*nh,1e-5),0.5*invAlpha)/6.2831853;' + #10 +
    '  float visibility=1.0/max(4.0*(nl+nv-nl*nv),1e-4);' + #10 +
    // Fibre reflection inherits the dyed cloth colour. A neutral additive
    // lobe turned dark fabric chalky; the base and fibre lobes share energy.
    '  float strength=rfFibreStrength();' + #10 +
    '  vec3 fibre=rfFibreColor(diff*3.14159265);' + #10 +
    '  diff*=1.0-0.04*strength;spec=spec*(1.0-strength)+fibre*(0.45*strength*D*visibility);' + #10 +
    '  spec*=smoothstep(0.0,0.16,nv);' + #10 +
    '}';
procedure TRiderFabric.FindKitLayers(Node:TX3DNode);
var Sh:TShapeNode;Mat:TPhysicalMaterialNode;Name:string;Slot,I:Integer;
  Geo:TAbstractComposedGeometryNode;C:TCoordinateNode;V:TVector3;
  Left,Right:Boolean;
begin
  Sh:=TShapeNode(Node);
  if RiderShapePermanentlyHidden(Sh) then Exit;
  if not Sh.Visible or (Sh.Appearance=nil) or
     not (Sh.Appearance.Material is TPhysicalMaterialNode) then Exit;
  { Some kit meshes are deformation donors or the narrow bands at the
    bottom of the bibs. Look for an actual upper front panel on both sides
    of the centre line before replacing any separate closure parts. }
  Mat:=TPhysicalMaterialNode(Sh.Appearance.Material);
  if not FJerseyFront and (Sh.Geometry is TAbstractComposedGeometryNode) then begin
    Name:=LowerCase(Sh.Appearance.X3DName+' '+Mat.X3DName);
    Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
    if ((Pos('part_jersey -',Name)>0) or (Pos('part_jersey_',Name)>0)) and
       (Geo.Coord is TCoordinateNode) then begin
      C:=TCoordinateNode(Geo.Coord);
      Left:=False;Right:=False;
      for I:=0 to C.FdPoint.Count-1 do begin
        V:=C.FdPoint.Items[I]*FScale;
        if (V.Y<1.10) or (V.Y>1.43) or (V.Z<0.03) then Continue;
        Left:=Left or (V.X< -0.003);
        Right:=Right or (V.X>0.003);
        if Left and Right then begin FJerseyFront:=True;Break end;
      end;
    end;
  end;
  Name:=LowerCase(Sh.X3DName);
  if Pos('kitlogochest_primitive',Name)=1 then Slot:=0
  else if Pos('kitlogoback_primitive',Name)=1 then Slot:=1
  else Exit;
  if not (Mat.BaseTexture is TAbstractTexture2DNode) then Exit;
  FPrintShape[Slot]:=Sh;
end;

function TRiderFabric.BindPrints(Eff:TEffectNode):String;
const FieldNames:array[0..1] of string=('rfChestPrint','rfBackPrint');
      Symbols:array[0..1] of string=('RF_CHEST_PRINT','RF_BACK_PRINT');
var Field:TSFNode;I:Integer;
begin
  Result:='';
  for I:=0 to 1 do if FPrintShape[I]<>nil then begin
    Field:=TSFNode.Create(Eff,True,FieldNames[I],[TAbstractTexture2DNode]);
    Field.Value:=TPhysicalMaterialNode(FPrintShape[I].Appearance.Material).BaseTexture;
    Eff.AddCustomField(Field);
    Result:=Result+'#define '+Symbols[I]+#10;
  end;
  if Result<>'' then FPrinted:=True;
end;

{ Estimate metres per UV unit once, on undeformed cloth. Across the
  longitudinal wrap of a sleeve or the join of two islands, an edge only
  a few mm long can span several entire UV units. A least squares sum was
  dominated by those edges and inflated the weave over the entire panel.
  Select the median squared scale in place, without sorting or per-frame work. }
function FabricUVScale(Geo:TIndexedTriangleSetNode;C:TCoordinateNode;
  UV:TTextureCoordinateNode;Scale:Single):Single;
var Ratios:array of Single;
  I,J,A,B,K,N,L,R,M:Integer;
  WorldSq,TexSq,Pivot,Swap:Single;
begin
  Result:=1;
  N:=0;
  SetLength(Ratios,Geo.FdIndex.Count);
  for K:=0 to Geo.FdIndex.Count div 3-1 do
    for J:=0 to 2 do begin
      A:=Geo.FdIndex.Items[K*3+J];
      B:=Geo.FdIndex.Items[K*3+(J+1)mod 3];
      if (A<0) or (A>=C.FdPoint.Count) or (B<0) or (B>=C.FdPoint.Count) then Continue;
      WorldSq:=(C.FdPoint.Items[A]-C.FdPoint.Items[B]).LengthSqr;
      TexSq:=(UV.FdPoint.Items[A]-UV.FdPoint.Items[B]).LengthSqr;
      if (WorldSq<1E-12) or (TexSq<1E-12) then Continue;
      Ratios[N]:=WorldSq/TexSq;Inc(N);
    end;
  if N=0 then Exit;
  L:=0;R:=N-1;M:=N div 2;
  while L<R do begin
    I:=L;J:=R;Pivot:=Ratios[(L+R) div 2];
    repeat
      while Ratios[I]<Pivot do Inc(I);
      while Ratios[J]>Pivot do Dec(J);
      if I<=J then begin
        Swap:=Ratios[I];Ratios[I]:=Ratios[J];Ratios[J]:=Swap;
        Inc(I);Dec(J);
      end;
    until I>J;
    if M<=J then R:=J else if M>=I then L:=I else Break;
  end;
  Result:=Sqrt(Ratios[M])*Scale;
end;

{ Extra ease over the knuckles in the flat glove pattern. The back spans
  several phalanges with different weights. When the fingers curl on the
  drops, its large triangles otherwise cut into the smaller knuckle arcs.
  Fit once in the authoring frame, before the body morph takes its copy.
  Leave the palm contact surface and open finger edges in place. }
function RiderGloveEase(const P:TVector3):TVector3;
var W:TVector3; Side,Along,Depth,Offset,Weight:Single;
  function Ease(const A,B,V:Single):Single;inline;
  var T:Single;
  begin
    T:=EnsureRange((V-A)/(B-A),0.0,1.0);
    Result:=T*T*(3-2*T);
  end;
begin
  Result:=P;
  W:=Vector3(Abs(P.X),P.Y,P.Z)-Vector3(0.660737,1.386307,0.000286);
  Along:=0.913382*W.X+0.407104*W.Z;
  Depth:=-0.407104*W.X+0.913382*W.Z;
  Offset:=Along-0.091+10*Sqr(W.Y-0.005);
  Weight:=Ease(-0.032,-0.012,Offset)*Ease(0.028,0.010,Offset)*
    Ease(0.052,0.036,Abs(W.Y))*Ease(0.004,-0.005,Depth);
  if Weight<=0 then Exit;
  if P.X<0 then Side:=-1 else Side:=1;
  Result:=P+Vector3(0.407104*Side,0,-0.913382)*(0.002*Weight);
end;

procedure TRiderFabric.Visit(Node: TX3DNode);
var Sh:TShapeNode; App:TAppearanceNode; Mat:TPhysicalMaterialNode;
  Geo:TAbstractComposedGeometryNode; Coord:TCoordinateNode;
  Attr,UVAttr,Metric:TFloatVertexAttributeNode; Eff:TEffectNode; V,F:TEffectPartNode;
  Profile:TVector4; P,Q:TVector3; Nm:String; I:Integer;
  UVNode:TX3DNode;UV:TTextureCoordinateNode;D:TVector2;
  UVScale,Region:Single;Morph:TFloatVertexAttributeNode;Breath:TSFFloat;
  function CentreClosure:Boolean;
  var K:Integer;Lo,Hi:Single;V:TVector3;
  begin
    Result:=False;
    if not FJerseyFront or ((Pos('part_jerseybinding',Nm)=0) and
        (Pos('zipper hardware',Nm)=0)) then Exit;
    { Shoes can share the imported hardware material. Only replace a long,
      narrow strip on the centre front, never a separate tab or shoe. }
    Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
    if not (Geo.Coord is TCoordinateNode) then Exit;
    Coord:=TCoordinateNode(Geo.Coord);
    Lo:=2;Hi:=0;
    for K:=0 to Coord.FdPoint.Count-1 do begin
      V:=Coord.FdPoint.Items[K]*FScale;
      if (Abs(V.X)>0.014) or (V.Z<0.0) or (V.Y<0.9) then Exit;
      Lo:=Min(Lo,V.Y);Hi:=Max(Hi,V.Y);
    end;
    Result:=(Hi-Lo>0.24) and (Lo<1.2) and (Hi>1.34);
  end;
  procedure AddRestCoordinates(const FitGlove:Boolean=False);
  var K:Integer;
  begin
    for K:=0 to Geo.FdAttrib.Count-1 do
      if(Geo.FdAttrib[K]is TFloatVertexAttributeNode)and
        (TFloatVertexAttributeNode(Geo.FdAttrib[K]).NameField='riderFabricRest')then Exit;
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='riderFabricRest';Attr.NumComponents:=3;
    for K:=0 to Coord.FdPoint.Count-1 do begin
      P:=Coord.FdPoint.Items[K]*FScale;
      if FitGlove then begin
        P:=RiderGloveEase(P);
        Coord.FdPoint.Items[K]:=P/FScale;
      end;
      Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
    end;
    Geo.FdAttrib.Add(Attr);
  end;
begin
  Sh:=TShapeNode(Node);
  if RiderShapePermanentlyHidden(Sh) then Exit;
  if not(Sh.Appearance is TAppearanceNode)or
     not(Sh.Appearance.Material is TPhysicalMaterialNode)or
     not(Sh.Geometry is TAbstractComposedGeometryNode)then Exit;
  App:=TAppearanceNode(Sh.Appearance);Mat:=TPhysicalMaterialNode(App.Material);
  Nm:=LowerCase(App.X3DName+' '+Mat.X3DName);
  if ((Pos('part_boots',Nm)>0) and (Pos('microfibre',Nm)>0)) or
     (Pos('footwear heel',Nm)>0) then begin
    Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
    if not (Geo.Coord is TCoordinateNode) then Exit;
    Coord:=TCoordinateNode(Geo.Coord);
    AddRestCoordinates;
    FinishRiderShoe(App);
    Exit;
  end;
  { A separately skinned tape interpolates across different torso triangles
    and lifts away when the rider tucks. The carrier provides both the
    stitched track and coated teeth at every LOD, like the kit prints. }
  if CentreClosure then begin Sh.Visible:=False;Exit end;
  { Trim and zipper teeth must follow the same respiratory field as the fabric.
    Their material can also be used on shoes, which receive zero deltas. }
  if(Pos('kitlogo',LowerCase(Sh.X3DName))=1)or
    ((Pos('binding -',Nm)>0)and(Pos('part_jerseybinding',Nm)=0))or
    (Pos('zipper hardware',Nm)>0)then begin
    Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
    if not(Geo.Coord is TCoordinateNode)then Exit;
    Coord:=TCoordinateNode(Geo.Coord);AddRestCoordinates;Morph:=AddRiderSurfaceAttribute(Geo);
    if Morph.FdValue.Count=0 then RefreshRiderRespiration(Geo,FScale);
    for I:=0 to App.FdEffects.Count-1 do
      if App.FdEffects[I].X3DName='RiderGarmentDetailBreathing'then Exit;
    Eff:=TEffectNode.Create('RiderGarmentDetailBreathing');Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
    Breath:=TSFFloat.Create(Eff,True,'riderSurfaceAmount',0);Eff.AddCustomField(Breath);
    SetLength(FBreathFields,Length(FBreathFields)+1);FBreathFields[High(FBreathFields)]:=Breath;
    AddGarmentFields(Eff,True);
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:='#define RIDER_SURFACE_RESPIRATION'+#10+GarmentStateGLSL+GarmentShapeVS+RiderSurfaceMotionVS;
    if Pos('zipper hardware',Nm)>0 then begin
      { Same imported material on shoes. Only coat the small zipper teeth
        on the jersey, which otherwise shimmer as separate metal points. }
      if (Coord.FdPoint.Count>0) and (Coord.FdPoint.Items[0].Y*FScale>0.85) then begin
        F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
        F.Contents:=
          'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){c.rgb*=vec3(.245,.263,.272);}'#10+
          'void PLUG_material_metallic_roughness(inout float m,inout float r){m=.18;r=.56;}'#10+
          'void PLUG_rider_environment_specular(inout vec3 s){s=min(s*.36,vec3(.014));}';
        Eff.SetParts([V,F]);
      end else Eff.SetParts([V]);
    end
    else begin
      F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
      F.Contents:='void PLUG_rider_environment_specular(inout vec3 spec){spec=vec3(0.0);}';
      Eff.SetParts([V,F]);
    end;
    ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
    Exit;
  end;
  { The broad reflection remains visible after yarn detail is filtered out.
    Tight synthetic panels, brushed compression fabric and open mesh have
    distinct roughness; increasing the weave amplitude cannot replace this. }
  if Pos('part_jersey',Nm)>0 then Profile:=Vector4(0.0011,0.000028,0.67,0)
  else if Pos('part_sleeves',Nm)>0 then Profile:=Vector4(0.0018,0.000035,0.58,2)
  else if Pos('part_shorts',Nm)>0 then Profile:=Vector4(0.00055,0.000014,0.56,2)
  else if Pos('part_socks',Nm)>0 then Profile:=Vector4(0.0014,0.000040,0.88,2)
  else if Pos('part_gloves',Nm)>0 then Profile:=Vector4(0.0010,0.000025,0.86,3)
  else Exit;
  if Pos('jerseyside',Nm)>0 then Profile:=Vector4(0.0015,0.000040,0.88,1);
  if Pos('jerseybinding',Nm)>0 then Profile:=Vector4(0.0011,0.000020,0.84,0);
  if Pos('shortssatin',Nm)>0 then Profile:=Vector4(0.00055,0.000012,0.50,2);
  if Pos('glovespalm',Nm)>0 then Profile:=Vector4(0.0010,0.000025,0.94,3);
  Region:=0;
  if Pos('part_sleeves',Nm)>0 then Region:=1;
  if Pos('part_shorts',Nm)>0 then Region:=2;
  if Pos('part_socks',Nm)>0 then Region:=3;
  if Pos('part_gloves',Nm)>0 then Region:=4;
  Geo:=TAbstractComposedGeometryNode(Sh.Geometry);
  if not(Geo.Coord is TCoordinateNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);
  { An independent immutable attribute survives CGE's deformation buffer cache.
    Reading castle_Vertex here would make the weave swim on cached poses. }
  AddRestCoordinates(Region=4);
  UVNode:=Geo.TexCoord;
  if(UVNode is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(UVNode).FdTexCoord.Count>0)then
    UVNode:=TMultiTextureCoordinateNode(UVNode).FdTexCoord[0];
  UV:=nil;if UVNode is TTextureCoordinateNode then UV:=TTextureCoordinateNode(UVNode);
  if(UV<>nil)and(UV.FdPoint.Count<>Coord.FdPoint.Count)then UV:=nil;
  UVScale:=1;
  if(UV<>nil)and(Geo is TIndexedTriangleSetNode)then
    UVScale:=FabricUVScale(TIndexedTriangleSetNode(Geo),Coord,UV,FScale);
  UVAttr:=TFloatVertexAttributeNode.Create;UVAttr.NameField:='riderFabricUV';UVAttr.NumComponents:=2;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    if UV<>nil then D:=UV.FdPoint.Items[I]*UVScale
    else begin Q:=Coord.FdPoint.Items[I]*FScale;D:=Vector2(Q.X,Q.Y) end;
    UVAttr.FdValue.Items.Add(D.X);UVAttr.FdValue.Items.Add(D.Y);
  end;
  Geo.FdAttrib.Add(UVAttr);
  { Unlike pattern coordinates, the strain reference is updated on body/bind
    edits. A heavier or shorter rider must not acquire permanent wrinkles just
    because their proportions differ from the authoring mannequin. }
  Metric:=TFloatVertexAttributeNode.Create;Metric.NameField:='riderFabricMetric';Metric.NumComponents:=3;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I];
    Metric.FdValue.Items.Add(P.X);Metric.FdValue.Items.Add(P.Y);Metric.FdValue.Items.Add(P.Z);
  end;
  Geo.FdAttrib.Add(Metric);
  Morph:=AddRiderSurfaceAttribute(Geo);
  if Morph.FdValue.Count=0 then begin
    if Region<1.5 then RefreshRiderRespiration(Geo,FScale)
    else for I:=0 to Coord.FdPoint.Count-1 do
      AddRiderSurfaceSample(Morph,TVector3.Zero,Vector3(0,0,1),1/FScale,False);
  end;
  { Material effects are shared by several shapes; vertex attributes are not. }
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='RiderProceduralFabric' then Exit;
  { These authored maps contain only a repeated micro-weave (no body/folds).
    The filtered weave above replaces them; mesoscopic cloth relief is added
    separately instead of stacking two competing thread patterns. }
  Mat.NormalTexture:=nil;Mat.MetallicRoughnessTexture:=nil;
  Mat.Metallic:=0;Mat.Roughness:=Profile.Z;
  Eff:=TEffectNode.Create('RiderProceduralFabric');
  AttachRenderComplexity(Eff,rdRider);
  BindAnimeMaterial(Eff,'rfAnime');
  Eff.Language:=slGLSL;Eff.UniformMissing:=umIgnore;
  Breath:=TSFFloat.Create(Eff,True,'riderSurfaceAmount',0);Eff.AddCustomField(Breath);
  SetLength(FBreathFields,Length(FBreathFields)+1);FBreathFields[High(FBreathFields)]:=Breath;
  Eff.AddCustomField(TSFVec4f.Create(Eff,True,'rfProfile',Profile));
  Eff.AddCustomField(TSFFloat.Create(Eff,True,'rfRegion',Region));
  AddGarmentFields(Eff,Region<0.5);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:='#define RIDER_SURFACE_RESPIRATION'+#10+GarmentStateGLSL+GarmentShapeVS+RiderSurfaceMotionVS+FabricVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
  if (Pos('part_jersey -',Nm)>0) or (Pos('part_jersey_',Nm)>0) then
    F.Contents:=BindPrints(Eff)+FabricFS+ActorSurfaceFS
  else F.Contents:=FabricFS+ActorSurfaceFS;
  Eff.SetParts([V,F]);ShareRiderEffect(Eff);App.FdEffects.Add(Eff);
end;

procedure TRiderFabric.RefreshRespiratoryShape(Node:TX3DNode);
var Sh:TShapeNode;I:Integer;Eff:TEffectNode;Region:TSFFloat;
begin
  Sh:=TShapeNode(Node);
  if(Sh.Appearance=nil)or not(Sh.Geometry is TAbstractComposedGeometryNode)then Exit;
  for I:=0 to Sh.Appearance.FdEffects.Count-1 do begin
    if not(Sh.Appearance.FdEffects[I]is TEffectNode)then Continue;
    Eff:=TEffectNode(Sh.Appearance.FdEffects[I]);
    if Eff.X3DName='RiderGarmentDetailBreathing'then begin
      RefreshRiderRespiration(TAbstractComposedGeometryNode(Sh.Geometry),FScale);Exit;
    end;
    if Eff.X3DName='RiderProceduralFabric'then begin
      Region:=TSFFloat(Eff.Field('rfRegion'));
      if(Region<>nil)and(Region.Value<1.5)then
        RefreshRiderRespiration(TAbstractComposedGeometryNode(Sh.Geometry),FScale);
      Exit;
    end;
  end;
end;
procedure TRiderFabric.RefreshRespiration(Root:TX3DNode);
begin
  { Only a body edit. The tangent basis must agree with the current morph's
    normals, not normals left over from the authoring mannequin. }
  if Root<>nil then Root.EnumerateNodes(TShapeNode,@RefreshRespiratoryShape,False);
end;
procedure TRiderFabric.AddGarmentFields(Eff:TEffectNode;Enabled:Boolean);
var AtlasField:TSFNode;
begin
  if FConstructionTexture=nil then begin
    FConstructionTexture:=CreateRiderConstructionTexture;
    FConstructionTexture.KeepExistingBegin;
  end;
  AtlasField:=TSFNode.Create(Eff,True,'rfFoldAtlas',[TImageTextureNode]);
  AtlasField.Value:=FGarmentTexture;Eff.AddCustomField(AtlasField);
  AtlasField:=TSFNode.Create(Eff,True,'rfConstruction',[TImageTextureNode]);
  AtlasField.Value:=FConstructionTexture;Eff.AddCustomField(AtlasField);
  SetLength(FStretchFields,Length(FStretchFields)+1);
  FStretchFields[High(FStretchFields)]:=TMFVec4f.Create(Eff,True,'rfStretch',[]);
  FStretchFields[High(FStretchFields)].Items.Assign(FStretchValues);
  Eff.AddCustomField(FStretchFields[High(FStretchFields)]);
  SetLength(FGarmentFields,Length(FGarmentFields)+1);
  FGarmentFields[High(FGarmentFields)]:=TSFVec4f.Create(Eff,True,'rfGarment',Vector4(1,0,FGarment.Ease,0));
  Eff.AddCustomField(FGarmentFields[High(FGarmentFields)]);
  SetLength(FDrapeFields,Length(FDrapeFields)+1);
  FDrapeFields[High(FDrapeFields)]:=TSFVec4f.Create(Eff,True,'rfDrape',Vector4(FGarment.Ease,FGarment.LengthEase,0,FScale*Ord(Enabled)));
  Eff.AddCustomField(FDrapeFields[High(FDrapeFields)]);
end;

constructor TRiderFabric.Create(Root:TX3DNode;Height:Single);
var Props:TTexturePropertiesNode;I:Integer;
begin
  inherited Create;FScale:=1.8/Max(Height,0.5);
  FStretchValues:=TVector4List.Create;
  FStretch:=RelaxedGarmentStretch;
  for I:=Low(FStretch)to High(FStretch)do FStretchValues.Add(FStretch[I]);
  FGarment:=DefaultRiderGarment;PrepareGarmentRecipe(FGarment,FRecipe);
  FGarmentBlend:=1;
  FGarmentTexture:=TGarmentAtlasTexture.Create;FGarmentTexture.KeepExistingBegin;
  Props:=TTexturePropertiesNode.Create;Props.GUITexture:=True;Props.GenerateMipMaps:=True;
  Props.FdMinificationFilter.Value:='AVG_PIXEL_AVG_MIPMAP';Props.FdMagnificationFilter.Value:='AVG_PIXEL';
  FGarmentTexture.FdTextureProperties.Value:=Props;
  FGarmentTexture.RepeatS:=True;FGarmentTexture.RepeatT:=False;
  if Root=nil then begin UploadGarment(1,True);Exit end;
  Root.EnumerateNodes(TShapeNode,@FindKitLayers,False);
  Root.EnumerateNodes(TShapeNode,@Visit,False);
  { A wardrobe can contain only donor shapes plus separate cloth meshes.
    Keep the recipe in the pose, but don't bake or bind unused kit maps. }
  if Length(FGarmentFields)<>0 then UploadGarment(1,True);
  { Keep the authored overlays for assets without a fabric carrier. }
  for I:=0 to 1 do begin
    if FPrinted and (FPrintShape[I]<>nil) then FPrintShape[I].Visible:=False;
    FPrintShape[I]:=nil;
  end;
end;
destructor TRiderFabric.Destroy;
begin
  if FGarmentTexture<>nil then begin FGarmentTexture.KeepExistingEnd;FGarmentTexture.FreeIfUnused end;
  if FConstructionTexture<>nil then begin FConstructionTexture.KeepExistingEnd;FConstructionTexture.FreeIfUnused end;
  FStretchValues.Free;
  inherited;
end;
procedure TRiderFabric.UploadGarment(PreviousBlend:Single;Reset:Boolean);
const W=GarmentAtlasWidth;H=GarmentAtlasHeight;
var Img:TRGBAlphaFloatImage;X,Y:Integer;Broad,Fine:TGarmentHeights;V,Old:TVector4;Generation:IGarmentAtlas;
  Dst,Src:PVector4;
begin
  BakeGarmentHeight(FRecipe,Broad,Fine);
  Img:=TRGBAlphaFloatImage.Create(W,H);
  try
    for Y:=0 to H-1 do begin
      Dst:=PVector4(Img.PixelPtr(0,Y)); Src:=nil;
      if (not Reset)and(FAtlas<>nil) then Src:=PVector4(FAtlas.PixelPtr(0,Y));
      for X:=0 to W-1 do begin
        V.Z:=Broad[Y*W+X];V.W:=Fine[Y*W+X];
        if Src=nil then begin V.X:=V.Z;V.Y:=V.W end
        else begin
          Old:=Src^;Inc(Src);
          V.X:=Old.X*(1-PreviousBlend)+Old.Z*PreviousBlend;
          V.Y:=Old.Y*(1-PreviousBlend)+Old.W*PreviousBlend;
        end;
        Dst^:=V;Inc(Dst);
      end;
    end;
    Generation:=TGarmentAtlas.Create(Img);Img:=nil;
    FGarmentTexture.UseGeneration(Generation);FAtlas:=Generation.Image;
  finally Img.Free end;
end;
procedure TRiderFabric.ConfigureGarment(const Params:TRiderGarmentParameters;Immediate:Boolean);
var PreviousBlend:Single;
begin
  if Immediate and SameRiderGarment(FGarment,NormalizeRiderGarment(Params))then begin
    FGarmentExplicit:=True;Exit;
  end;
  PreviousBlend:=GarmentSmooth(FGarmentBlend);
  FStartHemPull:=FHemPull;
  FAdjustActive:=not Immediate and Params.Adjusted;FAdjustTime:=0;
  FGarmentExplicit:=True;FGarment:=NormalizeRiderGarment(Params);
  PrepareGarmentRecipe(FGarment,FRecipe);
  if Immediate then begin FGarmentBlend:=1;FHemPull:=Ord(FGarment.Adjusted)end
  else FGarmentBlend:=0;
  if FAtlas<>nil then UploadGarment(PreviousBlend,Immediate);
  PublishGarment;
end;
function TRiderFabric.AdjustReach:Single;
begin
  Result:=0;if not FAdjustActive then Exit;
  Result:=GarmentSmooth(FAdjustTime/0.75)*GarmentSmooth((2.8-FAdjustTime)/0.8);
end;
procedure TRiderFabric.SetBodySeed(Seed:Cardinal);
begin
  if FGarmentExplicit or(FGarment.Seed=Seed)then Exit;
  ConfigureGarment(DefaultRiderGarment(Seed));FGarmentExplicit:=False;
end;
procedure TRiderFabric.RecalculateGarment(PullHem:Boolean);
var P:TRiderGarmentParameters;
begin
  P:=FGarment;Inc(P.Revision);P.Adjusted:=PullHem;
  ConfigureGarment(P,False);
end;
procedure TRiderFabric.Update(BreathPhase:Double;BreathLoad:Single;
  Dt:Single);
var I:Integer;Expansion:Single;
begin
  if FAdjustActive then begin
    FAdjustTime:=FAdjustTime+EnsureRange(Dt,0,0.25);
    FGarmentBlend:=GarmentSmooth((FAdjustTime-0.75)/0.9);
    if FAdjustTime>=2.8 then FAdjustActive:=False;
  end else FGarmentBlend:=Min(1,FGarmentBlend+EnsureRange(Dt,0,0.25)/1.25);
  FHemPull:=FStartHemPull+(Ord(FGarment.Adjusted)-FStartHemPull)*GarmentSmooth(FGarmentBlend);
  PublishGarment;
  Expansion:=(0.5+0.5*Sin(BreathPhase*2*Pi))*(0.25+0.75*EnsureRange(BreathLoad/1.5,0,1));
  for I:=0 to High(FBreathFields)do FBreathFields[I].Send(Expansion);

end;
function TRiderFabric.OwnsBreathField(const Source:TObject):Boolean;
var I:Integer;
begin
  for I:=0 to High(FBreathFields)do if FBreathFields[I]=Source then Exit(True);
  Result:=False;
end;
procedure TRiderFabric.SetPanelStretch(const Value:TGarmentPanelStretch);
var I:Integer;Changed:Boolean;
begin
  Changed:=False;
  for I:=Low(FStretch)to High(FStretch)do if not TVector4.Equals(Value[I],FStretch[I])then Changed:=True;
  if not Changed then Exit;
  FStretch:=Value;
  for I:=Low(FStretch)to High(FStretch)do FStretchValues[I]:=Value[I];
  for I:=0 to High(FStretchFields)do FStretchFields[I].Send(FStretchValues);
end;
procedure TRiderFabric.PublishGarment(Force:Boolean);
var I:Integer;G,D:TVector4;
begin
  G:=Vector4(GarmentSmooth(FGarmentBlend),FHemPull,FGarment.Ease,FGarment.LengthEase);
  if Force or not TVector4.Equals(G,FLastGarment)then begin
    FLastGarment:=G;
    for I:=0 to High(FGarmentFields)do FGarmentFields[I].Send(G);
  end;
  for I:=0 to High(FDrapeFields)do begin
    D:=Vector4(FGarment.Ease,FGarment.LengthEase,FHemPull,FDrapeFields[I].Value.W);
    if not TVector4.Equals(D,FDrapeFields[I].Value)then FDrapeFields[I].Send(D);
  end;
end;
procedure TRiderFabric.RepublishGarment;
begin PublishGarment(True) end;
procedure ApplyRiderFabric(Root:TX3DNode);
var C:TRiderFabric;
begin
  C:=TRiderFabric.Create(Root,1.8);C.Free;
end;

procedure TRiderFabric.CaptureSimulation(var State:TFabricSimulationState);
var I:Integer;
begin
  State.Atlas:=FGarmentTexture.Generation;State.Garment:=FGarment;State.Recipe:=FRecipe;
  State.GarmentBlend:=FGarmentBlend;
  State.HemPull:=FHemPull;
  State.StartHemPull:=FStartHemPull;
  State.AdjustTime:=FAdjustTime;
  State.AdjustActive:=FAdjustActive;
  State.GarmentExplicit:=FGarmentExplicit;
  State.LastGarment:=FLastGarment;
  State.Stretch:=FStretch;
end;

procedure TRiderFabric.RestoreSimulation(const State:TFabricSimulationState);
var I:Integer;
begin
  FGarmentTexture.UseGeneration(State.Atlas);FGarment:=State.Garment;FRecipe:=State.Recipe;
  if State.Atlas<>nil then FAtlas:=State.Atlas.Image;
  FGarmentBlend:=State.GarmentBlend;
  FHemPull:=State.HemPull;
  FStartHemPull:=State.StartHemPull;
  FAdjustTime:=State.AdjustTime;
  FAdjustActive:=State.AdjustActive;
  FGarmentExplicit:=State.GarmentExplicit;
  FLastGarment:=State.LastGarment;
  FStretch:=State.Stretch;
  for I:=Low(FStretch) to High(FStretch) do FStretchValues[I]:=FStretch[I];
end;
end.
