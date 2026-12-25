unit CharacterGarmentFit;
{$mode objfpc}{$H+}
interface
uses CastleVectors, CharacterMorphLibrary;

{ Cold rest-shape fitting only. Kind: 1 tank, 2 crop, 3 T-shirt, 4 sweatshirt. }
procedure FitCharacterTop(var Points:TCharacterMorphVectors;
  const Reference:TCharacterMorphVectors;Kind:Integer;Scale:Single;
  const BodyOffset:TCharacterMorphVectors=nil);

procedure FitStandingNeckband(Kind:Integer; Scale:Single;
  const Bind:TVector3; var P:TVector3);

implementation
uses Math;

function Smooth(A,B,X:Single):Single;
begin Result:=EnsureRange((X-A)/(B-A),0.0,1.0);Result:=Result*Result*(3-2*Result) end;

{$I CharacterTopHems.inc}
{$I CharacterTopEase.inc}
{$I CharacterWaist.inc}

procedure FitStandingNeckband(Kind:Integer; Scale:Single;
  const Bind:TVector3; var P:TVector3);
var X,Y,Z,Upper,Back,Side,Corner,Depth,Drop:Single;
begin
  if (Scale<=0) or (Bind.Y<1.38*Scale) or (Abs(Bind.X)>0.115*Scale) then Exit;
  X:=Abs(Bind.X)/Scale; Y:=Bind.Y/Scale; Z:=Bind.Z/Scale;
  { The cut is made on a cycling torso. In an upright pose the two
    rear corners stand above the trapezius. Draw the back of the band
    towards the nape, then let its sides settle along the shoulder.
    Both layers of the binding follow the same smooth displacement. }
  Upper:=Smooth(1.397,1.482,Y)*(1-Smooth(0.074,0.115,X));
  Back:=1-Smooth(-0.094,-0.052,Z);
  Side:=Smooth(0.022,0.058,X);
  Corner:=Smooth(0.007,0.041,X)*(1-Smooth(0.044,0.072,X));
  if Kind<=2 then begin
    Upper:=Upper*0.88;
    Depth:=0.0032+0.0061*Corner;
    Drop:=0.0015+0.0040*Side+0.0017*Corner;
  end else begin
    { Sleeves pull the shoulder panel tight. Only the raised portion
      of the binding has spare fabric. Fade into the shoulder over the
      anatomical slope, leaving the sleeve cap in its fitted position. }
    Upper:=Upper*(0.06+0.94*Smooth(1.437,1.478,Y-0.012*Side+0.006*Back))*
      (1-Smooth(0.038,0.082,X))*(0.54+0.46*Back);
    Depth:=0.0052+0.0067*Corner;
    Drop:=0.003+0.0059*Side+0.0030*Corner;
    { Ease the two high points of the cut into a continuous arc. }
    P.Y:=P.Y-Scale*0.0038*Smooth(1.465,1.489,Y)*(1-Smooth(0.047,0.070,X))*
      (1-Smooth(-0.078,-0.041,Z));
  end;
  P.Y:=P.Y-Scale*Upper*Drop;
  P.Z:=P.Z+Scale*Upper*Back*Depth;
  P.X:=P.X*(1-Upper*Side*0.034);
end;

procedure FitCharacterTop(var Points:TCharacterMorphVectors;
  const Reference:TCharacterMorphVectors;Kind:Integer;Scale:Single;
  const BodyOffset:TCharacterMorphVectors);
const Sections=20;Planes=32;Top=1.39;
type TSections=array[0..Sections-1,0..Planes-1]of Single;
var Support,Next:TSections;
  Used:array[0..Sections-1]of Boolean;
  NX,NZ:array[0..Planes-1]of Single;
  I,J,K,A,B,Lo,Hi:Integer;
  Anatomical:Boolean;
  Body,Bind:TVector3;
  TailX,TailZ,Gap:Single;
  Hem,Slope,Step,T,Y,X,Z,D,Radius,Limit,Denom,Blend,Angle,CenterZ,Ease:Single;
