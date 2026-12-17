{ An integrated drop bar from the bike library uses one mesh with no UVs.
  Evaluate the wrapping in the original handlebar axes, after isolating
  the bike-fit stem translation. Leave custom assets and their materials alone. }
unit BikeBarSurface;
{$mode objfpc}{$H+}

interface
uses CastleVectors,X3DNodes;

procedure FinishDropBar(Root: TX3DRootNode; const URL:string; const Shift:TVector3);

implementation
uses SysUtils,CastleRenderOptions,X3DFields,SceneDaylight,CastleEffectSharing;

const
  TapeVS=
    'uniform mat4 bt_model;varying vec3 bt_coord;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'#10+
    ' bt_coord=(bt_model*p).xyz;}'#10;
  TapeFS=
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'varying vec3 bt_coord;uniform vec4 rz_daylight;'#10+
    'vec3 bt_normal=vec3(0,1,0),bt_view=vec3(0,0,1);'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' bt_normal=normalize(direction_eye_to_world_space(n));'#10+
    ' bt_view=normalize(direction_eye_to_world_space(-p.xyz));}'#10+
    'void PLUG_material_occlusion(inout vec4 c){'#10+
    ' vec3 p=bt_coord;p.z=abs(p.z);'#10+
    ' float lever=smoothstep(.082,.103,p.x)*(1.-smoothstep(.032,.050,p.y));'#10+
    ' float tape=smoothstep(.043,.046,p.z)*(1.-smoothstep(.058,.071,p.x));'#10+
    ' float drop=1.-smoothstep(.021,.036,p.y);'#10+
    ' vec2 v=vec2(max(.0001,p.x+.004),p.y+.007);'#10+
    ' float radius=.063,angle=atan(v.y,v.x);'#10+
    ' float below=radius*(angle+1.57079633)+min(p.x+.004,0.);'#10+
    ' float a=p.z-.158,b=p.x+.018;'#10+
    ' float above=.5*(a+b+length(vec2(a-b,.024)));'#10+
    { The edge runs diagonally across the tube. Resolve the underlap and
      its turned edge separately, then lose the seam below two pixels. }
    ' float u=mix(above+.23*p.y,below+.22*p.z,drop)/.018;'#10+
    ' float fw=max(.002,fwidth(u)),d=abs(fract(u+.5)-.5);'#10+
    ' float close=(1.-smoothstep(.18,.48,fw))*tape;'#10+
    ' float cut=close*(1.-smoothstep(.017-.5*fw,.058+.5*fw,d));'#10+
    ' float edge=close*(1.-smoothstep(.008,.066+.45*fw,abs(fract(u+.564)-.5)));'#10+
    ' vec3 g=p*vec3(405.,472.,438.);'#10+
    ' float texel=max(max(fwidth(g.x),fwidth(g.y)),fwidth(g.z));'#10+
    ' vec3 grain=fract(floor(g)*vec3(.1031,.1030,.0973));'#10+
    ' grain+=dot(grain,grain.yxz+33.33);'#10+
    ' float fibre=(fract((grain.x+grain.y)*grain.z)-.5)*(1.-smoothstep(.36,1.3,texel));'#10+
    ' vec3 n=bt_normal;float nv=min(1.,abs(dot(n,bt_view)));'#10+
    ' float fres=1.-nv;fres*=fres;fres*=fres;'#10+
    ' float sky=smoothstep(-.24,.26,reflect(-bt_view,n).y);'#10+
    ' vec3 light=mix(vec3(1.),vec3(1.,.84,.71),rz_daylight.x);'#10+
    ' light=mix(light,vec3(.09,.13,.21),rz_daylight.y);'#10+
    ' vec3 env=mix(vec3(.12,.115,.11),vec3(.48,.57,.67),sky)*light;'#10+
    ' vec3 rubber=light*vec3(.024,.025,.028)*(.76+.39*n.y);'#10+
    ' vec3 sheen=env*(mix(.034,.145,lever)+(.107+.31*lever)*fres);'#10+
    ' c.rgb=(c.rgb+rubber+sheen)*(1.-.4*cut+.17*edge+.23*fibre*tape);}'#10;

type
  TBarFinisher=class
    Shift:TVector3;
    function Visit(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
      ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
  end;

function TBarFinisher.Visit(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
  ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
var App:TAppearanceNode;Eff:TEffectNode;VS,FS:TEffectPartNode;M:TMatrix4;I:Integer;
begin
  Result:=nil;
  App:=TShapeNode(Node).Appearance;
  if (App=nil) or (App.Texture<>nil) then Exit;
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='WrappedDropBar' then Exit;
  M:=TranslationMatrix(-Shift)*Stack.Top.Transformation.Transform;
  Eff:=TEffectNode.Create;Eff.X3DName:='WrappedDropBar';App.FdEffects.Add(Eff);
  Eff.Language:=slGLSL;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Eff.AddCustomField(TSFMatrix4f.Create(Eff,True,'bt_model',M));
  BindDaylight(Eff);
  VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;VS.Contents:=TapeVS;
  FS:=TEffectPartNode.Create;FS.ShaderType:=stFragment;FS.Contents:=TapeFS;
  Eff.SetParts([VS,FS]);ShareEffectProgram(Eff);
end;

procedure FinishDropBar(Root:TX3DRootNode;const URL:string;const Shift:TVector3);
var Visitor:TBarFinisher;
begin
  if (Root=nil) or not (SameText(URL,'bike/dropbar.glb') or
    SameText(URL,'bike/dropbar-classic.glb')) then Exit;
  Visitor:=TBarFinisher.Create;
  try
    Visitor.Shift:=Shift;
    Root.Traverse(TShapeNode,@Visitor.Visit);
  finally Visitor.Free end;
end;
end.
