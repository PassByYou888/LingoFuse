(*
MIT License

Copyright (c) 2026 by.LaoZhang qq600585

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*)
{ -----------------------------------------------------------------------------
  Unit: Z.PascalScript.Host
  Layer: host binding
  Purpose: stores callable host functions/procedures and dispatches them by
           case-insensitive name from the interpreter.
  Notes:
    - Entries may be plain functions/procedures or methods of an object.
    - Missing names return nil and are reported by the caller.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Host;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Variants,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Parsing, Z.ListEngine,
  Z.PascalScript.Parsing, Z.PascalScript.Runtime;

type
  TRTHostFunctionC = function(Args: TCore_ObjectList): TRTValue;
  TRTHostProcedureC = procedure(Args: TCore_ObjectList);
  TRTHostFunctionM = function(Args: TCore_ObjectList): TRTValue of object;
  TRTHostProcedureM = procedure(Args: TCore_ObjectList) of object;

  TRTHostKind = (hhNone, hhFuncC, hhProcC, hhFuncM, hhProcM);

  TRTHostEntry = class(TCore_Object_Intermediate)
  public
    Name: TP_String;
    Kind: TRTHostKind;
    FuncC: TRTHostFunctionC;
    ProcC: TRTHostProcedureC;
    FuncM: TRTHostFunctionM;
    ProcM: TRTHostProcedureM;
    constructor Create(const AName: TP_String);
  end;

  { Name-indexed host call table. Invoke is installed into the interpreter as
    HostCall, so all script-to-host calls pass through one dispatch point. }
  TRTHostBinding = class(TCore_Object_Intermediate)
  public
    Interpreter: TRTInterpreter;
    Entries: THashObjectList;

    constructor Create(AInterpreter: TRTInterpreter);
    destructor Destroy; override;

    procedure RegisterFunction(const AName: string; AProc: TRTHostFunctionC);
    procedure RegisterProcedure(const AName: string; AProc: TRTHostProcedureC);
    procedure RegisterMethod(const AName: string; AProc: TRTHostFunctionM);
    procedure RegisterMethodProc(const AName: string; AProc: TRTHostProcedureM);
    procedure SetVariable(const AName: string; const AValue: Variant);
    function Invoke(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
    function CallScript(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
  end;

implementation

constructor TRTHostEntry.Create(const AName: TP_String);
begin
  inherited Create;
  Name := AName;
  Kind := hhNone;
  FuncC := nil;
  ProcC := nil;
  FuncM := nil;
  ProcM := nil;
end;

constructor TRTHostBinding.Create(AInterpreter: TRTInterpreter);
{ Installing Invoke here makes TRTHostBinding the owner of Interpreter.HostCall.
  Destroy clears the callback only when it still points at this instance. }
begin
  inherited Create;
  Interpreter := AInterpreter;
  Entries := THashObjectList.Create(True);
  if Interpreter <> nil then
      Interpreter.HostCall := Invoke;
end;

destructor TRTHostBinding.Destroy;
begin
  if (Interpreter <> nil) and (TMethod(Interpreter.HostCall).Data = Self) then
      Interpreter.HostCall := nil;
  DisposeObject(Entries);
  inherited Destroy;
end;

procedure TRTHostBinding.RegisterFunction(const AName: string; AProc: TRTHostFunctionC);
var
  e: TRTHostEntry;
begin
  e := TRTHostEntry.Create(TP_String(AName));
  e.Kind := hhFuncC;
  e.FuncC := AProc;
  Entries[AName] := e;
end;

procedure TRTHostBinding.RegisterProcedure(const AName: string; AProc: TRTHostProcedureC);
var
  e: TRTHostEntry;
begin
  e := TRTHostEntry.Create(TP_String(AName));
  e.Kind := hhProcC;
  e.ProcC := AProc;
  Entries[AName] := e;
end;

procedure TRTHostBinding.RegisterMethod(const AName: string; AProc: TRTHostFunctionM);
var
  e: TRTHostEntry;
begin
  e := TRTHostEntry.Create(TP_String(AName));
  e.Kind := hhFuncM;
  e.FuncM := AProc;
  Entries[AName] := e;
end;

procedure TRTHostBinding.RegisterMethodProc(const AName: string; AProc: TRTHostProcedureM);
var
  e: TRTHostEntry;
begin
  e := TRTHostEntry.Create(TP_String(AName));
  e.Kind := hhProcM;
  e.ProcM := AProc;
  Entries[AName] := e;
end;

procedure TRTHostBinding.SetVariable(const AName: string; const AValue: Variant);
begin
  if Interpreter <> nil then
      Interpreter.GlobalScope.SetValue(TP_String(AName), TRTValue.Create(AValue));
end;

function TRTHostBinding.CallScript(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
{ Reverse direction: host code calls a script method through the bound
  interpreter. Returns nil when no interpreter is attached. }
begin
  Result := nil;
  if Interpreter <> nil then
      Result := Interpreter.CallMethod(AName, Args);
end;

function TRTHostBinding.Invoke(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
{ Single dispatch point for all script-to-host calls. Procedures synthesize a
  null result so callers never receive a dangling nil for a successful call;
  an unknown name returns nil, which the interpreter reports as a host error. }
var
  e: TRTHostEntry;
begin
  Result := nil;
  if Entries = nil then
      Exit;
  e := TRTHostEntry(Entries[AName.Text]);
  if e = nil then
      Exit;
  case e.Kind of
    hhFuncC:
      if Assigned(e.FuncC) then
          Result := e.FuncC(Args);
    hhProcC:
      if Assigned(e.ProcC) then
        begin
          e.ProcC(Args);
          Result := TRTValue.Create(Null);
        end;
    hhFuncM:
      if Assigned(e.FuncM) then
          Result := e.FuncM(Args);
    hhProcM:
      if Assigned(e.ProcM) then
        begin
          e.ProcM(Args);
          Result := TRTValue.Create(Null);
        end;
  end;
end;

end.
