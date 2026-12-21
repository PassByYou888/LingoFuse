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
  Unit: Z.PascalScript.Engine
  Layer: public facade and lifecycle
  Purpose: combines parser + interpreter + host registry into a stable API for
           host applications and GUI demos.
  Lifecycle:
    Load -> parse and attach host metadata -> Run -> Unload.
  Notes:
    - Output is captured through OnOutput and mirrored into OutputText.
    - LastError is the only supported error channel for callers.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Engine;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Variants, Classes, Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.MemoryStream, Z.ListEngine, Z.PascalScript.Native, Z.PascalScript.Parsing,
  Z.PascalScript.SymbolDB, Z.PascalScript.Runtime, Z.PascalScript.Debugger,
  Z.PascalScript.Bytecode, Z.PascalScript.SyntaxCheck;

type
  TZPSExecutionBackend = (ebTreeWalk, ebBytecode);

  TZPSHostRegisterProc = TZPSHostModuleProc;
  TZPSOutputProc = procedure(const S: string) of object;
{$IFDEF FPC}
  TZPScriptString = TUPascalString;
{$ELSE}
  TZPScriptString = TPascalString;
{$ENDIF}

  { Resolves a Pascal unit name to an implementation-defined resource name.
    Return True when the name is handled. The parser cache is still keyed by
    AUnitName, so the same unit is never loaded twice in one parse tree. }
  TZPSUnitResolveEvent = function(const AUnitName: string;
    out AFileName: string): Boolean of object;

  { Text channel for unit source. The handler fills AText and returns True.
    This is the preferred interface for editors, virtual file systems and
    in-memory unit stores. }
  TZPSUnitTextReadEvent = function(const AUnitName, AFileName: string;
    AText: TPascalStringList): Boolean of object;

  { Binary channel for unit source. The handler writes UTF-8/ANSI Pascal bytes
    into AStream and returns True. The engine decodes them through
    TPascalStringList.LoadFromStream. }
  TZPSUnitStreamReadEvent = function(const AUnitName, AFileName: string;
    AStream: TMS64): Boolean of object;


  { Public engine facade. It owns the parser/interpreter pair and keeps
    host functions/classes alive across reloads. Load() always replaces the
    interpreter, so callers must not retain TRTValue objects across Load/Unload. }
  TZPascalScriptEngine = class(TCore_Object_Intermediate)
  private
    FParser: TParsingEngine;
    FInterpreter: TRTInterpreter;
    FDebugger: TZPSDebugger;
    FBytecodeProgram: TZPSBytecodeProgram;
    FVM: TZPSVirtualMachine;
    FExecutionBackend: TZPSExecutionBackend;
    FSymbolDatabase: TZPSymbolDatabase;
    FUnitFiles: TStringList;
    FInitialized: Boolean;
    FFinalized: Boolean;
    FOutputText: string;
    FLastError: string;
    FPendingGlobals: TCore_ObjectList;
    FFunctions: TCore_ObjectList;
    FAppliedModules: TCore_ObjectList;
    FUnitSearchPaths: TStringList;
    FUnitExtensions: TStringList;
    FUnitAliases: TStringList;
    FOnResolveUnit: TZPSUnitResolveEvent;
    FOnReadUnitText: TZPSUnitTextReadEvent;
    FOnReadUnitStream: TZPSUnitStreamReadEvent;
    FStrictUnitResolution: Boolean;
    FLastUnitError: string;
    FLastResolvedUnitFile: string;
    FOnOutput: TZPSOutputProc;
    procedure CaptureOutput(const S: string);
    procedure HandleGetFile(AUnitName: TP_String; AOutput: TCore_Strings);
    function InvokeHostFunction(const AName: TZPScriptString; Args: TCore_ObjectList): TRTValue;
    function FunctionMatchScore(Args: TCore_ObjectList; AInfo: TZPSHostMethodInfo): Integer;
    function ValueKindScore(AValue: TRTValue; AKind: TZPSValueKind): Integer;
    function GetHostRegistry: TZPSHostRegistry;
    procedure ApplyPendingGlobals;
    procedure ApplyAutoHostModules;
    function ApplyHostModule(AProc: TZPSHostRegisterProc): Boolean;
    procedure SyncRegistryToEngine;
    procedure ExecuteScriptInit;
    procedure ExecuteScriptFinal;
    function RunMethod(AMethod: TMethodDecl): Boolean;
    procedure SetError(const AMsg: string);
    function GetDebugger: TZPSDebugger;
    function FindClassType(const AName: string): TTypeClassDecl;
    function FindRecordType(const AName: string): TTypeRecordDecl;
    procedure PrepareMethod(AClass: TTypeClassDecl; AMethod: TClassMethod;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall; AIsConstructor, AIsClassMethod, AIsStatic: Boolean);
    procedure UpdateNativeInfo(AClass: TTypeClassDecl;
      const AName: string; const AParamKinds: array of TZPSValueKind;
      AReturnKind: TZPSValueKind; AHandler: TZPSHostCall;
      AIsConstructor, AIsClassMethod, AIsStatic: Boolean);
  public
    constructor Create;
    destructor Destroy; override;
    property Parser: TParsingEngine read FParser;
    property Interpreter: TRTInterpreter read FInterpreter;
    { Lazily-created debugging facade. It is released automatically on Load
      or Destroy; callers must not keep it beyond the current script run. }
    property Debugger: TZPSDebugger read GetDebugger;
    { Bytecode backend selection. Tree-walk remains the default so existing
      scripts and debugger flows are not silently changed. }
    property ExecutionBackend: TZPSExecutionBackend
      read FExecutionBackend write FExecutionBackend;
    property BytecodeProgram: TZPSBytecodeProgram read FBytecodeProgram;
    property VM: TZPSVirtualMachine read FVM;
    { Compiles the currently loaded parse tree into the engine-owned bytecode
      program. Returns False and fills LastError on failure. }
    function CompileBytecode: Boolean;
    { Structural model rebuilt after every successful Load. It owns metadata
      only; declaration pointers remain owned by Parser. }
    property SymbolDatabase: TZPSymbolDatabase read FSymbolDatabase;
    property UnitDatabase: TZPSymbolDatabase read FSymbolDatabase;
    property HostRegistry: TZPSHostRegistry read GetHostRegistry;
    property OutputText: string read FOutputText;
    property LastError: string read FLastError;
    property OnOutput: TZPSOutputProc read FOnOutput write FOnOutput;

    { Unit reference system. Search order for a uses clause is:
      1. a cached unit in the active parse tree;
      2. OnResolveUnit, when assigned and it returns True;
      3. UnitAliases (Name=FileName);
      4. UnitSearchPaths with UnitExtensions;
      5. the current directory, when UnitSearchPaths is empty.
      StrictUnitResolution turns any unresolved uses target into a Load error. }
    property UnitSearchPaths: TStringList read FUnitSearchPaths;
    property UnitExtensions: TStringList read FUnitExtensions;
    property UnitAliases: TStringList read FUnitAliases;
    property OnResolveUnit: TZPSUnitResolveEvent read FOnResolveUnit write FOnResolveUnit;
    property OnReadUnitText: TZPSUnitTextReadEvent read FOnReadUnitText write FOnReadUnitText;
    property OnReadUnitStream: TZPSUnitStreamReadEvent read FOnReadUnitStream write FOnReadUnitStream;
    property StrictUnitResolution: Boolean read FStrictUnitResolution write FStrictUnitResolution;
    property LastUnitError: string read FLastUnitError;
    property LastResolvedUnitFile: string read FLastResolvedUnitFile;
    procedure AddUnitSearchPath(const APath: string);
    procedure ClearUnitSearchPaths;
    procedure AddUnitAlias(const AUnitName, AFileName: string);
    function ResolveUnitFile(const AUnitName: string; out AFileName: string): Boolean;
    procedure RegisterHostModule(AProc: TZPSHostRegisterProc);
    procedure RegisterHostClass(AInfo: TZPSHostClassInfo);
    procedure RegisterFunction(const AName: string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall);
    procedure SetGlobal(const AName: string; const AValue: Variant);
    function GetGlobal(const AName: string): Variant;
    function Load(const ASource: string): Boolean;
    { Static syntax check of ASource without touching the loaded script.
      Returns True when clean; AReport lists every diagnostic with line/column.
      Use it before Load to show all problems at once instead of the first one. }
    function CheckSyntax(const ASource: string; out AReport: string): Boolean;
    procedure Unload;
    function Run(const AMethod: string = 'Run'): Boolean;
    function Execute(const ASource: string; const AMethod: string = 'Run'): Boolean;
    procedure AttachClassMethod(const AClassName, AMethodName: string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall; AReplace: Boolean = True;
      AIsConstructor: Boolean = False; AIsClassMethod: Boolean = False;
      AIsStatic: Boolean = False);
    procedure AttachRecordMethod(const ARecordName, AMethodName: string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall; AReplace: Boolean = True);
  end;

