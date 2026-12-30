unit Osm3dStreetArchitecture;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

{ Shared authoring operations. The catalogue binds these operations to places.
  No coordinates, object ids, or place-specific code in the mesh renderer. }
interface

uses Math, CastleVectors, Osm3dGeomMesh, Osm3dArchitecture, Osm3dLandmarkMesh,
  Osm3dFacadeLayout, Osm3dArchitectureVoids;

type
  TStreetRelief = (srNone,srBalconies,srLoggias,srOrder,srAttic);
  TStreetProfile = record
    Style,GroundStyle:Integer;
    Color,Trim:Cardinal;
    Bay,PodiumHeight,FrontX,FrontZ:Single;
    FootWidth,FootDepth:Single;
    { Positive for street entrances on the low side of a bank. Zero keeps
      the standard highest-ground datum. Does not move an explicit anchor. }
    MaxPlinth:Single;
    TwoStoreyBase:Boolean;
    PassageRise:Single;  { extra arch height over mapped driveway clearance }
    HallEaves,HallRise:Single; { metres above the wall base }
    HallWalls:Boolean;
    Relief:TStreetRelief;
    Plinth:Cardinal;
    BakeLayout,Ceremonial:Boolean;
    RepeatBays:Integer;
    Floors:LongWord;
    procedure SetFacade(Kind:Integer; Paint,Band:Cardinal; Spacing:Single;
      Base:Integer=ARCH_ASHLAR);
    procedure SetRelief(Kind:TStreetRelief;NX,NZ:Single;BasePaint:Cardinal;
      Period:Integer=3;Mask:LongWord=0);
    procedure SetPodium(H,Width,Depth,NX,NZ:Single);
    procedure SetHall(Eaves,Rise,Spacing:Single; Wall,Band,Base:Cardinal);
  end;
  PStreetProfile = ^TStreetProfile;

  TStreetCrown = record
    B:TPlacedMesh;
    Paint,Trim:Cardinal;
    Casters:TArchCasters;
    procedure Init(Mesh:TMesh;const Profile:TStreetProfile;Center:TVector3);
    procedure Volume(X,Z,Bottom,Top,W,D:Single);
    procedure Clock(X,Y,Z,Radius,Azimuth:Single;Dial,Bezel,Hands:Cardinal);
    procedure Block(X,Z,Bottom,Top,W,D:Single;Style,Bays,Rows:Integer;
      Rib:Single=0);
    procedure Belt(X,Z,H,W,D,Thickness:Single);
    procedure Finials(X,Z,H,W,D,Height:Single; Count:Integer=2);
    procedure Medallion(X,Y,Z,R:Single;Color:Cardinal;Star:Boolean);
    procedure Spire(X,Z,Y0,Y1,Span:Single;Star:Boolean);
  end;

function EmitStreetLayout(const Profile:TStreetProfile;const Layouts:TFacadeLayouts;
  const StartPt,EndPt,N:TVector3;Top,Floors:Single;Mesh:TMesh):Boolean;
function EmitStreetElevation(const Profile:TStreetProfile;const A,B,N:TVector3;
  Top:Single;Levels:Integer;Mesh:TMesh;
  const Passages:TArchitecturePassages=nil):Boolean;
function FitPodium(const Profile:TStreetProfile;const Foot:array of TVector3;
  Ground:Single;out Center:TVector3):Boolean;

implementation

uses Osm3dBuildingPassages;


procedure TStreetProfile.SetFacade(Kind:Integer; Paint,Band:Cardinal;
  Spacing:Single;Base:Integer);
begin
  Style:=Kind;GroundStyle:=Base;Color:=Paint;Trim:=Band;Bay:=Spacing;
end;

procedure TStreetProfile.SetRelief(Kind:TStreetRelief;NX,NZ:Single;
  BasePaint:Cardinal;Period:Integer;Mask:LongWord);
var L:Single;
begin
  L:=Sqrt(Sqr(NX)+Sqr(NZ));
  if L<0.001 then Exit;
  Relief:=Kind;Plinth:=BasePaint;
  FrontX:=NX/L;FrontZ:=NZ/L;
  RepeatBays:=EnsureRange(Period,1,16); Floors:=Mask;
end;

