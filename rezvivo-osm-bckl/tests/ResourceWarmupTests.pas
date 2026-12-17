program ResourceWarmupTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,CastleInternalResourceWarmup;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S) end;
var A,B,F,G:TStringList;S:TResourceWarmupStats;Caught:Boolean;
begin
 A:=NewResourceWarmupKeys;B:=NewResourceWarmupKeys;F:=NewResourceWarmupKeys;G:=NewResourceWarmupKeys;
 try
 Check(ResourceWarmupAllows(A,'normal'),'outside scope untouched');
 BeginResourceWarmup('color',1,F);
 try
 Check(ResourceWarmupAllows(A,'layout1'),'first considered');
 Check(ResourceWarmupAllows(A,'layout2'),'undrawn consideration spends no budget');
 ResourceWarmupDrawn(A,'layout1');
 Check(not ResourceWarmupAllows(A,'layout1'),'program/layout reused');
 Check(not ResourceWarmupAllows(A,'layout2'),'budget deferred');
 Caught:=False;try BeginResourceWarmup('nested',1,G)except on EInvalidOp do Caught:=True end;
 Check(Caught and ResourceWarmupActive,'nested preserves outer');
 finally S:=EndResourceWarmup end;
 Check((S.Draws=1)and(S.Deferred=1)and(S.Reused=1),'actual draw counters');
 BeginResourceWarmup('color',4,F);
 try Check(ResourceWarmupAllows(A,'layout2'),'deferred next step');ResourceWarmupDrawn(A,'layout2');
 Check(ResourceWarmupAllows(A,'layout2/format2'),'different format');ResourceWarmupDrawn(A,'layout2/format2');
 Check(ResourceWarmupAllows(B,'layout1'),'different program');ResourceWarmupDrawn(B,'layout1');
 Check(ResourceWarmupAllows(nil,'fallback'),'nil cache fallback');ResourceWarmupDrawn(nil,'fallback');
 finally EndResourceWarmup end;
 BeginResourceWarmup('shadow',1,F);
 try Check(ResourceWarmupAllows(A,'layout1'),'different target');ResourceWarmupDrawn(A,'layout1') finally EndResourceWarmup end;
 BeginResourceWarmup('color',1,F);
 try Check(not ResourceWarmupAllows(nil,'fallback'),'same model fallback retained') finally EndResourceWarmup end;
 BeginResourceWarmup('color',1,G);
 try Check(ResourceWarmupAllows(nil,'fallback'),'different model fallback cold') finally EndResourceWarmup end;
 A.Free;A:=NewResourceWarmupKeys;
 BeginResourceWarmup('color',1,F);
 try Check(ResourceWarmupAllows(A,'layout1'),'new program lifetime cold');raise EAbort.Create('simulated draw failure')
 except on EAbort do S:=EndResourceWarmup end;
 Check(not ResourceWarmupActive,'exception cleanup');
 Caught:=False;try BeginResourceWarmup('color',0,F)except on EArgumentException do Caught:=True end;
 Check(Caught and not ResourceWarmupActive,'invalid begin inactive');
 Caught:=False;try BeginResourceWarmup('color',1,nil)except on EArgumentException do Caught:=True end;
 Check(Caught and not ResourceWarmupActive,'nil fallback rejected');
 {$if declared(ResourceWarmupParallelLinks)}
 BeginResourceWarmup('async',1,F,0,16,0,False,True);
 try
  Check(ResourceWarmupParallelLinks,'parallel traversal active');
  ResourceWarmupLinkPending;
 finally S:=EndResourceWarmup end;
 Check((S.PendingLinks=1) and (S.Deferred=1) and (S.Draws=0),'pending link defers the draw');
 Check(not ResourceWarmupParallelLinks,'parallel scope restored');
 BeginResourceWarmup('async',1,F);
 try
  Check(not ResourceWarmupParallelLinks,'ordinary scope stays synchronous');
  Check(ResourceWarmupAllows(A,'still cold'),'pending link never counts as a draw');
 finally S:=EndResourceWarmup end;
 Check(S.PendingLinks=0,'fresh traversal has no pending visits');
 {$endif}
 WriteLn('PASS ResourceWarmupTests');
 finally if ResourceWarmupActive then EndResourceWarmup;A.Free;B.Free;F.Free;G.Free end;
end.