implementation

type
  TZPSGlobalEntry = class(TCore_Object_Intermediate)
  public
    Name: string;
    Value: Variant;
    constructor Create(const AName: string; const AValue: Variant);
  end;

  TZPSModuleEntry = class(TCore_Object_Intermediate)
  public
    Proc: TZPSHostRegisterProc;
    constructor Create(AProc: TZPSHostRegisterProc);
  end;

function ToU(const S: string): TZPScriptString;
begin
  Result.Text := S;
end;

constructor TZPSGlobalEntry.Create(const AName: string; const AValue: Variant);
begin
  inherited Create;
  Name := AName;
  Value := AValue;
end;

constructor TZPSModuleEntry.Create(AProc: TZPSHostRegisterProc);
begin
  inherited Create;
  Proc := AProc;
end;

constructor TZPascalScriptEngine.Create;
begin
  inherited Create;
  FParser := TParsingEngine.Create;
  FInterpreter := nil;
  FDebugger := nil;
  FBytecodeProgram := nil;
  FVM := nil;
  FExecutionBackend := ebTreeWalk;
  FSymbolDatabase := TZPSymbolDatabase.Create;
  FUnitFiles := TStringList.Create;
  FUnitFiles.CaseSensitive := False;
  FInitialized := False;
  FFinalized := False;
  FOutputText := '';
  FLastError := '';
  FOnOutput := nil;
  FUnitSearchPaths := TStringList.Create;
  FUnitExtensions := TStringList.Create;
  FUnitExtensions.Add('.pas');
  FUnitExtensions.Add('.pp');
  FUnitAliases := TStringList.Create;
  FOnResolveUnit := nil;
  FOnReadUnitText := nil;
  FOnReadUnitStream := nil;
  FStrictUnitResolution := False;
  FLastUnitError := '';
  FLastResolvedUnitFile := '';
  FPendingGlobals := TCore_ObjectList.Create(True);
  FFunctions := TCore_ObjectList.Create(True);
  FAppliedModules := TCore_ObjectList.Create(True);
  FParser.OnGetFile := HandleGetFile;
  ApplyAutoHostModules;
