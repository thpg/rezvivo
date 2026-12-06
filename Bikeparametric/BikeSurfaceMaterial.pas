{ Bicycle finishes share the host's optional reflection pass through a small
  bridge. No per-bike captures; normal lighting supplies direct sunlight. }
unit BikeSurfaceMaterial;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes;
type
  TBikeSurfaceFinish = (bsfPlain, bsfMetalflake, bsfChrome, bsfPaint);
  TBikeColorRole = (bcrNone, bcrFrame, bcrAccent, bcrRim, bcrSuspension);
  TBikeReflectionBinder = procedure(Effect:TEffectNode);
{ Optional application bridge. Standalone editors keep the environment
  fallback and do not depend on the world's renderer or OpenGL resources. }
procedure RegisterBikeReflectionShader(const Shader:String;Binder:TBikeReflectionBinder);
function CreateBikeSurfaceMaterial(const Color, Spec: TVector3;
  Shininess: Single; Finish: TBikeSurfaceFinish;
  Role:TBikeColorRole=bcrNone): TAppearanceNode;
function BikeColorMaterialName(Role:TBikeColorRole):String;
implementation
uses SysUtils, X3DFields, CastleRenderOptions, CastleEffectSharing;
var ReflectionShader:String;ReflectionBinder:TBikeReflectionBinder;
const
  ReflectionFallback =
    'vec3 bike_environment(vec3 fallback){return fallback;}'#10+
    'bool bike_capturing(){return false;}'#10+
    'void bike_capture(inout vec4 color,vec3 n){}'#10;
  SurfaceFragment =
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'uniform float bike_surface_f0,bike_surface_roughness;'#10+
    'vec3 bike_surface_view=vec3(0,0,1),bike_surface_normal=vec3(0,1,0);'#10+
    'void bike_surface_eye(vec4 p,vec3 n){'#10+
    ' bike_surface_view=normalize(direction_eye_to_world_space(-p.xyz));'#10+
    ' bike_surface_normal=normalize(direction_eye_to_world_space(n));}'#10+
    'void PLUG_material_occlusion(inout vec4 color){'#10+
    ' if(bike_capturing())return;'#10+
    ' vec3 r=reflect(-bike_surface_view,bike_surface_normal);'#10+
    ' vec3 environment=mix(vec3(0.075,0.070,0.060),vec3(0.53,0.59,0.66),smoothstep(-0.12,0.16,r.y));'#10+
    ' environment+=vec3(0.20)*exp2(-abs(r.y-0.34)*18.0);'#10+
    ' environment=mix(environment,vec3(0.30,0.33,0.36),bike_surface_roughness*bike_surface_roughness);'#10+
    ' float sharp=1.0-smoothstep(0.20,0.65,bike_surface_roughness);'#10+
    ' vec3 reflected=mix(environment,bike_environment(environment),sharp);'#10+
    ' float nv=clamp(dot(bike_surface_normal,bike_surface_view),0.0,1.0);'#10+
    ' float fresnel=bike_surface_f0+(1.0-bike_surface_f0)*pow(1.0-nv,5.0);'#10+
    ' color.rgb+=reflected*fresnel;'#10+
    '}'#10+
    { The application supplies capture output after gamma/fog/tone mapping. }
    'void PLUG_fragment_end(inout vec4 color){bike_capture(color,bike_surface_normal);}'#10;
  SmoothSurfaceFragment =
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){bike_surface_eye(p,n);}'#10;
  PaintVertex =
    'varying vec3 bike_paint_position;'#10+
    'void PLUG_vertex_object_space(inout vec4 vertex,inout vec3 normal){'#10+
    ' bike_paint_position=vertex.xyz;}'#10;
  PaintFragment =
    'varying vec3 bike_paint_position;'#10+
    '#ifdef GL_ES'#10+
    'uniform highp mat3 castle_NormalMatrix;'#10+
    '#else'#10+
    'uniform mat3 castle_NormalMatrix;'#10+
    '#endif'#10+
    'float bike_flake=0.0;'#10+
    'vec3 bike_hash(vec3 p){p=fract(p*vec3(0.1031,0.1030,0.0973));'#10+
    ' p+=dot(p,p.yxz+33.33);return fract((p.xxy+p.yzz)*p.zyx);}'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    { Decorative flakes in 2.4 mm cells (the flakes themselves are smaller).
      Keep them anchored to the frame, and filter the contrast as the cells
      become subpixel. A smooth clear coat remains at riding distance.
      Legacy ES 2 retains a smooth metallic coat without derivative calls. }
    '#if !defined(GL_ES) || (__VERSION__ >= 300)'#10+
    ' vec3 q=bike_paint_position*420.0;vec3 footprint=fwidth(q);'#10+
    ' float pixel=max(footprint.x,max(footprint.y,footprint.z));'#10+
    ' float resolve=1.0-smoothstep(0.60,1.65,pixel);'#10+
    ' vec3 h=bike_hash(floor(q));vec3 local=fract(q)-0.5;'#10+
    ' float grain=1.0-smoothstep(0.22,0.52,length(local));'#10+
    ' bike_flake=grain*smoothstep(0.24,0.42,h.x)*resolve;'#10+
    { Perturb in a tangent frame derived from the actual surface. The grain
      is not emissive: it only catches the same lights as the base paint. }
    ' vec3 jitter=castle_NormalMatrix*(h-0.5);'#10+
    ' n=normalize(n+(jitter-n*dot(n,jitter))*bike_flake*0.50);'#10+
    '#endif'#10+
    ' bike_surface_eye(p,n);'#10+
    '}'#10+
    'void PLUG_material_specular(inout vec3 s){s=mix(s,vec3(0.75),bike_flake*0.75);}'#10+
    'void PLUG_material_shininess(inout float s){s=mix(s,96.0,bike_flake);}'#10+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal_eye){'#10+
    { A metal flake also scatters a little light through the tinted coat.
      This enters the lit material, not the final color: flakes stay dark
      in shadow instead of becoming self-lit white dots. }
    ' color.rgb*=1.0+0.28*bike_flake;}'#10;

