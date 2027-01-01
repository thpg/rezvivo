unit Osm3dWaterWake;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors,X3DNodes;

type
  { Three nearest wakes per view. No GL resources or scene references in
    the frame: it can be copied with the rest of the ride's visual state. }
  TWaterWakeFrame=record
  private
    FCount:Integer;
    FDistance2:array[0..2] of Single;
    FTrack,FDrive:array[0..2] of TVector4;
  public
    procedure Add(const Eye,Center,Forward:TVector3;Speed,Curvature,Run:Single);
    property Count:Integer read FCount;
  end;

procedure BindWaterWakes(Effect:TEffectNode);
procedure PresentWaterWakes(const Frame:TWaterWakeFrame);

implementation

uses Classes,Math,SysUtils,X3DFields,CastleSceneCore;

type
  TWakeBinding=class
    Effect:TEffectNode;
    Active:Boolean;
    Track,Drive:array[0..2] of TSFVec4f;
    procedure Gone(const Node:TX3DNode);
    procedure Publish(const Frame:TWaterWakeFrame);
  end;

var
  Guard:TRTLCriticalSection;
  Bindings:TList;
  Empty:Boolean=True;

procedure TWaterWakeFrame.Add(const Eye,Center,Forward:TVector3;Speed,Curvature,Run:Single);
var D,L:Single;I:Integer;
begin
  D:=(Center-Eye).LengthSqr;
  if (D>Sqr(80.0)) or ((FCount=Length(FTrack)) and (D>=FDistance2[High(FTrack)])) then Exit;
  L:=Hypot(Forward.X,Forward.Z);
  if L<1e-4 then Exit;
  I:=Min(FCount,High(FTrack));
  while (I>0) and (D<FDistance2[I-1]) do begin
    FDistance2[I]:=FDistance2[I-1];
    FTrack[I]:=FTrack[I-1];FDrive[I]:=FDrive[I-1];Dec(I);
  end;
  if FCount<Length(FTrack) then Inc(FCount);
  FDistance2[I]:=D;
  FTrack[I]:=Vector4(Center.X,Center.Z,Forward.X/L,Forward.Z/L);
  FDrive[I]:=Vector4(Center.Y,EnsureRange(Abs(Speed)/5,0.0,1.0),
    EnsureRange(Curvature,-0.17,0.17),EnsureRange(Run,0.0,8.0));
end;

procedure TWakeBinding.Gone(const Node:TX3DNode);
begin
  EnterCriticalSection(Guard);
  try Bindings.Remove(Self) finally LeaveCriticalSection(Guard) end;
  Free;
end;

procedure BindWaterWakes(Effect:TEffectNode);
var B:TWakeBinding;I:Integer;
begin
  B:=TWakeBinding.Create;B.Effect:=Effect;
  for I:=0 to High(B.Track) do begin
    B.Track[I]:=TSFVec4f.Create(Effect,True,'rz_wake_track'+IntToStr(I),TVector4.Zero);
    B.Drive[I]:=TSFVec4f.Create(Effect,True,'rz_wake_drive'+IntToStr(I),TVector4.Zero);
    Effect.AddCustomField(B.Track[I]);Effect.AddCustomField(B.Drive[I]);
  end;
  Effect.AddDestructionNotification(@B.Gone);
  EnterCriticalSection(Guard);
  try Bindings.Add(B) finally LeaveCriticalSection(Guard) end;
end;

procedure TWakeBinding.Publish(const Frame:TWaterWakeFrame);
var I:Integer;
begin
  { Do not send events into the graph of a worker assembling a tile. }
  if not (Effect.Scene is TCastleSceneCore) or not TCastleSceneCore(Effect.Scene).Exists then Exit;
  Active:=Frame.Count>0;
  for I:=0 to High(Track) do begin
    if I<Frame.FCount then begin
      if not TVector4.PerfectlyEquals(Track[I].Value,Frame.FTrack[I]) then Track[I].Send(Frame.FTrack[I]);
      if not TVector4.PerfectlyEquals(Drive[I].Value,Frame.FDrive[I]) then Drive[I].Send(Frame.FDrive[I]);
    end else if not TVector4.PerfectlyEquals(Track[I].Value,TVector4.Zero) then Track[I].Send(TVector4.Zero);
  end;
end;

procedure PresentWaterWakes(const Frame:TWaterWakeFrame);
var I:Integer;
begin
  if (Frame.Count=0) and Empty then Exit;
  EnterCriticalSection(Guard);
  try
    Empty:=Frame.Count=0;
    for I:=0 to Bindings.Count-1 do with TWakeBinding(Bindings[I]) do begin
      if (Frame.Count>0) or Active then Publish(Frame);
      { A temporarily hidden tile must get its clear when reactivated. }
      if Active then Empty:=False;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

initialization
  InitCriticalSection(Guard);
  Bindings:=TList.Create;
finalization
  while Bindings.Count>0 do begin
    with TWakeBinding(Bindings.Last) do begin
      Effect.RemoveDestructionNotification(@Gone);
      Free;
    end;
    Bindings.Delete(Bindings.Count-1);
  end;
  Bindings.Free;
  DoneCriticalSection(Guard);
end.
