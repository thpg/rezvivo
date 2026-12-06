{ Canonical material gap in metres for the cut and the fitted surface.
  Kept independent of the engine and rig used by the standalone editor. }
function CharacterTopEase(Kind:Integer;Y:Single):Single;
var T:Single;
begin
  T:=EnsureRange((1.28-Y)/0.25,0,1);T:=T*T*(3-2*T);
  case Kind of
    3:Result:=0.009+0.009*T;
    4:Result:=0.014+0.013*T;
    else Result:=0.006+0.004*T;
  end;
end;
