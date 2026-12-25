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
  Unit: Z.PascalScript.Bytecode
  Layer: bytecode compiler and stack VM
  Purpose: compile the executable AST into a linear instruction stream and run
           it without asking the AST walker to execute statements. Method
           scopes, Result variables and host marshalling still come from
           TRTInterpreter, which keeps tree-walk and bytecode backends
           semantically aligned.
  Notes:
    - Every instruction owns no AST node. Expr/Stmt operands are non-owning.
    - Complex object operations use opEvalExpr/opStore as explicit VM opcodes;
      scalar expressions and all control flow are native bytecode. This is a
      staged VM, not a second parser.
    - Source positions are published only at statement boundaries so the
      debugger keeps Pascal's line-stepping semantics.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Bytecode;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Variants,
  Z.Core, Z.ListEngine, Z.PascalStrings, Z.UPascalStrings,
  Z.PascalScript.Parsing, Z.PascalScript.Syntax, Z.PascalScript.Runtime;

type
  TZPSVMOpcode = (
    vopNop, vopPushInt, vopPushFloat, vopPushStr, vopPushBool, vopPushNil,
    vopLoadName, vopStoreName, vopPop, vopDup,
    vopAdd, vopSub, vopMul, vopRealDiv, vopIntDiv, vopMod, vopShl, vopShr,
    vopNeg, vopNot, vopAnd, vopOr, vopXor,
    vopEq, vopNe, vopLt, vopLe, vopGt, vopGe,
    vopJump, vopJumpFalse, vopJumpTrue,
    vopCallName, vopEvalExpr, vopStoreTarget, vopExecStmt,
    vopForCheck, vopForStep,
    vopMatchCase, vopExit,
    { Runtime flow guard emitted right after a statement that runs through the
      tree walker (vopExecStmt). Such a statement can leave ControlFlow set to
      break/continue, and the VM must then jump exactly where the tree walker
      would have stopped: to the innermost enclosing loop's exit or next
      iteration. A=break target, B=continue target. }
    vopFlowCheck
  );

  TZPSVMInstruction = class(TCore_Object_Intermediate)
  public
    Op: TZPSVMOpcode;
    A: Int64;
    { Second operand; vopFlowCheck stores the continue target here. }
    B: Int64;
    D: Double;
    S: TP_String;
    Expr: TExpression;
    Stmt: TStatement;
    Target: Integer;
    Down: Boolean;
    Pos: Integer;
    StatementStart: Boolean;
    constructor Create(AOp: TZPSVMOpcode);
    function Dump: string;
  end;

  TZPSVMCode = class(TCore_Object_Intermediate)
  private
    FInstructions: TCore_ObjectList;
    function GetCount: Integer;
    function GetInstruction(AIndex: Integer): TZPSVMInstruction;
  public
    Name: TP_String;
    Method: TMethodDecl;
    ClassMethod: TClassMethod;
    constructor Create(const AName: TP_String; AMethod: TMethodDecl;
      AClassMethod: TClassMethod);
    destructor Destroy; override;
    function Add(AOp: TZPSVMOpcode; APos: Integer = -1): Integer;
    function LastIndex: Integer;
    function Get(AIndex: Integer): TZPSVMInstruction;
    procedure Patch(ATarget: Integer);
    procedure PatchJump(AIndex, ATarget: Integer);
    property Count: Integer read GetCount;
    property Instructions[AIndex: Integer]: TZPSVMInstruction read GetInstruction;
    function Dump: string;
  end;

  TZPSBytecodeProgram = class(TCore_Object_Intermediate)
  private
    FCodes: TCore_ObjectList;
    FLastError: TP_String;
    function GetCount: Integer;
    function GetCode(AIndex: Integer): TZPSVMCode;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    function Compile(AParser: TParsingEngine): Boolean;
    function FindCodeForMethod(AMethod: TMethodDecl): TZPSVMCode;
    function FindCodeForClassMethod(AMethod: TClassMethod): TZPSVMCode;
    function FindCodeByName(const AName: TP_String): TZPSVMCode;
    property Codes: TCore_ObjectList read FCodes;
    property Count: Integer read GetCount;
    property Items[AIndex: Integer]: TZPSVMCode read GetCode;
    property LastError: TP_String read FLastError;
    function InstructionCount: Integer;
    function Dump: string;
  end;

  { Stack VM. ExecuteMethod installs a body hook on the interpreter, so parameter
    binding, local initialization, Self/Class context, Result extraction and
    debug frames remain identical to the tree-walk backend. }
  TZPSVirtualMachine = class(TCore_Object_Intermediate)
  private
    FInterpreter: TRTInterpreter;
    FProgram: TZPSBytecodeProgram;
    FLastError: TP_String;
    FExecutedInstructions: Int64;
    FActive: Boolean;
    FStack: TCore_ObjectList;
    procedure BodyExecutor(AInterpreter: TRTInterpreter; AMethod: TMethodDecl;
      AClassMethod: TClassMethod; AScope: TRTScope; ASelf: TRTValue;
      AClassDecl: TTypeClassDecl);
    procedure RunCode(ACode: TZPSVMCode);
    procedure Push(AValue: TRTValue);
    function Pop: TRTValue;
    procedure Drop;
    procedure ClearStack;
    procedure PushBool(AValue: Boolean);
    procedure PushInt(AValue: Int64);
    procedure PushFloat(AValue: Double);
    procedure PushStr(const AValue: string);
    procedure BinaryIntOrFloat(AOp: TZPSVMOpcode);
    procedure CompareValues(AOp: TZPSVMOpcode);
    procedure DoStoreName(const AName: TP_String; AValue: TRTValue);
    procedure DoCallName(const AName: TP_String; AArgCount: Integer);
    procedure DoForCheck(ADown: Boolean);
    procedure DoForStep(const AName: TP_String; ADown: Boolean);
    procedure Fail(const AMsg: string);
    function GetStackCount: Integer;
  public
    constructor Create(AInterpreter: TRTInterpreter;
      AProgram: TZPSBytecodeProgram);
    destructor Destroy; override;
    function ExecuteMethod(AMethod: TMethodDecl): Boolean;
    property Program_: TZPSBytecodeProgram read FProgram;
    property LastError: TP_String read FLastError;
    property ExecutedInstructions: Int64 read FExecutedInstructions;
    property StackCount: Integer read GetStackCount;
  end;

function ZPSVMOpcodeName(AOp: TZPSVMOpcode): string;

implementation

function ZPSVMOpcodeName(AOp: TZPSVMOpcode): string;
begin
  case AOp of
    vopNop: Result := 'nop';
    vopPushInt: Result := 'push.i';
    vopPushFloat: Result := 'push.f';
    vopPushStr: Result := 'push.s';
    vopPushBool: Result := 'push.b';
    vopPushNil: Result := 'push.nil';
    vopLoadName: Result := 'load';
    vopStoreName: Result := 'store.name';
    vopPop: Result := 'pop';
    vopDup: Result := 'dup';
    vopAdd: Result := 'add';
    vopSub: Result := 'sub';
    vopMul: Result := 'mul';
    vopRealDiv: Result := 'div';
    vopIntDiv: Result := 'idiv';
    vopMod: Result := 'mod';
    vopShl: Result := 'shl';
    vopShr: Result := 'shr';
    vopNeg: Result := 'neg';
    vopNot: Result := 'not';
    vopAnd: Result := 'and';
    vopOr: Result := 'or';
    vopXor: Result := 'xor';
    vopEq: Result := 'eq';
    vopNe: Result := 'ne';
    vopLt: Result := 'lt';
    vopLe: Result := 'le';
    vopGt: Result := 'gt';
    vopGe: Result := 'ge';
    vopJump: Result := 'jmp';
    vopJumpFalse: Result := 'jmpf';
    vopJumpTrue: Result := 'jmpt';
    vopCallName: Result := 'call';
    vopEvalExpr: Result := 'eval.expr';
    vopStoreTarget: Result := 'store.target';
    vopExecStmt: Result := 'exec.stmt';
    vopForCheck: Result := 'for.check';
    vopForStep: Result := 'for.step';
    vopMatchCase: Result := 'case.match';
    vopExit: Result := 'exit';
    vopFlowCheck: Result := 'flow.check';
  else
    Result := 'unknown';
  end;