end;

destructor TZPascalScriptEngine.Destroy;
begin
  if FDebugger <> nil then
    begin
      DisposeObject(FDebugger);
      FDebugger := nil;
    end;
  if FVM <> nil then
    begin
      DisposeObject(FVM);
      FVM := nil;
    end;
  if FBytecodeProgram <> nil then
    begin
      DisposeObject(FBytecodeProgram);
      FBytecodeProgram := nil;
    end;
  if FInterpreter <> nil then
    begin
      ExecuteScriptFinal;
      DisposeObject(FInterpreter);
    end;
  FInterpreter := nil;
  if FSymbolDatabase <> nil then
    begin
      FSymbolDatabase.Clear;
      DisposeObject(FSymbolDatabase);
      FSymbolDatabase := nil;
    end;
  DisposeObject(FUnitFiles);
  FUnitFiles := nil;
  DisposeObject(FPendingGlobals);
  DisposeObject(FFunctions);
  DisposeObject(FAppliedModules);
  DisposeObject(FUnitSearchPaths);
  DisposeObject(FUnitExtensions);
  DisposeObject(FUnitAliases);
  DisposeObject(FParser);
  inherited Destroy;
end;

procedure TZPascalScriptEngine.CaptureOutput(const S: string);
begin
  FOutputText := FOutputText + S;
  if Assigned(FOnOutput) then
      FOnOutput(S);
end;

procedure TZPascalScriptEngine.AddUnitSearchPath(const APath: string);
var
  p: string;
begin
  p := Trim(APath);
  if p = '' then
      Exit;
  p := ExcludeTrailingPathDelimiter(ExpandFileName(p));
  if FUnitSearchPaths.IndexOf(p) < 0 then
      FUnitSearchPaths.Add(p);
end;

procedure TZPascalScriptEngine.ClearUnitSearchPaths;
begin
  FUnitSearchPaths.Clear;
end;

procedure TZPascalScriptEngine.AddUnitAlias(const AUnitName, AFileName: string);
begin
  if Trim(AUnitName) = '' then
      Exit;
  FUnitAliases.Values[Trim(AUnitName)] := AFileName;
end;

function TZPascalScriptEngine.ResolveUnitFile(const AUnitName: string;
  out AFileName: string): Boolean;

  function TryBase(const ABase: string): Boolean;
  var
    j: Integer;
    candidate: string;
  begin
    Result := False;
    if FileExists(ABase) then
      begin
        AFileName := ExpandFileName(ABase);
        Exit(True);
      end;
    for j := 0 to FUnitExtensions.Count - 1 do
      begin
        if Trim(FUnitExtensions[j]) = '' then
            Continue;
        candidate := ABase + Trim(FUnitExtensions[j]);
        if FileExists(candidate) then
          begin
            AFileName := ExpandFileName(candidate);
            Exit(True);
          end;
      end;
  end;

var
  i: Integer;
  unitName, baseDir: string;
begin
  Result := False;
  AFileName := '';
  unitName := Trim(AUnitName);
  if unitName = '' then
      Exit;

  if Assigned(FOnResolveUnit) and FOnResolveUnit(unitName, AFileName) then
    begin
      Result := True;
      Exit;
    end;

  i := FUnitAliases.IndexOfName(unitName);
  if i >= 0 then
    begin
      AFileName := Trim(FUnitAliases.ValueFromIndex[i]);
      if AFileName = '' then
          Exit;
      AFileName := ExpandFileName(AFileName);
      Result := True;
      Exit;
    end;

  if FUnitSearchPaths.Count = 0 then
    begin
      Result := TryBase(IncludeTrailingPathDelimiter(GetCurrentDir) + unitName);
      Exit;
    end;

  for i := 0 to FUnitSearchPaths.Count - 1 do
    begin
      baseDir := Trim(FUnitSearchPaths[i]);
      if baseDir = '' then
          Continue;
      if TryBase(IncludeTrailingPathDelimiter(baseDir) + unitName) then
        begin
          Result := True;
          Exit;
        end;
    end;
end;

procedure TZPascalScriptEngine.HandleGetFile(AUnitName: TP_String;
  AOutput: TCore_Strings);
var
  unitName, resolvedFile: string;
  textSource: TPascalStringList;
  streamSource: TMS64;
  handled: Boolean;
