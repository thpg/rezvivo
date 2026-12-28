unit Osm3dBuildingFrontages;
{$mode objfpc}{$H+}

{ Compile ground-floor entrances into the wall layout. A mapped node
  normally sits BETWEEN two OSM edges. Preserve that vertex, including
  on a slightly kinked wall, but give its two half bays a common frame.
  The mesh retains its normal triangle stream and colour/UV channels. }
interface

uses CastleVectors, Osm3dOsmData, Osm3dGeomMesh;

const
  FRONT_ENTRY=1;
  FRONT_OFFICE=2;
  FRONT_U_STRIDE=4096;

type
  TFrontageSites=array of TVector3;
  TEntryWidths=array of Single;

function StreetEntry(Tags:TOSMTags):Boolean;
function OfficeFront(Tags:TOSMTags):Boolean;
function PlanEntryBays(const Contour:array of TVector3;const Entries:TFrontageSites):TEntryWidths;
function FrontageCode(U:Single):Byte;inline;
procedure EmitEntryEdge(Mesh:TMesh;const A,B,Normal,NA,NB:TVector3;
  Eave,LeftHalf,RightHalf,Levels,Pitch:Single;Style:Byte);

implementation
uses Math,SysUtils;

function StreetEntry(Tags:TOSMTags):Boolean;
var E,L:string;
begin
  Result:=False;
  if (Tags=nil) or (Tags.Count=0) then Exit;
  E:=Tags.GetLower('entrance');
  if (E<>'yes') and (E<>'main') and (E<>'staircase') and (E<>'secondary')
    and (E<>'home') and (E<>'shop') and (E<>'service') then Exit;
  L:=Tags.Get('level');
  if (L<>'') and (L<>'0') then Exit;
  Result:=not Tags.HasKeyValue('access','no') and
    not Tags.HasKeyValue('door','no') and not Tags.HasKeyValue('disused','yes')
end;

function OfficeFront(Tags:TOSMTags):Boolean;
var K:string;
begin
  K:=Tags.GetLower('building');
  Result:=(K='office') or ((K='yes') and Tags.HasKey('office') and
    not Tags.HasKeyValue('office','no'))
end;

function PlanEntryBays(const Contour:array of TVector3;const Entries:TFrontageSites):TEntryWidths;
var I,J,K,N:Integer;A,B,P:TVector3;L,R,W:Single;
begin
  Result:=nil;N:=Length(Contour);
  if (N<3) or (Length(Entries)=0) then Exit;
  for I:=0 to N-1 do begin
    J:=0;
    while J<Length(Entries) do begin
      P:=Entries[J];
      if (Abs(Contour[I].X-P.X)<0.012) and (Abs(Contour[I].Z-P.Z)<0.012) then Break;
      Inc(J)
    end;
    if J>=Length(Entries) then Continue;
    A:=Contour[I]-Contour[(I+N-1) mod N];
    B:=Contour[(I+1) mod N]-Contour[I];
    A.Y:=0;B.Y:=0;L:=A.Length;R:=B.Length;
    { Keep a real corner intact. A frame on a severe bend cannot
      support a straight door or a common flight of steps. }
    if (Min(L,R)<1.22) or (TVector3.DotProduct(A,B)<0.9994*L*R) then Continue;
    W:=Min(1.70,Min(L,R));
    { Avoid a spurious narrow window between a jamb and a corner. }
    if (Min(L,R)-W<0.92) and (Min(L,R)<2.06) then W:=Min(L,R);
    if Result=nil then SetLength(Result,N);
    Result[I]:=W
  end;
  if Result=nil then Exit;
  for I:=0 to N-1 do begin
    K:=(I+1) mod N;
    if (Result[I]=0) or (Result[K]=0) then Continue;
    A:=Contour[K]-Contour[I];A.Y:=0;L:=A.Length;
    if Result[I]+Result[K]<=L then Continue;
    if L<2.44 then begin Result[I]:=0;Result[K]:=0 end
    else begin Result[I]:=L*0.5;Result[K]:=L*0.5 end
  end
end;

{ Only a regular wall uses this band. An integral shift keeps repeating
  textures in phase. Unpack on the worker before frame grouping and
  upload. No extra vertex attribute, draw, or tile format is needed. }
function FrontageCode(U:Single):Byte;
begin
  Result:=0;
  if (U> -FRONT_U_STRIDE*0.5) or (U< -3*FRONT_U_STRIDE) then Exit;
  Result:=Trunc(-U/FRONT_U_STRIDE+0.5)
end;

procedure EmitEntryEdge(Mesh:TMesh;const A,B,Normal,NA,NB:TVector3;
  Eave,LeftHalf,RightHalf,Levels,Pitch:Single;Style:Byte);
var Len,Body:Single;D,P,Q:TVector3;
  procedure Panel(const L,R,LN,RN:TVector3;U,V,Stories:Single;Flags:Byte);
  var LX,RX:TVector3;K:Integer;
  begin
    LX:=L;RX:=R;LX.Y:=Eave;RX.Y:=Eave;
    U-=FRONT_U_STRIDE*Flags;V-=FRONT_U_STRIDE*Flags;
    K:=Mesh.AddVertex(L,LN,Vector2(U,0));
    Mesh.AddVertex(R,RN,Vector2(V,0));
    Mesh.AddVertex(RX,RN,Vector2(V,Stories));
    Mesh.AddVertex(LX,LN,Vector2(U,Stories));
    Mesh.AddQuad(K,K+1,K+2,K+3)
  end;
begin
  D:=B-A;Len:=D.Length;
  if Len<0.001 then Exit;
  D/=Len;
  P:=A+D*LeftHalf;Q:=B-D*RightHalf;
  if LeftHalf>0 then Panel(A,P,Normal,Normal,0.5,1,Levels,Style or FRONT_ENTRY);
  if RightHalf>0 then Panel(Q,B,Normal,Normal,0,0.5,Levels,Style or FRONT_ENTRY);
  Body:=Len-LeftHalf-RightHalf;
  if Body<=0.001 then Exit;
  if Body<1.38 then Panel(P,Q,NA,NB,0,Body,0,0)
  else Panel(P,Q,NA,NB,0,Max(1,Round(Body/Max(1.5,Pitch))),Levels,Style)
end;
end.
