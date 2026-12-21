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
  Unit: Z.PascalScript.Debugger
  Layer: debugger facade over Z.PascalScript.Runtime
  Purpose: breakpoints, stepping, call-stack inspection, variable browsing and
           runtime expression evaluation for the tree-walking interpreter.
  Notes:
    - The interpreter owns the live frames and scopes. This unit only observes
      and controls them; snapshots hold non-owning TRTValue pointers.
    - Pausing is cooperative. A host UI can resume from OnPause, or set
      WaitForHost=True and call Continue/Step* from another thread.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Debugger;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Variants, Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.PascalScript.Parsing, Z.PascalScript.Syntax, Z.PascalScript.Runtime;

type
  TZPSDebugState = (dsRunning, dsPaused, dsFinished);
  TZPSDebugPauseReason = (dprNone, dprBreakpoint, dprStep, dprPauseRequest);
  TZPSDebugStepMode = (dsmRun, dsmStepInto, dsmStepOver, dsmStepOut);
  TZPSDebugVariableKind = (dvkLocal, dvkGlobal, dvkField, dvkResult);

  TZPSDebugBreakpoint = class(TCore_Object_Intermediate)
  private
    FLine: Integer;
    FPos: Integer;
    FEnabled: Boolean;
    FHitCount: Integer;
  public
    constructor Create(ALine, APos: Integer);
    property Line: Integer read FLine;
    property Pos: Integer read FPos;
    property Enabled: Boolean read FEnabled write FEnabled;
    property HitCount: Integer read FHitCount write FHitCount;
  end;

  TZPSDebugVariable = class(TCore_Object_Intermediate)
  private
    FName: TP_String;
    FTypeName: TP_String;
    FValueText: TP_String;
    FKind: TZPSDebugVariableKind;
    FFrameIndex: Integer;
    FValue: TRTValue;
    FOwnerName: TP_String;
  public
    constructor Create(const AName, ATypeName, AValueText: TP_String;
      AKind: TZPSDebugVariableKind; AFrameIndex: Integer; AValue: TRTValue;
      const AOwnerName: TP_String);
    property Name: TP_String read FName;
    property TypeName: TP_String read FTypeName;
    property ValueText: TP_String read FValueText;
    property Kind: TZPSDebugVariableKind read FKind;
    property FrameIndex: Integer read FFrameIndex;
    property Value: TRTValue read FValue;
    property OwnerName: TP_String read FOwnerName;
  end;

  TZPSDebugVariableList = class(TCore_ObjectList)
  public
    constructor Create; overload;
    function AddVariable(const AName, ATypeName, AValueText: TP_String;
      AKind: TZPSDebugVariableKind; AFrameIndex: Integer; AValue: TRTValue;
      const AOwnerName: TP_String): TZPSDebugVariable;
    function FindByName(const AName: TP_String): TZPSDebugVariable;
  end;

  TZPSDebugFrameInfo = class(TCore_Object_Intermediate)
  private
    FName: TP_String;
    FMethodName: TP_String;
    FUnitName: TP_String;
    FLine: Integer;
    FPos: Integer;
    FDepth: Integer;
    FSelfText: TP_String;
  public
    constructor Create(const AName, AMethodName, AUnitName: TP_String;
      ALine, APos, ADepth: Integer; const ASelfText: TP_String);
    property Name: TP_String read FName;
    property MethodName: TP_String read FMethodName;
    property UnitName: TP_String read FUnitName;
    property Line: Integer read FLine;
    property Pos: Integer read FPos;
    property Depth: Integer read FDepth;
    property SelfText: TP_String read FSelfText;
  end;

  TZPSDebugFrameInfoList = class(TCore_ObjectList)
  public
    constructor Create; overload;
    function AddFrame(const AName, AMethodName, AUnitName: TP_String;
      ALine, APos, ADepth: Integer; const ASelfText: TP_String): TZPSDebugFrameInfo;
  end;

  TZPSDebugPauseEvent = procedure(Sender: TObject;
    AReason: TZPSDebugPauseReason) of object;

  { One debugger instance is attached to one TRTInterpreter. Do not share a
    debugger between threads: the underlying interpreter is single-threaded. }
  TZPSDebugger = class(TCore_Object_Intermediate)
  private
    FInterpreter: TRTInterpreter;
    FSourceText: TP_String;
    FBreakpoints: TCore_ObjectList;
    FState: TZPSDebugState;
    FPauseReason: TZPSDebugPauseReason;
    FStepMode: TZPSDebugStepMode;
    FStepDepth: Integer;
    FStepOutDepth: Integer;
    FPauseRequested: Boolean;
    FWaitForHost: Boolean;
    FWaitTimeoutMs: Integer;
    FOnPause: TZPSDebugPauseEvent;
    FLastError: TP_String;
    FResumeCount: Integer;
    procedure SetInterpreter(AValue: TRTInterpreter);
    procedure DetachInterpreter;
    function GetBreakpointCount: Integer;
    function GetCurrentFrame: TZPSDebugFrame;
    function GetCurrentLine: Integer;
    function GetCurrentPos: Integer;
    function GetPaused: Boolean;
    function FindOwningScope(const AName: TP_String; out AValue: TRTValue;
      out AScope: TRTScope): Boolean;
    function FindLocalValue(const AName: TP_String; out AValue: TRTValue): Boolean;
    function FindGlobalValue(const AName: TP_String; out AValue: TRTValue): Boolean;
    function FindValue(const AName: TP_String; out AValue: TRTValue;
      out AKind: TZPSDebugVariableKind; out AFrameIndex: Integer): Boolean;
    function LiteralValue(const AText: TP_String): TRTValue;
    procedure PauseExecution(AReason: TZPSDebugPauseReason);
    procedure HandleDebug(AInterpreter: TRTInterpreter; AFrame: TZPSDebugFrame;
      AEvent: TZPSDebugEvent);
    procedure AppendScopeVariables(AScope: TRTScope; AKind: TZPSDebugVariableKind;
      AFrameIndex: Integer; const AOwnerName: TP_String;
      AOutput: TZPSDebugVariableList);
    function BreakpointAt(AIndex: Integer): TZPSDebugBreakpoint;
  public
    constructor Create(AInterpreter: TRTInterpreter); overload;
    constructor Create(AInterpreter: TRTInterpreter;
      const ASourceText: TP_String); overload;
    destructor Destroy; override;

    property Interpreter: TRTInterpreter read FInterpreter write SetInterpreter;
    property SourceText: TP_String read FSourceText;
    property State: TZPSDebugState read FState;
    property PauseReason: TZPSDebugPauseReason read FPauseReason;
    property StepMode: TZPSDebugStepMode read FStepMode;
    property Paused: Boolean read GetPaused;
    property CurrentFrame: TZPSDebugFrame read GetCurrentFrame;
    property CurrentLine: Integer read GetCurrentLine;
    property CurrentPos: Integer read GetCurrentPos;
    property LastError: TP_String read FLastError;
    property OnPause: TZPSDebugPauseEvent read FOnPause write FOnPause;
    property WaitForHost: Boolean read FWaitForHost write FWaitForHost;
    property WaitTimeoutMs: Integer read FWaitTimeoutMs write FWaitTimeoutMs;
    property ResumeCount: Integer read FResumeCount;

    function LineOfPos(APos: Integer): Integer;
    function FirstPosOfLine(ALine: Integer): Integer;
    function BreakpointCount: Integer;
    function GetBreakpoint(AIndex: Integer): TZPSDebugBreakpoint;
    function AddBreakpointLine(ALine: Integer): TZPSDebugBreakpoint;
    function AddBreakpointPos(APos: Integer): TZPSDebugBreakpoint;
    function ToggleBreakpointLine(ALine: Integer): Boolean;
    procedure RemoveBreakpointLine(ALine: Integer);
    procedure ClearBreakpoints;
    function IsBreakpointLine(ALine: Integer): Boolean;

    function GetCallStack: TZPSDebugFrameInfoList;
    function GetLocals: TZPSDebugVariableList;
    function GetGlobals: TZPSDebugVariableList;
    function GetFields: TZPSDebugVariableList;
    function FindVariable(const AName: TP_String; out AValue: TRTValue;
      out AKind: TZPSDebugVariableKind; out AFrameIndex: Integer): Boolean;
    function GetVariableText(const AName: TP_String): TP_String;

    function Evaluate(const AExpression: TP_String): TRTValue;
    function EvaluateText(const AExpression: TP_String): TP_String;
    function SetVariable(const AName, AText: TP_String): Boolean;
    function SetVariableExpression(const AName, AExpression: TP_String): Boolean;

    procedure Continue;
    procedure StepInto;
    procedure StepOver;
    procedure StepOut;
    procedure RequestPause;
    procedure Stop;
    procedure ClearFinished;
  end;

