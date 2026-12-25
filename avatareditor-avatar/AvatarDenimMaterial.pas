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
    ' float compressed=1.-rear.x,weight=.0015+.00165*smoothstep(.02,.85,bend);'+#10+
    ' vec4 fold=vec4(0.),k=vec4(0.);'+#10+
    ' // The cloth bridges the narrow sides of the knee. Reduce the spare'+#10+
    ' // length when the front is pulled tight or the back folds onto itself.'+#10+
    ' vec2 release=adSmooth(.115,.227,p.y),rise=adSmooth(.325,.52,p.y),fall=adSmooth(.53,.806,p.y);'+#10+
    ' float pull=smoothstep(.03,.81,bend),tension=1.-.52*pull;'+#10+
    ' float extra=.0046*release.x+.0048*rise.x;'+#10+
    ' fold.w=extra*(1.-fall.x)*tension;'+#10+
    ' fold.y=((.0046*release.y+.0048*rise.y)*(1.-fall.x)-extra*fall.y)*tension;'+#10+
    ' if(abs(knee)<.22){'+#10+
    '  adRidge(d+vec3(0,.039,0),vec3(.39,1.,-.24),.036,weight,99.,.34*sx,k);'+#10+
    '  adRidge(d-vec3(0,.051,0),vec3(-.38,1.,.24),.044,weight*.92,86.,-.4*sx,k);'+#10+
    '  fold+=k*compressed;fold.z-=k.w*rear.y;'+#10+
    '  adRidge(d-vec3(0,.078,0),vec3(.46,1.,-.22),.044,.0018-.0009*pull,76.,1.3+.38*sx,fold);'+#10+
    '  adRidge(d+vec3(0,.070,0),vec3(.55,1.,.24),.048,.0021-.0010*pull,92.,1.6*sx,fold);'+#10+
    ' }'+#10+
    ' if(p.y>.66){'+#10+
    '  vec4 lap=vec4(0.);'+#10+
    '  d.y=p.y-.832;'+#10+
    '  float gather=.0011+.0015*smoothstep(.02,.38,hip);'+#10+
    '  adRidge(d,vec3(.34,1.,.095),.051,gather,112.,.42*sx,lap);'+#10+
    '  adRidge(d-vec3(0.,.023,0.),vec3(-.39,1.,.08),.041,.00082+.00054*hip,89.,1.1,lap);'+#10+
    '  fold+=lap*front.x;fold.z+=lap.w*front.y;'+#10+
    ' }'+#10+
    ' if(p.y<.32){'+#10+
    '  d.y=p.y-.142;'+#10+
    '  adRidge(d,vec3(.46,1.,.13),.055,.0041,86.,.55*sx,fold);'+#10+
    '  adRidge(d-vec3(0,.056,0),vec3(-.39,1.,-.49),.066,.0031,68.,.3-.42*sx,fold);'+#10+
    ' }'+#10+
    ' fold.x*=sx;return (fold*mask.x+vec4(fold.w*mask.y*sx,0.,0.,0.))*stiff;}';

  DenimFS=
    'varying vec4 adRest;uniform float adDenim;'+#10+
    'float adSeam=0.0,adStitch=0.0,adWear=0.0;'+#10+
    'float adLine(float d,float w){float aa=max(.66*fwidth(d),.00025);return min(1.,w/aa)*(1.-smoothstep(abs(w-aa),w+aa,abs(d)));}'+#10+
    'float adSegment(vec2 p,vec2 a,vec2 b){vec2 v=b-a;return length(p-a-v*clamp(dot(p-a,v)/dot(v,v),0.0,1.0));}'+#10+
    ' // Soft ridges between the load-bearing folds. Evaluate the continuous'+#10+
    ' // surface before filtering it, to keep derivatives of derivatives out.'+#10+
    ' float adPucker(float d,float w){'+#10+
    '   float t=clamp(d/w,-5.,5.);'+#10+
    '   return 2.2*t*exp2(-1.85*t*t);'+#10+
    ' }'+#10+
    ' float adPleats(vec3 r,float front,float back,float s){'+#10+
    '   float t=abs(r.x)-.108,z=r.z+.019,sy=sign(r.x);'+#10+
    '   float hollow=1.-smoothstep(-.105,.050,r.z);'+#10+
    '   float k=r.y-.521-.010*sy;'+#10+
    '   float flank=smoothstep(.011,.079,abs(r.x))*(1.-.56*front);'+#10+
    '   float fan=.00093*adPucker(k+.029+.54*t-.24*z,.014)'+#10+
    '     +.00115*adPucker(k-.012-.38*t+.31*z,.016)'+#10+
    '     +.00070*adPucker(k-.047-.45*t+.12*z,.011);'+#10+
    '   float hip=r.y-.806+.007*sy-.16*sy*t;'+#10+
    '   float thigh=.00080*adPucker(hip+.005-.34*t-.43*z,.012)'+#10+
    '     +.00079*adPucker(hip+.046-.52*t+.29*z,.017)'+#10+
    '     +.00053*adPucker(hip-.034+.31*t+.09*z,.012);'+#10+
    '   float ankle=r.y-.181+.007*sy;'+#10+
    '   float stack=.0012*adPucker(ankle+.048+.34*t+.12*z,.011)'+#10+
    '     +.0011*adPucker(ankle+.006-.41*t-.35*z,.012)'+#10+
    '     +.00094*adPucker(ankle-.044+.58*t+.32*z,.018);'+#10+
    '   float drift=.022*sin(26.*r.y+sy);'+#10+
    '   float hang=adPucker(s-.044+drift,.019)*smoothstep(.20,.39,r.y)*(1.-smoothstep(.72,.86,r.y));'+#10+
    '   return (fan*flank*(.83+.47*hollow)+stack*smoothstep(.106,.152,r.y)'+#10+
    '     +thigh*smoothstep(.018,.083,abs(r.x))*(1.-.38*back)+.00092*hang)*mix(.60,1.,adDenim);'+#10+
    ' }'+#10+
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
    ' float fd=min(fly,min(pocket,coin));'+#10+
    ' float foldover=min(bd,yoke);'+#10+
    ' float pocketMouth=adSegment(q,vec2(.041,.956),vec2(.143,.946));'+#10+
    ' float seam=max(front*adLine(fd,.00185),back*adLine(foldover,.0021));'+#10+
    ' float panels=max(adLine(side,.00174),.44*adLine(side-.005,.00130))*sideMask;'+#10+
    ' float sideFade=1.-smoothstep(.004,.016,fwidth(side));'+#10+
    ' float hem=adLine(y-.113,.0016);'+#10+
    ' adSeam=max(max(waist,hem),max(seam*(.72-.17*back),panels*sideFade));'+#10+
    ' float stitchDist=min(abs(bd-.0045),abs(bd-.0075));'+#10+
    ' float stitches=max(back*adLine(stitchDist,.00068),front*adLine(abs(fd-.0045),.00072));'+#10+
    ' stitches=max(stitches,.84*adLine(min(abs(abs(y-.967)-.004),abs(y-.119)),.00076));'+#10+
    ' stitches=max(stitches,sideMask*sideFade*adLine(side-.0033,.00079));'+#10+
    ' float threadPhase=(x+y)*235.0,foot=fwidth(threadPhase);'+#10+
    ' float dash=.63+.37*cos(6.2831853*threadPhase)*exp2(-8.0*foot*foot);adStitch=stitches*dash;'+#10+
    ' float kneeWear=(y-.56)/.11,thighWear=(y-.74)/.18;'+#10+
    ' float faded=(exp(-kneeWear*kneeWear)*.16+exp(-thighWear*thighWear)*.09)*front*adDenim;'+#10+
    ' float warp=sin(r.x*271.0+sin(y*27.0)*.7),slub=sin(r.x*613.0+y*3.0);'+#10+
    ' float fadeFilter=exp2(-8.0*pow(fwidth(r.x*98.0),2.0));'+#10+
    ' float pucker=0.;'+#10+
    ' float px=max(max(fwidth(y),fwidth(r.x)),fwidth(r.z));'+#10+
    ' float detail=1.-smoothstep(.003,.016,px);'+#10+
    ' // No derivative in the discarded branch. The support ends after'+#10+
    ' // the gradient weight reaches zero, with room for a pixel quad.'+#10+
    ' if(px<.030)pucker=adPleats(r,front,back,side);'+#10+
    ' float joint=.0018*exp2(-19000.*side*side)*sideMask;'+#10+
    ' float facing=max(exp2(-17300.*fd*fd)*front,exp2(-15400.*foldover*foldover)*back);'+#10+
    ' float cut=.0007*exp2(-19500.*(y-.113)*(y-.113));'+#10+
    ' float h=joint+.00099*facing+cut+pucker;'+#10+
    ' float pocketShade=.17*back*adDenim*adLine(pocketMouth,.0021)+.12*front*adLine(pocket,.0019);'+#10+
    ' adWear=faded+(.030*warp+.018*slub)*fadeFilter'+#10+
    '   +detail*(mix(.067,.10,adDenim)*(facing+416.*joint)+46.*pucker)-pocketShade;'+#10+
    ' vec3 dx=dFdx(p.xyz),dy=dFdy(p.xyz),N=normalize(n),a=cross(dy,N),b=cross(N,dx);float det=dot(dx,a);'+#10+
    ' if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){vec3 grad=(a*dFdx(h)+b*dFdy(h))/det;grad*=min(detail,.52/max(length(grad),1e-8));n=normalize(N-grad);}'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' c.rgb*=1.0+adWear-.31*adSeam;'+#10+
    ' c.rgb=mix(c.rgb,mix(c.rgb*.77,c.rgb*.67+vec3(.31,.18,.082),adDenim),adStitch*.90);'+#10+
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
