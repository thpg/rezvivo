program WaterBankTests;
{$mode objfpc}{$H+}
{ No map, graphics context or network. Exercise the same worker entry that
  prepares both loaded and newly generated composites. }
uses SysUtils,Math,CastleVectors,Osm3dGeomMesh,Osm3dGroundComposite,
  Osm3dRoadSurfaceBinding,Osm3dRoadCurbs;
const Wet=GROUND_MAT_WATER;
var Checks:Integer;
procedure Require(OK:Boolean;const S:String);
begin
  Inc(Checks);if not OK then raise Exception.Create(S);
end;

procedure Check(Kind:Integer;Flip:Boolean;Origin:TVector3);
var G:TGroundCompositeMesh;R:TPreparedRoadSurface;I,J,M:Integer;Owner:Int64;Y:Single;
  procedure Face(Mat:Integer;const P,Q,U:TVector3;Id:Int64=0);
  var F:Integer;V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Id;
    F:=G.VertexCount;
    V.Position:=P;G.AppendVertex(V,Mat);
    V.Position:=Q;G.AppendVertex(V,Mat);
    V.Position:=U;G.AppendVertex(V,Mat);
    if Flip then G.AppendTriangle(F+2,F+1,F) else G.AppendTriangle(F,F+1,F+2);
  end;
  function P(X,Z:Single):TVector3;
  begin Result:=Vector3(X,0,Z) end;
  function Distance(V:Integer):Single;
  begin Result:=8+R.Style[4*V+3] end;
  procedure Near(V:Integer;D:Single);
  begin
    Require(Abs(Distance(V)-D)<0.0001,Format('kind %d vertex %d distance %.6f',[Kind,V,Distance(V)]));
  end;
begin
  G:=TGroundCompositeMesh.Create;R:=nil;
  try
    G.ReserveForSlice(24,8);
    M:=GROUND_MAT_GRASS;Owner:=0;Y:=0;
    case Kind of
      1:Y:=1;
      2:M:=GROUND_MAT_PAVEMENT;
      3:Owner:=ROAD_CURB_OWNER;
      4:Owner:=ROAD_BUMP_OWNER;
      5:M:=GROUND_MAT_ROCK;
      6:M:=GROUND_MAT_SAND;
      7:M:=GROUND_MAT_SOIL;
    end;
    Face(M,Vector3(0,Y,0),Vector3(2,Y,0),Vector3(1,Y,0.5),Owner);
    case Kind of
      5:Face(Wet,P(0,0),P(2,0),P(1,1)); { faces overlap }
      6:begin { same endpoints, two disjoint water patches }
        Face(Wet,P(0,0),P(-2,-2),P(0,-2));
        Face(Wet,P(2,0),P(2,-1),P(4,-2));
      end;
      7:Face(Wet,P(0,0),P(2,0),P(2.6,-0.8)); { obtuse }
      8:Face(Wet,P(0,0),P(2,0),P(3,0)); { no water area }
      9:Face(Wet,P(2,0),P(3,-1),P(3,0)); { one point }
      10:begin { narrow channel, opposite banks }
        Face(Wet,P(0,0),P(2,0),P(0,-0.25));
        Face(Wet,P(2,0),P(2,-0.25),P(0,-0.25));
        Face(GROUND_MAT_SOIL,P(2,-0.25),P(0,-0.25),P(1,-2));
      end;
      11:; { dry }
      12:begin { a gap in the fan of adjacent grass faces }
        Face(Wet,P(0,0),P(2,0),P(1,-1.25));
        Face(M,P(2,0),P(1,0.5),P(3,0.5));
        Face(M,P(2,0),P(4,0),P(3,0.5));
        Face(Wet,P(2,0),P(4,0),P(3,-1.25));
      end;
      else Face(Wet,P(0,0),P(2,0),P(1,-1.25));
    end;
    Face(Wet,P(12,0),P(13,0),P(13,-1)); { isolated patch / tile boundary }
    G.TrimArrays;
    R:=PrepareRoadSurface(G,nil,Origin,Origin,1);
    Require(R<>nil,'missing result');
    Require(Length(R.Style)=G.VertexCount*4,'attribute count');
    for J:=G.VertexCount-3 to G.VertexCount-1 do Near(J,8);
    if not (Kind in [0,7,10,12]) then begin
      Require(Length(R.GrassEdges)=0,'false grass cut');
      for I:=0 to G.VertexCount-1 do Near(I,8);
      Exit;
    end;
    Require(Length(R.GrassEdges)=G.TriangleCount,'missing grass mask');
    if Flip then Require(R.GrassEdges[0]=16,'expected BC shore')
    else Require(R.GrassEdges[0]=8,'expected AB shore');
    Require(R.GrassEdges[1]=0,'water marked as land');
    Near(0,0);Near(1,0);Near(2,0.5);Near(3,0);Near(4,0);
    if Kind=0 then Near(5,1.25);
    if Kind=7 then Near(5,1);
    for I:=0 to 4 do begin
      Require(Abs(R.Coord[4*I])<0.0001,'bank normal x');
      Require(R.Coord[4*I+1]>0.999,'bank normal z');
      Require((R.Coord[4*I+2]=0) and (R.Coord[4*I+3]=0),'road handle');
    end;
    if Kind=12 then begin
      Require(R.GrassEdges[2]=0,'fan diagonal is not a real water edge');
      Require(Length(R.Verges)=G.VertexCount,'missing fan root distances');
      Require(Abs(R.Verges[6]+0.055)<0.0001,'untrimmed point of the fan');
      Require(Abs(R.Verges[7]-0.445)<0.0001,'untrimmed left edge');
      Require(Abs(R.Verges[8]-0.445)<0.0001,'untrimmed right edge');
      Require((R.Verges[1]=R.Verges[6]) and (R.Verges[9]=R.Verges[6]),'point seam');
      Require((R.Verges[2]=R.Verges[7]) and (R.Verges[11]=R.Verges[8]),'slope seam');
      Require((R.Style[4*6]=0) and (R.Style[4*6+1]=0),'bank triggers road shader');
    end;
    if Kind=10 then begin
      Near(5,0);Near(9,0);Near(10,0);Near(11,1.75);
      Require(R.Coord[5*4+1]<-0.999,'opposite direction lost');
    end;
    Require((Length(R.Puddles)=0) and (Length(R.Requests)=0),'no road pages');
  finally R.Free;G.Free end;
end;
var K:Integer;
begin
  for K:=0 to 12 do begin
    Check(K,False,TVector3.Zero);
    Check(K,True,Vector3(7630400,145,-5912210));
  end;
  WriteLn('PASS WaterBankTests checks=',Checks);
end.