implementation

function ValueTypeName(AValue: TRTValue): TP_String;
begin
  Result := '';
  if AValue = nil then
      Exit;
  if AValue.DeclaredType <> nil then
      Result := AValue.DeclaredType.Name
  else if AValue.TypeRef <> nil then
      Result := AValue.TypeRef.Name;
  { Scalars such as Integer/Boolean carry no declared type node, so the
    inspector would show an empty type column. Fall back to the variant
    subtype name - that is what a Delphi debugger shows for such locals too. }
  if Result.Text = '' then
    begin
      if VarIsNull(AValue.Value) then
          Result := 'variant'
      else if VarIsEmpty(AValue.Value) then
          Result := 'unassigned'
      else
          Result := VarTypeAsText(VarType(AValue.Value));
    end;
end;

function ValueToText(AValue: TRTValue): TP_String;
var
  s: string;
  i: Integer;
begin
  if AValue = nil then
    begin
      Result := 'nil';
      Exit;
    end;
  if AValue.IsObject then
    begin
      Result := 'object:' + AValue.AsObject.ClassName;
      Exit;
    end;
  if AValue.Fields <> nil then
    begin
      if ValueTypeName(AValue).Text <> '' then
          Result := 'object:' + ValueTypeName(AValue).Text
      else
          Result := 'object';
      Exit;
    end;
  if AValue.Items <> nil then
    begin
      Result := 'array[' + IntToStr(AValue.Items.Count) + ']';
      Exit;
    end;
  if VarIsNull(AValue.Value) or VarIsEmpty(AValue.Value) then
    begin
      Result := 'nil';
      Exit;
    end;
  if VarIsStr(AValue.Value) then
    begin
      s := VarToStr(AValue.Value);
      Result := '''' + StringReplace(s, '''', '''''', [rfReplaceAll]) + '''';
      Exit;
    end;
  if VarType(AValue.Value) = varBoolean then
    begin
      if AValue.AsBool then
          Result := 'True'
      else
          Result := 'False';
      Exit;
    end;
  if VarIsOrdinal(AValue.Value) then
    begin
      Result := IntToStr(AValue.AsInt);
      Exit;
    end;
  Result := VarToStr(AValue.Value);
