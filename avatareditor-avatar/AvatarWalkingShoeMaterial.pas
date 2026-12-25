unit AvatarWalkingShoeMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,TripoRig;
procedure ApplyWalkingShoe(Shape:TShapeNode;Rig:TTripoRig;Upper:Boolean;Loafer:Boolean=False);
implementation
uses Math,CastleVectors,X3DFields,CastleRenderOptions,RiderShaderSharing,RiderAnimeWardrobe;

const
  WalkingVS=
    'attribute vec4 walkingRest;varying vec4 awRest;'+#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){awRest=walkingRest;}'+#10;
  WalkingFS=AnimeShoeFS+#10+
    'varying vec4 awRest;'+#10+
    'float awLine(float d,float w,float a){'+#10+
    ' return 1.-smoothstep(w-a,w+a,abs(d));'+#10+
    '}'+#10+
    'float awHash(vec3 p){'+#10+
    ' p=fract(p*vec3(.1031,.1030,.0973));'+#10+
    ' p+=dot(p,p.yzx+33.33);'+#10+
    ' return fract((p.x+p.y)*p.z);'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' if(raDressed()){raClothColor=raSneaker(awRest);c.rgb=raClothColor;return;}'+#10+
    ' vec3 p=awRest.xyz;'+#10+
    ' float z=p.z,y=p.y,ax=abs(p.x-2.);'+#10+
    ' vec3 dp=fwidth(p);'+#10+
    ' float a=clamp(.42*max(dp.x,max(dp.y,dp.z)),.18,7.);'+#10+
    ' float fine=1.-smoothstep(.42,1.66,a);'+#10+
    ' float mid=1.-smoothstep(1.34,4.7,a);'+#10+
    ' float spring=29.+3.*(1.-smoothstep(-78.,-41.,z))+14.*smoothstep(112.,209.,z);'+#10+
    ' float base=y-spring,hem=base-19.-6.*(1.-smoothstep(-58.,70.,z));'+#10+
    ' vec3 dustGrid=p*vec3(.52,.39,.33);'+#10+
    ' float sand=awHash(floor(dustGrid));'+#10+
    ' vec3 q=fract(dustGrid)-.5;'+#10+
    ' float soil=(1.-smoothstep(7.,46.,base))*(.055+.055*fine*(sand-.5)+'+#10+
    '   .55*fine*smoothstep(.88,.975,sand)*(1.-smoothstep(.035,.22,dot(q,q))));'+#10+
    ' // Penny loafer. Work on the last so the moccasin seam crosses the'+#10+
    ' // toe and the projecting saddle follows the vamp as the foot rolls.'+#10+
    ' if(awRest.w>11.5){'+#10+
    '   float side=abs(p.x);'+#10+
    '   float lift=9.*smoothstep(100.,205.,z);'+#10+
    '   float welt=y-lift-53.;'+#10+
    '   if(awRest.w<12.5){'+#10+
    '     float panel=z+20.-.43*welt-.10*side;'+#10+
    '     float apron=length(vec2(side,1.04*max(0.,z-140.)))-44.5+.09*max(0.,95.-z);'+#10+
    '     float mask=smoothstep(43.,62.,z)*smoothstep(5.,17.,welt);'+#10+
    '     float saddle=max(abs(z-42.5)-11.8,9.-welt);'+#10+
    '     float slot=length(vec2(max(0.,side-7.5),z-42.5))-2.3;'+#10+
    '     float strap=1.-smoothstep(-a,a,saddle);'+#10+
    '     float dash=.58+.42*fine*smoothstep(-.40,.26,cos((z+.95*y+side)*1.61));'+#10+
    '     float flex=z-119.+.14*p.x+.003*side*side;'+#10+
    '     float waves=(awLine(flex,1.45,a)+.6*awLine(flex+10.+.14*p.x,1.18,a)'+#10+
    '       +.38*awLine(flex-15.,1.72,a))*smoothstep(13.,35.,welt);'+#10+
    '     float shadow=.62*mask*awLine(apron,1.4,a)+.49*awLine(panel,.86,a)'+#10+
    '       +.54*awLine(saddle,1.32,a)+.84*(1.-smoothstep(-a,a,slot))+.19*waves;'+#10+
    '     float raised=.37*mask*awLine(apron+2.6,1.35,a)+dash*('+#10+
    '       .92*mask*awLine(apron-2.8,.74,a)+.76*awLine(panel+3.1,.65,a)+.67*awLine(saddle+3.,.65,a));'+#10+
    '     float grain=(sand-.5)*.11+.034*sin(2.4*y+1.6*side+.72*z);'+#10+
    '     float leather=(.93-.21*strap-.14*(1.-smoothstep(-a,a,panel)))'+#10+
    '       *(.40+.60*smoothstep(-2.,8.,welt))*(1.-.20*smoothstep(169.,205.,z));'+#10+
    '     c.rgb*=vec3(1.05,.94,.86)*leather*max(.14,1.+mid*(raised-shadow)+fine*grain);'+#10+
    '   }else{'+#10+
    '     float trim=smoothstep(-10.-a,-8.+a,welt);'+#10+
    '     float arch=smoothstep(-14.,13.,z)*(1.-smoothstep(43.,73.,z));'+#10+
    '     float rib=awLine((fract((z+.24*p.x+.36*y)*.097)-.5)*10.3,1.06,a);'+#10+
    '     float lug=1.-smoothstep(-19.-a,-17.+a,welt);'+#10+
    '     float edge=.52*awLine(welt+2.6,1.1,a)-.68*awLine(welt+8.,1.,a);'+#10+
    '     c.rgb*=mix(vec3(.57,.53,.51),vec3(2.32,1.62,1.07),trim)'+#10+
    '       *max(.12,1.+mid*(edge-.46*rib*lug)-.59*arch*lug+.088*fine*(sand-.5));'+#10+
    '   }'+#10+
    ' }else if(awRest.w<.5){'+#10+
    '   float row=clamp((z-53.)/17.,0.,5.);'+#10+
    '   float off=ax-31.+1.6*row;'+#10+
    '   float eye=length(vec2(off,z-53.-17.*floor(row+.5)));'+#10+
    '   float lacePanel=max(abs(off)-7.2,abs(z-95.5)-50.);'+#10+
    '   float heel=z+21.-.31*hem-.17*ax;'+#10+
    '   float toe=174.-z-.0057*ax*ax+.32*hem;'+#10+
    '   float randY=hem-9.-.006*pow(abs(z-58.),1.8);'+#10+
    '   float facing=min(min(toe,heel),min(lacePanel,randY));'+#10+
    '   float insetMask=1.-smoothstep(-a,a,facing);'+#10+
    '   float rim=awLine(facing,.89,a);'+#10+
    '   float line=awLine(facing+3.,.43,a)*mix(.63,1.,smoothstep(-.25,.25,cos((y+z+p.x)*1.57)));'+#10+
    '   float tongue=1.-smoothstep(-a,a,max(off+7.7,abs(z-89.)-55.));'+#10+
    '   float diag=abs(z-37.-.59*hem);'+#10+
    '   float panel=(1.-smoothstep(8.,11.,diag))*smoothstep(29.,47.,ax)*(1.-smoothstep(78.,110.,y));'+#10+
    '   float crown=148.-.635*max(0.,z-36.)+.285*max(0.,z-108.);'+#10+
    '    float x0=p.x-2.;'+#10+
    '    float arc=x0+sign(x0)*smoothstep(4.,45.,ax)*.84*max(0.,crown-y);'+#10+
    '    vec2 st=vec2(arc,z+.13*y)*vec2(.269,.297);'+#10+
    '   st.x+=.5*mod(floor(st.y),2.);'+#10+
    '   vec2 uv=fract(st)-.5;'+#10+
    '   float stitch=1.-smoothstep(.11,.35,length(uv*vec2(1.23,.94)));'+#10+
    '   float mesh=fine*(1.-insetMask)*(.71*stitch-.104+.084*sin(4.5*y+3.1*z-.82*p.x));'+#10+
    '   float occlusion=awLine(eye,2.38,a);'+#10+
    '   float piping=awLine(eye-3.54,.71,a);'+#10+
    '   float shell=1.-.20*insetMask-.21*tongue-.14*panel-mesh;'+#10+
    '   shell*=1.+mid*(-.48*rim+.26*line-.75*occlusion+.57*piping);'+#10+
    '   shell*=.68+.32*smoothstep(-1.,8.,hem);'+#10+
    '   c.rgb*=max(.08,shell)*(1.-.18*mid*awLine(eye-4.35,.49,a));'+#10+
    ' }else if(awRest.w<1.5){'+#10+
    '   float edge=y-127.-.0028*(z+5.)*(z+5.)-.095*(z+5.);'+#10+
    '   c.rgb*=.72+.12*smoothstep(-9.,0.,edge)-.39*mid*awLine(edge,1.24,a)+.036*fine*sin(3.*z+.9*p.x);'+#10+
    ' }else if(awRest.w<2.5){'+#10+
    '   float lug=base-5.3-2.6*sin(.041*z)-2.*smoothstep(159.,194.,z);'+#10+
    '   float tire=1.-smoothstep(-a,a,lug);'+#10+
    '   float groove=awLine(lug-3.4,.74,a)*mid;'+#10+
    '   float rib=mid*awLine(6.7*abs(fract(.074*z+.017*p.x+.019*y)-.5),.54,.27*a);'+#10+
    '   float seam=mid*awLine(hem+2.,.85,a);'+#10+
    '   c.rgb*=mix(vec3(.86-.33*groove-.35*seam-.052*rib),vec3(.044,.045,.052)*(1.-.61*rib),tire);'+#10+
    ' }else if(awRest.w<3.5){'+#10+
    '   float rib=sin(57.*atan(z,p.x-5.));'+#10+
    '   float cuff=awLine(y-151.,1.2,a);'+#10+
    '   c.rgb*=.98+.09*fine*rib-.22*cuff*mid-.45*(1.-smoothstep(130.,150.,y));'+#10+
    ' }else if(awRest.w<4.5){'+#10+
    '   c.rgb*=1.08+fine*.13*sin(3.83*p.x+2.01*z);'+#10+
    ' }else if(awRest.w<5.5){'+#10+
    '   float binding=awLine(y+.012*ax*ax-154.,.75,a);'+#10+
    '   float thread=mid*awLine(ax-20.,1.,a);'+#10+
    '   c.rgb*=.78-.30*binding+.16*thread+.07*fine*sin(3.*p.x);'+#10+
    ' }else if(awRest.w<6.5){'+#10+
    '   // Treat welt, facing and collar as panels on the rest last.'+#10+
    '   // Stitching and scuffing fade below one display pixel.'+#10+
    '   float welt=base-27.5-2.*(1.-smoothstep(-18.,125.,z));'+#10+
    '   float toe=165.-z-.0057*p.x*p.x+.32*welt;'+#10+
    '   float heel=z+32.-.21*welt-.13*ax+.024*max(0.,welt-51.)*max(0.,welt-51.);'+#10+
    '   float randEdge=welt-10.-.0014*(z-76.)*(z-76.);'+#10+
    '   float edge=min(min(toe,heel),randEdge);'+#10+
    '   float instep=max(max(31.-ax,ax-40.),max(58.-z,88.-y-.18*z));'+#10+
    '   float tongue=max(54.-z,ax-24.);'+#10+
    '   float collar=y-204.-.11*z+.0015*(z+5.)*(z+5.);'+#10+
    '   float cuff=smoothstep(-3.-a,4.+a,collar);'+#10+
    '   float toeRubber=1.-smoothstep(-a,a,edge);'+#10+
    '   float stitches=awLine(edge+3.1,.55,a)*smoothstep(-.56,.03,cos(1.70*(z+y)+.86*ax));'+#10+
    '   float grain=(sand-.5)*.135+.056*sin(1.2*y+.82*z+.58*ax);'+#10+
    '   float groove=awLine(collar-9.,1.24,a)+.7*awLine(welt-4.,.7,a);'+#10+
    '   float relief=.61*awLine(edge,.79,a)+.50*awLine(collar,.97,a)+.34*awLine(instep,.82,a);'+#10+
    '   float crust=(1.-.30*toeRubber-.38*cuff)*(1.-.28*(1.-smoothstep(-a,a,tongue))*smoothstep(85.,113.,y));'+#10+
    '   crust*=max(.15,1.-mid*(relief+.35*groove-.35*stitches)+fine*grain);'+#10+
    '   c.rgb*=vec3(1.11,1.02,.92)*crust*(.78+.22*smoothstep(-1.,8.,welt));'+#10+
    ' }else if(awRest.w<8.5){'+#10+
    '   float lip=awLine(base-22.,1.85,a);'+#10+
    '   float gum=smoothstep(8.-a,12.+a,base);'+#10+
    '   float flank=z+.24*y+.57*abs(p.x);'+#10+
    '   float notch=awLine((fract(flank*.042)-.5)*23.81,2.7,a);'+#10+
    '   float shadow=awLine(base-11.,1.36,a);'+#10+
    '   vec3 tint=mix(vec3(.021,.022,.025),vec3(.074,.052,.037),gum);'+#10+
    '   c.rgb*=tint*max(.15,1.+mid*(.56*lip-.71*shadow-.81*notch*(1.-gum))+.15*fine*(sand-.5));'+#10+
    ' }else if(awRest.w<10.5){'+#10+
    '   float plait=.52+.32*smoothstep(-.22,.54,cos(1.36*(p.x+.41*z+.29*y)));'+#10+
    '   c.rgb*=vec3(.37,.26,.154)*(.68+fine*(plait-.68));'+#10+
    ' }else{'+#10+
    '   c.rgb*=vec3(.33,.216,.119);'+#10+
    ' }'+#10+
    ' c.rgb*=vec3(1.)-soil*vec3(.62,.85,1.);'+#10+
    '}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r){m=0.;r=(awRest.w>11.5 && awRest.w<12.5)?.62:.84;}'+#10+
    'void PLUG_rider_environment_specular(inout vec3 spec){spec*=(awRest.w>11.5 && awRest.w<12.5)?.20:.07;}'+#10;


