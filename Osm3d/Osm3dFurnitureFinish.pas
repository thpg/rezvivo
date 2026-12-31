unit Osm3dFurnitureFinish;
{$mode objfpc}{$H+}
interface
uses X3DNodes,Osm3dGeomMesh,Osm3dStaticGeometry;

{ Only the opaque street-furniture batch uses these face coordinates. }
function PrepareFurnitureFaces(Mesh:TMesh):TStaticFloatArray;
procedure AttachPreparedFurnitureFinish(Shape:TShapeNode;var Values:TStaticFloatArray);
procedure AttachFurnitureFinish(Shape:TShapeNode;Mesh:TMesh);

implementation
uses X3DFields,CastleRenderOptions,CastleVectors,CastleEffectSharing;

const
  BoardShader=
    'varying vec3 vFurniture;'+#10+
    'float rzBoardHash(vec2 p){'+#10+
    '    vec3 n=fract(vec3(p.xyx)*vec3(.1031,.1030,.0973));'+#10+
    '    n+=dot(n,n.yzx+33.33);'+#10+
    '    return fract((n.x+n.y)*n.z);'+#10+
    '}'+#10+
    'float rzBoardNoise(vec2 p){'+#10+
    '    vec2 cell=floor(p);'+#10+
    '    vec2 f=fract(p);'+#10+
    '    f=f*f*(3.-2.*f);'+#10+
    '    return mix(mix(rzBoardHash(cell),rzBoardHash(cell+vec2(1.,0.)),f.x),'+#10+
    '               mix(rzBoardHash(cell+vec2(0.,1.)),rzBoardHash(cell+vec2(1.)),f.x),f.y);'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal){'+#10+
    '    vec2 uv=vFurniture.xy;'+#10+
    '    vec2 dx=dFdx(uv),dy=dFdy(uv);'+#10+
    '    float token=floor(vFurniture.z+.5);'+#10+
    '    if(token<3.5)return;'+#10+
    '    if(token<7.5){'+#10+
    '        vec2 p=uv*vec2(3.12,1.52);'+#10+
    '        float px=max(length(dx*vec2(3.12,1.52)),length(dy*vec2(3.12,1.52)));'+#10+
    '        float dust=rzBoardNoise(p*6.);'+#10+
    '        float rough=(rzBoardHash(floor(p*320.))-.5)*(1.-smoothstep(.001,.008,px));'+#10+
    '        float w=abs(fract(p.x/.78+.5)-.5)*.78;'+#10+
    '        float seam=(1.-smoothstep(.001,.006+px,w))*min(1.,.005/max(px,.0001));'+#10+
    '        color.rgb*=vec3(.644,.615,.512)*(.86+.24*dust+.27*rough-.27*seam);'+#10+
    '        return;'+#10+
    '    }'+#10+
    '    bool endcap=token>70.;'+#10+
    '    bool face=token>36. && !endcap;'+#10+
    '    float board=mod(token,32.);'+#10+
    '    float seed=fract(.34613*board);'+#10+
    '    vec3 wood=mix(vec3(.48,.225,.098),vec3(.82,.427,.214),seed);'+#10+
    '    vec2 scale=endcap?vec2(.085,.04):vec2(1.69,face?.097:.04);'+#10+
    '    vec2 p=scale*(uv-.5);'+#10+
    '    float px=max(max(length(scale*dx),length(scale*dy)),.0001);'+#10+
    '    if(px<.08){'+#10+
    '        float id=seed*13.;'+#10+
    '        float knot=rzBoardNoise(vec2(p.x*3.1,p.y*11.)+id);'+#10+
    '        float fig=p.y+.0031*sin(p.x*9.+id)+.009*knot;'+#10+
    '        float fibres=rzBoardNoise(vec2(p.x*8.6+id,fig*74.+id));'+#10+
    '        float dark=rzBoardNoise(vec2(p.x*19.+id,fig*219.+id));'+#10+
    '        vec2 edge=scale*(.5-abs(uv));'+#10+
    '        float roundEdge=1.-smoothstep(.001,.004+px*.83,min(edge.x,edge.y));'+#10+
    '        wood*=1.+(1.-smoothstep(.003,.076,px))*(.21*(knot-.5)+.28*(fibres-.5));'+#10+
    '        wood*=1.+(1.-smoothstep(.001,.012,px))*.22*(dark-.5);'+#10+
    '        wood*=1.+roundEdge*min(1.,.004/px)*(.125+.12*sign(p.y));'+#10+
    '        if(face && px<.026){'+#10+
    '            vec2 delta=vec2(abs(p.x)-.635,p.y);'+#10+
    '            float r=length(delta);'+#10+
    '            float f=min(1.,.006/px);'+#10+
    '            wood*=1.-.55*f*(1.-smoothstep(.006,.010+px,r));'+#10+
    '            vec3 cap=vec3(.54,.55,.49)*(1.-clamp(delta.y*95.,-.36,.36));'+#10+
    '            wood=mix(wood,cap,f*(1.-smoothstep(.004,.006+px,r)));'+#10+
    '        }'+#10+
    '    }'+#10+
    '    color.rgb*=wood;'+#10+
    '}';

function PrepareFurnitureFaces(Mesh:TMesh):TStaticFloatArray;
var I,Tag:Integer;UV:TVector2;
begin
  Result:=nil;
  if Mesh=nil then Exit;
  SetLength(Result,Mesh.VertexCount*3);
  for I:=0 to Mesh.VertexCount-1 do begin
    UV:=Mesh.VertexAt[I].UV;
    { Keep the integer face key constant over both triangles. }
    Tag:=Trunc(UV.X*0.5)*2;
    Result[3*I]:=UV.X-Tag; Result[3*I+1]:=UV.Y; Result[3*I+2]:=Tag;
  end;
end;

procedure AttachFurnitureFinish(Shape:TShapeNode;Mesh:TMesh);
var Values:TStaticFloatArray;
begin
  if (Mesh=nil) or (Shape=nil) then Exit;
  Values:=PrepareFurnitureFaces(Mesh);
  AttachPreparedFurnitureFinish(Shape,Values);
end;

procedure AttachPreparedFurnitureFinish(Shape:TShapeNode;var Values:TStaticFloatArray);
var Geo:TIndexedFaceSetNode;Attribute:TFloatVertexAttributeNode;
    Effect:TEffectNode;Vertex,Fragment:TEffectPartNode;
begin
  if (Shape=nil) or not (Shape.Geometry is TIndexedFaceSetNode) then Exit;
  Geo:=TIndexedFaceSetNode(Shape.Geometry);
  Attribute:=TFloatVertexAttributeNode.Create;
  Attribute.NameField:='rzFurnitureFace';Attribute.NumComponents:=3;
  ConsumeStaticField(Attribute.FdValue,Values);Geo.FdAttrib.Add(Attribute);
  Effect:=TEffectNode.Create; Effect.Language:=slGLSL;
  Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
  Vertex.Contents:='attribute vec3 rzFurnitureFace; varying vec3 vFurniture;'+#10+
    'void PLUG_vertex_object_space(const vec4 p,const vec3 n){vFurniture=rzFurnitureFace;}';
  Fragment:=TEffectPartNode.Create; Fragment.ShaderType:=stFragment;
  Fragment.Contents:=BoardShader;
  Effect.SetParts([Vertex,Fragment]);
  ShareEffectProgram(Effect);
  TAppearanceNode(Shape.Appearance).SetEffects([Effect]);
end;

end.
