program lf_peer;

{ Headless Pascal peer for the LingoFuse Elixir binding tests.
  ------------------------------------------------------------------------
  Runs in its own operating system process and speaks to "LingoFuse64.dll"
  through the same C ABI the Delphi and Lazarus demos use (the declarations
  below are copied from Z.LingoFuse_Export.pas), so a green Elixir test
  proves that the Elixir binding and the Pascal side agree byte for byte.

  It publishes application "pas_peer" with:

    add       int32 + int32 -> int32        (32 bit wrap-around)
    inv_seri  uint8,uint16,uint32,uint64,string,single -> echoed in reverse

  Usage:
    lf_peer.exe <address> <ready_file> <seconds>

  There is no LCL dependency, so the program is a plain FPC console target
  (see build.lpi / the lazbuild command used by the Elixir test). }

{$mode objfpc}{$H+}

uses
  SysUtils, Classes;

const
  LF_DLL = 'LingoFuse64.dll';

type
  TDataHnd = Pointer;
  TAppHnd = Pointer;

  TLFCallEvent = procedure(Trigger: Pointer; Input_, Output_: TDataHnd); cdecl;

function LF_GetBuffer(Hnd: TDataHnd): Pointer; cdecl; external LF_DLL name 'LF_GetBuffer';
function LF_WriteBuffer(Hnd: TDataHnd; Buff: Pointer; Size: Int64): Int64; cdecl; external LF_DLL name 'LF_WriteBuffer';

function LF_CreateApp(appName, Desc: PAnsiChar): TAppHnd; cdecl; external LF_DLL name 'LF_CreateApp';
procedure LF_FreeApp(appHnd: TAppHnd); cdecl; external LF_DLL name 'LF_FreeApp';

function LF_RegisterCall(appHnd: TAppHnd; MethodName, Desc: PAnsiChar;
  Trigger: Pointer; OnCall: TLFCallEvent): Integer; cdecl; external LF_DLL name 'LF_RegisterCall';

function LF_PrepareService(ListeningAddr_, PhysicsAddr_: PAnsiChar): Integer; cdecl; external LF_DLL name 'LF_PrepareService';
function LF_PrepareClient(PhysicsAddr_: PAnsiChar; appHnd: TAppHnd): Integer; cdecl; external LF_DLL name 'LF_PrepareClient';
procedure LF_ResetPrepare; cdecl; external LF_DLL name 'LF_ResetPrepare';
function LF_PrepareDone: Integer; cdecl; external LF_DLL name 'LF_PrepareDone';
procedure LF_ExitMainThread; cdecl; external LF_DLL name 'LF_ExitMainThread';
function LF_SetOption(Key_, Value_: PAnsiChar): Integer; cdecl; external LF_DLL name 'LF_SetOption';
procedure LF_Shutdown; cdecl; external LF_DLL name 'LF_Shutdown';

{ int32 add(int32 a, int32 b)
  Sum is computed in 32 bits so the overflow behaviour matches the Python,
  Elixir and C++ peers. }
procedure AddCallback(Trigger: Pointer; Input_, Output_: TDataHnd); cdecl;
var
  Buf: PByte;
  A, B, Sum: Int32;
begin
  Buf := LF_GetBuffer(Input_);
  A := PInt32(Buf)^;
  B := PInt32(Buf + SizeOf(Int32))^;
  Sum := Int32(A + B);
  WriteLn(Format('[pas-peer] add(%d, %d) = %d', [A, B, Sum]));
  Flush(Output);
  LF_WriteBuffer(Output_, @Sum, SizeOf(Sum));
end;

{ Six mixed types in, the same six values in reverse order out. }
procedure InvSeriCallback(Trigger: Pointer; Input_, Output_: TDataHnd); cdecl;
var
  Buf: PByte;
  B: Byte;
  W: Word;
  C: DWord;
  U64: QWord;
  S: PAnsiChar;
  F: Single;
  TextLen: SizeInt;
  Out_: array[0..1023] of Byte;
  Pos_: SizeInt;
begin
  Buf := LF_GetBuffer(Input_);
  B := Buf^;
  W := PWord(Buf + 1)^;
  C := PDWord(Buf + 3)^;
  U64 := PQWord(Buf + 7)^;
  S := PAnsiChar(Buf + 15);
  TextLen := StrLen(S);
  F := PSingle(Buf + 15 + TextLen + 1)^;

  Pos_ := 0;
  Move(F, Out_[Pos_], SizeOf(F)); Inc(Pos_, SizeOf(F));
  Move(S^, Out_[Pos_], TextLen + 1); Inc(Pos_, TextLen + 1);
  Move(U64, Out_[Pos_], SizeOf(U64)); Inc(Pos_, SizeOf(U64));
  Move(C, Out_[Pos_], SizeOf(C)); Inc(Pos_, SizeOf(C));
  Move(W, Out_[Pos_], SizeOf(W)); Inc(Pos_, SizeOf(W));
  Out_[Pos_] := B; Inc(Pos_);

  WriteLn(Format('[pas-peer] inv_seri echo (%d bytes)', [Pos_]));
  Flush(Output);
  LF_WriteBuffer(Output_, @Out_[0], Pos_);
end;

var
  Addr_, ReadyFile_: AnsiString;
  Seconds_: Integer;
  App_: TAppHnd;
  Stream_: TFileStream;

begin
  if ParamCount < 3 then
  begin
    WriteLn('usage: lf_peer <address> <ready_file> <seconds>');
    Halt(2);
  end;

  Addr_ := AnsiString(ParamStr(1));
  ReadyFile_ := AnsiString(ParamStr(2));
  Seconds_ := StrToInt(ParamStr(3));

  App_ := LF_CreateApp(PAnsiChar('pas_peer'), PAnsiChar('Pascal peer for the Elixir interop tests'));
  if App_ = nil then
  begin
    WriteLn('[pas-peer] LF_CreateApp failed');
    Halt(1);
  end;

  if LF_RegisterCall(App_, PAnsiChar('add'), PAnsiChar('int32 add(int32 a, int32 b)'), nil, @AddCallback) = 0 then
  begin
    WriteLn('[pas-peer] register add failed');
    Halt(1);
  end;

  if LF_RegisterCall(App_, PAnsiChar('inv_seri'), PAnsiChar('mixed type echo'), nil, @InvSeriCallback) = 0 then
  begin
    WriteLn('[pas-peer] register inv_seri failed');
    Halt(1);
  end;

  LF_SetOption(PAnsiChar('Wait_Connection_ReadyOk'), PAnsiChar('False'));
  LF_ResetPrepare;
  LF_PrepareService(PAnsiChar(Addr_), PAnsiChar(Addr_));
  LF_PrepareClient(PAnsiChar(Addr_), App_);

  if LF_PrepareDone <> 1 then
  begin
    WriteLn('[pas-peer] LF_PrepareDone failed');
    Halt(1);
  end;

  Stream_ := TFileStream.Create(String(ReadyFile_), fmCreate);
  Stream_.Free;

  WriteLn('[pas-peer] ready on ', String(Addr_));
  Flush(Output);

  Sleep(Seconds_ * 1000);

  WriteLn('[pas-peer] stopping');
  Flush(Output);
  LF_ExitMainThread;
  LF_FreeApp(App_);
  LF_Shutdown;
end.