begin
  AOutput.Text := '';
  unitName := Trim(AUnitName.Text);
  if unitName = '' then
    begin
      FLastUnitError := 'empty unit name';
      Exit;
    end;

  if not ResolveUnitFile(unitName, resolvedFile) then
    begin
      FLastUnitError := 'unit file not found: ' + unitName;
      Exit;
    end;

  FLastResolvedUnitFile := resolvedFile;
  FUnitFiles.Values[unitName] := resolvedFile;
  textSource := TPascalStringList.Create;
  try
    handled := False;
    try
      if Assigned(FOnReadUnitText) then
          handled := FOnReadUnitText(unitName, resolvedFile, textSource);

      if (not handled) and Assigned(FOnReadUnitStream) then
        begin
          streamSource := TMS64.Create;
          try
            handled := FOnReadUnitStream(unitName, resolvedFile, streamSource);
            if handled then
              begin
                streamSource.Position := 0;
                textSource.Clear;
                textSource.LoadFromStream(streamSource);
              end;
          finally
            DisposeObject(streamSource);
          end;
        end;

      if (not handled) and FileExists(resolvedFile) then
        begin
          textSource.LoadFromFile(resolvedFile);
          handled := True;
        end;
    except
      on e: Exception do
        begin
          FLastUnitError := 'unit read failed: ' + unitName + ': ' + e.Message;
          handled := False;
        end;
    end;

    if handled then
      begin
        AOutput.Text := textSource.Text;
        if Trim(AOutput.Text) = '' then
            FLastUnitError := 'unit source is empty: ' + unitName;
      end
    else if FLastUnitError = '' then
        FLastUnitError := 'unit source unavailable: ' + unitName;
  finally
    DisposeObject(textSource);
  end;
end;

procedure TZPascalScriptEngine.SetError(const AMsg: string);
begin
  FLastError := AMsg;
end;

function TZPascalScriptEngine.GetDebugger: TZPSDebugger;
begin
  if (FDebugger = nil) and (FInterpreter <> nil) then
    begin
      if FParser <> nil then
          FDebugger := TZPSDebugger.Create(FInterpreter, FParser.SourceText)
      else
          FDebugger := TZPSDebugger.Create(FInterpreter);
    end;
  Result := FDebugger;
end;

function TZPascalScriptEngine.FindClassType(const AName: string): TTypeClassDecl;
var
  t: TTypeDecl;
begin
  Result := nil;
  if FParser = nil then
      Exit;
  t := FParser.FindOverType(ToU(AName), True, True);
  if t is TTypeClassDecl then
      Result := TTypeClassDecl(t);
end;

function TZPascalScriptEngine.FindRecordType(const AName: string): TTypeRecordDecl;
var
  t: TTypeDecl;
begin
  Result := nil;
  if FParser = nil then
      Exit;
  t := FParser.FindOverType(ToU(AName), True, True);
  if t is TTypeRecordDecl then
      Result := TTypeRecordDecl(t);
end;

function TZPascalScriptEngine.GetHostRegistry: TZPSHostRegistry;
begin
  if FParser <> nil then
      Result := FParser.NativeHostRegistry
  else
      Result := nil;
end;

procedure TZPascalScriptEngine.RegisterHostModule(AProc: TZPSHostRegisterProc);
begin
  ApplyHostModule(AProc);
end;

function TZPascalScriptEngine.ApplyHostModule(AProc: TZPSHostRegisterProc): Boolean;
var
  i: Integer;
  e: TZPSModuleEntry;
begin
  Result := False;
  if (not Assigned(AProc)) or (FParser = nil) or (FParser.NativeHostRegistry = nil) then
      Exit;
  for i := 0 to FAppliedModules.Count - 1 do
    begin
      e := TZPSModuleEntry(FAppliedModules[i]);
      if @e.Proc = @AProc then
          Exit;
    end;
  AProc(FParser.NativeHostRegistry);
  FAppliedModules.Add(TZPSModuleEntry.Create(AProc));
  SyncRegistryToEngine;
  Result := True;
end;

procedure TZPascalScriptEngine.ApplyAutoHostModules;
var
  i: Integer;
  proc: TZPSHostRegisterProc;
begin
  for i := 0 to ZPSHostModuleCount - 1 do
    begin
      proc := ZPSHostModule(i);
      ApplyHostModule(proc);
    end;
end;

procedure TZPascalScriptEngine.SyncRegistryToEngine;
{ Copies registry-level functions and globals into the engine-owned layers.
  Classes are consumed directly by the parser from NativeHostRegistry, so only
  routines and values need mirroring here. }
var
  i, j: Integer;
  reg: TZPSHostRegistry;
  src, dst: TZPSHostMethodInfo;
  g: TZPSHostGlobalInfo;
  exists: Boolean;
begin
  if FParser = nil then
      Exit;
  reg := FParser.NativeHostRegistry;
  if reg = nil then
      Exit;
  for i := 0 to reg.Functions.Count - 1 do
    begin
      src := TZPSHostMethodInfo(reg.Functions[i]);
      exists := False;
      for j := 0 to FFunctions.Count - 1 do
        begin
          dst := TZPSHostMethodInfo(FFunctions[j]);
          if SameText(dst.Name, src.Name) and (dst.ParamCount = src.ParamCount) and
            Assigned(dst.Handler) and Assigned(src.Handler) and
            (TMethod(dst.Handler).Code = TMethod(src.Handler).Code) and
            (TMethod(dst.Handler).Data = TMethod(src.Handler).Data) then
            begin
              exists := True;
              Break;
            end;
        end;
      if not exists then
        begin
          dst := TZPSHostMethodInfo.Create(src.Name);
          dst.SetParams(src.ParamNames, src.ParamKinds);
          dst.ReturnKind := src.ReturnKind;
          dst.IsConstructor := src.IsConstructor;
          dst.IsClassMethod := src.IsClassMethod;
          dst.IsStatic := src.IsStatic;
          dst.Handler := src.Handler;
          FFunctions.Add(dst);
        end;
    end;
  for i := 0 to reg.Globals.Count - 1 do
    begin
      g := TZPSHostGlobalInfo(reg.Globals[i]);
      SetGlobal(g.Name, g.Value);
    end;
