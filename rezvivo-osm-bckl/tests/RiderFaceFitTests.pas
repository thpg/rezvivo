program RiderFaceFitTests;
{$mode objfpc}{$H+}
{ A shared crowd model is fitted repeatedly. Its face must be identical to
  the first fit on a fresh instance, whatever the previous rider's height. }
uses SysUtils, Math, CastleVectors, X3DNodes, RiderTripo, TripoRig, RiderBodyParameters;

procedure Check(OK:Boolean; const Detail:string);
begin
  if not OK then raise Exception.Create(Detail);
end;

{ The close head is refined only after the two authored LODs are bound.
  These counts describe the stock RIDER.glb fixture. }
const SourceCount=5164;
type
  THeadProbe=class
    Mesh:array[0..2] of TIndexedTriangleSetNode;
    Points,Normals:array of TVector3;
    procedure Visit(Node:TX3DNode);
    procedure Capture(Rider:TTripoRiderScene);
    procedure CheckRefit;
  end;

procedure THeadProbe.Visit(Node:TX3DNode);
var Level:Integer;
begin
  if Pos('Head_Neck',Node.X3DName)=0 then Exit;
  if Pos('RiderLOD1_',Node.X3DName)=1 then Level:=1
  else if Pos('RiderLOD2_',Node.X3DName)=1 then Level:=2
  else if Pos('Head_Neck',Node.X3DName)=1 then Level:=0 else Exit;
  Mesh[Level]:=TShapeNode(Node).Geometry as TIndexedTriangleSetNode;
end;

procedure THeadProbe.Capture(Rider:TTripoRiderScene);
type TEdge=record A,B:TVector3 end;
var C:TCoordinateNode;N:TNormalNode;A:TFloatVertexAttributeNode;
  G:TIndexedTriangleSetNode;P,Q,R,Face:TVector3;I,J,K,NV,L,H,Count:Integer;
  Borders:array of TEdge;
  procedure Join(A,B:Integer);
  var X,Y:TVector3;K:Integer;
  begin
    if (A<SourceCount) and (B<SourceCount) then Exit;
    X:=C.FdPoint.Items[A];Y:=C.FdPoint.Items[B];
    for K:=0 to Count-1 do
      if ((Borders[K].A-Y).LengthSqr<1e-12)and((Borders[K].B-X).LengthSqr<1e-12) then begin
        Dec(Count);Borders[K]:=Borders[Count];Exit;
      end;
    Borders[Count].A:=X;Borders[Count].B:=Y;Inc(Count);
  end;
begin
  Rider.Scene.RootNode.EnumerateNodes(TShapeNode,@Visit,False);
  for I:=0 to 2 do Check(Assigned(Mesh[I]),'Missing head LOD');
  Check((TCoordinateNode(Mesh[1].Coord).FdPoint.Count=1230)and
        (Mesh[1].FdIndex.Count=6786),'Medium head topology changed');
  Check((TCoordinateNode(Mesh[2].Coord).FdPoint.Count=420)and
        (Mesh[2].FdIndex.Count=2172),'Far head topology changed');
  G:=Mesh[0];C:=TCoordinateNode(G.Coord);N:=TNormalNode(G.Normal);
  NV:=C.FdPoint.Count;
  Check((NV>SourceCount) and (NV<=SourceCount+240),'Unexpected crown vertex budget');
  Check((N.FdVector.Count=NV) and (G.FdSkinJoints0.Count=NV*4) and
        (G.FdSkinWeights0.Count=NV),'Missing crown skin data');
  for I:=0 to G.FdAttrib.Count-1 do begin
    A:=G.FdAttrib[I] as TFloatVertexAttributeNode;
    Check(A.FdValue.Count=NV*A.NumComponents,'Missing crown '+A.NameField);
  end;
  SetLength(Points,NV-SourceCount);SetLength(Normals,Length(Points));
  for I:=SourceCount to NV-1 do begin
    Points[I-SourceCount]:=C.FdPoint.Items[I];
    Normals[I-SourceCount]:=N.FdVector.Items[I];
    Check((C.FdPoint.Items[I].Y>1.5) and (G.FdSkinWeights0.Items[I].X=1),
      'A refined vertex affects the articulated face');
  end;
  SetLength(Borders,G.FdIndex.Count);Count:=0;
  for I:=0 to G.FdIndex.Count div 3-1 do begin
    J:=G.FdIndex.Items[I*3];K:=G.FdIndex.Items[I*3+1];L:=G.FdIndex.Items[I*3+2];
    H:=Max(J,Max(K,L));
    Check((Min(J,Min(K,L))>=0) and (H<NV),'Invalid head index');
    if H<SourceCount then Continue;
    Join(J,K);Join(K,L);Join(L,J);
    P:=C.FdPoint.Items[J];Q:=C.FdPoint.Items[K];R:=C.FdPoint.Items[L];
    Face:=TVector3.CrossProduct(Q-P,R-P);
    Check(TVector3.DotProduct(Face,N.FdVector.Items[J])>1e-9,'Reversed or flat crown triangle');
  end;
  WriteLn('CROWN extra_vertices=',Length(Points),' open_edges=',Count);
  Check(Count=0,'A split edge opened the skin');
end;

procedure THeadProbe.CheckRefit;
var C:TCoordinateNode;N:TNormalNode;I:Integer;
begin
  C:=TCoordinateNode(Mesh[0].Coord);N:=TNormalNode(Mesh[0].Normal);
  Check(C.FdPoint.Count=SourceCount+Length(Points),'Refit duplicated crown vertices');
  for I:=0 to High(Points) do begin
    Check((C.FdPoint.Items[SourceCount+I]-Points[I]).LengthSqr<1e-12,'Scalp moved after refit');
    Check((N.FdVector.Items[SourceCount+I]-Normals[I]).LengthSqr<1e-10,'Shading changed after refit');
  end;
end;

procedure CheckRefit(Rider:TTripoRiderScene;Head:THeadProbe);
var
  Target,Other,Plain:TRiderBodyParameters;
  Reference:TRigFitState;
  Rig:TTripoRig;
  Changed:Single;
  I:Integer;
  procedure AfterProfile(Sex,Height:Single);
  var J:Integer; Distance,NormalError:Single;
  begin
    Other:=DefaultRiderBody(Sex);
    Other.HeightCm:=Height;
    Other.JawBreadth:=-0.5;
    Other.CheekBreadth:=0.8;
    Rider.ApplyBodyParameters(Other);
    Rider.ApplyBodyParameters(Target);
    Head.CheckRefit;
    Check(Length(Reference.Positions)=Rig.VertexCount,'Unexpected topology change');
    Distance:=0; NormalError:=0;
    for J:=0 to Rig.VertexCount-1 do if Reference.Positions[J].Y>1.40 then begin
      Distance:=Max(Distance,V3Len(V3Sub(Reference.Positions[J],Rig.Positions[J])));
      NormalError:=Max(NormalError,V3Len(V3Sub(Reference.Normals[J],Rig.Normals[J])));
    end;
    WriteLn('After ',Height:0:1,' cm: max error (mm)=',Distance*1000:0:5,
      ' normal error=',NormalError:0:6);
    Check(Distance<1e-6,'Previous skeleton moved facial features');
    Check(NormalError<1e-5,'Previous skeleton changed face shading');
  end;
begin
  Plain:=DefaultRiderBody(0);
  Target:=Plain;
  Target.JawBreadth:=0.5; Target.CheekBreadth:=-0.2; Target.NoseProjection:=0.6;
  Target.EyeTilt:=0.65; Target.LipFullness:=0.7;
  Rider.ApplyBodyParameters(Target);
  Rig:=Rider.Rig;
  Head.Capture(Rider);
  Rig.CaptureFit(Reference);
  Rider.ApplyBodyParameters(Plain);
  Changed:=0;
  for I:=0 to Rig.VertexCount-1 do if Reference.Positions[I].Y>1.40 then
    Changed:=Max(Changed,V3Len(V3Sub(Reference.Positions[I],Rig.Positions[I])));
  Check(Changed>0.002,'Facial identity was not applied');
  AfterProfile(1,191);
  AfterProfile(0,156);
  AfterProfile(0.5,174);
end;

var Rider:TTripoRiderScene; Head:THeadProbe;
begin
  Check(ParamCount=1,'Expected RIDER.glb path');
  Rider:=TTripoRiderScene.Create; Head:=THeadProbe.Create;
  try
    Check(Rider.LoadGlb(ParamStr(1)) and Rider.HasParametricBody,'Load RIDER.glb');
    CheckRefit(Rider,Head);
    WriteLn('RIDER_FACE_FIT_OK');
  finally
    Head.Free;
    Rider.Free;
  end;
end.
