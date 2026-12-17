program GrassSurfaceTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils,Osm3dRenderGrass;
begin
  try RunGrassSurfaceTests;
  except on E:Exception do begin Writeln('FAIL: ',E.Message);Halt(1);end;end;
end.
