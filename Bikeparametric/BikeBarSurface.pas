{ An integrated drop bar from the bike library uses one mesh with no UVs.
  Evaluate the wrapping in the original handlebar axes, after isolating
  the bike-fit stem translation. Leave custom assets and their materials alone. }
unit BikeBarSurface;
{$mode objfpc}{$H+}

interface
uses CastleVectors,X3DNodes;

procedure FinishDropBar(Root: TX3DRootNode; const URL:string; const Shift:TVector3);

implementation
uses SysUtils,Math,CastleRenderOptions,X3DFields,SceneDaylight,CastleEffectSharing;

const
  TapeVS=
    'uniform mat4 bt_model;varying vec3 bt_coord;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'#10+
    ' bt_coord=(bt_model*p).xyz;}'#10;
  TapeFS=
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'varying vec3 bt_coord;uniform vec4 rz_daylight,bt_cap;'#10+
    'vec3 bt_normal=vec3(0,1,0),bt_view=vec3(0,0,1);'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' bt_normal=normalize(direction_eye_to_world_space(n));'#10+
    ' bt_view=normalize(direction_eye_to_world_space(-p.xyz));}'#10+
    'void PLUG_material_occlusion(inout vec4 c){'#10+
    ' vec3 p=bt_coord;p.z=abs(p.z);'#10+
    ' float shell=smoothstep(.066,.084,p.x);'#10+
    ' float joint=p.y-.034-.41*(p.x-.127);'#10+
    ' float blade=smoothstep(.084,.102,p.x);'#10+
    ' float lever=blade*(1.-smoothstep(-.001,.001,joint));'#10+
    ' float footprint=max(.00001,max(length(dFdx(bt_coord)),length(dFdy(bt_coord))));'#10+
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
    ' // Suppress stretched lines where the tape dives under the hood.'#10+
    ' tape*=1.-smoothstep(.007,.026,p.y)*(1.-smoothstep(.039,.061,p.y))*smoothstep(.025,.051,p.x);'#10+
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
    ' vec3 resin=c.rgb+rubber+sheen;'#10+
    ' vec3 base=resin*(1.-.4*cut+.17*edge+.20*fibre*tape);'#10+
    ' if(footprint<.0045){'#10+
    '   float px=max(footprint,.00008);'#10+
    '   float fine=1.-smoothstep(.00068,.0022,px);'#10+
    '   float visibleDetail=1.-smoothstep(.0022,.0045,px);'#10+
    '   // Stipple in the tape, separate knurled rubber on the hood.'#10+
    '   float grip=sin(p.x*1820.+p.y*830.+p.z*180.)*sin(p.y*1840.-p.x*600.+p.z*630.);'#10+
    '   float ridge=sin(2230.*(p.x+p.y*.41+p.z*.26));'#10+
    '   float lining=(.44*grip+.34*ridge)*fine+.22*fibre;'#10+
    '   base*=1.+tape*.044*grip*fine;'#10+
    '   vec3 hood=(resin*.79+light*vec3(.007,.007,.008))*(1.+.21*lining);'#10+
    '   float side=smoothstep(.003,.011,abs(p.z-(.176-.075*p.y)));'#10+
    '   float sideInset=p.y-.054-.28*(p.x-.104);'#10+
    '   float printArea=(1.-smoothstep(.017,.019,abs(p.x-.095)))*side;'#10+
    '   float emboss=(1.-smoothstep(.0003,.0009+px*.45,abs(sideInset)))*printArea;'#10+
    '   hood*=1.-.33*emboss;'#10+
    '   float seam=1.-smoothstep(.0006,.0016+px*.33,abs(joint));'#10+
    '   float graphite=.5+.5*grip*fine;'#10+
    '   vec3 alloy=vec3(.68,.70,.74)*resin+env*(.042+.20*fres);'#10+
    '   float paddleEdge=p.x-(.123+.17*p.y+7.6*p.y*p.y);'#10+
    '   float paddle=1.-smoothstep(.0,.002,paddleEdge);'#10+
    '   float divide=1.-smoothstep(.0003,.0013+.43*px,abs(paddleEdge));'#10+
    '   float under=1.-smoothstep(-.008,.011,p.y);'#10+
    '   alloy*=1.-under*(paddle*(.32+.14*graphite)+.73*divide);'#10+
    '   vec3 panel=mix(hood,alloy,lever);'#10+
    '   panel*=1.-.77*seam*blade;'#10+
    '   panel+=.08*env*blade*(1.-smoothstep(.0002,.0014+px,abs(joint+.0017)));'#10+
    '   // Flush pivot and recessed hex socket on the lever cheek.'#10+
    '   vec2 pivot=p.xy-vec2(.127,.045);'#10+
    '   float r=length(pivot);'#10+
    '   float ring=side*(1.-smoothstep(.0043,.0051+.45*px,r));'#10+
    '   float slot=max(abs(pivot.y),dot(abs(pivot),vec2(.8660254,.5)));'#10+
    '   float hole=1.-smoothstep(.0012,.0018+.28*px,slot);'#10+
    '   float bevel=(1.-smoothstep(.0001,.00072+.35*px,abs(r-.0036)));'#10+
    '   vec3 pin=env*(.18+.23*bevel+.13*smoothstep(-.002,.003,pivot.y))*(1.-.89*hole);'#10+
    '   panel=mix(panel,pin,ring);'#10+
    '   base=mix(base,panel,shell*visibleDetail);'#10+
    '   if(bt_cap.w>.5){'#10+
    '     vec3 k=bt_coord-bt_cap.xyz;'#10+
    '     if(abs(k.x)<.019 && abs(k.z)<.019 && k.y-.072*k.x>.0002){'#10+
    '       vec2 q=k.xz;float d=length(q);'#10+
    '       float bolt=1.-smoothstep(.00510-.49*px,.00535+.49*px,d);'#10+
    '       float recess=1.-smoothstep(.00017,.00057+.41*px,abs(d-.00559));'#10+
    '       vec2 h=abs(q);'#10+
    '       float socket=max(h.y,dot(h,vec2(.8660254,.5)));'#10+
    '       float inset=1.-smoothstep(.00223-.40*px,.00250+.48*px,socket);'#10+
    '       float bevel=1.-smoothstep(.00005,.00039+.32*px,abs(socket-.00264));'#10+
    '       float groove=1.-smoothstep(.00014,.00043+.4*px,abs(d-.01479));'#10+
    '       vec3 metal=env*(.40+.24*bevel+.15*smoothstep(-.0038,.0038,q.y));'#10+
    '       metal*=1.-.93*inset;'#10+
    '       vec3 plate=mix(base*(.76-.25*groove)+env*(.035+.13*fres),metal,bolt);'#10+
    '       float cap=1.-smoothstep(.01728,.0178+.25*px,d);'#10+
    '       base=mix(base,plate*(1.-.73*recess),cap*visibleDetail);'#10+
    '     }'#10+
    '   }'#10+
    ' }'#10+
    ' c.rgb=base;}'#10;

