{ Shared camera uniforms for the optional anime screen pass. All contours and
  light bands use the actual scene buffers. No actor is drawn a second time. }
unit GameAnime;
{$I castleconf.inc}
interface
uses CastleVectors, X3DFields, X3DNodes;

type
  TAnimeEffect = class
  private
    FView, FProjection: TSFMatrix4f;
    FDay: TSFVec4f;
    FSun, FEye, FWorld: TSFVec3f;
  public
    constructor Create(Shader: TComposedShaderNode);
    procedure Publish(const View, InverseProjection: TMatrix4;
      const Eye, ToSun: TVector3; const Daylight: TVector4; const World: TVector3);
  end;

function AnimeFragment: String;

implementation

function AnimeFragment: String;
const Body: String = {$I GameAnime.glsl.inc};
begin Result:=Body end;

constructor TAnimeEffect.Create(Shader: TComposedShaderNode);
begin
  inherited Create;
  {$ifdef OpenGLES}
  { CGE binds the depth texture on unit 1. Sample it at full precision on GLES. }
  Shader.AddCustomField(TSFInt32.Create(Shader, True, 'anime_depth', 1));
  {$endif}
  FProjection:=TSFMatrix4f.Create(Shader,True,'anime_inverse',TMatrix4.Identity);
  FView:=TSFMatrix4f.Create(Shader,True,'anime_view',TMatrix4.Identity);
  FEye:=TSFVec3f.Create(Shader,True,'anime_eye',Vector3(0,0,0));
  FSun:=TSFVec3f.Create(Shader,True,'anime_sun',Vector3(0,1,0));
  FWorld:=TSFVec3f.Create(Shader,True,'anime_world',Vector3(0,0,0));
  FDay:=TSFVec4f.Create(Shader,True,'anime_day',Vector4(0,0,0,0));
  Shader.AddCustomField(FProjection);
  Shader.AddCustomField(FView);
  Shader.AddCustomField(FEye);
  Shader.AddCustomField(FSun);
  Shader.AddCustomField(FDay);
  Shader.AddCustomField(FWorld);
end;

procedure TAnimeEffect.Publish(const View, InverseProjection: TMatrix4;
  const Eye, ToSun: TVector3; const Daylight: TVector4; const World: TVector3);
begin
  if not TMatrix4.PerfectlyEquals(FProjection.Value,InverseProjection) then FProjection.Send(InverseProjection);
  if not TMatrix4.PerfectlyEquals(FView.Value,View) then FView.Send(View);
  if not TVector3.PerfectlyEquals(FEye.Value,Eye) then FEye.Send(Eye);
  if not TVector3.PerfectlyEquals(FSun.Value,ToSun) then FSun.Send(ToSun);
  if not TVector3.PerfectlyEquals(FWorld.Value,World) then FWorld.Send(World);
  if not TVector4.PerfectlyEquals(FDay.Value,Daylight) then FDay.Send(Daylight);
end;

end.
