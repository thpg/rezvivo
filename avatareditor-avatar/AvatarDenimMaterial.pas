unit AvatarDenimMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,TripoRig,AvatarGlbIO;
procedure ApplyAvatarDenim(Shape:TShapeNode;Rig:TTripoRig;Doc:TGlbDoc;Deform:Boolean=True;Denim:Boolean=True);
implementation
uses SysUtils,Math,CastleVectors,X3DFields,CastleRenderOptions,RiderShaderSharing,AvatarWardrobeGeometry;
const
  DenimFoldGLSL=
    'vec2 adSmooth(float a,float b,float x){float t=clamp((x-a)/(b-a),0.0,1.0);return vec2(t*t*(3.0-2.0*t),6.0*t*(1.0-t)/(b-a));}'+#10+
    { Let the stretched face of the knee stay smooth. Short diagonal
      folds sit on either side of the compressed hollow. Position and
      normal use the same height field, including the two cuffs. }
    'void adRidge(vec3 d,vec3 axis,float span,float amp,float frequency,float phase,inout vec4 fold){'+#10+
    ' float t=dot(axis,d),a=t*frequency+phase,u=t/span;'+#10+
    ' float w=amp*exp(-u*u),h=w*sin(a);fold.w+=h;'+#10+
    ' fold.xyz+=axis*(w*frequency*cos(a)-2.*t*h/(span*span));}'+#10+
    'vec4 adFold(vec3 p,float bend,float hip,float stiff){'+#10+
    ' float sx=sign(p.x),x=abs(p.x),knee=p.y-.525;'+#10+
    ' vec2 rear=adSmooth(-.079,-.004,p.z),front=adSmooth(-.019,.051,p.z),mask=adSmooth(.013,.066,x);'+#10+
    ' vec3 d=vec3(x-.114,knee,p.z+.022);'+#10+
    ' float compressed=1.-rear.x,weight=.00125+.0023*bend;'+#10+
    ' vec4 fold=vec4(0.),k=vec4(0.);'+#10+
    ' if(abs(knee)<.22){'+#10+
    '  adRidge(d+vec3(0,.057,0),vec3(.21,1.,-.16),.037,weight,99.,.34*sx,k);'+#10+
    '  adRidge(d-vec3(0,.063,0),vec3(-.26,1.,.12),.046,weight*.84,84.,-.5*sx,k);'+#10+
    '  fold+=k*compressed;fold.z-=k.w*rear.y;'+#10+
    '  adRidge(d-vec3(0,.067,0),vec3(.42,1.,-.22),.042,.0008+.0010*bend,90.,1.3,fold);'+#10+
    '  float pull=clamp(bend*1.6,0.,1.);'+#10+
    '  adRidge(d+vec3(0,.082,0),vec3(.51,1.,.17),.041,.0015-.0009*pull,104.,1.6*sx,fold);'+#10+
    ' }'+#10+
    ' if(p.y>.66){'+#10+
    '  vec4 lap=vec4(0.);'+#10+
    '  d.y=p.y-.832;'+#10+
    '  float gather=.00080+.0017*smoothstep(.02,.38,hip);'+#10+
    '  adRidge(d,vec3(.34,1.,.095),.051,gather,112.,.42*sx,lap);'+#10+
    '  adRidge(d-vec3(0.,.023,0.),vec3(-.39,1.,.08),.041,.00082+.00054*hip,89.,1.1,lap);'+#10+
    '  fold+=lap*front.x;fold.z+=lap.w*front.y;'+#10+
    ' }'+#10+
    ' if(p.y<.32){'+#10+
    '  d.y=p.y-.142;'+#10+
    '  adRidge(d,vec3(.32,1.,.17),.053,.0033,91.,.55*sx,fold);'+#10+
    '  adRidge(d-vec3(0,.056,0),vec3(-.27,1.,-.35),.061,.0026,74.,.3-.42*sx,fold);'+#10+
    ' }'+#10+
    ' fold.x*=sx;return (fold*mask.x+vec4(fold.w*mask.y*sx,0.,0.,0.))*stiff;}';

  DenimFS=
    'varying vec4 adRest;uniform float adDenim;'+#10+
    'float adSeam=0.0,adStitch=0.0,adWear=0.0;'+#10+
    'float adLine(float d,float w){float aa=max(fwidth(d),.00025);return 1.0-smoothstep(w-aa,w+aa,abs(d));}'+#10+
    'float adSegment(vec2 p,vec2 a,vec2 b){vec2 v=b-a;return length(p-a-v*clamp(dot(p-a,v)/dot(v,v),0.0,1.0));}'+#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'+#10+
    ' vec3 r=adRest.xyz;float x=abs(r.x),y=r.y;vec2 q=vec2(x,y);'+#10+
    ' float front=smoothstep(-.02,.045,r.z),back=1.0-smoothstep(-.085,-.025,r.z);'+#10+
    ' float waist=adLine(y-.967,.0015);'+#10+
    ' float fly=min(adSegment(vec2(r.x,y),vec2(.020,.984),vec2(.020,.904)),adSegment(vec2(r.x,y),vec2(.020,.904),vec2(.006,.880)));'+#10+
    ' float pocket=adSegment(q,vec2(.073,.984),vec2(.146,.925));'+#10+
    ' float coin=min(adSegment(q,vec2(.097,.966),vec2(.118,.947)),adSegment(q,vec2(.097,.966),vec2(.097,.941)));'+#10+
    ' coin=mix(1.0,coin,step(0.0,r.x)*adDenim);'+#10+
    ' float bd=min(adSegment(q,vec2(.041,.956),vec2(.143,.946)),adSegment(q,vec2(.041,.956),vec2(.041,.847)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.143,.946),vec2(.143,.837)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.041,.847),vec2(.092,.824)));'+#10+
    ' bd=min(bd,adSegment(q,vec2(.092,.824),vec2(.143,.837)));'+#10+
    ' bd=mix(adSegment(q,vec2(.041,.933),vec2(.143,.925)),bd,adDenim);'+#10+
    ' float yoke=adSegment(q,vec2(0,.961),vec2(.187,.992));'+#10+
    ' float side=adRest.w;float sideMask=smoothstep(.131,.156,x)*(1.0-smoothstep(.965,1.005,y));'+#10+
    ' float seams=max(waist,max(front*adLine(min(fly,min(pocket,coin)),.0018),back*adLine(min(bd,yoke),.0018)));'+#10+
    ' seams=max(seams,adLine(side,.00135)*sideMask*(1.-smoothstep(.002,.007,fwidth(side))));'+#10+
    ' seams=max(seams,adLine(y-.113,.0015));adSeam=seams;'+#10+
    ' float stitchDist=min(abs(bd-.0045),abs(bd-.0075));'+#10+
    ' float stitches=max(back*adLine(stitchDist,.00055),front*adLine(abs(min(pocket,fly)-.0045),.00055));'+#10+
    ' stitches=max(stitches,.75*adLine(abs(y-.967)-.004,.00055));'+#10+
    ' float threadPhase=(x+y)*235.0,foot=fwidth(threadPhase);'+#10+
    ' float dash=.63+.37*cos(6.2831853*threadPhase)*exp2(-8.0*foot*foot);adStitch=stitches*dash;'+#10+
    ' float kneeWear=(y-.56)/.11,thighWear=(y-.74)/.18;'+#10+
    ' float faded=(exp(-kneeWear*kneeWear)*.16+exp(-thighWear*thighWear)*.09)*front*adDenim;'+#10+
    ' float warp=sin(r.x*271.0+sin(y*27.0)*.7),slub=sin(r.x*613.0+y*3.0);'+#10+
    ' float fadeFilter=exp2(-8.0*pow(fwidth(r.x*98.0),2.0));'+#10+
    ' adWear=faded+.020*warp*fadeFilter+.014*slub*fadeFilter;'+#10+
    ' float h=.0007*seams+.00025*stitches;'+#10+
    ' vec3 dx=dFdx(p.xyz),dy=dFdy(p.xyz),N=normalize(n),a=cross(dy,N),b=cross(N,dx);float det=dot(dx,a);'+#10+
    ' if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){vec3 grad=(a*dFdx(h)+b*dFdy(h))/det;grad*=min(1.0,.45/max(length(grad),1e-8));n=normalize(N-grad);}'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' c.rgb*=1.0+adWear+.09*adSeam;'+#10+
    ' c.rgb=mix(c.rgb,mix(c.rgb*.83,c.rgb*.65+vec3(.19,.125,.056),adDenim),adStitch*.72);'+#10+
    '}';