end;

{ TZPSVMInstruction }

constructor TZPSVMInstruction.Create(AOp: TZPSVMOpcode);
begin
  inherited Create;
  Op := AOp;
  A := 0;
  B := 0;
  D := 0;
  S := '';
  Expr := nil;
  Stmt := nil;
  Target := -1;
  Down := False;
  Pos := -1;
  StatementStart := False;
end;

function TZPSVMInstruction.Dump: string;
begin
  Result := Format('%4d %-12s', [Target, ZPSVMOpcodeName(Op)]);
  case Op of
    vopPushInt: Result := Result + ' ' + IntToStr(A);
    vopPushFloat: Result := Result + ' ' + FloatToStr(D);
    vopPushStr: Result := Result + ' ''' + S.Text + '''';
    vopPushBool: Result := Result + ' ' + BoolToStr(A <> 0, True);
    vopLoadName: Result := Result + ' ' + S.Text;
    vopCallName: Result := Result + ' ' + S.Text + '/' + IntToStr(A);
    vopStoreName: Result := Result + ' ' + S.Text;
    vopForStep: Result := Result + ' ' + S.Text;
    vopJump, vopJumpFalse, vopForCheck, vopMatchCase:
      Result := Result + ' ->' + IntToStr(A);
    vopFlowCheck:
      Result := Result + ' brk->' + IntToStr(A) + ' cont->' + IntToStr(B);
  end;
  if StatementStart then
      Result := Result + '  ; line-start pos=' + IntToStr(Pos);
end;

{ TZPSVMCode }

constructor TZPSVMCode.Create(const AName: TP_String; AMethod: TMethodDecl;
  AClassMethod: TClassMethod);
begin
  inherited Create;
  Name := AName;
  Method := AMethod;
  ClassMethod := AClassMethod;
  FInstructions := TCore_ObjectList.Create(True);
end;

destructor TZPSVMCode.Destroy;
begin
  DisposeObject(FInstructions);
  inherited Destroy;
end;

function TZPSVMCode.GetCount: Integer;
begin
  Result := FInstructions.Count;
end;

function TZPSVMCode.GetInstruction(AIndex: Integer): TZPSVMInstruction;
begin
  if (AIndex >= 0) and (AIndex < FInstructions.Count) then
      Result := TZPSVMInstruction(FInstructions[AIndex])
  else
      Result := nil;
end;

function TZPSVMCode.Get(AIndex: Integer): TZPSVMInstruction;
begin
  Result := GetInstruction(AIndex);
end;

function TZPSVMCode.Add(AOp: TZPSVMOpcode; APos: Integer): Integer;
var
  ins: TZPSVMInstruction;
begin
  ins := TZPSVMInstruction.Create(AOp);
  ins.Target := FInstructions.Count;
  ins.Pos := APos;
  FInstructions.Add(ins);
  Result := FInstructions.Count - 1;
end;

function TZPSVMCode.LastIndex: Integer;
begin
  Result := FInstructions.Count - 1;
end;

procedure TZPSVMCode.Patch(ATarget: Integer);
begin
  if ATarget >= 0 then
      PatchJump(ATarget, FInstructions.Count);
end;

procedure TZPSVMCode.PatchJump(AIndex, ATarget: Integer);
var
  ins: TZPSVMInstruction;
begin
  ins := GetInstruction(AIndex);
  if ins <> nil then
      ins.A := ATarget;
end;

function TZPSVMCode.Dump: string;
var
  i: Integer;
begin
  Result := 'code ' + Name.Text + ' instructions=' + IntToStr(Count) + #13#10;
  for i := 0 to Count - 1 do
      Result := Result + '  ' + Instructions[i].Dump + #13#10;
end;

{ TZPSBytecodeProgram }

constructor TZPSBytecodeProgram.Create;
begin
  inherited Create;
  FCodes := TCore_ObjectList.Create(True);
  FLastError := '';
end;

destructor TZPSBytecodeProgram.Destroy;
begin
  DisposeObject(FCodes);
  inherited Destroy;
end;

procedure TZPSBytecodeProgram.Clear;
begin
  FCodes.Clear;
  FLastError := '';
end;

function TZPSBytecodeProgram.GetCount: Integer;
begin
  Result := FCodes.Count;
end;

function TZPSBytecodeProgram.GetCode(AIndex: Integer): TZPSVMCode;
begin
  if (AIndex >= 0) and (AIndex < FCodes.Count) then
      Result := TZPSVMCode(FCodes[AIndex])
  else
      Result := nil;
end;

function TZPSBytecodeProgram.FindCodeForMethod(AMethod: TMethodDecl): TZPSVMCode;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FCodes.Count - 1 do
    if TZPSVMCode(FCodes[i]).Method = AMethod then
      begin
        Result := TZPSVMCode(FCodes[i]);
        Exit;
      end;
end;

function TZPSBytecodeProgram.FindCodeForClassMethod(AMethod: TClassMethod): TZPSVMCode;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FCodes.Count - 1 do
    if TZPSVMCode(FCodes[i]).ClassMethod = AMethod then
      begin
        Result := TZPSVMCode(FCodes[i]);
        Exit;
      end;
end;

function TZPSBytecodeProgram.FindCodeByName(const AName: TP_String): TZPSVMCode;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FCodes.Count - 1 do
    if SameText(TZPSVMCode(FCodes[i]).Name.Text, AName.Text) then
      begin
        Result := TZPSVMCode(FCodes[i]);
        Exit;
      end;
end;

function TZPSBytecodeProgram.InstructionCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to FCodes.Count - 1 do
      Inc(Result, TZPSVMCode(FCodes[i]).Count);
end;

function TZPSBytecodeProgram.Dump: string;
var
  i: Integer;
begin
  Result := 'bytecode program codes=' + IntToStr(Count) +
    ' instructions=' + IntToStr(InstructionCount) + #13#10;
  for i := 0 to Count - 1 do
      Result := Result + TZPSVMCode(FCodes[i]).Dump;
end;

{ Compiler }

type
  TZPSVMLoopContext = class(TCore_Object_Intermediate)
  public
    BreakPatches: TCore_ObjectList;
    ContinuePatches: TCore_ObjectList;
    { Indices of vopFlowCheck instructions emitted inside this loop's body.
      They are patched with the loop exit / next-iteration targets once both
      targets are known. }
    FlowPatches: TCore_ObjectList;
    ContinueTarget: Integer;
    constructor Create;
    destructor Destroy; override;
  end;

  TZPSVMJumpPatch = class(TCore_Object_Intermediate)
  public
    Index: Integer;
    constructor Create(AIndex: Integer);
  end;

  TZPSVMCompiler = class(TCore_Object_Intermediate)
  private
    FProgram_: TZPSBytecodeProgram;
    FCode: TZPSVMCode;
    FParser: TParsingEngine;
    FHasArgRefParam: Boolean;
    FLoops: TCore_ObjectList;
    FTempIndex: Integer;
    FLastError: TP_String;
    procedure CheckArgRefParam(const Name_: PSystemString; Obj_: TCore_Object);
    function MethodNeedsArgRefs(const AName: TP_String): Boolean;
    function NewTemp(const APrefix: string): TP_String;
    function Emit(AOp: TZPSVMOpcode; APos: Integer = -1): Integer;
    procedure MarkStatementStart(AIndex, APos: Integer);
    procedure CompileStatement(AStmt: TStatement);
    procedure CompileExpr(AExpr: TExpression);
    procedure CompileCallArgs(AArgs: TCore_ObjectList);
    procedure CompileBinary(AExpr: TBinaryExpr);
    procedure CompileUnary(AExpr: TUnaryExpr);
    procedure CompileIf(AStmt: TIfStatement);
    procedure CompileWhile(AStmt: TWhileStatement);
    procedure CompileRepeat(AStmt: TRepeatStatement);
    procedure CompileFor(AStmt: TForStatement);
    procedure CompileCase(AStmt: TCaseStatement);
    procedure CompileBreak;
    procedure CompileContinue;
    procedure PushLoop;
    procedure PopLoop;
    function CurrentLoop: TZPSVMLoopContext;
    procedure AddPatch(AList: TCore_ObjectList; AIndex: Integer);
    procedure PatchList(AList: TCore_ObjectList; ATarget: Integer);
    procedure EmitFallback(AStmt: TStatement);
    procedure PatchFlowGuards(ALoop: TZPSVMLoopContext; ABreakTarget: Integer);
    procedure CompileMethod(AMethod: TMethodDecl; AClassMethod: TClassMethod;
      const AName: TP_String);
    procedure CollectAndCompileUnit(AUnit: TParsingEngine);
  public
    constructor Create(AProgram_: TZPSBytecodeProgram);
    destructor Destroy; override;
    function Compile(AParser: TParsingEngine): Boolean;
    property LastError: TP_String read FLastError;
  end;

constructor TZPSVMLoopContext.Create;
begin
  inherited Create;
  BreakPatches := TCore_ObjectList.Create(True);
  ContinuePatches := TCore_ObjectList.Create(True);
  FlowPatches := TCore_ObjectList.Create(True);
  ContinueTarget := -1;
end;

destructor TZPSVMLoopContext.Destroy;
begin
  DisposeObject(BreakPatches);
  DisposeObject(ContinuePatches);
  DisposeObject(FlowPatches);
  inherited Destroy;
end;

constructor TZPSVMJumpPatch.Create(AIndex: Integer);
begin
  inherited Create;
  Index := AIndex;
end;

constructor TZPSVMCompiler.Create(AProgram_: TZPSBytecodeProgram);
begin
  inherited Create;
  FProgram_ := AProgram_;
  FCode := nil;
  FLoops := TCore_ObjectList.Create(True);
  FTempIndex := 0;
  FLastError := '';
end;

destructor TZPSVMCompiler.Destroy;
begin
  DisposeObject(FLoops);
  inherited Destroy;
end;

function TZPSVMCompiler.NewTemp(const APrefix: string): TP_String;
begin
  Inc(FTempIndex);
  Result := TP_String('$zps_' + APrefix + '_' + IntToStr(FTempIndex));
end;

procedure TZPSVMCompiler.CheckArgRefParam(const Name_: PSystemString;
  Obj_: TCore_Object);
var
  vd: TVarDecl;
begin
  if Obj_ is TVarDecl then
    begin
      vd := TVarDecl(Obj_);
      if SameText(vd.OperationDecl.Text, 'var') or
        SameText(vd.OperationDecl.Text, 'out') then
          FHasArgRefParam := True;
    end;
end;

function TZPSVMCompiler.MethodNeedsArgRefs(const AName: TP_String): Boolean;
var
  md: TMethodDecl;
begin
  Result := False;
  if (FParser = nil) or (FParser.CodeStruct = nil) then
      Exit;
  md := FParser.CodeStruct.Imp.MethodContainder.MethodList.Decl[AName];
  if md = nil then
      md := FParser.CodeStruct.Header.MethodContainder.MethodList.Decl[AName];
  if (md = nil) or (md.ParamList = nil) or
    (md.ParamList.VarList = nil) or (md.ParamList.VarList.FList = nil) then
      Exit;
  FHasArgRefParam := False;
  md.ParamList.VarList.FList.ProgressM(CheckArgRefParam);
  Result := FHasArgRefParam;
end;

function TZPSVMCompiler.Emit(AOp: TZPSVMOpcode; APos: Integer): Integer;
begin
  Result := FCode.Add(AOp, APos);
end;

procedure TZPSVMCompiler.MarkStatementStart(AIndex, APos: Integer);
var
  ins: TZPSVMInstruction;
begin
  ins := FCode.Get(AIndex);
  if ins <> nil then
    begin
      ins.StatementStart := True;
      ins.Pos := APos;
    end;
end;

procedure TZPSVMCompiler.CompileCallArgs(AArgs: TCore_ObjectList);
var
  i: Integer;
begin
  if AArgs <> nil then
      for i := 0 to AArgs.Count - 1 do
          CompileExpr(TExpression(AArgs[i]));
end;

procedure TZPSVMCompiler.CompileUnary(AExpr: TUnaryExpr);
begin
  CompileExpr(AExpr.Operand);
  if SameText(AExpr.Op.Text, '-') then
      Emit(vopNeg)
  else if SameText(AExpr.Op.Text, 'not') then
      Emit(vopNot)
  else if SameText(AExpr.Op.Text, '+') then
      Emit(vopNop)
  else
      Emit(vopNop);
end;

procedure TZPSVMCompiler.CompileBinary(AExpr: TBinaryExpr);
var
  op: string;
  jshort: Integer;
begin
  op := AExpr.Op.Text;
  { `in` and set-valued arithmetic keep the richer AST evaluator semantics.
    The VM has no dedicated set opcode, so routing the whole expression through
    one explicit eval opcode is safer than silently compiling it as equality. }
  if SameText(op, 'in') then
    begin
      jshort := Emit(vopEvalExpr, AExpr.bPos);
      FCode.Get(jshort).Expr := AExpr;
      Exit;
    end;
  { Pascal boolean and/or are short-circuit. The duplicated left value is the
    result when the right side is skipped; for integer operands `and` may still
    short-circuit on zero (0 and x = 0), while `or` must evaluate the right side
    unless the left value is a real Boolean True. }
  if SameText(op, 'and') then
    begin
      CompileExpr(AExpr.Left);
      Emit(vopDup);
      jshort := Emit(vopJumpFalse);
      CompileExpr(AExpr.Right);
      Emit(vopAnd);
      FCode.Patch(jshort);
      Exit;
    end
  else if SameText(op, 'or') then
    begin
      CompileExpr(AExpr.Left);
      Emit(vopDup);
      jshort := Emit(vopJumpTrue);
      CompileExpr(AExpr.Right);
      Emit(vopOr);
      FCode.Patch(jshort);
      Exit;
    end;
  CompileExpr(AExpr.Left);
  CompileExpr(AExpr.Right);
  if SameText(op, '+') then
      Emit(vopAdd)
  else if SameText(op, '-') then
      Emit(vopSub)
  else if SameText(op, '*') then
      Emit(vopMul)
  else if SameText(op, '/') then
      Emit(vopRealDiv)
  else if SameText(op, 'div') then
      Emit(vopIntDiv)
  else if SameText(op, 'mod') then
      Emit(vopMod)
  else if SameText(op, 'shl') then
      Emit(vopShl)
  else if SameText(op, 'shr') then
      Emit(vopShr)
  else if SameText(op, 'and') then
      Emit(vopAnd)
  else if SameText(op, 'or') then
      Emit(vopOr)
  else if SameText(op, 'xor') then
      Emit(vopXor)
  else if SameText(op, '=') then
      Emit(vopEq)
  else if SameText(op, '<>') then
      Emit(vopNe)
  else if SameText(op, '<') then
      Emit(vopLt)
  else if SameText(op, '<=') then
      Emit(vopLe)
  else if SameText(op, '>') then
      Emit(vopGt)
  else if SameText(op, '>=') then
      Emit(vopGe)
  else
      Emit(vopEq);
end;

procedure TZPSVMCompiler.CompileExpr(AExpr: TExpression);
var
  call: TCallExpr;
  id: TIdentExpr;
  ins: Integer;
begin
  if AExpr = nil then
    begin
      Emit(vopPushNil);
      Exit;
    end;
  if AExpr is TIntExpr then
    begin
      ins := Emit(vopPushInt, AExpr.bPos);
      FCode.Get(ins).A := TIntExpr(AExpr).Value;
      Exit;
    end;
  if AExpr is TFloatExpr then
    begin
      ins := Emit(vopPushFloat, AExpr.bPos);
      FCode.Get(ins).D := TFloatExpr(AExpr).Value;
      Exit;
    end;
  if AExpr is TStringExpr then
    begin
      ins := Emit(vopPushStr, AExpr.bPos);
      FCode.Get(ins).S := TStringExpr(AExpr).Value;
      Exit;
    end;
  if AExpr is TBoolExpr then
    begin
      ins := Emit(vopPushBool, AExpr.bPos);
      FCode.Get(ins).A := Ord(TBoolExpr(AExpr).Value);
      Exit;
    end;
  if AExpr is TNilExpr then
    begin
      Emit(vopPushNil, AExpr.bPos);
      Exit;
    end;
  if AExpr is TIdentExpr then
    begin
      ins := Emit(vopLoadName, AExpr.bPos);
      FCode.Get(ins).S := TIdentExpr(AExpr).Name;
      Exit;
    end;
  if AExpr is TUnaryExpr then
    begin
      CompileUnary(TUnaryExpr(AExpr));
      Exit;
    end;
  if AExpr is TBinaryExpr then
    begin
      CompileBinary(TBinaryExpr(AExpr));
      Exit;
    end;
  if AExpr is TCallExpr then
    begin
      call := TCallExpr(AExpr);
      if (call.Callee is TIdentExpr) then
        begin
          id := TIdentExpr(call.Callee);
          if SameText(id.Name.Text, 'Inc') or SameText(id.Name.Text, 'Dec') then
            begin
              ins := Emit(vopEvalExpr, AExpr.bPos);
              FCode.Get(ins).Expr := AExpr;
              Exit;
            end;
          { var/out arguments need l-value references, which a value-only VM
            stack cannot reconstruct. Keep the call semantically correct by
            executing that one call through the shared evaluator. }
          if MethodNeedsArgRefs(id.Name) then
            begin
              ins := Emit(vopEvalExpr, AExpr.bPos);
              FCode.Get(ins).Expr := AExpr;
              Exit;
            end;
          CompileCallArgs(call.Args);
          ins := Emit(vopCallName, AExpr.bPos);
          FCode.Get(ins).S := id.Name;
          FCode.Get(ins).A := call.Args.Count;
          Exit;
        end;
      ins := Emit(vopEvalExpr, AExpr.bPos);
      FCode.Get(ins).Expr := AExpr;
      Exit;
    end;
  { Field, index and inherited expressions keep their existing runtime
    semantics behind one explicit VM opcode. They are not silently dropped. }
  ins := Emit(vopEvalExpr, AExpr.bPos);
  FCode.Get(ins).Expr := AExpr;
end;

procedure TZPSVMCompiler.CompileIf(AStmt: TIfStatement);
var
  jfalse, jend: Integer;
begin
  CompileExpr(AStmt.Condition);
  jfalse := Emit(vopJumpFalse);
  CompileStatement(AStmt.ThenStmt);
  if AStmt.ElseStmt <> nil then
    begin
      jend := Emit(vopJump);
      FCode.Patch(jfalse);
      CompileStatement(AStmt.ElseStmt);
      FCode.Patch(jend);
    end
  else
      FCode.Patch(jfalse);
end;

procedure TZPSVMCompiler.CompileWhile(AStmt: TWhileStatement);
var
  loopStart, jfalse, jback: Integer;
  ctx: TZPSVMLoopContext;
begin
  PushLoop;
  ctx := CurrentLoop;
  loopStart := FCode.Count;
  CompileExpr(AStmt.Condition);
  jfalse := Emit(vopJumpFalse);
  ctx.ContinueTarget := loopStart;
  CompileStatement(AStmt.Body);
  jback := Emit(vopJump);
  FCode.Get(jback).A := loopStart;
  FCode.Patch(jfalse);
  PatchList(ctx.BreakPatches, FCode.Count);
  PatchList(ctx.ContinuePatches, loopStart);
  PatchFlowGuards(ctx, FCode.Count);
  PopLoop;
end;

procedure TZPSVMCompiler.CompileRepeat(AStmt: TRepeatStatement);
var
  loopStart, condStart, jback: Integer;
  ctx: TZPSVMLoopContext;
begin
  PushLoop;
  ctx := CurrentLoop;
  loopStart := FCode.Count;
  CompileStatement(AStmt.Body);
  condStart := FCode.Count;
  ctx.ContinueTarget := condStart;
  CompileExpr(AStmt.UntilCond);
  jback := Emit(vopJumpFalse);
  FCode.Get(jback).A := loopStart;
  PatchList(ctx.BreakPatches, FCode.Count);
  PatchList(ctx.ContinuePatches, condStart);
  PatchFlowGuards(ctx, FCode.Count);
  Emit(vopNop);
  PopLoop;
end;

procedure TZPSVMCompiler.CompileFor(AStmt: TForStatement);
var
  tempFrom, tempTo: TP_String;
  loopStart, jend, stepStart, ins: Integer;
  ctx: TZPSVMLoopContext;
begin
  tempFrom := NewTemp('for_from');
  tempTo := NewTemp('for_to');
  CompileExpr(AStmt.FromExpr);
  ins := Emit(vopStoreName);
  FCode.Get(ins).S := tempFrom;
  CompileExpr(AStmt.ToExpr);
  ins := Emit(vopStoreName);
  FCode.Get(ins).S := tempTo;
  ins := Emit(vopLoadName);
  FCode.Get(ins).S := tempFrom;
  ins := Emit(vopStoreName);
  FCode.Get(ins).S := AStmt.VarName;
  PushLoop;
  ctx := CurrentLoop;
  loopStart := FCode.Count;
  ins := Emit(vopLoadName);
  FCode.Get(ins).S := AStmt.VarName;
  ins := Emit(vopLoadName);
  FCode.Get(ins).S := tempTo;
  ins := Emit(vopForCheck);
  FCode.Get(ins).Down := AStmt.Down;
  jend := Emit(vopJumpFalse);
  CompileStatement(AStmt.Body);
  stepStart := FCode.Count;
  ctx.ContinueTarget := stepStart;
  ins := Emit(vopForStep);
  FCode.Get(ins).S := AStmt.VarName;
  FCode.Get(ins).Down := AStmt.Down;
  ins := Emit(vopJump);
  FCode.Get(ins).A := loopStart;
  FCode.Patch(jend);
  PatchList(ctx.BreakPatches, FCode.Count);
  PatchList(ctx.ContinuePatches, stepStart);
  PatchFlowGuards(ctx, FCode.Count);
  PopLoop;
end;

procedure TZPSVMCompiler.CompileCase(AStmt: TCaseStatement);
{ Layout of one case item:
      load temp / case.match / jmpf  -> next label test (or past the body)
                                     / jmp -> body
      load temp / case.match / jmpf ... (repeat per label)
      <body>
      jmp -> past the whole case
  A matching label falls through its own jmpf into the "jmp -> body", so the
  remaining labels are never tested; a miss skips that jump and lands on the
  next label. Only the last label's jmpf has to jump past the body, which is
  known after the body is compiled. }
var
  tempName: TP_String;
  i, j, ins, jend, guard: Integer;
  item: TCaseItem;
  endPatches: TCore_ObjectList;
  nextPatches: TCore_ObjectList;
  bodyPatches: TCore_ObjectList;
  p: TZPSVMJumpPatch;
begin
  tempName := NewTemp('case');
  CompileExpr(AStmt.Selector);
  ins := Emit(vopStoreName);
  FCode.Get(ins).S := tempName;
  endPatches := TCore_ObjectList.Create(True);
  nextPatches := TCore_ObjectList.Create(True);
  bodyPatches := TCore_ObjectList.Create(True);
  try
    for i := 0 to AStmt.Items.Count - 1 do
      begin
        item := TCaseItem(AStmt.Items[i]);
        nextPatches.Clear;
        bodyPatches.Clear;
        if item <> nil then
          begin
            for j := 0 to item.Values.Count - 1 do
              begin
                ins := Emit(vopLoadName);
                FCode.Get(ins).S := tempName;
                ins := Emit(vopMatchCase);
                FCode.Get(ins).Expr := TExpression(item.Values[j]);
                guard := Emit(vopJumpFalse);
                bodyPatches.Add(TZPSVMJumpPatch.Create(Emit(vopJump)));
                if j = item.Values.Count - 1 then
                    nextPatches.Add(TZPSVMJumpPatch.Create(guard))
                else
                    FCode.Patch(guard);
              end;
            for j := 0 to bodyPatches.Count - 1 do
              begin
                p := TZPSVMJumpPatch(bodyPatches[j]);
                FCode.Patch(p.Index);
              end;
            CompileStatement(item.Stmt);
            endPatches.Add(TZPSVMJumpPatch.Create(Emit(vopJump)));
            { The last label of this item skips both the body and the trailing
              jump, so its target is only known now. }
            for j := 0 to nextPatches.Count - 1 do
              begin
                p := TZPSVMJumpPatch(nextPatches[j]);
                FCode.Patch(p.Index);
              end;
          end;
      end;
    if AStmt.ElseStmt <> nil then
        CompileStatement(AStmt.ElseStmt);
    jend := FCode.Count;
    for i := 0 to endPatches.Count - 1 do
      begin
        p := TZPSVMJumpPatch(endPatches[i]);
        FCode.Patch(p.Index);
      end;
    Emit(vopNop);
  finally
    DisposeObject(bodyPatches);
    DisposeObject(nextPatches);
    DisposeObject(endPatches);
  end;
end;

procedure TZPSVMCompiler.PushLoop;
begin
  FLoops.Add(TZPSVMLoopContext.Create);
end;

procedure TZPSVMCompiler.PopLoop;
begin
  if FLoops.Count > 0 then
      FLoops.Delete(FLoops.Count - 1);
end;

function TZPSVMCompiler.CurrentLoop: TZPSVMLoopContext;
begin
  if FLoops.Count > 0 then
      Result := TZPSVMLoopContext(FLoops[FLoops.Count - 1])
  else
      Result := nil;
end;

procedure TZPSVMCompiler.AddPatch(AList: TCore_ObjectList; AIndex: Integer);
begin
  if AList <> nil then
      AList.Add(TZPSVMJumpPatch.Create(AIndex));
end;

procedure TZPSVMCompiler.PatchList(AList: TCore_ObjectList; ATarget: Integer);
var
  i: Integer;
begin
  if AList = nil then
      Exit;
  for i := 0 to AList.Count - 1 do
      FCode.PatchJump(TZPSVMJumpPatch(AList[i]).Index, ATarget);
end;

procedure TZPSVMCompiler.CompileBreak;
var
  ctx: TZPSVMLoopContext;
begin
  ctx := CurrentLoop;
  if ctx = nil then
    begin
      FLastError := 'break outside loop';
      Emit(vopNop);
      Exit;
    end;
  AddPatch(ctx.BreakPatches, Emit(vopJump));
end;

procedure TZPSVMCompiler.CompileContinue;
var
  ctx: TZPSVMLoopContext;
begin
  ctx := CurrentLoop;
  if ctx = nil then
    begin
      FLastError := 'continue outside loop';
      Emit(vopNop);
      Exit;
    end;
  AddPatch(ctx.ContinuePatches, Emit(vopJump));
end;

procedure TZPSVMCompiler.PatchFlowGuards(ALoop: TZPSVMLoopContext;
  ABreakTarget: Integer);
var
  i: Integer;
  ins: TZPSVMInstruction;
begin
  if (ALoop = nil) or (ALoop.FlowPatches = nil) then
      Exit;
  for i := 0 to ALoop.FlowPatches.Count - 1 do
    begin
      ins := FCode.Get(TZPSVMJumpPatch(ALoop.FlowPatches[i]).Index);
      if ins <> nil then
        begin
          ins.A := ABreakTarget;
          ins.B := ALoop.ContinueTarget;
        end;
    end;
end;

{ Emits the statement plus, when a loop is active, an immediately following
  vopFlowCheck. The guard has to sit right after the statement: the tree walker
  stops its block as soon as ControlFlow is set, so the VM must not run the
  remaining statements of the same block before leaving the loop. }
procedure TZPSVMCompiler.EmitFallback(AStmt: TStatement);
var
  ins, guard: Integer;
  ctx: TZPSVMLoopContext;
begin
  ins := Emit(vopExecStmt);
  FCode.Get(ins).Stmt := AStmt;
  ctx := CurrentLoop;
  if ctx <> nil then
    begin
      guard := Emit(vopFlowCheck);
      AddPatch(ctx.FlowPatches, guard);
    end;
end;

procedure TZPSVMCompiler.CompileStatement(AStmt: TStatement);
var
  start, i, ins, jfalse, jend: Integer;
  assignStmt: TAssignStatement;
  callStmt: TCallStatement;
begin
  if AStmt = nil then
      Exit;
  start := FCode.Count;
  if AStmt is TCompoundStatement then
    begin
      for i := 0 to TCompoundStatement(AStmt).Items.Count - 1 do
          CompileStatement(TStatement(TCompoundStatement(AStmt).Items[i]));
    end
  else if AStmt is TAssignStatement then
    begin
      assignStmt := TAssignStatement(AStmt);
      CompileExpr(assignStmt.Value);
      ins := Emit(vopStoreTarget);
      FCode.Get(ins).Expr := assignStmt.Target;
    end
  else if AStmt is TCallStatement then
    begin
      callStmt := TCallStatement(AStmt);
      if (callStmt.Expr is TCallExpr) and
        (TCallExpr(callStmt.Expr).Callee is TIdentExpr) and
        (SameText(TIdentExpr(TCallExpr(callStmt.Expr).Callee).Name.Text, 'SetLength') or
         SameText(TIdentExpr(TCallExpr(callStmt.Expr).Callee).Name.Text, 'Inc') or
         SameText(TIdentExpr(TCallExpr(callStmt.Expr).Callee).Name.Text, 'Dec')) then
        EmitFallback(AStmt)
      else
        begin
          CompileExpr(callStmt.Expr);
          Emit(vopPop);
        end;
    end
  else if AStmt is TIfStatement then
      CompileIf(TIfStatement(AStmt))
  else if AStmt is TWhileStatement then
      CompileWhile(TWhileStatement(AStmt))
  else if AStmt is TRepeatStatement then
      CompileRepeat(TRepeatStatement(AStmt))
  else if AStmt is TForStatement then
      CompileFor(TForStatement(AStmt))
  else if AStmt is TCaseStatement then
      CompileCase(TCaseStatement(AStmt))
  else if AStmt is TBreakStatement then
      CompileBreak
  else if AStmt is TContinueStatement then
      CompileContinue
  else if AStmt is TExitStatement then
    begin
      if TExitStatement(AStmt).ValueExpr <> nil then
          EmitFallback(AStmt)
      else
          Emit(vopExit);
    end
  else if (AStmt is TWithStatement) or (AStmt is TTryStatement) or
    (AStmt is TRaiseStatement) then
    begin
      { `with` needs a context stack that the tree walker owns, and exception
        handling is implemented there only. Emitting the whole statement as one
        instruction keeps both backends on a single semantic source instead of
        teaching the VM two more name-resolution paths that could drift. }
      EmitFallback(AStmt);
    end
  else if AStmt is TInheritedStatement then
      EmitFallback(AStmt)
  else if AStmt is TEmptyStatement then
      Emit(vopNop)
  else
      EmitFallback(AStmt);
  if (not (AStmt is TCompoundStatement)) and (start < FCode.Count) then
      MarkStatementStart(start, AStmt.bPos);
end;

procedure TZPSVMCompiler.CompileMethod(AMethod: TMethodDecl;
  AClassMethod: TClassMethod; const AName: TP_String);
var
  code: TZPSVMCode;
  body: TStatement;
begin
  if AClassMethod <> nil then
    begin
      if (AClassMethod.CodeBlock = nil) or (AClassMethod.CodeBlock.Body = nil) then
          Exit;
      body := TStatement(AClassMethod.CodeBlock.Body);
    end
  else
    begin
      if (AMethod = nil) or (AMethod.CodeBlock = nil) or
        (AMethod.CodeBlock.Body = nil) then
          Exit;
      body := TStatement(AMethod.CodeBlock.Body);
    end;
  code := TZPSVMCode.Create(AName, AMethod, AClassMethod);
  FProgram_.FCodes.Add(code);
  FCode := code;
  try
    CompileStatement(body);
    Emit(vopNop);
  finally
    FCode := nil;
  end;
end;

procedure TZPSVMCompiler.CollectAndCompileUnit(AUnit: TParsingEngine);
var
  names: TStringList;
  i, j: Integer;
  decl: TTypeDecl;
  cd: TTypeClassDecl;
  md: TMethodDecl;
  cm: TClassMethod;
begin
  if AUnit = nil then
      Exit;
  { Top-level bodies live in the implementation section. Compile them first
    so FindCodeForMethod prefers the real body over the interface stub. }
  names := TStringList.Create;
  try
    AUnit.CodeStruct.Imp.MethodContainder.MethodList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        md := AUnit.CodeStruct.Imp.MethodContainder.MethodList.GetDecl(
          TP_String(names[i]));
        if md <> nil then
            CompileMethod(md, nil, md.Name);
      end;
  finally
    DisposeObject(names);
  end;
  names := TStringList.Create;
  try
    AUnit.CodeStruct.Header.MethodContainder.MethodList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        md := AUnit.CodeStruct.Header.MethodContainder.MethodList.GetDecl(
          TP_String(names[i]));
        if (md <> nil) and (FProgram_.FindCodeForMethod(md) = nil) then
            CompileMethod(md, nil, md.Name);
      end;
  finally
    DisposeObject(names);
  end;
  names := TStringList.Create;
  try
    AUnit.CodeStruct.Header.TypeContainer.TypeList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        decl := AUnit.CodeStruct.Header.TypeContainer.TypeList.GetDecl(
          TP_String(names[i]));
        if (decl <> nil) and (decl is TTypeClassDecl) then
          begin
            cd := TTypeClassDecl(decl);
            for j := 0 to cd.Overloads.Count - 1 do
              if cd.Overloads[j] is TClassMethod then
                begin
                  cm := TClassMethod(cd.Overloads[j]);
                  CompileMethod(nil, cm, TP_String(cd.Name.Text + '.' + cm.Name.Text));
                end;
          end;
      end;
  finally
    DisposeObject(names);
  end;
end;

function TZPSVMCompiler.Compile(AParser: TParsingEngine): Boolean;
var
  i: Integer;
begin
  Result := True;
  FLastError := '';
  try
    if AParser = nil then
      begin
        FLastError := 'parser is nil';
        Exit(False);
      end;
    FParser := AParser;
    CollectAndCompileUnit(AParser);
    if AParser.LoadedUnits <> nil then
      for i := 0 to AParser.LoadedUnits.Count - 1 do
        if AParser.LoadedUnits[i] is TParsingEngine then
            CollectAndCompileUnit(TParsingEngine(AParser.LoadedUnits[i]));
  except
    on E: Exception do
      begin
        FLastError := TP_String(E.ClassName + ': ' + E.Message);
        Result := False;
      end;
  end;
end;

function TZPSBytecodeProgram.Compile(AParser: TParsingEngine): Boolean;
var
  compiler: TZPSVMCompiler;
begin
  Clear;
  compiler := TZPSVMCompiler.Create(Self);
  try
    Result := compiler.Compile(AParser);
    if not Result then
        FLastError := compiler.LastError;
  finally
    DisposeObject(compiler);
  end;
end;

{ TZPSVirtualMachine }

constructor TZPSVirtualMachine.Create(AInterpreter: TRTInterpreter;
  AProgram: TZPSBytecodeProgram);
begin
  inherited Create;
  FInterpreter := AInterpreter;
  FProgram := AProgram;
  FLastError := '';
  FExecutedInstructions := 0;
  FActive := False;
  FStack := nil;
end;

destructor TZPSVirtualMachine.Destroy;
begin
  if FStack <> nil then
    begin
      ClearStack;
      DisposeObject(FStack);
      FStack := nil;
    end;
  inherited Destroy;
end;

function TZPSVirtualMachine.GetStackCount: Integer;
begin
  if FStack <> nil then
      Result := FStack.Count
  else
      Result := 0;
end;

procedure TZPSVirtualMachine.Fail(const AMsg: string);
begin
  { The interpreter owns the split between "soft error" and "catchable
    exception": inside a try statement it raises, so this routine never
    completes and the VM must not remember the text as the run's error. A
    caught fault is not a failure; only the soft path records it. }
  if FInterpreter <> nil then
    begin
      FInterpreter.Fail(AMsg);
      FLastError := TP_String(AMsg);
    end
  else
      FLastError := TP_String(AMsg);
end;

procedure TZPSVirtualMachine.Push(AValue: TRTValue);
begin
  if FStack = nil then
      Exit;
  if AValue = nil then
      AValue := TRTValue.Create(Null);
  FStack.Add(AValue);
end;

function TZPSVirtualMachine.Pop: TRTValue;
begin
  Result := nil;
  if (FStack = nil) or (FStack.Count = 0) then
    begin
      Fail('VM stack underflow');
      Exit;
    end;
  Result := TRTValue(FStack[FStack.Count - 1]);
  FStack.Delete(FStack.Count - 1);
end;

procedure TZPSVirtualMachine.Drop;
var
  v: TRTValue;
begin
  v := Pop;
  if v <> nil then
      DisposeObject(v);
end;

procedure TZPSVirtualMachine.ClearStack;
var
  i: Integer;
begin
  if FStack = nil then
      Exit;
  for i := 0 to FStack.Count - 1 do
      if FStack[i] is TRTValue then
          DisposeObject(TRTValue(FStack[i]));
  FStack.Clear;
end;

procedure TZPSVirtualMachine.PushBool(AValue: Boolean);
begin
  Push(TRTValue.Create(AValue));
end;

procedure TZPSVirtualMachine.PushInt(AValue: Int64);
begin
  Push(TRTValue.Create(AValue));
end;

procedure TZPSVirtualMachine.PushFloat(AValue: Double);
begin
  Push(TRTValue.Create(AValue));
end;

procedure TZPSVirtualMachine.PushStr(const AValue: string);
begin
  Push(TRTValue.Create(AValue));
end;

procedure TZPSVirtualMachine.BinaryIntOrFloat(AOp: TZPSVMOpcode);
var
  a, b, r: TRTValue;
  ia, ib: Int64;
  fa, fb: Double;
  isFloat, isStr: Boolean;
begin
  b := Pop;
  a := Pop;
  if (a = nil) or (b = nil) then
    begin
      if a <> nil then DisposeObject(a);
      if b <> nil then DisposeObject(b);
      Push(TRTValue.Create(Null));
      Exit;
    end;
  try
    { Set values are Int64 bit masks. Union/intersection/difference must run
      before numeric promotion, otherwise `A + B` becomes arithmetic. }
    if a.IsSetValue or b.IsSetValue then
      begin
        case AOp of
          vopAdd: r := TRTValue.Create(a.AsInt or b.AsInt);
          vopSub: r := TRTValue.Create(a.AsInt and (not b.AsInt));
          vopMul: r := TRTValue.Create(a.AsInt and b.AsInt);
        else
          begin
            Fail('unsupported set opcode');
            r := TRTValue.Create(Null);
          end;
        end;
        if r <> nil then
            r.IsSetValue := True;
        Push(r);
        Exit;
      end;
    isFloat := VarIsFloat(a.Value) or VarIsFloat(b.Value);
    isStr := VarIsStr(a.Value) or VarIsStr(b.Value);
    case AOp of
      vopAdd:
        begin
          if isStr then
              r := TRTValue.Create(a.AsString.Text + b.AsString.Text)
          else if isFloat then
              r := TRTValue.Create(a.AsFloat + b.AsFloat)
          else
              r := TRTValue.Create(a.AsInt + b.AsInt);
        end;
      vopSub:
        begin
          if isFloat then
              r := TRTValue.Create(a.AsFloat - b.AsFloat)
          else
              r := TRTValue.Create(a.AsInt - b.AsInt);
        end;
      vopMul:
        begin
          if isFloat then
              r := TRTValue.Create(a.AsFloat * b.AsFloat)
          else
              r := TRTValue.Create(a.AsInt * b.AsInt);
        end;
      vopRealDiv:
        begin
          fb := b.AsFloat;
          if fb = 0 then
            begin
              Fail('division by zero');
              r := TRTValue.Create(Null);
            end
          else
              r := TRTValue.Create(a.AsFloat / fb);
        end;
      vopIntDiv:
        begin
          ib := b.AsInt;
          if ib = 0 then
            begin
              Fail('division by zero');
              r := TRTValue.Create(Null);
            end
          else
              r := TRTValue.Create(a.AsInt div ib);
        end;
      vopMod:
        begin
          ib := b.AsInt;
          if ib = 0 then
            begin
              Fail('division by zero');
              r := TRTValue.Create(Null);
            end
          else
              r := TRTValue.Create(a.AsInt mod ib);
        end;
      vopShl:
        begin
          ia := a.AsInt;
          ib := b.AsInt;
          r := TRTValue.Create(ia shl ib);
        end;
      vopShr:
        begin
          ia := a.AsInt;
          ib := b.AsInt;
          r := TRTValue.Create(ia shr ib);
        end;
    else
      begin
        Fail('unsupported binary opcode');
        r := TRTValue.Create(Null);
      end;
    end;
    Push(r);
  finally
    DisposeObject(a);
    DisposeObject(b);
  end;
end;

procedure TZPSVirtualMachine.CompareValues(AOp: TZPSVMOpcode);
var
  a, b: TRTValue;
  cmp: Integer;
  result_, comparable: Boolean;
begin
  b := Pop;
  a := Pop;
  if (a = nil) or (b = nil) then
    begin
      if a <> nil then DisposeObject(a);
      if b <> nil then DisposeObject(b);
      PushBool(False);
      Exit;
    end;
  try
    { Delegate to the interpreter kernel. A local copy previously used
      Variant equality and Double ordering, losing Int64 precision above
      2^53 and diverging from tree-walk comparison rules. Mixed-category
      values fail closed: only `<>` is true, ordering is false. }
    comparable := FInterpreter.ValuesComparable(a, b);
    cmp := FInterpreter.CompareRuntimeValues(a, b);
    case AOp of
      vopEq: result_ := comparable and (cmp = 0);
      vopNe: result_ := (not comparable) or (cmp <> 0);
      vopLt: result_ := comparable and (cmp < 0);
      vopLe: result_ := comparable and (cmp <= 0);
      vopGt: result_ := comparable and (cmp > 0);
      vopGe: result_ := comparable and (cmp >= 0);
    else
      result_ := False;
    end;
    PushBool(result_);
  finally
    DisposeObject(a);
    DisposeObject(b);
  end;
end;

procedure TZPSVirtualMachine.DoStoreName(const AName: TP_String; AValue: TRTValue);
var
  target: TRTValue;
begin
  if AValue = nil then
      AValue := TRTValue.Create(Null);
  try
    target := FInterpreter.CurrentScope.Get(AName);
    if target = nil then
        target := FInterpreter.GlobalScope.Get(AName);
    if target <> nil then
      begin
        target.AssignFrom(AValue);
        DisposeObject(AValue);
      end
    else
      begin
        { New names are loop temporaries or genuinely new locals. The current
          scope owns the value, so it must not be released here. }
        FInterpreter.CurrentScope.SetValue(AName, AValue);
      end;
  except
    on E: Exception do
      begin
        if AValue <> nil then DisposeObject(AValue);
        Fail('store ' + AName.Text + ': ' + E.Message);
      end;
  end;
end;

procedure TZPSVirtualMachine.DoCallName(const AName: TP_String;
  AArgCount: Integer);
var
  args: TCore_ObjectList;
  vals: array of TRTValue;
  i: Integer;
  r, v: TRTValue;
  md: TMethodDecl;
  meth: TClassMethod;
begin
  SetLength(vals, AArgCount);
  for i := AArgCount - 1 downto 0 do
    begin
      v := Pop;
      vals[i] := v;
    end;
  args := TCore_ObjectList.Create(True);
  try
    for i := 0 to AArgCount - 1 do
        args.Add(vals[i]);
    r := FInterpreter.InvokeBuiltin(AName, args);
    if r = nil then
      begin
        meth := nil;
        if FInterpreter.CurrentClass <> nil then
            meth := FInterpreter.FindClassMethodOf(FInterpreter.CurrentClass, AName);
        if meth <> nil then
            r := FInterpreter.InvokeClassMethod(meth, args,
              FInterpreter.CurrentSelf, FInterpreter.CurrentClass)
        else
          begin
            md := FInterpreter.FindMethod(AName);
            if md <> nil then
                r := FInterpreter.InvokeScriptMethod(md, args)
            else if Assigned(FInterpreter.HostCall) then
                r := FInterpreter.HostCall(AName, args);
          end;
        if r = nil then
            r := TRTValue.Create(Null);
      end;
    if r <> nil then
        Push(r);
  finally
    DisposeObject(args);
  end;
end;

procedure TZPSVirtualMachine.DoForCheck(ADown: Boolean);
var
  cur, last: TRTValue;
  ok: Boolean;
begin
  last := Pop;
  cur := Pop;
  if (cur = nil) or (last = nil) then
    begin
      if cur <> nil then DisposeObject(cur);
      if last <> nil then DisposeObject(last);
      PushBool(False);
      Exit;
    end;
  try
    if ADown then
        ok := cur.AsInt >= last.AsInt
    else
        ok := cur.AsInt <= last.AsInt;
    PushBool(ok);
  finally
    DisposeObject(cur);
    DisposeObject(last);
  end;
end;

procedure TZPSVirtualMachine.DoForStep(const AName: TP_String; ADown: Boolean);
var
  v, nv: TRTValue;
  n: Int64;
begin
  v := FInterpreter.CurrentScope.Get(AName);
  if v = nil then
      v := FInterpreter.GlobalScope.Get(AName);
  if v = nil then
    begin
      Fail('for variable not found: ' + AName.Text);
      Exit;
    end;
  n := v.AsInt;
  if ADown then
      Dec(n)
  else
      Inc(n);
  nv := TRTValue.Create(n);
  try
    v.AssignFrom(nv);
  finally
    DisposeObject(nv);
  end;
end;

procedure TZPSVirtualMachine.BodyExecutor(AInterpreter: TRTInterpreter;
  AMethod: TMethodDecl; AClassMethod: TClassMethod; AScope: TRTScope;
  ASelf: TRTValue; AClassDecl: TTypeClassDecl);
var
  code: TZPSVMCode;
begin
  if AClassMethod <> nil then
      code := FProgram.FindCodeForClassMethod(AClassMethod)
  else
      code := FProgram.FindCodeForMethod(AMethod);
  if code = nil then
    begin
      if AClassMethod <> nil then
          AInterpreter.ExecuteBlock(TStatement(AClassMethod.CodeBlock.Body))
      else if (AMethod <> nil) and (AMethod.CodeBlock <> nil) then
          AInterpreter.ExecuteBlock(TStatement(AMethod.CodeBlock.Body));
      Exit;
    end;
  RunCode(code);
end;

procedure TZPSVirtualMachine.RunCode(ACode: TZPSVMCode);
var
  ip: Integer;
  ins: TZPSVMInstruction;
  oldStack: TCore_ObjectList;
  a, b, r, idx: TRTValue;
  ok: Boolean;
begin
  if ACode = nil then
      Exit;
  oldStack := FStack;
  FStack := TCore_ObjectList.Create(False);
  try
    ip := 0;
    while (ip >= 0) and (ip < ACode.Count) do
      begin
        ins := ACode.Get(ip);
        if ins = nil then
            Break;
        Inc(FExecutedInstructions);
        Inc(FInterpreter.StepCount);
        if (FInterpreter.MaxSteps > 0) and
          (FInterpreter.StepCount > FInterpreter.MaxSteps) then
          begin
            { Engine guard: never catchable by a script try/except. }
            FInterpreter.FailUncatchable('step limit exceeded');
            Break;
          end;
        if FInterpreter.AbortRequested then
          begin
            FInterpreter.ControlFlow := cfExit;
            Break;
          end;
        if ins.StatementStart then
          begin
            FInterpreter.MarkExecution(ins.Pos);
            if FInterpreter.AbortRequested then
              begin
                FInterpreter.ControlFlow := cfExit;
                Break;
              end;
          end;
        case ins.Op of
          vopNop: ;
          vopPushInt: PushInt(ins.A);
          vopPushFloat: PushFloat(ins.D);
          vopPushStr: PushStr(ins.S.Text);
          vopPushBool: PushBool(ins.A <> 0);
          vopPushNil: Push(TRTValue.Create(Null));
          vopLoadName:
            begin
              r := FInterpreter.LoadIdentifier(ins.S);
              Push(r);
            end;
          vopStoreName:
            begin
              r := Pop;
              DoStoreName(ins.S, r);
            end;
          vopPop: Drop;
          vopDup:
            begin
              if (FStack = nil) or (FStack.Count = 0) then
                  Fail('VM stack underflow on dup')
              else
                  Push(TRTValue(FStack[FStack.Count - 1]).Clone);
            end;
          vopAdd, vopSub, vopMul, vopRealDiv, vopIntDiv, vopMod, vopShl, vopShr:
              BinaryIntOrFloat(ins.Op);
          vopNeg:
            begin
              a := Pop;
              if a = nil then
                  Push(TRTValue.Create(Null))
              else
                try
                  if VarIsFloat(a.Value) then
                      Push(TRTValue.Create(-a.AsFloat))
                  else
                      Push(TRTValue.Create(-a.AsInt));
                finally
                  DisposeObject(a);
                end;
            end;
          vopNot:
            begin
              a := Pop;
              if a = nil then
                  PushBool(True)
              else
                try
                  if (VarType(a.Value) and varTypeMask) = varBoolean then
                      PushBool(not a.AsBool)
                  else
                      PushInt(not a.AsInt);
                finally
                  DisposeObject(a);
                end;
            end;
          vopAnd, vopOr, vopXor:
            begin
              b := Pop;
              a := Pop;
              if (a = nil) or (b = nil) then
                begin
                  if a <> nil then DisposeObject(a);
                  if b <> nil then DisposeObject(b);
                  PushBool(False);
                end
              else
                try
                  if ((VarType(a.Value) and varTypeMask) = varBoolean) and
                    ((VarType(b.Value) and varTypeMask) = varBoolean) then
                    begin
                      if ins.Op = vopAnd then
                          PushBool(a.AsBool and b.AsBool)
                      else if ins.Op = vopOr then
                          PushBool(a.AsBool or b.AsBool)
                      else
                          PushBool(a.AsBool xor b.AsBool);
                    end
                  else
                    begin
                      if ins.Op = vopAnd then
                          PushInt(a.AsInt and b.AsInt)
                      else if ins.Op = vopOr then
                          PushInt(a.AsInt or b.AsInt)
                      else
                          PushInt(a.AsInt xor b.AsInt);
                    end;
                finally
                  DisposeObject(a);
                  DisposeObject(b);
                end;
            end;
          vopEq, vopNe, vopLt, vopLe, vopGt, vopGe:
              CompareValues(ins.Op);
          vopJump:
            begin
              ip := ins.A;
              Continue;
            end;
          vopJumpFalse:
            begin
              a := Pop;
              if a = nil then
                  ok := True
              else
                try
                  ok := not a.AsBool;
                finally
                  DisposeObject(a);
                end;
              if ok then
                begin
                  ip := ins.A;
                  Continue;
                end;
            end;
          vopJumpTrue:
            begin
              { Boolean-only short circuit. Integer `or` is bitwise and must
                evaluate its right operand, so a non-Boolean left value falls
                through instead of jumping. }
              a := Pop;
              ok := False;
              if a <> nil then
                try
                  ok := ((VarType(a.Value) and varTypeMask) = varBoolean) and
                    a.AsBool;
                finally
                  DisposeObject(a);
                end;
              if ok then
                begin
                  ip := ins.A;
                  Continue;
                end;
            end;
          vopCallName:
              DoCallName(ins.S, Integer(ins.A));
          vopEvalExpr:
            begin
              r := FInterpreter.Eval(ins.Expr);
              if r = nil then
                  r := TRTValue.Create(Null);
              Push(r);
            end;
          vopStoreTarget:
            begin
              r := Pop;
              if r = nil then
                  r := TRTValue.Create(Null);
              try
                FInterpreter.AssignTo(ins.Expr, r);
              finally
                if r <> nil then DisposeObject(r);
              end;
            end;
          vopExecStmt:
              FInterpreter.ExecuteStatement(ins.Stmt);
          vopFlowCheck:
            begin
              { A statement executed through the tree walker has just set
                ControlFlow to what a break/continue inside it means. Translating
                that into an opcode jump keeps the VM loop in step with the
                tree walker instead of running on through the block. cfExit is
                left to the generic check below. }
              if FInterpreter.ControlFlow = cfBreak then
                begin
                  FInterpreter.ControlFlow := cfNone;
                  ip := ins.A;
                  Continue;
                end
              else if FInterpreter.ControlFlow = cfContinue then
                begin
                  FInterpreter.ControlFlow := cfNone;
                  ip := ins.B;
                  Continue;
                end;
            end;
          vopForCheck:
              DoForCheck(ins.Down);
          vopForStep:
              DoForStep(ins.S, ins.Down);
          vopMatchCase:
            begin
              a := Pop;
              if a = nil then
                  PushBool(False)
              else
                try
                  PushBool(FInterpreter.MatchCaseValue(a, ins.Expr));
                finally
                  DisposeObject(a);
                end;
            end;
          vopExit:
            begin
              FInterpreter.ControlFlow := cfExit;
              Break;
            end;
        else
          Fail('unknown opcode');
        end;
        if FInterpreter.ControlFlow = cfExit then
            Break;
        Inc(ip);
      end;
  finally
    ClearStack;
    DisposeObject(FStack);
    FStack := oldStack;
  end;
end;

function TZPSVirtualMachine.ExecuteMethod(AMethod: TMethodDecl): Boolean;
var
  oldHook: TZPSScriptBodyExecutor;
  r: TRTValue;
begin
  Result := False;
  FLastError := '';
  FExecutedInstructions := 0;
  if (FInterpreter = nil) or (FProgram = nil) or (AMethod = nil) then
    begin
      FLastError := 'vm is not attached';
      Exit;
    end;
  oldHook := FInterpreter.OnExecuteScriptBody;
  FInterpreter.OnExecuteScriptBody := BodyExecutor;
  FActive := True;
  r := nil;
  try
    FInterpreter.BeginExecution;
    try
      r := FInterpreter.InvokeScriptMethod(AMethod, nil);
      Result := (r <> nil) and (FInterpreter.LastError.Text = '');
      if FInterpreter.LastError.Text <> '' then
          FLastError := FInterpreter.LastError;
      DisposeObject(r);
    except
      { Android/desktop callers match on the message text only, so an uncaught
        script raise is reported with its payload text and no class prefix,
        exactly like the tree walker's ExecuteMethod. }
      on E: EScriptException do
        begin
          DisposeObject(r);
          if E.Payload <> nil then
              FLastError := E.Payload.MessageText
          else
              FLastError := TP_String('script exception');
          Result := False;
        end;
      on E: Exception do
        begin
          DisposeObject(r);
          FLastError := TP_String(E.ClassName + ': ' + E.Message);
          Result := False;
        end;
    end;
    FInterpreter.EndExecution;
  finally
    FInterpreter.OnExecuteScriptBody := oldHook;
    FActive := False;
  end;
end;

end.

