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
  Unit: Z.PascalScript.Syntax
  Layer: executable syntax tree
  Purpose: defines statement/expression nodes and a recursive-descent parser
           with precedence climbing for expressions.
  Notes:
    - Nodes carry source positions for diagnostics.
    - Parsing only builds the AST; evaluation belongs to Runtime.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Syntax;

{$IFDEF FPC}
{$MODE DELPHI}
{$ENDIF}
{$H+}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Parsing,
  Z.PascalScript.Parsing;

type
  EPascalSyntaxError = class(Exception)
  public
    Position: Integer;
    constructor Create(const Msg: string; APosition: Integer);
  end;

  TStatement = class;
  TExpression = class;

  TStatement = class(TCore_Object_Intermediate)
  public
    bPos, ePos: Integer;
    function Dump(const Indent: string): string; virtual; abstract;
  end;

  TExpression = class(TCore_Object_Intermediate)
  public
    bPos, ePos: Integer;
    function Dump(const Indent: string): string; virtual; abstract;
  end;

  TEmptyStatement = class(TStatement)
  public
    function Dump(const Indent: string): string; override;
  end;

  TCompoundStatement = class(TStatement)
  public
    Items: TCore_ObjectList;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TAssignStatement = class(TStatement)
  public
    Target: TExpression;
    Value: TExpression;
    constructor Create(ATarget, AValue: TExpression);
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TCallStatement = class(TStatement)
  public
    Expr: TExpression;
    constructor Create(AExpr: TExpression);
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TInheritedStatement = class(TStatement)
  public
    MethodName: TP_String;
    Args: TCore_ObjectList;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TIfStatement = class(TStatement)
  public
    Condition: TExpression;
    ThenStmt: TStatement;
    ElseStmt: TStatement;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TWhileStatement = class(TStatement)
  public
    Condition: TExpression;
    Body: TStatement;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TRepeatStatement = class(TStatement)
  public
    Body: TStatement;
    UntilCond: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TForStatement = class(TStatement)
  public
    VarName: TP_String;
    FromExpr: TExpression;
    ToExpr: TExpression;
    Down: Boolean;
    Body: TStatement;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  { FPC/Delphi "for Item in Collection do": the expression is evaluated once
    and the loop variable receives a private copy of each element. }
  TForInStatement = class(TStatement)
  public
    VarName: TP_String;
    Collection: TExpression;
    Body: TStatement;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TCaseItem = class(TCore_Object_Intermediate)
  public
    Values: TCore_ObjectList;
    Stmt: TStatement;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string;
  end;

  TCaseStatement = class(TStatement)
  public
    Selector: TExpression;
    Items: TCore_ObjectList;
    ElseStmt: TStatement;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TBreakStatement = class(TStatement)
  public
    function Dump(const Indent: string): string; override;
  end;

  TContinueStatement = class(TStatement)
  public
    function Dump(const Indent: string): string; override;
  end;

  TExitStatement = class(TStatement)
  public
    { `Exit(Value)` in FPC assigns Result before leaving. Nil means plain Exit. }
    ValueExpr: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  { `with A, B do ...`: the context list is evaluated left to right and each
    context is pushed as a nested scope, so B (the last one) is innermost and
    wins over A, exactly like nested with statements in Delphi. }
  TWithStatement = class(TStatement)
  private
    FContexts: TCore_ObjectList;
    function GetContext: TExpression;
    function GetContextAt(AIndex: Integer): TExpression;
    function GetContextCount: Integer;
  public
    Body: TStatement;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
    procedure AddContext(AExpr: TExpression);
    { First context; kept for single-context callers and readability. }
    property Context: TExpression read GetContext;
    property ContextAt[AIndex: Integer]: TExpression read GetContextAt;
    property ContextCount: Integer read GetContextCount;
  end;

  { One "on E: Type do Statement" clause. VariableName is empty for the
    variable-less form "on Exception do", which still matches by TypeName. }
  TExceptHandler = class(TCore_Object_Intermediate)
  public
    VariableName: TP_String;
    TypeName: TP_String;
    Stmt: TStatement;
    bPos, ePos: Integer;
    destructor Destroy; override;
    function Dump(const Indent: string): string;
  end;

  { try..except and try..finally share one node: FinallyBody non-nil means the
    statement is a try..finally, otherwise Handlers/ElseStmt describe the
    except part. The two forms are mutually exclusive in Pascal. }
  TTryStatement = class(TStatement)
  public
    Body: TStatement;
    Handlers: TCore_ObjectList;
    ElseStmt: TStatement;
    FinallyBody: TStatement;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  { raise; (Expr = nil, re-raise) or raise Expr; }
  TRaiseStatement = class(TStatement)
  public
    Expr: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TIntExpr = class(TExpression)
  public
    Value: Int64;
    function Dump(const Indent: string): string; override;
  end;

  TFloatExpr = class(TExpression)
  public
    Value: Double;
    function Dump(const Indent: string): string; override;
  end;

  TStringExpr = class(TExpression)
  public
    Value: TP_String;
    function Dump(const Indent: string): string; override;
  end;

  TSetExpr = class(TExpression)
  public
    Items: TCore_ObjectList;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TBoolExpr = class(TExpression)
  public
    Value: Boolean;
    function Dump(const Indent: string): string; override;
  end;

  TNilExpr = class(TExpression)
  public
    function Dump(const Indent: string): string; override;
  end;

  TIdentExpr = class(TExpression)
  public
    Name: TP_String;
    function Dump(const Indent: string): string; override;
  end;

  TInheritedExpr = class(TExpression)
  public
    MethodName: TP_String;
    Args: TCore_ObjectList;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TFieldExpr = class(TExpression)
  public
    Base: TExpression;
    FieldName: TP_String;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TIndexExpr = class(TExpression)
  public
    Base: TExpression;
    Index: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TCallExpr = class(TExpression)
  public
    Callee: TExpression;
    Args: TCore_ObjectList;
    constructor Create;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TUnaryExpr = class(TExpression)
  public
    Op: TP_String;
    Operand: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  TBinaryExpr = class(TExpression)
  public
    Op: TP_String;
    Left: TExpression;
    Right: TExpression;
    destructor Destroy; override;
    function Dump(const Indent: string): string; override;
  end;

  { Recursive-descent parser for executable code. Token index positions are
    stable within one ParseMethodBody call; AST nodes own their child nodes. }
  TSyntaxParser = class(TTextParsing)
  protected
    FIndex: Integer;
    FParseDepth: Integer;
    FMaxParseDepth: Integer;
    FValid: array of PTokenData;
    FValidCount: Integer;
    FOwned: array of PTokenData;
    FOwnedCount: Integer;
    { Syntax-checker support. CollectErrors=False keeps the historical
      fail-fast behaviour byte for byte; True recovers at statement level so a
      single body can report several independent mistakes. }
    FCollectErrors: Boolean;
    FIssues: TCore_ObjectList;
    FMaxIssues: Integer;
    function NextRawValid(AIndex: Integer): Integer;
    procedure BuildTokens;
    function CurToken: PTokenData;
    function CurText: string;
    procedure Advance;
    function Accept(const S: string): Boolean;
    procedure Expect(const S: string);
    function TokenIs(const S: string): Boolean;
    procedure RaiseError(const Msg: string);
    procedure EnterParse;
    procedure LeaveParse;

    function ParsePrefix: TExpression;
    function ParseExpression(MinPrec: Integer): TExpression;
    function BinaryPrec(const Op: string): Integer;
    function IsLeftValue(E: TExpression): Boolean;

    procedure RecordError(const AMsg: string; APos: Integer);
    procedure SkipToSyncPoint(const AExtraStops: array of string);
    procedure ParseStatementGuarded(AOwner: TCore_ObjectList;
      const AExtraStops: array of string);
    function TryParseStatementForRecovery(
      const AExtraStops: array of string): TStatement;
    function ReadQualifiedIdent: TP_String;

    function ParseStatement: TStatement;
    function ParseStatementCore: TStatement;
    function ParseInherited: TStatement;
    function ParseInheritedExpression: TExpression;
    function ParseIf: TStatement;
    function ParseWhile: TStatement;
    function ParseRepeat: TStatement;
    function ParseFor: TStatement;
    function ParseCase: TStatement;
    function ParseWith: TStatement;
    function ParseTry: TStatement;
    function ParseRaise: TStatement;
  public
    constructor Create(const AText: TP_String; AStartPos: Integer = 1);
    destructor Destroy; override;
    function ParseBlock: TStatement;
    function ParseMethodBody: TStatement;
    function ParseSingleExpression: TExpression;
    { Stops at the first word in AStopWords and leaves it unconsumed, so the
      caller can tell an 'end' from an 'until' or an 'else'. A nil result is
      not an error; the enclosing construct validates what it got. }
    function ParseStatementSequence(const AStopWords: array of string): TStatement;
    function CurrentPos: Integer;
    property TokenIndex: Integer read FIndex write FIndex;
    { Collected diagnostics, owned by the parser. Only filled when
      CollectErrors is True. }
    property Issues: TCore_ObjectList read FIssues;
    property CollectErrors: Boolean read FCollectErrors write FCollectErrors;
  end;

