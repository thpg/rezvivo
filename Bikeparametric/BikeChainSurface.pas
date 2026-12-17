{ An unwrapped metric strip along the selected gear, including both
  jockey wheels. There are no per-link transforms or moving vertices. }
unit BikeChainSurface;
{$mode objfpc}{$H+}

interface
uses CastleVectors,X3DFields,BikeParametric;

function BuildChainSurface(Ctx:TBikeBuildContext;const Path:array of TVector3;
  Detail:Integer):TSFFloat;

implementation
uses Math,X3DNodes,CastleRenderOptions,SceneDaylight,CastleEffectSharing,
  BikeSurfaceMaterial;

const
  Pitch=0.0127;
  HalfHeight=0.00414;
  HalfWidth=0.00278;
  { The rollers lie inside the narrowest part of the shaped side
    plates. An outer cap at the pin radius floats over the cutouts. }
  RollerEnvelope=0.675;
  LinkVS=
    'attribute vec2 driveChainUV;varying vec2 linkUV;'#10+
    'uniform float chainTravel;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'#10+
    ' linkUV=driveChainUV+vec2(chainTravel,0.);}'#10;
  LinkFS=
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'uniform vec4 rz_daylight;varying vec2 linkUV;'#10+
    'float chainPolish=0.;'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' vec3 r=direction_eye_to_world_space(reflect(normalize(p.xyz),normalize(n)));'#10+
    ' chainPolish=smoothstep(-.28,.72,r.y);}'#10+
    'void PLUG_material_occlusion(inout vec4 c){'#10+
    ' vec2 w=max(fwidth(linkUV),vec2(.0001));'#10+
    ' float detail=1.-smoothstep(.122,.47,max(w.x,.26*w.y));'#10+
    ' float metal=.71,polish=.15;'#10+
    ' if(detail>0.){'#10+
    '   float dx=fract(linkUV.x+.5)-.5,x=abs(dx);'#10+
    '   float edge=clamp(.65*max(w.x,.31*w.y),.004,.15);'#10+
    '   if(linkUV.y<2.){'#10+
    '     float y=linkUV.y*.326,ay=abs(y);'#10+
    '     float radius=length(vec2(x,y));'#10+
    '     float outline=.318-.092*smoothstep(.036,.391,x);'#10+
    '     if(ay>mix(.327,outline,detail))discard;'#10+
    '     float rim=1.-smoothstep(.017-edge,.042+edge,outline-ay);'#10+
    '     float recess=1.-smoothstep(.095-edge,.116+edge,radius);'#10+
    '     float pin=1.-smoothstep(.071-edge,.084+edge,radius);'#10+
    '     float stamp=1.-smoothstep(.007-edge,.020+edge,abs(radius-.164));'#10+
    '     float rimLight=smoothstep(-.05,.17,y-.45*dx);'#10+
    '     float pinLight=smoothstep(-.069,.052,y-.39*dx);'#10+
    '     float joint=1.-smoothstep(.007-edge,.015+edge,abs(x-.303+ay*ay*1.78));'#10+
    '     metal=mix(.99-.11*y-.28*joint,.32,recess)+.58*pin-.12*stamp;'#10+
    '     metal*=1.-rim*(.31-.23*rimLight);'#10+
    '     polish=.094+rim*(.14+.77*rimLight)+pin*(.07+.53*pinLight)+.17*stamp*rimLight;'#10+
    '   }else{'#10+
    '     float y=abs(linkUV.y-4.);'#10+
    '     float plates=smoothstep(.57,.74,y);'#10+
    '     float roller=1.-smoothstep(.265-edge,.294+edge,x);'#10+
    '     if(detail>.72&&y<.56&&x>.30)discard;'#10+
    '     metal=mix(.09+.46*roller,.65,plates);'#10+
    '     polish=plates*.41+(1.-smoothstep(.0,.21,x))*.28;'#10+
    '   }'#10+
    '   metal=mix(.71,metal,detail);polish=mix(.15,polish,detail);'#10+
    ' }'#10+
    ' vec3 tint=mix(vec3(1.),vec3(1.,.79,.61),rz_daylight.x);'#10+
    ' tint=mix(tint,vec3(.075,.115,.175),rz_daylight.y);'#10+
    ' c.rgb=c.rgb*metal+tint*((.034+.093*chainPolish)*metal+polish*(.29+.26*chainPolish));}'#10;