procedure TStreetProfile.SetHall(Eaves,Rise,Spacing:Single;Wall,Band,Base:Cardinal);
begin
  SetFacade(ARCH_CLADDING,Wall,Band,Spacing,0);
  Plinth:=Base;HallWalls:=True;
  HallEaves:=Eaves;HallRise:=Rise;
end;

procedure TStreetProfile.SetPodium(H,Width,Depth,NX,NZ:Single);
begin
  PodiumHeight:=H;FootWidth:=Width;FootDepth:=Depth;FrontX:=NX;FrontZ:=NZ;
end;

{ One integral bay rhythm per edge. A shallow railing is modelled by a
  slab, a solid apron and a projecting handrail. No runtime object per bay. }
procedure StreetBalcony(const M:TPlacedMesh;U,H,Width,Depth:Single;
  Apron,Slab:Cardinal;Glazed:Boolean;Storey:Single);
var L,R:Single;
begin
  L:=U-Width*0.5; R:=U+Width*0.5;
  M.Box(L-0.045,H-0.205,-0.032,R+0.045,H,Depth+0.065,Slab);
  M.Panel(L,H,R,H+0.78,Depth,Apron);
  M.Face(M.P(L,H,0),M.P(L,H,Depth),M.P(L,H+0.78,Depth),M.P(L,H+0.78,0),
    -M.Right,Apron);
  M.Face(M.P(R,H,Depth),M.P(R,H,0),M.P(R,H+0.78,0),M.P(R,H+0.78,Depth),
    M.Right,Apron);
  if Glazed then begin
    M.Panel(L,H+0.78,R,H+Storey-0.20,Depth,$b8b8b1,ARCH_RIBBON,2,1);
    M.Box(L,H+0.78,-0.015,L+0.12,H+Storey-0.20,Depth+0.02,Slab);
    M.Box(R-0.12,H+0.78,-0.015,R,H+Storey-0.20,Depth+0.02,Slab);
  end else begin
    M.Box(L-0.04,H+0.78,Depth-0.095,R+0.04,H+0.935,Depth+0.048,$5a5348);
  end;
end;

{ Selected long elevations use the surveyed bay pattern as part of the
  permanent wall. This keeps the silhouette intact when the dynamic facade
  budget is exhausted. An unmatched edge still uses the normal wall builder. }
function EmitStreetLayout(const Profile:TStreetProfile;const Layouts:TFacadeLayouts;
  const StartPt,EndPt,N:TVector3;Top,Floors:Single;Mesh:TMesh):Boolean;
var I,J,F,Bay,Rows,Guard,Style:Integer; Dir:TVector3; M:TPlacedMesh;
    Left,Right,U0,U1,AtU,Next,Lo,Hi,Center,HW,Y,Step,Shift,H,Ratio:Single;
    Paint,Plinth,Stripe:Cardinal;