implementation

constructor EPascalSyntaxError.Create(const Msg: string; APosition: Integer);
begin
  inherited Create(Msg);
  Position := APosition;
end;

function TEmptyStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Empty';
end;

constructor TCompoundStatement.Create;
begin
  inherited Create;
  Items := TCore_ObjectList.Create(True);
end;

destructor TCompoundStatement.Destroy;
begin
  DisposeObject(Items);
  inherited Destroy;
end;

function TCompoundStatement.Dump(const Indent: string): string;
var
  i: Integer;
  s: string;
begin
  Result := Indent + 'Block' + #13#10;
  s := '';
  for i := 0 to Items.Count - 1 do
      s := s + TStatement(Items[i]).Dump(Indent + '  ');
  Result := Result + s;
end;

constructor TAssignStatement.Create(ATarget, AValue: TExpression);
begin
  inherited Create;
  Target := ATarget;
  Value := AValue;
end;

destructor TAssignStatement.Destroy;
begin
  if Target <> nil then DisposeObject(Target);
  if Value <> nil then DisposeObject(Value);
  inherited Destroy;
end;

function TAssignStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Assign' + #13#10 + Target.Dump(Indent + '  ') + Value.Dump(Indent + '  ');
end;

constructor TCallStatement.Create(AExpr: TExpression);
begin
  inherited Create;
  Expr := AExpr;
end;

destructor TCallStatement.Destroy;
begin
  if Expr <> nil then DisposeObject(Expr);
  inherited Destroy;
end;

function TCallStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'CallStmt' + #13#10 + Expr.Dump(Indent + '  ');
end;

constructor TInheritedStatement.Create;
begin
  inherited Create;
  MethodName := '';
  Args := TCore_ObjectList.Create(True);
end;

destructor TInheritedStatement.Destroy;
begin
  DisposeObject(Args);
  inherited Destroy;
end;

function TInheritedStatement.Dump(const Indent: string): string;
var
  i: Integer;
begin
  Result := Indent + 'Inherited ' + MethodName.Text;
  if Args.Count > 0 then
    begin
      Result := Result + '(';
      for i := 0 to Args.Count - 1 do
        begin
          if i > 0 then
              Result := Result + ', ';
          Result := Result + TExpression(Args[i]).Dump('');
        end;
      Result := Result + ')';
    end;
  Result := Result + #13#10;
end;

destructor TIfStatement.Destroy;
begin
  if Condition <> nil then DisposeObject(Condition);
  if ThenStmt <> nil then DisposeObject(ThenStmt);
  if ElseStmt <> nil then DisposeObject(ElseStmt);
  inherited Destroy;
end;

function TIfStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'If' + #13#10 + Condition.Dump(Indent + '  ') + Indent + '  Then' + #13#10 + ThenStmt.Dump(Indent + '    ');
  if ElseStmt <> nil then
      Result := Result + Indent + '  Else' + #13#10 + ElseStmt.Dump(Indent + '    ');
end;

destructor TWhileStatement.Destroy;
begin
  if Condition <> nil then DisposeObject(Condition);
  if Body <> nil then DisposeObject(Body);
  inherited Destroy;
end;

function TWhileStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'While' + #13#10 + Condition.Dump(Indent + '  ') + Indent + '  Do' + #13#10 + Body.Dump(Indent + '    ');
end;

destructor TRepeatStatement.Destroy;
begin
  if Body <> nil then DisposeObject(Body);
  if UntilCond <> nil then DisposeObject(UntilCond);
  inherited Destroy;
end;

function TRepeatStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Repeat' + #13#10 + Body.Dump(Indent + '  ') + Indent + '  Until' + #13#10 + UntilCond.Dump(Indent + '    ');
end;

destructor TForStatement.Destroy;
begin
  if FromExpr <> nil then DisposeObject(FromExpr);
  if ToExpr <> nil then DisposeObject(ToExpr);
  if Body <> nil then DisposeObject(Body);
  inherited Destroy;
end;

function TForStatement.Dump(const Indent: string): string;
var
  Dir: string;
begin
  if Down then Dir := 'downto' else Dir := 'to';
  Result := Indent + 'For ' + VarName.Text + ' ' + Dir + #13#10 +
    FromExpr.Dump(Indent + '  ') + ToExpr.Dump(Indent + '  ') + Body.Dump(Indent + '  ');
end;

destructor TForInStatement.Destroy;
begin
  if Collection <> nil then DisposeObject(Collection);
  if Body <> nil then DisposeObject(Body);
  inherited Destroy;
end;

function TForInStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'ForIn ' + VarName.Text + #13#10 +
    Collection.Dump(Indent + '  ') + Body.Dump(Indent + '  ');
end;

constructor TCaseItem.Create;
begin
  inherited Create;
  Values := TCore_ObjectList.Create(True);
  Stmt := nil;
end;

destructor TCaseItem.Destroy;
begin
  DisposeObject(Values);
  if Stmt <> nil then DisposeObject(Stmt);
  inherited Destroy;
end;

function TCaseItem.Dump(const Indent: string): string;
var
  i: Integer;
  s: string;
begin
  s := '';
  for i := 0 to Values.Count - 1 do
      s := s + TExpression(Values[i]).Dump(Indent + '  ');
  Result := Indent + 'CaseItem' + #13#10 + s + Stmt.Dump(Indent + '  ');
end;

constructor TCaseStatement.Create;
begin
  inherited Create;
  Selector := nil;
  Items := TCore_ObjectList.Create(True);
  ElseStmt := nil;
end;