{ The library's one-piece stem came with a through bore. Revolve a
  seated, chamfered cap around its measured axis in model metres. The
  fork_stock anchor and these rings lie behind the stem fitting gradient.
  The same vertices are used for depth, colour and ray queries. }
function CloseSteerer(Shape:TShapeNode;const Model:TMatrix4;out Center:TVector3):Boolean;
const
  Sections=20;
  Radius:array[0..6] of Single=(0.01775,0.01775,0.01710,0.01490,0.00645,0.00565,0.00510);
  Height:array[0..6] of Single=(-0.0040,0.00052,0.00126,0.00188,0.00246,0.00210,0.00209);
  Slope:array[0..6] of Single=(1,0.929,0.49,0.159,0,-0.23,0);
var G:TIndexedTriangleSetNode;C:TCoordinateNode;Norm:TNormalNode;
    Inv,BackNormal:TMatrix4;
    V,U,Up,Side:TVector3;Start,Last,A,B,J,K:Integer;
  procedure Vertex(const P,N:TVector3);
  begin
    C.FdPoint.Items.Add(Inv.MultPoint(P));
    Norm.FdVector.Items.Add(BackNormal.MultDirection(N).Normalize);
  end;
  procedure Tri(I,J,K:Integer);
  begin
    G.FdIndex.Items.Add(I);G.FdIndex.Items.Add(J);G.FdIndex.Items.Add(K);
  end;
