unit GameRideCompletion;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses SysUtils,fpjson;

function ReadCompletedRide(const Path,Account:String;
  const SessionDirectory:String=''):TJSONObject;
procedure CompleteSavedRide(const Path,Account:String;
  const SessionDirectory:String='');
procedure CancelSavedRideCompletion(const Path,Account:String;
  const SessionDirectory:String='');
procedure CommitRideCompletion(const Path,Account,SessionDirectory:String);
procedure RepairRideCompletions(const Account,SessionDirectory:String);

implementation
uses Classes,jsonparser,GameJournalWriter,GameSensorLog,GameRideJournalRecovery,DebugLog;

function ReadObject(const Path:String):TJSONObject;
var F:TFileStream;D:TJSONData;
begin
  Result:=nil;
  F:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try D:=GetJSON(F);finally F.Free;end;
  if not(D is TJSONObject)then begin D.Free;raise EReadError.Create('Invalid saved ride');end;
  Result:=TJSONObject(D);
end;

procedure Validate(const Path,Account:String;O:TJSONObject);
var Id:String;
begin
  Id:=O.Get('id','');
  if(Id='')or(ExtractFileName(Id)<>Id)or(Pos('..',Id)>0)or
    not SameFileName(ExtractFileName(Path),Id+'.json')or
    (O.Get('account','')<>Account)then
    raise EReadError.Create('Saved ride belongs to a different account');
end;

procedure ValidateJournal(const Journal,Account,SessionDirectory:String;RequireOwner:Boolean);
var Dir:String;
begin
  Dir:=SessionDirectory;
  if Dir=''then Dir:=IncludeTrailingPathDelimiter(Account)+'sessions';
  if(Journal='')or not SameText(ExtractFileExt(Journal),'.csv')or
    not SameFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(Journal))),
      ExcludeTrailingPathDelimiter(ExpandFileName(Dir)))then
    raise EReadError.Create('Saved ride journal is outside the account session directory');
  if(RequireOwner or FileExists(Journal+'.owner'))and
    not RideJournalOwnerMatches(Journal,Account)then
    raise EReadError.Create('Saved ride journal belongs to a different account');
end;

function ReadCandidate(const Path:String):TJSONObject;
begin
  if FileExists(Path)then Result:=ReadObject(Path)
  else Result:=ReadObject(Path+'.completing');
end;

procedure CommitLocked(const Path,Account,Journal:String);
var O,Pending:TJSONObject;Stage:String;
begin
  Stage:=Path+'.completing';
  O:=nil;Pending:=nil;
  try
    if FileExists(Path)then begin
      O:=ReadObject(Path);Validate(Path,Account,O);
      if O.Get('journal','')<>Journal then raise EReadError.Create('Saved ride journal changed');
    end;
    if(O=nil)or not O.Get('complete',False)then begin
      Pending:=ReadObject(Stage);Validate(Path,Account,Pending);
      if not Pending.Get('complete',False)or(Pending.Get('journal','')<>Journal)then
        raise EReadError.Create('Invalid saved ride completion');
      AtomicSnapshot(Path,Pending.AsJSON);
    end;
    { Upload checks this marker, so release it only after the final JSON is durable. }
    if FileExists(Journal+'.active')and not DeleteFile(Journal+'.active')then
      raise EWriteError.Create('Could not release saved ride for upload: '+SysErrorMessage(GetLastOSError));
    if FileExists(Stage)then DeleteFile(Stage);
  finally Pending.Free;O.Free;end;
end;

procedure CommitRideCompletion(const Path,Account,SessionDirectory:String);
var O:TJSONObject;Journal:String;Guard:TFileStream;
begin
  O:=ReadCandidate(Path);
  try
    Validate(Path,Account,O);Journal:=O.Get('journal','');
    ValidateJournal(Journal,Account,SessionDirectory,O.Get('complete',False));
  finally O.Free;end;
  Guard:=LockRideJournal(Journal);
  try
    ValidateJournal(Journal,Account,SessionDirectory,True);
    CommitLocked(Path,Account,Journal);
  finally Guard.Free end;
end;

function ReadCompletedRide(const Path,Account:String;
  const SessionDirectory:String):TJSONObject;