begin
  Result:=False;
  if not Profile.BakeLayout or (Mesh=nil) or (Profile.Style=0) or
     (Floors<1.99) or (Floors>48) or (Top-StartPt.Y<4) or (Abs(StartPt.Y-EndPt.Y)>0.01) then Exit;
  Rows:=Round(Floors);
  H:=Top-StartPt.Y;
  Step:=H/Rows;
  if (Step<2.1) or (Step>7.5) then Exit;
  for I:=0 to High(Layouts) do with Layouts[I] do begin
    if not (Matches(StartPt,N) and Matches(EndPt,N)) or (Length(Bays)=0) then Continue;
    Dir:=Layouts[I].Axis;
    U0:=TVector3.DotProduct(StartPt-Vector3(Layouts[I].A.X,StartPt.Y,Layouts[I].A.Y),Dir);
    U1:=U0+TVector3.DotProduct(EndPt-StartPt,Dir);
    if U1-U0<0.003 then Continue;
    M.Init(Mesh,StartPt,N);
    Ratio:=(EndPt-StartPt).Length/(U1-U0);
    Plinth:=Profile.Plinth;
    if Plinth=0 then Plinth:=Profile.Color;
    AtU:=U0; Guard:=0;
    while AtU<U1-0.0001 do begin
      Inc(Guard);
      BayAt(AtU+0.0001,Bay,Lo,Hi);
      Next:=Min(U1,Hi);
      { A submillimetre remainder on the last bay cannot hold a window. }
      if (Guard>2002) or (Next<=AtU) then begin
        M.Panel((AtU-U0)*Ratio,0,(U1-U0)*Ratio,H,0,Profile.Color);
        Break
      end;
      Left:=(AtU-U0)*Ratio;
      Right:=(Next-U0)*Ratio;
      Shift:=Bays[Bay].FloorShift;
      if (Right-Left)<(Hi-Lo)*0.46 then
        M.Panel(Left,0,Right,H,0,Profile.Color)
      else begin
        Paint:=Profile.Color;
        if Odd(Bay) and ((Paint and $0000ff)>2) then Dec(Paint,2);
        Style:=Profile.GroundStyle;
        if Style=0 then Style:=Profile.Style;
        if Abs(Shift)>0.03 then begin
          Y:=Step*EnsureRange(1-Shift,0.12,1.88);
          M.Panel(Left,0,Right,Y,0,Plinth);
          M.Panel(Left,Y,Right,Y+(Rows-2)*Step,0,Plinth,ARCH_VERTICAL,1,Rows-2);
          M.Panel(Left,Y+(Rows-2)*Step,Right,H,0,Plinth);
          M.Box(Left,0,-0.05,Left+0.22,H,0.32,Profile.Trim);
          M.Box(Right-0.22,0,-0.05,Right,H,0.32,Profile.Trim);
        end else begin
          M.Panel(Left,0,Right,Step,0,Plinth,Style,1,1);
          M.Panel(Left,Step,Right,H,0,Paint,Profile.Style,1,Rows-1);
        end;
      end;
      Center:=(Lo+Hi)*0.5;
      HW:=(Hi-Lo)*BalconyWidth*0.5;
      if (Center>=U0) and (Center<U1) and (Center-HW>0.02) and
         (Center+HW<LengthM-0.02) and (BalconyDepth>0.08) then
        for F:=1 to Min(Rows-1,23) do
          if (Bays[Bay].BalconyFloors and (LongWord(1) shl F))<>0 then begin
            Y:=(F+0.045-Shift)*Step;
            if (Y>0.15) and (Y+1<H) then
              StreetBalcony(M,(Center-U0)*Ratio,Y,2*HW,BalconyDepth,Plinth,
                Profile.Trim,False,Step);
          end;
      AtU:=Next;
    end;
    M.Box(0,0,-0.045,(EndPt-StartPt).Length,0.48,0.245,Plinth);
    for J:=0 to High(Cornices) do begin
      Y:=Cornices[J]*Step;
      if (Y<0.2) or (Y>H+0.02) then Continue;
      Stripe:=Profile.Trim;
      if Y>=H-0.04 then begin
        M.Box(0,Y-0.39,-0.045,(EndPt-StartPt).Length,Y+0.12,0.72,Stripe);
        M.Box(0,Y-0.64,-0.06,(EndPt-StartPt).Length,Y-0.39,0.45,Plinth);
      end else
        M.Box(0,Y-0.21,-0.04,(EndPt-StartPt).Length,Y+0.045,0.33,Stripe);
    end;
    Exit(True);
  end;
end;

procedure StreetRelief(const M:TPlacedMesh;const Profile:TStreetProfile;
  W,Lobby,Top:Single;Cols,Rows,BaseRows:Integer);
var I,J,F,First,Last,Spacing:Integer; Pitch,U,Y,Step,A,Start,Finish:Single;
    Glazed:Boolean; Paint:Cardinal;
