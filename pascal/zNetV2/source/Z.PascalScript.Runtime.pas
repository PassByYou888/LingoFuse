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
  Unit: Z.PascalScript.Runtime
  Layer: value model and interpreter
  Purpose: evaluates the AST, manages scopes and object lifetimes, and bridges
           script values to native host calls.
  Invariants:
    - TRTValue owns or references exactly one logical value.
    - Host objects are wrapped; ownership is explicit via TRTObjectRef.
    - Argument marshalling is strict: no silent scalar/object conversions.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Runtime;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Variants, Classes, Math, StrUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Parsing, Z.ListEngine,
  Z.PascalScript.Native, Z.PascalScript.Parsing, Z.PascalScript.Syntax;

type
  TRTValue = class;
  TRTScope = class;
  TRTInterpreter = class;

  { Script-side object instance. Only field storage lives here; methods are
    looked up from ClassDecl at call time, so instances stay cheap and the
    class declaration remains the single source of member metadata. }
  TRTScriptObject = class(TCore_Object_Intermediate)
  public
    ClassDecl: TTypeClassDecl;
    Fields: THashObjectList;

    constructor Create(AClass: TTypeClassDecl);
    destructor Destroy; override;
    function GetField(const AName: TP_String): TRTValue;
    procedure SetField(const AName: TP_String; AValue: TRTValue);
  end;

  { Shared handle for a host TObject. Script values copy the handle and bump
    RefCount instead of cloning the instance. OwnsInstance decides whether the
    last release calls Free; externally owned hosts are never freed by scripts. }
  TRTObjectRef = class(TCore_Object_Intermediate)
  public
    Instance: TObject;
    ClassDecl: TTypeClassDecl;
    RefCount: Integer;
    OwnsInstance: Boolean;
    Freed: Boolean;

    constructor Create(AInstance: TObject; AClass: TTypeClassDecl; AOwns: Boolean);
    procedure AddRef;
    procedure Release;
    procedure DestroyInstance;
  end;

  TZPSClassVarStore = class(TCore_Object_Intermediate)
  public
    ClassDecl: TTypeClassDecl;
    Fields: THashObjectList;

    constructor Create(AClass: TTypeClassDecl);
    destructor Destroy; override;
  end;

  TRTValue = class(TCore_Object_Intermediate)
  private
    FCloneTarget: TRTValue;
    procedure CloneFieldProc(const Name_: PSystemString; Obj_: TCore_Object);
  public
    Value: Variant;
    Fields: THashObjectList;
    Items: TCore_ObjectList;
    { Elements of a bracket constructor such as `[1, 2]`. The same syntax is
      a set literal in a set context; an open-array parameter can recover the
      original element list from here. }
    CtorItems: TCore_ObjectList;
    TypeRef: TTypeDecl;
    DeclaredType: TTypeDecl;
    ObjectRef: TRTObjectRef;
    ArrayLow, ArrayHigh: Integer;
    IsSetValue: Boolean;

    constructor Create; overload;
    constructor Create(const AValue: Variant); overload;
    destructor Destroy; override;

    function AsInt: Int64;
    function AsFloat: Double;
    function AsBool: Boolean;
    function AsString: TP_String;
    function IsObject: Boolean;
    function AsObject: TObject;
    function Clone: TRTValue;
    procedure AssignFrom(ASource: TRTValue);
    function EnsureFields: THashObjectList;
    function GetField(const AName: TP_String): TRTValue;
    function GetItem(AIndex: Integer): TRTValue;
  end;

  TRTScope = class(TCore_Object_Intermediate)
  public
    FValues: THashObjectList;
    { FPC "absolute" aliases. The hash owns the alias name but not the target:
      the target is already owned by FValues or by a parent scope. }
    FAliases: THashObjectList;
    Parent: TRTScope;

    constructor Create(AParent: TRTScope);
    destructor Destroy; override;

    function Get(const AName: TP_String): TRTValue;
    procedure SetValue(const AName: TP_String; AValue: TRTValue);
    procedure SetAlias(const AName: TP_String; ATarget: TRTValue);
    function Exists(const AName: TP_String): Boolean;
  end;

  { One active script call. Scope, Self and the current AST statement are
    non-owning references valid while the interpreter is paused in this frame. }
  TZPSDebugFrame = class(TCore_Object_Intermediate)
  private
    FName: TP_String;
    FMethodDecl: TMethodDecl;
    FClassMethod: TClassMethod;
    FScope: TRTScope;
    FSelfValue: TRTValue;
    FClassDecl: TTypeClassDecl;
    FStatement: TStatement;
    FDebugPos: Integer;
  public
    constructor Create(const AName: TP_String; AMethodDecl: TMethodDecl;
      AClassMethod: TClassMethod; AScope: TRTScope; ASelf: TRTValue;
      AClassDecl: TTypeClassDecl);
    property Name: TP_String read FName;
    property MethodDecl: TMethodDecl read FMethodDecl;
    property ClassMethod: TClassMethod read FClassMethod;
    property Scope: TRTScope read FScope;
    property SelfValue: TRTValue read FSelfValue;
    property ClassDecl: TTypeClassDecl read FClassDecl;
    property Statement: TStatement read FStatement write FStatement;
    { Bytecode frames do not have a live TStatement. The VM publishes its
      current source offset here so the same debugger can inspect either
      backend without a second frame model. }
    property DebugPos: Integer read FDebugPos write FDebugPos;
    function CurrentPos: Integer;
  end;

  TZPSDebugEvent = (deStatement, deFrameEnter, deFrameLeave, deFinished);
  TZPSDebugHook = procedure(AInterpreter: TRTInterpreter;
    AFrame: TZPSDebugFrame; AEvent: TZPSDebugEvent) of object;

  { Optional body executor. When installed, InvokeScriptMethod and
    InvokeClassMethod keep all scope/parameter/frame setup in the interpreter
    but delegate the method body to this callback. The bytecode VM uses this
    seam so debugger frames, Result handling and host calls stay single-source. }
  TZPSScriptBodyExecutor = procedure(AInterpreter: TRTInterpreter;
    AMethod: TMethodDecl; AClassMethod: TClassMethod; AScope: TRTScope;
    ASelf: TRTValue; AClassDecl: TTypeClassDecl) of object;

  TZPSRecordRef = class(TCore_Object_Intermediate)
  public
    Value: TRTValue;
    constructor Create(AValue: TRTValue);
    function GetFieldValue(const AName: string): TZPSValue;
    procedure SetFieldValue(const AName: string; const AValue: TZPSValue);
    function GetInt(const AName: string): Int64;
    function GetStr(const AName: string): string;
    procedure SetInt(const AName: string; AValue: Int64);
    procedure SetStr(const AName: string; const AValue: string);
  end;

  { Script-visible exception payload. A plain value object is used instead of a
    script class so that any script can raise and catch without declaring a
    class hierarchy first, while Message/ClassName still read like fields
    through the normal field-access path. }
  TZScriptException = class(TCore_Object_Intermediate)
  public
    ClassName: TP_String;
    MessageText: TP_String;
    Position: Integer;
    { Present only when the script raised an object instance. Owned clone, so
      the payload stays valid after the raising method's scope is destroyed. }
    ObjectValue: TRTValue;
    constructor Create;
    destructor Destroy; override;
    procedure Setup(const AClassName, AMessage: TP_String; APosition: Integer);
    function Clone: TZScriptException;
    { Builds the value bound to the "on E: Type do" variable. }
    function ToValue: TRTValue;
    { handler type match: Exception/TObject catch everything, otherwise an
      exact class-name match, including a unit-qualified "Unit.Name" form. }
    function Matches(const ATypeName: TP_String): Boolean;
    function Description: string;
  end;

  { Native carrier used to unwind the AST. Delphi and FPC only restore nested
    frames through real exceptions; owning the payload here makes the lifetime
    obvious: the payload is destroyed with the exception object. }
  EScriptException = class(Exception)
  private
    FPayload: TZScriptException;
  public
    constructor Create(APayload: TZScriptException);
    destructor Destroy; override;
    property Payload: TZScriptException read FPayload;
  end;

  TRTOutputProc = procedure(const S: string);
  TRTOutputMethod = procedure(const S: string) of object;
  TRTHostCallProc = function(const AName: TP_String; Args: TCore_ObjectList): TRTValue of object;

  TRTControlFlow = (cfNone, cfBreak, cfContinue, cfExit);

  { How a bare identifier inside a `with` body binds to the active context:
    wmField    - plain/class field, wmField carries a storage cell for r/w
    wmProperty - property descriptor, read via getter, write via setter
    wmMethod   - class method, only valid in call position }
  TWithMatchKind = (wmNone, wmField, wmProperty, wmMethod);

  { AST evaluator. One interpreter is bound to one parsed unit and owns its
    global scope, static storage, and object wrappers. CurrentScope is changed
    during block execution; ControlFlow is checked after every statement. }
  TRTInterpreter = class(TCore_Object_Intermediate)
  private
    FCollect: TCore_ObjectList;
    FStaticStores: TCore_ObjectList;
    FFrames: TCore_ObjectList;
    FLastError: TP_String;
    FErrorFlag: Boolean;
    FRngState: UInt64;
    FOnDebug: TZPSDebugHook;
    FOnExecuteScriptBody: TZPSScriptBodyExecutor;
    { Number of try statements currently protecting the running code. Fail()
      turns into a catchable exception only when this is non-zero, so scripts
      without try keep the original soft-error behaviour exactly. }
    FTryDepth: Integer;
    { Non-owning stack of payloads for handlers that are currently executing.
      Entries are owned by the EScriptException instances on the host stack. }
    FExceptionStack: TCore_ObjectList;
    { Source offset of the statement being executed. Used as the exception
      position when no debug hook is installed (frames only track statements
      while a hook is present). }
    FStatementPos: Integer;
    { Non-owning stack of `with` context values, innermost last. Used by name
      resolution so that fields, properties and methods of the active contexts
      take precedence over locals, exactly like Delphi scoping. }
    FWithStack: TCore_ObjectList;
    { Base index of the current invocation inside FWithStack. A `with` is
      lexical, so a callee must not see the caller's contexts: every method
      entry records the current depth and lookup only scans above it. }
    FWithBases: array of Integer;
    FWithBaseCount: Integer;
    function EngineRandomBits: UInt64;
    function EngineRandom: Double;
    function EngineRandomRange(AMax: Int64): Int64;
    procedure EngineRandomize;
    function GetFrameCount: Integer;
    procedure CollectVarProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure CollectConstProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure InitVarList(VarList: TVarDeclList; Scope: TRTScope);
    procedure InitConstList(ConstList: TConstDeclList; Scope: TRTScope);
    function CompareValues(A, B: TRTValue): Integer;
    function FindStaticStore(AClass: TTypeClassDecl; ACreate: Boolean): TZPSClassVarStore;
    function FindStaticFieldRef(AClass: TTypeClassDecl; const AName: TP_String; ACreate: Boolean): TRTValue;
    procedure NotifyDebug(AFrame: TZPSDebugFrame; AEvent: TZPSDebugEvent);
    function PushFrame(const AName: TP_String; AMethodDecl: TMethodDecl;
      AClassMethod: TClassMethod; AScope: TRTScope; ASelf: TRTValue;
      AClassDecl: TTypeClassDecl): TZPSDebugFrame;
    procedure PopFrame(AFrame: TZPSDebugFrame);
  public
    Engine: TParsingEngine;
    GlobalScope: TRTScope;
    CurrentScope: TRTScope;
    OnOutput: TRTOutputProc;
    OnOutputMethod: TRTOutputMethod;
    HostCall: TRTHostCallProc;
    CurrentSelf: TRTValue;
    CurrentClass: TTypeClassDecl;
    CurrentMethodName: TP_String;
    ControlFlow: TRTControlFlow;
    MaxSteps: Integer;
    MaxCallDepth: Integer;
    StepCount: Int64;
    AbortRequested: Boolean;

    constructor Create(AEngine: TParsingEngine);
    destructor Destroy; override;

    property Frames: TCore_ObjectList read FFrames;
    property FrameCount: Integer read GetFrameCount;
    function GetFrame(AIndex: Integer): TZPSDebugFrame;
    function CurrentFrame: TZPSDebugFrame;
    property OnDebug: TZPSDebugHook read FOnDebug write FOnDebug;
    property OnExecuteScriptBody: TZPSScriptBodyExecutor
      read FOnExecuteScriptBody write FOnExecuteScriptBody;

    { Execution lifecycle used by both the tree walker and the bytecode VM.
      BeginExecution resets error/step/abort state; EndExecution publishes
      LastError and emits deFinished exactly once for a top-level run. }
    procedure BeginExecution;
    procedure EndExecution;
    { VM publishes a source offset and raises the same statement event used by
      the AST interpreter. Call only at statement boundaries, otherwise StepInto
      would stop inside one source line. }
    procedure MarkExecution(APos: Integer);
    procedure NotifyDebugEvent(AEvent: TZPSDebugEvent);

    procedure InitGlobals;
    { Shared comparison kernel used by the AST evaluator and the bytecode VM.
      Keeping one implementation prevents the two backends from drifting on
      Int64, string and object comparison semantics. }
    function CompareRuntimeValues(A, B: TRTValue): Integer;
    { Pascal does not compare Boolean with Integer or String with a number.
      The evaluator uses this before ordering so mixed categories fail closed
      instead of silently coercing through Variant. }
    function ValuesComparable(A, B: TRTValue): Boolean;
    function FindMethod(const AName: TP_String): TMethodDecl;
    function CallMethod(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
    function CollectParams(md: TMethodDecl): TCore_ObjectList;
    { Pascal requires every formal parameter without a default value to
      receive an actual argument. Open array parameters consume the rest of
      the list and may be empty, so they cap the maximum only when they are
      not present. }
    procedure CheckParamCount(params: TCore_ObjectList; Args: TCore_ObjectList;
      const AName: string);
    function InvokeScriptMethod(md: TMethodDecl; Args: TCore_ObjectList;
      AArgRefs: TCore_ObjectList = nil): TRTValue;
    { Assign `Exit(value)` through the function result's declared type so an
      incompatible value fails at runtime instead of silently changing Result's
      type. }
    procedure SetExitResult(ATarget, AValue: TRTValue);
    { Build the value for an omitted parameter: use the declared default when
      it is a real constant, otherwise the type zero value. The default goes
      through the same type check as an actual argument. }
    function ParameterDefaultValue(d: TVarDecl): TRTValue;
    function FindClassMemberOf(AClass: TTypeClassDecl; const AName: TP_String): TClassMember;
    function FindClassMethodOf(AClass: TTypeClassDecl; const AName: TP_String): TClassMethod;
    function FindConstructorOf(AClass: TTypeClassDecl; AArgCount: Integer = -1): TClassMethod;
    function GetObjectFieldValue(ABase: TRTValue; const AName: TP_String; CreateMissing: Boolean): TRTValue;
    function GetObjectPropertyValue(ABase: TRTValue; AProp: TClassMemberProperty): TRTValue;
    function SetObjectPropertyValue(ABase: TRTValue; AProp: TClassMemberProperty; AValue: TRTValue): Boolean;
    function GetStaticPropertyValue(AClass: TTypeClassDecl; AProp: TClassMemberProperty): TRTValue;
    function SetStaticPropertyValue(AClass: TTypeClassDecl; AProp: TClassMemberProperty; AValue: TRTValue): Boolean;
    function CreateScriptObject(AClass: TTypeClassDecl): TRTValue;
    function ConstructScriptObject(AClass: TTypeClassDecl; Args: TCore_ObjectList): TRTValue;
    function CreateHostObject(AClass: TTypeClassDecl; Args: TCore_ObjectList): TRTValue;
    function InvokeHostMethod(AClass: TTypeClassDecl; AInstance: TObject; const AName: TP_String; Args: TCore_ObjectList): TRTValue;
    function WrapHostObject(AObject: TObject): TRTValue;
    function FindHostClassForObject(AObject: TObject): TTypeClassDecl;
    function RTValueToNative(AValue: TRTValue; AKind: TZPSValueKind): TZPSValue;
    function NativeValueToRT(const AValue: TZPSValue; AKind: TZPSValueKind): TRTValue;
    function NativeArgsFromRT(Args: TCore_ObjectList; AInfo: TZPSHostMethodInfo): TZPSArgs; overload;
    function NativeArgsFromRT(Args: TCore_ObjectList; const AKinds: array of TZPSValueKind): TZPSArgs; overload;
    function GetHostProperty(AClass: TTypeClassDecl; AInstance: TObject; const AName: TP_String; AIndex: Integer; HasIndex: Boolean): TRTValue;
    function SetHostProperty(AClass: TTypeClassDecl; AInstance: TObject; const AName: TP_String; AIndex: Integer; HasIndex: Boolean; AValue: TRTValue): Boolean;
    function InvokeClassMethod(meth: TClassMethod; Args: TCore_ObjectList;
      ASelf: TRTValue; AClassContext: TTypeClassDecl = nil;
      AArgRefs: TCore_ObjectList = nil): TRTValue;
    function FindBaseClassMethod(AClass: TTypeClassDecl; const AName: TP_String): TClassMethod;
    function InvokeInherited(const AMethodName: TP_String; AArgExprs: TCore_ObjectList;
      out AValue: TRTValue): Boolean;
    function ExecuteInherited(stmt: TInheritedStatement): Boolean;
    function FindRecordMethod(ARecord: TTypeRecordDecl; const AName: TP_String): TClassMethod;
    function InvokeRecordMethod(meth: TClassMethod; ARecord: TRTValue; Args: TCore_ObjectList): TRTValue;
    function CollectClassParams(meth: TClassMethod): TCore_ObjectList;
    procedure InitClassFields(AClass: TTypeClassDecl; AObject: TRTScriptObject);
    function CreateDefaultValue(AType: TTypeDecl): TRTValue;
    function ResolveTypeDecl(AType: TTypeDecl): TTypeDecl;
    function FindEnumValue(const AName: TP_String; out AType: TTypeEnumDecl;
      out AValue: Int64): Boolean;
    function TypeDeclName(AType: TTypeDecl): string;
    function IsIntegerVariant(const AValue: Variant): Boolean;
    function IsFloatVariant(const AValue: Variant): Boolean;
    function IsClassAssignable(AClass, ABase: TTypeClassDecl): Boolean;
    function ArrayTypesCompatible(AType, BType: TTypeDecl): Boolean;
    function CanAssignValue(ATarget: TRTValue; ASource: TRTValue): Boolean;
    function CreateCheckedValue(AType: TTypeDecl; ASource: TRTValue; const AContext: string): TRTValue;
    function CoerceValue(AType: TTypeDecl; ASource: TRTValue; out AValue: Variant): Boolean;
    procedure ApplyInitialValue(ATarget: TRTValue; const AValue: Variant; const AContext: string);
    function ResolveRef(expr: TExpression): TRTValue;
    { Returns the assignable storage behind an argument expression, or nil
      when the argument is a temporary. Class/record/free methods use this to
      implement Pascal var/out copy-back from one shared mechanism. }
    function ResolveArgumentRef(AExpr: TExpression): TRTValue;
    function MatchCaseValue(ASelector: TRTValue; AExpr: TExpression): Boolean;
    function FindLocalStorage(const AName: TP_String): TRTValue;
    { --- `with` context support --------------------------------------------
      FindWithMember scans the context stack from innermost to outermost and
      reports how the name is bound. Only one binding can win, and callers
      translate the kind into read/write/call behaviour. }
    function FindWithMember(const AName: TP_String; out AContext: TRTValue;
      out AStorage: TRTValue; out AProperty: TClassMemberProperty;
      out AMember: TClassMember): TWithMatchKind;
    function GetRecordFieldStorage(ABase: TRTValue; const AName: TP_String): TRTValue;
    function InvokeWithMemberCall(const AName: TP_String; Args: TCore_ObjectList;
      AArgRefs: TCore_ObjectList; out AValue: TRTValue): Boolean;
    function ReadWithMember(const AName: TP_String; out AValue: TRTValue): Boolean;
    function AssignToWithMember(const AName: TP_String; AValue: TRTValue): Boolean;
    { Executes `with <Context> do <Body>`: push the context, run, always pop. }
    function ExecuteWith(stmt: TWithStatement): Boolean;
    { Marks the start of a new invocation so caller contexts stop being visible,
      and restores the previous base on exit (dropping anything left behind). }
    procedure PushWithBase;
    procedure PopWithBase;
    function CurrentWithBase: Integer;
    procedure Fail(const AMsg: string);
    { Soft failure that never becomes a script exception. Used by engine guards
      (step limit, abort) that a script must not be able to swallow. }
    procedure FailUncatchable(const AMsg: string);
    { Payload of the exception handler currently running, or nil outside one. }
    function CurrentException: TZScriptException;
    function ExceptionFromNative(E: Exception): TZScriptException;
    function PayloadFromValue(AValue: TRTValue): TZScriptException;
    function BuildExceptionValue(const AClassName, AMessage: TP_String;
      APosition: Integer): TRTValue;
    function ExecuteTry(stmt: TTryStatement): Boolean;
    procedure ExecuteRaise(stmt: TRaiseStatement);
    function HandleException(AStmt: TTryStatement; E: Exception): Boolean;
    function ExecuteMethod(md: TMethodDecl): Boolean;
    function ExecuteBlock(stmt: TStatement): Boolean;
    function ExecuteStatement(stmt: TStatement): Boolean;
    procedure ExecuteForIn(const stmt: TForInStatement);
    function Eval(expr: TExpression): TRTValue;
    procedure AssignTo(target: TExpression; AValue: TRTValue);
    function Lookup(const AName: TP_String): TRTValue;
    { FPC/Delphi permit omitting parentheses when every formal parameter has a
      default value. An open array still needs one actual argument. }
    function CanCallWithoutArgs(md: TMethodDecl): Boolean;
    { Identifier resolution shared by the AST evaluator and the bytecode VM.
      It includes self fields, class statics, globals, constants/enums,
      parameterless script functions, builtins and type names. }
    function LoadIdentifier(const AName: TP_String): TRTValue;
    function InvokeBuiltin(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
    procedure ResizeDynamicArray(ATarget: TRTValue; ANewLength: Integer);
    procedure ResizeDynamicArrayDims(ATarget: TRTValue; const ADims: array of Int64;
      ADimIndex: Integer);

    property LastError: TP_String read FLastError;
  end;

implementation

function ZPSIsBoolValue(const AValue: Variant): Boolean;
begin
  Result := (not VarIsNull(AValue)) and (not VarIsEmpty(AValue)) and
    ((VarType(AValue) and varTypeMask) = varBoolean);
end;

function ZPSIsSetValue(const AValue: TRTValue): Boolean;
begin
  Result := (AValue <> nil) and AValue.IsSetValue;
end;

constructor TRTScriptObject.Create(AClass: TTypeClassDecl);
begin
  inherited Create;
  ClassDecl := AClass;
  Fields := THashObjectList.Create(True);
end;

destructor TRTScriptObject.Destroy;
begin
  if Fields <> nil then
      DisposeObject(Fields);
  Fields := nil;
  inherited Destroy;
end;

function TRTScriptObject.GetField(const AName: TP_String): TRTValue;
begin
  Result := nil;
  if Fields = nil then
      Exit;
  Result := TRTValue(Fields[AName.Text]);
end;

procedure TRTScriptObject.SetField(const AName: TP_String; AValue: TRTValue);
begin
  if Fields = nil then
      Exit;
  Fields[AName.Text] := AValue;
end;

constructor TRTObjectRef.Create(AInstance: TObject; AClass: TTypeClassDecl; AOwns: Boolean);
begin
  inherited Create;
  Instance := AInstance;
  ClassDecl := AClass;
  RefCount := 1;
  OwnsInstance := AOwns;
  Freed := False;
end;

procedure TRTObjectRef.AddRef;
begin
  if not Freed then
      Inc(RefCount);
end;

procedure TRTObjectRef.Release;
var
  AInstance: TObject;
begin
  if RefCount <= 0 then
      Exit;
  Dec(RefCount);
  if RefCount > 0 then
      Exit;
  if not Freed then
    begin
      Freed := True;
      AInstance := Instance;
      Instance := nil;
      if OwnsInstance and (AInstance <> nil) then
          AInstance.Free;
    end;
  DisposeObject(Self);
end;

procedure TRTObjectRef.DestroyInstance;
var
  AInstance: TObject;
begin
  if Freed then
      Exit;
  Freed := True;
  AInstance := Instance;
  Instance := nil;
  if OwnsInstance and (AInstance <> nil) then
      AInstance.Free;
end;

constructor TZPSClassVarStore.Create(AClass: TTypeClassDecl);
begin
  inherited Create;
  ClassDecl := AClass;
  Fields := THashObjectList.Create(True);
end;

destructor TZPSClassVarStore.Destroy;
begin
  DisposeObject(Fields);
  inherited Destroy;
end;

constructor TRTValue.Create;
begin
  inherited Create;
  Value := Null;
  Fields := nil;
  Items := nil;
  CtorItems := nil;
  TypeRef := nil;
  DeclaredType := nil;
  ObjectRef := nil;
  ArrayLow := 0;
  ArrayHigh := -1;
  IsSetValue := False;
  FCloneTarget := nil;
end;

constructor TRTValue.Create(const AValue: Variant);
begin
  Create;
  Value := AValue;
end;

destructor TRTValue.Destroy;
begin
  Value := Null;
  if ObjectRef <> nil then
    begin
      ObjectRef.Release;
      ObjectRef := nil;
    end;
  if Fields <> nil then
      DisposeObject(Fields);
  if Items <> nil then
      DisposeObject(Items);
  if CtorItems <> nil then
      DisposeObject(CtorItems);
  inherited Destroy;
end;

procedure TRTValue.CloneFieldProc(const Name_: PSystemString; Obj_: TCore_Object);
var
  v: TRTValue;
begin
  if FCloneTarget = nil then
      Exit;
  if (Obj_ <> nil) and (Obj_ is TRTValue) then
      v := TRTValue(Obj_).Clone
  else
      v := TRTValue.Create(Null);
  FCloneTarget.Fields[Name_^] := v;
end;

function TRTValue.Clone: TRTValue;
var
  i: Integer;
  v: TRTValue;
begin
  { Object handles are shared by design; arrays and nested fields are deep
    copied so assignment semantics never alias script-owned storage. }
  if ObjectRef <> nil then
    begin
      Result := TRTValue.Create(Null);
      Result.TypeRef := TypeRef;
      Result.DeclaredType := DeclaredType;
      Result.ObjectRef := ObjectRef;
      ObjectRef.AddRef;
      Exit;
    end;
  Result := TRTValue.Create(Value);
  Result.TypeRef := TypeRef;
  Result.DeclaredType := DeclaredType;
  Result.ArrayLow := ArrayLow;
  Result.ArrayHigh := ArrayHigh;
  Result.IsSetValue := IsSetValue;
  if Fields <> nil then
    begin
      Result.EnsureFields;
      FCloneTarget := Result;
      try
        Fields.ProgressM(CloneFieldProc);
      finally
        FCloneTarget := nil;
      end;
    end;
  if Items <> nil then
    begin
      Result.Items := TCore_ObjectList.Create(True);
      for i := 0 to Items.Count - 1 do
        begin
          v := TRTValue(Items[i]);
          if v <> nil then
              Result.Items.Add(v.Clone)
          else
              Result.Items.Add(TRTValue.Create(Null));
        end;
    end;
end;

procedure TRTValue.AssignFrom(ASource: TRTValue);
var
  i: Integer;
  v: TRTValue;
begin
  { Assignment replaces payload in place. ObjectRef is ref-counted, while
    fields/items are rebuilt so the target owns independent nested values. }
  if ASource = nil then
      Exit;
  if (ObjectRef <> nil) or (ASource.ObjectRef <> nil) then
    begin
      if ObjectRef <> ASource.ObjectRef then
        begin
          if ObjectRef <> nil then
              ObjectRef.Release;
          ObjectRef := ASource.ObjectRef;
          if ObjectRef <> nil then
              ObjectRef.AddRef;
        end;
      Value := Null;
      if DeclaredType = nil then
        begin
          DeclaredType := ASource.DeclaredType;
          if ASource.TypeRef <> nil then
              TypeRef := ASource.TypeRef;
        end;
      if Fields <> nil then
        begin
          Fields.Clear;
          DisposeObject(Fields);
          Fields := nil;
        end;
      if Items <> nil then
        begin
          Items.Clear;
          DisposeObject(Items);
          Items := nil;
        end;
      Exit;
    end;
  Value := ASource.Value;
  IsSetValue := ASource.IsSetValue;
  if DeclaredType = nil then
    begin
      DeclaredType := ASource.DeclaredType;
      if ASource.TypeRef <> nil then
          TypeRef := ASource.TypeRef;
    end;
  ArrayLow := ASource.ArrayLow;
  ArrayHigh := ASource.ArrayHigh;
  if Fields <> nil then
    begin
      Fields.Clear;
      DisposeObject(Fields);
      Fields := nil;
    end;
  if ASource.Fields <> nil then
    begin
      EnsureFields;
      FCloneTarget := Self;
      try
        ASource.Fields.ProgressM(CloneFieldProc);
      finally
        FCloneTarget := nil;
      end;
    end;
  if Items <> nil then
    begin
      Items.Clear;
      DisposeObject(Items);
      Items := nil;
    end;
  if ASource.Items <> nil then
    begin
      Items := TCore_ObjectList.Create(True);
      for i := 0 to ASource.Items.Count - 1 do
        begin
          v := TRTValue(ASource.Items[i]);
          if v <> nil then
              Items.Add(v.Clone)
          else
              Items.Add(TRTValue.Create(Null));
        end;
    end;
end;

function TRTValue.EnsureFields: THashObjectList;
begin
  if Fields = nil then
      Fields := THashObjectList.Create(True);
  Result := Fields;
end;

function TRTValue.GetField(const AName: TP_String): TRTValue;
begin
  Result := nil;
  if Fields = nil then
      Exit;
  Result := TRTValue(Fields[AName.Text]);
end;

function TRTValue.GetItem(AIndex: Integer): TRTValue;
begin
  Result := nil;
  if (Items = nil) or (AIndex < 0) or (AIndex >= Items.Count) then
      Exit;
  Result := TRTValue(Items[AIndex]);
end;

function ZPSIsArrayValue(V: TRTValue): Boolean;
{ An uninitialized dynamic array has no Items list (High = -1), but it still
  carries a TTypeArrayDecl in DeclaredType. Treat it as an empty array instead
  of letting open-array and for-in paths mistake it for a scalar/null. }
begin
  Result := False;
  if V = nil then
      Exit;
  if V.Items <> nil then
      Exit(True);
  Result := (V.DeclaredType <> nil) and (V.DeclaredType is TTypeArrayDecl);
end;

function TRTValue.AsInt: Int64;
begin
  if VarIsNull(Value) or VarIsEmpty(Value) then
      Result := 0
  else if VarIsStr(Value) then
      Result := StrToInt64Def(VarToStr(Value), 0)
  else
      Result := Value;
end;

function TRTValue.AsFloat: Double;
begin
  if VarIsNull(Value) or VarIsEmpty(Value) then
      Result := 0
  else if VarIsStr(Value) then
      Result := StrToFloatDef(VarToStr(Value), 0)
  else
      Result := Value;
end;

function TRTValue.AsBool: Boolean;
begin
  if VarIsNull(Value) or VarIsEmpty(Value) then
      Result := False
  else if VarIsStr(Value) then
      Result := SameText(VarToStr(Value), 'True')
  else
      Result := Value;
end;

function TRTValue.AsString: TP_String;
begin
  Result := TP_String(VarToStr(Value));
end;

function TRTValue.IsObject: Boolean;
begin
  Result := (ObjectRef <> nil) and (not ObjectRef.Freed) and (ObjectRef.Instance <> nil);
end;

function TRTValue.AsObject: TObject;
begin
  if IsObject then
      Result := ObjectRef.Instance
  else
      Result := nil;
end;

constructor TRTScope.Create(AParent: TRTScope);
begin
  inherited Create;
  Parent := AParent;
  FValues := THashObjectList.Create(True);
  FAliases := THashObjectList.Create(False);
end;

destructor TRTScope.Destroy;
begin
  DisposeObject(FAliases);
  DisposeObject(FValues);
  inherited Destroy;
end;

function TRTScope.Get(const AName: TP_String): TRTValue;
begin
  Result := TRTValue(FValues[AName.Text]);
  if Result = nil then
      Result := TRTValue(FAliases[AName.Text]);
  if (Result = nil) and (Parent <> nil) then
      Result := Parent.Get(AName);
end;

procedure TRTScope.SetAlias(const AName: TP_String; ATarget: TRTValue);
begin
  if ATarget = nil then
      Exit;
  FAliases[AName.Text] := ATarget;
end;

procedure TRTScope.SetValue(const AName: TP_String; AValue: TRTValue);
begin
  FValues[AName.Text] := AValue;
end;

function TRTScope.Exists(const AName: TP_String): Boolean;
begin
  Result := (FValues[AName.Text] <> nil) or (FAliases[AName.Text] <> nil);
  if (not Result) and (Parent <> nil) then
      Result := Parent.Exists(AName);
end;

function RTValueToZPS(const AValue: TRTValue): TZPSValue;
begin
  Result.Kind := zvVoid;
  Result.IntValue := 0;
  Result.FloatValue := 0;
  Result.BoolValue := False;
  Result.StrValue := '';
  Result.ObjValue := nil;
  Result.VariantValue := Null;
  if AValue = nil then
      Exit;
  if AValue.ObjectRef <> nil then
    begin
      Result.Kind := zvObject;
      Result.ObjValue := AValue.ObjectRef;
      Exit;
    end;
  if VarIsNull(AValue.Value) or VarIsEmpty(AValue.Value) then
      Exit;
  if VarIsStr(AValue.Value) then
    begin
      Result.Kind := zvString;
      Result.StrValue := AValue.Value;
      Exit;
    end;
  if VarType(AValue.Value) = varBoolean then
    begin
      Result.Kind := zvBoolean;
      Result.BoolValue := AValue.Value;
      Exit;
    end;
  if VarType(AValue.Value) in [varSmallint, varInteger, varShortInt, varByte,
    varWord, varLongWord, varInt64, varUInt64] then
    begin
      Result.Kind := zvInteger;
      Result.IntValue := AValue.Value;
      Exit;
    end;
  if VarType(AValue.Value) in [varSingle, varDouble, varCurrency, varDate] then
    begin
      Result.Kind := zvFloat;
      Result.FloatValue := AValue.Value;
      Exit;
    end;
  Result.Kind := zvVariant;
  Result.VariantValue := AValue.Value;
end;

function ZPSValueToRT(const AValue: TZPSValue): TRTValue;
begin
  case AValue.Kind of
    zvInteger: Result := TRTValue.Create(AValue.IntValue);
    zvFloat: Result := TRTValue.Create(AValue.FloatValue);
    zvBoolean: Result := TRTValue.Create(AValue.BoolValue);
    zvString: Result := TRTValue.Create(AValue.StrValue);
    zvVariant: Result := TRTValue.Create(AValue.VariantValue);
  else
    Result := TRTValue.Create(Null);
  end;
end;

constructor TZPSRecordRef.Create(AValue: TRTValue);
begin
  inherited Create;
  Value := AValue;
end;

function TZPSRecordRef.GetFieldValue(const AName: string): TZPSValue;
var
  v: TRTValue;
begin
  if Value = nil then
      Exit(RTValueToZPS(nil));
  v := Value.GetField(AName);
  Result := RTValueToZPS(v);
end;

procedure TZPSRecordRef.SetFieldValue(const AName: string; const AValue: TZPSValue);
var
  v: TRTValue;
begin
  if Value = nil then
      Exit;
  v := Value.GetField(AName);
  if v = nil then
    begin
      v := ZPSValueToRT(AValue);
      Value.Fields.Add(AName, v);
      Exit;
    end;
  case AValue.Kind of
    zvInteger: v.Value := AValue.IntValue;
    zvFloat: v.Value := AValue.FloatValue;
    zvBoolean: v.Value := AValue.BoolValue;
    zvString: v.Value := AValue.StrValue;
    zvVariant: v.Value := AValue.VariantValue;
  end;
end;

function TZPSRecordRef.GetInt(const AName: string): Int64;
var
  v: TZPSValue;
begin
  v := GetFieldValue(AName);
  if v.Kind = zvInteger then
      Result := v.IntValue
  else if v.Kind = zvFloat then
      Result := Trunc(v.FloatValue)
  else
      Result := 0;
end;

function TZPSRecordRef.GetStr(const AName: string): string;
var
  v: TZPSValue;
begin
  v := GetFieldValue(AName);
  if v.Kind = zvString then
      Result := v.StrValue
  else
      Result := '';
end;

procedure TZPSRecordRef.SetInt(const AName: string; AValue: Int64);
var
  v: TZPSValue;
begin
  v.Kind := zvInteger;
  v.IntValue := AValue;
  SetFieldValue(AName, v);
end;

procedure TZPSRecordRef.SetStr(const AName: string; const AValue: string);
var
  v: TZPSValue;
begin
  v.Kind := zvString;
  v.StrValue := AValue;
  SetFieldValue(AName, v);
end;

function TRTInterpreter.EngineRandomBits: UInt64;
begin
  { xorshift64: small, fast and completely per-interpreter. It must not use
    the RTL global RandSeed, otherwise concurrent engines interfere. }
  FRngState := FRngState xor (FRngState shl 13);
  FRngState := FRngState xor (FRngState shr 7);
  FRngState := FRngState xor (FRngState shl 17);
  Result := FRngState;
end;

function TRTInterpreter.EngineRandom: Double;
begin
  Result := Double(EngineRandomBits shr 11) * (1.0 / 9007199254740992.0);
end;

function TRTInterpreter.EngineRandomRange(AMax: Int64): Int64;
var
  bits: UInt64;
begin
  if AMax <= 0 then
      Exit(0);
  bits := EngineRandomBits;
  Result := Int64(bits mod UInt64(AMax));
end;

procedure TRTInterpreter.EngineRandomize;
var
  ts: TTimeStamp;
begin
  ts := DateTimeToTimeStamp(Now);
  FRngState := UInt64(ts.Time) xor
    (UInt64(TThread.CurrentThread.ThreadID) shl 32) xor
    UInt64($9E3779B97F4A7C15);
  if FRngState = 0 then
      FRngState := 1;
end;

constructor TRTInterpreter.Create(AEngine: TParsingEngine);
begin
  inherited Create;
  Engine := AEngine;
  GlobalScope := TRTScope.Create(nil);
  CurrentScope := GlobalScope;
  OnOutput := nil;
  OnOutputMethod := nil;
  HostCall := nil;
  CurrentSelf := nil;
  CurrentClass := nil;
  CurrentMethodName := '';
  ControlFlow := cfNone;
  MaxSteps := 0;
  { Delphi Win32 reserves less host stack than the FPC runner; 512 script
    frames can overflow the process stack before the guard fires. 200 leaves
    room for expression evaluation while still rejecting runaway recursion. }
  MaxCallDepth := 200;
  StepCount := 0;
  FLastError := '';
  FCollect := TCore_ObjectList.Create(False);
  FStaticStores := TCore_ObjectList.Create(True);
  FFrames := TCore_ObjectList.Create(True);
  FOnDebug := nil;
  FOnExecuteScriptBody := nil;
  FTryDepth := 0;
  FExceptionStack := TCore_ObjectList.Create(False);
  FStatementPos := 0;
  FWithStack := TCore_ObjectList.Create(False);
  AbortRequested := False;
  EngineRandomize;
  InitGlobals;
end;

destructor TRTInterpreter.Destroy;
begin
  if CurrentScope <> GlobalScope then
      DisposeObject(CurrentScope);
  DisposeObject(FFrames);
  DisposeObject(FStaticStores);
  DisposeObject(FCollect);
  DisposeObject(FExceptionStack);
  DisposeObject(FWithStack);
  DisposeObject(GlobalScope);
  inherited Destroy;
end;

constructor TZPSDebugFrame.Create(const AName: TP_String;
  AMethodDecl: TMethodDecl; AClassMethod: TClassMethod; AScope: TRTScope;
  ASelf: TRTValue; AClassDecl: TTypeClassDecl);
begin
  inherited Create;
  FName := AName;
  FMethodDecl := AMethodDecl;
  FClassMethod := AClassMethod;
  FScope := AScope;
  FSelfValue := ASelf;
  FClassDecl := AClassDecl;
  FStatement := nil;
  FDebugPos := -1;
end;

function TZPSDebugFrame.CurrentPos: Integer;
begin
  if FStatement <> nil then
      Result := FStatement.bPos
  else
      Result := FDebugPos;
end;

function TRTInterpreter.GetFrameCount: Integer;
begin
  Result := FFrames.Count;
end;

function TRTInterpreter.GetFrame(AIndex: Integer): TZPSDebugFrame;
begin
  if (AIndex >= 0) and (AIndex < FFrames.Count) then
      Result := TZPSDebugFrame(FFrames[AIndex])
  else
      Result := nil;
end;

function TRTInterpreter.CurrentFrame: TZPSDebugFrame;
begin
  Result := GetFrame(FFrames.Count - 1);
end;

procedure TRTInterpreter.NotifyDebug(AFrame: TZPSDebugFrame;
  AEvent: TZPSDebugEvent);
begin
  if Assigned(FOnDebug) then
      FOnDebug(Self, AFrame, AEvent);
end;

procedure TRTInterpreter.BeginExecution;
begin
  StepCount := 0;
  FLastError := '';
  FErrorFlag := False;
  AbortRequested := False;
  ControlFlow := cfNone;
  { Defensive reset: a previous run may have been torn down in the middle of a
    pending raise, and a stale try depth would make the next run catchable. }
  FTryDepth := 0;
  FStatementPos := 0;
  if FExceptionStack <> nil then
      FExceptionStack.Clear;
  { Same reasoning for `with`: an aborted run must not leak contexts into the
    next one. }
  if FWithStack <> nil then
      FWithStack.Clear;
  FWithBaseCount := 0;
  SetLength(FWithBases, 0);
end;

procedure TRTInterpreter.EndExecution;
begin
  if Assigned(FOnDebug) then
      NotifyDebug(nil, deFinished);
end;

procedure TRTInterpreter.MarkExecution(APos: Integer);
var
  frame: TZPSDebugFrame;
begin
  frame := CurrentFrame;
  if frame = nil then
      Exit;
  frame.DebugPos := APos;
  if Assigned(FOnDebug) then
      NotifyDebug(frame, deStatement);
end;

procedure TRTInterpreter.NotifyDebugEvent(AEvent: TZPSDebugEvent);
begin
  NotifyDebug(CurrentFrame, AEvent);
end;

function TRTInterpreter.PushFrame(const AName: TP_String;
  AMethodDecl: TMethodDecl; AClassMethod: TClassMethod; AScope: TRTScope;
  ASelf: TRTValue; AClassDecl: TTypeClassDecl): TZPSDebugFrame;
begin
  Result := TZPSDebugFrame.Create(AName, AMethodDecl, AClassMethod,
    AScope, ASelf, AClassDecl);
  FFrames.Add(Result);
  NotifyDebug(Result, deFrameEnter);
end;

procedure TRTInterpreter.PopFrame(AFrame: TZPSDebugFrame);
begin
  if AFrame = nil then
      Exit;
  NotifyDebug(AFrame, deFrameLeave);
  if (FFrames.Count > 0) and (FFrames[FFrames.Count - 1] = AFrame) then
      FFrames.Delete(FFrames.Count - 1)
  else
      FFrames.Remove(AFrame);
end;

procedure TRTInterpreter.CollectVarProc(const Name_: PSystemString; Obj_: TCore_Object);begin
  if (Obj_ <> nil) and (Obj_ is TVarDecl) then
      FCollect.Add(Obj_);
end;

procedure TRTInterpreter.InitVarList(VarList: TVarDeclList; Scope: TRTScope);
var
  i: Integer;
  oldCollect, newCollect: TCore_ObjectList;
  d: TVarDecl;
  v: TRTValue;
begin
  if (VarList = nil) or (Scope = nil) then
      Exit;
  oldCollect := FCollect;
  newCollect := TCore_ObjectList.Create(False);
  FCollect := newCollect;
  try
    VarList.FList.ProgressM(CollectVarProc);
    { First pass creates ordinary storage. Absolute aliases need every target
      to exist first, because "absolute" may be written after the target or the
      declaration order inside a var block is not guaranteed by the hash list. }
    for i := 0 to newCollect.Count - 1 do
      begin
        d := TVarDecl(newCollect[i]);
        if d.AbsoluteTarget.Text <> '' then
            Continue;
        v := CreateDefaultValue(d.ValueType);
        if (not VarIsNull(d.InitValue)) and (not VarIsEmpty(d.InitValue)) then
            ApplyInitialValue(v, d.InitValue, 'var ' + d.Name.Text);
        Scope.SetValue(d.Name, v);
      end;
    for i := 0 to newCollect.Count - 1 do
      begin
        d := TVarDecl(newCollect[i]);
        if d.AbsoluteTarget.Text = '' then
            Continue;
        v := Scope.Get(d.AbsoluteTarget);
        if v = nil then
          begin
            Fail('absolute target not found: ' + d.AbsoluteTarget.Text);
            Break;
          end;
        Scope.SetAlias(d.Name, v);
      end;
  finally
    FCollect := oldCollect;
    DisposeObject(newCollect);
  end;
end;

procedure TRTInterpreter.CollectConstProc(const Name_: PSystemString; Obj_: TCore_Object);
begin
  if FCollect <> nil then
      FCollect.Add(Obj_);
end;

procedure TRTInterpreter.InitConstList(ConstList: TConstDeclList; Scope: TRTScope);
var
  i: Integer;
  oldCollect, newCollect: TCore_ObjectList;
  c: TConstDecl;
  v: TRTValue;
begin
  if (ConstList = nil) or (ConstList.FList = nil) or (Scope = nil) then
      Exit;
  oldCollect := FCollect;
  newCollect := TCore_ObjectList.Create(False);
  FCollect := newCollect;
  try
    ConstList.FList.ProgressM(CollectConstProc);
    for i := 0 to newCollect.Count - 1 do
      begin
        c := TConstDecl(newCollect[i]);
        v := TRTValue.Create(c.Value);
        v.TypeRef := c.ValueType;
        v.DeclaredType := c.ValueType;
        Scope.SetValue(c.Name, v);
      end;
  finally
    FCollect := oldCollect;
    DisposeObject(newCollect);
  end;
end;

procedure TRTInterpreter.InitGlobals;
begin
  { Interface and implementation globals share one scope; later declarations
    intentionally overwrite earlier entries, matching Pascal shadowing rules. }
  if (Engine = nil) or (Engine.CodeStruct = nil) then
      Exit;
  InitVarList(Engine.CodeStruct.Header.VarContainer.VarList, GlobalScope);
  InitVarList(Engine.CodeStruct.Imp.VarContainer.VarList, GlobalScope);
end;

function TRTInterpreter.FindClassMemberOf(AClass: TTypeClassDecl; const AName: TP_String): TClassMember;
var
  cd: TTypeClassDecl;
begin
  Result := nil;
  cd := AClass;
  while cd <> nil do
    begin
      Result := cd.Member[AName];
      if Result <> nil then
          Exit;
      cd := cd.InheritedDecl;
    end;
end;

function TRTInterpreter.FindStaticStore(AClass: TTypeClassDecl; ACreate: Boolean): TZPSClassVarStore;
var
  i: Integer;
  store: TZPSClassVarStore;
begin
  Result := nil;
  if AClass = nil then
      Exit;
  if FStaticStores <> nil then
    for i := 0 to FStaticStores.Count - 1 do
      begin
        store := TZPSClassVarStore(FStaticStores[i]);
        if store.ClassDecl = AClass then
            Exit(store);
      end;
  if not ACreate then
      Exit;
  Result := TZPSClassVarStore.Create(AClass);
  if FStaticStores = nil then
      FStaticStores := TCore_ObjectList.Create(True);
  FStaticStores.Add(Result);
end;

function TRTInterpreter.FindStaticFieldRef(AClass: TTypeClassDecl;
  const AName: TP_String; ACreate: Boolean): TRTValue;
var
  cd: TTypeClassDecl;
  member: TClassMember;
  field: TClassMemberField;
  store: TZPSClassVarStore;
begin
  Result := nil;
  cd := AClass;
  while cd <> nil do
    begin
      member := cd.Member[AName];
      if member <> nil then
        begin
          if not (member is TClassMemberField) then
              Exit;
          field := TClassMemberField(member);
          if not field.IsClassVar then
              Exit;
          store := FindStaticStore(field.Owner, ACreate);
          if store = nil then
              Exit;
          Result := TRTValue(store.Fields[AName.Text]);
          if (Result = nil) and ACreate then
            begin
              Result := CreateDefaultValue(field.ValueType);
              if (not VarIsNull(field.InitValue)) and (not VarIsEmpty(field.InitValue)) then
                begin
                  DisposeObject(Result);
                  Result := TRTValue.Create(field.InitValue);
                end;
              store.Fields[AName.Text] := Result;
            end;
          Exit;
        end;
      cd := cd.InheritedDecl;
    end;
end;

function TRTInterpreter.FindClassMethodOf(AClass: TTypeClassDecl; const AName: TP_String): TClassMethod;
var
  member: TClassMember;
begin
  member := FindClassMemberOf(AClass, AName);
  if member is TClassMethod then
      Result := TClassMethod(member)
  else
      Result := nil;
end;

function TRTInterpreter.FindConstructorOf(AClass: TTypeClassDecl; AArgCount: Integer): TClassMethod;
var
  cd: TTypeClassDecl;
  lst: TCore_ListForObj;
  i: Integer;
  member: TClassMember;
  m: TClassMethod;
begin
  Result := nil;
  cd := AClass;
  while cd <> nil do
    begin
      lst := TCore_ListForObj.Create;
      try
        cd.FList.GetAsList(lst);
        for i := 0 to lst.Count - 1 do
          begin
            member := TClassMember(lst[i]);
            if (member is TClassMethod) and (cmdConstructor in TClassMethod(member).ClassMethodTypes) then
              begin
                m := TClassMethod(member);
                if (AArgCount < 0) or (m.ParamList.VarList.FList.Count = AArgCount) then
                  begin
                    Result := m;
                    Exit;
                  end;
              end;
          end;
      finally
        DisposeObject(lst);
      end;
      cd := cd.InheritedDecl;
    end;
end;

function TRTInterpreter.GetObjectFieldValue(ABase: TRTValue; const AName: TP_String; CreateMissing: Boolean): TRTValue;
var
  obj: TRTScriptObject;
  member: TClassMember;
  field: TClassMemberField;
begin
  Result := nil;
  if (ABase = nil) or (not ABase.IsObject) then
      Exit;
  if not (ABase.ObjectRef.Instance is TRTScriptObject) then
      Exit;
  obj := TRTScriptObject(ABase.ObjectRef.Instance);
  member := FindClassMemberOf(obj.ClassDecl, AName);
  if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
    begin
      Result := FindStaticFieldRef(obj.ClassDecl, AName, CreateMissing);
      Exit;
    end;
  Result := obj.GetField(AName);
  if Result <> nil then
      Exit;
  if not CreateMissing then
      Exit;
  if not (member is TClassMemberField) then
      Exit;
  field := TClassMemberField(member);
  Result := CreateDefaultValue(field.ValueType);
  if (not VarIsNull(field.InitValue)) and (not VarIsEmpty(field.InitValue)) then
    begin
      DisposeObject(Result);
      Result := TRTValue.Create(field.InitValue);
    end;
  obj.SetField(AName, Result);
end;

function TRTInterpreter.GetObjectPropertyValue(ABase: TRTValue; AProp: TClassMemberProperty): TRTValue;
var
  obj: TRTScriptObject;
  member: TClassMember;
begin
  Result := nil;
  if (ABase = nil) or (not ABase.IsObject) or (AProp = nil) then
      Exit;
  if not (ABase.ObjectRef.Instance is TRTScriptObject) then
      Exit;
  obj := TRTScriptObject(ABase.ObjectRef.Instance);
  if AProp.IsClassProperty then
    begin
      Result := GetStaticPropertyValue(obj.ClassDecl, AProp);
      Exit;
    end;
  if AProp.ReadDecl <> '' then
    begin
      member := FindClassMemberOf(obj.ClassDecl, AProp.ReadDecl);
      if member is TClassMemberField then
          Result := GetObjectFieldValue(ABase, AProp.ReadDecl, True)
      else if member is TClassMethod then
          Result := InvokeClassMethod(TClassMethod(member), nil, ABase);
      Exit;
    end;
  Result := GetObjectFieldValue(ABase, AProp.Name, True);
end;

function TRTInterpreter.SetObjectPropertyValue(ABase: TRTValue;
  AProp: TClassMemberProperty; AValue: TRTValue): Boolean;
var
  member: TClassMember;
  args: TCore_ObjectList;
  invokeResult: TRTValue;
  fieldValue: TRTValue;
begin
  Result := False;
  if (ABase = nil) or (not ABase.IsObject) or (AProp = nil) or (AValue = nil) then
      Exit;
  if AProp.IsClassProperty then
    begin
      if ABase.ObjectRef <> nil then
          SetStaticPropertyValue(ABase.ObjectRef.ClassDecl, AProp, AValue);
      Result := True;
      Exit;
    end;
  if AProp.WriteDecl = '' then
      Exit;
  member := FindClassMemberOf(ABase.ObjectRef.ClassDecl, AProp.WriteDecl);
  if member is TClassMethod then
    begin
      args := TCore_ObjectList.Create(True);
      try
        args.Add(AValue.Clone);
        invokeResult := InvokeClassMethod(TClassMethod(member), args, ABase);
        DisposeObject(invokeResult);
      finally
        DisposeObject(args);
      end;
      Result := True;
    end
  else if member is TClassMemberField then
    begin
      fieldValue := GetObjectFieldValue(ABase, AProp.WriteDecl, True);
      if fieldValue <> nil then
          fieldValue.AssignFrom(AValue);
      Result := True;
    end;
end;

function TRTInterpreter.GetStaticPropertyValue(AClass: TTypeClassDecl;
  AProp: TClassMemberProperty): TRTValue;
var
  member: TClassMember;
begin
  Result := nil;
  if (AClass = nil) or (AProp = nil) then
      Exit;
  if AProp.ReadDecl <> '' then
    begin
      member := FindClassMemberOf(AClass, AProp.ReadDecl);
      if member is TClassMemberField then
        begin
          Result := FindStaticFieldRef(AClass, AProp.ReadDecl, True);
          if Result <> nil then
              Result := Result.Clone;
        end
      else if member is TClassMethod then
          Result := InvokeClassMethod(TClassMethod(member), nil, nil, AClass);
      Exit;
    end;
  member := FindClassMemberOf(AClass, AProp.Name);
  if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
    begin
      Result := FindStaticFieldRef(AClass, AProp.Name, True);
      if Result <> nil then
          Result := Result.Clone;
    end;
end;

function TRTInterpreter.SetStaticPropertyValue(AClass: TTypeClassDecl;
  AProp: TClassMemberProperty; AValue: TRTValue): Boolean;
var
  member: TClassMember;
  args: TCore_ObjectList;
  invokeResult: TRTValue;
  fieldValue: TRTValue;
begin
  Result := False;
  if (AClass = nil) or (AProp = nil) or (AValue = nil) then
      Exit;
  if AProp.WriteDecl <> '' then
    begin
      member := FindClassMemberOf(AClass, AProp.WriteDecl);
      if member is TClassMemberField then
        begin
          fieldValue := FindStaticFieldRef(AClass, AProp.WriteDecl, True);
          if fieldValue <> nil then
              fieldValue.AssignFrom(AValue);
          Result := True;
        end
      else if member is TClassMethod then
        begin
          args := TCore_ObjectList.Create(True);
          try
            args.Add(AValue.Clone);
            invokeResult := InvokeClassMethod(TClassMethod(member), args, nil, AClass);
            DisposeObject(invokeResult);
            Result := True;
          finally
            DisposeObject(args);
          end;
        end;
      Exit;
    end;
  member := FindClassMemberOf(AClass, AProp.Name);
  if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
    begin
      fieldValue := FindStaticFieldRef(AClass, AProp.Name, True);
      if fieldValue <> nil then
          fieldValue.AssignFrom(AValue);
      Result := True;
    end;
end;

function TRTInterpreter.CreateScriptObject(AClass: TTypeClassDecl): TRTValue;
var
  obj: TRTScriptObject;
  ref: TRTObjectRef;
begin
  Result := nil;
  if AClass = nil then
      Exit;
  obj := TRTScriptObject.Create(AClass);
  try
    InitClassFields(AClass, obj);
    ref := TRTObjectRef.Create(obj, AClass, True);
  except
    on E: Exception do
      begin
        DisposeObject(obj);
        Fail('field init failed: ' + E.Message);
        Exit;
      end;
  end;
  Result := TRTValue.Create(Null);
  Result.TypeRef := AClass;
  Result.ObjectRef := ref;
end;

function TRTInterpreter.ConstructScriptObject(AClass: TTypeClassDecl; Args: TCore_ObjectList): TRTValue;
var
  ctor: TClassMethod;
  selfValue: TRTValue;
  r: TRTValue;
  argCount: Integer;
begin
  Result := nil;
  if AClass = nil then
      Exit;
  if AClass.IsHostClass then
    begin
      Result := CreateHostObject(AClass, Args);
      Exit;
    end;
  if Args = nil then
      argCount := 0
  else
      argCount := Args.Count;
  ctor := FindConstructorOf(AClass, argCount);
  if ctor = nil then
    begin
      if FindConstructorOf(AClass) <> nil then
        begin
          Fail('constructor argument mismatch: ' + AClass.Name.Text);
          Result := nil;
          Exit;
        end;
    end
  else if not ctor.Implemented then
    begin
      Fail('constructor not implemented: ' + AClass.Name.Text);
      Result := nil;
      Exit;
    end;
  selfValue := CreateScriptObject(AClass);
  if selfValue = nil then
      Exit;
  try
    if ctor <> nil then
      begin
        r := InvokeClassMethod(ctor, Args, selfValue);
        DisposeObject(r);
      end;
    Result := selfValue;
  except
    DisposeObject(selfValue);
    raise;
  end;
end;

function TRTInterpreter.FindHostClassForObject(AObject: TObject): TTypeClassDecl;
var
  t: TTypeDecl;
  strict: Boolean;
begin
  Result := nil;
  if (AObject = nil) or (Engine = nil) then
      Exit;
  strict := (Engine.NativeHostRegistry <> nil) and
    Engine.NativeHostRegistry.HostOnlySymbols;
  t := Engine.FindOverType(TP_String(AObject.ClassName()), not strict, True);
  if (t is TTypeClassDecl) and TTypeClassDecl(t).IsHostClass then
      Result := TTypeClassDecl(t);
end;

function TRTInterpreter.WrapHostObject(AObject: TObject): TRTValue;
var
  cd: TTypeClassDecl;
  ref: TRTObjectRef;
begin
  Result := TRTValue.Create(Null);
  if AObject = nil then
      Exit;
  cd := FindHostClassForObject(AObject);
  if cd = nil then
    begin
      DisposeObject(Result);
      Result := nil;
      Exit;
    end;
  ref := TRTObjectRef.Create(AObject, cd, False);
  Result.TypeRef := cd;
  Result.ObjectRef := ref;
end;

function TRTInterpreter.RTValueToNative(AValue: TRTValue; AKind: TZPSValueKind): TZPSValue;
var
  actualKind: string;
begin
  { Strict boundary: script values are never silently coerced into a different
    host kind. The diagnostic names the expected kind first, which keeps error
    messages stable for tests and callers. }
  if AValue = nil then
      Exit(ZPSVoid);
  actualKind := '';
  case AKind of
    zvInteger:
      if not IsIntegerVariant(AValue.Value) then
          actualKind := 'integer';
    zvFloat:
      if not (IsIntegerVariant(AValue.Value) or IsFloatVariant(AValue.Value)) then
          actualKind := 'float';
    zvBoolean:
      if not ZPSIsBoolValue(AValue.Value) then
          actualKind := 'boolean';
    zvString:
      if not VarIsStr(AValue.Value) then
          actualKind := 'string';
    zvObject:
      if (not AValue.IsObject) and (not VarIsNull(AValue.Value)) then
          actualKind := 'object';
  end;
  if actualKind <> '' then
    begin
      if AValue.IsObject then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got object', [actualKind])
      else if VarIsNull(AValue.Value) or VarIsEmpty(AValue.Value) then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got null', [actualKind])
      else if ZPSIsBoolValue(AValue.Value) then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got boolean', [actualKind])
      else if IsIntegerVariant(AValue.Value) then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got integer', [actualKind])
      else if IsFloatVariant(AValue.Value) then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got float', [actualKind])
      else if VarIsStr(AValue.Value) then
          raise Exception.CreateFmt('host argument type mismatch: expected %s, got string', [actualKind])
      else
          raise Exception.CreateFmt('host argument type mismatch: expected %s', [actualKind]);
    end;
  case AKind of
    zvInteger: Result := ZPSInt(AValue.AsInt);
    zvFloat: Result := ZPSFloat(AValue.AsFloat);
    zvBoolean: Result := ZPSBool(AValue.AsBool);
    zvString: Result := ZPSStr(AValue.AsString.Text);
    zvObject: Result := ZPSObj(AValue.AsObject);
    zvVariant: Result := ZPSVariant(AValue.Value);
  else
    Result := ZPSVoid;
  end;
end;

function TRTInterpreter.NativeValueToRT(const AValue: TZPSValue; AKind: TZPSValueKind): TRTValue;
begin
  case AKind of
    zvInteger: Result := TRTValue.Create(AValue.IntValue);
    zvFloat: Result := TRTValue.Create(AValue.FloatValue);
    zvBoolean: Result := TRTValue.Create(AValue.BoolValue);
    zvString: Result := TRTValue.Create(TP_String(AValue.StrValue));
    zvObject: Result := WrapHostObject(AValue.ObjValue);
    zvVariant: Result := TRTValue.Create(AValue.VariantValue);
  else
    Result := TRTValue.Create(Null);
  end;
end;

function TRTInterpreter.NativeArgsFromRT(Args: TCore_ObjectList;
  AInfo: TZPSHostMethodInfo): TZPSArgs;
var
  i: Integer;
  v: TRTValue;
begin
  SetLength(Result, AInfo.ParamCount);
  for i := 0 to AInfo.ParamCount - 1 do
    begin
      v := nil;
      if (Args <> nil) and (i < Args.Count) then
          v := TRTValue(Args[i]);
      Result[i] := RTValueToNative(v, AInfo.ParamKinds[i]);
    end;
end;

function TRTInterpreter.NativeArgsFromRT(Args: TCore_ObjectList;
  const AKinds: array of TZPSValueKind): TZPSArgs;
var
  i: Integer;
  v: TRTValue;
  kind: TZPSValueKind;
begin
  SetLength(Result, Length(AKinds));
  for i := 0 to Length(AKinds) - 1 do
    begin
      kind := AKinds[i];
      v := nil;
      if (Args <> nil) and (i < Args.Count) then
          v := TRTValue(Args[i]);
      Result[i] := RTValueToNative(v, kind);
    end;
end;

function TRTInterpreter.CreateHostObject(AClass: TTypeClassDecl; Args: TCore_ObjectList): TRTValue;
var
  obj: TObject;
  ref: TRTObjectRef;
  argCount, i: Integer;
  info: TZPSHostClassInfo;
  ctor: TZPSHostMethodInfo;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
begin
  Result := nil;
  if (AClass = nil) or (not AClass.IsHostClass) then
  begin
    Fail('host class is not registered: ' + AClass.Name.Text);
    Exit;
  end;
  if Args = nil then
      argCount := 0
  else
      argCount := Args.Count;
  info := AClass.NativeInfo;
  if info = nil then
    begin
      Fail('host class descriptor missing: ' + AClass.Name.Text);
      Exit;
    end;
  ctor := nil;
  while (info <> nil) and (ctor = nil) do
    begin
      for i := 0 to info.Methods.Count - 1 do
        begin
          if info.Methods[i] is TZPSHostMethodInfo then
            begin
              if TZPSHostMethodInfo(info.Methods[i]).IsConstructor and
                (TZPSHostMethodInfo(info.Methods[i]).ParamCount = argCount) then
                begin
                  ctor := TZPSHostMethodInfo(info.Methods[i]);
                  Break;
                end;
            end;
        end;
      if ctor = nil then
        begin
          if (info.BaseName = '') or (Engine.NativeHostRegistry = nil) then
              info := nil
          else
              info := Engine.NativeHostRegistry.FindClass(info.BaseName);
        end;
    end;
  if ctor = nil then
    begin
      Fail('host constructor not found: ' + AClass.Name.Text);
      Exit;
    end;
  if not Assigned(ctor.Handler) then
    begin
      Fail('host constructor not found: ' + AClass.Name.Text);
      Exit;
    end;
  nativeArgs := NativeArgsFromRT(Args, ctor);
  nativeValue := ctor.Handler(nil, nativeArgs);
  if (nativeValue.Kind <> zvObject) or (nativeValue.ObjValue = nil) then
    begin
      Fail('host instance creation failed: ' + AClass.Name.Text);
      Exit;
    end;
  obj := nativeValue.ObjValue;
  try
    ref := TRTObjectRef.Create(obj, AClass, True);
    Result := TRTValue.Create(Null);
    Result.TypeRef := AClass;
    Result.ObjectRef := ref;
  except
    DisposeObject(obj);
    raise;
  end;
end;

function FindNativeMethodInClass(AClass: TTypeClassDecl; const AName: TP_String;
  AArgCount: Integer): TZPSHostMethodInfo;
var
  cd: TTypeClassDecl;
begin
  cd := AClass;
  while cd <> nil do
    begin
      if cd.NativeInfo <> nil then
        begin
          Result := cd.NativeInfo.FindMethod(AName.Text, AArgCount);
          if Result <> nil then
              Exit;
        end;
      cd := cd.InheritedDecl;
    end;
  Result := nil;
end;

function FindNativePropertyInClass(AClass: TTypeClassDecl;
  const AName: TP_String): TZPSHostPropertyInfo;
var
  cd: TTypeClassDecl;
begin
  cd := AClass;
  while cd <> nil do
    begin
      if cd.NativeInfo <> nil then
        begin
          Result := cd.NativeInfo.FindProperty(AName.Text);
          if Result <> nil then
              Exit;
        end;
      cd := cd.InheritedDecl;
    end;
  Result := nil;
end;

function TRTInterpreter.InvokeHostMethod(AClass: TTypeClassDecl; AInstance: TObject;
  const AName: TP_String; Args: TCore_ObjectList): TRTValue;
var
  argCount, i, paramCount: Integer;
  info: TZPSHostMethodInfo;
  member: TClassMember;
  meth: TClassMethod;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
  kinds: array of TZPSValueKind;
begin
  { Preferred path: registry metadata. Legacy fallback: a TClassMethod with
    NativeHandler attached by the parser. Both paths use the same marshalling
    and return wrapping. }
  Result := nil;
  if (AClass = nil) or (not AClass.IsHostClass) then
    begin
      Fail('host class is not registered: ' + AName.Text);
      Exit;
    end;
  if Args = nil then
      argCount := 0
  else
      argCount := Args.Count;
  info := FindNativeMethodInClass(AClass, AName, argCount);
  if info <> nil then
    begin
      if not Assigned(info.Handler) then
        begin
          Fail('host method not found: ' + AName.Text);
          Exit;
        end;
      nativeArgs := NativeArgsFromRT(Args, info);
      nativeValue := info.Handler(AInstance, nativeArgs);
      Result := NativeValueToRT(nativeValue, info.ReturnKind);
      Exit;
    end;
  member := FindClassMemberOf(AClass, AName);
  if member is TClassMethod then
    begin
      meth := TClassMethod(member);
      if Assigned(meth.NativeHandler) then
        begin
          paramCount := meth.ParamList.VarList.FList.Count;
          if paramCount = argCount then
            begin
              SetLength(kinds, paramCount);
              for i := 0 to paramCount - 1 do
                begin
                  if i < Length(meth.NativeParamKinds) then
                      kinds[i] := meth.NativeParamKinds[i]
                  else
                      kinds[i] := zvVariant;
                end;
              nativeArgs := NativeArgsFromRT(Args, kinds);
              nativeValue := meth.NativeHandler(AInstance, nativeArgs);
              Result := NativeValueToRT(nativeValue, meth.NativeReturnKind);
              Exit;
            end;
        end;
    end;
  Fail('host method not found: ' + AName.Text);
end;

function TRTInterpreter.GetHostProperty(AClass: TTypeClassDecl; AInstance: TObject;
  const AName: TP_String; AIndex: Integer; HasIndex: Boolean): TRTValue;
var
  info: TZPSHostPropertyInfo;
  member: TClassMember;
  prop: TClassMemberProperty;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
begin
  Result := nil;
  if (AClass = nil) or (not AClass.IsHostClass) or (AInstance = nil) then
    begin
      Fail('host property not found: ' + AName.Text);
      Exit;
    end;
  info := FindNativePropertyInClass(AClass, AName);
  if (info <> nil) and Assigned(info.Getter) then
    begin
      if HasIndex then
        begin
          SetLength(nativeArgs, 1);
          nativeArgs[0] := ZPSInt(AIndex);
        end
      else
          SetLength(nativeArgs, 0);
      nativeValue := info.Getter(AInstance, nativeArgs);
      Result := NativeValueToRT(nativeValue, info.ValueKind);
      Exit;
    end;
  member := FindClassMemberOf(AClass, AName);
  if member is TClassMemberProperty then
    begin
      prop := TClassMemberProperty(member);
      if Assigned(prop.NativeGetter) then
        begin
          if HasIndex then
            begin
              SetLength(nativeArgs, 1);
              nativeArgs[0] := ZPSInt(AIndex);
            end
          else
              SetLength(nativeArgs, 0);
          nativeValue := prop.NativeGetter(AInstance, nativeArgs);
          Result := NativeValueToRT(nativeValue, zvVariant);
          Exit;
        end;
    end;
  Fail('host property not found: ' + AName.Text);
end;

function TRTInterpreter.SetHostProperty(AClass: TTypeClassDecl; AInstance: TObject;
  const AName: TP_String; AIndex: Integer; HasIndex: Boolean; AValue: TRTValue): Boolean;
var
  info: TZPSHostPropertyInfo;
  member: TClassMember;
  prop: TClassMemberProperty;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
begin
  Result := False;
  if (AClass = nil) or (not AClass.IsHostClass) or (AInstance = nil) or (AValue = nil) then
    begin
      Fail('host property not found: ' + AName.Text);
      Exit;
    end;
  info := FindNativePropertyInClass(AClass, AName);
  if (info <> nil) and Assigned(info.Setter) then
    begin
      if HasIndex then
        begin
          SetLength(nativeArgs, 2);
          nativeArgs[0] := RTValueToNative(AValue, info.ValueKind);
          nativeArgs[1] := ZPSInt(AIndex);
        end
      else
        begin
          SetLength(nativeArgs, 1);
          nativeArgs[0] := RTValueToNative(AValue, info.ValueKind);
        end;
      info.Setter(AInstance, nativeArgs);
      Result := True;
      Exit;
    end;
  member := FindClassMemberOf(AClass, AName);
  if member is TClassMemberProperty then
    begin
      prop := TClassMemberProperty(member);
      if Assigned(prop.NativeSetter) then
        begin
          if HasIndex then
            begin
              SetLength(nativeArgs, 2);
              nativeArgs[0] := RTValueToNative(AValue, zvVariant);
              nativeArgs[1] := ZPSInt(AIndex);
            end
          else
            begin
              SetLength(nativeArgs, 1);
              nativeArgs[0] := RTValueToNative(AValue, zvVariant);
            end;
          prop.NativeSetter(AInstance, nativeArgs);
          Result := True;
          Exit;
        end;
    end;
  Fail('host property not found: ' + AName.Text);
end;

procedure TRTInterpreter.InitClassFields(AClass: TTypeClassDecl; AObject: TRTScriptObject);
var
  lst: TCore_ListForObj;
  i: Integer;
  member: TClassMember;
  field: TClassMemberField;
  v: TRTValue;
begin
  if (AClass = nil) or (AObject = nil) then
      Exit;
  if AClass.InheritedDecl <> nil then
      InitClassFields(AClass.InheritedDecl, AObject);
  lst := TCore_ListForObj.Create;
  try
    AClass.FList.GetAsList(lst);
    for i := 0 to lst.Count - 1 do
      begin
        member := TClassMember(lst[i]);
        if not (member is TClassMemberField) then
            Continue;
        field := TClassMemberField(member);
        if field.IsClassVar then
            Continue;
        v := CreateDefaultValue(field.ValueType);
        if (not VarIsNull(field.InitValue)) and (not VarIsEmpty(field.InitValue)) then
            ApplyInitialValue(v, field.InitValue, 'field ' + field.Name.Text);
        AObject.SetField(field.Name, v);
      end;
  finally
    DisposeObject(lst);
  end;
end;


function TRTInterpreter.ResolveTypeDecl(AType: TTypeDecl): TTypeDecl;
begin
  Result := AType;
  while (Result is TTypeLinkDecl) and (TTypeLinkDecl(Result).Link <> nil) do
      Result := TTypeLinkDecl(Result).Link;
end;

function TRTInterpreter.FindEnumValue(const AName: TP_String;
  out AType: TTypeEnumDecl; out AValue: Int64): Boolean;
var
  lists: array[0..1] of TTypeList;
  list: TTypeList;
  i, j, k: Integer;
  t: TTypeDecl;
  e: TTypeEnumDecl;
  members: TCore_ListForObj;
begin
  Result := False;
  AType := nil;
  AValue := 0;
  if (Engine = nil) or (Engine.CodeStruct = nil) then
      Exit;
  lists[0] := Engine.CodeStruct.Header.TypeContainer.TypeList;
  lists[1] := Engine.CodeStruct.Imp.TypeContainer.TypeList;
  members := TCore_ListForObj.Create;
  try
    for i := 0 to 1 do
      begin
        list := lists[i];
        if list = nil then
            Continue;
        members.Clear;
        list.FList.GetAsList(members);
        for j := 0 to members.Count - 1 do
          begin
            t := TTypeDecl(members[j]);
            if not (t is TTypeEnumDecl) then
                Continue;
            e := TTypeEnumDecl(t);
            k := e.IndexOf(AName);
            if k < 0 then
                Continue;
            AType := e;
            if k < Length(e.Values) then
                AValue := e.Values[k]
            else
                AValue := k;
            Result := True;
            Exit;
          end;
      end;
  finally
    DisposeObject(members);
  end;
end;

function TRTInterpreter.TypeDeclName(AType: TTypeDecl): string;
begin
  if AType = nil then
      Result := '<untyped>'
  else if AType.Name.Text <> '' then
      Result := AType.Name.Text
  else if AType.DeclText.Text <> '' then
      Result := AType.DeclText.Text
  else
      Result := AType.ClassName;
end;

function TRTInterpreter.IsIntegerVariant(const AValue: Variant): Boolean;
begin
  Result := (not VarIsNull(AValue)) and (not VarIsEmpty(AValue)) and
    VarIsOrdinal(AValue) and (not ZPSIsBoolValue(AValue));
end;

function TRTInterpreter.IsFloatVariant(const AValue: Variant): Boolean;
begin
  Result := (not VarIsNull(AValue)) and (not VarIsEmpty(AValue)) and
    VarIsFloat(AValue);
end;

function TRTInterpreter.CompareRuntimeValues(A, B: TRTValue): Integer;
begin
  Result := CompareValues(A, B);
end;

function TRTInterpreter.ValuesComparable(A, B: TRTValue): Boolean;
begin
  if (A = nil) or (B = nil) then
      Exit(True);
  if ZPSIsBoolValue(A.Value) <> ZPSIsBoolValue(B.Value) then
      Exit(False);
  if VarIsStr(A.Value) <> VarIsStr(B.Value) then
      Exit(False);
  if (A.ObjectRef = nil) <> (B.ObjectRef = nil) then
      Exit(False);
  Result := True;
end;

function TRTInterpreter.CompareValues(A, B: TRTValue): Integer;
var
  sa, sb: string;
begin
  if A = B then
      Exit(0);
  if A = nil then
      Exit(-1);
  if B = nil then
      Exit(1);
  if (A.ObjectRef <> nil) or (B.ObjectRef <> nil) then
    begin
      if A.ObjectRef = B.ObjectRef then
          Result := 0
      else if A.ObjectRef = nil then
          Result := -1
      else if B.ObjectRef = nil then
          Result := 1
      else
          Result := 1;
      Exit;
    end;
  if VarIsStr(A.Value) and VarIsStr(B.Value) then
    begin
      sa := A.AsString.Text;
      sb := B.AsString.Text;
      if sa < sb then
          Result := -1
      else if sa > sb then
          Result := 1
      else
          Result := 0;
      Exit;
    end;
  if IsIntegerVariant(A.Value) and IsIntegerVariant(B.Value) then
      Result := CompareValue(A.AsInt, B.AsInt)
  else
      Result := CompareValue(A.AsFloat, B.AsFloat);
end;

function TRTInterpreter.IsClassAssignable(AClass, ABase: TTypeClassDecl): Boolean;
var
  c: TTypeClassDecl;
begin
  Result := False;
  c := AClass;
  while c <> nil do
    begin
      if c = ABase then
        begin
          Result := True;
          Exit;
        end;
      c := c.InheritedDecl;
    end;
end;

function TRTInterpreter.ArrayTypesCompatible(AType, BType: TTypeDecl): Boolean;
var
  a, b: TTypeArrayDecl;
  ta, tb, ea, eb: TTypeDecl;
begin
  Result := False;
  ta := ResolveTypeDecl(AType);
  tb := ResolveTypeDecl(BType);
  if (not (ta is TTypeArrayDecl)) or (not (tb is TTypeArrayDecl)) then
      Exit;
  a := TTypeArrayDecl(ta);
  b := TTypeArrayDecl(tb);
  if a.IsDynamic <> b.IsDynamic then
      Exit;
  if (not a.IsDynamic) and ((a.LowBound <> b.LowBound) or (a.HighBound <> b.HighBound)) then
      Exit;
  ea := ResolveTypeDecl(a.ElementType);
  eb := ResolveTypeDecl(b.ElementType);
  if (ea is TTypeArrayDecl) and (eb is TTypeArrayDecl) then
      Result := ArrayTypesCompatible(ea, eb)
  else if (ea is TTypeArrayDecl) or (eb is TTypeArrayDecl) then
      Result := False
  else
      Result := ea = eb;
end;

function TRTInterpreter.CoerceValue(AType: TTypeDecl; ASource: TRTValue;
  out AValue: Variant): Boolean;
var
  t, st, et: TTypeDecl;
  n: Int64;
  i: Integer;
  dv: Double;
  sv: Single;
  cv: Currency;
  d, sd: TTypeArrayDecl;
begin
  Result := False;
  AValue := Null;
  if ASource = nil then
      Exit;
  AValue := ASource.Value;
  t := ResolveTypeDecl(AType);
  if (t = nil) or (t is TTypeVariantDecl) then
    begin
      Result := True;
      Exit;
    end;
  if t is TTypeStringDecl then
    begin
      Result := VarIsStr(ASource.Value);
      if Result then
          AValue := VarToStr(ASource.Value);
      Exit;
    end;
  if t is TTypeCharDecl then
    begin
      Result := VarIsStr(ASource.Value) and (Length(VarToStr(ASource.Value)) = 1);
      if Result then
          AValue := VarToStr(ASource.Value);
      Exit;
    end;
  if t is TTypeBoolDecl then
    begin
      Result := ZPSIsBoolValue(ASource.Value);
      if Result then
          AValue := Boolean(ASource.Value);
      Exit;
    end;
  if t is TTypeEnumDecl then
    begin
      if not IsIntegerVariant(ASource.Value) then
          Exit;
      n := Int64(ASource.Value);
      if Length(TTypeEnumDecl(t).Values) > 0 then
        begin
          Result := False;
          for i := 0 to Length(TTypeEnumDecl(t).Values) - 1 do
            if TTypeEnumDecl(t).Values[i] = n then
              begin
                Result := True;
                AValue := n;
                Break;
              end;
        end
      else
        begin
          Result := (n >= 0) and (n < Length(TTypeEnumDecl(t).Names));
          if Result then
              AValue := n;
        end;
      Exit;
    end;
  if t is TTypeSubRangeDecl then
    begin
      if not IsIntegerVariant(ASource.Value) then
          Exit;
      n := Int64(ASource.Value);
      Result := (n >= TTypeSubRangeDecl(t).LowValue) and
        (n <= TTypeSubRangeDecl(t).HighValue);
      if Result then
          AValue := n;
      Exit;
    end;
  if t is TTypeSetDecl then
    begin
      if not IsIntegerVariant(ASource.Value) then
          Exit;
      n := Int64(ASource.Value);
      if ASource.IsSetValue then
        begin
          Result := True;
          AValue := n;
          Exit;
        end;
      et := ResolveTypeDecl(TTypeSetDecl(t).ElementType);
      if et is TTypeSubRangeDecl then
          Result := (n >= TTypeSubRangeDecl(et).LowValue) and
            (n <= TTypeSubRangeDecl(et).HighValue)
      else if et is TTypeEnumDecl then
        begin
          Result := False;
          for i := 0 to Length(TTypeEnumDecl(et).Values) - 1 do
            if TTypeEnumDecl(et).Values[i] = n then
              begin
                Result := True;
                Break;
              end;
        end
      else
          Result := True;
      if Result then
          AValue := n;
      Exit;
    end;
  if (t is TTypeByteDecl) or (t is TTypeShortIntDecl) or
    (t is TTypeWordDecl) or (t is TTypeSmallIntDecl) or
    (t is TTypeCardinalDecl) or (t is TTypeIntDecl) or
    (t is TTypeInt64Decl) or (t is TTypeUInt64Decl) then
    begin
      if not IsIntegerVariant(ASource.Value) then
          Exit;
      n := Int64(ASource.Value);
      if t is TTypeByteDecl then
          Result := (n >= 0) and (n <= 255)
      else if t is TTypeShortIntDecl then
          Result := (n >= -128) and (n <= 127)
      else if t is TTypeWordDecl then
          Result := (n >= 0) and (n <= 65535)
      else if t is TTypeSmallIntDecl then
          Result := (n >= -32768) and (n <= 32767)
      else if t is TTypeCardinalDecl then
          Result := (n >= 0) and (n <= Int64(4294967295))
      else if t is TTypeIntDecl then
          Result := (n >= Int64(-2147483648)) and (n <= Int64(2147483647))
      else if t is TTypeUInt64Decl then
          Result := n >= 0
      else
          Result := True;
      if Result then
          AValue := n;
      Exit;
    end;
  if t is TTypeSingleDecl then
    begin
      Result := IsIntegerVariant(ASource.Value) or IsFloatVariant(ASource.Value);
      if Result then
        begin
          dv := Double(ASource.Value);
          Result := (dv >= -3.4028235E38) and (dv <= 3.4028235E38);
          if Result then
            begin
              sv := dv;
              AValue := sv;
            end;
        end;
      Exit;
    end;
  if t is TTypeDoubleDecl then
    begin
      Result := IsIntegerVariant(ASource.Value) or IsFloatVariant(ASource.Value);
      if Result then
          AValue := Double(ASource.Value);
      Exit;
    end;
  if t is TTypeCurrencyDecl then
    begin
      Result := IsIntegerVariant(ASource.Value) or IsFloatVariant(ASource.Value);
      if Result then
        begin
          dv := Double(ASource.Value);
          Result := (dv >= -922337203685477.5) and (dv <= 922337203685477.5);
          if Result then
            begin
              cv := dv;
              AValue := cv;
            end;
        end;
      Exit;
    end;
  if t is TTypeArrayDecl then
    begin
      st := ResolveTypeDecl(ASource.TypeRef);
      if not (st is TTypeArrayDecl) then
          Exit;
      d := TTypeArrayDecl(t);
      sd := TTypeArrayDecl(st);
      Result := ArrayTypesCompatible(d, sd);
      Exit;
    end;
  if t is TTypeRecordDecl then
    begin
      Result := ResolveTypeDecl(ASource.TypeRef) = t;
      Exit;
    end;
  if t is TTypeClassDecl then
    begin
      if ASource.ObjectRef = nil then
        begin
          Result := VarIsNull(ASource.Value);
          Exit;
        end;
      st := ResolveTypeDecl(ASource.DeclaredType);
      if st is TTypeClassDecl then
          Result := IsClassAssignable(TTypeClassDecl(st), TTypeClassDecl(t))
      else
          Result := IsClassAssignable(ASource.ObjectRef.ClassDecl, TTypeClassDecl(t));
      Exit;
    end;
  if t is TTypePointerDecl then
    begin
      Result := VarIsNull(ASource.Value);
      Exit;
    end;
  Result := True;
end;

function TRTInterpreter.CanAssignValue(ATarget: TRTValue; ASource: TRTValue): Boolean;
var
  t: TTypeDecl;
  v: Variant;
begin
  Result := False;
  if (ATarget = nil) or (ASource = nil) then
      Exit;
  if ATarget.DeclaredType <> nil then
      t := ATarget.DeclaredType
  else
      t := ATarget.TypeRef;
  Result := CoerceValue(t, ASource, v);
end;

function TRTInterpreter.CreateCheckedValue(AType: TTypeDecl; ASource: TRTValue;
  const AContext: string): TRTValue;
var
  target: TRTValue;
  t: TTypeDecl;
  cv: Variant;
  i: Integer;
  elem: TRTValue;
begin
  { Single entry point for typed initialization and assignment checks.
    Scalars are coerced into a fresh variant; aggregates keep structural
    identity through AssignFrom. Failures report the original context string. }
  Result := nil;
  if ASource = nil then
      Exit;
  { FPC accepts `D := [1, 2]` for array variables. A bracket literal keeps
    its original elements in CtorItems even though its set form is an ordinal
    mask, so an array target can rebuild the array here. }
  if (AType is TTypeArrayDecl) and (ASource.CtorItems <> nil) then
    begin
      target := TRTValue.Create(Null);
      target.TypeRef := AType;
      target.DeclaredType := AType;
      target.Items := TCore_ObjectList.Create(True);
      target.ArrayLow := 0;
      target.ArrayHigh := ASource.CtorItems.Count - 1;
      for i := 0 to ASource.CtorItems.Count - 1 do
        begin
          elem := nil;
          if TTypeArrayDecl(AType).ElementType <> nil then
              elem := CreateCheckedValue(TTypeArrayDecl(AType).ElementType,
                TRTValue(ASource.CtorItems[i]), AContext)
          else if TRTValue(ASource.CtorItems[i]) <> nil then
              elem := TRTValue(ASource.CtorItems[i]).Clone;
          if elem = nil then
            begin
              DisposeObject(target);
              Exit;
            end;
          target.Items.Add(elem);
        end;
      Result := target;
      target := nil;
      Exit;
    end;
  target := CreateDefaultValue(AType);
  try
    if not CanAssignValue(target, ASource) then
      begin
        Fail(AContext + ': incompatible types: cannot assign ' +
          TypeDeclName(ASource.TypeRef) + ' to ' + TypeDeclName(AType));
        Exit;
      end;
    t := ResolveTypeDecl(AType);
    if (ASource.ObjectRef <> nil) or (ASource.Items <> nil) or (ASource.Fields <> nil) or
      (t is TTypeArrayDecl) or (t is TTypeRecordDecl) or (t is TTypeClassDecl) then
        target.AssignFrom(ASource)
    else if CoerceValue(AType, ASource, cv) then
        target.Value := cv
    else
      begin
        Fail(AContext + ': incompatible types');
        Exit;
      end;
    Result := target;
    target := nil;
  finally
    if target <> nil then
        DisposeObject(target);
  end;
end;

procedure TRTInterpreter.ApplyInitialValue(ATarget: TRTValue; const AValue: Variant;
  const AContext: string);
var
  src: TRTValue;
  v: Variant;
begin
  if (ATarget = nil) or VarIsNull(AValue) or VarIsEmpty(AValue) then
      Exit;
  src := TRTValue.Create(AValue);
  try
    if CoerceValue(ATarget.DeclaredType, src, v) then
        ATarget.Value := v
    else
        Fail(AContext + ': incompatible initial value');
  finally
    DisposeObject(src);
  end;
end;

function TRTInterpreter.CreateDefaultValue(AType: TTypeDecl): TRTValue;
var
  i: Integer;
  d: TTypeArrayDecl;
begin
  { Dynamic arrays use High = -1 as the canonical empty range; static arrays
    allocate their element slots immediately so indexing needs no lazy path. }
  Result := TRTValue.Create(Null);
  if AType = nil then
      Exit;
  AType := ResolveTypeDecl(AType);
  Result.TypeRef := AType;
  Result.DeclaredType := AType;
  if AType is TTypeArrayDecl then
    begin
      d := TTypeArrayDecl(AType);
      if d.IsDynamic then
        begin
          Result.ArrayLow := 0;
          Result.ArrayHigh := -1;
        end
      else
        begin
          Result.ArrayLow := d.LowBound;
          Result.ArrayHigh := d.HighBound;
          Result.Items := TCore_ObjectList.Create(True);
          for i := d.LowBound to d.HighBound do
              Result.Items.Add(CreateDefaultValue(d.ElementType));
        end;
    end
  else if AType is TTypeEnumDecl then
      Result.Value := Int64(0)
  else if AType is TTypeSetDecl then
    begin
      Result.Value := Int64(0);
      Result.IsSetValue := True;
    end
  else if AType is TTypeStringDecl then
      Result.Value := ''
  else if AType is TTypeCharDecl then
      Result.Value := ''
  else if AType is TTypeBoolDecl then
      Result.Value := False
  else if (AType is TTypeByteDecl) or (AType is TTypeShortIntDecl) or
    (AType is TTypeWordDecl) or (AType is TTypeSmallIntDecl) or
    (AType is TTypeCardinalDecl) or (AType is TTypeIntDecl) or
    (AType is TTypeInt64Decl) or (AType is TTypeUInt64Decl) then
      Result.Value := Int64(0)
  else if (AType is TTypeSingleDecl) or (AType is TTypeDoubleDecl) or
    (AType is TTypeCurrencyDecl) then
      Result.Value := Double(0);
end;

constructor TZScriptException.Create;
begin
  inherited Create;
  ClassName := '';
  MessageText := '';
  Position := 0;
  ObjectValue := nil;
end;

destructor TZScriptException.Destroy;
begin
  if ObjectValue <> nil then
      DisposeObject(ObjectValue);
  ObjectValue := nil;
  inherited Destroy;
end;

procedure TZScriptException.Setup(const AClassName, AMessage: TP_String;
  APosition: Integer);
begin
  ClassName := AClassName;
  MessageText := AMessage;
  Position := APosition;
end;

function TZScriptException.Clone: TZScriptException;
begin
  Result := TZScriptException.Create;
  Result.ClassName := ClassName;
  Result.MessageText := MessageText;
  Result.Position := Position;
  if ObjectValue <> nil then
      Result.ObjectValue := ObjectValue.Clone;
end;

function TZScriptException.ToValue: TRTValue;
{ The handler variable is an ordinary value with fields, which is why
  E.Message / E.ClassName work without any exception class declaration. }
var
  h: THashObjectList;
begin
  Result := TRTValue.Create(Null);
  h := Result.EnsureFields;
  h['Message'] := TRTValue.Create(MessageText.Text);
  h['ClassName'] := TRTValue.Create(ClassName.Text);
  h['Position'] := TRTValue.Create(Position);
  if ObjectValue <> nil then
      h['Instance'] := ObjectValue.Clone;
end;

function TZScriptException.Matches(const ATypeName: TP_String): Boolean;
var
  n, shortName: string;
begin
  n := Trim(ATypeName.Text);
  if n = '' then
      Exit(True);
  if SameText(n, 'Exception') or SameText(n, 'TObject') then
      Exit(True);
  if SameText(ClassName.Text, n) then
      Exit(True);
  if Pos('.', n) > 0 then
    begin
      shortName := Copy(n, LastDelimiter('.', n) + 1, MaxInt);
      if SameText(ClassName.Text, shortName) then
          Exit(True);
    end;
  Result := False;
end;

function TZScriptException.Description: string;
begin
  Result := ClassName.Text;
  if MessageText.Text <> '' then
      Result := Result + ': ' + MessageText.Text;
end;

constructor EScriptException.Create(APayload: TZScriptException);
begin
  FPayload := APayload;
  if APayload <> nil then
      inherited Create(APayload.MessageText.Text)
  else
      inherited Create('script exception');
end;

destructor EScriptException.Destroy;
begin
  if FPayload <> nil then
      DisposeObject(FPayload);
  FPayload := nil;
  inherited Destroy;
end;

procedure TRTInterpreter.Fail(const AMsg: string);
{ Failure reporting has two modes on purpose:
  - Outside any try statement: legacy soft error (LastError + cfExit). This is
    what the whole existing corpus relies on and must not change.
  - Inside a try statement: the same fault becomes a catchable script exception
    so "except on E: Exception" can handle division by zero and similar faults.
  Engine guards (step limit, abort) use FailUncatchable instead. }
var
  pay: TZScriptException;
begin
  if FTryDepth > 0 then
    begin
      pay := TZScriptException.Create;
      pay.ClassName := 'ERuntimeError';
      pay.MessageText := TP_String(AMsg);
      if (CurrentFrame <> nil) and (CurrentFrame.CurrentPos > 0) then
          pay.Position := CurrentFrame.CurrentPos
      else
          pay.Position := FStatementPos;
      raise EScriptException.Create(pay);
    end;
  FailUncatchable(AMsg);
end;

procedure TRTInterpreter.FailUncatchable(const AMsg: string);
{ Soft error path. Kept byte-for-byte compatible with the historical Fail. }
begin
  FLastError := TP_String(AMsg);
  FErrorFlag := True;
  ControlFlow := cfExit;
end;

function TRTInterpreter.CurrentException: TZScriptException;
begin
  if (FExceptionStack <> nil) and (FExceptionStack.Count > 0) then
      Result := TZScriptException(FExceptionStack[FExceptionStack.Count - 1])
  else
      Result := nil;
end;

function TRTInterpreter.ExceptionFromNative(E: Exception): TZScriptException;
var
  clsName, msgText: string;
begin
  Result := TZScriptException.Create;
  if E <> nil then
    begin
      { Copy through plain strings: TP_String(...) around a property
        access is rejected by the Delphi compiler. }
      clsName := E.ClassName;
      msgText := E.Message;
      Result.ClassName := TP_String(clsName);
      Result.MessageText := TP_String(msgText);
    end
  else
      Result.ClassName := 'EHostError';
  if (CurrentFrame <> nil) and (CurrentFrame.CurrentPos > 0) then
      Result.Position := CurrentFrame.CurrentPos
  else
      Result.Position := FStatementPos;
end;

function TRTInterpreter.PayloadFromValue(AValue: TRTValue): TZScriptException;
{ Converts the value of "raise Expr" into a payload:
  - string            -> EScriptError with that text
  - exception value   -> its ClassName/Message fields (Exception.Create form)
  - object instance   -> class name plus its Message field, instance retained
  nil means "could not convert"; the caller reports that as a script fault. }
var
  f: TRTValue;
  cls, msg: TP_String;
begin
  Result := nil;
  if AValue = nil then
      Exit;
  if AValue.IsObject then
    begin
      Result := TZScriptException.Create;
      cls := 'EHostError';
      if (AValue.ObjectRef <> nil) and (not AValue.ObjectRef.Freed) and
        (AValue.ObjectRef.ClassDecl <> nil) then
          cls := AValue.ObjectRef.ClassDecl.Name;
      f := AValue.GetField(TP_String('Message'));
      if f <> nil then
          msg := f.AsString
      else
          msg := '';
      Result.Setup(cls, msg, 0);
      Result.ObjectValue := AValue.Clone;
      Exit;
    end;
  if (AValue.Fields <> nil) and (AValue.GetField(TP_String('ClassName')) <> nil) then
    begin
      Result := TZScriptException.Create;
      f := AValue.GetField(TP_String('ClassName'));
      cls := f.AsString;
      f := AValue.GetField(TP_String('Message'));
      if f <> nil then
          msg := f.AsString
      else
          msg := '';
      Result.Setup(cls, msg, 0);
      Exit;
    end;
  if VarIsStr(AValue.Value) then
    begin
      Result := TZScriptException.Create;
      Result.Setup('EScriptError', AValue.AsString, 0);
    end;
end;

function TRTInterpreter.BuildExceptionValue(const AClassName, AMessage: TP_String;
  APosition: Integer): TRTValue;
{ The value produced by Exception.Create(msg) / MakeException(cls, msg). It is
  an ordinary value with fields, so E.Message / E.ClassName work through the
  regular field path and the value can be raised, stored or compared. }
var
  h: THashObjectList;
begin
  Result := TRTValue.Create(Null);
  h := Result.EnsureFields;
  h['ClassName'] := TRTValue.Create(AClassName.Text);
  h['Message'] := TRTValue.Create(AMessage.Text);
  h['Position'] := TRTValue.Create(APosition);
end;

function TRTInterpreter.ExecuteTry(stmt: TTryStatement): Boolean;
{ try..finally and try..except. The protected body runs with FTryDepth raised
  so Faults become exceptions; the depth is lowered before handlers and the
  finally body run, which is what keeps a failure inside a handler from being
  re-caught by the same statement. }
var
  savedFlow: TRTControlFlow;
begin
  Result := True;
  if stmt = nil then
      Exit;
  if stmt.FinallyBody <> nil then
    begin
      Inc(FTryDepth);
      try
        if stmt.Body <> nil then
            ExecuteBlock(stmt.Body);
      finally
        Dec(FTryDepth);
        { Pending control flow (exit/break/continue) must survive the finally
          body: park it, run the body, restore it unless the body itself
          transferred control. }
        savedFlow := ControlFlow;
        ControlFlow := cfNone;
        try
          ExecuteBlock(stmt.FinallyBody);
        finally
          if ControlFlow = cfNone then
              ControlFlow := savedFlow;
        end;
      end;
    end
  else
    begin
      Inc(FTryDepth);
      try
        try
          if stmt.Body <> nil then
              ExecuteBlock(stmt.Body);
        finally
          Dec(FTryDepth);
        end;
      except
        on E: Exception do
          if not HandleException(stmt, E) then
              raise;
      end;
    end;
end;

function TRTInterpreter.HandleException(AStmt: TTryStatement; E: Exception): Boolean;
{ Returns True when this statement handled the exception. The handler runs in a
  fresh child scope so "on E: Type do" can bind its variable without touching
  the enclosing locals; the payload is pushed so "raise;" inside the handler can
  re-raise the same exception. }
var
  payload: TZScriptException;
  ownedPayload: Boolean;
  i: Integer;
  h, matched: TExceptHandler;
  aScope, oldScope: TRTScope;
  body: TStatement;
begin
  Result := False;
  ownedPayload := False;
  if E is EScriptException then
      payload := EScriptException(E).Payload
  else
    begin
      payload := ExceptionFromNative(E);
      ownedPayload := True;
    end;
  if payload = nil then
      Exit;
  try
    matched := nil;
    for i := 0 to AStmt.Handlers.Count - 1 do
      begin
        h := TExceptHandler(AStmt.Handlers[i]);
        if (h <> nil) and payload.Matches(h.TypeName) then
          begin
            matched := h;
            Break;
          end;
      end;
    { Bare "except <statements> end" (no on-clauses) catches everything. }
    if (matched = nil) and (AStmt.Handlers.Count = 0) and (AStmt.ElseStmt = nil) then
      begin
        Result := True;
        Exit;
      end;
    if (matched = nil) and (AStmt.Handlers.Count > 0) and (AStmt.ElseStmt = nil) then
        Exit; { unmatched: caller re-raises }

    FErrorFlag := False;
    FLastError := '';
    ControlFlow := cfNone;
    oldScope := CurrentScope;
    aScope := TRTScope.Create(oldScope);
    if matched <> nil then
      begin
        if matched.VariableName.Text <> '' then
            aScope.SetValue(matched.VariableName, payload.ToValue);
        body := matched.Stmt;
      end
    else
        body := AStmt.ElseStmt;
    CurrentScope := aScope;
    FExceptionStack.Add(payload);
    try
      if body <> nil then
          ExecuteBlock(body);
    finally
      FExceptionStack.Delete(FExceptionStack.Count - 1);
      CurrentScope := oldScope;
      DisposeObject(aScope);
    end;
    Result := True;
  finally
    if ownedPayload then
        DisposeObject(payload);
  end;
end;

procedure TRTInterpreter.ExecuteRaise(stmt: TRaiseStatement);
var
  v: TRTValue;
  pay, cur: TZScriptException;
begin
  if stmt = nil then
      Exit;
  if stmt.Expr = nil then
    begin
      cur := CurrentException;
      if cur = nil then
        begin
          Fail('raise without an active exception');
          Exit;
        end;
      raise EScriptException.Create(cur.Clone);
    end;
  v := Eval(stmt.Expr);
  try
    pay := PayloadFromValue(v);
  finally
    DisposeObject(v);
  end;
  if pay = nil then
    begin
      Fail('raise value is not an exception');
      Exit;
    end;
  raise EScriptException.Create(pay);
end;

function TRTInterpreter.MatchCaseValue(ASelector: TRTValue; AExpr: TExpression): Boolean;
var
  a, b: TRTValue;
begin
  Result := False;
  if (ASelector = nil) or (AExpr = nil) then
      Exit;
  if (AExpr is TBinaryExpr) and SameText(TBinaryExpr(AExpr).Op.Text, '..') then
    begin
      a := Eval(TBinaryExpr(AExpr).Left);
      b := Eval(TBinaryExpr(AExpr).Right);
      try
        Result := (ASelector.AsFloat >= a.AsFloat) and (ASelector.AsFloat <= b.AsFloat);
      finally
        DisposeObject(a);
        DisposeObject(b);
      end;
      Exit;
    end;
  a := Eval(AExpr);
  try
    Result := a.Value = ASelector.Value;
  finally
    DisposeObject(a);
  end;
end;

function TRTInterpreter.FindLocalStorage(const AName: TP_String): TRTValue;
{ Returns the storage object that owns AName by walking the scope chain, but
  stops before GlobalScope. This preserves the historical precedence
  (locals -> self fields -> class statics -> globals) while letting a nested
  scope (currently the exception-handler scope) assign an enclosing local
  instead of silently creating a shadow copy that dies with the nested scope. }
var
  sc: TRTScope;
begin
  sc := CurrentScope;
  while (sc <> nil) and (sc <> GlobalScope) do
    begin
      Result := TRTValue(sc.FValues[AName.Text]);
      if Result = nil then
          Result := TRTValue(sc.FAliases[AName.Text]);
      if Result <> nil then
          Exit;
      sc := sc.Parent;
    end;
  Result := nil;
end;

procedure TRTInterpreter.PushWithBase;
begin
  SetLength(FWithBases, FWithBaseCount + 1);
  FWithBases[FWithBaseCount] := FWithStack.Count;
  Inc(FWithBaseCount);
end;

procedure TRTInterpreter.PopWithBase;
var
  v: TRTValue;
begin
  while FWithStack.Count > CurrentWithBase do
    begin
      { Defensive: a callee that failed without unwinding must not leave its
        context visible to the caller. Disposing keeps the value balanced. }
      v := TRTValue(FWithStack[FWithStack.Count - 1]);
      FWithStack.Delete(FWithStack.Count - 1);
      if v <> nil then DisposeObject(v);
    end;
  if FWithBaseCount > 0 then
      Dec(FWithBaseCount);
  SetLength(FWithBases, FWithBaseCount);
end;

function TRTInterpreter.CurrentWithBase: Integer;
begin
  if FWithBaseCount > 0 then
      Result := FWithBases[FWithBaseCount - 1]
  else
      Result := 0;
end;

function TRTInterpreter.GetRecordFieldStorage(ABase: TRTValue;
  const AName: TP_String): TRTValue;
{ Returns the storage cell of a record field, creating it on demand exactly
  like the record branch of ResolveRef does. Returning the cell (instead of a
  copy) is what makes read/write through a `with` context visible on the
  original record. A nil result means "this record has no such member". }
var
  rd: TTypeRecordDecl;
  fd: TVarDecl;
begin
  Result := nil;
  if (ABase = nil) or (not (ABase.TypeRef is TTypeRecordDecl)) then
      Exit;
  rd := TTypeRecordDecl(ABase.TypeRef);
  if (rd.VarList = nil) or (rd.VarList.VarList = nil) then
      Exit;
  ABase.EnsureFields;
  Result := ABase.GetField(AName);
  if Result <> nil then
      Exit;
  fd := TVarDecl(rd.VarList.VarList.FList[AName.Text]);
  if fd = nil then
      Exit;
  if fd.ValueType <> nil then
      Result := CreateDefaultValue(fd.ValueType)
  else
      Result := TRTValue.Create(Null);
  ABase.Fields[AName.Text] := Result;
end;

function TRTInterpreter.FindWithMember(const AName: TP_String;
  out AContext: TRTValue; out AStorage: TRTValue;
  out AProperty: TClassMemberProperty;
  out AMember: TClassMember): TWithMatchKind;
{ Delphi scoping rule: a member of an active `with` context shadows locals.
  Innermost context wins, so the scan walks the stack from the top down.
  Record contexts only expose plain fields; object contexts expose fields,
  properties and methods (host classes fall back to their property/method
  descriptors, which have no addressable storage). }
var
  i: Integer;
  ctx: TRTValue;
  member: TClassMember;
  cd: TTypeClassDecl;
begin
  Result := wmNone;
  AContext := nil;
  AStorage := nil;
  AProperty := nil;
  AMember := nil;
  if FWithStack = nil then
      Exit;
  { Only contexts of the current invocation are visible: see PushWithBase. }
  for i := FWithStack.Count - 1 downto CurrentWithBase do
    begin
      ctx := TRTValue(FWithStack[i]);
      if ctx = nil then
          Continue;
      if ctx.IsObject then
        begin
          if (ctx.ObjectRef = nil) or (ctx.ObjectRef.Freed) then
              Continue;
          cd := ctx.ObjectRef.ClassDecl;
          if cd = nil then
              Continue;
          member := FindClassMemberOf(cd, AName);
          if member = nil then
              Continue;
          if member is TClassMemberField then
            begin
              { Host objects keep no TRTValue field cells, so a host field name
                simply does not bind here and resolution continues outward. }
              AStorage := GetObjectFieldValue(ctx, AName, True);
              if AStorage = nil then
                  Continue;
              AContext := ctx;
              AMember := member;
              Result := wmField;
              Exit;
            end
          else if member is TClassMemberProperty then
            begin
              AContext := ctx;
              AProperty := TClassMemberProperty(member);
              AMember := member;
              Result := wmProperty;
              Exit;
            end
          else if member is TClassMethod then
            begin
              AContext := ctx;
              AMember := member;
              Result := wmMethod;
              Exit;
            end;
        end
      else if ctx.TypeRef is TTypeRecordDecl then
        begin
          AStorage := GetRecordFieldStorage(ctx, AName);
          if AStorage = nil then
              Continue;
          AContext := ctx;
          Result := wmField;
          Exit;
        end;
    end;
end;

function TRTInterpreter.ReadWithMember(const AName: TP_String;
  out AValue: TRTValue): Boolean;
{ Reads a name through the active `with` contexts. Returns True when a context
  owns the name, so callers must not fall back to locals/globals. }
var
  kind: TWithMatchKind;
  ctx: TRTValue;
  storage: TRTValue;
  prop: TClassMemberProperty;
  member: TClassMember;
  args: TCore_ObjectList;
  v: TRTValue;
begin
  Result := False;
  AValue := nil;
  kind := FindWithMember(AName, ctx, storage, prop, member);
  if kind = wmNone then
      Exit;
  Result := True;
  case kind of
    wmField:
      begin
        if storage <> nil then
            AValue := storage.Clone
        else
            AValue := TRTValue.Create(Null);
      end;
    wmProperty:
      begin
        if (ctx <> nil) and (ctx.ObjectRef <> nil) and
          ctx.ObjectRef.ClassDecl.IsHostClass then
          v := GetHostProperty(ctx.ObjectRef.ClassDecl, ctx.ObjectRef.Instance,
            AName, 0, False)
        else
          v := GetObjectPropertyValue(ctx, prop);
        if v <> nil then
            AValue := v.Clone
        else
            AValue := TRTValue.Create(Null);
      end;
    wmMethod:
      begin
        { A parameterless method of the context used as a value is a call,
          e.g. `with B do WriteLn(Doubled)`. A method that needs arguments is
          a plain error in value position. }
        if (member is TClassMethod) and (TClassMethod(member).ParamList <> nil)
          and (TClassMethod(member).ParamList.VarList <> nil)
          and (TClassMethod(member).ParamList.VarList.FList.Count = 0) then
          begin
            args := TCore_ObjectList.Create(True);
            try
              if (ctx <> nil) and (ctx.ObjectRef <> nil) and
                ctx.ObjectRef.ClassDecl.IsHostClass then
                AValue := InvokeHostMethod(ctx.ObjectRef.ClassDecl,
                  ctx.ObjectRef.Instance, AName, args)
              else
                AValue := InvokeClassMethod(TClassMethod(member), args, ctx, nil);
            finally
              DisposeObject(args);
            end;
            if AValue = nil then
                AValue := TRTValue.Create(Null);
          end
        else
          begin
            Fail('method needs arguments and cannot be used as a value: ' + AName.Text);
            AValue := TRTValue.Create(Null);
          end;
      end;
  end;
end;

function TRTInterpreter.AssignToWithMember(const AName: TP_String;
  AValue: TRTValue): Boolean;
{ Writes a name through the active `with` contexts. Field writes go to the
  object's storage cell, property writes go through the setter, so both are
  visible to everything that reads the object afterwards. }
var
  kind: TWithMatchKind;
  ctx: TRTValue;
  storage: TRTValue;
  prop: TClassMemberProperty;
  member: TClassMember;
begin
  Result := False;
  if AValue = nil then
      Exit;
  kind := FindWithMember(AName, ctx, storage, prop, member);
  if kind = wmNone then
      Exit;
  Result := True;
  case kind of
    wmField:
      begin
        if storage <> nil then
            storage.AssignFrom(AValue)
        else
            Result := False;
      end;
    wmProperty:
      begin
        if (ctx <> nil) and (ctx.ObjectRef <> nil) and
          ctx.ObjectRef.ClassDecl.IsHostClass then
          Result := SetHostProperty(ctx.ObjectRef.ClassDecl, ctx.ObjectRef.Instance,
            AName, 0, False, AValue)
        else
          Result := SetObjectPropertyValue(ctx, prop, AValue);
      end;
    wmMethod:
      begin
        Fail('cannot assign to method: ' + AName.Text);
        Result := True;
      end;
  end;
end;

function TRTInterpreter.InvokeWithMemberCall(const AName: TP_String;
  Args: TCore_ObjectList; AArgRefs: TCore_ObjectList;
  out AValue: TRTValue): Boolean;
{ Called for `Name(args)` inside a `with` body: if the name belongs to the
  active context as a method, invoke it with that context as Self. }
var
  kind: TWithMatchKind;
  ctx: TRTValue;
  storage: TRTValue;
  prop: TClassMemberProperty;
  member: TClassMember;
begin
  Result := False;
  AValue := nil;
  kind := FindWithMember(AName, ctx, storage, prop, member);
  if (kind <> wmMethod) or (ctx = nil) then
      Exit;
  if ctx.ObjectRef.ClassDecl.IsHostClass then
      AValue := InvokeHostMethod(ctx.ObjectRef.ClassDecl, ctx.ObjectRef.Instance,
        AName, Args)
  else
      AValue := InvokeClassMethod(TClassMethod(member), Args, ctx, nil, AArgRefs);
  Result := True;
end;

function TRTInterpreter.ResolveRef(expr: TExpression): TRTValue;
var
  base, idx: TRTValue;
  i: Integer;
  name: TP_String;
  TypeDecl: TTypeDecl;
  withKind: TWithMatchKind;
  withCtx, withStorage: TRTValue;
  withProp: TClassMemberProperty;
  withMember: TClassMember;
begin
  Result := nil;
  if expr = nil then
      Exit;
  if expr is TIdentExpr then
    begin
      name := TIdentExpr(expr).Name;
      if SameText(name.Text, 'Self') and (CurrentSelf <> nil) then
        begin
          Result := CurrentSelf;
          Exit;
        end;
      { A field of an active `with` context shadows locals. Only field storage
        is addressable; property and method names bind but cannot be returned
        as a reference, matching Delphi (a property is written through its
        setter, which AssignToWithMember handles directly). }
      withKind := FindWithMember(name, withCtx, withStorage, withProp, withMember);
      if withKind = wmField then
        begin
          Result := withStorage;
          Exit;
        end;
      Result := FindLocalStorage(name);
      if (Result = nil) and (CurrentSelf <> nil) then
          Result := GetObjectFieldValue(CurrentSelf, name, True);
      if (Result = nil) and (CurrentClass <> nil) then
          Result := FindStaticFieldRef(CurrentClass, name, True);
      if Result = nil then
          Result := GlobalScope.Get(name);
      if Result = nil then
        begin
          TypeDecl := Engine.FindOverType(name, True, True);
          if TypeDecl is TTypeClassDecl then
            begin
              Result := TRTValue.Create(Null);
              Result.TypeRef := TypeDecl;
            end
          else
            begin
              Result := TRTValue.Create(Null);
              CurrentScope.SetValue(name, Result);
            end;
        end;
    end
  else if expr is TFieldExpr then
    begin
      base := ResolveRef(TFieldExpr(expr).Base);
      if base = nil then
          Exit;
      if base.IsObject then
        begin
          Result := GetObjectFieldValue(base, TFieldExpr(expr).FieldName, True);
          Exit;
        end;
      { Records: one shared helper with the `with` path so both address the
        same storage cell (see GetRecordFieldStorage). Only a real record
        declaration may autovivify a Null cell for an unknown member: for any
        other value that merely carries fields (exception payloads and similar)
        an unknown member must resolve to "no storage" instead of replacing an
        existing field with an empty cell. }
      if base.TypeRef is TTypeRecordDecl then
        begin
          Result := GetRecordFieldStorage(base, TFieldExpr(expr).FieldName);
          if Result = nil then
            begin
              Result := TRTValue.Create(Null);
              base.EnsureFields;
              base.Fields[TFieldExpr(expr).FieldName.Text] := Result;
            end;
        end
      else
          Result := base.GetField(TFieldExpr(expr).FieldName);
    end
  else if expr is TIndexExpr then
    begin
      base := ResolveRef(TIndexExpr(expr).Base);
      idx := Eval(TIndexExpr(expr).Index);
      try
        if base = nil then
            Exit;
        i := idx.AsInt;
        if (base.IsObject) and base.ObjectRef.ClassDecl.IsHostClass and
          (base.ObjectRef.ClassDecl.DefaultProperty <> nil) then
          begin
            Result := GetHostProperty(base.ObjectRef.ClassDecl, base.ObjectRef.Instance,
                base.ObjectRef.ClassDecl.DefaultProperty.Name, i, True);
            if Result = nil then
                Result := TRTValue.Create(Null);
            Exit;
          end;
        if (base.Items = nil) or (i < base.ArrayLow) or (i > base.ArrayHigh) then
          begin
            Fail('index out of range: ' + IntToStr(i));
            Exit;
          end;
        Result := base.GetItem(i - base.ArrayLow);
        if Result = nil then
          begin
            Result := TRTValue.Create(Null);
            base.Items[i - base.ArrayLow] := Result;
          end;
      finally
        DisposeObject(idx);
      end;
    end;
end;

function TRTInterpreter.ResolveArgumentRef(AExpr: TExpression): TRTValue;
var
  baseRef: TRTValue;
begin
  Result := nil;
  if AExpr = nil then
      Exit;
  if AExpr is TIdentExpr then
    begin
      if CurrentScope.Exists(TIdentExpr(AExpr).Name) then
          Result := ResolveRef(AExpr);
    end
  else if AExpr is TIndexExpr then
    begin
      baseRef := ResolveRef(TIndexExpr(AExpr).Base);
      if (baseRef <> nil) and (baseRef.Items <> nil) then
          Result := ResolveRef(AExpr);
    end
  else if AExpr is TFieldExpr then
      Result := ResolveRef(AExpr);
end;

function TRTInterpreter.FindMethod(const AName: TP_String): TMethodDecl;
var
  i: Integer;
  units: TCore_ObjectList;
  pe: TParsingEngine;
begin
  Result := nil;
  if (Engine = nil) or (Engine.CodeStruct = nil) then
      Exit;
  Result := Engine.CodeStruct.Imp.MethodContainder.MethodList.Decl[AName];
  if Result = nil then
      Result := Engine.CodeStruct.Header.MethodContainder.MethodList.Decl[AName];
  { Top-level routines of a used unit are visible unqualified, the same way a
    Turbo Pascal unit exports its interface procedures. Walk the loaded unit
    parsers so a multi-unit program can call library functions by plain name. }
  units := Engine.LoadedUnits;
  if (Result = nil) and (units <> nil) then
    for i := 0 to units.Count - 1 do
      begin
        if not (units[i] is TParsingEngine) then
            Continue;
        pe := TParsingEngine(units[i]);
        if pe.CodeStruct = nil then
            Continue;
        Result := pe.CodeStruct.Imp.MethodContainder.MethodList.Decl[AName];
        if Result = nil then
            Result := pe.CodeStruct.Header.MethodContainder.MethodList.Decl[AName];
        if Result <> nil then
            Exit;
      end;
end;

function TRTInterpreter.CallMethod(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
var
  md: TMethodDecl;
begin
  Result := nil;
  md := FindMethod(AName);
  if md <> nil then
      Result := InvokeScriptMethod(md, Args);
end;

function TRTInterpreter.CollectParams(md: TMethodDecl): TCore_ObjectList;
var
  i, j: Integer;
  oldCollect: TCore_ObjectList;
  tmp: TObject;
begin
  Result := TCore_ObjectList.Create(False);
  if (md = nil) or (md.ParamList = nil) then
      Exit;
  oldCollect := FCollect;
  FCollect := Result;
  try
    md.ParamList.VarList.FList.ProgressM(CollectVarProc);
  finally
    FCollect := oldCollect;
  end;
  for i := 0 to Result.Count - 2 do
    for j := i + 1 to Result.Count - 1 do
      if TVarDecl(Result[i]).bPos > TVarDecl(Result[j]).bPos then
        begin
          tmp := Result[i];
          Result[i] := Result[j];
          Result[j] := tmp;
        end;
end;

procedure TRTInterpreter.CheckParamCount(params: TCore_ObjectList;
  Args: TCore_ObjectList; const AName: string);
var
  i, actual, required, formalMax: Integer;
  d: TVarDecl;
  hasOpenArray: Boolean;
begin
  if params = nil then
      Exit;
  actual := 0;
  if Args <> nil then
      actual := Args.Count;
  required := 0;
  formalMax := 0;
  hasOpenArray := False;
  for i := 0 to params.Count - 1 do
    begin
      d := TVarDecl(params[i]);
      if d.IsOpenArray then
        begin
          hasOpenArray := True;
          Inc(required);
          Break;
        end;
      Inc(formalMax);
      if d.InitValueDecl.Text = '' then
          Inc(required);
    end;
  if actual < required then
    begin
      Fail('parameter count mismatch: ' + AName);
      Exit;
    end;
  if (not hasOpenArray) and (actual > formalMax) then
      Fail('parameter count mismatch: ' + AName);
end;

function TRTInterpreter.CollectClassParams(meth: TClassMethod): TCore_ObjectList;
var
  i, j: Integer;
  oldCollect: TCore_ObjectList;
  tmp: TObject;
  declParams: TCore_ObjectList;
begin
  Result := TCore_ObjectList.Create(False);
  if (meth = nil) or (meth.ParamList = nil) then
      Exit;
  oldCollect := FCollect;
  FCollect := Result;
  try
    if meth.ImplParamList.VarList.FList.Count > 0 then
        meth.ImplParamList.VarList.FList.ProgressM(CollectVarProc)
    else
        meth.ParamList.VarList.FList.ProgressM(CollectVarProc);
  finally
    FCollect := oldCollect;
  end;
  for i := 0 to Result.Count - 2 do
    for j := i + 1 to Result.Count - 1 do
      if TVarDecl(Result[i]).bPos > TVarDecl(Result[j]).bPos then
        begin
          tmp := Result[i];
          Result[i] := Result[j];
          Result[j] := tmp;
        end;
  { A class declaration is the only legal place for default parameter values;
    the implementation signature normally repeats the types but not the
    defaults. Merge positional defaults from the declaration so C.Add(1) sees
    B = 2 instead of a zero value. }
  if (meth.ImplParamList.VarList.FList.Count > 0) and
    (meth.ParamList.VarList.FList.Count > 0) then
    begin
      declParams := TCore_ObjectList.Create(False);
      oldCollect := FCollect;
      FCollect := declParams;
      try
        meth.ParamList.VarList.FList.ProgressM(CollectVarProc);
      finally
        FCollect := oldCollect;
      end;
      try
        for i := 0 to declParams.Count - 2 do
          for j := i + 1 to declParams.Count - 1 do
            if TVarDecl(declParams[i]).bPos > TVarDecl(declParams[j]).bPos then
              begin
                tmp := declParams[i];
                declParams[i] := declParams[j];
                declParams[j] := tmp;
              end;
        for i := 0 to Result.Count - 1 do
          if (i < declParams.Count) and
            (TVarDecl(Result[i]).InitValueDecl.Text = '') and
            (TVarDecl(declParams[i]).InitValueDecl.Text <> '') then
            begin
              TVarDecl(Result[i]).InitValueDecl :=
                TVarDecl(declParams[i]).InitValueDecl;
              TVarDecl(Result[i]).InitValue := TVarDecl(declParams[i]).InitValue;
            end;
      finally
        DisposeObject(declParams);
      end;
    end;
end;

function TRTInterpreter.InvokeClassMethod(meth: TClassMethod; Args: TCore_ObjectList;
  ASelf: TRTValue; AClassContext: TTypeClassDecl = nil;
  AArgRefs: TCore_ObjectList = nil): TRTValue;
var
  oldSelf: TRTValue;
  oldClass: TTypeClassDecl;
  oldMethodName: TP_String;
  old, localScope: TRTScope;
  oldFlow: TRTControlFlow;
  params: TCore_ObjectList;
  i, j, paramCount, openCount: Integer;
  d: TVarDecl;
  rv: TRTValue;
  v: TRTValue;
  isVarParam, isOutParam: Boolean;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
  kinds: array of TZPSValueKind;
  instance: TObject;
  frame: TZPSDebugFrame;
begin
  Result := nil;
  if meth = nil then
      Exit;
  if Assigned(meth.NativeHandler) then
    begin
      paramCount := meth.ParamList.VarList.FList.Count;
      if ((Args = nil) and (paramCount > 0)) or
        ((Args <> nil) and (Args.Count <> paramCount)) then
        begin
          Fail('parameter count mismatch: ' + meth.Name.Text);
          Exit;
        end;
      SetLength(kinds, paramCount);
      for i := 0 to paramCount - 1 do
        begin
          if i < Length(meth.NativeParamKinds) then
              kinds[i] := meth.NativeParamKinds[i]
          else
              kinds[i] := zvVariant;
        end;
      nativeArgs := NativeArgsFromRT(Args, kinds);
      if ASelf <> nil then
          instance := ASelf.AsObject
      else
          instance := nil;
      nativeValue := meth.NativeHandler(instance, nativeArgs);
      Result := NativeValueToRT(nativeValue, meth.NativeReturnKind);
      Exit;
    end;
  if not meth.Implemented then
    begin
      Fail('method not implemented: ' + meth.Name.Text);
      Exit;
    end;
  if (meth.CodeBlock = nil) or (meth.CodeBlock.Body = nil) then
    begin
      Fail('method body missing: ' + meth.Name.Text);
      Exit;
    end;

  old := CurrentScope;
  oldSelf := CurrentSelf;
  oldClass := CurrentClass;
  oldMethodName := CurrentMethodName;
  oldFlow := ControlFlow;
  localScope := TRTScope.Create(GlobalScope);
  CurrentScope := localScope;
  CurrentSelf := ASelf;
  CurrentMethodName := meth.Name;
  if ASelf <> nil then
    begin
      if AClassContext <> nil then
          CurrentClass := AClassContext
      else if ASelf.ObjectRef <> nil then
          CurrentClass := ASelf.ObjectRef.ClassDecl
      else
          CurrentClass := AClassContext;
    end
  else if AClassContext <> nil then
      CurrentClass := AClassContext
  else
      CurrentClass := meth.Owner;
  params := nil;
  try
    params := CollectClassParams(meth);
    CheckParamCount(params, Args, meth.Name.Text);
    if FErrorFlag then
        Exit;
    for i := 0 to params.Count - 1 do
      begin
        d := TVarDecl(params[i]);
        if d.IsOpenArray then
          begin
            if i < params.Count - 1 then
              begin
                Fail('open array parameter must be last: ' + d.Name.Text);
                Exit;
              end;
            openCount := 0;
            if (Args <> nil) and (i < Args.Count) then
                openCount := Args.Count - i;
            if SameText(d.OperationDecl.Text, 'var') or
              SameText(d.OperationDecl.Text, 'out') then
              begin
                if (AArgRefs = nil) or (i >= AArgRefs.Count) or
                  (AArgRefs[i] = nil) then
                  begin
                    Fail('var open array parameter requires an assignable array: ' +
                      d.Name.Text);
                    Exit;
                  end;
                if (Args = nil) or (i >= Args.Count) or
                  (not ZPSIsArrayValue(TRTValue(Args[i]))) then
                  begin
                    Fail('var open array parameter requires an array variable: ' +
                      d.Name.Text);
                    Exit;
                  end;
              end;
            if (openCount = 1) and
              (TRTValue(Args[i]).CtorItems <> nil) then
              begin
                v := TRTValue.Create(Null);
                v.Items := TCore_ObjectList.Create(True);
                v.ArrayLow := 0;
                v.ArrayHigh := TRTValue(Args[i]).CtorItems.Count - 1;
                for j := 0 to TRTValue(Args[i]).CtorItems.Count - 1 do
                  if TRTValue(TRTValue(Args[i]).CtorItems[j]) <> nil then
                      v.Items.Add(TRTValue(
                        TRTValue(Args[i]).CtorItems[j]).Clone)
                  else
                      v.Items.Add(TRTValue.Create(Null));
              end
            else if (openCount = 1) and ZPSIsArrayValue(TRTValue(Args[i])) then
                v := TRTValue(Args[i]).Clone
            else
              begin
                v := TRTValue.Create(Null);
                v.Items := TCore_ObjectList.Create(True);
                v.ArrayLow := 0;
                v.ArrayHigh := openCount - 1;
                if Args <> nil then
                  for j := i to Args.Count - 1 do
                    if TRTValue(Args[j]) <> nil then
                        v.Items.Add(TRTValue(Args[j]).Clone)
                    else
                        v.Items.Add(TRTValue.Create(Null));
              end;
            localScope.SetValue(d.Name, v);
            { An open array consumes all remaining actuals. }
            Break;
          end;
        isVarParam := SameText(d.OperationDecl.Text, 'var');
        isOutParam := SameText(d.OperationDecl.Text, 'out');
        if isVarParam or isOutParam then
          begin
            if (AArgRefs = nil) or (i >= AArgRefs.Count) or (AArgRefs[i] = nil) then
              begin
                Fail('var parameter requires an assignable argument: ' + d.Name.Text);
                Exit;
              end;
            if isOutParam then
                v := CreateDefaultValue(d.ValueType)
            else
                v := CreateCheckedValue(d.ValueType, TRTValue(Args[i]),
                  'parameter ' + d.Name.Text);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end
        else if (Args <> nil) and (i < Args.Count) and (TRTValue(Args[i]) <> nil) then
          begin
            v := CreateCheckedValue(d.ValueType, TRTValue(Args[i]), 'parameter ' + d.Name.Text);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end
        else
          begin
            v := ParameterDefaultValue(d);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end;
      end;
    { See InvokeScriptMethod: create Result before local initialization and
      before `absolute` aliases, then bind parameters and locals. }
    if meth.ReturnDecl <> nil then
        localScope.SetValue(TP_String('Result'), CreateDefaultValue(meth.ReturnDecl.ValueType));
    InitVarList(meth.LocalVarList.VarList, localScope);
    if meth.ConstContainer <> nil then
        InitConstList(meth.ConstContainer.ConstList, localScope);
    ControlFlow := cfNone;
    { A `with` context is lexical: it must not be visible inside a called method,
      so every invocation establishes a new base for the context stack. }
    PushWithBase;
    frame := PushFrame(meth.Name, nil, meth, localScope, ASelf, CurrentClass);
    try
      if Assigned(FOnExecuteScriptBody) then
          FOnExecuteScriptBody(Self, nil, meth, localScope, ASelf, CurrentClass)
      else
          ExecuteBlock(TStatement(meth.CodeBlock.Body));
      if AArgRefs <> nil then
        for i := 0 to params.Count - 1 do
          begin
            d := TVarDecl(params[i]);
            if SameText(d.OperationDecl.Text, 'var') or
              SameText(d.OperationDecl.Text, 'out') then
              begin
                v := localScope.Get(d.Name);
                if (v <> nil) and (i < AArgRefs.Count) and (AArgRefs[i] <> nil) then
                    TRTValue(AArgRefs[i]).AssignFrom(v);
              end;
          end;
      if meth.ReturnDecl <> nil then
        begin
          rv := localScope.Get(TP_String('Result'));
          if rv <> nil then
              Result := rv.Clone
          else
              Result := TRTValue.Create(Null);
        end
      else
          Result := TRTValue.Create(Null);
    finally
      PopFrame(frame);
      PopWithBase;
    end;
  finally
    DisposeObject(params);
    CurrentSelf := oldSelf;
    CurrentClass := oldClass;
    CurrentMethodName := oldMethodName;
    CurrentScope := old;
    if FErrorFlag then
        ControlFlow := cfExit
    else
        ControlFlow := oldFlow;
    DisposeObject(localScope);
  end;
end;

function TRTInterpreter.FindBaseClassMethod(AClass: TTypeClassDecl; const AName: TP_String): TClassMethod;
var
  cd: TTypeClassDecl;
  member: TClassMember;
begin
  Result := nil;
  cd := AClass;
  while cd <> nil do
    begin
      member := cd.Member[AName];
      if member is TClassMethod then
        begin
          Result := TClassMethod(member);
          Exit;
        end;
      cd := cd.InheritedDecl;
    end;
end;

function TRTInterpreter.InvokeInherited(const AMethodName: TP_String;
  AArgExprs: TCore_ObjectList; out AValue: TRTValue): Boolean;
var
  baseClass: TTypeClassDecl;
  meth: TClassMethod;
  args, refs: TCore_ObjectList;
  i: Integer;
  name: TP_String;
begin
  Result := False;
  AValue := nil;
  if CurrentClass = nil then
    begin
      Fail('inherited requires a class context');
      Exit;
    end;
  baseClass := CurrentClass.InheritedDecl;
  if baseClass = nil then
    begin
      Fail('inherited has no base class');
      Exit;
    end;
  name := AMethodName;
  if name.Text = '' then
      name := CurrentMethodName;
  meth := FindBaseClassMethod(baseClass, name);
  if meth = nil then
    begin
      Fail('inherited method not found: ' + name.Text);
      Exit;
    end;
  if (CurrentSelf = nil) and (not (cmtClass in meth.ClassMethodTypes)) and
    (not (cmtStatic in meth.ClassMethodTypes)) then
    begin
      Fail('inherited requires an instance context');
      Exit;
    end;
  args := TCore_ObjectList.Create(True);
  refs := TCore_ObjectList.Create(False);
  try
    if AArgExprs <> nil then
      for i := 0 to AArgExprs.Count - 1 do
        begin
          refs.Add(ResolveArgumentRef(TExpression(AArgExprs[i])));
          args.Add(Eval(TExpression(AArgExprs[i])));
        end;
    AValue := InvokeClassMethod(meth, args, CurrentSelf, meth.Owner, refs);
    Result := True;
  finally
    DisposeObject(refs);
    DisposeObject(args);
  end;
end;

function TRTInterpreter.ExecuteInherited(stmt: TInheritedStatement): Boolean;
var
  rv: TRTValue;
begin
  Result := InvokeInherited(stmt.MethodName, stmt.Args, rv);
  DisposeObject(rv);
end;

function TRTInterpreter.FindRecordMethod(ARecord: TTypeRecordDecl;
  const AName: TP_String): TClassMethod;
begin
  Result := nil;
  if ARecord <> nil then
      Result := ARecord.FindMethod(AName);
end;

function TRTInterpreter.InvokeRecordMethod(meth: TClassMethod;
  ARecord: TRTValue; Args: TCore_ObjectList): TRTValue;
var
  paramCount, i: Integer;
  kinds: array of TZPSValueKind;
  nativeArgs: TZPSArgs;
  nativeValue: TZPSValue;
  ref: TZPSRecordRef;
begin
  Result := nil;
  if meth = nil then
      Exit;
  if not Assigned(meth.NativeHandler) then
    begin
      Fail('record method is not native: ' + meth.Name.Text);
      Exit;
    end;
  paramCount := meth.ParamList.VarList.FList.Count;
  if ((Args = nil) and (paramCount > 0)) or
     ((Args <> nil) and (Args.Count <> paramCount)) then
    begin
      Fail('parameter count mismatch: ' + meth.Name.Text);
      Exit;
    end;
  SetLength(kinds, paramCount);
  for i := 0 to paramCount - 1 do
    begin
      if i < Length(meth.NativeParamKinds) then
          kinds[i] := meth.NativeParamKinds[i]
      else
          kinds[i] := zvVariant;
    end;
  nativeArgs := NativeArgsFromRT(Args, kinds);
  ref := TZPSRecordRef.Create(ARecord);
  try
    nativeValue := meth.NativeHandler(ref, nativeArgs);
    Result := NativeValueToRT(nativeValue, meth.NativeReturnKind);
  finally
    DisposeObject(ref);
  end;
end;

function TRTInterpreter.ParameterDefaultValue(d: TVarDecl): TRTValue;
var
  tmp: TRTValue;
begin
  Result := nil;
  if d = nil then
      Exit;
  if (d.InitValueDecl.Text <> '') and
    (not VarIsNull(d.InitValue)) and (not VarIsEmpty(d.InitValue)) then
    begin
      tmp := TRTValue.Create(d.InitValue);
      try
        Result := CreateCheckedValue(d.ValueType, tmp,
          'default value for ' + d.Name.Text);
      finally
        DisposeObject(tmp);
      end;
    end
  else
      Result := CreateDefaultValue(d.ValueType);
end;

procedure TRTInterpreter.SetExitResult(ATarget, AValue: TRTValue);
var
  conv: TRTValue;
begin
  if (ATarget = nil) or (AValue = nil) then
      Exit;
  conv := CreateCheckedValue(ATarget.DeclaredType, AValue, 'exit value');
  if conv = nil then
      Exit;
  try
    ATarget.AssignFrom(conv);
  finally
    DisposeObject(conv);
  end;
end;

function TRTInterpreter.InvokeScriptMethod(md: TMethodDecl; Args: TCore_ObjectList;
  AArgRefs: TCore_ObjectList = nil): TRTValue;
var
  old, localScope: TRTScope;
  oldFlow: TRTControlFlow;
  params: TCore_ObjectList;
  i, j: Integer;
  d: TVarDecl;
  rv: TRTValue;
  v: TRTValue;
  frame: TZPSDebugFrame;
  isVarParam, isOutParam: Boolean;
  openCount: Integer;
begin
  Result := nil;
  if (md = nil) or (md.CodeBlock = nil) or (md.CodeBlock.Body = nil) then
      Exit;
  if (MaxCallDepth > 0) and (FFrames.Count >= MaxCallDepth) then
    begin
      { Engine guard, see FailUncatchable. }
      FailUncatchable('call stack overflow');
      Exit;
    end;

  old := CurrentScope;
  oldFlow := ControlFlow;
  localScope := TRTScope.Create(GlobalScope);
  CurrentScope := localScope;
  params := nil;
  try
    params := CollectParams(md);
    CheckParamCount(params, Args, md.Name.Text);
    if FErrorFlag then
        Exit;
    for i := 0 to params.Count - 1 do
      begin
        d := TVarDecl(params[i]);
        if d.IsOpenArray then
          begin
            if i < params.Count - 1 then
              begin
                Fail('open array parameter must be last: ' + d.Name.Text);
                Exit;
              end;
            openCount := 0;
            if Args <> nil then
                openCount := Args.Count - i;
            if openCount < 0 then
                openCount := 0;
            if SameText(d.OperationDecl.Text, 'var') or
              SameText(d.OperationDecl.Text, 'out') then
              begin
                if (AArgRefs = nil) or (i >= AArgRefs.Count) or
                  (AArgRefs[i] = nil) then
                  begin
                    Fail('var open array parameter requires an assignable array: ' +
                      d.Name.Text);
                    Exit;
                  end;
                if (Args = nil) or (i >= Args.Count) or
                  (not ZPSIsArrayValue(TRTValue(Args[i]))) then
                  begin
                    Fail('var open array parameter requires an array variable: ' +
                      d.Name.Text);
                    Exit;
                  end;
              end;
            if (openCount = 1) and
              (TRTValue(Args[i]).CtorItems <> nil) then
              begin
                v := TRTValue.Create(Null);
                v.Items := TCore_ObjectList.Create(True);
                v.ArrayLow := 0;
                v.ArrayHigh := TRTValue(Args[i]).CtorItems.Count - 1;
                for j := 0 to TRTValue(Args[i]).CtorItems.Count - 1 do
                  if TRTValue(TRTValue(Args[i]).CtorItems[j]) <> nil then
                      v.Items.Add(TRTValue(
                        TRTValue(Args[i]).CtorItems[j]).Clone)
                  else
                      v.Items.Add(TRTValue.Create(Null));
              end
            else if (openCount = 1) and ZPSIsArrayValue(TRTValue(Args[i])) then
                v := TRTValue(Args[i]).Clone
            else
              begin
                v := TRTValue.Create(Null);
                v.Items := TCore_ObjectList.Create(True);
                v.ArrayLow := 0;
                v.ArrayHigh := openCount - 1;
                if Args <> nil then
                  for j := i to Args.Count - 1 do
                    if TRTValue(Args[j]) <> nil then
                        v.Items.Add(TRTValue(Args[j]).Clone)
                    else
                        v.Items.Add(TRTValue.Create(Null));
              end;
            localScope.SetValue(d.Name, v);
            { An open-array parameter consumes the rest of the actual
              arguments, so no later formal parameter can bind after it. }
            Break;
          end;
        isVarParam := SameText(d.OperationDecl.Text, 'var');
        isOutParam := SameText(d.OperationDecl.Text, 'out');
        if isVarParam or isOutParam then
          begin
            if (AArgRefs = nil) or (i >= AArgRefs.Count) or (AArgRefs[i] = nil) then
              begin
                Fail('var parameter requires an assignable argument: ' + d.Name.Text);
                Exit;
              end;
            if isOutParam then
                v := CreateDefaultValue(d.ValueType)
            else
                v := CreateCheckedValue(d.ValueType, TRTValue(Args[i]),
                  'parameter ' + d.Name.Text);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end
        else if (Args <> nil) and (i < Args.Count) and (TRTValue(Args[i]) <> nil) then
          begin
            v := CreateCheckedValue(d.ValueType, TRTValue(Args[i]), 'parameter ' + d.Name.Text);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end
        else
          begin
            v := ParameterDefaultValue(d);
            if v = nil then
                Exit;
            localScope.SetValue(d.Name, v);
          end;
      end;
    { `Result` must exist before local variables are initialized because
      `var R: Integer absolute Result;` is legal in FPC. }
    if md.ReturnDecl <> nil then
        localScope.SetValue(TP_String('Result'), CreateDefaultValue(md.ReturnDecl.ValueType));
    { Parameters must exist before local variables are initialized because a
      local `absolute` alias may name a parameter. }
    InitVarList(md.LocalVarList.VarList, localScope);
    if md.ConstContainer <> nil then
        InitConstList(md.ConstContainer.ConstList, localScope);
    ControlFlow := cfNone;
    { Lexical `with` scoping: a context of the caller must not leak here. }
    PushWithBase;
    frame := PushFrame(md.Name, md, nil, localScope, nil, nil);
    try
      if Assigned(FOnExecuteScriptBody) then
          FOnExecuteScriptBody(Self, md, nil, localScope, nil, nil)
      else
          ExecuteBlock(TStatement(md.CodeBlock.Body));
      if AArgRefs <> nil then
        for i := 0 to params.Count - 1 do
          begin
            d := TVarDecl(params[i]);
            if SameText(d.OperationDecl.Text, 'var') or
              SameText(d.OperationDecl.Text, 'out') then
              begin
                v := localScope.Get(d.Name);
                if (v <> nil) and (i < AArgRefs.Count) and (AArgRefs[i] <> nil) then
                    TRTValue(AArgRefs[i]).AssignFrom(v);
              end;
          end;
      if md.ReturnDecl <> nil then
        begin
          rv := localScope.Get(TP_String('Result'));
          if rv <> nil then
              Result := rv.Clone
          else
              Result := TRTValue.Create(Null);
        end
      else
          Result := TRTValue.Create(Null);
    finally
      PopFrame(frame);
      PopWithBase;
    end;
  finally
    DisposeObject(params);
    CurrentScope := old;
    if FErrorFlag then
        ControlFlow := cfExit
    else
        ControlFlow := oldFlow;
    DisposeObject(localScope);
  end;
end;

function TRTInterpreter.CanCallWithoutArgs(md: TMethodDecl): Boolean;
var
  i: Integer;
  d: TVarDecl;
  params: TCore_ObjectList;
begin
  Result := False;
  if (md = nil) or (md.ParamList = nil) then
      Exit;
  params := CollectParams(md);
  try
    if params.Count = 0 then
        Exit(True);
    for i := 0 to params.Count - 1 do
      begin
        d := TVarDecl(params[i]);
        if d.InitValueDecl.Text = '' then
            Exit;
      end;
    Result := True;
  finally
    DisposeObject(params);
  end;
end;

function TRTInterpreter.LoadIdentifier(const AName: TP_String): TRTValue;
var
  v: TRTValue;
  member: TClassMember;
  cd: TTypeClassDecl;
  md: TMethodDecl;
  args: TCore_ObjectList;
  typeDecl: TTypeDecl;
  strict: Boolean;
begin
  Result := nil;
  strict := (Engine <> nil) and (Engine.NativeHostRegistry <> nil) and
    Engine.NativeHostRegistry.HostOnlySymbols;
  { `with` members shadow locals and fields, so they are tried first. }
  if ReadWithMember(AName, Result) then
      Exit;
  v := FindLocalStorage(AName);
  if (v = nil) and (CurrentSelf <> nil) then
    begin
      v := GetObjectFieldValue(CurrentSelf, AName, False);
      if v = nil then
        begin
          member := FindClassMemberOf(CurrentSelf.ObjectRef.ClassDecl, AName);
          if member is TClassMemberProperty then
              v := GetObjectPropertyValue(CurrentSelf, TClassMemberProperty(member));
        end;
    end;
  if (v = nil) and (CurrentClass <> nil) then
    begin
      member := FindClassMemberOf(CurrentClass, AName);
      if (member is TClassMemberProperty) and
        TClassMemberProperty(member).IsClassProperty then
          v := GetStaticPropertyValue(CurrentClass, TClassMemberProperty(member))
      else if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
          v := FindStaticFieldRef(CurrentClass, AName, True);
    end;
  if v = nil then
      v := GlobalScope.Get(AName);
  if v = nil then
    begin
      md := FindMethod(AName);
      if md <> nil then
        begin
          if (md.ReturnDecl <> nil) and
            (md.CodeBlock <> nil) and (md.CodeBlock.Body <> nil) and
            CanCallWithoutArgs(md) then
            begin
              Result := InvokeScriptMethod(md, nil);
              Exit;
            end;
          { A routine name used as a value is not a function pointer in this
            engine. FPC rejects a bare function that still needs arguments. }
          Fail('parameter count mismatch: ' + AName);
          Exit;
        end;
    end;
  if v <> nil then
    begin
      Result := v.Clone;
      Exit;
    end;
  args := TCore_ObjectList.Create(True);
  try
    Result := InvokeBuiltin(AName, args);
  finally
    DisposeObject(args);
  end;
  if Result <> nil then
      Exit;
  TypeDecl := Engine.FindOverType(AName, not strict, True);
  if TypeDecl is TTypeClassDecl then
    begin
      cd := TTypeClassDecl(TypeDecl);
      Result := TRTValue.Create(Null);
      Result.TypeRef := cd;
      Exit;
    end;
  Result := Lookup(AName);
end;

function TRTInterpreter.Lookup(const AName: TP_String): TRTValue;
var
  v: TRTValue;
  member: TClassMember;
  et: TTypeEnumDecl;
  ev: Int64;
  c: TConstDecl;
  g: TZPSHostGlobalInfo;
  strict: Boolean;
begin
  strict := (Engine <> nil) and (Engine.NativeHostRegistry <> nil) and
    Engine.NativeHostRegistry.HostOnlySymbols;
  if SameText(AName.Text, 'Self') and (CurrentSelf <> nil) then
    begin
      Result := CurrentSelf.Clone;
      Exit;
    end;
  v := FindLocalStorage(AName);
  if (v = nil) and (CurrentSelf <> nil) then
    begin
      v := GetObjectFieldValue(CurrentSelf, AName, False);
      if v = nil then
        begin
          member := FindClassMemberOf(CurrentSelf.ObjectRef.ClassDecl, AName);
          if member is TClassMemberProperty then
              v := GetObjectPropertyValue(CurrentSelf, TClassMemberProperty(member));
        end;
    end;
  if (v = nil) and (CurrentClass <> nil) then
    begin
      member := FindClassMemberOf(CurrentClass, AName);
      if (member is TClassMemberProperty) and
        TClassMemberProperty(member).IsClassProperty then
          v := GetStaticPropertyValue(CurrentClass, TClassMemberProperty(member))
      else
          v := FindStaticFieldRef(CurrentClass, AName, True);
    end;
  if v = nil then
      v := GlobalScope.Get(AName);
  if v = nil then
    begin
      { Strict shim mode resolves constants from host registrations and the
        current script only. The original used unit's const/enum tables are
        never consulted. }
      c := Engine.FindConst(AName, not strict, True);
      if c <> nil then
        begin
          Result := TRTValue.Create(c.Value);
          Exit;
        end;
      if not strict then
        if FindEnumValue(AName, et, ev) then
          begin
            Result := TRTValue.Create(ev);
            Result.TypeRef := et;
            Result.DeclaredType := et;
            Exit;
          end;
      if strict then
        begin
          g := Engine.NativeHostRegistry.FindGlobal(AName);
          if g <> nil then
            begin
              Result := TRTValue.Create(g.Value);
              Exit;
            end;
        end;
      Result := TRTValue.Create(Null);
    end
  else
      Result := v.Clone;
end;

procedure TRTInterpreter.AssignTo(target: TExpression; AValue: TRTValue);
var
  r, base, idxv: TRTValue;
  fe: TFieldExpr;
  member, writeMember: TClassMember;
  prop: TClassMemberProperty;
  args: TCore_ObjectList;
  invokeResult: TRTValue;
  cd: TTypeClassDecl;
  fieldValue: TRTValue;
  conv: TRTValue;
  cv: Variant;
  st: TTypeDecl;
  sv: string;
  ii: Integer;
begin
  if (target is TIdentExpr) and (AValue <> nil) then
    begin
      { `with` members shadow everything else, including Self properties. }
      if AssignToWithMember(TIdentExpr(target).Name, AValue) then
          Exit;
      if CurrentSelf <> nil then
        begin
          member := FindClassMemberOf(CurrentSelf.ObjectRef.ClassDecl,
            TIdentExpr(target).Name);
          if member is TClassMemberProperty then
            begin
              SetObjectPropertyValue(CurrentSelf, TClassMemberProperty(member), AValue);
              Exit;
            end;
        end;
      if CurrentClass <> nil then
        begin
          member := FindClassMemberOf(CurrentClass, TIdentExpr(target).Name);
          if (member is TClassMemberProperty) and
            TClassMemberProperty(member).IsClassProperty then
            begin
              SetStaticPropertyValue(CurrentClass, TClassMemberProperty(member), AValue);
              Exit;
            end;
        end;
    end;
  if (target is TFieldExpr) and (AValue <> nil) then
    begin
      fe := TFieldExpr(target);
      base := Eval(fe.Base);
      try
        if (base <> nil) and (base.TypeRef is TTypeClassDecl) and (not base.IsObject) then
          begin
            cd := TTypeClassDecl(base.TypeRef);
            member := FindClassMemberOf(cd, fe.FieldName);
            if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
              begin
                fieldValue := FindStaticFieldRef(cd, fe.FieldName, True);
                if fieldValue <> nil then
                    fieldValue.AssignFrom(AValue);
                Exit;
              end
            else if (member is TClassMemberProperty) and
              TClassMemberProperty(member).IsClassProperty then
              begin
                SetStaticPropertyValue(cd, TClassMemberProperty(member), AValue);
                Exit;
              end;
          end;
        if (base <> nil) and base.IsObject then
          begin
            if base.ObjectRef.ClassDecl.IsHostClass then
              begin
                member := FindClassMemberOf(base.ObjectRef.ClassDecl, fe.FieldName);
                if member is TClassMemberProperty then
                    SetHostProperty(base.ObjectRef.ClassDecl, base.ObjectRef.Instance,
                        fe.FieldName, 0, False, AValue);
                Exit;
              end;
            member := FindClassMemberOf(base.ObjectRef.ClassDecl, fe.FieldName);
            if member is TClassMemberProperty then
              begin
                SetObjectPropertyValue(base, TClassMemberProperty(member), AValue);
                Exit;
              end;
          end;
      finally
        DisposeObject(base);
      end;
    end;
  if (target is TIndexExpr) and (AValue <> nil) then
    begin
      base := ResolveRef(TIndexExpr(target).Base);
      if (base <> nil) and (not base.IsObject) and (base.Items = nil) and
        VarIsStr(base.Value) then
        begin
          idxv := Eval(TIndexExpr(target).Index);
          try
            ii := idxv.AsInt;
            sv := base.AsString.Text;
            if (ii >= 1) and (ii <= Length(sv)) then
              begin
                if Length(AValue.AsString.Text) <> 1 then
                  begin
                    Fail('string index assignment requires a single character');
                    Exit;
                  end;
                base.Value := Copy(sv, 1, ii - 1) + AValue.AsString.Text +
                  Copy(sv, ii + 1, Length(sv) - ii);
                Exit;
              end
            else
                Fail('string index out of range: ' + IntToStr(ii));
          finally
            DisposeObject(idxv);
          end;
          Exit;
        end;
    end;
  if (target is TIndexExpr) and (AValue <> nil) and (TIndexExpr(target).Base is TFieldExpr) then
    begin
      fe := TFieldExpr(TIndexExpr(target).Base);
      base := Eval(fe.Base);
      try
        if (base <> nil) and base.IsObject and base.ObjectRef.ClassDecl.IsHostClass then
          begin
            member := FindClassMemberOf(base.ObjectRef.ClassDecl, fe.FieldName);
            if member is TClassMemberProperty then
              begin
                idxv := Eval(TIndexExpr(target).Index);
                try
                  SetHostProperty(base.ObjectRef.ClassDecl, base.ObjectRef.Instance,
                      fe.FieldName, idxv.AsInt, True, AValue);
                finally
                  DisposeObject(idxv);
                end;
                Exit;
              end;
          end;
      finally
        DisposeObject(base);
      end;
    end;
  if (target is TIndexExpr) and (AValue <> nil) and
    (not (TIndexExpr(target).Base is TFieldExpr)) then
    begin
      base := Eval(TIndexExpr(target).Base);
      try
        if (base <> nil) and base.IsObject and base.ObjectRef.ClassDecl.IsHostClass and
          (base.ObjectRef.ClassDecl.DefaultProperty <> nil) then
          begin
            idxv := Eval(TIndexExpr(target).Index);
            try
              SetHostProperty(base.ObjectRef.ClassDecl, base.ObjectRef.Instance,
                  base.ObjectRef.ClassDecl.DefaultProperty.Name, idxv.AsInt, True, AValue);
            finally
              DisposeObject(idxv);
            end;
            Exit;
          end;
      finally
        DisposeObject(base);
      end;
    end;
  r := ResolveRef(target);
  if r = nil then
      Exit;
  if (r.DeclaredType is TTypeArrayDecl) and (AValue.CtorItems <> nil) then
    begin
      conv := CreateCheckedValue(r.DeclaredType, AValue, 'array constructor');
      if conv <> nil then
        try
          r.AssignFrom(conv);
        finally
          DisposeObject(conv);
        end;
      Exit;
    end;
  if not CanAssignValue(r, AValue) then
    begin
      Fail('incompatible types: cannot assign ' + TypeDeclName(AValue.TypeRef) +
        ' to ' + TypeDeclName(r.DeclaredType));
      Exit;
    end;
  st := ResolveTypeDecl(AValue.TypeRef);
  if (AValue.ObjectRef <> nil) or (AValue.Items <> nil) or (AValue.Fields <> nil) or
    (st is TTypeArrayDecl) or (st is TTypeRecordDecl) or (st is TTypeClassDecl) then
      r.AssignFrom(AValue)
  else if CoerceValue(r.DeclaredType, AValue, cv) then
      r.Value := cv
  else
      Fail('incompatible types: cannot assign ' + TypeDeclName(AValue.TypeRef) +
        ' to ' + TypeDeclName(r.DeclaredType));
end;

procedure TRTInterpreter.ResizeDynamicArray(ATarget: TRTValue; ANewLength: Integer);
var
  d: TTypeArrayDecl;
  v: TRTValue;
begin
  if ATarget = nil then
      Exit;
  d := nil;
  if ATarget.TypeRef is TTypeArrayDecl then
      d := TTypeArrayDecl(ATarget.TypeRef);
  if d = nil then
    begin
      Fail('SetLength requires a dynamic array');
      Exit;
    end;
  if not d.IsDynamic then
    begin
      Fail('SetLength requires a dynamic array');
      Exit;
    end;
  if ANewLength < 0 then
    begin
      Fail('SetLength length cannot be negative');
      Exit;
    end;
  if ATarget.Items = nil then
      ATarget.Items := TCore_ObjectList.Create(True);
  while ATarget.Items.Count > ANewLength do
      ATarget.Items.Delete(ATarget.Items.Count - 1);
  while ATarget.Items.Count < ANewLength do
    begin
      if (d <> nil) and (d.ElementType <> nil) then
          v := CreateDefaultValue(d.ElementType)
      else
          v := TRTValue.Create(Null);
      ATarget.Items.Add(v);
    end;
  ATarget.ArrayLow := 0;
  ATarget.ArrayHigh := ANewLength - 1;
end;

procedure TRTInterpreter.ResizeDynamicArrayDims(ATarget: TRTValue;
  const ADims: array of Int64; ADimIndex: Integer);
var
  d: TTypeArrayDecl;
  et: TTypeDecl;
  child: TRTValue;
  i: Integer;
begin
  if (ATarget = nil) or (ADimIndex < 0) or (ADimIndex >= Length(ADims)) then
      Exit;
  if ADims[ADimIndex] > High(Integer) then
    begin
      Fail('SetLength length exceeds Integer range');
      Exit;
    end;
  ResizeDynamicArray(ATarget, Integer(ADims[ADimIndex]));
  if ControlFlow <> cfNone then
      Exit;
  if ATarget.TypeRef is TTypeArrayDecl then
      d := TTypeArrayDecl(ATarget.TypeRef)
  else
      d := nil;
  if d = nil then
    begin
      Fail('SetLength requires an array');
      Exit;
    end;
  if ADimIndex = High(ADims) then
      Exit;
  et := ResolveTypeDecl(d.ElementType);
  if not (et is TTypeArrayDecl) then
    begin
      Fail('SetLength dimension count exceeds array rank');
      Exit;
    end;
  if TTypeArrayDecl(et).IsDynamic = False then
    begin
      Fail('SetLength dimension is not dynamic');
      Exit;
    end;
  for i := 0 to ATarget.Items.Count - 1 do
    begin
      child := TRTValue(ATarget.Items[i]);
      ResizeDynamicArrayDims(child, ADims, ADimIndex + 1);
      if ControlFlow <> cfNone then
          Exit;
    end;
end;

function BuiltinArgInt(Args: TCore_ObjectList; AIndex: Integer;
  ADefault: Int64 = 0): Int64;
begin
  if (Args <> nil) and (AIndex >= 0) and (AIndex < Args.Count) and
     (TRTValue(Args[AIndex]) <> nil) then
      Result := TRTValue(Args[AIndex]).AsInt
  else
      Result := ADefault;
end;

function BuiltinArgFloat(Args: TCore_ObjectList; AIndex: Integer;
  ADefault: Double = 0): Double;
begin
  if (Args <> nil) and (AIndex >= 0) and (AIndex < Args.Count) and
     (TRTValue(Args[AIndex]) <> nil) then
      Result := TRTValue(Args[AIndex]).AsFloat
  else
      Result := ADefault;
end;

function BuiltinArgStr(Args: TCore_ObjectList; AIndex: Integer;
  const ADefault: string = ''): string;
begin
  if (Args <> nil) and (AIndex >= 0) and (AIndex < Args.Count) and
     (TRTValue(Args[AIndex]) <> nil) then
      Result := TRTValue(Args[AIndex]).AsString.Text
  else
      Result := ADefault;
end;

function TRTInterpreter.InvokeBuiltin(const AName: TP_String; Args: TCore_ObjectList): TRTValue;
var
  i: Integer;
  s: string;
  v: TRTValue;
begin
  if SameText(AName.Text, 'WriteLn') or SameText(AName.Text, 'Write') then
    begin
      s := '';
      for i := 0 to Args.Count - 1 do
        begin
          v := TRTValue(Args[i]);
          if v <> nil then
              s := s + v.AsString.Text;
        end;
      if SameText(AName.Text, 'WriteLn') then
          s := s + #13#10;
      if Assigned(OnOutput) then
          OnOutput(s);
      if Assigned(OnOutputMethod) then
          OnOutputMethod(s);
      Result := TRTValue.Create(Null);
      Exit;
    end;

  if SameText(AName.Text, 'IntToStr') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(IntToStr(TRTValue(Args[0]).AsInt))
      else
          Result := TRTValue.Create('');
      Exit;
    end;

  if SameText(AName.Text, 'StrToInt') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(StrToInt64Def(TRTValue(Args[0]).AsString.Text, 0))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Length') then
    begin
      if Args.Count > 0 then
        begin
          v := TRTValue(Args[0]);
          if v.Items <> nil then
              Result := TRTValue.Create(Int64(v.Items.Count))
          else
              Result := TRTValue.Create(Int64(Length(v.AsString.Text)));
        end
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Ord') then
    begin
      if Args.Count > 0 then
        begin
          v := TRTValue(Args[0]);
          if VarIsStr(v.Value) and (Length(v.AsString.Text) = 1) then
              Result := TRTValue.Create(Int64(Ord(v.AsString.Text[1])))
          else
              Result := TRTValue.Create(v.AsInt);
        end
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Chr') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(TP_String(Chr(Byte(TRTValue(Args[0]).AsInt))))
      else
          Result := TRTValue.Create('');
      Exit;
    end;

  if SameText(AName.Text, 'Abs') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(Abs(TRTValue(Args[0]).AsFloat))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Sqr') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(Sqr(TRTValue(Args[0]).AsFloat))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Min') then
    begin
      if Args.Count > 1 then
        begin
          if TRTValue(Args[0]).AsFloat <= TRTValue(Args[1]).AsFloat then
              Result := TRTValue.Create(TRTValue(Args[0]).AsFloat)
          else
              Result := TRTValue.Create(TRTValue(Args[1]).AsFloat);
        end
      else if Args.Count > 0 then
          Result := TRTValue.Create(TRTValue(Args[0]).AsFloat)
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Max') then
    begin
      if Args.Count > 1 then
        begin
          if TRTValue(Args[0]).AsFloat >= TRTValue(Args[1]).AsFloat then
              Result := TRTValue.Create(TRTValue(Args[0]).AsFloat)
          else
              Result := TRTValue.Create(TRTValue(Args[1]).AsFloat);
        end
      else if Args.Count > 0 then
          Result := TRTValue.Create(TRTValue(Args[0]).AsFloat)
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Copy') then
    begin
      if Args.Count >= 2 then
        begin
          if Args.Count >= 3 then
              Result := TRTValue.Create(TP_String(Copy(TRTValue(Args[0]).AsString.Text,
                  TRTValue(Args[1]).AsInt, TRTValue(Args[2]).AsInt)))
          else
              Result := TRTValue.Create(TP_String(Copy(TRTValue(Args[0]).AsString.Text,
                  TRTValue(Args[1]).AsInt)));
        end
      else
          Result := TRTValue.Create('');
      Exit;
    end;

  if SameText(AName.Text, 'High') then
    begin
      if (Args.Count > 0) and (TRTValue(Args[0]).TypeRef is TTypeArrayDecl) then
          Result := TRTValue.Create(Int64(TRTValue(Args[0]).ArrayHigh))
      else if (Args.Count > 0) and (TRTValue(Args[0]).TypeRef is TTypeStringDecl) then
          Result := TRTValue.Create(Int64(Length(TRTValue(Args[0]).AsString.Text)))
      else if (Args.Count > 0) and (TRTValue(Args[0]).Items <> nil) then
          Result := TRTValue.Create(Int64(TRTValue(Args[0]).ArrayHigh))
      else if Args.Count > 0 then
          Result := TRTValue.Create(Int64(Length(TRTValue(Args[0]).AsString.Text) - 1))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  if SameText(AName.Text, 'Low') then
    begin
      if (Args.Count > 0) and (TRTValue(Args[0]).TypeRef is TTypeArrayDecl) then
          Result := TRTValue.Create(Int64(TRTValue(Args[0]).ArrayLow))
      else if (Args.Count > 0) and (TRTValue(Args[0]).TypeRef is TTypeStringDecl) then
          Result := TRTValue.Create(Int64(1))
      else if (Args.Count > 0) and (TRTValue(Args[0]).Items <> nil) then
          Result := TRTValue.Create(Int64(TRTValue(Args[0]).ArrayLow))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;

  { --- math library: registered internally so scripts need no uses clause --- }
  if SameText(AName.Text, 'Sqrt') then
    begin
      Result := TRTValue.Create(Sqrt(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Power') or SameText(AName.Text, 'Pow') then
    begin
      Result := TRTValue.Create(Power(BuiltinArgFloat(Args, 0),
        BuiltinArgFloat(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'IntPower') then
    begin
      Result := TRTValue.Create(IntPower(BuiltinArgFloat(Args, 0),
        BuiltinArgInt(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'Exp') then
    begin
      Result := TRTValue.Create(Exp(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Ln') then
    begin
      Result := TRTValue.Create(Ln(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Log10') then
    begin
      Result := TRTValue.Create(Log10(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Log2') then
    begin
      Result := TRTValue.Create(Log2(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Sin') then
    begin
      Result := TRTValue.Create(Sin(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Cos') then
    begin
      Result := TRTValue.Create(Cos(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Tan') then
    begin
      Result := TRTValue.Create(Tan(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'ArcSin') then
    begin
      Result := TRTValue.Create(ArcSin(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'ArcCos') then
    begin
      Result := TRTValue.Create(ArcCos(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'ArcTan') then
    begin
      Result := TRTValue.Create(ArcTan(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'ArcTan2') then
    begin
      Result := TRTValue.Create(ArcTan2(BuiltinArgFloat(Args, 1),
        BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Floor') then
    begin
      Result := TRTValue.Create(Int64(Floor(BuiltinArgFloat(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Ceil') then
    begin
      Result := TRTValue.Create(Int64(Ceil(BuiltinArgFloat(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Trunc') then
    begin
      Result := TRTValue.Create(Int64(Trunc(BuiltinArgFloat(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Round') then
    begin
      Result := TRTValue.Create(Int64(Round(BuiltinArgFloat(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Frac') then
    begin
      Result := TRTValue.Create(Frac(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Int') then
    begin
      Result := TRTValue.Create(Int(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'Pi') then
    begin
      Result := TRTValue.Create(Pi);
      Exit;
    end;
  if SameText(AName.Text, 'DegToRad') then
    begin
      Result := TRTValue.Create(DegToRad(BuiltinArgFloat(Args, 0)));
      Exit;
    end;
  if SameText(AName.Text, 'RadToDeg') then
    begin
      Result := TRTValue.Create(RadToDeg(BuiltinArgFloat(Args, 0)));
      Exit;
    end;

  { --- string library --- }
  if SameText(AName.Text, 'UpperCase') then
    begin
      Result := TRTValue.Create(TP_String(UpperCase(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'LowerCase') then
    begin
      Result := TRTValue.Create(TP_String(LowerCase(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Trim') then
    begin
      Result := TRTValue.Create(TP_String(Trim(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'TrimLeft') then
    begin
      Result := TRTValue.Create(TP_String(TrimLeft(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'TrimRight') then
    begin
      Result := TRTValue.Create(TP_String(TrimRight(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'Pos') then
    begin
      Result := TRTValue.Create(Int64(Pos(BuiltinArgStr(Args, 0),
        BuiltinArgStr(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'LeftStr') then
    begin
      Result := TRTValue.Create(TP_String(LeftStr(BuiltinArgStr(Args, 0),
        BuiltinArgInt(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'RightStr') then
    begin
      Result := TRTValue.Create(TP_String(RightStr(BuiltinArgStr(Args, 0),
        BuiltinArgInt(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'MidStr') then
    begin
      Result := TRTValue.Create(TP_String(MidStr(BuiltinArgStr(Args, 0),
        BuiltinArgInt(Args, 1), BuiltinArgInt(Args, 2))));
      Exit;
    end;
  if SameText(AName.Text, 'StartsWith') then
    begin
      s := BuiltinArgStr(Args, 0);
      Result := TRTValue.Create((Length(s) >= Length(BuiltinArgStr(Args, 1))) and
        (Copy(s, 1, Length(BuiltinArgStr(Args, 1))) = BuiltinArgStr(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'EndsWith') then
    begin
      s := BuiltinArgStr(Args, 0);
      Result := TRTValue.Create((Length(s) >= Length(BuiltinArgStr(Args, 1))) and
        (Copy(s, Length(s) - Length(BuiltinArgStr(Args, 1)) + 1,
          Length(BuiltinArgStr(Args, 1))) = BuiltinArgStr(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'ContainsStr') or SameText(AName.Text, 'Contains') then
    begin
      Result := TRTValue.Create(ContainsStr(BuiltinArgStr(Args, 0),
        BuiltinArgStr(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'ReverseString') then
    begin
      Result := TRTValue.Create(TP_String(ReverseString(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'StringOfChar') then
    begin
      s := BuiltinArgStr(Args, 0);
      if s <> '' then
          Result := TRTValue.Create(TP_String(StringOfChar(s[1],
            BuiltinArgInt(Args, 1))))
      else
          Result := TRTValue.Create('');
      Exit;
    end;
  if SameText(AName.Text, 'QuotedStr') then
    begin
      Result := TRTValue.Create(TP_String(QuotedStr(BuiltinArgStr(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'StringReplace') or SameText(AName.Text, 'ReplaceStr') then
    begin
      Result := TRTValue.Create(TP_String(StringReplace(BuiltinArgStr(Args, 0),
        BuiltinArgStr(Args, 1), BuiltinArgStr(Args, 2), [rfReplaceAll])));
      Exit;
    end;
  if SameText(AName.Text, 'SameText') then
    begin
      Result := TRTValue.Create(SameText(BuiltinArgStr(Args, 0),
        BuiltinArgStr(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'CompareText') then
    begin
      Result := TRTValue.Create(Int64(CompareText(BuiltinArgStr(Args, 0),
        BuiltinArgStr(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'IntToHex') then
    begin
      Result := TRTValue.Create(TP_String(IntToHex(BuiltinArgInt(Args, 0),
        BuiltinArgInt(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'StrToIntDef') then
    begin
      Result := TRTValue.Create(StrToInt64Def(BuiltinArgStr(Args, 0),
        BuiltinArgInt(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'FloatToStr') then
    begin
      Result := TRTValue.Create(TP_String(FloatToStr(BuiltinArgFloat(Args, 0))));
      Exit;
    end;
  if SameText(AName.Text, 'StrToFloat') or SameText(AName.Text, 'StrToFloatDef') then
    begin
      Result := TRTValue.Create(StrToFloatDef(BuiltinArgStr(Args, 0),
        BuiltinArgFloat(Args, 1)));
      Exit;
    end;
  if SameText(AName.Text, 'FormatFloat') then
    begin
      Result := TRTValue.Create(TP_String(FormatFloat(BuiltinArgStr(Args, 0),
        BuiltinArgFloat(Args, 1))));
      Exit;
    end;

  { --- runtime library --- }
  if SameText(AName.Text, 'Sleep') then
    begin
      Sleep(BuiltinArgInt(Args, 0));
      Result := TRTValue.Create(Null);
      Exit;
    end;
  if SameText(AName.Text, 'Now') then
    begin
      Result := TRTValue.Create(Now);
      Exit;
    end;
  if SameText(AName.Text, 'Date') then
    begin
      Result := TRTValue.Create(Date);
      Exit;
    end;
  if SameText(AName.Text, 'Time') then
    begin
      Result := TRTValue.Create(Time);
      Exit;
    end;
  if SameText(AName.Text, 'FormatDateTime') then
    begin
      Result := TRTValue.Create(TP_String(FormatDateTime(BuiltinArgStr(Args, 0),
        BuiltinArgFloat(Args, 1))));
      Exit;
    end;
  if SameText(AName.Text, 'Random') then
    begin
      if Args.Count > 0 then
          Result := TRTValue.Create(EngineRandomRange(BuiltinArgInt(Args, 0)))
      else
          Result := TRTValue.Create(EngineRandom);
      Exit;
    end;
  if SameText(AName.Text, 'Randomize') then
    begin
      EngineRandomize;
      Result := TRTValue.Create(Null);
      Exit;
    end;
  if SameText(AName.Text, 'ThreadID') then
    begin
      Result := TRTValue.Create(Int64(TThread.CurrentThread.ThreadID));
      Exit;
    end;
  if SameText(AName.Text, 'Assigned') then
    begin
      v := nil;
      if Args.Count > 0 then
          v := TRTValue(Args[0]);
      Result := TRTValue.Create((v <> nil) and (not VarIsNull(v.Value)));
      Exit;
    end;
  if SameText(AName.Text, 'GetArrayLength') then
    begin
      if (Args.Count > 0) and (TRTValue(Args[0]).Items <> nil) then
          Result := TRTValue.Create(Int64(TRTValue(Args[0]).Items.Count))
      else
          Result := TRTValue.Create(Int64(0));
      Exit;
    end;
  if SameText(AName.Text, 'MakeException') then
    begin
      { Script-side exception construction without a class declaration:
        E := MakeException('EMyError', 'message') then raise E. }
      Result := BuildExceptionValue(TP_String(BuiltinArgStr(Args, 0)),
        TP_String(BuiltinArgStr(Args, 1)), 0);
      Exit;
    end;

  Result := nil;
end;

function IsBuiltinExceptionType(const AName: string): Boolean;
{ Exception class names the engine accepts without a declaration. An explicit
  list on purpose: suffix matching would hijack user classes called *Error. }
const
  Names: array[0..10] of string = (
    'Exception', 'EScriptError', 'EScriptException', 'ERuntimeError',
    'EConvertError', 'EDivByZero', 'ERangeError', 'EIndexError',
    'EHostError', 'EIntOverflow', 'EInvalidCast');
var
  i: Integer;
begin
  Result := False;
  for i := Low(Names) to High(Names) do
    if SameText(AName, Names[i]) then
        Exit(True);
end;

function TRTInterpreter.Eval(expr: TExpression): TRTValue;
{ Identifier resolution order is part of the language contract:
  local scope -> self instance field/property -> class property/static field
  -> script globals -> zero-argument function result -> type/class name. }
var
  a, b: TRTValue;
  op: string;
  exMsg: string;
  i: Integer;
  args: TCore_ObjectList;
  refs: TCore_ObjectList;
  call: TCallExpr;
  id: TIdentExpr;
  fe: TFieldExpr;
  cd: TTypeClassDecl;
  rd: TTypeRecordDecl;
  md: TMethodDecl;
  meth: TClassMethod;
  typeDecl: TTypeDecl;
  member: TClassMember;
  v, r, objv, idxv: TRTValue;
  baseRef: TRTValue;
  delta: Int64;
  nilVar: Boolean;
  scriptCall: Boolean;
  mask, n, lo, hi: Int64;
  itemExpr: TExpression;
  isSetOp: Boolean;
  ctorItems: TCore_ObjectList;
  ctorValid: Boolean;
begin
  Result := nil;
  if expr = nil then
      Exit;

  if expr is TIntExpr then
      Result := TRTValue.Create(TIntExpr(expr).Value)
  else if expr is TFloatExpr then
      Result := TRTValue.Create(TFloatExpr(expr).Value)
  else if expr is TStringExpr then
      Result := TRTValue.Create(TStringExpr(expr).Value.Text)
  else if expr is TSetExpr then
    begin
      mask := 0;
      ctorItems := TCore_ObjectList.Create(True);
      ctorValid := True;
      for i := 0 to TSetExpr(expr).Items.Count - 1 do
        begin
          itemExpr := TExpression(TSetExpr(expr).Items[i]);
          if (itemExpr is TBinaryExpr) and
            SameText(TBinaryExpr(itemExpr).Op.Text, '..') then
            begin
              ctorValid := False;
              a := Eval(TBinaryExpr(itemExpr).Left);
              b := Eval(TBinaryExpr(itemExpr).Right);
              try
                lo := a.AsInt;
                hi := b.AsInt;
                if hi > 63 then
                    hi := 63;
                if lo < 0 then
                    lo := 0;
                for n := lo to hi do
                    mask := mask or (Int64(1) shl n);
              finally
                DisposeObject(a);
                DisposeObject(b);
              end;
            end
          else
            begin
              a := Eval(itemExpr);
              try
                n := a.AsInt;
                if (n >= 0) and (n <= 63) then
                    mask := mask or (Int64(1) shl n);
                ctorItems.Add(a.Clone);
              finally
                DisposeObject(a);
              end;
            end;
        end;
      Result := TRTValue.Create(mask);
      Result.IsSetValue := True;
      if ctorValid then
          Result.CtorItems := ctorItems
      else
          DisposeObject(ctorItems);
    end
  else if expr is TBoolExpr then
      Result := TRTValue.Create(TBoolExpr(expr).Value)
  else if expr is TNilExpr then
      Result := TRTValue.Create(Null)
  else if expr is TInheritedExpr then
    begin
      InvokeInherited(TInheritedExpr(expr).MethodName, TInheritedExpr(expr).Args, Result);
    end
  else if expr is TIdentExpr then
      Result := LoadIdentifier(TIdentExpr(expr).Name)
  else if expr is TUnaryExpr then
    begin
      a := Eval(TUnaryExpr(expr).Operand);
      try
        op := TUnaryExpr(expr).Op.Text;
        if SameText(op, 'not') then
          begin
            if ZPSIsBoolValue(a.Value) then
                Result := TRTValue.Create(not a.AsBool)
            else
                Result := TRTValue.Create(not a.AsInt);
          end
        else if SameText(op, '-') then
          begin
            if IsFloatVariant(a.Value) then
                Result := TRTValue.Create(-a.AsFloat)
            else
                Result := TRTValue.Create(-a.AsInt);
          end
        else if SameText(op, '+') then
            Result := TRTValue.Create(a.Value)
        else
            Result := TRTValue.Create(Null);
      finally
        DisposeObject(a);
      end;
    end
  else if expr is TBinaryExpr then
    begin
      a := Eval(TBinaryExpr(expr).Left);
      b := nil;
      try
        op := TBinaryExpr(expr).Op.Text;
        if SameText(op, 'and') and ZPSIsBoolValue(a.Value) then
          begin
            if a.AsBool then
                b := Eval(TBinaryExpr(expr).Right);
            if b <> nil then
                Result := TRTValue.Create(a.AsBool and b.AsBool)
            else
                Result := TRTValue.Create(False);
          end
        else if SameText(op, 'or') and ZPSIsBoolValue(a.Value) then
          begin
            if not a.AsBool then
                b := Eval(TBinaryExpr(expr).Right);
            if b <> nil then
                Result := TRTValue.Create(a.AsBool or b.AsBool)
            else
                Result := TRTValue.Create(True);
          end
        else if SameText(op, 'and') then
          begin
            b := Eval(TBinaryExpr(expr).Right);
            if ZPSIsBoolValue(a.Value) and ZPSIsBoolValue(b.Value) then
                Result := TRTValue.Create(a.AsBool and b.AsBool)
            else
                Result := TRTValue.Create(a.AsInt and b.AsInt);
          end
        else if SameText(op, 'or') then
          begin
            b := Eval(TBinaryExpr(expr).Right);
            if ZPSIsBoolValue(a.Value) and ZPSIsBoolValue(b.Value) then
                Result := TRTValue.Create(a.AsBool or b.AsBool)
            else
                Result := TRTValue.Create(a.AsInt or b.AsInt);
          end
        else if SameText(op, 'xor') then
          begin
            b := Eval(TBinaryExpr(expr).Right);
            if ZPSIsBoolValue(a.Value) and ZPSIsBoolValue(b.Value) then
                Result := TRTValue.Create(a.AsBool xor b.AsBool)
            else
                Result := TRTValue.Create(a.AsInt xor b.AsInt);
          end
        else
          begin
            b := Eval(TBinaryExpr(expr).Right);
            if SameText(op, '+') then
          begin
            if ZPSIsSetValue(a) or ZPSIsSetValue(b) then
              begin
                Result := TRTValue.Create(a.AsInt or b.AsInt);
                Result.IsSetValue := True;
              end
            else if VarIsStr(a.Value) or VarIsStr(b.Value) then
                Result := TRTValue.Create(a.AsString.Text + b.AsString.Text)
            else if VarIsFloat(a.Value) or VarIsFloat(b.Value) then
                Result := TRTValue.Create(a.AsFloat + b.AsFloat)
            else
                Result := TRTValue.Create(a.AsInt + b.AsInt);
          end
        else if SameText(op, '-') then
          begin
            if ZPSIsSetValue(a) or ZPSIsSetValue(b) then
              begin
                Result := TRTValue.Create(a.AsInt and (not b.AsInt));
                Result.IsSetValue := True;
              end
            else if VarIsFloat(a.Value) or VarIsFloat(b.Value) then
                Result := TRTValue.Create(a.AsFloat - b.AsFloat)
            else
                Result := TRTValue.Create(a.AsInt - b.AsInt);
          end
        else if SameText(op, '*') then
          begin
            if ZPSIsSetValue(a) or ZPSIsSetValue(b) then
              begin
                Result := TRTValue.Create(a.AsInt and b.AsInt);
                Result.IsSetValue := True;
              end
            else if VarIsFloat(a.Value) or VarIsFloat(b.Value) then
                Result := TRTValue.Create(a.AsFloat * b.AsFloat)
            else
                Result := TRTValue.Create(a.AsInt * b.AsInt);
          end
        else if SameText(op, '/') then
          begin
            if b.AsFloat = 0 then
              begin
                Fail('division by zero');
                Result := TRTValue.Create(Null);
              end
            else
                Result := TRTValue.Create(a.AsFloat / b.AsFloat);
          end
        else if SameText(op, 'div') then
          begin
            if b.AsInt = 0 then
              begin
                Fail('division by zero');
                Result := TRTValue.Create(Null);
              end
            else
                Result := TRTValue.Create(a.AsInt div b.AsInt);
          end
        else if SameText(op, 'mod') then
          begin
            if b.AsInt = 0 then
              begin
                Fail('division by zero');
                Result := TRTValue.Create(Null);
              end
            else
                Result := TRTValue.Create(a.AsInt mod b.AsInt);
          end
        else if SameText(op, 'shl') then
            Result := TRTValue.Create(a.AsInt shl b.AsInt)
        else if SameText(op, 'shr') then
            Result := TRTValue.Create(a.AsInt shr b.AsInt)
        else if SameText(op, '=') then
            Result := TRTValue.Create(ValuesComparable(a, b) and
              (CompareValues(a, b) = 0))
        else if SameText(op, '<>') then
            Result := TRTValue.Create((not ValuesComparable(a, b)) or
              (CompareValues(a, b) <> 0))
        else if SameText(op, '<') then
            Result := TRTValue.Create(ValuesComparable(a, b) and
              (CompareValues(a, b) < 0))
        else if SameText(op, '>') then
            Result := TRTValue.Create(ValuesComparable(a, b) and
              (CompareValues(a, b) > 0))
        else if SameText(op, '<=') then
            Result := TRTValue.Create(ValuesComparable(a, b) and
              (CompareValues(a, b) <= 0))
        else if SameText(op, '>=') then
            Result := TRTValue.Create(ValuesComparable(a, b) and
              (CompareValues(a, b) >= 0))
            else if SameText(op, 'in') then
              begin
                if VarIsStr(a.Value) and (Length(a.AsString.Text) = 1) then
                    n := Ord(a.AsString.Text[1])
                else
                    n := a.AsInt;
                if (n >= 0) and (n <= 63) then
                    Result := TRTValue.Create((b.AsInt and (Int64(1) shl n)) <> 0)
                else
                    Result := TRTValue.Create(False);
              end
            else
                Result := TRTValue.Create(Null);
          end;
      finally
        DisposeObject(a);
        DisposeObject(b);
      end;
    end
  else if expr is TCallExpr then
    begin
      call := TCallExpr(expr);
      if (call.Callee <> nil) and (call.Callee is TIdentExpr) then
        begin
          id := TIdentExpr(call.Callee);
          if SameText(id.Name.Text, 'Inc') or SameText(id.Name.Text, 'Dec') then
            begin
              if call.Args.Count > 0 then
                begin
                  r := ResolveRef(TExpression(call.Args[0]));
                  delta := 1;
                  if call.Args.Count > 1 then
                    begin
                      b := Eval(TExpression(call.Args[1]));
                      try
                        delta := b.AsInt;
                      finally
                        DisposeObject(b);
                      end;
                    end;
                  if r <> nil then
                    begin
                      if SameText(id.Name.Text, 'Dec') then
                          r.Value := r.AsInt - delta
                      else
                          r.Value := r.AsInt + delta;
                    end;
                end;
              Result := TRTValue.Create(Null);
            end
          else
            begin
              args := TCore_ObjectList.Create(True);
              refs := TCore_ObjectList.Create(False);
              scriptCall := False;
              try
                for i := 0 to call.Args.Count - 1 do
                  begin
                    if (TExpression(call.Args[i]) is TIdentExpr) and
                      CurrentScope.Exists(TIdentExpr(TExpression(call.Args[i])).Name) then
                        refs.Add(ResolveRef(TExpression(call.Args[i])))
                    else if (TExpression(call.Args[i]) is TIndexExpr) and
                      (TIndexExpr(TExpression(call.Args[i])).Base is TIdentExpr) then
                      begin
                        baseRef := ResolveRef(TIndexExpr(TExpression(call.Args[i])).Base);
                        if (baseRef <> nil) and (baseRef.Items <> nil) then
                            refs.Add(ResolveRef(TExpression(call.Args[i])))
                        else
                            refs.Add(nil);
                      end
                    else if TExpression(call.Args[i]) is TFieldExpr then
                        refs.Add(ResolveRef(TExpression(call.Args[i])))
                    else
                        refs.Add(nil);
                    args.Add(Eval(TExpression(call.Args[i])));
                  end;
                if ControlFlow <> cfNone then
                  begin
                    Result := TRTValue.Create(Null);
                    Exit;
                  end;
                Result := InvokeBuiltin(id.Name, args);
                { A method of an active `with` context outranks the current
                  class and unit-level routines. }
                if (Result = nil) and (FWithStack <> nil) and (FWithStack.Count > 0)
                  and InvokeWithMemberCall(id.Name, args, refs, Result) then
                    scriptCall := True;
                if Result = nil then
                  begin
                    meth := nil;
                    if CurrentClass <> nil then
                        meth := FindClassMethodOf(CurrentClass, id.Name);
                    if meth <> nil then
                      begin
                        Result := InvokeClassMethod(meth, args, CurrentSelf, CurrentClass, refs);
                        { Class methods own var/out copy-back. Do not run the
                          generic post-call writeback, which would restore the
                          pre-call values from args[]. }
                        scriptCall := True;
                      end
                    else
                      begin
                        md := FindMethod(id.Name);
                        if md <> nil then
                          begin
                            Result := InvokeScriptMethod(md, args, refs);
                            scriptCall := True;
                          end
                        else if Assigned(HostCall) then
                            Result := HostCall(id.Name, args);
                      end;
                    if Result = nil then
                        Result := TRTValue.Create(Null);
                  end;
                if not scriptCall then
                  for i := 0 to args.Count - 1 do
                    if (refs[i] <> nil) and (args[i] <> nil) then
                        TRTValue(refs[i]).AssignFrom(TRTValue(args[i]));
              finally
                DisposeObject(refs);
                DisposeObject(args);
              end;
            end;
        end
      else if (call.Callee <> nil) and (call.Callee is TFieldExpr) then
        begin
          fe := TFieldExpr(call.Callee);
          { Builtin exception construction: Exception.Create('msg') and
            ESomeError.Create('msg') are interpreted before identifier
            resolution because those names are not declared classes. A
            user-declared type with the same name still wins. }
          if (fe.Base is TIdentExpr) and SameText(fe.FieldName.Text, 'Create') and
            IsBuiltinExceptionType(TIdentExpr(fe.Base).Name.Text) and
            ((Engine = nil) or
             (Engine.FindOverType(TIdentExpr(fe.Base).Name, True, True) = nil)) then
            begin
              exMsg := '';
              if (call.Args <> nil) and (call.Args.Count > 0) then
                begin
                  v := Eval(TExpression(call.Args[0]));
                  try
                    exMsg := v.AsString.Text;
                  finally
                    DisposeObject(v);
                  end;
                end;
              Result := BuildExceptionValue(TIdentExpr(fe.Base).Name, TP_String(exMsg), 0);
              Exit;
            end;
          a := Eval(fe.Base);
          args := TCore_ObjectList.Create(True);
          refs := TCore_ObjectList.Create(False);
          try
            for i := 0 to call.Args.Count - 1 do
              begin
                refs.Add(ResolveArgumentRef(TExpression(call.Args[i])));
                args.Add(Eval(TExpression(call.Args[i])));
              end;
            nilVar := False;
            if (a <> nil) and (a.TypeRef is TTypeClassDecl) and (not a.IsObject) then
              if fe.Base is TIdentExpr then
                if FindLocalStorage(TIdentExpr(fe.Base).Name) <> nil then
                    nilVar := True;
            if nilVar then
              begin
                Fail('object is nil: ' + TIdentExpr(fe.Base).Name.Text);
                Result := TRTValue.Create(Null);
              end
            else if (a <> nil) and (a.TypeRef is TTypeClassDecl) and (not a.IsObject) then
              begin
                cd := TTypeClassDecl(a.TypeRef);
                if cd.IsHostClass then
                  begin
                    if SameText(fe.FieldName.Text, 'Create') then
                        Result := CreateHostObject(cd, args)
                    else
                        Result := InvokeHostMethod(cd, nil, fe.FieldName, args);
                  end
                else
                  begin
                    member := FindClassMemberOf(cd, fe.FieldName);
                    if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
                      begin
                        v := FindStaticFieldRef(cd, fe.FieldName, True);
                        if v <> nil then
                            Result := v.Clone
                        else
                            Result := TRTValue.Create(Null);
                      end
                    else if (member is TClassMemberProperty) and
                      TClassMemberProperty(member).IsClassProperty then
                      begin
                        v := GetStaticPropertyValue(cd, TClassMemberProperty(member));
                        if v <> nil then
                            Result := v.Clone
                        else
                            Result := TRTValue.Create(Null);
                      end
                    else
                      begin
                        meth := FindClassMethodOf(cd, fe.FieldName);
                        if (meth <> nil) and (cmdConstructor in meth.ClassMethodTypes) then
                            Result := ConstructScriptObject(cd, args)
                        else if (meth = nil) and SameText(fe.FieldName.Text, 'Create') then
                            Result := ConstructScriptObject(cd, args)
                        else if meth <> nil then
                            Result := InvokeClassMethod(meth, args, nil, cd, refs)
                        else
                            Result := TRTValue.Create(Null);
                      end;
                  end;
              end
            else if (a <> nil) and (a.TypeRef is TTypeRecordDecl) then
              begin
                rd := TTypeRecordDecl(a.TypeRef);
                meth := FindRecordMethod(rd, fe.FieldName);
                if meth <> nil then
                    Result := InvokeRecordMethod(meth, a, args)
                else
                  begin
                    Fail('record member not found: ' + fe.FieldName.Text);
                    Result := TRTValue.Create(Null);
                  end;
              end
            else if (a <> nil) and a.IsObject then
              begin
                if (a.ObjectRef <> nil) and a.ObjectRef.Freed then
                  begin
                    Fail('object is freed: ' + fe.FieldName.Text);
                    Result := TRTValue.Create(Null);
                  end
                else if SameText(fe.FieldName.Text, 'Free') then
                  begin
                    a.ObjectRef.DestroyInstance;
                    Result := TRTValue.Create(Null);
                  end
                else
                  begin
                    member := FindClassMemberOf(a.ObjectRef.ClassDecl, fe.FieldName);
                    if member is TClassMethod then
                      begin
                        if a.ObjectRef.ClassDecl.IsHostClass then
                            Result := InvokeHostMethod(a.ObjectRef.ClassDecl, a.ObjectRef.Instance, fe.FieldName, args)
                        else
                            Result := InvokeClassMethod(TClassMethod(member), args, a, nil, refs);
                      end
                    else if a.ObjectRef.ClassDecl.IsHostClass then
                      begin
                        Fail('host member not found: ' + fe.FieldName.Text);
                        Result := TRTValue.Create(Null);
                      end
                    else
                        Result := TRTValue.Create(Null);
                  end;
              end
            else
                Result := TRTValue.Create(Null);
          finally
            DisposeObject(refs);
            DisposeObject(a);
            DisposeObject(args);
          end;
        end
      else
          Result := TRTValue.Create(Null);
    end
  else if expr is TFieldExpr then
    begin
      a := Eval(TFieldExpr(expr).Base);
      try
        nilVar := False;
        if (a <> nil) and (a.TypeRef is TTypeClassDecl) and (not a.IsObject) then
          if TFieldExpr(expr).Base is TIdentExpr then
            if FindLocalStorage(TIdentExpr(TFieldExpr(expr).Base).Name) <> nil then
                nilVar := True;
        if nilVar then
          begin
            Fail('object is nil: ' + TIdentExpr(TFieldExpr(expr).Base).Name.Text);
            Result := TRTValue.Create(Null);
          end
        else if (a <> nil) and (a.TypeRef is TTypeRecordDecl) then
          begin
            rd := TTypeRecordDecl(a.TypeRef);
            meth := FindRecordMethod(rd, TFieldExpr(expr).FieldName);
            if meth <> nil then
                Result := InvokeRecordMethod(meth, a, nil)
            else
              begin
                v := a.GetField(TFieldExpr(expr).FieldName);
                if v <> nil then
                    Result := v.Clone
                else
                    Result := TRTValue.Create(Null);
              end;
          end
        else if (a <> nil) and a.IsObject then
          begin
            if (a.ObjectRef <> nil) and a.ObjectRef.Freed then
              begin
                Fail('object is freed: ' + TFieldExpr(expr).FieldName.Text);
                Result := TRTValue.Create(Null);
              end
            else
              begin
                member := FindClassMemberOf(a.ObjectRef.ClassDecl, TFieldExpr(expr).FieldName);
                if SameText(TFieldExpr(expr).FieldName.Text, 'Free') then
                  begin
                    meth := FindClassMethodOf(a.ObjectRef.ClassDecl, TP_String('Destroy'));
                    if meth <> nil then
                        InvokeClassMethod(meth, nil, a, meth.Owner);
                    a.ObjectRef.DestroyInstance;
                    Result := TRTValue.Create(Null);
                  end
                else if member is TClassMemberProperty then
                  begin
                    if a.ObjectRef.ClassDecl.IsHostClass then
                        v := GetHostProperty(a.ObjectRef.ClassDecl, a.ObjectRef.Instance,
                            TFieldExpr(expr).FieldName, 0, False)
                    else
                        v := GetObjectPropertyValue(a, TClassMemberProperty(member));
                    if v <> nil then
                        Result := v.Clone
                    else
                        Result := TRTValue.Create(Null);
                  end
                else if member is TClassMethod then
                  begin
                    if a.ObjectRef.ClassDecl.IsHostClass then
                        Result := InvokeHostMethod(a.ObjectRef.ClassDecl, a.ObjectRef.Instance,
                            TFieldExpr(expr).FieldName, nil)
                    else
                        Result := InvokeClassMethod(TClassMethod(member), nil, a);
                  end
                else if a.ObjectRef.ClassDecl.IsHostClass then
                  begin
                    Fail('host member not found: ' + TFieldExpr(expr).FieldName.Text);
                    Result := TRTValue.Create(Null);
                  end
                else
                  begin
                    v := GetObjectFieldValue(a, TFieldExpr(expr).FieldName, True);
                    if v <> nil then
                        Result := v.Clone
                    else
                        Result := TRTValue.Create(Null);
                  end;
              end;
          end
        else if (a <> nil) and (a.TypeRef is TTypeClassDecl) and (not a.IsObject) then
          begin
            cd := TTypeClassDecl(a.TypeRef);
            member := FindClassMemberOf(cd, TFieldExpr(expr).FieldName);
            if (member is TClassMemberField) and TClassMemberField(member).IsClassVar then
              begin
                v := FindStaticFieldRef(cd, TFieldExpr(expr).FieldName, True);
                if v <> nil then
                    Result := v.Clone
                else
                    Result := TRTValue.Create(Null);
              end
            else if (member is TClassMemberProperty) and
              TClassMemberProperty(member).IsClassProperty then
              begin
                v := GetStaticPropertyValue(cd, TClassMemberProperty(member));
                if v <> nil then
                    Result := v.Clone
                else
                    Result := TRTValue.Create(Null);
              end
            else if cd.IsHostClass then
              begin
                if SameText(TFieldExpr(expr).FieldName.Text, 'Create') then
                    Result := CreateHostObject(cd, nil)
                else
                    Result := InvokeHostMethod(cd, nil, TFieldExpr(expr).FieldName, nil);
              end
            else
              begin
                meth := FindClassMethodOf(cd, TFieldExpr(expr).FieldName);
                if (meth <> nil) and (cmdConstructor in meth.ClassMethodTypes) then
                    Result := ConstructScriptObject(cd, nil)
                else if (meth = nil) and SameText(TFieldExpr(expr).FieldName.Text, 'Create') then
                    Result := ConstructScriptObject(cd, nil)
                else if meth <> nil then
                    Result := InvokeClassMethod(meth, nil, nil)
                else
                    Result := TRTValue.Create(Null);
              end;
          end
        else if a <> nil then
          begin
            v := a.GetField(TFieldExpr(expr).FieldName);
            if v <> nil then
                Result := v.Clone
            else
                Result := TRTValue.Create(Null);
          end
        else
            Result := TRTValue.Create(Null);
      finally
        DisposeObject(a);
      end;
    end
  else if expr is TIndexExpr then
    begin
      if TIndexExpr(expr).Base is TFieldExpr then
        begin
          fe := TFieldExpr(TIndexExpr(expr).Base);
          objv := Eval(fe.Base);
          try
            if (objv <> nil) and objv.IsObject and objv.ObjectRef.ClassDecl.IsHostClass then
              begin
                member := FindClassMemberOf(objv.ObjectRef.ClassDecl, fe.FieldName);
                if member is TClassMemberProperty then
                  begin
                    idxv := Eval(TIndexExpr(expr).Index);
                    try
                      Result := GetHostProperty(objv.ObjectRef.ClassDecl, objv.ObjectRef.Instance,
                          fe.FieldName, idxv.AsInt, True);
                    finally
                      DisposeObject(idxv);
                    end;
                    if Result = nil then
                        Result := TRTValue.Create(Null);
                    Exit;
                  end;
              end;
          finally
            DisposeObject(objv);
          end;
        end;
      a := Eval(TIndexExpr(expr).Base);
      b := Eval(TIndexExpr(expr).Index);
      try
        i := b.AsInt;
        if (a <> nil) and a.IsObject and a.ObjectRef.ClassDecl.IsHostClass and
          (a.ObjectRef.ClassDecl.DefaultProperty <> nil) then
          begin
            Result := GetHostProperty(a.ObjectRef.ClassDecl, a.ObjectRef.Instance,
                a.ObjectRef.ClassDecl.DefaultProperty.Name, i, True);
            if Result = nil then
                Result := TRTValue.Create(Null);
          end
        else if (a <> nil) and (not a.IsObject) and (a.Items = nil) and
          VarIsStr(a.Value) then
          begin
            if (i >= 1) and (i <= Length(a.AsString.Text)) then
                Result := TRTValue.Create(Copy(a.AsString.Text, i, 1))
            else
              begin
                Fail('string index out of range: ' + IntToStr(i));
                Result := TRTValue.Create(Null);
              end;
          end
        else if (a <> nil) and (a.Items <> nil) and (i >= a.ArrayLow) and (i <= a.ArrayHigh) then
          begin
            v := a.GetItem(i - a.ArrayLow);
            if v <> nil then
                Result := v.Clone
            else
                Result := TRTValue.Create(Null);
          end
        else
          begin
            if (a = nil) or (a.Items = nil) then
                Fail('index on non-array')
            else
                Fail('index out of range: ' + IntToStr(i));
            Result := TRTValue.Create(Null);
          end;
      finally
        DisposeObject(a);
        DisposeObject(b);
      end;
    end
  else
      Result := TRTValue.Create(Null);
end;

procedure TRTInterpreter.ExecuteForIn(const stmt: TForInStatement);
var
  arrValue, elem: TRTValue;
  idx, bits: Integer;
  text: string;
  function RunOne(const V: TRTValue; AOwned: Boolean): Boolean;
  begin
    if V <> nil then
      begin
        CurrentScope.SetValue(stmt.VarName, V.Clone);
        if AOwned then
            DisposeObject(V);
      end
    else
        CurrentScope.SetValue(stmt.VarName, TRTValue.Create(Null));
    ExecuteBlock(stmt.Body);
    if ControlFlow = cfBreak then
      begin
        ControlFlow := cfNone;
        Result := False;
        Exit;
      end;
    if ControlFlow = cfContinue then
        ControlFlow := cfNone;
    Result := ControlFlow <> cfExit;
  end;
begin
  arrValue := Eval(stmt.Collection);
  if arrValue = nil then
    begin
      Fail('for-in collection is nil');
      Exit;
    end;
  try
    if arrValue.IsSetValue then
      begin
        bits := arrValue.AsInt;
        for idx := 0 to 63 do
          if (bits and (Int64(1) shl idx)) <> 0 then
            if not RunOne(TRTValue.Create(idx), True) then
                Break;
      end
    else if ZPSIsArrayValue(arrValue) then
      begin
        if arrValue.Items <> nil then
          for idx := 0 to arrValue.Items.Count - 1 do
            begin
              elem := arrValue.GetItem(idx);
              if not RunOne(elem, False) then
                  Break;
            end;
      end
    else if VarIsStr(arrValue.Value) then
      begin
        text := VarToStr(arrValue.Value);
        for idx := 1 to Length(text) do
          if not RunOne(TRTValue.Create(Copy(text, idx, 1)), True) then
              Break;
      end
    else
        Fail('for-in expects an array, string or set');
  finally
    DisposeObject(arrValue);
  end;
end;

function TRTInterpreter.ExecuteStatement(stmt: TStatement): Boolean;
{ StepCount is a guard against runaway scripts; it is charged per statement,
  not per expression, so tight expression trees remain cheap. ControlFlow
  is intentionally not reset here: enclosing blocks own that state. }
var
  v: TRTValue;
  cond: TRTValue;
  i, fromV, toV: Int64;
  AllowLoop: Boolean;
  j: Integer;
  comp: TExpression;
  item: TCaseItem;
  matched: Boolean;
  target, lenv: TRTValue;
  callExpr: TCallExpr;
  dims: array of Int64;
begin
  Result := True;
  if stmt = nil then
      Exit;
  Inc(StepCount);
  { Remember where we are: exception payloads use this offset when the debugger
    hook is not installed. }
  FStatementPos := stmt.bPos;
  if (MaxSteps > 0) and (StepCount > MaxSteps) then
    begin
      { Engine guard: a script must never be able to swallow the step limit. }
      FailUncatchable('step limit exceeded');
      Exit;
    end;
  if AbortRequested then
    begin
      ControlFlow := cfExit;
      Exit;
    end;
  if Assigned(FOnDebug) and (FFrames.Count > 0) then
    begin
      CurrentFrame.Statement := stmt;
      NotifyDebug(CurrentFrame, deStatement);
      if AbortRequested then
        begin
          ControlFlow := cfExit;
          Exit;
        end;
    end;

  if stmt is TCompoundStatement then
      Result := ExecuteBlock(stmt)
  else if stmt is TAssignStatement then
    begin
      v := Eval(TAssignStatement(stmt).Value);
      try
        if ControlFlow = cfNone then
            AssignTo(TAssignStatement(stmt).Target, v);
      finally
        DisposeObject(v);
      end;
    end
  else if stmt is TCallStatement then
    begin
      if (TCallStatement(stmt).Expr is TCallExpr) and
        (TCallExpr(TCallStatement(stmt).Expr).Callee is TIdentExpr) and
        SameText(TIdentExpr(TCallExpr(TCallStatement(stmt).Expr).Callee).Name.Text, 'SetLength') and
        (TCallExpr(TCallStatement(stmt).Expr).Args.Count >= 2) then
        begin
          callExpr := TCallExpr(TCallStatement(stmt).Expr);
          target := ResolveRef(TExpression(callExpr.Args[0]));
          SetLength(dims, callExpr.Args.Count - 1);
          for j := 1 to callExpr.Args.Count - 1 do
            begin
              lenv := Eval(TExpression(callExpr.Args[j]));
              try
                dims[j - 1] := lenv.AsInt;
              finally
                DisposeObject(lenv);
              end;
            end;
          if target <> nil then
              ResizeDynamicArrayDims(target, dims, 0);
        end
      else
        begin
          v := Eval(TCallStatement(stmt).Expr);
          DisposeObject(v);
        end;
    end
  else if stmt is TInheritedStatement then
      Result := ExecuteInherited(TInheritedStatement(stmt))
  else if stmt is TIfStatement then
    begin
      cond := Eval(TIfStatement(stmt).Condition);
      try
        if cond.AsBool then
            ExecuteBlock(TIfStatement(stmt).ThenStmt)
        else if TIfStatement(stmt).ElseStmt <> nil then
            ExecuteBlock(TIfStatement(stmt).ElseStmt);
      finally
        DisposeObject(cond);
      end;
    end
  else if stmt is TWhileStatement then
    begin
      while ControlFlow = cfNone do
        begin
          cond := Eval(TWhileStatement(stmt).Condition);
          try
            if not cond.AsBool then
                Break;
          finally
            DisposeObject(cond);
          end;
          ExecuteBlock(TWhileStatement(stmt).Body);
          { `break` must leave the loop, not just clear the flag: clearing it
            alone made `while ... do break` run forever. }
          if ControlFlow = cfBreak then
            begin
              ControlFlow := cfNone;
              Break;
            end
          else if ControlFlow = cfContinue then
              ControlFlow := cfNone
          else if ControlFlow = cfExit then
              Break;
        end;
    end
  else if stmt is TRepeatStatement then
    begin
      repeat
        ExecuteBlock(TRepeatStatement(stmt).Body);
        if ControlFlow = cfBreak then
          begin
            ControlFlow := cfNone;
            Break;
          end;
        if ControlFlow = cfContinue then
            ControlFlow := cfNone;
        if ControlFlow = cfExit then
            Break;
        cond := Eval(TRepeatStatement(stmt).UntilCond);
        try
          if cond.AsBool then
              Break;
        finally
          DisposeObject(cond);
        end;
      until False;
    end
  else if stmt is TForStatement then
    begin
      v := Eval(TForStatement(stmt).FromExpr);
      try
        fromV := v.AsInt;
      finally
        DisposeObject(v);
      end;
      v := Eval(TForStatement(stmt).ToExpr);
      try
        toV := v.AsInt;
      finally
        DisposeObject(v);
      end;
      i := fromV;
      { Pascal evaluates the bounds once and runs zero iterations when the
        range is empty. Checking up front is required, otherwise a loop such as
        "for M := 1 to Month - 1" would execute once for Month = 1. }
      if TForStatement(stmt).Down then
          AllowLoop := fromV >= toV
      else
          AllowLoop := fromV <= toV;
      while AllowLoop and (ControlFlow = cfNone) do
        begin
          CurrentScope.SetValue(TForStatement(stmt).VarName, TRTValue.Create(i));
          ExecuteBlock(TForStatement(stmt).Body);
          if ControlFlow = cfBreak then
            begin
              ControlFlow := cfNone;
              Break;
            end;
          if ControlFlow = cfContinue then
              ControlFlow := cfNone;
          if ControlFlow = cfExit then
              Break;
          if TForStatement(stmt).Down then
              Dec(i)
          else
              Inc(i);
          if TForStatement(stmt).Down then
              AllowLoop := i >= toV
          else
              AllowLoop := i <= toV;
        end;
    end
  else if stmt is TForInStatement then
      ExecuteForIn(TForInStatement(stmt))
  else if stmt is TCaseStatement then
    begin
      comp := TCaseStatement(stmt).Selector;
      v := Eval(comp);
      try
        matched := False;
        for i := 0 to TCaseStatement(stmt).Items.Count - 1 do
          begin
            item := TCaseItem(TCaseStatement(stmt).Items[i]);
            if item = nil then
                Continue;
            for j := 0 to item.Values.Count - 1 do
              begin
                if MatchCaseValue(v, TExpression(item.Values[j])) then
                  begin
                    ExecuteBlock(item.Stmt);
                    matched := True;
                    Break;
                  end;
              end;
            if matched then
                Break;
          end;
        if (not matched) and (TCaseStatement(stmt).ElseStmt <> nil) then
            ExecuteBlock(TCaseStatement(stmt).ElseStmt);
      finally
        DisposeObject(v);
      end;
    end
  else if stmt is TTryStatement then
      Result := ExecuteTry(TTryStatement(stmt))
  else if stmt is TRaiseStatement then
    begin
      ExecuteRaise(TRaiseStatement(stmt));
      Result := True;
    end
  else if stmt is TWithStatement then
      Result := ExecuteWith(TWithStatement(stmt))
  else if stmt is TBreakStatement then
      ControlFlow := cfBreak
  else if stmt is TContinueStatement then
      ControlFlow := cfContinue
  else if stmt is TExitStatement then
    begin
      if TExitStatement(stmt).ValueExpr <> nil then
        begin
          v := Eval(TExitStatement(stmt).ValueExpr);
          try
            target := CurrentScope.Get(TP_String('Result'));
            if target = nil then
                Fail('exit(value) requires a function result')
            else if v <> nil then
                SetExitResult(target, v);
          finally
            DisposeObject(v);
          end;
        end;
      if not FErrorFlag then
          ControlFlow := cfExit;
    end;
end;

function TRTInterpreter.ExecuteWith(stmt: TWithStatement): Boolean;
{ `with <expr>[, <expr>]* do <body>`: bind each context left to right, push them
  as nested scopes (the last one innermost, so it wins lookup ties), run the
  body, and pop them all.

  The context must be bound BY REFERENCE: `with P do X := X + 1` has to modify
  the real P. Eval returns an owned copy, and writing a field of a copy would be
  silently discarded, so the addressable form is resolved first (ResolveRef) and
  Eval is only the fallback for temporaries.

  The pop must happen on every exit path (normal end, Exit/Break/Continue,
  exception), otherwise a leaked context keeps shadowing later statements. }
var
  ctx: TRTValue;
  i, pushed: Integer;
  owned: array of Boolean;

  procedure UnwindAll;
  var
    k: Integer;
    v: TRTValue;
  begin
    while pushed > 0 do
      begin
        v := TRTValue(FWithStack[FWithStack.Count - 1]);
        FWithStack.Delete(FWithStack.Count - 1);
        Dec(pushed);
        if owned[pushed] and (v <> nil) then DisposeObject(v);
      end;
  end;

begin
  Result := True;
  pushed := 0;
  SetLength(owned, stmt.ContextCount);
  if stmt.ContextCount = 0 then
    begin
      Fail('with statement without context');
      Exit;
    end;
  for i := 0 to stmt.ContextCount - 1 do
    begin
      { Prefer the storage cell so writes land on the original variable/field. }
      ctx := ResolveRef(stmt.ContextAt[i]);
      if ctx <> nil then
        begin
          owned[i] := False;
          { Delphi binds the object POINTER at entry, so reassigning the
            variable inside the body does not retarget the context. Cloning the
            value snapshots the pointer while the object storage stays shared,
            which reproduces that exactly. A record context, in contrast, binds
            its address, so the live storage cell is the correct binding. }
          if ctx.IsObject then
            begin
              ctx := ctx.Clone;
              owned[i] := True;
            end;
        end
      else
        begin
          ctx := Eval(stmt.ContextAt[i]);
          owned[i] := True;
        end;
      if ctx = nil then
        begin
          { Unwind only the contexts this statement pushed (an enclosing `with`
            keeps its own), otherwise the error would leave a dangling scope. }
          UnwindAll;
          Fail('with context is nil');
          Exit;
        end;
      { A nil object and a freed object cannot expose members. Delphi raises an
        access violation here; report it instead of silently resolving names
        somewhere else in the scope chain. }
      if (ctx.TypeRef is TTypeClassDecl) and (not ctx.IsObject) then
        begin
          UnwindAll;
          Fail('with context is nil');
          Exit;
        end;
      if ctx.IsObject and (ctx.ObjectRef <> nil) and ctx.ObjectRef.Freed then
        begin
          UnwindAll;
          Fail('with context is freed');
          Exit;
        end;
      FWithStack.Add(ctx);
      Inc(pushed);
    end;
  try
    try
      if stmt.Body <> nil then
          ExecuteBlock(stmt.Body);
    finally
      { Unwind exactly as many contexts as this statement pushed, on every
        path: normal end, Exit/Break/Continue, or a raised exception. }
      UnwindAll;
    end;
  except
    { Contexts are already unwound; re-raise so an enclosing try/except still
      sees the original exception object. }
    raise;
  end;
end;

function TRTInterpreter.ExecuteBlock(stmt: TStatement): Boolean;
var
  i: Integer;
begin
  Result := True;
  if stmt = nil then
      Exit;
  if stmt is TCompoundStatement then
    begin
      for i := 0 to TCompoundStatement(stmt).Items.Count - 1 do
        begin
          ExecuteStatement(TStatement(TCompoundStatement(stmt).Items[i]));
          if ControlFlow <> cfNone then
              Break;
        end;
    end
  else
      ExecuteStatement(stmt);
end;

function TRTInterpreter.ExecuteMethod(md: TMethodDecl): Boolean;
var
  r: TRTValue;
begin
  BeginExecution;
  r := nil;
  try
    r := InvokeScriptMethod(md, nil);
    Result := (r <> nil) and (not FErrorFlag);
    DisposeObject(r);
  except
    { A script raise keeps its own text in LastError: callers match on the
      message only, so no class-name prefix is added here. }
    on E: EScriptException do
      begin
        DisposeObject(r);
        if E.Payload <> nil then
            FLastError := E.Payload.MessageText
        else
            FLastError := TP_String(E.Message);
        ControlFlow := cfExit;
        Result := False;
      end;
    { The interpreter guard normally fires first, but a deeply nested
      expression can exhaust the host stack before FFrames reaches
      MaxCallDepth. Normalize that host exception to the script-level
      message so every backend reports the same failure. }
    on E: EStackOverflow do
      begin
        DisposeObject(r);
        FLastError := TP_String('call stack overflow');
        ControlFlow := cfExit;
        Result := False;
      end;
    on E: Exception do
      begin
        DisposeObject(r);
        FLastError := TP_String(E.ClassName + ': ' + E.Message);
        ControlFlow := cfExit;
        Result := False;
      end;
  end;
  EndExecution;
end;

end.