destructor TCaseStatement.Destroy;
begin
  if Selector <> nil then DisposeObject(Selector);
  DisposeObject(Items);
  if ElseStmt <> nil then DisposeObject(ElseStmt);
  inherited Destroy;
end;

function TCaseStatement.Dump(const Indent: string): string;
var
  i: Integer;
  s: string;
begin
  s := '';
  for i := 0 to Items.Count - 1 do
      s := s + TCaseItem(Items[i]).Dump(Indent + '  ');
  Result := Indent + 'Case' + #13#10 + Selector.Dump(Indent + '  ') + s;
  if ElseStmt <> nil then
      Result := Result + Indent + '  Else' + #13#10 + ElseStmt.Dump(Indent + '    ');
end;

function TBreakStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Break';
end;

function TContinueStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Continue';
end;

destructor TExitStatement.Destroy;
begin
  if ValueExpr <> nil then DisposeObject(ValueExpr);
  inherited Destroy;
end;

function TExitStatement.Dump(const Indent: string): string;
begin
  if ValueExpr <> nil then
      Result := Indent + 'Exit(' + ValueExpr.Dump('') + ')'
  else
      Result := Indent + 'Exit';
end;

function TWithStatement.GetContext: TExpression;
begin
  Result := GetContextAt(0);
end;

function TWithStatement.GetContextAt(AIndex: Integer): TExpression;
begin
  Result := nil;
  if (FContexts = nil) or (AIndex < 0) or (AIndex >= FContexts.Count) then
      Exit;
  Result := TExpression(FContexts[AIndex]);
end;

function TWithStatement.GetContextCount: Integer;
begin
  if FContexts = nil then
      Result := 0
  else
      Result := FContexts.Count;
end;

procedure TWithStatement.AddContext(AExpr: TExpression);
begin
  if AExpr = nil then
      Exit;
  if FContexts = nil then
      FContexts := TCore_ObjectList.Create(True);
  FContexts.Add(AExpr);
end;

destructor TWithStatement.Destroy;
begin
  if FContexts <> nil then DisposeObject(FContexts);
  if Body <> nil then DisposeObject(Body);
  inherited Destroy;
end;

function TWithStatement.Dump(const Indent: string): string;
var
  i: Integer;
  parts: string;
begin
  parts := '';
  for i := 0 to GetContextCount - 1 do
    begin
      if i > 0 then parts := parts + ', ';
      if ContextAt[i] <> nil then parts := parts + ContextAt[i].Dump('');
    end;
  Result := Indent + 'With ' + parts + #13#10;
  if Body <> nil then Result := Result + Body.Dump(Indent + '  ');
end;

destructor TExceptHandler.Destroy;
begin
  if Stmt <> nil then
      DisposeObject(Stmt);
  inherited Destroy;
end;

function TExceptHandler.Dump(const Indent: string): string;
begin
  Result := Indent + 'On ' + VariableName.Text + ': ' + TypeName.Text + ' do' + #13#10;
  if Stmt <> nil then
      Result := Result + Stmt.Dump(Indent + '  ');
end;

constructor TTryStatement.Create;
begin
  inherited Create;
  Handlers := TCore_ObjectList.Create(True);
end;

destructor TTryStatement.Destroy;
begin
  if Body <> nil then
      DisposeObject(Body);
  if Handlers <> nil then
      DisposeObject(Handlers);
  Handlers := nil;
  if ElseStmt <> nil then
      DisposeObject(ElseStmt);
  if FinallyBody <> nil then
      DisposeObject(FinallyBody);
  inherited Destroy;
end;

function TTryStatement.Dump(const Indent: string): string;
var
  i: Integer;
begin
  Result := Indent + 'Try' + #13#10;
  if Body <> nil then
      Result := Result + Body.Dump(Indent + '  ');
  if FinallyBody <> nil then
    begin
      Result := Result + Indent + 'Finally' + #13#10 + FinallyBody.Dump(Indent + '  ');
    end
  else
    begin
      Result := Result + Indent + 'Except' + #13#10;
      for i := 0 to Handlers.Count - 1 do
          Result := Result + TExceptHandler(Handlers[i]).Dump(Indent + '  ');
      if ElseStmt <> nil then
          Result := Result + Indent + 'Else' + #13#10 + ElseStmt.Dump(Indent + '  ');
    end;
end;

destructor TRaiseStatement.Destroy;
begin
  if Expr <> nil then
      DisposeObject(Expr);
  inherited Destroy;
end;

function TRaiseStatement.Dump(const Indent: string): string;
begin
  Result := Indent + 'Raise';
  if Expr <> nil then
      Result := Result + #13#10 + Expr.Dump(Indent + '  ')
  else
      Result := Result + #13#10;
end;

function TIntExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Int ' + IntToStr(Value) + #13#10;
end;

function TFloatExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Float ' + FloatToStr(Value) + #13#10;
end;

function TStringExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'String ' + Value.Text + #13#10;
end;

constructor TSetExpr.Create;
begin
  inherited Create;
  Items := TCore_ObjectList.Create(True);
end;

destructor TSetExpr.Destroy;
begin
  DisposeObject(Items);
  inherited Destroy;
end;

function TSetExpr.Dump(const Indent: string): string;
var
  i: Integer;
begin
  Result := Indent + 'Set' + #13#10;
  for i := 0 to Items.Count - 1 do
      Result := Result + TExpression(Items[i]).Dump(Indent + '  ');
end;

function TBoolExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Bool ' + BoolToStr(Value, True) + #13#10;
end;

function TNilExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Nil' + #13#10;
end;

function TIdentExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Ident ' + Name.Text + #13#10;
end;

constructor TInheritedExpr.Create;
begin
  inherited Create;
  MethodName := '';
  Args := TCore_ObjectList.Create(True);
end;

destructor TInheritedExpr.Destroy;
begin
  DisposeObject(Args);
  inherited Destroy;
end;

function TInheritedExpr.Dump(const Indent: string): string;
var
  i: Integer;
begin
  Result := Indent + 'InheritedExpr ' + MethodName.Text;
  if Args.Count > 0 then
    begin
      Result := Result + '(';
      for i := 0 to Args.Count - 1 do
        begin
          if i > 0 then
              Result := Result + ', ';
          Result := Result + TExpression(Args[i]).Dump('');
        end;
      Result := Result + ')';
    end;
  Result := Result + #13#10;
end;

destructor TFieldExpr.Destroy;
begin
  if Base <> nil then DisposeObject(Base);
  inherited Destroy;
end;

function TFieldExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Field .' + FieldName.Text + #13#10 + Base.Dump(Indent + '  ');
end;

destructor TIndexExpr.Destroy;
begin
  if Base <> nil then DisposeObject(Base);
  if Index <> nil then DisposeObject(Index);
  inherited Destroy;
end;

function TIndexExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Index' + #13#10 + Base.Dump(Indent + '  ') + Index.Dump(Indent + '  ');
end;

constructor TCallExpr.Create;
begin
  inherited Create;
  Callee := nil;
  Args := TCore_ObjectList.Create(True);
end;

destructor TCallExpr.Destroy;
begin
  if Callee <> nil then DisposeObject(Callee);
  DisposeObject(Args);
  inherited Destroy;
end;

function TCallExpr.Dump(const Indent: string): string;
var
  i: Integer;
  s: string;
begin
  s := '';
  for i := 0 to Args.Count - 1 do
      s := s + TExpression(Args[i]).Dump(Indent + '  ');
  Result := Indent + 'Call' + #13#10 + Callee.Dump(Indent + '  ') + s;