begin
  if (Profile.Relief=srNone) or (M.Front.X*Profile.FrontX+
      M.Front.Z*Profile.FrontZ<0.71) or (Rows<1) or (W<4.2) then Exit;
  Pitch:=W/Cols;
  Step:=(Top-Lobby)/Rows;
  Paint:=Profile.Plinth;
  if Paint=0 then Paint:=Profile.Color;
  if Lobby>2.7 then begin
    M.Box(0,0,-0.04,W,0.44,0.24,Paint);
    M.Box(0,Lobby-0.44,-0.035,W,Lobby-0.16,0.29,Paint);
  end;
  Spacing:=Max(1,Profile.RepeatBays);
  if Profile.Relief=srAttic then begin
    { A projecting two-level open pergola around a recessed roof. }
    M.Box(0,Top-0.38,0,W,Top+0.01,1.42,Profile.Trim);
    M.Box(0,Top+1.93,-0.04,W,Top+2.17,1.5,Profile.Trim);
    for I:=0 to Cols do begin
      U:=EnsureRange(Pitch*I,0.13,W-0.13);
      M.Box(U-0.125,Top,-0.04,U+0.125,Top+1.93,0.24,Paint);
      M.Box(U-0.12,Top+1.74,0.12,U+0.12,Top+1.93,1.62,Paint);
    end;
    Exit;
  end;
  if (Rows<3) or (W<8.5) then Exit;
  if Profile.Relief=srOrder then begin
    { Monumental order and a shadow gap under the cornice. }
    Start:=Max(0.35,Lobby-0.07);
    Finish:=Top-0.88;
    M.Box(0,Finish-0.6,-0.02,W,Finish,0.73,Profile.Trim);
    M.Box(0,Top-0.14,-0.035,W,Top+0.10,0.97,Profile.Trim);
    M.Box(0,Start,-0.05,W,Start+0.33,0.68,Profile.Trim);
    for I:=0 to Cols do begin
      if (I mod Spacing<>0) and (I<>Cols) then Continue;
      A:=Min(0.55,Pitch*0.155);
      U:=EnsureRange(Pitch*I,A+0.12,W-A-0.12);
      M.Box(U-A,Start,-0.01,U+A,Finish-0.45,0.68,Profile.Color);
      M.Box(U-A-0.12,Start,-0.04,U+A+0.12,Start+0.69,0.84,Profile.Trim);
      M.Box(U-A-0.12,Finish-1.10,-0.04,U+A+0.12,Finish-0.6,0.84,Profile.Trim);
    end;
    Exit;
  end;
  if Pitch<2.15 then Exit;
  Glazed:=Profile.Relief=srLoggias;
  First:=Min(Cols-1,Spacing div 2);
  Last:=Cols-1;
  F:=BaseRows;
  I:=First;
  while I<=Last do begin
    U:=(I+0.5)*Pitch;
    for J:=1 to Min(Rows-2,24) do begin
      if (Profile.Floors<>0) and ((Profile.Floors and (LongWord(1) shl (F+J)))=0) then Continue;
      Y:=Lobby+J*Step;
      StreetBalcony(M,U,Y,Min(3.38,Pitch*0.77),1.08+Ord(Glazed)*0.18,
        Paint,Profile.Trim,Glazed and (J<Rows-2),Step);
    end;
    Inc(I,Spacing);
  end;
end;

function EmitStreetElevation(const Profile:TStreetProfile;const A,B,N:TVector3;
  Top:Single;Levels:Integer;Mesh:TMesh;
  const Passages:TArchitecturePassages=nil):Boolean;
var
  M:TPlacedMesh;
  H,W,Lobby,Pitch,U,Cap,Reach,GateTop,FirstFloor:Single;
  I,Cols,Rows,LowCols,K,BaseRows:Integer;
  Modern,ShortEdge,WithDrive:Boolean;
  GroundColor:Cardinal;
  Clear:TPassageMask;
  procedure GroundFloor;
  var L,R:Integer;X0,X1:Single;
  begin
    if not WithDrive then begin
      M.Panel(0,0,W,FirstFloor,0,GroundColor,Profile.GroundStyle,LowCols,1);
      Exit
    end;
    { Packed panel attributes encode corner ids. Clipping a windowed
      quad would interpolate these ids, corrupting the entire bay.
      Only plain masonry may intersect the eventual opening. }
    L:=0;
    while L<LowCols do begin
      R:=L+1;while (R<LowCols) and (Clear[R]=Clear[L]) do Inc(R);
      X0:=W*L/LowCols;X1:=W*R/LowCols;
      if Clear[L] then M.Panel(X0,0,X1,FirstFloor,0,GroundColor)
      else M.Panel(X0,0,X1,FirstFloor,0,GroundColor,Profile.GroundStyle,R-L,1);
      L:=R
    end
  end;
