program RiderHelmetFitTests;
{$mode objfpc}{$H+}

{ Native CPU check using the shipping rider and its external road.glb.
  Pass data/avatars/RIDER.glb. No viewport, server or device required. }
uses {$ifdef unix}cthreads,{$endif} SysUtils,Math,CastleVectors,CastleFilesUtils,
  X3DNodes,RiderBodyParameters,RiderTripo,TripoRig,GameRiderWardrobe;

var Checks:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(Msg);
end;

function Shell(Actor:TTripoRiderScene):TIndexedTriangleSetNode;
var Node:TX3DNode;
begin
  Node:=Actor.Scene.RootNode.FindNode(TShapeNode,'RoadHelmetShell_Primitive0',[fnNilOnMissing]);
  Check(Node<>nil,'Missing road helmet');
  Result:=TShapeNode(Node).Geometry as TIndexedTriangleSetNode;
end;

procedure Test;
const LoopStart=2705;
var Actor,Other:TTripoRiderScene;
    P:TRiderBodyParameters;G:TIndexedTriangleSetNode;
    C,Second:TCoordinateNode;N:TNormalNode;
    Orig,RestN:array of TVector3;
    I,S,V,J,K,L:Integer;
    OldArea,Area,Q:TVector3;
    Point:TTripoVec3;
    Chin,Gap,LastGap,LastY,Bottom:Single;
begin
  Actor:=TTripoRiderScene.Create;
  Other:=TTripoRiderScene.Create;
  try
    if not Actor.LoadGlb(ParamStr(1)) then raise Exception.Create(Actor.LastError);
    G:=Shell(Actor);C:=TCoordinateNode(G.Coord);N:=TNormalNode(G.Normal);
    Check((C.FdPoint.Count=2897) and (N.FdVector.Count=2897),'Unexpected stock mesh');
    SetLength(Orig,C.FdPoint.Count);SetLength(RestN,Length(Orig));
    for I:=0 to High(Orig)do begin
      Orig[I]:=C.FdPoint.Items[I];RestN[I]:=N.FdVector.Items[I];
    end;
    if not Other.LoadGlb(ParamStr(1)) then raise Exception.Create(Other.LastError);
    Second:=TCoordinateNode(Shell(Other).Coord);
    Check(Second<>C,'Shared writable helmet');
    LastY:=-1;LastGap:=0;
    for S:=0 to 8 do begin
      P:=DefaultRiderBody(Ord(S mod 2=0));
      P.HeadShape:=Min(S,4)*0.25;
      case S of
        4:begin P.HeightCm:=160;P.WeightKg:=53 end;
        5:begin P.HeightCm:=185;P.JawBreadth:=1 end;
        6:begin P.HeightCm:=160;P.WeightKg:=83;P.JawBreadth:=-1 end;
        7:begin P.HeadShape:=0;P.JawBreadth:=1 end;
        8:P.HeadShape:=0;
      end;
      Actor.ApplyBodyParameters(P);
      for I:=0 to High(Orig) do begin
        Check((Orig[I]-Second.FdPoint.Items[I]).LengthSqr<1e-14,'Other rider changed');
        if (I<LoopStart) or (S=8) then begin
          Check((Orig[I]-C.FdPoint.Items[I]).LengthSqr<1e-14,'Shell moved or fit accumulated');
          Check((RestN[I]-N.FdVector.Items[I]).LengthSqr<1e-14,'Normal drift');
        end else
          Check(Abs(N.FdVector.Items[I].LengthSqr-1)<0.001,'Invalid band normal');
      end;
      for I:=0 to G.FdIndex.Count div 3-1 do begin
        J:=G.FdIndex.Items[I*3];K:=G.FdIndex.Items[I*3+1];L:=G.FdIndex.Items[I*3+2];
        if J<LoopStart then Continue;
        OldArea:=TVector3.CrossProduct(Orig[K]-Orig[J],Orig[L]-Orig[J]);
        Area:=TVector3.CrossProduct(C.FdPoint.Items[K]-C.FdPoint.Items[J],C.FdPoint.Items[L]-C.FdPoint.Items[J]);
        Check(TVector3.DotProduct(OldArea,Area)>OldArea.LengthSqr*0.35,'Folded webbing');
      end;
      { Measure the centre of the webbing beneath the chin in the 1.7 m
        bind mesh, before the neck and skull contribute to the riding pose.
        Leave room for the jaw to move relative to the rigid attachment. }
      Q:=Vector3(0,0,0);
      for I:=0 to 7 do Q:=Q+C.FdPoint.Items[LoopStart+8*8+I]*0.125;
      Bottom:=1.49044449+0.93991*Cos(DegToRad(14.5))*Q.Y+
        0.84738*Sin(DegToRad(14.5))*Q.Z;
      Chin:=2;
      for V:=0 to Actor.Rig.VertexCount-1 do begin
        Point:=Actor.Rig.Positions[V];
        if (Point.Y>1.404)and(Point.Y<1.478)and(Abs(Point.X)<0.007)
           and(Point.Z>0.052)and(Point.Z<0.073)then Chin:=Min(Chin,Point.Y);
      end;
      Gap:=Chin-Bottom;
      Writeln('shape=',P.HeadShape:0:2,' jaw=',P.JawBreadth:0:1,' bind_gap_mm=',Gap*1000:0:2);
      Check((Gap>0.003)and(Gap<0.013),'Strap lost the chin');
      if (S>0)and(S<=4)then begin
        Check(Bottom>LastY+0.003,'Strap not following head shape');
        Check(Abs(Gap-LastGap)<0.003,'Jump in fit');
      end;
      LastY:=Bottom;LastGap:=Gap;
    end;
  finally Other.Free;Actor.Free end;
end;

begin
  if ParamCount<>1 then raise Exception.Create('Expected data/avatars/RIDER.glb');
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExtractFileDir(ExtractFileDir(ExpandFileName(ParamStr(1)))));
  RiderAssetResolver:=nil;
  Test;
  Writeln('PASS rider_helmet_fit ',Checks,' checks');
end.
