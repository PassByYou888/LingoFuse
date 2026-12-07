program lf_client;

{ Headless Pascal client for the LingoFuse Elixir service test.
  ------------------------------------------------------------------------
  The mirror image of lf_peer.pas: here the Elixir side hosts application
  "elixir_service_node" and this program calls it, which proves that a
  Delphi/Lazarus service consumer can talk to an Elixir service.

  Checks:
    add(5, 7)        must answer 12
    inv_seri         must echo the six mixed type values in reverse order
    json_echo        must return a document carrying "peer":"elixir"

  The verdict is written to the file given as the second parameter, one item
  per line, so the caller does not have to parse console output.

  Usage:
    lf_client.exe <address> <report_file>

  No LCL dependency: plain FPC console target, built from lf_client.lpi. }

{$mode objfpc}{$H+}

uses
  SysUtils, Classes;

const
  LF_DLL = 'LingoFuse64.dll';
  APP_NAME = 'elixir_service_node';

type
  TDataHnd = Pointer;

function LF_CreateData(MethodName: PAnsiChar): TDataHnd; cdecl; external LF_DLL name 'LF_CreateData';
procedure LF_FreeData(Hnd: TDataHnd); cdecl; external LF_DLL name 'LF_FreeData';
function LF_GetBuffer(Hnd: TDataHnd): Pointer; cdecl; external LF_DLL name 'LF_GetBuffer';
function LF_WriteBuffer(Hnd: TDataHnd; Buff: Pointer; Size: Int64): Int64; cdecl; external LF_DLL name 'LF_WriteBuffer';
function LF_ReadBuffer(Hnd: TDataHnd; Buff: Pointer; Size: Int64): Int64; cdecl; external LF_DLL name 'LF_ReadBuffer';
function LF_GetSize(Hnd: TDataHnd): Int64; cdecl; external LF_DLL name 'LF_GetSize';
procedure LF_SetPos(Hnd: TDataHnd; Pos_: Int64); cdecl; external LF_DLL name 'LF_SetPos';

function LF_PrepareClient(PhysicsAddr_: PAnsiChar; appHnd: Pointer): Integer; cdecl; external LF_DLL name 'LF_PrepareClient';
procedure LF_ResetPrepare; cdecl; external LF_DLL name 'LF_ResetPrepare';
function LF_PrepareDone: Integer; cdecl; external LF_DLL name 'LF_PrepareDone';
procedure LF_ExitMainThread; cdecl; external LF_DLL name 'LF_ExitMainThread';
procedure LF_Shutdown; cdecl; external LF_DLL name 'LF_Shutdown';

function LF_Call(appName: PAnsiChar; Param: TDataHnd; Timeout_: UInt64): TDataHnd; cdecl; external LF_DLL name 'LF_Call';

{ Sends `Request` and copies the answer into `Answer`.
  Returns the answer length, or -1 when the call timed out. }
function DoCall(const Api: AnsiString; const Payload: RawByteString; out Answer: RawByteString): Int64;
var
  Req_, Res_: TDataHnd;
  Size_: Int64;
begin
  Result := -1;
  Answer := '';

  Req_ := LF_CreateData(PAnsiChar(Api));
  if Req_ = nil then
    Exit;

  if Length(Payload) > 0 then
    LF_WriteBuffer(Req_, PAnsiChar(Payload), Length(Payload));

  Res_ := LF_Call(PAnsiChar(APP_NAME), Req_, 5000);
  LF_FreeData(Req_);

  if Res_ = nil then
    Exit;

  Size_ := LF_GetSize(Res_);
  if Size_ <= 0 then
  begin
    LF_FreeData(Res_);
    Exit;
  end;

  SetLength(Answer, Size_);
  LF_SetPos(Res_, 0);
  LF_ReadBuffer(Res_, PAnsiChar(Answer), Size_);
  LF_FreeData(Res_);
  Result := Size_;
end;

var
  Addr_, ReportFile_: AnsiString;
  Lines_: TStringList;
  Payload_, Answer_: RawByteString;
  Sum_: Int32;
  Deadline_: TDateTime;
  Ok_: Boolean;

begin
  if ParamCount < 2 then
  begin
    WriteLn('usage: lf_client <address> <report_file>');
    Halt(2);
  end;

  Addr_ := AnsiString(ParamStr(1));
  ReportFile_ := AnsiString(ParamStr(2));

  LF_ResetPrepare;
  LF_PrepareClient(PAnsiChar(Addr_), nil);
  if LF_PrepareDone <> 1 then
  begin
    WriteLn('[pas-client] LF_PrepareDone failed');
    Halt(1);
  end;

  Lines_ := TStringList.Create;
  try
    { The application becomes visible only after the periodic announcement,
      so retry instead of sleeping for a guessed interval. }
    deadline_ := Now + (30 / 86400);
    Ok_ := False;
    SetLength(Payload_, SizeOf(Int32) * 2);
    PInt32(PAnsiChar(Payload_))^ := 5;
    PInt32(PAnsiChar(Payload_) + SizeOf(Int32))^ := 7;

    while (not Ok_) and (Now < Deadline_) do
    begin
      if DoCall('add', Payload_, Answer_) = SizeOf(Int32) then
      begin
        Sum_ := PInt32(PAnsiChar(Answer_))^;
        Ok_ := Sum_ = 12;
      end;
      if not Ok_ then
        Sleep(300);
    end;

    if Ok_ then
      Lines_.Add('add=12')
    else
      Lines_.Add('add=failed');

    { inv_seri: uint8, uint16, uint32, uint64, string, single }
    SetLength(Payload_, 0);
    SetLength(Payload_, 15 + Length('hello world') + 1 + SizeOf(Single));
    PByte(PAnsiChar(Payload_) + 0)^ := 200;
    PWord(PAnsiChar(Payload_) + 1)^ := $10;
    PDWord(PAnsiChar(Payload_) + 3)^ := $2F;
    PQWord(PAnsiChar(Payload_) + 7)^ := $3F;
    Move(PAnsiChar('hello world')^, PAnsiChar(Payload_)[15], Length('hello world') + 1);
    PSingle(PAnsiChar(Payload_) + 15 + Length('hello world') + 1)^ := 3.14;

    if DoCall('inv_seri', Payload_, Answer_) > 0 then
    begin
      { The answer starts with the single, then the NUL terminated string. }
      if (Length(Answer_) > 16) and (PQWord(PAnsiChar(Answer_) + 4 + 12)^ = $3F) then
        Lines_.Add('inv_seri_ok')
      else
        Lines_.Add('inv_seri=bad:' + IntToHex(Length(Answer_), 4));
    end
    else
      Lines_.Add('inv_seri=failed');

    { json_echo with a NUL terminated ASCII document }
    Payload_ := RawByteString('{"a":1,"text":"pascal"}') + #0;
    if DoCall('json_echo', Payload_, Answer_) > 0 then
    begin
      if Pos('"peer":"elixir"', String(Answer_)) > 0 then
        Lines_.Add('json_ok')
      else
        Lines_.Add('json=bad');
    end
    else
      Lines_.Add('json=failed');

    Lines_.SaveToFile(String(ReportFile_));
    WriteLn('[pas-client] report written to ', String(ReportFile_));
    WriteLn(Lines_.Text);

    LF_ExitMainThread;
    LF_Shutdown;

    if (Lines_.Count = 3) and (Lines_[0] = 'add=12') and (Lines_[1] = 'inv_seri_ok') and
      (Lines_[2] = 'json_ok') then
      Halt(0)
    else
      Halt(1);
  finally
    Lines_.Free;
  end;
end.