begin
  Result:=False;
  if (Mesh=nil) or (Profile.Style=0) or (Profile.Bay<=0) then Exit;
  W:=(B-A).Length; H:=Top-A.Y;
  if (W<0.015) or (H<2) or (Abs(A.Y-B.Y)>0.01) then Exit;
  M.Init(Mesh,A,N);
  if TVector3.DotProduct(B-A,M.Right)<0 then M.Origin:=B;
  Cols:=EnsureRange(Round(W/Profile.Bay),1,127);
  Rows:=Levels;
  if (Rows<2) or (H/Max(Rows,1)<2.36) or (H/Max(Rows,1)>5.6) then
    Rows:=Max(1,Round(H/3.78));
  if Profile.Style=ARCH_ALCOVE then Rows:=1;
  Modern:=Profile.Style in [ARCH_CURTAIN,ARCH_RIBBON,ARCH_FINS];
  ShortEdge:=(W<Profile.Bay*0.49) and not Modern and (Profile.Style<>ARCH_ALCOVE);
  LowCols:=EnsureRange(Round(W/Max(3.9,Profile.Bay*1.27)),1,127);
  WithDrive:=(Length(Passages)>0) and
    PassageBays(Passages,M.Origin,M.P(W,0,0),LowCols,Clear,GateTop);
  if WithDrive and ((Rows<3) or (Profile.GroundStyle=0) or
    (GateTop+0.5>H*0.49)) then Exit; { use the plain through-wall fallback }
  if ShortEdge then begin
    M.Panel(0,0,W,H,0,Profile.Color);
    Exit(True);
  end;
  Cap:=Min(0.54,H*0.028);
  Lobby:=0;BaseRows:=0;
  if (Rows>=3) and (Profile.GroundStyle<>0) then begin
    FirstFloor:=Min(H*0.37,Max(4.1+Profile.PassageRise,H/Rows*1.36));
    if WithDrive then FirstFloor:=Max(FirstFloor,GateTop+0.5);
    Lobby:=FirstFloor;BaseRows:=1;
    GroundColor:=Profile.Plinth;
    if GroundColor=0 then begin
      if Profile.GroundStyle in [ARCH_ASHLAR,ARCH_SHOP] then GroundColor:=Profile.Color
      else GroundColor:=Profile.Trim;
    end;
    GroundFloor;
    if Profile.TwoStoreyBase and (Rows>=5) then begin
      Lobby:=FirstFloor+(H-Cap-FirstFloor)/(Rows-1);BaseRows:=2;
      M.Panel(0,FirstFloor,W,Lobby,0,GroundColor,ARCH_ASHLAR,Cols,1);
      if W>=6.8 then M.Box(0,FirstFloor-0.09,-0.05,W,FirstFloor+0.09,0.19,Profile.Trim)
    end;
    Dec(Rows,BaseRows);
  end;
  M.Panel(0,Lobby,W,H-Cap,0,Profile.Color,Profile.Style,Cols,Rows);
  M.Panel(0,H-Cap,W,H,0,Profile.Trim);
  { Small chamfers and curved walls get a continuous finish without a
    separate overhanging block on every segment. }
  if W>=6.8 then begin
    if Lobby>0 then M.Box(0,Lobby-0.18,-0.05,W,Lobby+0.18,0.42,Profile.Trim);
    M.Box(0,H-Cap,-0.05,W,H+0.04,0.49,Profile.Trim);
    if not Modern and (W>=12.0) and (Rows>=5) then
      M.Box(0,H-Cap-(H-Cap-Lobby)/Rows-0.12,-0.05,W,
        H-Cap-(H-Cap-Lobby)/Rows+0.1,0.27,Profile.Trim);
    if (Profile.Style in [ARCH_FINS,ARCH_VERTICAL,ARCH_STONE]) and (W>=10.0) then begin
      Pitch:=W/Cols;
      if Profile.Style=ARCH_STONE then begin K:=4; Reach:=0.22 end
      else begin K:=1; Reach:=0.48 end;
      I:=0;
      while I<=Cols do begin
        U:=Pitch*I;
        M.Box(Max(0,U-0.19),Lobby,-0.04,Min(W,U+0.19),H-Cap,Reach,Profile.Trim);
        Inc(I,K);
      end;
    end;
  end;
  if Profile.Style=ARCH_ALCOVE then begin
    M.Box(0,0,-0.05,W,0.56,0.27,$a49b88);
    M.Box(0,H-1.10,-0.05,W,H-0.8,0.32,Profile.Trim);
    M.Box(0,H-0.82,-0.04,W,H-0.72,0.33,$978d77);
  end;
  StreetRelief(M,Profile,W,Lobby,H-Cap,Cols,Rows,BaseRows);
  Result:=True;