begin
  if(Kind<1)or(Kind>4)or(Scale<=0)or(Length(Points)<>Length(Reference))then Exit;
  Anatomical:=(Length(BodyOffset)=Length(Points))and(Length(Points)>0);
  Hem:=TankHem;Slope:=0.25;
  case Kind of
    2:begin Hem:=CropHem;Slope:=0.45 end;
    3:begin Hem:=ShirtHem;Slope:=0.18 end;
    4:begin Hem:=SweatshirtHem;Slope:=0.13 end;
  end;
  Step:=(Top-Hem)/(Sections-1);CenterZ:=-0.035*Scale;
  for J:=0 to Planes-1 do begin
    Angle:=2*Pi*J/Planes;NX[J]:=Cos(Angle);NZ[J]:=Sin(Angle);
  end;
  for I:=0 to Sections-1 do begin
    Used[I]:=False;
    for J:=0 to Planes-1 do Support[I,J]:=-1e20;
  end;
  { Supporting planes form a convex cloth section around the fitted body.
    They bridge the cleavage, ribs and local muscle hollows. A normal
    extrusion would reproduce all of those hollows as painted-on fabric.
    Reference coordinates select the torso, so arms never widen its shell. }
  for I:=0 to High(Points)do begin
    Body:=Points[I];Bind:=Reference[I];
    if Anatomical then begin Body:=Body+BodyOffset[I];Bind:=Bind+BodyOffset[I] end;
    Y:=Bind.Y/Scale;
    if(Y<Hem-0.006)or(Y>Top)or(Abs(Bind.X)>0.17*Scale)then Continue;
    T:=EnsureRange((Y-Hem)/Step,0.0,Sections-1.0);
    if Anatomical then begin A:=Round(T);B:=A end
    else begin A:=Min(Sections-2,Floor(T));B:=A+1 end;
    for K:=A to B do begin
      Used[K]:=True;
      for J:=0 to Planes-1 do begin
        D:=Body.X*NX[J]+(Body.Z-CenterZ)*NZ[J];
        Support[K,J]:=Max(Support[K,J],D);
      end;
    end;
  end;
  Lo:=-1;for I:=0 to Sections-1 do if Used[I]then begin Lo:=I;Break end;
  if Lo<0 then Exit;
  for I:=0 to Sections-1 do if not Used[I]then begin
    A:=I;while(A>0)and not Used[A]do Dec(A);
    B:=I;while(B<Sections-1)and not Used[B]do Inc(B);
    if not Used[A]then A:=B;if not Used[B]then B:=A;
    T:=0;if B>A then T:=(I-A)/(B-A);
    for J:=0 to Planes-1 do Support[I,J]:=Support[A,J]*(1-T)+Support[B,J]*T;
  end;
  { Below a support point, a relaxed panel cannot snap back into the skin.
    Limit its inward slope while allowing the silhouette to taper. This
    is recomputed on a body-profile change, never in the frame loop. }
  for I:=Sections-2 downto 0 do for J:=0 to Planes-1 do
    Support[I,J]:=Max(Support[I,J],Support[I+1,J]-Slope*Step*Scale);
  if Anatomical then begin
    { Fair each longitudinal fabric panel over neighbouring body sections.
      The eased surface at each vertex supplies the contact constraint below.
      Applying it to the most prominent point of an entire horizontal section
      would print a rigid ledge across the chest for every body profile. }
    for K:=1 to 3 do begin
      Next:=Support;
      for I:=1 to Sections-2 do for J:=0 to Planes-1 do
        Next[I,J]:=(Support[Max(0,I-2),J]+4*Support[I-1,J]+6*Support[I,J]
          +4*Support[I+1,J]+Support[Min(Sections-1,I+2),J])/16;
      Support:=Next;
    end;
  end;
  for I:=0 to High(Points)do begin
    Bind:=Reference[I];Body:=Points[I];
    if Anatomical then begin Body:=Body+BodyOffset[I];Bind:=Bind+BodyOffset[I] end;
    Y:=Bind.Y/Scale;
    if(Y<Hem-0.012)or(Y>1.43)then Continue;
    Blend:=(1-Smooth(0.155,0.205,Abs(Bind.X)/Scale))*(1-Smooth(1.34,1.43,Y));
    if Y<1.126 then Blend:=Max(Blend,1-Smooth(0.195,0.225,Abs(Bind.X)/Scale));
    if Blend<=0 then Continue;
    T:=EnsureRange((Y-Hem)/Step,0.0,Sections-1.0);Lo:=Min(Sections-2,Floor(T));Hi:=Lo+1;T:=T-Lo;
    X:=Body.X;Z:=Body.Z-CenterZ;Radius:=Sqrt(X*X+Z*Z);
    if Radius<1e-6 then Continue;
    X:=X/Radius;Z:=Z/Radius;Limit:=1e20;
    for J:=0 to Planes-1 do begin
      Denom:=NX[J]*X+NZ[J]*Z;
      if Denom>1e-5 then begin
        D:=Support[Lo,J]*(1-T)+Support[Hi,J]*T;
        Limit:=Min(Limit,D/Denom);
      end;
    end;
    { Bridge hollows in the skin support. All vertices sewn to a given
      body point receive the same translation, retaining their own eased
      cut and the thickness of the turned hem. }
    if(Limit<1e10)and(Anatomical or(Limit>Radius))then begin
      D:=Limit-Radius;
      if Anatomical then begin
        { Fit both sides of the support surface. Outward-only corrections
          bridge hollows but leave a small skin protrusion plus the whole
          garment ease on top of it. Here a protrusion may take up ease.
          Leave at least 2 mm between the panel and its anatomical source. }
        Ease:=Scale*CharacterTopEase(Kind,Y);
        D:=Max(0.002*Scale-Ease,D-0.68*Ease);
        if (Z>0.38) and (Abs(Bind.X)<0.165*Scale) then begin
          { Measure the finished garment radius against the smoothed support.
            Its original normal offset contains a full imprint of the skin. }
          Ease:=Smooth(1.19,1.25,Y)*(1-Smooth(1.345,1.39,Y))*Smooth(0.38,0.72,Z);
          D:=D*(1-Ease)+(Limit+0.005*Scale-(Points[I].X*X+(Points[I].Z-CenterZ)*Z))*Ease;
        end;
        { The neckline and straps lose most of the nominal ease at the cut.
          Their actual separation from the fitted torso can be much smaller.
          Keep that measured distance positive as the shoulders roll. }
        if (Kind<=2) and (Y>1.26) then
          D:=Max(D,(Body.X-Points[I].X)*X+(Body.Z-Points[I].Z)*Z+
            Scale*0.004*Smooth(1.26,1.34,Y));
        { The waistband also fills the natural hollow above the pelvis.
          Add its actual displacement to the fitted donor, then constrain
          the outer panel along the local radial direction. Morph deltas
          are already in Body. Do not fit the wrist or the crop-top hem. }
        if (Y<1.126)and(Abs(Bind.X)<0.207*Scale) then begin
          TailX:=Bind.X/Scale;TailZ:=Bind.Z/Scale;
          FitCharacterWaist(TailX,TailZ,Y);
          Gap:=Scale*(WaistEase+0.004);
          if Kind=4 then Gap:=Gap+Scale*0.003;
          { The lower rear panel also clears the folded top of the
            trousers when the hips flex. Taper to the side seams and
            the waist so the shirt never acquires a horizontal ledge. }
          if Kind<>2 then Gap:=Gap+Scale*0.015*(1-Smooth(0.984,1.062,Y))*
            Smooth(-0.06,0.26,-Z);
          D:=Max(D,(Body.X-Bind.X+TailX*Scale-Points[I].X)*X+
            (Body.Z-Bind.Z+TailZ*Scale-Points[I].Z)*Z+Gap*(1-Smooth(1.055,1.126,Y)));
        end;
        { A sleeve spans the axillary hollow until its seam takes tension. }
        if Kind>=3 then D:=D+Scale*0.008*Smooth(0.095,0.15,Abs(Bind.X)/Scale)
          *Smooth(1.22,1.29,Y)*(1-Smooth(1.33,1.39,Y));
      end;
      D:=D*Blend;
      Points[I].X:=Points[I].X+X*D;Points[I].Z:=Points[I].Z+Z*D;
    end;
  end;
end;
end.