{ The triangle fan closing each narrow end shares its edge with the
  tread. Angle-weighted face normals there produce an X across the toe.
  Reconstruct the bevel in last space once, also for cached GLBs. }
procedure FinishWelt(Geo:TAbstractComposedGeometryNode;I:Integer;X,Y,Z:Single);
var Normals:TNormalNode; K,T,EndZ,HalfWidth:Single;
begin
  if not (Geo.Normal is TNormalNode) then Exit;
  Normals:=TNormalNode(Geo.Normal);
  if I>=Normals.FdVector.Count then Exit;
  if Z>197 then begin
    K:=EnsureRange((Z-197)/10.5,0.0,1.0);EndZ:=1;HalfWidth:=10.4;
    T:=(Y-50)/12;
  end else if Z< -73 then begin
    K:=EnsureRange((-73-Z)/7,0.0,1.0);EndZ:=-1;HalfWidth:=8.3;
    T:=(Y-41)/12;
  end else Exit;
  Normals.FdVector.Items[I]:=(Normals.FdVector.Items[I]*(1-K)+
    Vector3(0.35*X/HalfWidth,0.95*T*T*T,EndZ)*K).Normalize;
end;

procedure ApplyWalkingShoe(Shape:TShapeNode;Rig:TTripoRig;Upper,Loafer:Boolean);
var
  Geo:TAbstractComposedGeometryNode;
  Coord:TCoordinateNode;
  UVNode:TX3DNode;
  UV:TTextureCoordinateNode;
  Attr:TFloatVertexAttributeNode;
  I,L,R,Side,Part:Integer;
  Ankle:array[0..1] of TTripoMat4;
  P:TVector3;
  Scale,U:Single;
  App:TAppearanceNode;
  E:TEffectNode;
  V,F:TEffectPartNode;