end;

constructor TZPSDebugBreakpoint.Create(ALine, APos: Integer);
begin
  inherited Create;
  FLine := ALine;
  FPos := APos;
  FEnabled := True;
  FHitCount := 0;
end;

constructor TZPSDebugVariable.Create(const AName, ATypeName, AValueText: TP_String;
  AKind: TZPSDebugVariableKind; AFrameIndex: Integer; AValue: TRTValue;
  const AOwnerName: TP_String);
begin
  inherited Create;
  FName := AName;
  FTypeName := ATypeName;
  FValueText := AValueText;
  FKind := AKind;
  FFrameIndex := AFrameIndex;
  FValue := AValue;
  FOwnerName := AOwnerName;
end;

constructor TZPSDebugVariableList.Create;
begin
  inherited Create(True);
end;

function TZPSDebugVariableList.AddVariable(const AName, ATypeName,
  AValueText: TP_String; AKind: TZPSDebugVariableKind; AFrameIndex: Integer;
  AValue: TRTValue; const AOwnerName: TP_String): TZPSDebugVariable;
begin
  Result := TZPSDebugVariable.Create(AName, ATypeName, AValueText, AKind,
    AFrameIndex, AValue, AOwnerName);
  Add(Result);
end;

function TZPSDebugVariableList.FindByName(const AName: TP_String): TZPSDebugVariable;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to Count - 1 do
    if SameText(TZPSDebugVariable(Items[i]).Name.Text, AName.Text) then
      begin
        Result := TZPSDebugVariable(Items[i]);
        Exit;
      end;
end;

constructor TZPSDebugFrameInfo.Create(const AName, AMethodName, AUnitName: TP_String;
  ALine, APos, ADepth: Integer; const ASelfText: TP_String);
begin
  inherited Create;
  FName := AName;
  FMethodName := AMethodName;
  FUnitName := AUnitName;
  FLine := ALine;
  FPos := APos;
  FDepth := ADepth;
  FSelfText := ASelfText;
end;

constructor TZPSDebugFrameInfoList.Create;
begin
  inherited Create(True);
end;

function TZPSDebugFrameInfoList.AddFrame(const AName, AMethodName,
  AUnitName: TP_String; ALine, APos, ADepth: Integer;
  const ASelfText: TP_String): TZPSDebugFrameInfo;