end;

procedure TZPascalScriptEngine.RegisterHostClass(AInfo: TZPSHostClassInfo);
begin
  if FParser <> nil then
      FParser.AddNativeHostClass(AInfo);
end;

function TZPascalScriptEngine.ValueKindScore(AValue: TRTValue;
  AKind: TZPSValueKind): Integer;
{ Returns 3 for an exact kind, 2/1 for safe widening, and -1 when the value
  cannot be passed at all. Booleans are deliberately excluded from integers.
  Summing these scores lets overload resolution prefer the least surprising
  conversion instead of the first registered signature. }
var
  vt: TVarType;
begin
  Result := -1;
  if AValue = nil then
      Exit;
  if AValue.IsObject then
    begin
      if AKind = zvObject then
          Result := 3
      else if AKind = zvVariant then
          Result := 1;
      Exit;
    end;
  vt := VarType(AValue.Value);
  case AKind of
    zvInteger:
      begin
        if vt = varBoolean then
            Exit;
        if (vt = varSmallint) or (vt = varInteger) or (vt = varShortInt) or
          (vt = varByte) or (vt = varWord) or (vt = varInt64) then
            Result := 3
        else if VarIsOrdinal(AValue.Value) then
            Result := 2
        else if VarIsFloat(AValue.Value) then
            Result := 1;
      end;
    zvFloat:
      begin
        if (vt = varSingle) or (vt = varDouble) or (vt = varCurrency) then
            Result := 3
        else if VarIsFloat(AValue.Value) then
            Result := 2
        else if VarIsOrdinal(AValue.Value) and (vt <> varBoolean) then
            Result := 1;
      end;
    zvBoolean:
      if vt = varBoolean then
          Result := 3;
    zvString:
      if VarIsStr(AValue.Value) then
          Result := 3;
    zvVariant:
      Result := 1;
  end;
end;

function TZPascalScriptEngine.FunctionMatchScore(Args: TCore_ObjectList;
  AInfo: TZPSHostMethodInfo): Integer;
{ Aggregates per-argument scores. Any incompatible argument rejects the whole
  overload, so a partially matching signature never wins by accident. }
var
  i, score: Integer;
begin
  Result := 0;
  if AInfo = nil then
      Exit(-1);
  if AInfo.ParamCount = 0 then
      Exit;
  if Args = nil then
      Exit(-1);
  for i := 0 to AInfo.ParamCount - 1 do
    begin
      score := ValueKindScore(TRTValue(Args[i]), AInfo.ParamKinds[i]);
      if score < 0 then
          Exit(-1);
      Inc(Result, score);
    end;
end;

function TZPascalScriptEngine.InvokeHostFunction(const AName: TZPScriptString;
  Args: TCore_ObjectList): TRTValue;
var
  i, argCount, score, bestScore: Integer;
  info, best: TZPSHostMethodInfo;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
begin
  { Resolve overloads by arity first, then by the best value-kind score.
    Ties are resolved by registration order; callers should therefore register
    the most specific overload first. }
  Result := nil;
  if Args = nil then
      argCount := 0
  else
      argCount := Args.Count;
  best := nil;
  bestScore := -1;
  for i := 0 to FFunctions.Count - 1 do
    begin
      info := TZPSHostMethodInfo(FFunctions[i]);
      if SameText(info.Name, AName.Text) and (info.ParamCount = argCount) then
        begin
          score := FunctionMatchScore(Args, info);
          if score > bestScore then
            begin
              best := info;
              bestScore := score;
            end;
        end;
    end;
  if best = nil then
      Exit;
  nativeArgs := FInterpreter.NativeArgsFromRT(Args, best);
  nativeValue := best.Handler(nil, nativeArgs);
  Result := FInterpreter.NativeValueToRT(nativeValue, best.ReturnKind);
end;

procedure TZPascalScriptEngine.RegisterFunction(const AName: string;
  const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
  AHandler: TZPSHostCall);
{ Registry keeps every registration; same-name entries form a script-visible
  overload set and are not deduplicated here. }
var
  info: TZPSHostMethodInfo;
begin
  info := TZPSHostMethodInfo.Create(AName);
  info.SetParams([], AParamKinds);
  info.ReturnKind := AReturnKind;
  info.Handler := AHandler;
  FFunctions.Add(info);
end;

procedure TZPascalScriptEngine.SetGlobal(const AName: string; const AValue: Variant);
var
  e: TZPSGlobalEntry;
begin
  { Before Load there is no global scope yet, so values are queued and applied
    when the interpreter is created. }
  if FInterpreter <> nil then
      FInterpreter.GlobalScope.SetValue(ToU(AName), TRTValue.Create(AValue))
  else
    begin
      e := TZPSGlobalEntry.Create(AName, AValue);
      FPendingGlobals.Add(e);
    end;
end;