procedure RegisterBikeReflectionShader(const Shader:String;Binder:TBikeReflectionBinder);
begin ReflectionShader:=Shader;ReflectionBinder:=Binder end;

function BikeColorMaterialName(Role:TBikeColorRole):String;
const Names:array[TBikeColorRole]of String=('','BikeColor_Frame','BikeColor_Accent','BikeColor_Rim','BikeColor_Suspension');
begin Result:=Names[Role] end;

function CreateBikeSurfaceMaterial(const Color, Spec: TVector3;
  Shininess: Single; Finish: TBikeSurfaceFinish;Role:TBikeColorRole): TAppearanceNode;
var Mat:TMaterialNode;Effect:TEffectNode;V,F:TEffectPartNode;Prefix:String;F0,Rough:Single;
begin
  Mat:=TMaterialNode.Create;
  Mat.DiffuseColor:=Color;Mat.SpecularColor:=Spec;Mat.Shininess:=Shininess;
  Mat.X3DName:=BikeColorMaterialName(Role);
  Result:=TAppearanceNode.Create;Result.Material:=Mat;
  if Finish=bsfPlain then Exit;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  Effect.X3DName:='BikeFinish'+IntToStr(Ord(Finish));
  Effect.AddCustomField(TSFInt32.Create(Effect,True,'bike_surface_finish',Ord(Finish)));
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  if ReflectionShader<>'' then Prefix:=ReflectionShader else Prefix:=ReflectionFallback;
  if Assigned(ReflectionBinder)then ReflectionBinder(Effect);
  if Finish=bsfChrome then begin F0:=0.72;Rough:=0.08 end
  else begin F0:=0.04;Rough:=0.28 end;
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'bike_surface_f0',F0));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'bike_surface_roughness',Rough));
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
  if Finish=bsfMetalflake then begin
    Mat.SpecularColor:=Vector3(0.40,0.40,0.40);Mat.Shininess:=0.66;
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=PaintVertex;
    F.Contents:=Prefix+SurfaceFragment+PaintFragment;Effect.SetParts([V,F]);
  end else if Finish=bsfChrome then begin
    { Keep diffuse low; a white diffuse plus reflection clips to flat white. }
    Mat.X3DName:='BikeChromeMaterial';
    Mat.DiffuseColor:=Vector3(0.12,0.13,0.14);
    Mat.SpecularColor:=Vector3(0.85,0.87,0.90);Mat.Shininess:=0.88;
    F.Contents:=Prefix+SurfaceFragment+SmoothSurfaceFragment;Effect.SetParts([F]);
  end else begin
    { Dielectric clear coat: the environment stays much weaker than chrome,
      while the regular lighting produces its direct solar highlight. }
    Mat.SpecularColor:=Vector3(0.35,0.35,0.35);Mat.Shininess:=0.65;
    F.Contents:=Prefix+SurfaceFragment+SmoothSurfaceFragment;Effect.SetParts([F]);
  end;
  ShareEffectProgram(Effect);
  Result.FdEffects.Add(Effect);
end;
end.