begin
  Result:=False;
  if not (Shape.Geometry is TIndexedTriangleSetNode) then Exit;
  G:=TIndexedTriangleSetNode(Shape.Geometry);
  if not (G.Coord is TCoordinateNode) or not (G.Normal is TNormalNode) or
     (G.Color<>nil) or (G.TexCoord<>nil) or (G.FdAttrib.Count<>0) then Exit;
  C:=TCoordinateNode(G.Coord);Norm:=TNormalNode(G.Normal);
  Start:=C.FdPoint.Count;
  if (Start<>812) or (G.FdIndex.Count<>4872) or (Norm.FdVector.Count<>Start) then Exit;
  if (Model.MultPoint(C.FdPoint.Items[425])-Vector3(-0.12751,0.07770,-0.00477)).Length>0.0003 then Exit;
  if not Model.TryInverse(Inv) then Exit;
  BackNormal:=Model.Transpose;
  Center:=Vector3(-0.14170,0.07679,0);
  Up:=Vector3(-0.072,1,0).Normalize;Side:=Vector3(0,0,1);
  U:=TVector3.CrossProduct(Up,Side);
  Last:=Start+Sections*Length(Radius);
  C.FdPoint.Items.Capacity:=Last+1;
  Norm.FdVector.Items.Capacity:=Last+1;
  G.FdIndex.Items.Capacity:=G.FdIndex.Count+3*Sections*(2*Length(Radius)-1);
  for K:=0 to High(Radius) do
    for J:=0 to Sections-1 do begin
      V:=U*Cos(2*Pi*J/Sections)+Side*Sin(2*Pi*J/Sections);
      Vertex(Center+V*Radius[K]+Up*Height[K],V*Slope[K]+Up*Sqrt(1-Sqr(Slope[K])));
      A:=Start+K*Sections+J;B:=Start+K*Sections+(J+1) mod Sections;
      if K<High(Radius) then begin
        Tri(A,A+Sections,B);Tri(B,A+Sections,B+Sections);
      end else Tri(A,Last,B);
    end;
  Vertex(Center+Up*Height[High(Height)],Up);
  Result:=True;
end;

type
  TBarFinisher=class
    Integrated:Boolean;
    Shift:TVector3;
    function Visit(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
      ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
  end;

function TBarFinisher.Visit(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
  ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
var App:TAppearanceNode;Eff:TEffectNode;VS,FS:TEffectPartNode;M:TMatrix4;I:Integer;Center:TVector3;Cap:TVector4;
begin
  Result:=nil;
  App:=TShapeNode(Node).Appearance;
  if (App=nil) or (App.Texture<>nil) then Exit;
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='WrappedDropBar' then Exit;
  M:=TranslationMatrix(-Shift)*Stack.Top.Transformation.Transform;
  Cap:=Vector4(0,0,0,0);
  if Integrated and CloseSteerer(TShapeNode(Node),Stack.Top.Transformation.Transform,Center) then
    Cap:=Vector4(Center.X-Shift.X,Center.Y-Shift.Y,Center.Z-Shift.Z,1);
  Eff:=TEffectNode.Create;Eff.X3DName:='WrappedDropBar';App.FdEffects.Add(Eff);
  Eff.Language:=slGLSL;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Eff.AddCustomField(TSFMatrix4f.Create(Eff,True,'bt_model',M));
  Eff.AddCustomField(TSFVec4f.Create(Eff,True,'bt_cap',Cap));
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
    Visitor.Integrated:=SameText(URL,'bike/dropbar.glb');
    Root.Traverse(TShapeNode,@Visitor.Visit);
  finally Visitor.Free end;
end;
end.