function TZPascalScriptEngine.GetGlobal(const AName: string): Variant;
{ Reads active globals first; before Load it falls back to the pending queue,
  scanning newest first to mirror SetGlobal's overwrite semantics. }
var
  i: Integer;
  e: TZPSGlobalEntry;
  v: TRTValue;
begin
  Result := Null;
  if FInterpreter <> nil then
    begin
      v := FInterpreter.GlobalScope.Get(ToU(AName));
      if v <> nil then
          Result := v.Value;
      Exit;
    end;
  for i := FPendingGlobals.Count - 1 downto 0 do
    begin
      e := TZPSGlobalEntry(FPendingGlobals[i]);
      if SameText(e.Name, AName) then
        begin
          Result := e.Value;
          Exit;
        end;
    end;
end;

function TZPascalScriptEngine.RunMethod(AMethod: TMethodDecl): Boolean;
begin
  Result := False;
  if (FInterpreter = nil) or (AMethod = nil) then
      Exit;
  if (FExecutionBackend = ebBytecode) and (FVM <> nil) then
      Result := FVM.ExecuteMethod(AMethod)
  else
      Result := FInterpreter.ExecuteMethod(AMethod);
  if FVM <> nil then
      if FVM.LastError.Text <> '' then
          FLastError := FVM.LastError.Text;
end;

function TZPascalScriptEngine.CompileBytecode: Boolean;
begin
  Result := False;
  FLastError := '';
  if FParser = nil then
    begin
      SetError('parser is not available');
      Exit;
    end;
  if FInterpreter = nil then
    begin
      SetError('script is not loaded');
      Exit;
    end;
  if FBytecodeProgram = nil then
      FBytecodeProgram := TZPSBytecodeProgram.Create
  else
      FBytecodeProgram.Clear;
  if not FBytecodeProgram.Compile(FParser) then
    begin
      SetError('bytecode compile failed: ' + string(FBytecodeProgram.LastError));
      Exit;
    end;
  if FVM <> nil then
      DisposeObject(FVM);
  FVM := TZPSVirtualMachine.Create(FInterpreter, FBytecodeProgram);
  Result := True;
end;

procedure TZPascalScriptEngine.ExecuteScriptInit;
{ Initialization runs at most once per Load. A failing init leaves the flag
  clear so the error is observable and finalization is not spuriously fired. }
var
  md: TMethodDecl;
begin
  if FInitialized or (FInterpreter = nil) then
      Exit;
  md := FInterpreter.FindMethod(ToU(ZPS_SCRIPT_INIT_BLOCK));
  if (md <> nil) and (not RunMethod(md)) then
      Exit;
  FInitialized := True;
end;

procedure TZPascalScriptEngine.ExecuteScriptFinal;
var
  md: TMethodDecl;
begin
  if (not FInitialized) or FFinalized or (FInterpreter = nil) then
      Exit;
  md := FInterpreter.FindMethod(ToU(ZPS_SCRIPT_FINAL_BLOCK));
  if md <> nil then
      RunMethod(md);
  FFinalized := True;
end;

procedure TZPascalScriptEngine.ApplyPendingGlobals;
{ Queued globals are one-shot: after the interpreter exists, later SetGlobal
  calls write directly and never return to this queue. }
var
  i: Integer;
  e: TZPSGlobalEntry;
begin
  if FInterpreter = nil then
      Exit;
  for i := 0 to FPendingGlobals.Count - 1 do
    begin
      e := TZPSGlobalEntry(FPendingGlobals[i]);
      FInterpreter.GlobalScope.SetValue(ToU(e.Name), TRTValue.Create(e.Value));
    end;
  FPendingGlobals.Clear;
end;

function TZPascalScriptEngine.CheckSyntax(const ASource: string;
  out AReport: string): Boolean;
{ Static only: a private parser is used so the currently loaded script, its
  interpreter and the host bindings are left untouched. }
var
  checker: TZPSSyntaxCheck;
begin
  checker := TZPSSyntaxCheck.Create(ToU(ASource));
  try
    Result := checker.Check;
    AReport := checker.Report;
  finally
    DisposeObject(checker);
  end;
end;

function TZPascalScriptEngine.Load(const ASource: string): Boolean;
var
  i: Integer;
  info: TZPSHostMethodInfo;
begin
  { Load is destructive: finalize the old script, drop the interpreter, then
    rebuild host globals and wiring for the new parse tree. }
  Result := False;
  FLastError := '';
  FLastUnitError := '';
  FLastResolvedUnitFile := '';
  if FSymbolDatabase <> nil then
      FSymbolDatabase.Clear;
  if FUnitFiles <> nil then
      FUnitFiles.Clear;
  if FDebugger <> nil then
    begin
      DisposeObject(FDebugger);
      FDebugger := nil;
    end;
  if FVM <> nil then
    begin
      DisposeObject(FVM);
      FVM := nil;
    end;
  if FBytecodeProgram <> nil then
    begin
      DisposeObject(FBytecodeProgram);
      FBytecodeProgram := nil;
    end;
  if FInterpreter <> nil then
    begin
      ExecuteScriptFinal;
      DisposeObject(FInterpreter);
    end;
  FInterpreter := nil;
  FInitialized := False;
  FFinalized := False;
  FOutputText := '';
  if FParser = nil then
    begin
      SetError('parser is not available');
      Exit;
    end;
  FParser.TolerantUnitResolution := not FStrictUnitResolution;
  { Multi-unit programs need the interface declarations of every used unit;
    normal single-file scripts are unaffected by this flag. }
  FParser.CaptureTopLevelDecls := True;
  if not FParser.Parsing(ToU(ASource)) then
    begin
      SetError('parse failed: ' + string(FParser.LastErrorText));
      Exit;
    end;
  if FStrictUnitResolution and (FLastUnitError <> '') then
    begin
      SetError('unit resolution failed: ' + FLastUnitError);
      Exit;
    end;
  FSymbolDatabase.BuildFromParser(FParser, FUnitFiles);
  FInterpreter := TRTInterpreter.Create(FParser);
  FInterpreter.OnOutputMethod := CaptureOutput;
  FInterpreter.HostCall := InvokeHostFunction;
  ApplyPendingGlobals;
  for i := 0 to FFunctions.Count - 1 do
    begin
      info := TZPSHostMethodInfo(FFunctions[i]);
      if not Assigned(info.Handler) then
        begin
          SetError('host function handler missing: ' + info.Name);
          Exit;
        end;
    end;
  Result := True;
end;

{ Tears the script down in the reverse order of construction: run the script's
  finalization block first (so script-level cleanup still sees live objects),
  then drop the bytecode program and VM, the interpreter and the symbol
  database. The parser is kept alive because hosts reuse it for the next Load. }
procedure TZPascalScriptEngine.Unload;
begin
  ExecuteScriptFinal;
  if FVM <> nil then
    begin
      DisposeObject(FVM);
      FVM := nil;
    end;
  if FBytecodeProgram <> nil then
    begin
      DisposeObject(FBytecodeProgram);
      FBytecodeProgram := nil;
    end;
  if FInterpreter <> nil then
      DisposeObject(FInterpreter);
  FInterpreter := nil;
  if FSymbolDatabase <> nil then
      FSymbolDatabase.Clear;
  if FUnitFiles <> nil then
      FUnitFiles.Clear;
  FInitialized := False;
  FFinalized := False;
end;

function TZPascalScriptEngine.Run(const AMethod: string): Boolean;
var
  md: TMethodDecl;
  executed: Boolean;
begin
  if (FExecutionBackend = ebBytecode) and (FVM = nil) then
    if not CompileBytecode then
        Exit;

  { "Run" is a compatibility alias: a script may define Run, the synthetic
    $main block, or only initialization/finalization blocks. }
  Result := False;
  FLastError := '';
  if FInterpreter = nil then
    begin
      SetError('script is not loaded');
      Exit;
    end;

  if SameText(AMethod, 'Run') then
    begin
      { 'Run' is the conventional entry point, but a script may only provide
        the synthetic main block or an initialization section. Resolve them in
        that order and report a missing entry point instead of silently
        succeeding with nothing executed. }
      md := FInterpreter.FindMethod(ToU('Run'));
      if md = nil then
          md := FInterpreter.FindMethod(ToU(ZPS_SCRIPT_MAIN_BLOCK));
      if (md = nil) and
        (FInterpreter.FindMethod(ToU(ZPS_SCRIPT_INIT_BLOCK)) = nil) and
        (FInterpreter.FindMethod(ToU(ZPS_SCRIPT_FINAL_BLOCK)) = nil) then
        begin
          SetError('method not found: ' + AMethod);
          Exit;
        end;

      ExecuteScriptInit;
      executed := FInitialized;
      if executed and (md <> nil) then
          executed := RunMethod(md);
    end
  else
    begin
      md := FInterpreter.FindMethod(ToU(AMethod));
      if md = nil then
        begin
          SetError('method not found: ' + AMethod);
          Exit;
        end;
      executed := RunMethod(md);
    end;

  { The interpreter is the source of truth for the tree-walk backend, but the
    VM reports its own failures (RunMethod has already copied them into
    FLastError). Clearing here would swallow an uncaught script exception on
    the bytecode backend. }
  if FInterpreter.LastError.Text <> '' then
      FLastError := FInterpreter.LastError.Text;
  Result := executed and (FLastError = '');
end;

function TZPascalScriptEngine.Execute(const ASource, AMethod: string): Boolean;
begin
  Result := Load(ASource) and Run(AMethod);
end;

procedure TZPascalScriptEngine.PrepareMethod(AClass: TTypeClassDecl;
  AMethod: TClassMethod; const AParamKinds: array of TZPSValueKind;
  AReturnKind: TZPSValueKind; AHandler: TZPSHostCall;
  AIsConstructor, AIsClassMethod, AIsStatic: Boolean);
var
  i: Integer;
  d: TVarDecl;
  typeName: string;
begin
  AMethod.NativeHandler := AHandler;
  AMethod.NativeReturnKind := AReturnKind;
  SetLength(AMethod.NativeParamKinds, Length(AParamKinds));
  for i := 0 to Length(AParamKinds) - 1 do
      AMethod.NativeParamKinds[i] := AParamKinds[i];
  AMethod.Implemented := True;
  AMethod.ClassMethodTypes := [];
  if AIsConstructor then
      Include(AMethod.ClassMethodTypes, cmdConstructor);
  if AIsClassMethod then
      Include(AMethod.ClassMethodTypes, cmtClass);
  if AIsStatic then
      Include(AMethod.ClassMethodTypes, cmtStatic);
  AMethod.ParamList.VarList.FList.Clear;
  AMethod.ImplParamList.VarList.FList.Clear;
  for i := 0 to Length(AParamKinds) - 1 do
    begin
      case AParamKinds[i] of
        zvInteger: typeName := 'Integer';
        zvFloat: typeName := 'Double';
        zvBoolean: typeName := 'Boolean';
        zvString: typeName := 'String';
        zvObject: typeName := 'TObject';
        zvVariant: typeName := 'Variant';
      else
        typeName := 'Variant';
      end;
      d := TVarDecl.Create(AMethod.ParamList.VarList);
      d.Name := 'A' + IntToStr(i);
      d.TypeDecl := typeName;
      AMethod.ParamList.VarList.AddVarDecl(d);
    end;
  if AMethod.ReturnDecl <> nil then
    begin
      DisposeObject(AMethod.ReturnDecl);
      AMethod.ReturnDecl := nil;
    end;
  if AReturnKind <> zvVoid then
    begin
      case AReturnKind of
        zvInteger: typeName := 'Integer';
        zvFloat: typeName := 'Double';
        zvBoolean: typeName := 'Boolean';
        zvString: typeName := 'String';
        zvObject: typeName := 'TObject';
        zvVariant: typeName := 'Variant';
      else
        typeName := 'Variant';
      end;
      d := TVarDecl.Create(nil);
      d.Name := 'Result';
      d.TypeDecl := typeName;
      AMethod.ReturnDecl := d;
    end;
end;

procedure TZPascalScriptEngine.UpdateNativeInfo(AClass: TTypeClassDecl;
  const AName: string; const AParamKinds: array of TZPSValueKind;
  AReturnKind: TZPSValueKind; AHandler: TZPSHostCall;
  AIsConstructor, AIsClassMethod, AIsStatic: Boolean);
var
  i, j: Integer;
  info, found: TZPSHostMethodInfo;
begin
  if (AClass = nil) or (AClass.NativeInfo = nil) then
      Exit;
  found := nil;
  for i := 0 to AClass.NativeInfo.Methods.Count - 1 do
    begin
      info := TZPSHostMethodInfo(AClass.NativeInfo.Methods[i]);
      if SameText(info.Name, AName) and (info.ParamCount = Length(AParamKinds)) then
        begin
          found := info;
          Break;
        end;
    end;
  if found = nil then
    begin
      AClass.NativeInfo.AddMethodSimple(AName, AParamKinds, AReturnKind, AHandler,
        AIsConstructor, AIsClassMethod, AIsStatic);
      Exit;
    end;
  found.ReturnKind := AReturnKind;
  found.Handler := AHandler;
  found.IsConstructor := AIsConstructor;
  found.IsClassMethod := AIsClassMethod;
  found.IsStatic := AIsStatic;
  SetLength(found.ParamKinds, Length(AParamKinds));
  SetLength(found.ParamNames, Length(AParamKinds));
  for j := 0 to Length(AParamKinds) - 1 do
    begin
      found.ParamKinds[j] := AParamKinds[j];
      found.ParamNames[j] := 'A' + IntToStr(j);
    end;
end;

procedure TZPascalScriptEngine.AttachClassMethod(const AClassName, AMethodName: string;
  const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
  AHandler: TZPSHostCall; AReplace, AIsConstructor, AIsClassMethod: Boolean;
  AIsStatic: Boolean);
var
  cd: TTypeClassDecl;
  member: TClassMember;
  meth: TClassMethod;
begin
  FLastError := '';
  if FInterpreter = nil then
    begin
      SetError('script is not loaded');
      Exit;
    end;
  cd := FindClassType(AClassName);
  if cd = nil then
    begin
      SetError('class not found: ' + AClassName);
      Exit;
    end;
  member := FInterpreter.FindClassMemberOf(cd, ToU(AMethodName));
  if member <> nil then
    begin
      if not (member is TClassMethod) then
        begin
          SetError('class member is not a method: ' + AMethodName);
          Exit;
        end;
      if not AReplace then
        begin
          SetError('class method already exists: ' + AMethodName);
          Exit;
        end;
      meth := TClassMethod(member);
      PrepareMethod(cd, meth, AParamKinds, AReturnKind, AHandler,
        AIsConstructor, AIsClassMethod, AIsStatic);
    end
  else
    begin
      meth := TClassMethod.Create(cd);
      meth.Name := AMethodName;
      cd.Add(meth);
      PrepareMethod(cd, meth, AParamKinds, AReturnKind, AHandler,
        AIsConstructor, AIsClassMethod, AIsStatic);
    end;
  UpdateNativeInfo(cd, AMethodName, AParamKinds, AReturnKind, AHandler,
    AIsConstructor, AIsClassMethod, AIsStatic);
end;

procedure TZPascalScriptEngine.AttachRecordMethod(const ARecordName, AMethodName: string;
  const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
  AHandler: TZPSHostCall; AReplace: Boolean);
var
  rd: TTypeRecordDecl;
  meth: TClassMethod;
begin
  FLastError := '';
  if FInterpreter = nil then
    begin
      SetError('script is not loaded');
      Exit;
    end;
  rd := FindRecordType(ARecordName);
  if rd = nil then
    begin
      SetError('record not found: ' + ARecordName);
      Exit;
    end;
  meth := rd.FindMethod(ToU(AMethodName));
  if meth <> nil then
    begin
      if not AReplace then
        begin
          SetError('record method already exists: ' + AMethodName);
          Exit;
        end;
      PrepareMethod(nil, meth, AParamKinds, AReturnKind, AHandler, False, False, False);
      Exit;
    end;
  meth := TClassMethod.Create(nil);
  meth.Name := AMethodName;
  PrepareMethod(nil, meth, AParamKinds, AReturnKind, AHandler, False, False, False);
  rd.AddMethod(meth);
end;

end.