function AddFinish(App:TAppearanceNode):TSFFloat;
var E:TEffectNode;V,F:TEffectPartNode;
begin
  E:=TEffectNode.Create('SteelDriveChain');
  E.Language:=slGLSL;
  E.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Result:=TSFFloat.Create(E,True,'chainTravel',0);
  E.AddCustomField(Result);
  BindDaylight(E);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=LinkVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=LinkFS;
  E.SetParts([V,F]);ShareEffectProgram(E);App.FdEffects.Add(E);
end;

function BuildChainSurface(Ctx:TBikeBuildContext;const Path:array of TVector3;
  Detail:Integer):TSFFloat;
var
  Distance:array of Single;
  Radial:array of TVector3;
  Coord:TCoordinateNode;Geo:TIndexedFaceSetNode;
  UV:TFloatVertexAttributeNode;App:TAppearanceNode;
  Shape:TShapeNode;Root:TTransformNode;
  Prev,Next,Tangent,HZ:TVector3;
  I,N,Links:Integer;
  Scale:Single;
  procedure Vertex(const P:TVector3;U,V:Single);
  begin
    Coord.FdPoint.Items.Add(P);
    if UV<>nil then begin
      UV.FdValue.Items.Add(U);
      UV.FdValue.Items.Add(V);
    end;
  end;
  procedure Strip(Face:Integer;Across:Boolean);
  var J,K:Integer;Centre,Axis:TVector3;U,Y:Single;
  begin
    K:=Coord.FdPoint.Count;
    for J:=0 to N do begin
      Centre:=Ctx.O(Path[J]);
      if Across then begin
        Centre:=Centre+Radial[J]*(Face*RollerEnvelope);Axis:=HZ*Face;Y:=4;
      end else begin
        Centre:=Centre+HZ*Face;Axis:=Radial[J]*(-Face);Y:=0;
        if Face=0 then Axis:=-Radial[J];
      end;
      U:=Distance[J]*Scale;
      Vertex(Centre-Axis,U,Y-1);
      Vertex(Centre+Axis,U,Y+1);
      if J=N then Break;
      Geo.FdCoordIndex.Items.Add(K);
      Geo.FdCoordIndex.Items.Add(K+1);
      Geo.FdCoordIndex.Items.Add(K+3);
      Geo.FdCoordIndex.Items.Add(K+2);
      Geo.FdCoordIndex.Items.Add(-1);
      Inc(K,2);
    end;
  end;
begin
  Result:=nil;
  N:=High(Path);
  if (N<3) or (Detail<1) then Exit;
  SetLength(Distance,N+1);SetLength(Radial,N+1);
  Distance[0]:=0;
  for I:=1 to N do
    Distance[I]:=Distance[I-1]+(Path[I]-Path[I-1]).Length;
  if Distance[N]<Pitch then Exit;
  { Close at a whole pair of links. The start and end vertices are
    coincident in space and differ by an exact integer in texture space. }
  Links:=2*Max(1,Round(Distance[N]/(2*Pitch)));
  Scale:=Links/Distance[N];
  for I:=0 to N-1 do begin
    Prev:=Path[I]-Path[(I+N-1) mod N];Prev.Z:=0;
    Next:=Path[I+1]-Path[I];Next.Z:=0;
    Tangent:=Prev/Max(Prev.Length,1e-6)+Next/Max(Next.Length,1e-6);
    Radial[I]:=Vector3(-Tangent.Y,Tangent.X,0)*(HalfHeight/Max(1e-6,Tangent.Length));
  end;
  Radial[N]:=Radial[0];HZ:=Vector3(0,0,HalfWidth);
  Geo:=TIndexedFaceSetNode.Create;
  Coord:=TCoordinateNode.Create;Geo.Coord:=Coord;
  Geo.Solid:=Detail>=2;
  UV:=nil;
  if Detail>=2 then begin
    UV:=TFloatVertexAttributeNode.Create;
    UV.NameField:='driveChainUV';UV.NumComponents:=2;Geo.FdAttrib.Add(UV);
    Strip(1,False);Strip(-1,False);
    Strip(1,True);Strip(-1,True);
    App:=CreateBikeSurfaceMaterial(Vector3(0.245,0.23,0.218),Vector3(0.32,0.33,0.35),0.52,bsfPlain);
    Result:=AddFinish(App);
  end else begin
    Strip(0,False);
    App:=CreateBikeSurfaceMaterial(Vector3(0.165,0.16,0.154),Vector3(0.13,0.14,0.15),0.42,bsfPlain);
  end;
  Shape:=TShapeNode.Create('DriveChain');Shape.Geometry:=Geo;Shape.Appearance:=App;
  Root:=TTransformNode.Create;Root.AddChildren(Shape);
  Ctx.Add(Root);
end;
end.