end;

destructor TUnaryExpr.Destroy;
begin
  if Operand <> nil then DisposeObject(Operand);
  inherited Destroy;
end;

function TUnaryExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Unary ' + Op.Text + #13#10 + Operand.Dump(Indent + '  ');
end;

destructor TBinaryExpr.Destroy;
begin
  if Left <> nil then DisposeObject(Left);
  if Right <> nil then DisposeObject(Right);
  inherited Destroy;
end;

function TBinaryExpr.Dump(const Indent: string): string;
begin
  Result := Indent + 'Binary ' + Op.Text + #13#10 + Left.Dump(Indent + '  ') + Right.Dump(Indent + '  ');
end;

function TSyntaxParser.ParseSingleExpression: TExpression;
begin
  { Used by the debugger's evaluator. The caller supplies one expression, not
    a statement sequence; trailing tokens are rejected instead of silently
    truncated. }
  if CurToken = nil then
      RaiseError('expression expected');
  Result := ParseExpression(0);
  if CurToken <> nil then
    begin
      DisposeObject(Result);
      Result := nil;
      RaiseError('unexpected token: ' + CurText);
    end;
end;

constructor TSyntaxParser.Create(const AText: TP_String; AStartPos: Integer);
var
  i: Integer;
begin
  inherited Create(AText, tsPascal);
  FIndex := 0;
  FParseDepth := 0;
  { Recursive-descent parsing shares the host stack. A fixed guard turns
    pathological nesting into a script error instead of a host stack overflow. }
  FMaxParseDepth := 512;
  FCollectErrors := False;
  FMaxIssues := 50;
  FIssues := TCore_ObjectList.Create(True);
  BuildTokens;
  if AStartPos > 1 then
    for i := 0 to FValidCount - 1 do
        if FValid[i]^.bPos >= AStartPos then
          begin
            FIndex := i;
            Break;
          end;
end;

destructor TSyntaxParser.Destroy;
var
  i: Integer;
begin
  for i := 0 to FOwnedCount - 1 do
      Dispose(FOwned[i]);
  if FIssues <> nil then
      DisposeObject(FIssues);
  FIssues := nil;
  inherited Destroy;
end;

function TSyntaxParser.NextRawValid(AIndex: Integer): Integer;
begin
  Result := AIndex;
  while Result < TokenCount do
    begin
      if (Tokens[Result]^.tokenType = ttComment) or (Trim(Tokens[Result]^.Text.Text) = '') then
          Inc(Result)
      else
          Break;
    end;
end;

procedure TSyntaxParser.BuildTokens;
{ Normalizes the lexer stream before parsing: drops comments/blank tokens,
  splits dotted identifiers into member-access tokens, merges multi-char
  operators such as :=, <=, >=, <>, and .. into single symbols. }
var
  i, j, n, k, startPos, tokPos: Integer;
  t, nt: PTokenData;
  s, s2, seg: string;
begin
  FValidCount := 0;
  FOwnedCount := 0;
  n := TokenCount;
  SetLength(FValid, n);
  SetLength(FOwned, n);
  i := 0;
  while i < n do
    begin
      i := NextRawValid(i);
      if i >= n then Break;
      t := Tokens[i];
      s := t^.Text.Text;
      if (t^.tokenType = ttAscii) and (Pos('.', s) > 0) then
        begin
          startPos := 1;
          for k := 1 to Length(s) do
            if s[k] = '.' then
              begin
                if k > startPos then
                  begin
                    seg := Copy(s, startPos, k - startPos);
                    New(nt);
                    nt^.Text := TP_String(seg);
                    nt^.tokenType := ttAscii;
                    nt^.bPos := t^.bPos + startPos - 1;
                    nt^.ePos := t^.bPos + k - 2;
                    nt^.Index := FValidCount;
                    FOwned[FOwnedCount] := nt;
                    Inc(FOwnedCount);
                    FValid[FValidCount] := nt;
                    Inc(FValidCount);
                  end;
                New(nt);
                nt^.Text := TP_String('.');
                nt^.tokenType := ttSymbol;
                tokPos := t^.bPos + k - 1;
                nt^.bPos := tokPos;
                nt^.ePos := tokPos + 1;
                nt^.Index := FValidCount;
                FOwned[FOwnedCount] := nt;
                Inc(FOwnedCount);
                FValid[FValidCount] := nt;
                Inc(FValidCount);
                startPos := k + 1;
              end;
          if startPos <= Length(s) then
            begin
              seg := Copy(s, startPos, Length(s) - startPos + 1);
              New(nt);
              nt^.Text := TP_String(seg);
              nt^.tokenType := ttAscii;
              nt^.bPos := t^.bPos + startPos - 1;
              nt^.ePos := t^.ePos;
              nt^.Index := FValidCount;
              FOwned[FOwnedCount] := nt;
              Inc(FOwnedCount);
              FValid[FValidCount] := nt;
              Inc(FValidCount);
            end;
          i := i + 1;
          Continue;
        end;
      j := NextRawValid(i + 1);
      if j < n then
        begin
          s2 := Tokens[j]^.Text.Text;
          if ((s = ':') and (s2 = '=')) or
             ((s = '<') and ((s2 = '=') or (s2 = '>'))) or
             ((s = '>') and (s2 = '=')) or
             ((s = '.') and (s2 = '.')) then
            begin
              New(nt);
              nt^.Text := TP_String(s + s2);
              nt^.tokenType := ttSpecialSymbol;
              nt^.bPos := t^.bPos;
              nt^.ePos := Tokens[j]^.ePos;
              nt^.Index := FValidCount;
              FOwned[FOwnedCount] := nt;
              Inc(FOwnedCount);
              FValid[FValidCount] := nt;
              Inc(FValidCount);
              i := j + 1;
              Continue;
            end;
        end;
      FValid[FValidCount] := t;
      Inc(FValidCount);
      i := i + 1;
    end;

  { The split branch above turns `0..5` into "0" "." "." "5" and writes those
    tokens straight into FValid, so the pairwise merge never sees them. Collapse
    adjacent '.' tokens here, otherwise range labels and `set` ranges do not
    parse at all. }
  i := 0;
  k := 0;
  while i < FValidCount do
    if (FValid[i]^.Text.Text = '.') and (i + 1 < FValidCount) and
       (FValid[i + 1]^.Text.Text = '.') then
      begin
        New(nt);
        nt^.Text := TP_String('..');
        nt^.tokenType := ttSpecialSymbol;
        nt^.bPos := FValid[i]^.bPos;
        nt^.ePos := FValid[i + 1]^.ePos;
        nt^.Index := k;
        FOwned[FOwnedCount] := nt;
        Inc(FOwnedCount);
        FValid[k] := nt;
        Inc(k);
        i := i + 2;
      end
    else
      begin
        FValid[k] := FValid[i];
        FValid[k]^.Index := k;
        Inc(k);
        i := i + 1;
      end;
  FValidCount := k;
end;

function TSyntaxParser.CurToken: PTokenData;
begin
  if FIndex < FValidCount then
      Result := FValid[FIndex]
  else
      Result := nil;
end;

function TSyntaxParser.CurText: string;
var
  t: PTokenData;
begin
  t := CurToken;
  if t = nil then
      Result := ''
  else
      Result := t^.Text.Text;
end;

procedure TSyntaxParser.Advance;
begin
  Inc(FIndex);
