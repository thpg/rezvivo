{ Offsets follow the stored direction of each OSM way. The two footways
  cross the Yauza in the same direction. The flyover roads run opposite
  to one another. Only the flyover has a high concrete median. }
procedure ApplyBridgeCatalogue(Id:Int64;var D:TBridgeDetails);
begin
  case Id of
    { The short sidewalk along the downstream approach has its own
      endpoints. Its elevation belongs to the carriageway, not the bank. }
    110887742:begin
      D.WalkwayOf:=39521183;
      D.PositiveRail:=brMetal;D.NegativeRail:=brMetal
    end;
    156291358:D.MedianPeer:=239164442;
    239164442:D.MedianPeer:=156291358;
    136514654,136577474:begin
      D.PositiveRail:=brMetal;D.NegativeRail:=brMetal;
      if Id=136514654 then D.LampSide:=1 else D.LampSide:=-1;
      D.LampSpacing:=29;D.LampHeight:=10.2;D.LampInset:=0.39;
    end;
    28071684,28071686:begin
      D.LampSide:=-1;D.LampSpacing:=33;D.LampHeight:=10.7;D.LampInset:=0.18;
    end;
  end;
end;
