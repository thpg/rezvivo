program SpectatorPassTests;
{$mode objfpc}{$H+}

uses SysUtils, CastleVectors, CastleFrustum, CastleTransform,
  GameSpectators, GameSpectatorBehavior;

type
  TTestParams = class(TRenderParams)
    function GlobalLights: TAbstractLightInstancesList; override;
  end;

  TActorProbe = class(TCastleTransform)
  public
    Draws: Integer;
    procedure LocalRender(const Params: TRenderParams); override;
  end;

function TTestParams.GlobalLights: TAbstractLightInstancesList;
begin
  Result := nil;
end;

procedure TActorProbe.LocalRender(const Params: TRenderParams);
begin
  Inc(Draws);
end;

procedure TestPassFrustum;
var
  Crowd: TSpectatorPopulation;
  Foreground, Behind, Edge: TActorProbe;
  Params: TTestParams;
  Frustum: TFrustum;
  Projection: TMatrix4;

  function Place(const X: Single): TActorProbe;
  begin
    Result := TActorProbe.Create(Crowd);
    Result.Translation := Vector3(X, 0, 0);
    Crowd.Members.Add(Result);
  end;

  procedure ExpectDraws(FrontCalls, BackCalls, EdgeCalls: Integer);
  begin
    if (Foreground.Draws <> FrontCalls) or (Behind.Draws <> BackCalls) or
       (Edge.Draws <> EdgeCalls) then
      raise Exception.CreateFmt('Unexpected actor draws in pass (%d, %d, %d)',
        [Foreground.Draws, Behind.Draws, Edge.Draws]);
  end;

begin
  Crowd := TSpectatorPopulation.Create(nil);
  Params := TTestParams.Create;
  try
    Foreground := Place(0);
    Behind := Place(24);
    Edge := Place(10 + SpectatorCullRadius - 0.02);
    Projection := TMatrix4.Identity;
    Projection.Data[0, 0] := 0.1;
    Projection.Data[1, 1] := 0.1;
    Projection.Data[2, 2] := 0.1;
    Frustum.Init(Projection);
    Params.Frustum := @Frustum;
    Params.RenderingCamera := TRenderingCamera.Create;
    Params.RenderingCamera.Target := rtScreen;
    Crowd.Render(Params);
    ExpectDraws(1, 0, 1);

    Frustum.MoveVar(Vector3(24, 0, 0));
    Params.RenderingCamera.Target := rtShadowMap;
    Crowd.Render(Params);
    ExpectDraws(1, 1, 2);

    Frustum.MoveVar(Vector3(-24, 0, 0));
    Edge.Translation := Vector3(10 + SpectatorCullRadius + 0.02, 0, 0);
    Params.RenderingCamera.Target := rtScreen;
    Crowd.Render(Params);
    ExpectDraws(2, 1, 2);
  finally
    Params.RenderingCamera.Free;
    Params.Free;
    Crowd.Free;
  end;
end;

begin
  TestPassFrustum;
  Writeln('PASS camera and light use separate frusta and retain the edge of a waving spectator');
end.