end;

function TSyntaxParser.TokenIs(const S: string): Boolean;
begin
  Result := SameText(CurText, S);
end;

function TSyntaxParser.Accept(const S: string): Boolean;
begin
  Result := TokenIs(S);
  if Result then
      Advance;
end;

procedure TSyntaxParser.RaiseError(const Msg: string);
var
  t: PTokenData;
  p: Integer;
begin
  t := CurToken;
  if t <> nil then
      p := t^.bPos
  else
      p := 0;
  raise EPascalSyntaxError.Create(Msg, p);
end;

procedure TSyntaxParser.EnterParse;
begin
  Inc(FParseDepth);
  if FParseDepth > FMaxParseDepth then
    begin
      Dec(FParseDepth);
      RaiseError('maximum parse depth exceeded');
    end;
end;

procedure TSyntaxParser.LeaveParse;
begin
  if FParseDepth > 0 then
      Dec(FParseDepth);
end;

procedure TSyntaxParser.Expect(const S: string);
begin
  if not Accept(S) then
      RaiseError('"' + S + '" expected');
end;

function TSyntaxParser.BinaryPrec(const Op: string): Integer;
begin
  if SameText(Op, 'or') or SameText(Op, 'xor') then
      Result := 1
  else if SameText(Op, 'and') then
      Result := 2
  else if SameText(Op, '=') or SameText(Op, '<>') or SameText(Op, '<') or
    SameText(Op, '<=') or SameText(Op, '>') or SameText(Op, '>=') or
    SameText(Op, 'in') or SameText(Op, 'is') or SameText(Op, '..') then
      Result := 3
  else if SameText(Op, '+') or SameText(Op, '-') then
      Result := 4
  else if SameText(Op, '*') or SameText(Op, '/') or SameText(Op, 'div') or
    SameText(Op, 'mod') or SameText(Op, 'shl') or SameText(Op, 'shr') then
      Result := 5
  else
      Result := 0;
end;

function TSyntaxParser.ParsePrefix: TExpression;
{ Prefix layer: literals, grouped expressions, unary operators, inherited,
  identifiers. Postfix forms (field/index/call) are folded into the returned
  node by ParseExpression before binary operators are considered. }
var
  t: PTokenData;
  s: string;
  i64: Int64;
  d: Double;
  b: Boolean;