begin
  Result := TZPSDebugFrameInfo.Create(AName, AMethodName, AUnitName, ALine,
    APos, ADepth, ASelfText);
  Add(Result);
end;

constructor TZPSDebugger.Create(AInterpreter: TRTInterpreter);
begin
  Create(AInterpreter, '');
end;

constructor TZPSDebugger.Create(AInterpreter: TRTInterpreter;
  const ASourceText: TP_String);
begin
  inherited Create;
  FBreakpoints := TCore_ObjectList.Create(True);
  FSourceText := ASourceText;
  FState := dsFinished;
  FPauseReason := dprNone;
  FStepMode := dsmRun;
  FStepDepth := 0;
  FStepOutDepth := 0;
  FPauseRequested := False;
  FWaitForHost := False;
  FWaitTimeoutMs := 0;
  FLastError := '';
  FResumeCount := 0;
  SetInterpreter(AInterpreter);
end;

destructor TZPSDebugger.Destroy;
begin
  DetachInterpreter;
  DisposeObject(FBreakpoints);
  inherited Destroy;
end;

procedure TZPSDebugger.SetInterpreter(AValue: TRTInterpreter);
begin
  if FInterpreter = AValue then
      Exit;
  DetachInterpreter;
  FInterpreter := AValue;
  if FInterpreter <> nil then
      FInterpreter.OnDebug := HandleDebug;
  FState := dsFinished;
  FPauseReason := dprNone;
  FStepMode := dsmRun;
  FPauseRequested := False;
  FResumeCount := 0;
end;

procedure TZPSDebugger.DetachInterpreter;
begin
  if FInterpreter <> nil then
      FInterpreter.OnDebug := nil;
  FInterpreter := nil;
end;

function TZPSDebugger.GetBreakpointCount: Integer;
begin
  Result := FBreakpoints.Count;
end;

function TZPSDebugger.BreakpointAt(AIndex: Integer): TZPSDebugBreakpoint;
begin
  if (AIndex >= 0) and (AIndex < FBreakpoints.Count) then
      Result := TZPSDebugBreakpoint(FBreakpoints[AIndex])
  else
      Result := nil;
end;

function TZPSDebugger.GetCurrentFrame: TZPSDebugFrame;
begin
  if FInterpreter <> nil then
      Result := FInterpreter.CurrentFrame
  else
      Result := nil;
end;

function TZPSDebugger.GetCurrentLine: Integer;
begin
  if (GetCurrentFrame <> nil) then
      Result := LineOfPos(GetCurrentFrame.CurrentPos)
  else
      Result := 0;
end;

function TZPSDebugger.GetCurrentPos: Integer;
begin
  if GetCurrentFrame <> nil then
      Result := GetCurrentFrame.CurrentPos
  else
      Result := -1;
end;

function TZPSDebugger.GetPaused: Boolean;
begin
  Result := FState = dsPaused;
end;

function TZPSDebugger.FindOwningScope(const AName: TP_String;
  out AValue: TRTValue; out AScope: TRTScope): Boolean;
var
  frame: TZPSDebugFrame;
begin
  Result := False;
  AValue := nil;
  AScope := nil;
  frame := GetCurrentFrame;
  if (frame <> nil) and (frame.Scope <> nil) and
     frame.Scope.FValues.Exists(AName.Text) then
    begin
      AValue := TRTValue(frame.Scope.FValues[AName.Text]);
      AScope := frame.Scope;
      Result := True;
    end
  else if (FInterpreter <> nil) and
    FInterpreter.GlobalScope.FValues.Exists(AName.Text) then
    begin
      AValue := TRTValue(FInterpreter.GlobalScope.FValues[AName.Text]);
      AScope := FInterpreter.GlobalScope;
      Result := True;
    end;
end;

function TZPSDebugger.FindLocalValue(const AName: TP_String;
  out AValue: TRTValue): Boolean;
var
  frame: TZPSDebugFrame;
begin
  Result := False;
  AValue := nil;
  frame := GetCurrentFrame;
  if (frame <> nil) and (frame.Scope <> nil) and
     frame.Scope.FValues.Exists(AName.Text) then
    begin
      AValue := TRTValue(frame.Scope.FValues[AName.Text]);
      Result := True;
    end;
end;

function TZPSDebugger.FindGlobalValue(const AName: TP_String;
  out AValue: TRTValue): Boolean;
begin
  Result := False;
  AValue := nil;
  if (FInterpreter <> nil) and
     FInterpreter.GlobalScope.FValues.Exists(AName.Text) then
    begin
      AValue := TRTValue(FInterpreter.GlobalScope.FValues[AName.Text]);
      Result := True;
    end;