end;

function FitPodium(const Profile:TStreetProfile;const Foot:array of TVector3;
  Ground:Single;out Center:TVector3):Boolean;
var I:Integer; X0,X1,Z0,Z1,L,X,Z:Single; U,N:TVector3;
begin
  Result:=False;
  if (Profile.PodiumHeight<=0) or (Length(Foot)<3) then Exit;
  L:=Sqrt(Sqr(Profile.FrontX)+Sqr(Profile.FrontZ));
  if L<0.001 then Exit;
  N:=Vector3(Profile.FrontX/L,0,Profile.FrontZ/L);
  U:=Vector3(N.Z,0,-N.X);
  X0:=1e30;X1:=-1e30;Z0:=1e30;Z1:=-1e30;
  for I:=0 to High(Foot) do begin
    X:=TVector3.DotProduct(Foot[I],U);
    Z:=TVector3.DotProduct(Foot[I],N);
    X0:=Min(X0,X);X1:=Max(X1,X);Z0:=Min(Z0,Z);Z1:=Max(Z1,Z);
  end;
  { A split/replaced map footprint must never acquire a floating tower. }
  if (Abs(X1-X0-Profile.FootWidth)>Profile.FootWidth*0.12) or
     (Abs(Z1-Z0-Profile.FootDepth)>Profile.FootDepth*0.12) then Exit;
  Center:=U*((X0+X1)*0.5)+N*((Z0+Z1)*0.5);
  Center.Y:=Ground;
  Result:=True;
end;

procedure TStreetCrown.Init(Mesh:TMesh;const Profile:TStreetProfile;Center:TVector3);
begin
  B.Init(Mesh,Center,Vector3(Profile.FrontX,0,Profile.FrontZ));
  Paint:=Profile.Color;
  Trim:=Profile.Trim;
  Casters:=nil;
end;

procedure TStreetCrown.Volume(X,Z,Bottom,Top,W,D:Single);
var Id,I:Integer;
begin
  Id:=Length(Casters);
  SetLength(Casters,Id+1);
  with Casters[Id] do begin
    Corners[0]:=B.P(X-W/2,0,Z+D/2);
    Corners[1]:=B.P(X+W/2,0,Z+D/2);
    Corners[2]:=B.P(X+W/2,0,Z-D/2);
    Corners[3]:=B.P(X-W/2,0,Z-D/2);
    for I:=0 to 3 do Corners[I].Y:=0;
    BaseY:=B.Origin.Y+Bottom;
    MaxY:=B.Origin.Y+Top;
    BlocksGround:=False;
  end;
end;

{ A freestanding clock face can be baked on a plane of any azimuth in
  the local horizontal frame. Keep the hands and markers on that plane.
  These are architectural silhouettes, not a time-of-day display. }
procedure TStreetCrown.Clock(X,Y,Z,Radius,Azimuth:Single;Dial,Bezel,Hands:Cardinal);
const Count=32;
var
  Face:TPlacedMesh;
  I:Integer;
  Angle,A0,A1:Single;
  C,D,E,F,O:TVector3;
  function At(R,A,Depth:Single):TVector3;
  begin
    Result:=Face.P(Radius*R*Sin(A),Radius*R*Cos(A),Radius*Depth)
  end;