begin
  t := CurToken;
  if t = nil then
      RaiseError('expression expected');

  if Accept('(') then
    begin
      Result := ParseExpression(0);
      Expect(')');
      Exit;
    end;

  if Accept('[') then
    begin
      Result := TSetExpr.Create;
      Result.bPos := t^.bPos;
      if not TokenIs(']') then
        repeat
          TSetExpr(Result).Items.Add(ParseExpression(0));
          if not Accept(',') then
              Break;
        until False;
      Expect(']');
      Result.ePos := t^.ePos;
      Exit;
    end;

  if Accept('-') then
    begin
      Result := TUnaryExpr.Create;
      TUnaryExpr(Result).Op := '-';
      TUnaryExpr(Result).Operand := ParseExpression(6);
      Exit;
    end;

  if Accept('+') then
    begin
      Result := TUnaryExpr.Create;
      TUnaryExpr(Result).Op := '+';
      TUnaryExpr(Result).Operand := ParseExpression(6);
      Exit;
    end;

  if Accept('@') then
    begin
      Result := TUnaryExpr.Create;
      TUnaryExpr(Result).Op := '@';
      TUnaryExpr(Result).Operand := ParseExpression(6);
      Exit;
    end;

  if Accept('^') then
    begin
      Result := TUnaryExpr.Create;
      TUnaryExpr(Result).Op := '^';
      TUnaryExpr(Result).Operand := ParseExpression(6);
      Exit;
    end;

  if TokenIs('not') then
    begin
      Advance;
      Result := TUnaryExpr.Create;
      TUnaryExpr(Result).Op := 'not';
      TUnaryExpr(Result).Operand := ParseExpression(6);
      Exit;
    end;

  if TokenIs('nil') then
    begin
      Advance;
      Result := TNilExpr.Create;
      Result.bPos := t^.bPos;
      Result.ePos := t^.ePos;
      Exit;
    end;

  if SameText(t^.Text.Text, 'true') or SameText(t^.Text.Text, 'false') then
    begin
      b := SameText(t^.Text.Text, 'true');
      Advance;
      Result := TBoolExpr.Create;
      TBoolExpr(Result).Value := b;
      Result.bPos := t^.bPos;
      Result.ePos := t^.ePos;
      Exit;
    end;

  if t^.tokenType = ttNumber then
    begin
      s := t^.Text.Text;
      Advance;
      if TryStrToInt64(s, i64) then
        begin
          Result := TIntExpr.Create;
          TIntExpr(Result).Value := i64;
        end
      else if TryStrToFloat(s, d) then
        begin
          Result := TFloatExpr.Create;
          TFloatExpr(Result).Value := d;
        end
      else
          RaiseError('invalid number:' + s);
      Result.bPos := t^.bPos;
      Result.ePos := t^.ePos;
      Exit;
    end;

  if t^.tokenType = ttTextDecl then
    begin
      s := t^.Text.Text;
      if (Length(s) >= 2) and (s[1] = '''') and (s[Length(s)] = '''') then
        begin
          s := Copy(s, 2, Length(s) - 2);
          s := StringReplace(s, '''''', '''', [rfReplaceAll]);
        end;
      Advance;
      Result := TStringExpr.Create;
      TStringExpr(Result).Value := TP_String(s);
      Result.bPos := t^.bPos;
      Result.ePos := t^.ePos;
      Exit;
    end;

  if TokenIs('inherited') then
    begin
      Result := ParseInheritedExpression;
      Exit;
    end;

  if t^.tokenType = ttAscii then
    begin
      s := t^.Text.Text;
      Advance;
      Result := TIdentExpr.Create;
      TIdentExpr(Result).Name := TP_String(s);
      Result.bPos := t^.bPos;
      Result.ePos := t^.ePos;
      Exit;
    end;

  RaiseError('expression expected:' + CurText);
end;

function TSyntaxParser.ParseExpression(MinPrec: Integer): TExpression;
var
  left, right, idx: TExpression;
  op, fieldName: string;
  prec: Integer;
  call: TCallExpr;
  field: TFieldExpr;
  index: TIndexExpr;
  bPos: Integer;
begin
  EnterParse;
  try
  { Precedence climbing: postfix operations (. [] ()) bind tighter than any
    binary operator; binary operators are consumed only when their precedence
    is at least MinPrec. }
  left := ParsePrefix;
  bPos := left.bPos;
  while True do
    begin
      if Accept('.') then
        begin
          if CurToken = nil then RaiseError('field name expected');
          fieldName := CurText;
          Advance;
          field := TFieldExpr.Create;
          field.Base := left;
          field.FieldName := TP_String(fieldName);
          field.bPos := bPos;
          field.ePos := left.ePos;
          left := field;
          Continue;
        end;

      if Accept('[') then
        begin
          idx := ParseExpression(0);
          index := TIndexExpr.Create;
          index.Base := left;
          index.Index := idx;
          index.bPos := bPos;
          index.ePos := idx.ePos;
          left := index;
          while Accept(',') do
            begin
              idx := ParseExpression(0);
              index := TIndexExpr.Create;
              index.Base := left;
              index.Index := idx;
              index.bPos := bPos;
              index.ePos := idx.ePos;
              left := index;
            end;
          Expect(']');
          Continue;
        end;

      if Accept('(') then
        begin
          call := TCallExpr.Create;
          call.Callee := left;
          call.bPos := bPos;
          if not TokenIs(')') then
            begin
              call.Args.Add(ParseExpression(0));
              while Accept(',') do
                  call.Args.Add(ParseExpression(0));
            end;
          Expect(')');
          call.ePos := CurToken^.bPos;
          left := call;
          Continue;
        end;

      if Accept('^') then
        begin
          Result := TUnaryExpr.Create;
          TUnaryExpr(Result).Op := '^';
          TUnaryExpr(Result).Operand := left;
          Result.bPos := bPos;
          Result.ePos := left.ePos;
          left := Result;
          Continue;
        end;

      op := CurText;
      prec := BinaryPrec(op);
      if (prec = 0) or (prec < MinPrec) then
          Break;

      Advance;
      right := ParseExpression(prec + 1);
      Result := TBinaryExpr.Create;
      TBinaryExpr(Result).Op := TP_String(op);
      TBinaryExpr(Result).Left := left;
      TBinaryExpr(Result).Right := right;
      Result.bPos := bPos;
      Result.ePos := right.ePos;
      left := Result;
    end;

  Result := left;
  finally
    LeaveParse;
  end;
end;

function TSyntaxParser.IsLeftValue(E: TExpression): Boolean;
begin
  Result := (E is TIdentExpr) or (E is TFieldExpr) or (E is TIndexExpr) or
    ((E is TUnaryExpr) and SameText(TUnaryExpr(E).Op.Text, '^'));
end;

procedure TSyntaxParser.RecordError(const AMsg: string; APos: Integer);
{ Adds one diagnostic to the collection. The cap stops a badly broken body
  from flooding the report; nothing is raised here because the caller has
  already decided that the statement is unrecoverable and must be skipped. }
var
  issue: TZPSSyntaxIssue;
  line, col: Integer;
begin
  if FIssues = nil then
      Exit;
  if FIssues.Count >= FMaxIssues then
      Exit;
  issue := TZPSSyntaxIssue.Create;
  issue.MessageText := TP_String(AMsg);
  if APos < 1 then
      APos := 1;
  if (ParsingData.Len > 0) and (APos > ParsingData.Len) then
      APos := ParsingData.Len;
  issue.Position := APos;
  issue.Fatal := False;
  ZPS_Text_Pos_To_Line_Col(ParsingData.Text, APos, line, col);
  issue.Line := line;
  issue.Column := col;
  FIssues.Add(issue);
end;

procedure TSyntaxParser.SkipToSyncPoint(const AExtraStops: array of string);
{ Panic-mode recovery for statement-level errors: consume tokens until a
  boundary that can start a fresh statement. ';' and 'end' are always
  boundaries; AExtraStops adds construct terminators such as 'until'.
  A nested 'begin'/'repeat'/'case'/'try' raises the depth so their own 'end'
  does not end the scan, and the enclosing 'end' is never consumed. }
var
  depth, k: Integer;
  stop: Boolean;
begin
  depth := 0;
  while CurToken <> nil do
    begin
      if depth = 0 then
        begin
          if TokenIs(';') then
              Exit;
          stop := False;
          for k := Low(AExtraStops) to High(AExtraStops) do
            if TokenIs(AExtraStops[k]) then
              begin
                stop := True;
                Break;
              end;
          if stop then
              Exit;
        end;
      if TokenIs('begin') or TokenIs('repeat') or TokenIs('case') or TokenIs('try') then
          Inc(depth)
      else if TokenIs('end') then
        begin
          if depth = 0 then
              Exit;
          Dec(depth);
        end;
      Advance;
    end;
end;

procedure TSyntaxParser.ParseStatementGuarded(AOwner: TCore_ObjectList;
  const AExtraStops: array of string);
{ Parses one statement and appends it to AOwner. In checker mode a syntax
  error is recorded and the scan skips to the next boundary, which is what
  makes several mistakes inside one body visible in a single run. Forward
  progress is enforced even when recovery consumed nothing. }
var
  st: TStatement;
  startIndex: Integer;
begin
  startIndex := FIndex;
  st := TryParseStatementForRecovery(AExtraStops);
  if st <> nil then
      AOwner.Add(st);
  if FCollectErrors and (CurToken <> nil) and (FIndex <= startIndex) then
      Advance;
end;

function TSyntaxParser.TryParseStatementForRecovery(
  const AExtraStops: array of string): TStatement;
{ Returns the parsed statement, or nil when the statement was unrecoverable and
  its diagnostic was recorded. Outside checker mode the error is re-raised,
  which preserves the original fail-fast contract. }
begin
  Result := nil;
  try
    Result := ParseStatement;
  except
    on E: EPascalSyntaxError do
      begin
        if not FCollectErrors then
            raise;
        RecordError(E.Message, E.Position);
        SkipToSyncPoint(AExtraStops);
      end;
  end;
end;

function TSyntaxParser.ReadQualifiedIdent: TP_String;
{ Reads "Name" or "Name1.Name2.Name3". Used for exception type names in
  except handlers, which may be unit-qualified. }
var
  s: string;
begin
  Result := '';
  if CurToken = nil then
      Exit;
  { Copy through a plain string: casting a method call result directly to
    TP_String is rejected by the Delphi compiler. }
  s := CurText;
  Result := TP_String(s);
  Advance;
  while Accept('.') do
    begin
      if CurToken = nil then
          Break;
      s := Result.Text + '.' + CurText;
      Result := TP_String(s);
      Advance;
    end;
end;

function TSyntaxParser.ParseStatement: TStatement;
begin
  EnterParse;
  try
    Result := ParseStatementCore;
  finally
    LeaveParse;
  end;
end;

function TSyntaxParser.ParseStatementCore: TStatement;
var
  e: TExpression;
  v: TExpression;
  assignStmt: TAssignStatement;
  callStmt: TCallStatement;
  callExpr: TCallExpr;
  bPos: Integer;
begin
  { Keyword statements are dispatched first; everything else is parsed as an
    expression and then classified as assignment or call statement. }
  if TokenIs('begin') then
      Exit(ParseBlock);
  if TokenIs('if') then
      Exit(ParseIf);
  if TokenIs('while') then
      Exit(ParseWhile);
  if TokenIs('repeat') then
      Exit(ParseRepeat);
  if TokenIs('for') then
      Exit(ParseFor);
  if TokenIs('case') then
      Exit(ParseCase);
  if TokenIs('with') then
      Exit(ParseWith);

  { Exception mechanism: "try .. except/finally .. end" and "raise". Both are
    statement keywords, never expression prefixes. }
  if TokenIs('try') then
      Exit(ParseTry);
  if TokenIs('raise') then
      Exit(ParseRaise);

  if TokenIs('inherited') then
      Exit(ParseInherited);

  if TokenIs('break') then
    begin
      Advance;
      Result := TBreakStatement.Create;
      Exit;
    end;

  if TokenIs('continue') then
    begin
      Advance;
      Result := TContinueStatement.Create;
      Exit;
    end;

  if TokenIs('exit') then
    begin
      bPos := CurToken^.bPos;
      Advance;
      Result := TExitStatement.Create;
      Result.bPos := bPos;
      Result.ePos := bPos;
      if Accept('(') then
        begin
          { FPC accepts both `Exit` and the empty call form `Exit()`. }
          if TokenIs(')') then
              Advance
          else
            begin
              TExitStatement(Result).ValueExpr := ParseExpression(0);
              Expect(')');
              Result.ePos := TExitStatement(Result).ValueExpr.ePos;
            end;
        end;
      Exit;
    end;

  { A statement must start with a token. Reporting here instead of dereferencing
    CurToken keeps "unexpected end of file" a clean diagnostic. }
  if CurToken = nil then
    begin
      if FCollectErrors then
        begin
          RecordError('statement expected', ParsingData.Len + 1);
          Result := TEmptyStatement.Create;
          Result.bPos := ParsingData.Len + 1;
          Result.ePos := Result.bPos;
          Exit;
        end;
      RaiseError('statement expected');
    end;

  bPos := CurToken^.bPos;
  e := ParseExpression(0);
  if Accept(':=') then
    begin
      if not IsLeftValue(e) then
          RaiseError('assignment target is not a left value');
      v := ParseExpression(0);
      assignStmt := TAssignStatement.Create(e, v);
      assignStmt.bPos := bPos;
      assignStmt.ePos := v.ePos;
      Result := assignStmt;
    end
  else
    begin
      if e is TIdentExpr then
        begin
          callExpr := TCallExpr.Create;
          callExpr.Callee := e;
          callExpr.bPos := e.bPos;
          callExpr.ePos := e.ePos;
          e := callExpr;
        end;
      callStmt := TCallStatement.Create(e);
      callStmt.bPos := bPos;
      callStmt.ePos := e.ePos;
      Result := callStmt;
    end;
end;

function TSyntaxParser.ParseInherited: TStatement;
var
  s: TInheritedStatement;
  bPos: Integer;
  name: string;
begin
  bPos := CurToken^.bPos;
  Expect('inherited');
  s := TInheritedStatement.Create;
  s.bPos := bPos;
  s.ePos := bPos;
  if (CurToken <> nil) and (not TokenIs(';')) and (not TokenIs('end')) and
    (not TokenIs('else')) and (not TokenIs('until')) then
    begin
      name := CurText;
      Advance;
      s.MethodName := TP_String(name);
      if Accept('(') then
        begin
          if not TokenIs(')') then
            begin
              s.Args.Add(ParseExpression(0));
              while Accept(',') do
                  s.Args.Add(ParseExpression(0));
            end;
          Expect(')');
        end;
    end;
  s.ePos := CurToken^.bPos;
  Result := s;
end;

function TSyntaxParser.ParseInheritedExpression: TExpression;
var
  e: TInheritedExpr;
  bPos: Integer;
  name: string;
begin
  bPos := CurToken^.bPos;
  Expect('inherited');
  e := TInheritedExpr.Create;
  e.bPos := bPos;
  e.ePos := bPos;
  if (CurToken <> nil) and (CurToken^.tokenType = ttAscii) and
    (not TokenIs('and')) and (not TokenIs('or')) and (not TokenIs('xor')) and
    (not TokenIs('div')) and (not TokenIs('mod')) and (not TokenIs('shl')) and
    (not TokenIs('shr')) and (not TokenIs('in')) and (not TokenIs('is')) then
    begin
      name := CurText;
      Advance;
      e.MethodName := TP_String(name);
    end;
  if Accept('(') then
    begin
      if not TokenIs(')') then
        begin
          e.Args.Add(ParseExpression(0));
          while Accept(',') do
              e.Args.Add(ParseExpression(0));
        end;
      Expect(')');
    end;
  e.ePos := CurToken^.bPos;
  Result := e;
end;

function TSyntaxParser.ParseIf: TStatement;
var
  cond: TExpression;
  thenStmt, elseStmt: TStatement;
  s: TIfStatement;
begin
  Expect('if');
  cond := ParseExpression(0);
  Expect('then');
  thenStmt := ParseStatement;
  elseStmt := nil;
  if Accept('else') then
      elseStmt := ParseStatement;
  s := TIfStatement.Create;
  s.Condition := cond;
  s.ThenStmt := thenStmt;
  s.ElseStmt := elseStmt;
  s.bPos := cond.bPos;
  if elseStmt <> nil then s.ePos := elseStmt.ePos else s.ePos := thenStmt.ePos;
  Result := s;
end;

function TSyntaxParser.ParseWhile: TStatement;
var
  cond: TExpression;
  body: TStatement;
  s: TWhileStatement;
begin
  Expect('while');
  cond := ParseExpression(0);
  Expect('do');
  body := ParseStatement;
  s := TWhileStatement.Create;
  s.Condition := cond;
  s.Body := body;
  s.bPos := cond.bPos;
  s.ePos := body.ePos;
  Result := s;
end;

function TSyntaxParser.ParseRepeat: TStatement;
var
  body: TCompoundStatement;
  cond: TExpression;
  s: TRepeatStatement;
begin
  Expect('repeat');
  body := TCompoundStatement.Create;
  while (CurToken <> nil) and (not TokenIs('until')) do
    begin
      if Accept(';') then
          Continue;
      ParseStatementGuarded(body.Items, ['until']);
      if not Accept(';') then
        begin
          if not TokenIs('until') then
              RaiseError('";" expected');
        end;
    end;
  Expect('until');
  cond := ParseExpression(0);
  s := TRepeatStatement.Create;
  s.Body := body;
  s.UntilCond := cond;
  s.bPos := body.bPos;
  s.ePos := cond.ePos;
  Result := s;
end;

function TSyntaxParser.ParseFor: TStatement;
var
  name: string;
  fromExpr, toExpr, collection: TExpression;
  body: TStatement;
  downFlag: Boolean;
begin
  Expect('for');
  if CurToken = nil then RaiseError('for variable expected');
  name := CurText;
  Advance;
  if Accept('in') then
    begin
      collection := ParseExpression(0);
      Expect('do');
      body := ParseStatement;
      Result := TForInStatement.Create;
      TForInStatement(Result).VarName := TP_String(name);
      TForInStatement(Result).Collection := collection;
      TForInStatement(Result).Body := body;
      Result.bPos := collection.bPos;
      Result.ePos := body.ePos;
      Exit;
    end;
  Expect(':=');
  fromExpr := ParseExpression(0);
  if Accept('to') then
      downFlag := False
  else
    begin
      Expect('downto');
      downFlag := True;
    end;
  toExpr := ParseExpression(0);
  Expect('do');
  body := ParseStatement;
  Result := TForStatement.Create;
  TForStatement(Result).VarName := TP_String(name);
  TForStatement(Result).FromExpr := fromExpr;
  TForStatement(Result).ToExpr := toExpr;
  TForStatement(Result).Down := downFlag;
  TForStatement(Result).Body := body;
  Result.bPos := fromExpr.bPos;
  Result.ePos := body.ePos;
end;

function TSyntaxParser.ParseCase: TStatement;
var
  selector: TExpression;
  item: TCaseItem;
  elseStmt: TStatement;
  s: TCaseStatement;
begin
  Expect('case');
  selector := ParseExpression(0);
  Expect('of');
  s := TCaseStatement.Create;
  s.Selector := selector;
  s.bPos := selector.bPos;
  while (CurToken <> nil) and (not TokenIs('else')) and (not TokenIs('end')) do
    begin
      item := TCaseItem.Create;
      item.Values.Add(ParseExpression(0));
      while Accept(',') do
          item.Values.Add(ParseExpression(0));
      Expect(':');
      item.Stmt := TryParseStatementForRecovery(['else']);
      Accept(';');
      s.Items.Add(item);
    end;
  elseStmt := nil;
  if Accept('else') then
    begin
      elseStmt := ParseStatement;
      Accept(';');
    end;
  Expect('end');
  s.ElseStmt := elseStmt;
  if elseStmt <> nil then s.ePos := elseStmt.ePos else s.ePos := selector.ePos;
  Result := s;
end;

function TSyntaxParser.ParseWith: TStatement;
{ with <expr> [, <expr>]* do <statement>

  All contexts are parsed before the body, and the node is created first so a
  parse error frees whatever was already built. }
var
  context: TExpression;
  body: TStatement;
  s: TWithStatement;
begin
  Expect('with');
  s := TWithStatement.Create;
  context := ParseExpression(0);
  if context = nil then
    begin
      s.Free;
      Exit(nil);
    end;
  s.AddContext(context);
  while Accept(',') do
    begin
      context := ParseExpression(0);
      if context = nil then
        begin
          s.Free;
          Exit(nil);
        end;
      s.AddContext(context);
    end;
  Expect('do');
  body := ParseStatement;
  s.Body := body;
  s.bPos := s.Context.bPos;
  if body <> nil then
      s.ePos := body.ePos
  else
      s.ePos := s.bPos;
  Result := s;
end;

function TSyntaxParser.ParseTry: TStatement;
{ try <body> except <handler list> [else <stmts>] end
  try <body> finally <stmts> end
  A bare "except" block without "on" clauses is the Delphi catch-all form and
  is stored in ElseStmt with an empty handler list; the runtime distinguishes
  the two meanings by Handlers.Count. The node is created first so that any
  parse error frees the partially built subtree instead of leaking it. }
var
  s: TTryStatement;
  firstName: string;
  first, varName, typeName: TP_String;
  handler: TExceptHandler;
  onPos: Integer;
begin
  Expect('try');
  s := TTryStatement.Create;
  try
    s.Body := ParseStatementSequence(['except', 'finally', 'end']);
    if Accept('except') then
      begin
        if TokenIs('on') then
          begin
            while TokenIs('on') do
              begin
                if CurToken <> nil then
                    onPos := CurToken^.bPos
                else
                    onPos := 0;
                Advance;
                if CurToken = nil then
                    RaiseError('exception type expected');
                { Copy through a plain string: casting a method call result
                  directly to TP_String is rejected by the Delphi compiler. }
                firstName := CurText;
                first := TP_String(firstName);
                Advance;
                varName := '';
                if Accept(':') then
                  begin
                    { "on E: Type do" - the identifier seen first is the variable. }
                    varName := first;
                    typeName := ReadQualifiedIdent;
                  end
                else
                  begin
                    { "on Type do" - no variable binding. }
                    typeName := first;
                    while Accept('.') do
                      begin
                        if CurToken = nil then
                            Break;
                        firstName := typeName.Text + '.' + CurText;
                        typeName := TP_String(firstName);
                        Advance;
                      end;
                  end;
                if typeName.Text = '' then
                    RaiseError('exception type expected');
                Expect('do');
                handler := TExceptHandler.Create;
                handler.VariableName := varName;
                handler.TypeName := typeName;
                handler.Stmt := ParseStatement;
                handler.bPos := onPos;
                if handler.Stmt <> nil then
                    handler.ePos := handler.Stmt.ePos
                else
                    handler.ePos := onPos;
                s.Handlers.Add(handler);
                Accept(';');
              end;
            if Accept('else') then
                s.ElseStmt := ParseStatementSequence(['end']);
          end
        else if not TokenIs('end') then
          begin
            { Catch-all exception body. }
            s.ElseStmt := ParseStatementSequence(['end']);
          end;
        Expect('end');
      end
    else if Accept('finally') then
      begin
        s.FinallyBody := ParseStatementSequence(['end']);
        Expect('end');
      end
    else
        RaiseError('"except" or "finally" expected after try body');
    if s.Body <> nil then
        s.bPos := s.Body.bPos
    else
        s.bPos := 0;
    if CurToken <> nil then
        s.ePos := CurToken^.bPos
    else
        s.ePos := s.bPos;
    Result := s;
  except
    DisposeObject(s);
    raise;
  end;
end;

function TSyntaxParser.ParseRaise: TStatement;
{ raise;                -> re-raise the exception currently being handled
  raise <expression>;   -> raise a string, an exception value, or an instance }
var
  bPos: Integer;
  expr: TExpression;
  s: TRaiseStatement;
begin
  if CurToken = nil then
      RaiseError('raise expected');
  bPos := CurToken^.bPos;
  Expect('raise');
  expr := nil;
  if (CurToken <> nil) and (not TokenIs(';')) and (not TokenIs('end')) and
    (not TokenIs('else')) and (not TokenIs('until')) and
    (not TokenIs('except')) and (not TokenIs('finally')) then
      expr := ParseExpression(0);
  s := TRaiseStatement.Create;
  s.Expr := expr;
  s.bPos := bPos;
  if expr <> nil then
      s.ePos := expr.ePos
  else
      s.ePos := bPos;
  Result := s;
end;

function TSyntaxParser.ParseBlock: TStatement;
var
  b: TCompoundStatement;
  bPos: Integer;
begin
  b := TCompoundStatement.Create;
  if CurToken <> nil then bPos := CurToken^.bPos else bPos := 0;
  b.bPos := bPos;
  Expect('begin');
  while (CurToken <> nil) and (not TokenIs('end')) do
    begin
      if Accept(';') then
          Continue;
      { Guarded parse: in checker mode one broken statement is reported and
        skipped, and the rest of the block still gets parsed. }
      ParseStatementGuarded(b.Items, []);
      if not Accept(';') then
        begin
          if not TokenIs('end') then
              RaiseError('";" expected');
        end;
    end;
  Expect('end');
  if CurToken <> nil then b.ePos := CurToken^.bPos else b.ePos := bPos;
  Result := b;
end;

function TSyntaxParser.ParseStatementSequence(const AStopWords: array of string): TStatement;
var
  b: TCompoundStatement;
  function IsStopWord: Boolean;
  var
    k: Integer;
  begin
    Result := False;
    for k := Low(AStopWords) to High(AStopWords) do
      if TokenIs(AStopWords[k]) then
        begin
          Result := True;
          Exit;
        end;
  end;
begin
  b := TCompoundStatement.Create;
  if CurToken <> nil then b.bPos := CurToken^.bPos else b.bPos := 0;
  while CurToken <> nil do
    begin
      if IsStopWord then
          Break;
      if Accept(';') then
          Continue;
      ParseStatementGuarded(b.Items, AStopWords);
      if not Accept(';') then
        begin
          if not IsStopWord then
              RaiseError('";" expected');
        end;
    end;
  if CurToken <> nil then b.ePos := CurToken^.bPos else b.ePos := b.bPos;
  Result := b;
end;

function TSyntaxParser.CurrentPos: Integer;
begin
  if CurToken <> nil then
      Result := CurToken^.bPos
  else
      Result := ParsingData.Len + 1;
end;

function TSyntaxParser.ParseMethodBody: TStatement;
begin
  while (CurToken <> nil) and (not TokenIs('begin')) do
      Advance;
  if CurToken = nil then
      RaiseError('method body expected');
  Result := ParseBlock;
end;

end.
