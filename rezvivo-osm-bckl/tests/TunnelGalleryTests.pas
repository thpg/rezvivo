program TunnelGalleryTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh,
  Osm3dGeomBridges, Osm3dTunnelArchitecture, Osm3dTunnelGallery, Osm3dTunnelClearance;
var Checks:Integer;
procedure Check(Value:Boolean;const S:String);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(S);
end;

function Tube(WayId:Int64;X,Y:Single;Back:Boolean):TBridgeSpec;
var I:Integer;
begin
  Result:=Default(TBridgeSpec);
  Result.WayId:=WayId;
  Result.Width:=10.5;
  SetLength(Result.Center,3);SetLength(Result.CenterY,3);SetLength(Result.AccumLen,3);
  for I:=0 to 2 do begin
    Result.Center[I].X:=X;
    Result.AccumLen[I]:=37*I;
    Result.Center[I].Z:=37*I;
    if Back then Result.Center[I].Z:=74-37*I;
    Result.CenterY[I]:=Y;
  end;
end;

{ Intersect the actual triangles between two carriageways along X.
  Ignore triangles behind the camera and outside the two road axes. }
function Hit(M:TMesh;Y,Z,X0,X1:Single):Boolean;
var I:Integer;A,B,C:TVector3;D,S,T,X:Double;
begin
  Result:=False;
  for I:=0 to M.TriangleCount-1 do begin
    A:=M.VertexAt[M.IndexAt[3*I]].Position;
    B:=M.VertexAt[M.IndexAt[3*I+1]].Position-A;
    C:=M.VertexAt[M.IndexAt[3*I+2]].Position-A;
    D:=B.Y*C.Z-B.Z*C.Y;
    if Abs(D)<0.00001 then Continue;
    S:=((Y-A.Y)*C.Z-(Z-A.Z)*C.Y)/D;
    T:=(B.Y*(Z-A.Z)-B.Z*(Y-A.Y))/D;
    if (S<0) or (T<0) or (S+T>1) then Continue;
    X:=A.X+S*B.X+T*C.X;
    if (X>Min(X0,X1)) and (X<Max(X0,X1)) then Exit(True);
  end;
end;

procedure PairTest(Side:Integer;Reverse:Boolean);
var T,Cuts:TBridgeSpecArray; Links:TGalleryLinks;
    M:TMesh;A,B,I,J:Integer;X:Single;L,R:TXZArray;Style:TTunnelStyle;
begin
  SetLength(T,2);A:=Ord(Reverse);B:=1-A;X:=11.7*(Side*2-1);
  T[A]:=Tube(14265749,0,132,False);T[B]:=Tube(24975074,X,131.82,True);
  PlanTunnelGalleries(T,Links,Cuts);
  Check((Length(Cuts)=3) and Cuts[2].TunnelJoint[0] and Cuts[2].TunnelJoint[1],'gap mask');
  Check((Length(T)=2) and (Length(T[A].Sections)=0),'cut changed source road');
  Check((Links[A].Side=Side) and (Links[B].Side=Side),'side mismatch');
  Check((Length(Links[A].Sections)=3) and (Length(Links[B].Sections)=0),'shared structure emitted twice');
  M:=TMesh.Create;
  try
    for I:=0 to 1 do begin
      Check(MotorTunnel(T[I],Style),'missing tunnel style');
      TunnelEdges(T[I],L,R);
      EmitLining(M,T[I],L,R,5,Style,Links[I].Side);
      EmitTunnelGallery(M,Links[I],T[I],5,Style.Spacing);
    end;
    for J:=0 to 9 do begin
      Check(not Hit(M,134,3.7+J*7.4,0,X),'opening blocked');
      Check(Hit(M,134,3.7+J*7.4,0,-X),'outer wall open');
      Check(Hit(M,134,3.7+J*7.4,X,2*X),'peer outer wall open');
      Check(Hit(M,132.45,3.7+J*7.4,0,X),'missing plinth');
      Check(Hit(M,136.72,3.7+J*7.4,0,X),'missing beam');
      Check(Hit(M,134,0.12+J*7.4,0,X),'missing pier');
    end;
    Check(Hit(M,134,73.75,0,X),'last pier open');
  finally M.Free end;
end;

procedure ClosedTests;
var T,Cuts:TBridgeSpecArray;Links:TGalleryLinks;
  procedure Closed(const Cause:String);
  var I:Integer;
  begin
    PlanTunnelGalleries(T,Links,Cuts);
    Check(Length(Cuts)=Length(T),'unexpected terrain cut '+Cause);
    for I:=0 to High(Links) do
      Check((Links[I].Side<0) and (Length(Links[I].Sections)=0),'opened '+Cause);
  end;
begin
  SetLength(T,1);T[0]:=Tube(14265749,0,132,False);Closed('missing partner');
  SetLength(T,2);T[1]:=Tube(10,11.8,132,True);Closed('unselected partner');
  T[1]:=Tube(24975074,11.8,132,False);Closed('same direction');
  T[1]:=Tube(24975074,11.8,135,True);Closed('split levels');
  T[1]:=Tube(24975074,10.4,132,True);Closed('intersecting roadways');
  T[1]:=Tube(24975074,15.2,132,True);Closed('widely separated roads');
  T[1]:=Tube(24975074,11.8,132,True);T[1].Center[1].Z+=2.8;Closed('station error');
  T[1]:=Tube(24975074,11.8,132,True);T[1].Layer:=1;Closed('wrong layer');
  T[1]:=Tube(24975074,11.8,132,True);T[1].TunnelJoint[0]:=True;Closed('internal connection');
  T[1]:=Tube(24975074,11.8,132,True);SetLength(T[1].Center,2);Closed('incomplete');
  T[1]:=Tube(24975074,11.8,132,True);SetLength(T,3);T[2]:=T[1];Closed('ambiguous');
end;

begin
  PairTest(0,False);PairTest(1,False);PairTest(0,True);PairTest(1,True);
  ClosedTests;
  Writeln('PASS TunnelGalleryTests checks=',Checks);
end.