procedure ApplyAvatarDenim(Shape:TShapeNode;Rig:TTripoRig;Doc:TGlbDoc;Deform,Denim:Boolean);
var App:TAppearanceNode;Geo:TAbstractComposedGeometryNode;Coord:TCoordinateNode;
  Attr:TFloatVertexAttributeNode;Effect:TEffectNode;V,F:TEffectPartNode;
  I,LH,LK,RH,RK,Hip:Integer;P:TVector3;VS:string;
  UVNode:TX3DNode;UV:TTextureCoordinateNode;
  Frame:TGarmentFrame;Scale,Bias,HipBias,CutY:Single;
begin
  if(Rig=nil)or not(Shape.Appearance is TAppearanceNode)or
    not(Shape.Geometry is TAbstractComposedGeometryNode)then Exit;
  Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if not(Geo.Coord is TCoordinateNode)then Exit;
  App:=TAppearanceNode(Shape.Appearance);Coord:=TCoordinateNode(Geo.Coord);
  InitGarmentFrame(Doc,Frame);Scale:=Frame.Scale;
  UVNode:=Geo.TexCoord;
  if(UVNode is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(UVNode).FdTexCoord.Count>0)then
    UVNode:=TMultiTextureCoordinateNode(UVNode).FdTexCoord[0];
  UV:=nil;
  if UVNode is TTextureCoordinateNode then UV:=TTextureCoordinateNode(UVNode);
  if(UV<>nil)and(UV.FdPoint.Count<>Coord.FdPoint.Count)then UV:=nil;
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='avatarDenimRest';Attr.NumComponents:=4;
  for I:=0 to Coord.FdPoint.Count-1 do begin
    P:=Coord.FdPoint.Items[I]/Scale;
    { The vertical pattern coordinate is continuous around the turned
      hem, even where the garment rises over a shoe. glTF uses top-down V. }
    CutY:=P.Y;
    if (P.Y<0.260)and(UV<>nil)then begin
      CutY:=UV.FdPoint.Items[I].Y;
      if CutY>0.5 then CutY:=1-CutY;
      if Abs(CutY-P.Y)>0.050 then CutY:=P.Y;
    end;
    Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(CutY);Attr.FdValue.Items.Add(P.Z);
    { Cut forward over the lateral kneecap. A straight side seam falls
      into the compression fold and doubles back in a deep crouch. }
    Bias:=EnsureRange((0.202-Abs(P.Y-Frame.Knee[Ord(P.X>0)].Y/Scale))/0.182,0,1);
    HipBias:=EnsureRange((0.201-Abs(P.Y-0.807))/0.177,0,1);
    Attr.FdValue.Items.Add(P.Z-LegPanelAxis(Frame,Ord(P.X>0),P.Y,True).Z-
      0.024*Bias*Bias*(3-2*Bias)-0.017*HipBias*HipBias*(3-2*HipBias));
  end;
  Geo.FdAttrib.Add(Attr);
  for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I].X3DName='AvatarDenim'then Exit;
  LH:=Rig.JointIndexByName('L_Thigh');LK:=Rig.JointIndexByName('L_Calf');
  RH:=Rig.JointIndexByName('R_Thigh');RK:=Rig.JointIndexByName('R_Calf');Hip:=Rig.JointIndexByName('Pelvis');
  if(LH<0)or(LK<0)or(RH<0)or(RK<0)or(Hip<0)then Exit;
  VS:=DenimFoldGLSL+#10+
    'attribute vec4 avatarDenimRest;varying vec4 adRest;mat4 bodyJoint(int j);' + #10 + '#ifndef GL_ES' + #10 + 'mat4 skinMatrix;' + #10 + '#endif' + #10 + 'uniform float adScale,adDenim;uniform vec4 adLegJoints;uniform float adHipJoint;'+#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){'+#10+
    ' int th=int(adLegJoints.z),ca=int(adLegJoints.w);if(avatarDenimRest.x>0.0){th=int(adLegJoints.x);ca=int(adLegJoints.y);}'+#10+
    ' mat4 thigh=bodyJoint(th),pelvis=bodyJoint(int(adHipJoint));'+#10+
    ' mat4 calf=bodyJoint(ca);vec3 a=normalize(thigh[1].xyz),b=normalize(calf[1].xyz);'+#10+
    { The seam wraps around the knee as it bends. The front vector
      b-a vanishes continuously at extension. No normalized bisector
      singularity or pose history is needed in the cached skin pass. }
    ' float bend=clamp(1.0-dot(a,b),0.0,1.85);'+#10+
    ' float hip=clamp(1.0-dot(a,normalize(pelvis[1].xyz)),0.0,1.5);'+#10+
    ' vec3 r=avatarDenimRest.xyz;float y=r.y-.525;'+#10+
    ' if(abs(y)<.165){'+#10+
    { Integrate a linear turn from calf to thigh. Its endpoints match
      the straight cut with a continuous first derivative. Subtract the
      original skin interpolation to avoid bending the side seam twice. }
    '  float flank=1.-smoothstep(.010,.087,abs(avatarDenimRest.w+.043));'+#10+
    { With deep flexion the rear panel compresses between the calf and
      the thigh. Account for the varying blend width round the knee when
      tilting its normals. Leave the extended leg and the patella alone. }
    '  if(bend>.76&&r.z<.019){'+#10+
    '   float hollow=(1.-smoothstep(.045,.114,abs(y+.026)))*smoothstep(.76,1.66,bend);'+#10+
    '   float shift=.038*hollow*smoothstep(-.019,.048,-r.z);'+#10+
    '   p.xyz+=skinMatrix[2].xyz*(adScale*shift);'+#10+
    '   vec2 along=adSmooth(-.88,.10,(r.z+.022)/.066);'+#10+
    '   float span=.202-.134*along.x;'+#10+
    '   vec3 tangent=skinMatrix[1].xyz+skinMatrix[2].xyz*(y*.134*along.y/(.066*span));'+#10+
    '   vec3 v=((thigh-calf)*vec4((r+vec3(0,0,shift))*adScale,1.)).xyz;'+#10+
    '   float dw=adSmooth(-span,span,y).y*smoothstep(.76,1.10,bend)/adScale;'+#10+
    '   n=normalize(n-tangent*(.89*dw*dot(n,v)/max(.6,dot(tangent,tangent))));'+#10+
    '  }'+#10+
    '  float width=.065;'+#10+
    '  float t=clamp(.5+.5*y/width,0.,1.);'+#10+
    '  vec2 mixK=adSmooth(-0.075,0.075,y);'+#10+
    '  float curve=width*t*t+max(0.,y-width)-y*mixK.x;'+#10+
    '  vec3 axis=(a-b)*(.67*flank*smoothstep(.04,1.32,bend));'+#10+
    '  p.xyz+=axis*(adScale*curve);'+#10+
    '  vec3 tangent=mat3(skinMatrix)*vec3(0,1,0);'+#10+
    '  vec3 g=tangent*(dot(n,axis)*(t-mixK.x-y*mixK.y)/max(dot(tangent,tangent),.38));'+#10+
    '  n=normalize(n-g+n*dot(n,g));'+#10+
    ' }'+#10+
    { A normal rotated with a single average matrix misses the change
      in pelvis weight along the panel. Differentiate the long-leg blend
      in BuildLegPanels. Fade out at the shared inseam and limit the
      correction in a deep fold, where the vertical tangent shortens. }
    ' if(r.y>.649&&r.y<.996){'+#10+
    '  float dw=adSmooth(.649+.127*smoothstep(.006,.102,abs(r.x)),.996,r.y).y*smoothstep(.009,.151,abs(r.x));'+#10+
    { In a deep sit the thigh almost folds back onto the torso. Tuck
      the front cloth between the two surfaces where the ordinary skin
      weights would fold over. Taper toward the fly and stop below the belt. }
    '  vec3 cut=r;'+#10+
    '  if(hip>.75&&r.z>-.039){'+#10+
    '   float vfold=smoothstep(.743,.844,r.y)*(1.-smoothstep(.887,.952,r.y));'+#10+
    '   float tuck=.069*vfold*smoothstep(-.039,.066,r.z)*smoothstep(-.023,.030,abs(r.x))*smoothstep(.75,1.44,hip);'+#10+
    '   cut.z-=tuck;p.xyz-=skinMatrix[2].xyz*(adScale*tuck);'+#10+
    '  }'+#10+
    '  vec3 v=((pelvis-thigh)*vec4(cut*adScale,1.)).xyz;'+#10+
    '  vec3 s=skinMatrix[1].xyz;vec3 z=s+v*dw/adScale;'+#10+
    '  n=normalize(n-s*(.72*dot(n,v)*dw/(adScale*max(.64,dot(s,z)))));'+#10+
    ' }'+#10+
    ' vec4 fold=adFold(r,bend,hip,mix(.92,1.04,adDenim));vec3 grad=mat3(skinMatrix)*fold.xyz;'+#10+
    ' p.xyz+=n*fold.w*adScale;n=normalize(n-grad+n*dot(grad,n));}'+#10+
    { Only immutable pattern coordinates are read in the colour pass. Bone
      queries belong to the cached deformation pass: its temporary GPU IK
      matrices do not exist when rendering already skinned VBOs. }
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){adRest=avatarDenimRest;}';
  if not Deform then VS:='attribute vec4 avatarDenimRest;varying vec4 adRest;'+#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){adRest=avatarDenimRest;}';
  Effect:=TEffectNode.Create('AvatarDenim');Effect.Language:=slGLSL;Effect.UniformMissing:=umIgnore;
  Effect.InternalCacheVertexAnimation:=Deform;
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adScale',Scale));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adDenim',Ord(Denim)));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'adLegJoints',Vector4(LH,LK,RH,RK)));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'adHipJoint',Hip));
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=VS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=DenimFS;
  Effect.SetParts([V,F]);ShareRiderEffect(Effect);App.FdEffects.Add(Effect);
end;
end.