begin
  if (Rig=nil) or not (Shape.Appearance is TAppearanceNode) or
     not (Shape.Geometry is TAbstractComposedGeometryNode) then Exit;
  Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if not (Geo.Coord is TCoordinateNode) then Exit;
  Coord:=TCoordinateNode(Geo.Coord);
  L:=Rig.JointIndexByName('L_Foot');
  R:=Rig.JointIndexByName('R_Foot');
  if (L<0) or (R<0) or (L>=Length(Rig.NativeInvBind)) or (R>=Length(Rig.NativeInvBind)) then Exit;
  Ankle[0]:=Mat4Inverse(Rig.NativeInvBind[R]);
  Ankle[1]:=Mat4Inverse(Rig.NativeInvBind[L]);
  if (Ankle[0][13]<0.001) or (Ankle[1][13]<0.001) then Exit;
  UVNode:=Geo.TexCoord;
  if (UVNode is TMultiTextureCoordinateNode) and (TMultiTextureCoordinateNode(UVNode).FdTexCoord.Count>0) then
    UVNode:=TMultiTextureCoordinateNode(UVNode).FdTexCoord[0];
  if not (UVNode is TTextureCoordinateNode) then Exit;
  UV:=TTextureCoordinateNode(UVNode);
  if UV.FdPoint.Count<>Coord.FdPoint.Count then Exit;
  Attr:=nil;
  for I:=0 to Geo.FdAttrib.Count-1 do
    if (Geo.FdAttrib[I] is TFloatVertexAttributeNode) and
       (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField='walkingRest') then
      Attr:=TFloatVertexAttributeNode(Geo.FdAttrib[I]);
  if Attr=nil then begin
    { Match the millimetre last in AvatarWalkingShoes. Both shoes use the
      same lateral axis, including the mirrored toe and eyelet facing. }
    Attr:=TFloatVertexAttributeNode.Create;
    Attr.NameField:='walkingRest';
    Attr.NumComponents:=4;
    for I:=0 to Coord.FdPoint.Count-1 do begin
      P:=Coord.FdPoint.Items[I];
      Side:=Ord(P.X>0);
      Scale:=132/Ankle[Side][13];
      U:=UV.FdPoint.Items[I].X;
      if Loafer then begin
        Part:=12+Ord(not Upper);
        if not Upper then FinishWelt(Geo,I,(P.X-Ankle[Side][12])*Scale,
          P.Y*Scale,(P.Z-Ankle[Side][14])*Scale);
      end else if U>5.5 then Part:=2*Trunc(U*0.5)
      else if Upper then begin if U>3.5 then Part:=5 else Part:=Ord(U>1.5) end
      else if U>3.5 then Part:=4 else Part:=2+Ord(U>1.5);
      Attr.FdValue.Items.Add((P.X-Ankle[Side][12])*Scale*(2*Side-1));
      Attr.FdValue.Items.Add(P.Y*Scale);
      Attr.FdValue.Items.Add((P.Z-Ankle[Side][14])*Scale);
      Attr.FdValue.Items.Add(Part);
    end;
    Geo.FdAttrib.Add(Attr);
  end;
  App:=TAppearanceNode(Shape.Appearance);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='WalkingShoe' then Exit;
  E:=TEffectNode.Create('WalkingShoe');
  E.Language:=slGLSL;
  E.UniformMissing:=umIgnore;
  BindAnimeOutfit(E,'');
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=WalkingVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=WalkingFS;
  E.SetParts([V,F]);ShareRiderEffect(E);App.FdEffects.Add(E);
end;
end.