begin
  if Radius<=0.02 then Exit;
  Face.Init(B.Mesh,B.P(X,Y,Z),B.Front*Cos(Azimuth)+B.Right*Sin(Azimuth));
  O:=Face.P(0,0,Radius*0.012);
  for I:=0 to Count-1 do begin
    A0:=2*Pi*I/Count;A1:=2*Pi*(I+1)/Count;
    C:=At(1,A0,0.06);D:=At(1,A1,0.06);
    E:=At(0.90,A1,0.012);F:=At(0.90,A0,0.012);
    Face.Triangle(O,E,F,Face.Front,Dial);
    Face.Face(C,D,E,F,Face.Front,Bezel);
    Face.Face(At(1,A0,-0.045),At(1,A1,-0.045),D,C,
      ((D+C)*0.5-Face.P(0,0,Radius*0.06)).Normalize,Bezel);
  end;
  for I:=0 to 11 do begin
    Angle:=Pi*I/6;
    Face.Member(At(0.69,Angle,0.04),At(0.86,Angle,0.04),
      Face.Front,Radius*0.032,Radius*0.058,Hands)
  end;
  Face.Member(At(-0.111,-0.96,0.069),At(0.53,-0.96,0.069),
    Face.Front,Radius*0.037,Radius*0.077,Hands);
  Face.Member(At(-0.125,1.05,0.095),At(0.74,1.05,0.095),
    Face.Front,Radius*0.04,Radius*0.052,Hands);
end;

procedure TStreetCrown.Block(X,Z,Bottom,Top,W,D:Single;Style,Bays,Rows:Integer;
  Rib:Single);
var I,K,Count:Integer; S,Y0,Y1,R:Single;
begin
  B.Tier(X,Z,Bottom,Top,W,D,W,D,Paint,Style,Bays,Rows);
  Volume(X,Z,Bottom,Top,W,D);
  if Rib<=0 then Exit;
  R:=Rib*0.5;
  Y0:=Bottom+0.02;Y1:=Top-0.04;
  for K:=-1 to 1 do if K<>0 then begin
    for I:=0 to Bays do begin
      S:=X-W/2+W*I/Bays;
      B.Box(S-R,Y0,Z+K*D/2-R,S+R,Y1,Z+K*D/2+R,Trim);
    end;
    Count:=Max(1,Round(Bays*D/W));
    for I:=1 to Count-1 do begin
      S:=Z-D/2+D*I/Count;
      B.Box(X+K*W/2-R,Y0,S-R,X+K*W/2+R,Y1,S+R,Trim);
    end;
  end;
end;

procedure TStreetCrown.Belt(X,Z,H,W,D,Thickness:Single);
begin
  B.Box(X-W/2,H-Thickness,Z-D/2,X+W/2,H,Z+D/2,Trim);
end;

procedure TStreetCrown.Finials(X,Z,H,W,D,Height:Single;Count:Integer);
var Side,K:Integer; T,Span:Single;
begin
  Span:=Height*0.27;
  for Side:=-1 to 1 do if Side<>0 then
    for K:=0 to Count-1 do begin
      T:=X-W/2+K*W/Max(1,Count-1);
      B.Tier(T,Z+Side*D/2,H,H+Height*0.42,Span,Span,Span*0.8,Span*0.8,Trim);
      B.Tier(T,Z+Side*D/2,H+Height*0.42,H+Height,Span*0.8,Span*0.8,0,0,Trim);
    end;
end;

procedure TStreetCrown.Medallion(X,Y,Z,R:Single;Color:Cardinal;Star:Boolean);
var I,Count:Integer;A,Rad:Single;O,P,Q:TVector3;
begin
  if Star then Count:=10 else Count:=24;
  O:=B.P(X,Y,Z+R*0.14);
  P:=B.P(X,Y+R,Z);
  for I:=1 to Count do begin
    Rad:=R;
    if Star and Odd(I) then Rad:=R*0.44;
    A:=I*2*Pi/Count;
    Q:=B.P(X+Rad*Sin(A),Y+Rad*Cos(A),Z);
    B.Triangle(O,P,Q,TVector3.CrossProduct(Q-O,P-O).Normalize,Color);
    P:=Q;
  end;
end;

procedure TStreetCrown.Spire(X,Z,Y0,Y1,Span:Single;Star:Boolean);
var H,Y,Tip:Single;
begin
  Tip:=Y1;
  if Star then Tip:=Y1-3.1;
  H:=Tip-Y0;
  Y:=Y0+H*0.31;
  B.Tier(X,Z,Y0,Y,Span,Span,Span*0.4,Span*0.4,Trim);
  B.Tier(X,Z,Y,Tip,Span*0.34,Span*0.34,0.6,0.6,$948b79);
  Belt(X,Z,Y+0.5,Span*0.55,Span*0.55,0.75);
  if Star then Medallion(X,Tip+1.4,Z+0.2,1.7,$cfad5e,True);
end;

end.
