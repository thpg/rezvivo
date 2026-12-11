unit CharacterResourceDiagnostics;
{$mode objfpc}{$H+}
interface
uses fpjson;
procedure SnapshotCharacterResources(Dest:TJSONObject);
implementation
uses RiderBodyMorph, CharacterModelLibrary, CharacterAssetLibrary, CharacterMorphLibrary,
  CastleInternalSharedGeometry;
procedure SnapshotCharacterResources(Dest:TJSONObject);
var M:TCharacterModelStats;A:TCharacterAssetStats;G:TSharedGeometryStats;
  B:TCharacterMorphStats;O:TJSONObject;
begin
  Dest.Add('fitted_mesh',TJSONObject.Create(['calls',Int64(MeshFitCount),'apply_ms',Int64(MeshFitApplyMs)]));
  M:=CharacterModelStatistics;A:=CharacterAssetStatistics;G:=SharedGeometryStatistics;
  O:=TJSONObject.Create;Dest.Add('models',O);
  O.Add('requests',Int64(M.Requests));O.Add('hits',Int64(M.Hits));
  O.Add('parses',Int64(M.Parses));O.Add('templates',M.Templates);
  O.Add('evictions',Int64(M.Evictions));O.Add('parse_ms',Int64(M.ParseMs));
  O.Add('clone_ms',Int64(M.CloneMs));
  O.Add('estimated_retained_bytes',Int64(M.EstimatedRetainedBytes));
  O:=TJSONObject.Create;Dest.Add('authored_data',O);
  O.Add('header_reads',Int64(A.HeaderReads));O.Add('block_reads',Int64(A.BlockReads));
  O.Add('block_hits',Int64(A.BlockHits));O.Add('bytes_read',Int64(A.BytesRead));
  O.Add('bytes_copied',Int64(A.BytesCopied));
  O.Add('reader_views',Int64(A.ReaderViews));O.Add('viewed_bytes',Int64(A.ViewedBytes));
  O.Add('retained_data_bytes',Int64(A.RetainedBytes));O.Add('evictions',Int64(A.Evictions));
  B:=CharacterMorphStatistics;
  O:=TJSONObject.Create;Dest.Add('body_definitions',O);
  O.Add('requests',Int64(B.Requests));O.Add('hits',Int64(B.Hits));
  O.Add('parses',Int64(B.Parses));O.Add('definitions',B.Definitions);
  O.Add('retained_vector_bytes',Int64(B.RetainedVectorBytes));
  O.Add('read_bytes',Int64(B.ReadBytes));O.Add('evictions',Int64(B.Evictions));
  O:=TJSONObject.Create;Dest.Add('gpu_source',O);
  O.Add('acquires',Int64(G.Acquires));O.Add('hits',Int64(G.Hits));
  O.Add('uploads',Int64(G.Uploads));O.Add('uploaded_bytes',Int64(G.UploadedBytes));
  O.Add('streams',Int64(G.LiveStreams));O.Add('gpu_bytes',Int64(G.LiveBytes));
  O.Add('referenced_bytes',Int64(G.ReferencedBytes));
  { Collision-safe comparison retains a CPU copy of each unique source. }
  O.Add('cpu_comparison_bytes',Int64(G.LiveBytes));
  O.Add('saved_gpu_bytes',Int64(G.ReferencedBytes-G.LiveBytes));
end;
end.