var Journal,ErrorText:String;
begin
  Result:=ReadCandidate(Path);
  Journal:=Result.Get('journal','');
  if not FileExists(Path+'.completing')and
    not(Result.Get('complete',False)and FileExists(Journal+'.active'))then Exit;
  ErrorText:='';
  try CommitRideCompletion(Path,Account,SessionDirectory);
  except on E:Exception do ErrorText:=E.Message;end;
  Result.Free;
  Result:=ReadCandidate(Path);
  if ErrorText<>''then Result.Strings['save_error']:=ErrorText;
end;

procedure CompleteSavedRide(const Path,Account:String;
  const SessionDirectory:String);
var O:TJSONObject;Journal:String;Guard:TFileStream;
begin
  O:=ReadCandidate(Path);
  try Validate(Path,Account,O);Journal:=O.Get('journal','');
  finally O.Free;end;
  if(Journal='')and not FileExists(Path+'.completing')then Exit;
  ValidateJournal(Journal,Account,SessionDirectory,False);
  Guard:=LockRideJournal(Journal);
  try
    ValidateJournal(Journal,Account,SessionDirectory,False);
    if not FileExists(Path+'.completing')then begin
      O:=ReadObject(Path);
      try
        Validate(Path,Account,O);
        if O.Get('journal','')<>Journal then raise EReadError.Create('Saved ride journal changed');
        if not O.Get('complete',False)then begin
          if not(O.Find('resume')is TJSONObject)or
            not FileExists(Journal)or not FileExists(Journal+'.active')then
            raise EReadError.Create('Saved ride is unavailable');
          RecoverJournalTail(O,TSensorLog.LoadSession(Journal,True));
          if not FileExists(Journal+'.owner')then AtomicSnapshot(Journal+'.owner',Account);
          O.Delete('resume');O.Delete('save_error');O.Booleans['complete']:=True;
          AtomicSnapshot(Path+'.completing',O.AsJSON);
        end;
      finally O.Free;end;
    end;
    ValidateJournal(Journal,Account,SessionDirectory,True);
    CommitLocked(Path,Account,Journal);
  finally Guard.Free;end;
end;

procedure CancelSavedRideCompletion(const Path,Account:String;
  const SessionDirectory:String);
var O:TJSONObject;Stage,Journal:String;Guard:TFileStream;
begin
  O:=ReadObject(Path);
  try Validate(Path,Account,O);Journal:=O.Get('journal','');
  finally O.Free;end;
  ValidateJournal(Journal,Account,SessionDirectory,False);
  Guard:=LockRideJournal(Journal);
  try
    O:=ReadObject(Path);
    try
      Validate(Path,Account,O);
      if O.Get('complete',False)or(O.Get('journal','')<>Journal)or
        not FileExists(Journal+'.active')then
        raise EReadError.Create('Saved ride is no longer available');
      Stage:=Path+'.completing';
      if FileExists(Stage)and not DeleteFile(Stage)then
        raise EWriteError.Create('Could not reopen saved ride; please retry');
    finally O.Free;end;
  finally Guard.Free;end;
end;

procedure RepairRideCompletions(const Account,SessionDirectory:String);
var Dir,Path,StringName:String;SR:TSearchRec;O:TJSONObject;Pass:Integer;
begin
  Dir:=IncludeTrailingPathDelimiter(Account)+'activities'+PathDelim;
  for Pass:=0 to 1 do begin
    if Pass=0 then StringName:='*.json' else StringName:='*.json.completing';
    if FindFirst(Dir+StringName,faAnyFile,SR)<>0 then Continue;
    try
      repeat
        if(SR.Attr and faDirectory)<>0 then Continue;
        Path:=Dir+SR.Name;
        if Pass=1 then begin
          Path:=ChangeFileExt(Path,'');
          if FileExists(Path)then Continue;
        end;
        try
          O:=ReadCompletedRide(Path,Account,SessionDirectory);
          try
            if O.Get('save_error','')<>''then Logger.Warning('[RideCompletion] '+O.Get('save_error',''));
          finally O.Free;end;
        except on E:Exception do Logger.Warning('[RideCompletion] '+E.Message);end;
      until FindNext(SR)<>0;
    finally FindClose(SR);end;
  end;
end;
end.
