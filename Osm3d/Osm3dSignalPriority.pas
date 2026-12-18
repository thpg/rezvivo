unit Osm3dSignalPriority;
{$mode objfpc}{$H+}

{ A small main-thread overlay on the normal traffic signal cycle.
  A second junction can enter clearance before the first has been released.
  Vehicles and the batched signal heads read the same phase. }
interface

const
  SignalGreenZ=0;
  SignalAmberZ=1;
  SignalGreenX=2;
  SignalAmberX=3;
  SignalAllRed=4;
  MaxSignalNode=Int64($FFFFFFFFFFFF);
  PrioritySignalCount=2;

procedure ResetSignalPriority;
procedure RequestSignalPriority(Node:Int64;Green,Normal:Integer);
procedure AdvanceSignalPriority(Seconds:Single;Normal:Integer);
function LocalSignalPhase(Node:Int64;Normal:Integer):Integer;
function SignalPriorityRevision:QWord;
function PriorityNode(Slot:Integer):Int64;

implementation

const
  AmberSeconds=1.5;
  ClearanceSeconds=1.2;
  TailSeconds=2.1;
type
  TPriority=record
    Node:Int64;
    Phase,Target:Integer;
    Remaining,Hold:Single;
  end;

var
  Active:array[0..PrioritySignalCount-1] of TPriority;
  Revision:QWord;

function SignalPriorityRevision:QWord;
begin Result:=Revision end;

function PriorityNode(Slot:Integer):Int64;
begin Result:=Active[Slot].Node end;

function LocalSignalPhase(Node:Int64;Normal:Integer):Integer;
var I:Integer;
begin
  if Node>0 then
    for I:=0 to High(Active) do
      if Active[I].Node=Node then Exit(Active[I].Phase);
  Result:=Normal;
end;

procedure ResetSignalPriority;
var I:Integer;
begin
  for I:=0 to High(Active) do if Active[I].Node<>0 then begin
    Active[I]:=Default(TPriority);
    Inc(Revision);
  end;
end;

procedure StartClearance(var P:TPriority);
begin
  if P.Phase in [SignalGreenX,SignalAmberX] then P.Phase:=SignalAmberX
  else P.Phase:=SignalAmberZ;
  P.Remaining:=AmberSeconds;
end;

procedure RequestSignalPriority(Node:Int64;Green,Normal:Integer);
var I,Slot:Integer;
begin
  if (Node<=0) or (Node>MaxSignalNode) or
     not (Green in [SignalGreenZ,SignalGreenX]) then Exit;
  Slot:=-1;
  for I:=High(Active) downto 0 do begin
    if Active[I].Node=0 then Slot:=I
    else if Active[I].Node=Node then begin
      { Keep the original axis while the rider turns inside the junction. }
      if Active[I].Target=Green then Active[I].Hold:=TailSeconds;
      Exit;
    end;
  end;
  if Slot<0 then Exit;
  with Active[Slot] do begin
    Target:=Green;
    Phase:=Normal;
    Hold:=TailSeconds;
    if Phase<>Target then StartClearance(Active[Slot]);
  end;
  Active[Slot].Node:=Node;
  Inc(Revision);
end;

procedure AdvanceSignalPriority(Seconds:Single;Normal:Integer);
var I:Integer; P:^TPriority;
begin
  if Seconds<=0 then Exit;
  for I:=0 to High(Active) do begin
    P:=@Active[I];
    if P^.Node=0 then Continue;
    P^.Hold:=P^.Hold-Seconds;
    if P^.Phase in [SignalGreenZ,SignalGreenX] then begin
      if P^.Hold>0 then Continue;
      if P^.Phase=Normal then P^:=Default(TPriority)
      else StartClearance(P^);
    end else begin
      P^.Remaining:=P^.Remaining-Seconds;
      if P^.Remaining>0 then Continue;
      { Do not skip the red interval, even on a long frame. If the rider
        stopped, left or turned away, hand the node back to the clock. }
      if P^.Phase<>SignalAllRed then begin
        P^.Phase:=SignalAllRed;
        P^.Remaining:=ClearanceSeconds;
      end else if P^.Hold>0 then P^.Phase:=P^.Target
      else P^:=Default(TPriority);
    end;
    Inc(Revision);
  end;
end;

end.