end;

function TZPSDebugger.FindValue(const AName: TP_String; out AValue: TRTValue;
  out AKind: TZPSDebugVariableKind; out AFrameIndex: Integer): Boolean;
var
  frame: TZPSDebugFrame;
  i: Integer;
begin
  Result := False;
  AValue := nil;
  AKind := dvkLocal;
  AFrameIndex := -1;
  frame := GetCurrentFrame;
  if frame <> nil then
    begin
      AFrameIndex := FInterpreter.FrameCount - 1;
      if (frame.Scope <> nil) and frame.Scope.FValues.Exists(AName.Text) then
        begin
          AValue := TRTValue(frame.Scope.FValues[AName.Text]);
          if SameText(AName.Text, 'Result') then
              AKind := dvkResult
          else
              AKind := dvkLocal;
          Result := True;
          Exit;
        end;
      if (frame.SelfValue <> nil) and (frame.SelfValue.Fields <> nil) and
         frame.SelfValue.Fields.Exists(AName.Text) then
        begin
          AValue := TRTValue(frame.SelfValue.Fields[AName.Text]);
          AKind := dvkField;
          Result := True;
          Exit;
        end;
    end;
  if (FInterpreter <> nil) and
     FInterpreter.GlobalScope.FValues.Exists(AName.Text) then
    begin
      AValue := TRTValue(FInterpreter.GlobalScope.FValues[AName.Text]);
      AKind := dvkGlobal;
      AFrameIndex := -1;
      Result := True;
      Exit;
    end;
  if Result then
      Exit;
  { Allow the debugger to set a field through "Self.Field". }
  if SameText(copy(AName.Text, 1, 5), 'Self.') then
    begin
      frame := GetCurrentFrame;
      if (frame <> nil) and (frame.SelfValue <> nil) then
        begin
          AValue := frame.SelfValue.GetField(TP_String(copy(AName.Text, 6, MaxInt)));
          if AValue <> nil then
            begin
              AKind := dvkField;
              AFrameIndex := FInterpreter.FrameCount - 1;
              Result := True;
            end;
        end;
    end;
end;

procedure TZPSDebugger.AppendScopeVariables(AScope: TRTScope;
  AKind: TZPSDebugVariableKind; AFrameIndex: Integer; const AOwnerName: TP_String;
  AOutput: TZPSDebugVariableList);
var
  names: TStringList;
  i: Integer;
  v: TRTValue;
begin
  if (AScope = nil) or (AOutput = nil) then
      Exit;
  names := TStringList.Create;
  try
    AScope.FValues.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        v := TRTValue(AScope.FValues[names[i]]);
        AOutput.AddVariable(TP_String(names[i]), ValueTypeName(v), ValueToText(v),
          AKind, AFrameIndex, v, AOwnerName);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TZPSDebugger.LineOfPos(APos: Integer): Integer;
var
  i, len: Integer;
  text: string;
begin
  Result := 0;
  if APos < 0 then
      Exit;
  text := FSourceText.Text;
  if text = '' then
    begin
      Result := 1;
      Exit;
    end;
  Result := 1;
  len := APos;
  if len > Length(text) then
      len := Length(text);
  for i := 1 to len do
    if text[i] = #10 then
        Inc(Result);
end;

function TZPSDebugger.FirstPosOfLine(ALine: Integer): Integer;
var
  i, line: Integer;
  text: string;
begin
  Result := -1;
  if ALine <= 0 then
      Exit;
  text := FSourceText.Text;
  line := 1;
  for i := 1 to Length(text) do
    begin
      if line = ALine then
        begin
          Result := i;
          Exit;
        end;
      if text[i] = #10 then
          Inc(line);
    end;
  if (ALine = line) and (Length(text) > 0) then
      Result := Length(text) + 1;
end;

function TZPSDebugger.BreakpointCount: Integer;
begin
  Result := GetBreakpointCount;
end;

function TZPSDebugger.GetBreakpoint(AIndex: Integer): TZPSDebugBreakpoint;
begin
  Result := BreakpointAt(AIndex);
end;

function TZPSDebugger.AddBreakpointPos(APos: Integer): TZPSDebugBreakpoint;
var
  line: Integer;
begin
  line := LineOfPos(APos);
  Result := AddBreakpointLine(line);
  if Result <> nil then
      Result.FPos := APos;
end;

