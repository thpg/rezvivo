unit CharacterAttachmentLights;
{$mode objfpc}{$H+}

{ Small, private light values for an independently rendered attachment.
  The character graph stays shared. Never make its local lights global: that
  would change the illumination of every other actor in the viewport. }
interface
uses SysUtils, CastleScene, CastleVectors, CastleRenderInstance, X3DNodes,
  X3DFields;
type
  TCharacterAttachmentLights = class
  private
    type TBinding = record Source, Target: TX3DField end;
    var FScene, FSource: TCastleScene;
      FContent: TGroupNode;
      FLights: array of TDirectionalLightNode;
      FDirections: array of TSFVec3f;
      FBindings: array of TBinding;
    procedure Bind(Source, Target: TX3DField);
    procedure Prepare(Source, Target: TCastleScene);
  public
    destructor Destroy; override;
    procedure Clear;
    procedure Update(Source, Target: TCastleScene;
      const Packet: ICastleRenderInstance; const ModelTransform: TMatrix4);
  end;
implementation
uses RiderShaderSharing, RiderScreenLighting;

procedure TCharacterAttachmentLights.Bind(Source, Target: TX3DField);
var I: Integer;
begin
  I:=Length(FBindings); SetLength(FBindings,I+1);
  FBindings[I].Source:=Source; FBindings[I].Target:=Target;
end;

destructor TCharacterAttachmentLights.Destroy;
begin Clear; inherited end;

procedure TCharacterAttachmentLights.Clear;
var I: Integer; Child: TAbstractChildNode;
begin
  if FScene<>nil then begin
    FScene.BeginChangesSchedule;
    try
      for I:=0 to High(FLights) do FScene.RootNode.RemoveChildren(FLights[I]);
      if FContent<>nil then begin
        while FContent.FdChildren.Count>0 do begin
          Child:=TAbstractChildNode(FContent.FdChildren[0]);
          FScene.RootNode.AddChildren(Child);
          FContent.RemoveChildren(Child);
        end;
        FScene.RootNode.RemoveChildren(FContent);
      end;
    finally FScene.EndChangesSchedule end;
  end;
  FLights:=nil; FDirections:=nil; FBindings:=nil;
  FScene:=nil; FSource:=nil; FContent:=nil;
end;

procedure TCharacterAttachmentLights.Prepare(Source, Target: TCastleScene);
var I,J,K,N: Integer; S,D: TDirectionalLightNode; SE,DE: TEffectNode;
  SF,DF: TX3DField; Child: TAbstractChildNode;
begin
  Clear;
  FScene:=Target; FSource:=Source;
  Target.BeginChangesSchedule;
  try
    { Preserve parent-before-child light priority and the engine's per-shape
      light limit, including the bicycle's original local environment. }
    FContent:=TGroupNode.Create;
    FContent.X3DName:='CharacterAttachmentContent';
    FContent.KeepExistingBegin;
    while Target.RootNode.FdChildren.Count>0 do begin
      Child:=TAbstractChildNode(Target.RootNode.FdChildren[0]);
      FContent.AddChildren(Child); Target.RootNode.RemoveChildren(Child);
    end;
    Target.RootNode.AddChildren(FContent);
    FContent.KeepExistingEnd;
    { The root's punctual lights illuminated the bicycle in the old nested
      graph. Environment lighting was intentionally scoped to the body only. }
    for I:=0 to Source.RootNode.FdChildren.Count-1 do
      if Source.RootNode.FdChildren[I] is TDirectionalLightNode then begin
        S:=TDirectionalLightNode(Source.RootNode.FdChildren[I]);
        if S.Global then Continue;
        D:=TDirectionalLightNode(S.DeepCopy);
        Target.RootNode.AddChildren(D);
        N:=Length(FLights); SetLength(FLights,N+1); SetLength(FDirections,N+1);
        FLights[N]:=D; FDirections[N]:=S.FdDirection;
        Bind(S.FdColor,D.FdColor); Bind(S.FdIntensity,D.FdIntensity);
        Bind(S.FdAmbientIntensity,D.FdAmbientIntensity); Bind(S.FdOn,D.FdOn);
        for J:=0 to S.FdEffects.Count-1 do begin
          if not(S.FdEffects[J] is TEffectNode) then Continue;
          SE:=TEffectNode(S.FdEffects[J]); DE:=TEffectNode(D.FdEffects[J]);
          DE.UniformMissing:=SE.UniformMissing;
          DE.InternalCacheVertexAnimation:=SE.InternalCacheVertexAnimation;
          RegisterCopiedRiderScreenSun(DE,Target);
          ShareRiderEffect(DE);
          if SE.InterfaceDeclarations=nil then Continue;
          for K:=0 to SE.InterfaceDeclarations.Count-1 do begin
            SF:=SE.InterfaceDeclarations[K].Field;
            DF:=DE.InterfaceDeclarations[K].Field;
            if (SF<>nil) and not SF.InternalRenderPassUniform and not(SF is TSFNode) and not(SF is TMFNode) then Bind(SF,DF);
          end;
        end;
      end;
  finally Target.EndChangesSchedule end;
end;

procedure TCharacterAttachmentLights.Update(Source, Target: TCastleScene;
  const Packet: ICastleRenderInstance; const ModelTransform: TMatrix4);
var I: Integer; Value: TX3DField; Direction: TVector3; LightTransform: TMatrix4;
begin
  if (Source=nil) or (Target=nil) then begin Clear; Exit end;
  if (FSource<>Source) or (FScene<>Target) then Prepare(Source,Target);
  { Both actors are siblings in the bicycle transform. The old inverse
    BikeFrame affected the geometry, while the lights stayed in rider space. }
  LightTransform:=Target.InverseTransform * ModelTransform;
  Target.BeginChangesSchedule;
  try
    for I:=0 to High(FBindings) do begin
      Value:=FBindings[I].Source;
      if Packet<>nil then Value:=TX3DField(Packet.ResolveValue(Value));
      if not FBindings[I].Target.Equals(Value) then FBindings[I].Target.Send(Value);
    end;
    for I:=0 to High(FLights) do begin
      Value:=FDirections[I];
      if Packet<>nil then Value:=TX3DField(Packet.ResolveValue(Value));
      Direction:=LightTransform.MultDirection(TSFVec3f(Value).Value);
      if (FLights[I].Direction.X<>Direction.X) or
         (FLights[I].Direction.Y<>Direction.Y) or
         (FLights[I].Direction.Z<>Direction.Z) then FLights[I].Direction:=Direction;
    end;
  finally Target.EndChangesSchedule end;
end;
end.
