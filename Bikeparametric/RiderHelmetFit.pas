unit RiderHelmetFit;

{$mode objfpc}{$H+}

{ Fit the lower webbing of the stock road helmet in the profile editor.
  The shell, upper straps, UVs and index buffer never change. The loop
  remains part of the original rigid head attachment in every render path. }
interface

uses CastleVectors, X3DNodes, RiderBodyParameters;

type
  TRiderHelmetFit = class
  private
    FCoord:TCoordinateNode;
    FNormal:TNormalNode;
    FPositions,FNormals:array of TVector3;
    FHead,FJaw:Single;
    procedure BindShape(Node:TX3DNode);
  public
    class function Bind(const Root:TX3DNode):TRiderHelmetFit;static;
    procedure Fit(const P:TRiderBodyParameters);
  end;

implementation

uses SysUtils, Math;

const
  { avatareditor/tools/rider_helmet_fit.py, helmetWebbingRevision 2.
    Only the final loop, its end caps and the two buckle pieces. }
  LoopStart=2705;
  StockCount=2897;

procedure TRiderHelmetFit.BindShape(Node:TX3DNode);
var G:TAbstractComposedGeometryNode; C:TCoordinateNode; N:TNormalNode; I:Integer;
begin
  if (FCoord<>nil) or not(Node is TShapeNode) or
     not(TShapeNode(Node).Geometry is TAbstractComposedGeometryNode) then Exit;
  G:=TAbstractComposedGeometryNode(TShapeNode(Node).Geometry);
  if not(G.FdCoord.Value is TCoordinateNode) or
     not(G.FdNormal.Value is TNormalNode) then Exit;
  C:=TCoordinateNode(G.FdCoord.Value); N:=TNormalNode(G.FdNormal.Value);
  { Imported helmets can share the filename and the previous webbing has
    the same vertex count. Check both ends and the centre of the loop. }
  if (C.FdPoint.Count<>StockCount) or (N.FdVector.Count<>StockCount) or
     ((C.FdPoint.Items[LoopStart]-Vector3(0.071570,-0.005116,-0.015542)).LengthSqr>1e-10) or
     ((C.FdPoint.Items[LoopStart+64]-Vector3(0,-0.085400,0.030725)).LengthSqr>1e-10) or
     ((C.FdPoint.Items[LoopStart+128]-Vector3(-0.071570,-0.005116,-0.015542)).LengthSqr>1e-10) then Exit;
  FCoord:=C; FNormal:=N;
  SetLength(FPositions,StockCount-LoopStart);SetLength(FNormals,Length(FPositions));
  for I:=0 to High(FPositions) do begin
    FPositions[I]:=C.FdPoint.Items[LoopStart+I];
    FNormals[I]:=N.FdVector.Items[LoopStart+I];
  end;
end;

class function TRiderHelmetFit.Bind(const Root:TX3DNode):TRiderHelmetFit;
var Shell:TX3DNode;
begin
  Result:=nil;
  if Root=nil then Exit;
  Shell:=Root.FindNode(TShapeNode,'RoadHelmetShell_Primitive0',[fnNilOnMissing]);
  if Shell=nil then Exit;
  Result:=TRiderHelmetFit.Create;
  try
    Result.BindShape(Shell);
    if Result.FCoord=nil then FreeAndNil(Result);
  except
    FreeAndNil(Result);
    raise;
  end;
end;

procedure TRiderHelmetFit.Fit(const P:TRiderBodyParameters);
var I,J:Integer; A,N:TVector3;
  W,D,Taper,TaperD,K,Dx,Dy,Dz,Width:Single;
  procedure Ramp(const Y,Lo,Hi:Single;out Value,Derivative:Single);inline;
  var T:Single;
  begin
    T:=EnsureRange((-Y-Lo)/(Hi-Lo),0,1);
    Value:=T*T*(3-2*T);
    Derivative:=-6*T*(1-T)/(Hi-Lo);
  end;
begin
  if (P.HeadShape=FHead) and (P.JawBreadth=FJaw) then Exit;
  FHead:=P.HeadShape;FJaw:=P.JawBreadth;
  for I:=0 to High(FPositions) do begin
    J:=I+LoopStart;
    A:=FPositions[I];N:=FNormals[I];
    if (FHead<>0) or (FJaw<>0) then begin
      { The chin rises by about 18 mm between the two head targets.
        Resolve the lift in shell-local axes (14.5 degrees pitch).
        Height is carried by the skeleton, never by the strap. }
      Ramp(A.Y,0.010,0.084,W,D);
      Ramp(A.Y,0.010,0.060,Taper,TaperD);
      K:=0.070*FJaw-0.085*FHead;
      Width:=1+K*Taper;
      Dx:=A.X*K*TaperD;
      Dy:=0.0206*FHead;
      Dz:=0.0060*FHead;
      A.X:=A.X*Width;
      A.Y:=A.Y+Dy*W;
      A.Z:=A.Z+Dz*W;
      { Inverse transpose of the fit, including the bevels on the clasp. }
      N.X:=N.X/Width;
      N.Y:=(N.Y-Dx*N.X-Dz*D*N.Z)/(1+Dy*D);
      N:=N.Normalize;
    end;
    FCoord.FdPoint.Items[J]:=A;
    FNormal.FdVector.Items[J]:=N;
  end;
  FCoord.FdPoint.Changed;
  FNormal.FdVector.Changed;
end;

end.