function TZPSDebugger.AddBreakpointLine(ALine: Integer): TZPSDebugBreakpoint;
var
  i: Integer;
  pos: Integer;
begin
  Result := nil;
  if ALine <= 0 then
      Exit;
  for i := 0 to FBreakpoints.Count - 1 do
    if TZPSDebugBreakpoint(FBreakpoints[i]).Line = ALine then
      begin
        Result := TZPSDebugBreakpoint(FBreakpoints[i]);
        Result.Enabled := True;
        Exit;
      end;
  pos := FirstPosOfLine(ALine);
  Result := TZPSDebugBreakpoint.Create(ALine, pos);
  FBreakpoints.Add(Result);
end;

function TZPSDebugger.ToggleBreakpointLine(ALine: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to FBreakpoints.Count - 1 do
    if TZPSDebugBreakpoint(FBreakpoints[i]).Line = ALine then
      begin
        TZPSDebugBreakpoint(FBreakpoints[i]).Enabled :=
          not TZPSDebugBreakpoint(FBreakpoints[i]).Enabled;
        Result := TZPSDebugBreakpoint(FBreakpoints[i]).Enabled;
        Exit;
      end;
  Result := AddBreakpointLine(ALine) <> nil;
end;

procedure TZPSDebugger.RemoveBreakpointLine(ALine: Integer);
var
  i: Integer;
begin
  for i := FBreakpoints.Count - 1 downto 0 do
    if TZPSDebugBreakpoint(FBreakpoints[i]).Line = ALine then
        FBreakpoints.Delete(i);
end;

procedure TZPSDebugger.ClearBreakpoints;
begin
  FBreakpoints.Clear;
end;

function TZPSDebugger.IsBreakpointLine(ALine: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to FBreakpoints.Count - 1 do
    if TZPSDebugBreakpoint(FBreakpoints[i]).Enabled and
       (TZPSDebugBreakpoint(FBreakpoints[i]).Line = ALine) then
      begin
        Result := True;
        Exit;
      end;
end;

function TZPSDebugger.GetCallStack: TZPSDebugFrameInfoList;
var
  i: Integer;
  frame: TZPSDebugFrame;
  methodName, unitName, selfText: TP_String;
begin
  Result := TZPSDebugFrameInfoList.Create;
  if FInterpreter = nil then
      Exit;
  for i := 0 to FInterpreter.FrameCount - 1 do
    begin
      frame := FInterpreter.GetFrame(i);
      if frame = nil then
          Continue;
      methodName := frame.Name;
      unitName := '';
      if (frame.ClassMethod <> nil) and (frame.ClassMethod.Owner <> nil) then
          unitName := frame.ClassMethod.Owner.Name;
      if frame.SelfValue <> nil then
          selfText := ValueToText(frame.SelfValue)
      else
          selfText := '';
      Result.AddFrame(frame.Name, methodName, unitName, LineOfPos(frame.CurrentPos),
        frame.CurrentPos, i, selfText);
    end;
end;

function TZPSDebugger.GetLocals: TZPSDebugVariableList;
var
  frame: TZPSDebugFrame;
begin
  Result := TZPSDebugVariableList.Create;
  frame := GetCurrentFrame;
  if frame = nil then
      Exit;
  AppendScopeVariables(frame.Scope, dvkLocal, FInterpreter.FrameCount - 1,
    frame.Name, Result);
end;

function TZPSDebugger.GetGlobals: TZPSDebugVariableList;
begin
  Result := TZPSDebugVariableList.Create;
  if FInterpreter = nil then
      Exit;
  AppendScopeVariables(FInterpreter.GlobalScope, dvkGlobal, -1, TP_String('$global'),
    Result);
end;

function TZPSDebugger.GetFields: TZPSDebugVariableList;
var
  frame: TZPSDebugFrame;
  names: TStringList;
  i: Integer;
  v: TRTValue;
begin
  Result := TZPSDebugVariableList.Create;
  frame := GetCurrentFrame;
  if (frame = nil) or (frame.SelfValue = nil) or (frame.SelfValue.Fields = nil) then
      Exit;
  names := TStringList.Create;
  try
    frame.SelfValue.Fields.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        v := TRTValue(frame.SelfValue.Fields[names[i]]);
        Result.AddVariable(TP_String(names[i]), ValueTypeName(v), ValueToText(v),
          dvkField, FInterpreter.FrameCount - 1, v, frame.Name);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TZPSDebugger.FindVariable(const AName: TP_String;
  out AValue: TRTValue; out AKind: TZPSDebugVariableKind;
  out AFrameIndex: Integer): Boolean;
begin
  Result := FindValue(AName, AValue, AKind, AFrameIndex);
end;

function TZPSDebugger.GetVariableText(const AName: TP_String): TP_String;
var
  v: TRTValue;
  kind: TZPSDebugVariableKind;
  idx: Integer;
begin
  if FindValue(AName, v, kind, idx) then
      Result := ValueToText(v)
  else
      Result := '';
end;

function TZPSDebugger.Evaluate(const AExpression: TP_String): TRTValue;
var
  parser: TSyntaxParser;
  expr: TExpression;
begin
  Result := nil;
  FLastError := '';
  if FInterpreter = nil then
    begin
      FLastError := 'interpreter is not attached';
      Exit;
    end;
  parser := nil;
  expr := nil;
  try
    parser := TSyntaxParser.Create(AExpression, 1);
    expr := parser.ParseSingleExpression;
    Result := FInterpreter.Eval(expr);
  except
    on E: Exception do
      begin
        FLastError := TP_String(E.ClassName + ': ' + E.Message);
        DisposeObject(Result);
        Result := nil;
      end;
  end;
  DisposeObject(expr);
  DisposeObject(parser);
end;

function TZPSDebugger.EvaluateText(const AExpression: TP_String): TP_String;
var
  v: TRTValue;
begin
  v := Evaluate(AExpression);
  try
    if v <> nil then
        Result := ValueToText(v)
    else
        Result := '';
  finally
    DisposeObject(v);
  end;
end;

function TZPSDebugger.LiteralValue(const AText: TP_String): TRTValue;
var
  s: string;
  i64: Int64;
  d: Double;
begin
  Result := nil;
  s := Trim(AText.Text);
  if s = '' then
      Exit;
  if SameText(s, 'nil') or SameText(s, 'null') then
    begin
      Result := TRTValue.Create(Null);
      Exit;
    end;
  if SameText(s, 'True') then
    begin
      Result := TRTValue.Create(True);
      Exit;
    end;
  if SameText(s, 'False') then
    begin
      Result := TRTValue.Create(False);
      Exit;
    end;
  if (Length(s) >= 2) and (s[1] = '''') and (s[Length(s)] = '''') then
    begin
      Result := TRTValue.Create(StringReplace(Copy(s, 2, Length(s) - 2),
        '''''', '''', [rfReplaceAll]));
      Exit;
    end;
  if TryStrToInt64(s, i64) then
    begin
      Result := TRTValue.Create(i64);
      Exit;
    end;
  if TryStrToFloat(s, d) then
      Result := TRTValue.Create(d);
end;

function TZPSDebugger.SetVariable(const AName, AText: TP_String): Boolean;
var
  target: TRTValue;
  kind: TZPSDebugVariableKind;
  idx: Integer;
  v: TRTValue;
begin
  Result := False;
  FLastError := '';
  if not FindValue(AName, target, kind, idx) then
    begin
      FLastError := 'variable not found: ' + AName.Text;
      Exit;
    end;
  v := LiteralValue(AText);
  if v = nil then
    begin
      FLastError := 'unsupported literal: ' + AText.Text;
      Exit;
    end;
  try
    target.AssignFrom(v);
    Result := True;
  finally
    DisposeObject(v);
  end;
end;

function TZPSDebugger.SetVariableExpression(const AName,
  AExpression: TP_String): Boolean;
var
  target: TRTValue;
  kind: TZPSDebugVariableKind;
  idx: Integer;
  v: TRTValue;
begin
  Result := False;
  FLastError := '';
  if not FindValue(AName, target, kind, idx) then
    begin
      FLastError := 'variable not found: ' + AName.Text;
      Exit;
    end;
  v := Evaluate(AExpression);
  if v = nil then
      Exit;
  try
    target.AssignFrom(v);
    Result := True;
  finally
    DisposeObject(v);
  end;
end;

procedure TZPSDebugger.Continue;
begin
  FStepMode := dsmRun;
  FPauseRequested := False;
  if FState = dsPaused then
      FState := dsRunning;
  Inc(FResumeCount);
end;

procedure TZPSDebugger.StepInto;
begin
  FStepMode := dsmStepInto;
  FPauseRequested := False;
  if FState = dsPaused then
      FState := dsRunning;
  Inc(FResumeCount);
end;

procedure TZPSDebugger.StepOver;
begin
  FStepMode := dsmStepOver;
  if FInterpreter <> nil then
      FStepDepth := FInterpreter.FrameCount - 1
  else
      FStepDepth := 0;
  FPauseRequested := False;
  if FState = dsPaused then
      FState := dsRunning;
  Inc(FResumeCount);
end;

procedure TZPSDebugger.StepOut;
begin
  FStepMode := dsmStepOut;
  if FInterpreter <> nil then
      FStepOutDepth := FInterpreter.FrameCount - 2
  else
      FStepOutDepth := -1;
  FPauseRequested := False;
  if FState = dsPaused then
      FState := dsRunning;
  Inc(FResumeCount);
end;

procedure TZPSDebugger.RequestPause;
begin
  FPauseRequested := True;
end;

procedure TZPSDebugger.Stop;
begin
  FState := dsFinished;
  FStepMode := dsmRun;
  FPauseRequested := False;
  if FInterpreter <> nil then
      FInterpreter.AbortRequested := True;
end;

procedure TZPSDebugger.ClearFinished;
begin
  if FState = dsFinished then
    begin
      FState := dsRunning;
      FPauseReason := dprNone;
      FStepMode := dsmRun;
      FStepDepth := 0;
      FStepOutDepth := 0;
      FPauseRequested := False;
      FInterpreter.AbortRequested := False;
    end;
end;

procedure TZPSDebugger.PauseExecution(AReason: TZPSDebugPauseReason);
var
  started: TDateTime;
begin
  FState := dsPaused;
  FPauseReason := AReason;
  if AReason = dprStep then
      FStepMode := dsmRun;
  if Assigned(FOnPause) then
      FOnPause(Self, AReason);
  while FState = dsPaused do
    begin
      if FWaitForHost then
        begin
          if FWaitTimeoutMs > 0 then
            begin
              started := Now;
              while (FState = dsPaused) and
                ((Now - started) * 86400000 < FWaitTimeoutMs) do
                  Sleep(1);
              if FState = dsPaused then
                  FState := dsRunning;
              Break;
            end;
          Sleep(1);
        end
      else
        begin
          { No UI blocked on us: continue rather than deadlock a host that has
            only installed a logging OnPause handler. }
          FState := dsRunning;
          Break;
        end;
    end;
  if FPauseRequested then
      FPauseRequested := False;
end;

procedure TZPSDebugger.HandleDebug(AInterpreter: TRTInterpreter;
  AFrame: TZPSDebugFrame; AEvent: TZPSDebugEvent);
var
  depth, line: Integer;
  bp: TZPSDebugBreakpoint;
  i: Integer;
begin
  if (FInterpreter = nil) or (AInterpreter <> FInterpreter) then
      Exit;
  if AEvent = deFinished then
    begin
      FState := dsFinished;
      FPauseReason := dprNone;
      FStepMode := dsmRun;
      Exit;
    end;
  if AEvent = deFrameEnter then
    begin
      if FState = dsFinished then
        begin
          FState := dsRunning;
          FPauseReason := dprNone;
          FStepMode := dsmRun;
          FPauseRequested := False;
        end;
      Exit;
    end;
  if AEvent = deFrameLeave then
    begin
      if FState = dsFinished then
          Exit;
      if (FStepMode = dsmStepOut) and (AInterpreter.FrameCount - 1 <= FStepOutDepth) then
        begin
          FStepMode := dsmRun;
          PauseExecution(dprStep);
        end;
      Exit;
    end;
  if AEvent <> deStatement then
      Exit;
  if FState = dsFinished then
      Exit;
  depth := AInterpreter.FrameCount - 1;
  if FPauseRequested then
    begin
      FPauseRequested := False;
      PauseExecution(dprPauseRequest);
      Exit;
    end;
  if FStepMode = dsmStepInto then
    begin
      PauseExecution(dprStep);
      Exit;
    end;
  if (FStepMode = dsmStepOver) and (depth <= FStepDepth) then
    begin
      PauseExecution(dprStep);
      Exit;
    end;
  if (FStepMode = dsmStepOut) and (depth <= FStepOutDepth) then
    begin
      PauseExecution(dprStep);
      Exit;
    end;
  line := LineOfPos(AFrame.CurrentPos);
  for i := 0 to FBreakpoints.Count - 1 do
    begin
      bp := TZPSDebugBreakpoint(FBreakpoints[i]);
      if bp.Enabled and (bp.Line = line) then
        begin
          Inc(bp.FHitCount);
          PauseExecution(dprBreakpoint);
          Exit;
        end;
    end;
end;

end.
