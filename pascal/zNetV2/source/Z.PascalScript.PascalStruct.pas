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
  Unit: Z.PascalScript.PascalStruct
  Layer: Pascal declaration semantics
  Purpose: extends the generic parser with Pascal-specific rules for classes,
           records, methods, properties, constants, and type resolution.
  Notes:
    - Skip* helpers intentionally recover from unsupported declarations.
    - Self-referencing class return types are resolved after the class shell
      exists; this is required for Clone-like factory methods.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.PascalStruct;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Types, StrUtils, Z.Core, Variants,
  Z.Parsing, Z.UnicodeMixedLib, Z.Expression, Z.UPascalStrings, Z.PascalStrings,
  Z.PascalScript.Parsing, Z.PascalScript.Syntax, Z.Status, Z.ListEngine, Z.MemoryStream;

type
  TPascalParsingData = record
    Engine: TParsingEngine;
    LastKeyword: TP_String;
    Tolerant: Boolean;
    CaptureTopLevel: Boolean;
    ParamParseFailed: Boolean;
    { Cached copy of the parser source. ParsingData.Text returns a fresh string
      on every read, so hot scan loops must use this field instead. }
    SourceText: USystemString;
  end;

  { Pascal-specific parser layered on TTextParsing. The class keeps the
    declaration containers in TParsingEngine.Decl and builds executable method
    bodies through TPascalScript.Syntax. Tolerant mode is used by WrapperGen. }
  TPascalParsing = class(TTextParsing)
  protected
    SearchedConstList: TCore_ListForObj;
    SearchConstInSelfImp: Boolean;
    procedure ExpressionGetValueForConst(const Decl: SystemString; var ValType: TExpressionDeclType; var Value: Variant);

    function EvaluateConst(c: TConstDecl): Variant; overload;
    function EvaluateConst(Decl: TP_String; SearchImp: Boolean): Variant; overload;

    procedure InitSearchConstVar;
    procedure FreeSearchConstVar;
  public
    PascalData: TPascalParsingData;

    procedure PostError(const s: TP_String); overload;
    procedure PostError(const s: TP_String; const cOffset: Integer); overload;

    function IsUnitEnd(const cOffset: Integer): Boolean;
    function IsEof(const cOffset: Integer): Boolean;

    procedure StdParsingModel(IncludeList: TIncludeList; var ParsePos: Integer);
    procedure ParsingUses(IncludeList: TIncludeList; var ParsePos: Integer);

    function ParsingTypeRecord(TypeList: TTypeList; recName: TP_String; var ParsePos: Integer): TTypeRecordDecl;
    procedure ParsingTypeEnum(TypeList: TTypeList; enumName: TP_String; declStart: Integer; var ParsePos: Integer);
    procedure ParsingTypeClass(TypeList: TTypeList; className: TP_String; declStart: Integer; var ParsePos: Integer);
    procedure ParsingTypeDecl(TypeList: TTypeList; var ParsePos: Integer);
    function ResolveOrdinalBound(TypeList: TTypeList; const BoundText: TP_String;
      out OrdinalValue: Int64; out BoundBaseDecl: TP_String): Boolean;

    procedure ParsingConst(ConstList: TConstDeclList; var ParsePos: Integer);
    procedure ParsingVar(VarList: TVarDeclList; var ParsePos: Integer);
    function ParseInlineType(TypeList: TTypeList; const ADecl: TP_String;
      AInImp: Boolean): TTypeDecl;

    procedure ParsingParam(Param: TMethod_VarStruct; var ParsePos: Integer);
    procedure ParsingVarDeclList(VarList: TVarDeclList; InImp: Boolean; var ParsePos: Integer);
    procedure ParsingProcMethod(MethodList: TMethodList; var ParsePos: Integer);
    procedure ParsingFuncMethod(MethodList: TMethodList; var ParsePos: Integer);
    function IsMethodDirective(const AWord: TP_String): Boolean;
    procedure ConsumeTrailingMethodDirectives(var APos: Integer);
    procedure SkipInterfaceMethodResolution(var APos: Integer);
    procedure ParsingClassMethodImplementation(const AQualifiedName: TP_String;
      MethodList: TMethodList; AIsFunction: Boolean; var ParsePos: Integer);
    procedure ParseMethodBodyOf(md: TMethodDecl; var ParsePos: Integer);


    procedure ParseMainBlock(MethodList: TMethodList; var ParsePos: Integer);
    procedure ParseSectionBlock(MethodList: TMethodList; const AName: TP_String;
      const AStopWords: array of string; var ParsePos: Integer);
    procedure ParseUnitTail(MethodList: TMethodList; var ParsePos: Integer);
    procedure ParsingLocalDecls(md: TMethodDecl; var ParsePos: Integer);
    procedure ParseClassMethodBodyOf(md: TClassMethod; var ParsePos: Integer);
    procedure ParsingClassMethodLocalDecls(md: TClassMethod; var ParsePos: Integer);

    { Single place where a body parse failure is turned into either a fatal
      parser error (normal mode) or a collected diagnostic plus resume offset
      (syntax-checker mode). AErrPos is the exact offending offset. }
    function SyntaxCheckActive: Boolean;
    { Moves diagnostics collected inside a body parser into the engine and
      returns True when any exist. Must be called on BOTH the success and the
      failure path: with statement-level recovery a body can finish "normally"
      while still carrying mistakes, and those must not be lost. }
    function FlushBodyIssues(sp: TSyntaxParser): Boolean;
    procedure ReportBodyParseError(sp: TSyntaxParser; const AMsg: string;
      AErrPos: Integer; var ParsePos: Integer);
    { Next offset of a declaration keyword at or after AFromPos, or 0 at EOF.
      GetWordBeginPos/GetWordEndPos skip comments and string literals, so raw
      text scanning cannot match a keyword inside them. }
    function FindDeclResync(AFromPos: Integer): Integer;

    procedure ParsingPrimary(
      IncludeList: TIncludeList;
      ConstList: TConstDeclList;
      VarList: TVarDeclList;
      TypeList: TTypeList;
      MethodList: TMethodList;
      var ParsePos: Integer);

    function Aborted: Boolean;

    constructor Create(const AText: TP_String);
    destructor Destroy; override;

    function Parsing: Boolean; override;
  end;

function ParsingPascalCode(Code: TP_String; PasingEng: TParsingEngine): Boolean;

implementation

uses Z.Pascal_Code_Tool;

{ Forward declaration: constant parsing needs this scanner before the helper's
  full implementation appears below in the file. }
function SkipBalancedInitializer(const S: USystemString; AStart: Integer): Integer; forward;

function SkipConstTypeText(const S: TP_String; AStart: Integer): Integer;
{ Scans a typed-constant type expression and returns the position of the
  top-level '=' or ';'. Unlike GetWordEndPos it does not stop at spaces, so
  "array[0..Count - 1] of TIdentMapEntry" is kept intact. Brackets, generic
  angle brackets, strings and comments are balanced. }
var
  p, L, depth: Integer;
  c: Char;
  txt: USystemString;
begin
  p := AStart;
  txt := S.Text;
  L := Length(txt);
  depth := 0;
  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''') then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '{' then
        begin
          Inc(p);
          while (p <= L) and (txt[p] <> '}') do
              Inc(p);
          if p <= L then
              Inc(p);
        end
      else if (c = '/') and (p < L) and (txt[p + 1] = '/') then
        begin
          Inc(p, 2);
          while (p <= L) and (txt[p] <> #10) do
              Inc(p);
        end
      else if (c = '(') and (p < L) and (txt[p + 1] = '*') then
        begin
          Inc(p, 2);
          while (p < L) and not ((txt[p] = '*') and (txt[p + 1] = ')')) do
              Inc(p);
          Inc(p, 2);
        end
      else if c = '[' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = ']' then
        begin
          if depth > 0 then
              Dec(depth);
          Inc(p);
        end
      else if c = '(' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = ')' then
        begin
          if depth > 0 then
              Dec(depth);
          Inc(p);
        end
      else if c = '<' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = '>' then
        begin
          if depth > 0 then
              Dec(depth);
          Inc(p);
        end
      else if (depth = 0) and ((c = '=') or (c = ';')) then
          Exit(p)
      else
          Inc(p);
    end;
  Result := L + 1;
end;




{ Recovery helper: skip an unsupported var/type section without consuming the
  next real section keyword. Used when the full declaration grammar cannot
  represent a construct but the rest of the unit should remain parseable. }
function SkipPascalVarSection(const S: TP_String; APos: Integer): Integer;
var
  p, L, wEnd, depth: Integer;
  w: string;
  txt: USystemString;
begin
  p := APos;
  txt := S.Text;
  L := Length(txt);
  depth := 0;
  while p <= L do
    begin
      if txt[p] in ['A'..'Z', 'a'..'z', '_'] then
        begin
          wEnd := p;
          while (wEnd <= L) and (txt[wEnd] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(wEnd);
          w := LowerCase(Copy(txt, p, wEnd - p));
          if (depth = 0) and
            ((w = 'type') or (w = 'const') or (w = 'resourcestring') or
            (w = 'threadvar') or (w = 'function') or (w = 'procedure') or
            (w = 'constructor') or (w = 'destructor') or (w = 'implementation') or
            (w = 'begin') or (w = 'initialization') or (w = 'finalization') or
            (w = 'end')) then
            begin
              Result := p;
              Exit;
            end;
          if (w = 'record') or (w = 'class') or (w = 'object') then
              Inc(depth)
          else if w = 'end' then
            begin
              if depth > 0 then
                  Dec(depth);
            end;
          p := wEnd;
        end
      else
          Inc(p);
    end;
  Result := L + 1;
end;

function SkipPascalGenericDecl(const S: TP_String; APos: Integer): Integer;
var
  p, L, wEnd, q, depth: Integer;
  w: string;
  sawBody: Boolean;
  txt: USystemString;
begin
  p := APos;
  txt := S.Text;
  L := Length(txt);
  depth := 0;
  sawBody := False;
  while p <= L do
    begin
      if txt[p] in ['A'..'Z', 'a'..'z', '_'] then
        begin
          wEnd := p;
          while (wEnd <= L) and (txt[wEnd] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(wEnd);
          w := LowerCase(Copy(txt, p, wEnd - p));
          if (w = 'class') or (w = 'record') or (w = 'object') then
            begin
              Inc(depth);
              sawBody := True;
            end
          else if w = 'end' then
            begin
              if depth > 0 then
                  Dec(depth);
              if sawBody and (depth = 0) then
                begin
                  q := wEnd;
                  while (q <= L) and (txt[q] <> ';') do
                      Inc(q);
                  if q <= L then
                      Exit(q + 1)
                  else
                      Exit(L + 1);
                end;
            end;
          p := wEnd;
        end
      else
          Inc(p);
    end;
  Result := L + 1;
end;

function SkipProceduralTypeSignature(const S: TP_String; APos: Integer): Integer;
{ Returns the position of the semicolon that terminates a procedural type
  signature. Nested parameter parentheses, strings and comments are skipped,
  so "procedure (A: array of Integer)" is not cut at the first inner semicolon. }
var
  p, L, depth: Integer;
  c: Char;
  txt: USystemString;
begin
  p := APos;
  txt := S.Text;
  L := Length(txt);
  depth := 0;
  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''') then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '{' then
        begin
          Inc(p);
          while (p <= L) and (txt[p] <> '}') do
              Inc(p);
          if p <= L then
              Inc(p);
        end
      else if (c = '/') and (p < L) and (txt[p + 1] = '/') then
        begin
          Inc(p, 2);
          while (p <= L) and (txt[p] <> #10) do
              Inc(p);
        end
      else if c = '(' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = ')' then
        begin
          if depth > 0 then
              Dec(depth);
          Inc(p);
        end
      else if (c = ';') and (depth = 0) then
          Exit(p)
      else
          Inc(p);
    end;
  Result := L;
end;

function SkipPascalInterfaceBody(const S: TP_String; APos: Integer): Integer;
{ Skips an interface declaration body up to and including its terminating
  "end;". Interface members are method signatures and GUID attributes only;
  a plain textual scan avoids the top-level declaration loop treating every
  method as a type declaration (which is quadratic on large ActiveX units). }
var
  p, L, q, depth: Integer;
  c: Char;
  txt: USystemString;
begin
  p := APos;
  txt := S.Text;
  L := Length(txt);
  if p > L then
      Exit(L + 1);

  { Skip an optional base-interface list: interface(IUnknown). }
  if txt[p] = '(' then
    begin
      depth := 0;
      while p <= L do
        begin
          if txt[p] = '(' then
              Inc(depth)
          else if txt[p] = ')' then
            begin
              Dec(depth);
              if depth = 0 then
                begin
                  Inc(p);
                  Break;
                end;
            end;
          Inc(p);
        end;
    end;

  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''') then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '{' then
        begin
          Inc(p);
          while (p <= L) and (txt[p] <> '}') do
              Inc(p);
          if p <= L then
              Inc(p);
        end
      else if (c = '/') and (p < L) and (txt[p + 1] = '/') then
        begin
          Inc(p, 2);
          while (p <= L) and (txt[p] <> #10) do
              Inc(p);
        end
      else if c in ['A'..'Z', 'a'..'z', '_'] then
        begin
          q := p;
          while (q <= L) and (txt[q] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(q);
          if SameText(Copy(txt, p, q - p), 'end') then
            begin
              while (q <= L) and (txt[q] <> ';') do
                  Inc(q);
              if q <= L then
                  Exit(q + 1)
              else
                  Exit(L + 1);
            end;
          p := q;
        end
      else
          Inc(p);
    end;
  Result := L + 1;
end;

function SkipPascalDeclaration(const S: TP_String; APos: Integer): Integer;
var
  p, L, depth: Integer;
  c: Char;
  txt: USystemString;
begin
  p := APos;
  txt := S.Text;
  L := Length(txt);
  depth := 0;
  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''' ) then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '(' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = ')' then
        begin
          if depth > 0 then
              Dec(depth);
          Inc(p);
        end
      else if (c = ';') and (depth = 0) then
        begin
          Inc(p);
          Result := p;
          Exit;
        end
      else
          Inc(p);
    end;
  Result := L + 1;
end;

function SkipAttributeBlock(const S: TP_String; APos: Integer): Integer;
var
  p, L, depth: Integer;
  c: Char;
  txt: USystemString;
begin
  Result := APos;
  txt := S.Text;
  L := Length(txt);
  p := APos;
  depth := 0;
  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''' ) then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '[' then
        begin
          Inc(depth);
          Inc(p);
        end
      else if c = ']' then
        begin
          Dec(depth);
          Inc(p);
          if depth <= 0 then
            begin
              Result := p;
              Exit;
            end;
        end
      else
          Inc(p);
    end;
  Result := L + 1;
end;

function SkipPascalRecordBody(const S: TP_String; APos: Integer): Integer;
var
  p, L, depth, wEnd: Integer;
  c: Char;
  w: string;
  txt: USystemString;
begin
  Result := APos;
  txt := S.Text;
  L := Length(txt);
  p := APos;
  depth := 1;
  while p <= L do
    begin
      c := txt[p];
      if c = '''' then
        begin
          Inc(p);
          while p <= L do
            begin
              if txt[p] = '''' then
                begin
                  if (p < L) and (txt[p + 1] = '''' ) then
                      Inc(p, 2)
                  else
                    begin
                      Inc(p);
                      Break;
                    end;
                end
              else
                  Inc(p);
            end;
        end
      else if c = '{' then
        begin
          Inc(p);
          while (p <= L) and (txt[p] <> '}') do
              Inc(p);
          Inc(p);
        end
      else if (c = '/') and (p < L) and (txt[p + 1] = '/') then
        begin
          while (p <= L) and not (txt[p] in [#10, #13]) do
              Inc(p);
        end
      else if c in ['A'..'Z', 'a'..'z', '_'] then
        begin
          wEnd := p;
          while (wEnd <= L) and (txt[wEnd] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(wEnd);
          w := LowerCase(Copy(txt, p, wEnd - p));
          if w = 'record' then
              Inc(depth)
          else if w = 'end' then
            begin
              Dec(depth);
              if depth = 0 then
                begin
                  p := wEnd;
                  while (p <= L) and (txt[p] <> ';') do
                      Inc(p);
                  if p <= L then
                      Inc(p);
                  Result := p;
                  Exit;
                end;
            end;
          p := wEnd;
        end
      else
          Inc(p);
    end;
end;

function SkipSourceTrivia(const S: TP_String; APos: Integer): Integer;var
  L, p: Integer;
  c: Char;
  txt: USystemString;
begin
  Result := APos;
  txt := S.Text;
  L := Length(txt);
  while Result <= L do
    begin
      c := txt[Result];
      if Ord(c) <= 32 then
          Inc(Result)
      else if Ord(c) = $FEFF then
          Inc(Result)
      else if c = '{' then
        begin
          p := Result + 1;
          while (p <= L) and (txt[p] <> '}') do
              Inc(p);
          Result := p + 1;
        end
      else if (c = '(') and (Result + 1 <= L) and (txt[Result + 1] = '*') then
        begin
          p := Result + 2;
          while (p + 1 <= L) and not ((txt[p] = '*') and (txt[p + 1] = ')')) do
              Inc(p);
          Result := p + 2;
        end
      else if (c = '/') and (Result + 1 <= L) and (txt[Result + 1] = '/') then
        begin
          p := Result + 2;
          while (p <= L) and not (txt[p] in [#10, #13]) do
              Inc(p);
          Result := p;
        end
      else
          Break;
    end;
end;

function ReadParamTypeText(const S: USystemString; AStart: Integer;
  out ATypeText: string): Integer;
{ * Reads one complete parameter type starting at AStart.
  * A parameter type may contain spaces (for example "array of Integer",
  * "set of Byte", "string[20]" or a procedural type), so a plain word scan
  * would stop at the first space and corrupt the parameter list.
  * The scan stops at a top-level ';', ')' or '=' while tracking nested
  * parentheses, brackets and generic angle brackets.
  * @Param S      : normalized unit source text.
  * @Param AStart : first character of the type token.
  * @Param ATypeText : trimmed type text without the terminating delimiter.
  * @Return       : position of the terminating delimiter. }
var
  p, L, parenDepth, bracketDepth, angleDepth: Integer;
  c: WideChar;
begin
  L := Length(S);
  parenDepth := 0;
  bracketDepth := 0;
  angleDepth := 0;
  p := AStart;
  while p <= L do
    begin
      c := S[p];
      case c of
        '(':
            Inc(parenDepth);
        ')':
            if parenDepth > 0 then
                Dec(parenDepth)
            else
                Break;
        '[':
            Inc(bracketDepth);
        ']':
            if bracketDepth > 0 then
                Dec(bracketDepth);
        '<':
            Inc(angleDepth);
        '>':
            if angleDepth > 0 then
                Dec(angleDepth);
        ';':
            if (parenDepth = 0) and (bracketDepth = 0) and (angleDepth = 0) then
                Break;
        '=':
            if (parenDepth = 0) and (bracketDepth = 0) and (angleDepth = 0) then
                Break;
      end;
      Inc(p);
    end;
  ATypeText := Trim(string(Copy(S, AStart, p - AStart)));
  Result := p;
end;

function ReadParamDefaultText(const S: USystemString; AStart: Integer;
  out AText: string): Integer;
{ * Reads a default-parameter expression up to the next top-level ';' or ')'.
  * Keeps commas inside brackets/parentheses and inside quoted strings, so
  * defaults such as `[1,2]`, `Foo(1,2)` and `'a;b'` survive intact. }
var
  p, L, parenDepth, bracketDepth: Integer;
  c: WideChar;
  inQuote: Boolean;
begin
  L := Length(S);
  parenDepth := 0;
  bracketDepth := 0;
  inQuote := False;
  p := AStart;
  while p <= L do
    begin
      c := S[p];
      if inQuote then
        begin
          if c = '''' then
            begin
              if (p < L) and (S[p + 1] = '''') then
                  Inc(p)
              else
                  inQuote := False;
            end;
        end
      else
        begin
          case c of
            '''': inQuote := True;
            '(': Inc(parenDepth);
            ')':
              if parenDepth > 0 then
                  Dec(parenDepth)
              else
                  Break;
            '[': Inc(bracketDepth);
            ']':
              if bracketDepth > 0 then
                  Dec(bracketDepth);
            ';', ',':
              if (parenDepth = 0) and (bracketDepth = 0) then
                  Break;
          end;
        end;
      Inc(p);
    end;
  AText := Trim(string(Copy(S, AStart, p - AStart)));
  Result := p;
end;

function ParseArrayTypeDecl(const Decl: TP_String;
  out LowB, HighB: Int64; out IsDyn: Boolean; out ElemDecl: TP_String): Boolean;
var
  s, bounds, lowS, highS, restBounds, elemText: string;
  p, dotPos, commaPos: Integer;
begin
  Result := False;
  LowB := 0;
  HighB := -1;
  IsDyn := True;
  ElemDecl := '';
  restBounds := '';

  s := Trim(Decl.Text);
  if not SameText(Copy(s, 1, 5), 'array') then
      Exit;
  Delete(s, 1, 5);
  s := Trim(s);

  if (s <> '') and (s[1] = '[') then
    begin
      p := Pos(']', s);
      if p <= 0 then
          Exit;
      bounds := Trim(Copy(s, 2, p - 2));
      Delete(s, 1, p);
      s := Trim(s);

      dotPos := Pos('..', bounds);
      commaPos := Pos(',', bounds);
      if dotPos <= 0 then
        begin
          { Pascal allows an ordinal type as the complete index, e.g.
            array[char] of char or array[Boolean] of Byte. The shim only
            needs the element type, so accept it with neutral bounds. }
          LowB := 0;
          HighB := 0;
          restBounds := '';
          if commaPos > 0 then
              restBounds := Trim(Copy(bounds, commaPos + 1,
                Length(bounds) - commaPos));
          IsDyn := False;
        end
      else if commaPos > 0 then
        begin
          if commaPos < dotPos then
            begin
              { A symbolic first index followed by more dimensions, for
                example array[Boolean, 0..2]. Keep the remaining dimensions. }
              LowB := 0;
              HighB := 0;
              restBounds := Trim(Copy(bounds, commaPos + 1,
                Length(bounds) - commaPos));
              IsDyn := False;
            end
          else
            begin
              lowS := Trim(Copy(bounds, 1, dotPos - 1));
              highS := Trim(Copy(bounds, dotPos + 2, commaPos - dotPos - 2));
              restBounds := Trim(Copy(bounds, commaPos + 1,
                Length(bounds) - commaPos));
              if (lowS = '') or (highS = '') or (restBounds = '') then
                  Exit;
              if (not TryStrToInt64(lowS, LowB)) or
                (not TryStrToInt64(highS, HighB)) then
                begin
                  { Symbolic bounds such as ADS_MAX_CFG_PATH - 1 are valid
                    Pascal but have no compile-time value here.  The shim only
                    needs the element type, so use neutral bounds. }
                  LowB := 0;
                  HighB := 0;
                end
              else if HighB < LowB then
                  Exit;
              IsDyn := False;
            end;
        end
      else
        begin
          lowS := Trim(Copy(bounds, 1, dotPos - 1));
          highS := Trim(Copy(bounds, dotPos + 2, Length(bounds)));
          if (lowS = '') or (highS = '') then
              Exit;
          if (not TryStrToInt64(lowS, LowB)) or
            (not TryStrToInt64(highS, HighB)) then
            begin
              LowB := 0;
              HighB := 0;
            end
          else if HighB < LowB then
              Exit;
          IsDyn := False;
        end;
    end;

  if not SameText(Copy(s, 1, 2), 'of') then
      Exit;
  Delete(s, 1, 2);
  elemText := Trim(s);
  { A variable declaration such as
      DefaultFieldClasses: array[TFieldType] of TFieldClass = (...);
    reaches this scanner as the complete "array ... = (...)" text.  The
    initializer is not part of the element type, and the trailing semicolon
    must not leak into the type lookup. }
  p := Pos('=', elemText);
  if p > 0 then
      elemText := Trim(Copy(elemText, 1, p - 1));
  if (elemText <> '') and (elemText[Length(elemText)] = ';') then
      elemText := Trim(Copy(elemText, 1, Length(elemText) - 1));
  if elemText = '' then
      Exit;
  if restBounds <> '' then
      ElemDecl := TP_String('array[' + restBounds + '] of ' + elemText)
  else
      ElemDecl := TP_String(elemText);
  Result := True;
end;

procedure TPascalParsing.ExpressionGetValueForConst(const Decl: SystemString; var ValType: TExpressionDeclType; var Value: Variant);
var
  c: TConstDecl;
begin
  c := PascalData.Engine.FindConst(Decl, True, SearchConstInSelfImp);
  if c = nil then
    begin
      { Scoped enum constants such as TColors.SystemColor live in external
        RTL units that a shim scan may not have source for. In tolerant mode
        keep the interface parseable and use a neutral integer placeholder. }
      if PascalData.Engine.TolerantParsing then
        begin
          ValType := edtInt;
          Value := 0;
          Exit;
        end;
      ValType := edtUnknow;
      PostError('const value decl Illegal:' + Decl);
      Exit;
    end;

  Value := EvaluateConst(c);
  if Aborted then
    begin
      ValType := edtUnknow;
      Exit;
    end;

  ValType := VariantToExpressionDeclType(Value);
  if ValType = edtUnknow then
    begin
      if PascalData.Engine.TolerantParsing then
        begin
          ValType := edtInt;
          Value := 0;
        end
      else
          PostError('const value type Illegal:' + Decl);
    end;
end;

function TPascalParsing.EvaluateConst(c: TConstDecl): Variant;
var
  i: Integer;
begin
  if not VarIsNull(c.Value) then
    begin
      Exit(c.Value);
    end
  else if SearchedConstList = nil then
    begin
      SearchedConstList := TCore_ListForObj.Create;

      SearchedConstList.Add(c);
      SearchConstInSelfImp := c.Owner.Owner.InImp;
      try
        Result := EvaluateExpressionValue_M(False, nil, TPascalParsing, tsPascal, c.ValueTextDecl, ExpressionGetValueForConst);
      except
      end;

      FreeAndNil(SearchedConstList);
    end
  else if SearchedConstList.IndexOf(c) >= 0 then
    begin
      PostError('cycle define const:' + c.Name);
    end
  else
    begin
      SearchedConstList.Add(c);
      SearchConstInSelfImp := c.Owner.Owner.InImp;

      try
        Result := EvaluateExpressionValue_M(False, nil, TPascalParsing, tsPascal, c.ValueTextDecl, ExpressionGetValueForConst);
      except
      end;

      i := 0;
      while i < SearchedConstList.Count do
        if SearchedConstList[i] = c then
            SearchedConstList.Delete(i)
        else
            Inc(i);

    end;
end;

function TPascalParsing.EvaluateConst(Decl: TP_String; SearchImp: Boolean): Variant;
begin
  SearchedConstList := TCore_ListForObj.Create;

  SearchConstInSelfImp := SearchImp;
  try
    Result := EvaluateExpressionValue_M(False, nil, TPascalParsing, tsPascal, Decl, ExpressionGetValueForConst);
  except
  end;

  FreeAndNil(SearchedConstList);
end;

procedure TPascalParsing.InitSearchConstVar;
begin
  SearchedConstList := nil;
  SearchConstInSelfImp := False;
end;

procedure TPascalParsing.FreeSearchConstVar;
begin
end;

procedure TPascalParsing.PostError(const s: TP_String);
{ Declaration-level failure without a usable offset. PostError always aborts
  parsing, so the diagnostic is recorded as fatal. }
begin
  if s = '' then
      DoStatus('Error %s.pas', [PascalData.Engine.CodeStruct.Name.Text])
  else
      DoStatus('Error %s.pas - info:%s', [PascalData.Engine.CodeStruct.Name.Text, s.Text]);

  { Checker mode: keep the message so the report is never empty. }
  if (PascalData.Engine <> nil) and PascalData.Engine.SyntaxCheckMode then
      PascalData.Engine.AddSyntaxIssueRaw(s.Text, True);

  if (PascalData.Engine.Global <> nil) and
    (PascalData.Engine.Global.MainUnit <> nil) then
    begin
      if PascalData.Engine.Global.MainUnit.LastErrorText = '' then
          PascalData.Engine.Global.MainUnit.LastErrorText := s
      else
          PascalData.Engine.Global.MainUnit.LastErrorText :=
            PascalData.Engine.Global.MainUnit.LastErrorText + #13#10 + s;
    end;

  PascalData.Engine.Global.Aborted := True;
end;

procedure TPascalParsing.PostError(const s: TP_String; const cOffset: Integer);
var
  pt: TPoint;
  msg: TP_String;
begin
  pt := GetPoint(cOffset);
  if s = '' then
      msg := TP_String(Format('line %d: %s', [pt.y, GetWord(cOffset).Text]))
  else
      msg := TP_String(Format('line %d: %s', [pt.y, s.Text]));
  DoStatus('Error %s.pas - line:%d %s', [PascalData.Engine.CodeStruct.Name.Text, pt.y, s.Text]);

  { Checker mode: record the same diagnostic with its exact line and column,
    so callers get a structured issue instead of parsing status text. The raw
    message is stored, never the already formatted "line N: ..." string. }
  if (PascalData.Engine <> nil) and PascalData.Engine.SyntaxCheckMode then
    begin
      if s = '' then
          PascalData.Engine.AddSyntaxIssue(GetWord(cOffset).Text, cOffset, True)
      else
          PascalData.Engine.AddSyntaxIssue(s.Text, cOffset, True);
    end;

  if (PascalData.Engine.Global <> nil) and
    (PascalData.Engine.Global.MainUnit <> nil) then
    begin
      if PascalData.Engine.Global.MainUnit.LastErrorText = '' then
          PascalData.Engine.Global.MainUnit.LastErrorText := msg
      else
          PascalData.Engine.Global.MainUnit.LastErrorText :=
            PascalData.Engine.Global.MainUnit.LastErrorText + #13#10 + msg;
    end;

  PascalData.Engine.Global.Aborted := True;
end;

function TPascalParsing.IsUnitEnd(const cOffset: Integer): Boolean;
var
  L, newCharPos: Integer;
  cPos, bPos, ePos: Integer;
begin
  L := ParsingData.L;
  cPos := cOffset;
  if cPos < 1 then
      cPos := 1;
  if cPos > L then
      cPos := L;

  while (cPos <= L) and isWordSplitChar(ParsingData.Text[cPos], True, '') do
      Inc(cPos);

  if GetTextDeclPos(cPos, bPos, ePos) then
    begin
      Result := False;
      Exit;
    end;

  newCharPos := GetCommentEndPos(cPos);
  if newCharPos > cPos then
    begin
      Result := IsUnitEnd(newCharPos);
      Exit;
    end;

  Result := ComparePosStr(cPos, 'end.') or (cPos >= L);
end;

function TPascalParsing.IsEof(const cOffset: Integer): Boolean;
begin
  Result := (cOffset >= ParsingData.L);
end;

procedure TPascalParsing.StdParsingModel(IncludeList: TIncludeList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
begin
  ePos := ParsePos;
  bPos := ParsePos;

  while not Aborted do
    begin
    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

procedure TPascalParsing.ParsingUses(IncludeList: TIncludeList; var ParsePos: Integer);
{ Each used unit is resolved through AddIncludeUnit. Failure is fatal here:
  an unresolved uses clause would leave later type lookups ambiguous. }
var
  bPos, ePos: Integer;
begin
  ePos := ParsePos;
  bPos := ParsePos;

  repeat
    bPos := GetWordBeginPos(ePos, ',;');
    ePos := GetWordEndPos(bPos, ',;');
    PascalData.LastKeyword := GetStr(bPos, ePos);

    if False then
      begin
        WriteLn('DBGUSE owner=', PascalData.Engine.CodeStruct.Name.Text,
          ' -> ', PascalData.LastKeyword.Text, ' pos=', bPos);
        {$IFDEF FPC}Flush(Output);{$ENDIF}
      end;

    if not IncludeList.AddIncludeUnit(PascalData.LastKeyword) then
        PostError('parse unit error:' + PascalData.LastKeyword);

  until (Aborted) or (IsUnitEnd(ePos) or SniffingNextChar(ePos, ';'));

  if not Aborted then
    begin
      ParsePos := ePos;
      if False then
        begin
          WriteLn('DBGUSELIST owner=', PascalData.Engine.CodeStruct.Name.Text,
            ' count=', IncludeList.Count);
          {$IFDEF FPC}Flush(Output);{$ENDIF}
        end;
    end;
end;

function NextCodePos(const AText: string; AStart: Integer): Integer; forward;
function SkipPascalTrivia(const AText: string; AStart: Integer): Integer; forward;

procedure TPascalParsing.ParsingTypeEnum(TypeList: TTypeList; enumName: TP_String; declStart: Integer; var ParsePos: Integer);
var
  bPos, ePos, i, depth, valueStart: Integer;
  openPos: Integer;
  j, k: Integer;
  names: TP_ArrayString;
  values: TArray<Int64>;
  count: Integer;
  nextValue: Int64;
  et: TTypeEnumDecl;
  itemName, valueText: TP_String;
  v: Variant;
begin
  { Find the opening parenthesis instead of assuming ParsePos already points at
    it.  Callers may pass '=', whitespace, or the type name; scanning forward
    for '(' also tolerates comments between the '=' and the enum body. }
  openPos := PosEx('(', PascalData.SourceText, ParsePos);
  if openPos > 0 then
      ePos := openPos + 1
  else
      ePos := ParsePos;
  if False then
      WriteLn('DBGENUM start parse=', ParsePos, ' open=', openPos,
        ' e=', ePos, ' ch=[', Copy(PascalData.SourceText, ePos, 40), ']');

  count := 0;
  nextValue := 0;
  SetLength(names, 0);
  SetLength(values, 0);

  while not Aborted do
    begin
      bPos := GetWordBeginPos(ePos, ',)>=(;');
      ePos := GetWordEndPos(bPos, ',)>=(;');
      itemName := GetStr(bPos, ePos);
      if False then
          WriteLn('DBGENUM enum=[', enumName.Text, '] item=[', itemName.Text,
            '] b=', bPos, ' e=', ePos, ' next=[', Copy(PascalData.SourceText, ePos, 16), ']');
      if itemName = '' then
        begin
          PostError('enum item invalidation', bPos);
          Break;
        end;

      SetLength(names, count + 1);
      names[count] := itemName;
      SetLength(values, count + 1);
      values[count] := nextValue;

      { Delphi enums commonly assign explicit values: TokenUser = 1. }
      i := NextCodePos(PascalData.SourceText, ePos);
      if (i <= Length(PascalData.SourceText)) and (PascalData.SourceText[i] = '=') then
        begin
          Inc(i);
          valueStart := i;
          depth := 0;
          while i <= Length(PascalData.SourceText) do
            begin
              case PascalData.SourceText[i] of
                '(': Inc(depth);
                ')':
                  begin
                    if depth = 0 then
                        Break;
                    Dec(depth);
                  end;
                ',':
                  if depth = 0 then
                      Break;
              end;
              Inc(i);
            end;
          valueText := Trim(Copy(PascalData.SourceText, valueStart, i - valueStart));
          if valueText <> '' then
            begin
              v := EvaluateConst(valueText, True);
              if VarIsNumeric(v) then
                  values[count] := v
              else
                  values[count] := StrToInt64Def(valueText, nextValue);
            end;
          ePos := i;
        end;

      nextValue := values[count] + 1;
      Inc(count);

      ePos := SkipPascalTrivia(PascalData.SourceText, ePos);
      if (ePos <= Length(PascalData.SourceText)) and
        (PascalData.SourceText[ePos] = ')') then
        begin
          Inc(ePos);
          { Delphi allows directives after an enum body, for example
            "TThreadPriority = (...) platform;". Consume them up to the
            terminating semicolon so "platform" is not mistaken for the next
            type name. }
          while (ePos <= Length(PascalData.SourceText)) and
            (PascalData.SourceText[ePos] <> ';') do
              Inc(ePos);
          Break;
        end;

      if (ePos <= Length(PascalData.SourceText)) and
        (PascalData.SourceText[ePos] = ',') then
          Inc(ePos)
      else if PascalData.Tolerant then
        begin
          { Conditional branches can place two alternatives back-to-back
            without a comma after the last item of the first branch.  Keep
            scanning; duplicate names are removed below. }
          if ePos > Length(PascalData.SourceText) then
              Break;
        end
      else
        begin
          PostError('enum item separator invalidation', ePos);
          Break;
        end;
    end;

  if not Aborted then
    begin
      { Drop duplicate names produced by two conditional branches of the same
        enum (for example SUPPORTS_EXPL_ENUMS and its fallback). }
      j := 0;
      for i := 0 to count - 1 do
        begin
          k := 0;
          while (k < j) and not SameText(names[k].Text, names[i].Text) do
              Inc(k);
          if k = j then
            begin
              names[j] := names[i];
              values[j] := values[i];
              Inc(j);
            end;
        end;
      if j <> count then
        begin
          SetLength(names, j);
          SetLength(values, j);
          count := j;
        end;

      et := TTypeEnumDecl.Create(TypeList);
      et.Name := enumName;
      et.Names := names;
      et.Values := values;
      et.bPos := declStart;
      et.ePos := ePos;
      et.DeclText := GetStr(declStart, ePos);
      TypeList.AddTypeDecl(et);
      { The enum declaration is terminated by ';'. Consume it here; otherwise
        the outer declaration loop treats the semicolon as an empty declaration
        and can run to end of unit. }
      if (ePos <= Length(PascalData.SourceText)) and
        (PascalData.SourceText[ePos] = ';') then
          Inc(ePos);
      ParsePos := ePos;
    end;
end;

function NextCodePos(const AText: string; AStart: Integer): Integer;
begin
  Result := AStart;
  while (Result <= Length(AText)) and (AText[Result] in [#0..#32]) do
      Inc(Result);
end;

function SkipPascalTrivia(const AText: string; AStart: Integer): Integer;
{ Skip whitespace and all three Pascal comment forms.  Enum bodies in the
  Delphi RTL often put a brace comment directly after the final item,
  before the closing parenthesis; the generic token helpers stop at the
  brace and then mistake the missing comma for a syntax error. }
var
  p, L: Integer;
begin
  p := AStart;
  L := Length(AText);
  while p <= L do
    begin
      if AText[p] in [#0..#32] then
          Inc(p)
      else if AText[p] = '{' then
        begin
          Inc(p);
          while (p <= L) and (AText[p] <> '}') do
              Inc(p);
          if p <= L then
              Inc(p);
        end
      else if (p + 1 <= L) and (AText[p] = '(') and (AText[p + 1] = '*') then
        begin
          Inc(p, 2);
          while (p + 1 <= L) and not ((AText[p] = '*') and (AText[p + 1] = ')')) do
              Inc(p);
          if p + 1 <= L then
              Inc(p, 2);
        end
      else if (p + 1 <= L) and (AText[p] = '/') and (AText[p + 1] = '/') then
        begin
          Inc(p, 2);
          while (p <= L) and not (AText[p] in [#10, #13]) do
              Inc(p);
        end
      else
          Break;
    end;
  Result := p;
end;

function SkipTypeExpression(const AText: string; AStart: Integer): Integer;
{ Scan a type expression up to '=', ';' or ')' at angle/paren depth zero.
  Generic instantiations such as TDictionary<String, Integer> contain commas
  that must not split a variable or parameter declaration. }
var
  p, L, angle, paren: Integer;
begin
  p := AStart;
  L := Length(AText);
  angle := 0;
  paren := 0;
  while p <= L do
    begin
      case AText[p] of
        '<': Inc(angle);
        '>': if angle > 0 then Dec(angle);
        '(': Inc(paren);
        ')':
          begin
            if paren > 0 then
                Dec(paren)
            else if angle = 0 then
                Break;
          end;
        '=', ';':
          if (angle = 0) and (paren = 0) then
              Break;
      end;
      Inc(p);
    end;
  Result := p;
end;

procedure TPascalParsing.ParsingTypeClass(TypeList: TTypeList; className: TP_String; declStart: Integer; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  cd: TTypeClassDecl;
  declText, memberName, typName: TP_String;
  kid: TPascal_Keyword;
  field: TClassMemberField;
  meth: TClassMethod;
  prop: TClassMemberProperty;
  rt: TVarDecl;
  inheritedName: TP_String;
  inheritedType: TTypeDecl;
  s, low: string;
  pRead, pWrite, typeEnd: Integer;
  pIndex: Integer;
  fieldPos: Integer;
  CurrentVisibility: TClassMemberVisibility;
  ClassVarSection, ClassPropertyPrefix, MethodClassPrefix, MethodStaticPrefix: Boolean;
  LookPos, DirectiveEnd: Integer;
  NextPos: Integer;
  ClosePos: Integer;
  propIndexed: Boolean;
  propIndexType: TP_String;
  DirectiveText, NextText: TP_String;
  SkipMethod: Boolean;
  NestedPos, NestedWordEnd: Integer;
  TypeDepth, TypeWordPos, TypeWordEnd: Integer;
  LastLoopPos: Integer;
  PrevWord: TP_String;
  q: Integer;
  WordText: string;
  LoopGuard, TypeGuard, StallCount: Integer;
begin
  { The class shell is created first so members can refer to the class itself.
    Visibility defaults to public; private/protected members are parsed but not
    emitted by WrapperGen. }
  ePos := ParsePos;
  LastLoopPos := -1;
  LoopGuard := 0;
  TypeGuard := 0;
  StallCount := 0;
  if False then
      WriteLn('DBGCLASS enter name=[', className.Text, '] declStart=', declStart,
        ' parsePos=', ParsePos, ' ctx=[', Copy(PascalData.SourceText, ParsePos, 40), ']');
  cd := TTypeClassDecl.Create(TypeList);
  cd.Name := className;
  cd.bPos := declStart;
  CurrentVisibility := cmvPublic;
  ClassVarSection := False;

  bPos := NextCodePos(PascalData.SourceText, ePos);
  { `class helper for T` is a helper, not a class with an ancestor. Wrapping it
    as a TObject-derived class is wrong: its constructor belongs to the helped
    type and RTTI has no standalone class to register. }
  LookPos := GetWordEndPos(bPos, ' ;:()');
  if SameText(GetStr(bPos, LookPos).Text, 'helper') then
      cd.IsClassHelper := True;
  { Delphi permits class modifiers before the optional ancestor list:
    "TStructuredType = class abstract(TRttiType);". They are not the base
    class. Skip them so an empty class body is recognized by the early-exit
    path instead of swallowing the next class declarations. }
  while bPos <= Length(PascalData.SourceText) do
    begin
      LookPos := GetWordEndPos(bPos, ';:()');
      NextText := GetStr(bPos, LookPos);
      if SameText(NextText.Text, 'abstract') or SameText(NextText.Text, 'sealed') then
          bPos := NextCodePos(PascalData.SourceText, LookPos)
      else
          Break;
    end;
  if (bPos <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, bPos, 1) = '(') then
    begin
      ePos := bPos + 1;
      bPos := GetWordBeginPos(ePos, '()');
      ePos := GetWordEndPos(bPos, '()');
      inheritedName := GetStr(bPos, ePos);
      { Preserve the literal base name before attempting resolution. The
        wrapper generator uses it to avoid inventing a TObject base when the
        declaring unit is outside the parsed closure. }
      cd.InheritedName := inheritedName.Text;
      inheritedType := PascalData.Engine.FindOverType(inheritedName, True, TypeList.Owner.InImp);
      if inheritedType = nil then
        begin
          if not PascalData.Tolerant then
            begin
              PostError('class inherited type invalidation:' + inheritedName, bPos);
              DisposeObject(cd);
              Exit;
            end;

        end
      else if not (inheritedType is TTypeClassDecl) then
        begin
          if not PascalData.Tolerant then
            begin
              PostError('class inherited type is not a class:' + inheritedName, bPos);
              DisposeObject(cd);
              Exit;
            end;
        end
      else
          cd.InheritedDecl := TTypeClassDecl(inheritedType);
      while (ePos <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, ePos, 1) <> ')') do
          Inc(ePos);
      if ePos <= Length(PascalData.SourceText) then
          Inc(ePos);
    end
  else
    { No ancestor list. Move the class-body cursor past any skipped modifiers
      such as "class abstract"; otherwise "abstract" is parsed as a member
      declaration and the following "private" visibility is lost. }
    ePos := bPos;

  { An empty class body such as "EInvalidGraphic = class(Exception);" must
    stop at its own semicolon. Otherwise the following declaration is parsed
    as a class member and the rest of the type block is swallowed. }
  LookPos := NextCodePos(PascalData.SourceText, ePos);
  if (LookPos <= Length(PascalData.SourceText)) and
    (Copy(PascalData.SourceText, LookPos, 1) = ';') then
    begin
      ePos := LookPos + 1;
      cd.ePos := ePos;
      cd.DeclText := GetStr(declStart, ePos);
      TypeList.AddTypeDecl(cd);
      ParsePos := ePos;
      Exit;
    end;

  while not Aborted do
    begin


      if ePos <= LastLoopPos then
        begin
          Inc(StallCount);
          if StallCount > 50 then
            begin
              { Some malformed or deeply conditional class member makes the
                member parser stop before its start position.  Skip that
                declaration instead of creeping forward one character at a
                time. }
              ePos := SkipPascalDeclaration(ParsingData.Text, LastLoopPos);
              if ePos <= LastLoopPos then
                  Inc(ePos);
              StallCount := 0;
            end
          else
              Inc(ePos);
          if ePos > Length(PascalData.SourceText) then
              Break;
        end
      else
          StallCount := 0;
      LastLoopPos := ePos;
      Inc(LoopGuard);
      if LoopGuard > 20000 then
        begin
          PostError('class member loop guard', ePos);
          Break;
        end;

      NestedPos := ePos;
      while (NestedPos <= Length(PascalData.SourceText)) and
        isWordSplitChar(PascalData.SourceText[NestedPos], True, '') do
          Inc(NestedPos);
      if (NestedPos <= Length(PascalData.SourceText)) and
        (Copy(PascalData.SourceText, NestedPos, 1) = '[') then
        begin
          ePos := SkipAttributeBlock(ParsingData.Text, NestedPos);
          Continue;
        end;

      { Delphi allows "strict private type", "strict protected type" and the
        same combinations without "type". Treat the strict prefix as a
        visibility modifier; when a following "type" token is present, leave
        ePos on that token so the normal kType branch skips the nested type
        section instead of consuming it as an unknown field. }
      if (NestedPos + 6 <= Length(PascalData.SourceText)) and
        SameText(Copy(PascalData.SourceText, NestedPos, 6), 'strict') and
        (not (PascalData.SourceText[NestedPos + 6] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        begin
          LookPos := NestedPos + 6;
          while (LookPos <= Length(PascalData.SourceText)) and
            isWordSplitChar(PascalData.SourceText[LookPos], True, '') do
              Inc(LookPos);
          bPos := GetWordBeginPos(LookPos, ';:');
          ePos := GetWordEndPos(bPos, ';:');
          NextText := GetStr(bPos, ePos);
          if SameText(NextText.Text, 'private') then
              CurrentVisibility := cmvPrivate
          else if SameText(NextText.Text, 'protected') then
              CurrentVisibility := cmvProtected
          else if SameText(NextText.Text, 'public') then
              CurrentVisibility := cmvPublic
          else if SameText(NextText.Text, 'published') then
              CurrentVisibility := cmvPublished
          else
            begin
              ePos := NestedPos;
              Continue;
            end;
          ClassVarSection := False;
          LookPos := NextCodePos(PascalData.SourceText, ePos);
          bPos := GetWordBeginPos(LookPos, ';:');
          LookPos := GetWordEndPos(bPos, ';:');
          NextText := GetStr(bPos, LookPos);
          if SameText(NextText.Text, 'type') then
              ePos := bPos
          else
              ePos := LookPos;
          Continue;
        end;

      if (NestedPos + 6 <= Length(PascalData.SourceText)) and
        SameText(Copy(PascalData.SourceText, NestedPos, 6), 'public') and
        (not (PascalData.SourceText[NestedPos + 6] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        begin
          CurrentVisibility := cmvPublic;
          ClassVarSection := False;
          ePos := NestedPos + 6;
          Continue;
        end;
      if (NestedPos + 7 <= Length(PascalData.SourceText)) and
        SameText(Copy(PascalData.SourceText, NestedPos, 7), 'private') and
        (not (PascalData.SourceText[NestedPos + 7] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        begin
          CurrentVisibility := cmvPrivate;
          ClassVarSection := False;
          ePos := NestedPos + 7;
          Continue;
        end;
      if (NestedPos + 9 <= Length(PascalData.SourceText)) and
        SameText(Copy(PascalData.SourceText, NestedPos, 9), 'protected') and
        (not (PascalData.SourceText[NestedPos + 9] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        begin
          CurrentVisibility := cmvProtected;
          ClassVarSection := False;
          ePos := NestedPos + 9;
          Continue;
        end;
      if (NestedPos + 9 <= Length(PascalData.SourceText)) and
        SameText(Copy(PascalData.SourceText, NestedPos, 9), 'published') and
        (not (PascalData.SourceText[NestedPos + 9] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        begin
          CurrentVisibility := cmvPublished;
          ClassVarSection := False;
          ePos := NestedPos + 9;
          Continue;
        end;

      bPos := GetWordBeginPos(ePos, ';:');
      ePos := GetWordEndPos(bPos, ';:');
      declText := GetStr(bPos, ePos);
      if False then
          WriteLn('DBGMEMBER class=', className.Text, ' pos=', bPos,
            ' end=', ePos, ' decl=[', declText.Text, ']');
      if declText = '' then
          Break;

      ClassPropertyPrefix := False;
      MethodClassPrefix := False;
      MethodStaticPrefix := False;
      if SameText(declText.Text, 'class') or SameText(declText.Text, 'static') then
        begin
          if SameText(declText.Text, 'static') then
              MethodStaticPrefix := True
          else
              MethodClassPrefix := True;
          bPos := GetWordBeginPos(ePos + 1, ';:');
          ePos := GetWordEndPos(bPos, ';:');
          NextText := GetStr(bPos, ePos);
          if SameText(NextText.Text, 'var') then
            begin
              ClassVarSection := True;
              Continue;
            end
          else if SameText(NextText.Text, 'property') then
            begin
              declText := NextText;
              ClassPropertyPrefix := True;
            end
          else if SameText(NextText.Text, 'function') or SameText(NextText.Text, 'procedure') or
            SameText(NextText.Text, 'constructor') or SameText(NextText.Text, 'destructor') then
              declText := NextText
          else
            begin
              if PascalData.Tolerant then
                begin
                  while (ePos <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, ePos, 1) <> ';') do
                      Inc(ePos);
                  if ePos <= Length(PascalData.SourceText) then
                      Inc(ePos);
                  Continue;
                end;
              PostError('class modifier invalidation:' + NextText.Text, bPos);
              Break;
            end;
        end;

      if SameText(declText.Text, 'var') then
        begin
          ClassVarSection := False;
          Continue;
        end;




      ePos := SkipPascalTrivia(PascalData.SourceText, ePos);
      NestedPos := ePos;
      while (NestedPos <= Length(PascalData.SourceText)) and
        isWordSplitChar(PascalData.SourceText[NestedPos], True, '') do
          Inc(NestedPos);
      if (NestedPos <= Length(PascalData.SourceText)) and
        (Copy(PascalData.SourceText, NestedPos, 1) = '=') then
        begin
          Inc(NestedPos);
          bPos := GetWordBeginPos(NestedPos, ';');
          NestedWordEnd := GetWordEndPos(bPos, ';');
          NextText := GetStr(bPos, NestedWordEnd);
          if SameText(NextText.Text, 'record') then
            begin
              ePos := SkipPascalRecordBody(ParsingData.Text, NestedWordEnd);
              Continue;
            end;
          ePos := NestedPos;
          while (ePos <= Length(PascalData.SourceText)) and
            (Copy(PascalData.SourceText, ePos, 1) <> ';') do
              Inc(ePos);
          if ePos <= Length(PascalData.SourceText) then
              Inc(ePos);
          Continue;
        end;

      if SameText(declText.Text, 'public') then
        begin
          ClassVarSection := False;
          CurrentVisibility := cmvPublic;
          Continue;
        end
      else if SameText(declText.Text, 'private') then
        begin
          ClassVarSection := False;
          CurrentVisibility := cmvPrivate;
          Continue;
        end
      else if SameText(declText.Text, 'protected') then
        begin
          ClassVarSection := False;
          CurrentVisibility := cmvProtected;
          Continue;
        end
      else if SameText(declText.Text, 'published') then
        begin
          ClassVarSection := False;
          CurrentVisibility := cmvPublished;
          Continue;
        end;

      kid := Pascal_Keyword(declText);

      if SameText(declText.Text, 'const') then
        begin
          { Class const sections hold typed constants with expression
            initializers; they are not fields and can contain nested
            parentheses that the field parser does not understand. }
          ePos := SkipPascalDeclaration(ParsingData.Text, ePos);
          if ePos <= bPos then
              Inc(ePos);
          Continue;
        end;

      if kid = kType then
        begin


          TypeDepth := 0;
          TypeWordPos := ePos;
          PrevWord := '';
          TypeGuard := 0;
          while TypeWordPos <= Length(PascalData.SourceText) do
            begin
              Inc(TypeGuard);
              if TypeGuard > 200000 then
                begin
                  PostError('nested type scan guard', TypeWordPos);
                  Break;
                end;
              bPos := GetWordBeginPos(TypeWordPos);
              TypeWordEnd := GetWordEndPos(bPos);
              NextText := GetStr(bPos, TypeWordEnd);
              WordText := LowerCase(Trim(NextText.Text));
              while (WordText <> '') and (WordText[Length(WordText)] in
                [';', '.', ',', ':', ')', ']', '}']) do
                  SetLength(WordText, Length(WordText) - 1);
              while (WordText <> '') and (WordText[1] in ['(', '[', '{']) do
                  Delete(WordText, 1, 1);
              if False then
                  WriteLn('DBGTYPE word=[', NextText.Text, '] token=[', WordText,
                    '] depth=', TypeDepth, ' pos=', bPos);
              { A nested type section may contain classes, records and objects.
                Only declarations introduced by "=" (or "packed record") open a
                body; "class property", "class function" and "class var" are
                member modifiers and must not increase the nesting depth. }
              if (SameText(WordText, 'class')) or
                (Copy(WordText, 1, 6) = 'class(') then
                begin
                  LookPos := NextCodePos(PascalData.SourceText, TypeWordEnd);
                  if (LookPos > Length(PascalData.SourceText)) or
                    (not ((Copy(PascalData.SourceText, LookPos, 2) = 'of') and
                    ((LookPos + 2) <= Length(PascalData.SourceText)) and
                    (not (PascalData.SourceText[LookPos + 2] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])))) then
                    begin
                      q := bPos - 1;
                      while (q >= 1) and isWordSplitChar(PascalData.SourceText[q], True, '') do
                          Dec(q);
                      if (q >= 1) and (PascalData.SourceText[q] = '=') then
                          Inc(TypeDepth);
                    end;
                end
              else if SameText(WordText, 'record') or
                SameText(WordText, 'object') then
                begin
                  q := bPos - 1;
                  while (q >= 1) and isWordSplitChar(PascalData.SourceText[q], True, '') do
                      Dec(q);
                  if (q >= 1) and ((PascalData.SourceText[q] = '=') or
                    SameText(PrevWord.Text, 'packed') or
                    { An unnamed record field such as "FStatus: record" has a
                      colon before the record keyword. It must still increase
                      the nesting depth; otherwise its "end" closes the
                      enclosing class and the rest of the class is swallowed. }
                    (PascalData.SourceText[q] = ':')) then
                      Inc(TypeDepth);
                end
              else if SameText(WordText, 'end') then
                begin
                  if TypeDepth > 0 then
                      Dec(TypeDepth)
                  else
                    begin
                      ePos := bPos;
                      Break;
                    end;
                end
              else if (TypeDepth = 0) and
                (SameText(WordText, 'private') or SameText(WordText, 'protected') or
                SameText(WordText, 'public') or SameText(WordText, 'published') or
                SameText(WordText, 'var')) then
                begin
                  ePos := bPos;
                  Break;
                end;
              PrevWord := TP_String(WordText);
              if TypeWordEnd <= TypeWordPos then
                  Inc(TypeWordPos)
              else
                  TypeWordPos := TypeWordEnd;
            end;
          Continue;
        end;

      if kid = kEnd then
        begin
          { A class body may end with a directive before the semicolon, for
            example "end deprecated 'Use ...';". Consume through the semicolon
            so the directive is not parsed as the next type or class name. }
          while (ePos <= Length(PascalData.SourceText)) and
            (PascalData.SourceText[ePos] <> ';') do
              Inc(ePos);
          if ePos <= Length(PascalData.SourceText) then
              Inc(ePos);
          Break;
        end
      else if kid in [kPublic, kPrivate, kProtected, kPublished] then
        begin
          ClassVarSection := False;
          case kid of
            kPrivate: CurrentVisibility := cmvPrivate;
            kProtected: CurrentVisibility := cmvProtected;
            kPublic: CurrentVisibility := cmvPublic;
            kPublished: CurrentVisibility := cmvPublished;
          end;
          Continue;
        end
      else if kid in [kProcedure, kFunction, kConstructor, kDestructor] then
        begin
          SkipMethod := False;
          bPos := GetWordBeginPos(ePos, '(;:');
          ePos := GetWordEndPos(bPos, '(;:');
          memberName := GetStr(bPos, ePos);

          meth := TClassMethod.Create(cd);
          meth.Name := memberName;
          meth.Visibility := CurrentVisibility;
          if kid = kConstructor then
              Include(meth.ClassMethodTypes, cmdConstructor);
          if kid = kDestructor then
              Include(meth.ClassMethodTypes, cmdDestroy);
          if MethodClassPrefix then
              Include(meth.ClassMethodTypes, cmtClass);
          if MethodStaticPrefix then
              Include(meth.ClassMethodTypes, cmtStatic);

          NextPos := NextCodePos(PascalData.SourceText, ePos);
          if (NextPos <= Length(PascalData.SourceText)) and (PascalData.SourceText[NextPos] = '(') then
            begin
              ePos := NextPos + 1;
              ParsingVarDeclList(meth.ParamList.VarList, TypeList.Owner.InImp, ePos);
              if PascalData.ParamParseFailed then
                begin
                  while (ePos <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, ePos, 1) <> ';') do
                      Inc(ePos);
                  if ePos <= Length(PascalData.SourceText) then
                      Inc(ePos);
                  DisposeObject(meth);
                  Continue;
                end;
            end;

          NextPos := NextCodePos(PascalData.SourceText, ePos);
          if (NextPos <= Length(PascalData.SourceText)) and (PascalData.SourceText[NextPos] = ':') then
            begin
              ePos := NextPos + 1;
              bPos := GetWordBeginPos(ePos, ';');
              ePos := GetWordEndPos(bPos, ';');
              typName := GetStr(bPos, ePos);

              rt := TVarDecl.Create(meth.LocalVarList.VarList);
              rt.Name := 'Result';
              rt.TypeDecl := typName;
              rt.ValueType := PascalData.Engine.FindOverType(typName, True, TypeList.Owner.InImp);
              { The class shell exists before its methods are parsed, but the
                engine's type table may not yet resolve its own name. Treat a
                return type equal to the current class as a self-reference. }
              if (rt.ValueType = nil) and (cd <> nil) and SameText(typName.Text, cd.Name.Text) then
                  rt.ValueType := cd;
              rt.InitValue := Null;
              rt.InitValueDecl := '';
              rt.OperationDecl := '';
              if rt.ValueType = nil then
                begin
                  if not PascalData.Tolerant then
                    begin
                      PostError('class method return type invalidation:' + typName, bPos);
                      DisposeObject(rt);
                      Break;
                    end;


                  DisposeObject(rt);
                  rt := nil;
                  SkipMethod := True;
                end;
              meth.ReturnDecl := rt;
            end;

          NextPos := NextCodePos(PascalData.SourceText, ePos);
          if (NextPos <= Length(PascalData.SourceText)) and (PascalData.SourceText[NextPos] = ';') then
              ePos := NextPos + 1
          else
            begin
              if PascalData.Tolerant then
                begin

                  while (ePos <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, ePos, 1) <> ';') do
                      Inc(ePos);
                  if ePos <= Length(PascalData.SourceText) then
                      Inc(ePos);
                  DisposeObject(meth);
                  Continue;
                end;
              PostError('class method terminator missing:' + memberName, ePos);
              DisposeObject(meth);
              Break;
            end;

          while not Aborted do
            begin
              LookPos := NextCodePos(PascalData.SourceText, ePos);
              bPos := LookPos;
              while (LookPos <= Length(PascalData.SourceText)) and
                (PascalData.SourceText[LookPos] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
                  Inc(LookPos);
              DirectiveEnd := LookPos;
              DirectiveText := GetStr(bPos, DirectiveEnd);
              if SameText(DirectiveText.Text, 'virtual') then
                  Include(meth.ClassMethodTypes, cmtVirtual)
              else if SameText(DirectiveText.Text, 'override') then
                  Include(meth.ClassMethodTypes, cmtOverride)
              else if SameText(DirectiveText.Text, 'abstract') then
                  Include(meth.ClassMethodTypes, cmtAbstract)
              else if SameText(DirectiveText.Text, 'overload') then
                  Include(meth.ClassMethodTypes, cmtOverload)
              else if SameText(DirectiveText.Text, 'static') then
                  Include(meth.ClassMethodTypes, cmtStatic)
              else
                  Break;
              LookPos := NextCodePos(PascalData.SourceText, DirectiveEnd);
              if (LookPos <= Length(PascalData.SourceText)) and
                (PascalData.SourceText[LookPos] = ';') then
                  ePos := LookPos + 1
              else
                begin
                  ePos := DirectiveEnd;
                  Break;
                end;
            end;

          if SkipMethod then
              DisposeObject(meth)
          else
              cd.Add(meth);
        end
      else if SameText(declText.Text, 'property') then
        begin
          bPos := GetWordBeginPos(ePos, ':;[');
          ePos := GetWordEndPos(bPos, ':;[');
          memberName := GetStr(bPos, ePos);

          NextPos := NextCodePos(PascalData.SourceText, ePos);
          if (NextPos <= Length(PascalData.SourceText)) and (PascalData.SourceText[NextPos] = '[') then
            begin
              ClosePos := NextPos + 1;
              while (ClosePos <= Length(PascalData.SourceText)) and
                (PascalData.SourceText[ClosePos] <> ']') do
                  Inc(ClosePos);
              if ClosePos <= Length(PascalData.SourceText) then
                begin
                  typName := TP_String(Trim(Copy(PascalData.SourceText, NextPos + 1,
                    ClosePos - NextPos - 1)));
                  pIndex := Pos(':', typName.Text);
                  { Keep the full index specification (`x,y:integer`) so the
                    generator can see how many index parameters the property
                    takes. A two-dimensional indexed property cannot be called
                    with the single `[AArgs[0]]` form yet. }
                  propIndexType := TP_String(Trim(typName.Text));
                  ePos := ClosePos + 1;
                end
              else
                begin
                  ePos := NextPos;
                  propIndexType := '';
                end;
              propIndexed := True;
            end
          else
            begin
              propIndexed := False;
              propIndexType := '';
            end;

          prop := TClassMemberProperty.Create(cd);
          prop.Name := memberName;
          prop.Visibility := CurrentVisibility;
          prop.IsClassProperty := ClassPropertyPrefix;
          prop.NativeIndexed := propIndexed;
          prop.IndexType := propIndexType;

          if SniffingNextChar(ePos, ':', ePos) then
            begin
              Inc(ePos);
              bPos := ePos;
              while (bPos <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, bPos, 1) <> ';') do
                  Inc(bPos);
              declText := GetStr(ePos, bPos);
              ePos := bPos;
              s := Trim(declText.Text);
              low := LowerCase(s);
              pRead := Pos('read ', low);
              pWrite := Pos('write ', low);
              typeEnd := Length(s);
              if (pRead > 0) and (pRead - 1 < typeEnd) then
                  typeEnd := pRead - 1;
              if (pWrite > 0) and (pWrite - 1 < typeEnd) then
                  typeEnd := pWrite - 1;
              typName := TP_String(Trim(Copy(s, 1, typeEnd)));
              prop.TypeDecl := typName;
              prop.ValueType := PascalData.Engine.FindOverType(typName, True, TypeList.Owner.InImp);
              if pRead > 0 then
                begin
                  if pWrite > pRead then
                      prop.ReadDecl := TP_String(Trim(Copy(s, pRead + 5, pWrite - pRead - 5)))
                  else
                      prop.ReadDecl := TP_String(Trim(Copy(s, pRead + 5, Length(s))));
                end;
              if pWrite > 0 then
                  prop.WriteDecl := TP_String(Trim(Copy(s, pWrite + 6, Length(s))));
            end;

          bPos := ePos;
          while (bPos <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, bPos, 1) <> ';') do
              Inc(bPos);
          if bPos <= Length(PascalData.SourceText) then
              ePos := bPos + 1
          else
              ePos := Length(PascalData.SourceText) + 1;
          cd.Add(prop);
        end
      else
        begin
          fieldPos := ePos;
          while (fieldPos <= Length(PascalData.SourceText)) and
                ((PascalData.SourceText[fieldPos] = ' ') or (PascalData.SourceText[fieldPos] = #9) or
                 (PascalData.SourceText[fieldPos] = #13) or (PascalData.SourceText[fieldPos] = #10)) do
              Inc(fieldPos);
          if (fieldPos <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, fieldPos, 1) = ':') then
            begin
              ePos := fieldPos + 1;
              bPos := GetWordBeginPos(ePos, ';');
              ePos := GetWordEndPos(bPos, ';');
              typName := GetStr(bPos, ePos);

              field := TClassMemberField.Create(cd);
              field.Name := declText;
              field.Visibility := CurrentVisibility;
              field.IsClassVar := ClassVarSection;
              field.TypeDecl := typName;
              field.ValueType := PascalData.Engine.FindOverType(typName, True, TypeList.Owner.InImp);
              if field.ValueType = nil then
                begin
                  if not PascalData.Tolerant then
                    begin
                      PostError('class field type invalidation:' + typName, bPos);
                      DisposeObject(field);
                      Break;
                    end;

                  DisposeObject(field);
                  while (ePos <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, ePos, 1) <> ';') do
                      Inc(ePos);
                  if ePos <= Length(PascalData.SourceText) then
                      Inc(ePos);
                  Continue;
                end;
              cd.Add(field);
            end
          else
            begin
              if PascalData.Tolerant then
                begin

                  while (ePos <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, ePos, 1) <> ';') do
                      Inc(ePos);
                  if ePos <= Length(PascalData.SourceText) then
                      Inc(ePos);
                  Continue;
                end;
              PostError('class member invalidation:' + declText, bPos);
              Break;
            end;
        end;
    end;

  if False then
      WriteLn('DBGCLASS exit name=[', className.Text, '] ePos=', ePos,
        ' aborted=', Aborted, ' ctx=[', Copy(PascalData.SourceText, ePos, 30), ']');

  if not Aborted then
    begin
      cd.ePos := ePos;
      cd.DeclText := GetStr(declStart, ePos);
      TypeList.AddTypeDecl(cd);
      ParsePos := ePos;
    end
  else
      DisposeObject(cd);
end;

function TPascalParsing.ParsingTypeRecord(TypeList: TTypeList; recName: TP_String; var ParsePos: Integer): TTypeRecordDecl;
{ Records are modeled as named field declarations. Variant parts and methods
  inside records are not part of the supported surface and are skipped or
  reported by the surrounding parser rather than guessed. }
var
  bPos, ePos: Integer;
  kid: TPascal_Keyword;
  Decl, declTyp: TP_String;
  r: TTypeRecordDecl;
  V: TVarDecl;
  vPos: Integer;
  VarNames: TP_ArrayString;
  ValueDecl: TP_String;
  Value: Variant;
  i: Integer;
  t: TTypeDecl;
  pt: TTypePointerDecl;
  at: TTypeArrayDecl;
  arrayEnd: Integer;
  fullDecl: TP_String;
begin
  Result := nil;
  ePos := ParsePos;
  bPos := -1;

  if (False) and SameText(recName.Text, 'TFontData') then
      WriteLn('DBGREC TFontData list=', NativeUInt(TypeList), ' owner=', NativeUInt(TypeList.Owner));

  r := TTypeRecordDecl.Create(TypeList);
  r.Name := recName;
  r.bPos := ParsePos;
  r.ePos := ParsePos;

  while not Aborted do
    begin
      { An object type may declare methods after its fields. Those are not
        script-visible data members, so skip them instead of letting the
        field loop stall on the method keyword. }
      if ePos <= bPos then
          Inc(ePos);
      if (ePos <= Length(PascalData.SourceText)) and
        (Pascal_Keyword(GetStr(ePos, ePos + 8)) in
         [kFunction, kProcedure, kConstructor, kDestructor]) then
        begin
          ePos := SkipPascalDeclaration(PascalData.SourceText, ePos);
          Continue;
        end;

      bPos := GetWordBeginPos(ePos, ',:=;');
      ePos := GetWordEndPos(bPos, ',:=;');
      Decl := GetStr(bPos, ePos);

      kid := Pascal_Keyword(Decl);

      if kid = kEmpty then
        begin
          PostError('empty keyword', bPos);
          Break;
        end;
      if kid = kEnd then
        begin
          Break;
        end
      else if kid <> kUnknow then
        begin
          ePos := bPos;
          Break;
        end;

      if SplitChar(bPos, ePos, ',', ':=;', VarNames) = 0 then
        begin
          PostError('Illegal decl in var [record-split]', bPos);
          Break;
        end;
      vPos := bPos;

      if SniffingNextChar(ePos, ':', ePos) then
        begin
          Inc(ePos);
          if SniffingNextChar(ePos, '^', ePos) then
            begin
              Inc(ePos);

              bPos := GetWordBeginPos(ePos, '^');
              ePos := GetWordEndPos(bPos, '^=;');
              declTyp := GetStr(bPos, ePos);


              if SniffingNextChar(ePos, '=;', ePos) then
                begin
                  if ParsingData.Text[ePos] = '=' then
                    begin
                      PostError(Format('dont predefine pointer value!', []), bPos);
                      Break;
                    end;
                end
              else
                begin
                  if False then
                      WriteLn('DBGVARFAIL pos=', bPos, ' at=[',
                        Copy(PascalData.SourceText, bPos, 100), ']');
                  PostError('Illegal decl var');
                  Break;
                end;


              if SameText(Copy(Trim(declTyp.Text), 1, 5), 'array') then
                begin
                  arrayEnd := ePos;
                  while (arrayEnd <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, arrayEnd, 1) <> ';') do
                      Inc(arrayEnd);
                  fullDecl := GetStr(bPos, arrayEnd);

                  at := TTypeArrayDecl.Create(TypeList);
                  at.Name := '';
                  at.DeclText := fullDecl;
                  at.bPos := bPos;
                  if not ParseArrayTypeDecl(fullDecl, at.LowBound, at.HighBound, at.IsDynamic, at.ElementDecl) then
                    begin
                      PostError(Format('array decl invalidation:%s', [fullDecl.Text]), bPos);
                      DisposeObject(at);
                      Break;
                    end;
                  at.ElementType := ParseInlineType(TypeList, at.ElementDecl, TypeList.Owner.InImp);
                  if at.ElementType = nil then
                    begin
                      if not PascalData.Tolerant then
                        begin
                          PostError(Format('array element type invalidation:%s', [at.ElementDecl.Text]), bPos);
                          DisposeObject(at);
                          Break;
                        end;
                      { The element type may come from an imported base unit.
                        Keep the array declaration; the generator needs its
                        shape, not the resolved element type. }
                    end;
                  TypeList.AddTypeDecl(at);
                  t := at;
                  ePos := arrayEnd;
                end
              else if SameText(Trim(declTyp.Text), 'record') then
                begin
                  t := ParsingTypeRecord(TypeList, '', ePos);
                  if t = nil then
                    begin
                      PostError(Format('nested record invalidation:%s', [declTyp.Text]), bPos);
                      Break;
                    end;
                end
              else
                begin
                  t := PascalData.Engine.FindOverType(declTyp, True, TypeList.Owner.InImp);
                  if t = nil then
                    begin
                      if not PascalData.Tolerant then
                        begin
                          PostError(Format('var type invalidation:%s', [declTyp.Text]), bPos);
                          Break;
                        end;
                      { Conditional compilation often hides record field types
                        (for example TLocaleID). Drop only this field and keep
                        the containing record available to the shim generator. }
                      while (ePos <= Length(PascalData.SourceText)) and
                        (PascalData.SourceText[ePos] <> ';') do
                          Inc(ePos);
                      if ePos <= Length(PascalData.SourceText) then
                          Inc(ePos);
                      Continue;
                    end;
                end;


              pt := TTypePointerDecl.Create(TypeList);
              pt.LinkDecl := declTyp;
              pt.Link := t;
              pt.DeclText := '^' + t.Name;
              pt.Name := '';
              TypeList.AddTypeDecl(pt);

              for i := 0 to length(VarNames) - 1 do
                begin
                  V := TVarDecl.Create(r.VarList.VarList);
                  V.Name := VarNames[i];
                  V.TypeDecl := '^' + t.Name;
                  V.ValueType := pt;
                  V.bPos := vPos;
                  V.ePos := ePos;
                  V.InitValue := Null;
                  V.InitValueDecl := '';
                  r.VarList.VarList.AddVarDecl(V);
                end;
            end
          else
            begin

              bPos := GetWordBeginPos(ePos, ':');
              ePos := GetWordEndPos(bPos, ':=;');
              declTyp := GetStr(bPos, ePos);

              if SameText(Copy(Trim(declTyp.Text), 1, 5), 'array') then
                begin
                  arrayEnd := ePos;
                  while (arrayEnd <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, arrayEnd, 1) <> ';') do
                      Inc(arrayEnd);
                  fullDecl := GetStr(bPos, arrayEnd);

                  at := TTypeArrayDecl.Create(TypeList);
                  at.Name := '';
                  at.DeclText := fullDecl;
                  at.bPos := bPos;
                  if not ParseArrayTypeDecl(fullDecl, at.LowBound, at.HighBound, at.IsDynamic, at.ElementDecl) then
                    begin
                      PostError(Format('array decl invalidation:%s', [fullDecl.Text]), bPos);
                      DisposeObject(at);
                      Break;
                    end;
                  at.ElementType := ParseInlineType(TypeList, at.ElementDecl, TypeList.Owner.InImp);
                  if at.ElementType = nil then
                    begin
                      if not PascalData.Tolerant then
                        begin
                          PostError(Format('array element type invalidation:%s', [at.ElementDecl.Text]), bPos);
                          DisposeObject(at);
                          Break;
                        end;
                      { The element type may come from an imported base unit.
                        Keep the array declaration; the generator needs its
                        shape, not the resolved element type. }
                    end;
                  TypeList.AddTypeDecl(at);
                  t := at;
                  ePos := arrayEnd;
                end
              else if SameText(Trim(declTyp.Text), 'record') then
                begin
                  t := ParsingTypeRecord(TypeList, '', ePos);
                  if t = nil then
                    begin
                      PostError(Format('nested record invalidation:%s', [declTyp.Text]), bPos);
                      Break;
                    end;
                end
              else
                begin
                  t := PascalData.Engine.FindOverType(declTyp, True, TypeList.Owner.InImp);
                  if t = nil then
                    begin
                      if not PascalData.Tolerant then
                        begin
                          PostError(Format('var type invalidation:%s', [declTyp.Text]), bPos);
                          Break;
                        end;
                      { Conditional compilation often hides record field types
                        (for example TLocaleID). Drop only this field and keep
                        the containing record available to the shim generator. }
                      while (ePos <= Length(PascalData.SourceText)) and
                        (PascalData.SourceText[ePos] <> ';') do
                          Inc(ePos);
                      if ePos <= Length(PascalData.SourceText) then
                          Inc(ePos);
                      Continue;
                    end;
                end;


              ValueDecl := '';
              Value := Null;
              if SniffingNextChar(ePos, '=;', ePos) then
                begin
                  if ParsingData.Text[ePos] = '=' then
                    begin
                      bPos := GetWordBeginPos(ePos, True, '=');
                      ePos := GetWordEndPos(bPos, True, '=', False, ';');
                      ValueDecl := GetStr(bPos, ePos);

                      Value := EvaluateConst(ValueDecl, TypeList.Owner.InImp);
                      if VarIsNull(Value) then
                        begin
                          PostError(Format('var value decl invalidation:%s', [ValueDecl.Text]), bPos);
                          Break;
                        end;
                      if t is TTypeVarDecl then
                          Value := TTypeVarDecl(t).ConverValue(Value);
                    end;
                end
              else
                begin
                  { A record field does not need an initializer, and the last
                    field may omit its semicolon before "end". Both forms are
                    legal, so do not treat them as a variable declaration error. }
                end;


              for i := 0 to length(VarNames) - 1 do
                begin
                  V := TVarDecl.Create(r.VarList.VarList);
                  V.Name := VarNames[i];
                  V.TypeDecl := declTyp;
                  V.ValueType := t;
                  V.bPos := vPos;
                  V.ePos := ePos;
                  V.InitValue := Value;
                  V.InitValueDecl := ValueDecl;
                  r.VarList.VarList.AddVarDecl(V);
                end;

            end;
        end
      else
        begin
          PostError(Format('var type Illegal, no ":" flag', []), ePos);
          Break;
        end;
    end;

  if not Aborted then
    begin
      ParsePos := ePos;

      r.ePos := ParsePos;
      r.DeclText := Format('%s = record' + #13#10 + '%s', [r.Name.Text, GetStr(r.bPos, r.ePos).Text]);
      TypeList.AddTypeDecl(r);
      Result := r;
    end
  else
      DisposeObject(r);
end;

function TPascalParsing.ResolveOrdinalBound(TypeList: TTypeList;
  const BoundText: TP_String; out OrdinalValue: Int64;
  out BoundBaseDecl: TP_String): Boolean;
var
  txt, qual, memberName: string;
  dotPos, i, enumIndex: Integer;
  td: TTypeDecl;
  ed: TTypeEnumDecl;
begin
  Result := False;
  OrdinalValue := 0;
  BoundBaseDecl := '';
  txt := Trim(BoundText.Text);
  if txt = '' then
      Exit;
  if TryStrToInt64(txt, OrdinalValue) then
    begin
      BoundBaseDecl := 'Integer';
      Exit(True);
    end;

  dotPos := LastDelimiter('.', txt);
  if dotPos > 0 then
    begin
      qual := Trim(Copy(txt, 1, dotPos - 1));
      memberName := Trim(Copy(txt, dotPos + 1, Length(txt)));
      td := nil;
      while (qual <> '') and (td = nil) do
        begin
          td := PascalData.Engine.FindOverType(TP_String(qual), True,
            TypeList.Owner.InImp);
          if td = nil then
            begin
              dotPos := LastDelimiter('.', qual);
              if dotPos > 0 then
                  qual := Trim(Copy(qual, dotPos + 1, Length(qual)))
              else
                  qual := '';
            end;
        end;
      if td is TTypeEnumDecl then
        begin
          ed := TTypeEnumDecl(td);
          enumIndex := ed.IndexOf(TP_String(memberName));
          if (enumIndex >= 0) and (enumIndex < Length(ed.Values)) then
            begin
              OrdinalValue := ed.Values[enumIndex];
              BoundBaseDecl := ed.Name;
              Exit(True);
            end;
        end;
    end
  else
    begin
      for i := 0 to TypeList.FInternalList.Count - 1 do
        begin
          td := TTypeDecl(TypeList.FInternalList[i]);
          if td is TTypeEnumDecl then
            begin
              ed := TTypeEnumDecl(td);
              enumIndex := ed.IndexOf(TP_String(txt));
              if (enumIndex >= 0) and (enumIndex < Length(ed.Values)) then
                begin
                  OrdinalValue := ed.Values[enumIndex];
                  BoundBaseDecl := ed.Name;
                  Exit(True);
                end;
            end;
        end;
    end;
end;

procedure TPascalParsing.ParsingTypeDecl(TypeList: TTypeList; var ParsePos: Integer);
var
  declb, decle: Integer;
  bPos, ePos: Integer;
  kid: TPascal_Keyword;
  Decl, declTyp: TP_String;
  Typ: TTypeDecl;

  pointerTyp: TTypePointerDecl;
  LinkTyp: TTypeLinkDecl;
  at: TTypeArrayDecl;
  st: TTypeSetDecl;
  sr: TTypeSubRangeDecl;
  lowB, highB: Int64;
  lowBase, highBase: TP_String;
  isDyn: Boolean;
  elemDecl: TP_String;
  s, lowS, highS: string;
  p: Integer;
  arrayEnd: Integer;
  fullDecl: TP_String;
  setEnd, declEnd: Integer;
  genericDecl: Boolean;
  cdTmp: TTypeClassDecl;
  recTmp: TTypeRecordDecl;
  LastLoopPos: Integer;
  LookPos: Integer;
begin
  ePos := ParsePos;
  bPos := ParsePos;
  LastLoopPos := -1;

  while not Aborted do
    begin
      if ePos <= LastLoopPos then
        begin
          Inc(ePos);
          if ePos > Length(PascalData.SourceText) then
              Break;
        end;
      LastLoopPos := ePos;

      if (IsUnitEnd(ePos)) then
          Break;

      { Attributes may precede a top-level type declaration, for example
        "[HPPGEN(...)] TListHelper = record". They are not part of the type
        name; skipping them here prevents the attribute text from becoming a
        bogus declaration and leaking into generated method names. }
      LookPos := ePos;
      while (LookPos <= Length(PascalData.SourceText)) and
        isWordSplitChar(PascalData.SourceText[LookPos], True, '') do
          Inc(LookPos);
      if (LookPos <= Length(PascalData.SourceText)) and
        (Copy(PascalData.SourceText, LookPos, 1) = '[') then
        begin
          ePos := SkipAttributeBlock(ParsingData.Text, LookPos);
          Continue;
        end;

      bPos := GetWordBeginPos(ePos, ',:=;');
      ePos := GetWordEndPos(bPos, ',:=;');
      Decl := GetStr(bPos, ePos);

      { A type declaration can carry a trailing directive after its
        terminating semicolon ("TFoo = class ... end deprecated;").  The next
        loop iteration would otherwise mistake "deprecated" for a type name. }
      if SameText(Decl.Text, 'deprecated') or SameText(Decl.Text, 'platform') or
        SameText(Decl.Text, 'experimental') or SameText(Decl.Text, 'library') then
        begin
          ePos := SkipPascalDeclaration(PascalData.SourceText, bPos);
          Continue;
        end;

      if False then
          WriteLn('DBGDECL pos=', bPos, ' decl=[', Decl.Text, ']');



      p := Pos('<', Decl.Text);
      genericDecl := p > 0;
      if p > 0 then
          Decl := TP_String(Copy(Decl.Text, 1, p - 1));




      if SameText(Decl.Text, 'generic') then
        begin
          ePos := SkipPascalGenericDecl(ParsingData.Text, bPos);
          Continue;
        end;

      kid := Pascal_Keyword(Decl);
      if kid = kEmpty then
        begin
          PostError('empty keyword', bPos);
          Break;
        end;
      if kid <> kUnknow then
        begin
          ePos := bPos;
          Break;
        end;

      declb := bPos;
      decle := ePos;


      { PosEx scans in C and avoids one temporary string per source character.
        The previous loop called Copy(..., 1, 1) and could scan to EOF for every
        declaration that had no '=' after its name. }
      p := PosEx('=', PascalData.SourceText, decle);
      if p = 0 then
        begin
          if PascalData.Tolerant then
            begin
              ePos := SkipPascalDeclaration(PascalData.SourceText, bPos);
              Continue;
            end;
          PostError('failed decl [' + Decl.Text + ']', bPos);
          Break;
        end;
      ePos := p + 1;

      if SniffingNextChar(ePos, '(', ePos) then
        begin
          ParsingTypeEnum(TypeList, Decl, declb, ePos);
          Continue;
        end;

      if SniffingNextChar(ePos, '^', ePos) then
        begin

          bPos := GetWordBeginPos(ePos, '^;');
          ePos := GetWordEndPos(bPos, '^;');
          declTyp := GetStr(bPos, ePos);

          Typ := PascalData.Engine.FindType(declTyp, True, TypeList.Owner.InImp);
          if Typ = nil then
            begin
              if not PascalData.Tolerant then
                begin
                  PostError('Illegal decl:' + declTyp, bPos);
                  Break;
                end;


            end;

          pointerTyp := TTypePointerDecl.Create(TypeList);
          pointerTyp.LinkDecl := declTyp;
          pointerTyp.Link := Typ;
          pointerTyp.Name := Decl;
          pointerTyp.bPos := declb;
          pointerTyp.ePos := ePos;
          pointerTyp.DeclText := GetStr(declb, ePos);
          TypeList.AddTypeDecl(pointerTyp);
          if False then
              WriteLn('DBGPTR decl=[', Decl.Text, '] target=[', declTyp.Text,
                '] b=', bPos, ' e=', ePos, ' next=[',
                Copy(PascalData.SourceText, ePos, 24), ']');
          { Consume the terminating semicolon explicitly. It keeps the outer
            loop anchored to the next declaration even when a forward pointer
            target is not known yet. }
          if (ePos <= Length(PascalData.SourceText)) and
            (PascalData.SourceText[ePos] = ';') then
              Inc(ePos);
          Continue;
        end
      else
        begin

          bPos := GetWordBeginPos(ePos, '=();');
          ePos := GetWordEndPos(bPos, '=();');
          declTyp := GetStr(bPos, ePos);
          { Delphi allows "type X = type Y;". The second "type" is a modifier,
            not part of the target type name. It may be tokenised separately,
            so read the following word as the real target. }
          if SameText(Trim(declTyp.Text), 'type') then
            begin
              LookPos := NextCodePos(PascalData.SourceText, ePos);
              bPos := GetWordBeginPos(LookPos, '=();');
              ePos := GetWordEndPos(bPos, '=();');
              declTyp := GetStr(bPos, ePos);
            end
          else if SameText(Copy(Trim(declTyp.Text), 1, 5), 'type ') then
              declTyp := TP_String(Trim(Copy(declTyp.Text, 6, Length(declTyp.Text))));
          if False then
              WriteLn('DBGTYPEREAD decl=[', Decl.Text, '] typ=[', declTyp.Text,
                '] ePos=', ePos, ' ctx=[', Copy(PascalData.SourceText, ePos, 24), ']');

          if SameText(Trim(declTyp.Text), 'reference') or
            SameText(Trim(declTyp.Text), 'procedure') or
            SameText(Trim(declTyp.Text), 'function') or
            SameText(Trim(declTyp.Text), 'function:') or
            SameText(Trim(declTyp.Text), 'procedure:') then
            begin
              { A procedural type alias has no value type of its own. Register
                it as an opaque pointer type so later variables of that type
                resolve instead of failing with "var type invalidation". This
                also covers "reference to procedure" aliases. }
              ePos := SkipProceduralTypeSignature(PascalData.SourceText, ePos);
              ConsumeTrailingMethodDirectives(ePos);
              if ePos <= Length(PascalData.SourceText) then
                  Inc(ePos);
              pointerTyp := TTypePointerDecl.Create(TypeList);
              pointerTyp.Name := Decl;
              pointerTyp.LinkDecl := 'Pointer';
              pointerTyp.bPos := declb;
              pointerTyp.ePos := ePos;
              pointerTyp.DeclText := GetStr(declb, ePos);
              TypeList.AddTypeDecl(pointerTyp);
              Continue;
            end;

          if SameText(Copy(Trim(declTyp.Text), 1, 5), 'array') then
            begin
              arrayEnd := ePos;
              while (arrayEnd <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, arrayEnd, 1) <> ';') do
                  Inc(arrayEnd);
              fullDecl := GetStr(bPos, arrayEnd);
              if not ParseArrayTypeDecl(fullDecl, lowB, highB, isDyn, elemDecl) then
                begin
                  if not PascalData.Tolerant then
                    begin
                      PostError('Illegal array decl:' + fullDecl, bPos);
                      Break;
                    end;

                  declEnd := ePos;
                  while (declEnd <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, declEnd, 1) <> ';') do
                      Inc(declEnd);
                  ePos := declEnd + 1;
                  Continue;
                end;
              at := TTypeArrayDecl.Create(TypeList);
              at.Name := Decl;
              at.DeclText := GetStr(declb, ePos);
              at.ElementDecl := elemDecl;
              at.ElementType := ParseInlineType(TypeList, elemDecl, TypeList.Owner.InImp);
              at.LowBound := lowB;
              at.HighBound := highB;
              at.IsDynamic := isDyn;
              at.bPos := declb;
              at.ePos := ePos;
              if at.ElementType = nil then
                begin
                  if not PascalData.Tolerant then
                    begin
                      PostError('array element type invalidation:' + elemDecl, bPos);
                      DisposeObject(at);
                      Break;
                    end;

                end;
              TypeList.AddTypeDecl(at);
              ePos := arrayEnd + 1;
              Continue;
            end;

          if SameText(Copy(Trim(declTyp.Text), 1, 3), 'set') then
            begin
              setEnd := ePos;
              while (setEnd <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, setEnd, 1) <> ';') do
                  Inc(setEnd);
              fullDecl := GetStr(bPos, setEnd);
              s := Trim(fullDecl.Text);
              Delete(s, 1, 3);
              s := Trim(s);
              if SameText(Copy(s, 1, 2), 'of') then
                begin
                  Delete(s, 1, 2);
                  s := Trim(s);
                end;
              if s = '' then
                begin
                  PostError('Illegal set decl:' + fullDecl, bPos);
                  Break;
                end;
              elemDecl := TP_String(s);
              st := TTypeSetDecl.Create(TypeList);
              st.Name := Decl;
              st.DeclText := fullDecl;
              st.ElementDecl := elemDecl;
              p := Pos('..', s);
              if p > 0 then
                begin
                  lowS := Trim(Copy(s, 1, p - 1));
                  highS := Trim(Copy(s, p + 2, Length(s)));
                  if (not ResolveOrdinalBound(TypeList, TP_String(lowS), lowB, lowBase)) or
                    (not ResolveOrdinalBound(TypeList, TP_String(highS), highB, highBase)) or
                    (not SameText(lowBase.Text, highBase.Text)) then
                    begin
                      if PascalData.Tolerant then
                        begin
                          { The range may use SizeOf/const expressions that the
                            static evaluator cannot resolve. Skipping this type
                            keeps the rest of the unit parseable. }
                          DisposeObject(st);
                          ePos := setEnd + 1;
                          Continue;
                        end;
                      PostError('Illegal set element range:' + elemDecl, bPos);
                      DisposeObject(st);
                      Break;
                    end;
                  if (lowB < 0) or (highB > 63) then
                    begin
                      if PascalData.Tolerant then
                        begin
                          DisposeObject(st);
                          ePos := setEnd + 1;
                          Continue;
                        end;
                      PostError('Set element range exceeds 0..63:' + elemDecl, bPos);
                      DisposeObject(st);
                      Break;
                    end;
                  sr := TTypeSubRangeDecl.Create(TypeList);
                  sr.Name := '';
                  sr.DeclText := elemDecl;
                  sr.LowValue := lowB;
                  sr.HighValue := highB;
                  sr.BaseDecl := lowBase;
                  sr.bPos := bPos;
                  sr.ePos := setEnd;
                  TypeList.AddTypeDecl(sr);
                  st.ElementType := sr;
                end
              else
                  st.ElementType := PascalData.Engine.FindOverType(elemDecl,
                    True, TypeList.Owner.InImp);
              st.bPos := declb;
              st.ePos := setEnd;
              if st.ElementType = nil then
                begin
                  if not PascalData.Tolerant then
                    begin
                      PostError('set element type invalidation:' + elemDecl, bPos);
                      DisposeObject(st);
                      Break;
                    end;

                end;
              TypeList.AddTypeDecl(st);
              ePos := setEnd + 1;
              Continue;
            end;

          s := Trim(declTyp.Text);
          p := Pos('..', s);
          if p > 0 then
            begin
              declEnd := ePos;
              while (declEnd <= Length(PascalData.SourceText)) and (Copy(PascalData.SourceText, declEnd, 1) <> ';') do
                  Inc(declEnd);
              fullDecl := GetStr(bPos, declEnd);
              s := Trim(fullDecl.Text);
              p := Pos('..', s);
              lowS := Trim(Copy(s, 1, p - 1));
              highS := Trim(Copy(s, p + 2, Length(s)));
              if (not ResolveOrdinalBound(TypeList, TP_String(lowS), lowB, lowBase)) or
                (not ResolveOrdinalBound(TypeList, TP_String(highS), highB, highBase)) or
                (not SameText(lowBase.Text, highBase.Text)) then
                begin
                  if PascalData.Tolerant then
                    begin
                      ePos := declEnd + 1;
                      Continue;
                    end;
                  PostError('Illegal subrange decl:' + fullDecl, bPos);
                  Break;
                end;
              sr := TTypeSubRangeDecl.Create(TypeList);
              sr.Name := Decl;
              sr.DeclText := fullDecl;
              sr.LowValue := lowB;
              sr.HighValue := highB;
              sr.BaseDecl := lowBase;
              sr.bPos := declb;
              sr.ePos := declEnd;
              TypeList.AddTypeDecl(sr);
              ePos := declEnd + 1;
              Continue;
            end;

          if SameText(Trim(declTyp.Text), 'packed') or
            SameText(Trim(declTyp.Text), 'bitpacked') then
            begin
              bPos := GetWordBeginPos(ePos, ';');
              ePos := GetWordEndPos(bPos, ';');
              declTyp := GetStr(bPos, ePos);
              kid := Pascal_Keyword(declTyp);
              if kid = kRecord then
                begin
                  ParsingTypeRecord(TypeList, Decl, ePos);
                  Continue;
                end
              else if kid = kClass then
                begin
                  ParsingTypeClass(TypeList, Decl, declb, ePos);
                  Continue;
                end
              else if SameText(Copy(Trim(declTyp.Text), 1, 5), 'array') then
                begin
                  { "packed array[...] of T" is a normal array alias with a
                    packed layout. Leave declTyp as the array text and let the
                    common array branch below register the declaration. }
                end
              else
                begin
                  PostError('unsupported packed type:' + declTyp, bPos);
                  Break;
                end;
            end;

          kid := Pascal_Keyword(declTyp);
          if False then
              WriteLn('DBGTYPEDECL decl=[', Decl.Text, '] typ=[', declTyp.Text,
                '] kid=', Ord(kid), ' ePos=', ePos,
                ' inimp=', TypeList.Owner.InImp,
                ' ctx=[', Copy(PascalData.SourceText, ePos, 24), ']');
          if kid in [kProcedure, kFunction] then
            begin
              { A procedural type alias such as
                  TVarDispProc = procedure (Dest: PVariant; ...); cdecl;
                has no value type of its own. Register it as an opaque pointer
                type so later variables of that type resolve instead of failing
                with "var type invalidation". }
              if False then
                  WriteLn('DBGPROC decl=[', Decl.Text, '] typ=[', declTyp.Text,
                    '] start=', ePos);
              ePos := SkipProceduralTypeSignature(PascalData.SourceText, ePos);
              ConsumeTrailingMethodDirectives(ePos);
              if ePos <= Length(PascalData.SourceText) then
                  Inc(ePos);
              if False then
                  WriteLn('DBGPROC decl=[', Decl.Text, '] stop=', ePos,
                    ' ctx=[', Copy(PascalData.SourceText, ePos, 24), ']');
              pointerTyp := TTypePointerDecl.Create(TypeList);
              pointerTyp.Name := Decl;
              pointerTyp.LinkDecl := 'Pointer';
              pointerTyp.bPos := declb;
              pointerTyp.ePos := ePos;
              pointerTyp.DeclText := GetStr(declb, ePos);
              TypeList.AddTypeDecl(pointerTyp);
              Continue;
            end;
          if (kid = kInterface) or SameText(Trim(declTyp.Text), 'dispinterface') then
            begin
              { Interface and dispinterface bodies are declaration-only. Skip
                them as a block; otherwise every method signature inside is
                mistaken for a top-level type declaration and PosEx('=') scans
                to EOF for each one. }
              LookPos := NextCodePos(PascalData.SourceText, ePos);
              if (LookPos <= Length(PascalData.SourceText)) and
                (Copy(PascalData.SourceText, LookPos, 1) = ';') then
                  ePos := LookPos + 1
              else
                  ePos := SkipPascalInterfaceBody(ParsingData.Text, ePos);
              Continue;
            end;
          case kid of
            kClass:
              begin
                { "class of T" is a class-reference type, not a class body.
                  Parsing it as a body makes the next real class declaration
                  disappear into the metaclass body, which leaves its private
                  section and later method signatures at unit level. Consume
                  the whole "class of <type>;" declaration instead. }
                LookPos := NextCodePos(PascalData.SourceText, ePos);
                if False then
                    WriteLn('DBGCLASSOF decl=[', Decl.Text, '] ePos=', ePos,
                      ' look=', LookPos, ' tok=[', Copy(PascalData.SourceText, LookPos, 12),
                      '] c2=[', Copy(PascalData.SourceText, LookPos, 2), ']');
                if (LookPos <= Length(PascalData.SourceText)) and
                  (Copy(PascalData.SourceText, LookPos, 2) = 'of') and
                  ((LookPos + 2) <= Length(PascalData.SourceText)) and
                  (not (PascalData.SourceText[LookPos + 2] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
                  begin
                    Inc(LookPos, 2);
                    bPos := GetWordBeginPos(LookPos, ';');
                    ePos := GetWordEndPos(bPos, ';');
                    if ePos <= Length(PascalData.SourceText) then
                        Inc(ePos);
                    Continue;
                  end;
                if PascalData.Tolerant then
                  begin


                    p := ePos;
                    while (p <= Length(PascalData.SourceText)) and
                      isWordSplitChar(PascalData.SourceText[p], True, '') do
                        Inc(p);
                    if (p <= Length(PascalData.SourceText)) and
                      (Copy(PascalData.SourceText, p, 1) = ';') then
                      begin
                        ePos := p + 1;
                        Continue;
                      end;
                  end;
                ParsingTypeClass(TypeList, Decl, declb, ePos);
                if genericDecl then
                  begin
                    if TypeList.Decl[Decl] is TTypeClassDecl then
                      begin
                        cdTmp := TTypeClassDecl(TypeList.Decl[Decl]);
                        cdTmp.IsGeneric := True;
                      end;
                  end;
                Continue;
              end;
            kRecord:
              begin
                if PascalData.Tolerant then
                  begin
                    { Skip the field list but keep the record name visible. Later
                      declarations in the same unit may use the record type even
                      when tolerant mode cannot resolve every field type. }
                    ePos := SkipPascalRecordBody(ParsingData.Text, ePos);
                    if Decl.Text <> '' then
                      begin
                        recTmp := TTypeRecordDecl.Create(TypeList);
                        recTmp.Name := Decl;
                        recTmp.bPos := declb;
                        recTmp.ePos := ePos;
                        recTmp.DeclText := GetStr(declb, ePos);
                        TypeList.AddTypeDecl(recTmp);
                      end;
                    Continue;
                  end;
                ParsingTypeRecord(TypeList, Decl, ePos);
              end;
            kUnknow:
              begin
                { The FPC object type is a record with methods. Treat its field
                  list like a record and let ParsingTypeRecord skip the method
                  declarations; otherwise "object" is misread as a type alias
                  and the first member name becomes a bogus type declaration. }
                if SameText(Trim(declTyp.Text), 'object') then
                  begin
                    ParsingTypeRecord(TypeList, Decl, ePos);
                    Continue;
                  end;
                Typ := PascalData.Engine.FindOverType(declTyp, True, TypeList.Owner.InImp);
                if Typ = nil then
                  begin
                    if not PascalData.Tolerant then
                      begin
                        PostError(Format('type link invalidation:%s', [declTyp.Text]), bPos);
                        Break;
                      end;
                    { Do not create a self-referential link (Name -> same Name):
                      FindOverType would chase it forever. Register an opaque
                      pointer instead so later declarations still resolve. }
                    pointerTyp := TTypePointerDecl.Create(TypeList);
                    pointerTyp.Name := Decl;
                    pointerTyp.LinkDecl := 'Pointer';
                    pointerTyp.bPos := declb;
                    pointerTyp.ePos := ePos;
                    pointerTyp.DeclText := GetStr(declb, ePos);
                    TypeList.AddTypeDecl(pointerTyp);
                    Continue;
                  end;
                LinkTyp := TTypeLinkDecl.Create(TypeList);
                LinkTyp.LinkDecl := declTyp;
                LinkTyp.Link := Typ;
                LinkTyp.Name := Decl;
                LinkTyp.bPos := declb;
                LinkTyp.ePos := ePos;
                LinkTyp.DeclText := GetStr(declb, ePos);
                TypeList.AddTypeDecl(LinkTyp);
              end;
            else
              begin
                if PascalData.Tolerant then
                  begin


                    p := ePos;
                    declEnd := 0;
                    while p <= Length(PascalData.SourceText) do
                      begin
                        if Copy(PascalData.SourceText, p, 1) = '(' then
                            Inc(declEnd)
                        else if Copy(PascalData.SourceText, p, 1) = ')' then
                          begin
                            if declEnd > 0 then
                                Dec(declEnd);
                          end
                        else if (Copy(PascalData.SourceText, p, 1) = ';') and
                          (declEnd = 0) then
                            Break;
                        Inc(p);
                      end;
                    if p <= Length(PascalData.SourceText) then
                        ePos := p + 1
                    else
                        ePos := p;
                    Continue;
                  end;
                PostError(Format('unsupported type decl:%s', [declTyp.Text]), bPos);
                Break;
              end;
          end;
        end;
    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

procedure TPascalParsing.ParsingConst(ConstList: TConstDeclList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kid: TPascal_Keyword;
  tmpPos: Integer;
  constName, constType, constValue: TP_String;
  constTextPos: Integer;
  constDecl: TConstDecl;
begin
  ePos := ParsePos;
  bPos := ParsePos;

  constName := '';
  constType := '';
  constValue := '';

  while not Aborted do
    begin
      if (IsUnitEnd(ePos)) then
          Break;

      bPos := GetWordBeginPos(ePos, ':=;');
      ePos := GetWordEndPos(bPos, ':=;');
      PascalData.LastKeyword := GetStr(bPos, ePos);

      kid := Pascal_Keyword(PascalData.LastKeyword);
      if kid = kEmpty then
        begin
          PostError('const parsing : empty keyword', bPos);
          Break;
        end;
      if kid <> kUnknow then
        begin
          ePos := bPos;
          Break;
        end;

      constName := PascalData.LastKeyword;
      constType := '';
      constValue := '';
      constTextPos := bPos;
      if SniffingNextChar(ePos, ':') then
        begin
          bPos := GetWordBeginPos(ePos, ':=;');
          ePos := SkipConstTypeText(PascalData.SourceText, bPos);
          PascalData.LastKeyword := GetStr(bPos, ePos);
          constType := PascalData.LastKeyword;
          if False then
            WriteLn(Format('DBGCONST-TYPE name=[%s] type=[%s] pos=%d at=[%s]',
              [string(constName.Text), string(constType.Text), ePos,
               string(Copy(PascalData.SourceText, ePos, 24))]));
        end;
      if SniffingNextChar(ePos, '=') then
        begin
          bPos := GetWordBeginPos(ePos, ':=;');
          { Typed array/record constants span multiple lines and contain
            semicolons inside their parentheses. A plain "scan to ;" would stop
            at the first field separator, so use the balanced initializer
            scanner to find the real declaration terminator. }
          ePos := SkipBalancedInitializer(PascalData.SourceText, bPos);
          PascalData.LastKeyword := GetStr(bPos, ePos);
          constValue := PascalData.LastKeyword;
          if False then
            WriteLn(Format('DBGCONST name=[%s] type=[%s] vstart=%d vend=%d at=[%s]',
              [string(constName.Text), string(constType.Text), bPos, ePos,
               string(Copy(PascalData.SourceText, ePos, 1))]));
        end;
      if SniffingNextChar(ePos, ';', tmpPos) then
        begin
          if (constValue <> '') then
            begin
              constDecl := TConstDecl.Create(ConstList);
              constDecl.Name := constName;
              constDecl.TypeDecl := constType;
              constDecl.ValueType := nil;
              constDecl.ValueTextDecl := constValue;
              constDecl.Value := Null;
              constDecl.bPos := constTextPos;
              constDecl.ePos := tmpPos;

              constDecl.Value := EvaluateConst(constDecl);

              if VarIsNull(constDecl.Value) then
                begin
                  constDecl.TypeDecl := constType;
                  constDecl.ValueType := nil;
                  ConstList.AddConstDecl(constDecl);
                end
              else if Aborted then
                begin
                  if constType <> '' then
                      PostError(Format('const %s:%s=%s', [constName.Text, constType.Text, constValue.Text]), constTextPos)
                  else
                      PostError(Format('const %s=%s', [constName.Text, constValue.Text]), constTextPos);
                  DisposeObject(constDecl);
                  Break;
                end
              else
                begin
                  if constDecl.TypeDecl = '' then
                    begin
                      case VariantToExpressionDeclType(constDecl.Value) of
                        edtBool: constDecl.TypeDecl := 'Boolean';
                        edtInt: constDecl.TypeDecl := 'Integer';
                        edtInt64: constDecl.TypeDecl := 'Int64';
                        edtUInt64: constDecl.TypeDecl := 'UInt64';
                        edtWord: constDecl.TypeDecl := 'Word';
                        edtByte: constDecl.TypeDecl := 'Byte';
                        edtSmallInt: constDecl.TypeDecl := 'SmallInt';
                        edtShortInt: constDecl.TypeDecl := 'ShortInt';
                        edtUInt: constDecl.TypeDecl := 'UInt';
                        edtSingle: constDecl.TypeDecl := 'Single';
                        edtDouble: constDecl.TypeDecl := 'Double';
                        edtCurrency: constDecl.TypeDecl := 'Currency';
                        else constDecl.TypeDecl := 'string';
                      end;
                    end;

                  constDecl.ValueType := PascalData.Engine.FindTypeVar(constDecl.TypeDecl, True, ConstList.Owner.InImp);
                  if constDecl.ValueType = nil then
                    begin
                      if not PascalData.Tolerant then
                        begin
                          PostError(Format('const %s:%s=%s', [constName.Text, constType.Text, constValue.Text]), constTextPos);
                          DisposeObject(constDecl);
                          Break;
                        end;

                      constDecl.Value := Null;
                      ConstList.AddConstDecl(constDecl);
                      Continue;
                    end;

                  constDecl.Value := constDecl.ValueType.ConverValue(constDecl.Value);
                  ConstList.AddConstDecl(constDecl);
                end;
            end
          else
            begin
              if PascalData.Tolerant then
                begin
                  ePos := SkipPascalDeclaration(PascalData.SourceText, bPos);
                  Continue;
                end;
              PostError(Format('const decl error:no define value! name=%s ctx=%s',
                [constName.Text, Copy(PascalData.SourceText, ePos, 120)]), ePos);
              Break;
            end;
        end
      else
        begin
          if PascalData.Tolerant then
            begin
              ePos := SkipPascalDeclaration(PascalData.SourceText, bPos);
              Continue;
            end;
          PostError(Format('const decl error:no line end!', []), ePos);
          Break;
        end;
    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

function TPascalParsing.ParseInlineType(TypeList: TTypeList;
  const ADecl: TP_String; AInImp: Boolean): TTypeDecl;
var
  at: TTypeArrayDecl;
  st: TTypeSetDecl;
  sr: TTypeSubRangeDecl;
  s, lowS, highS: string;
  p: Integer;
  lowB, highB: Int64;
  lowBase, highBase: TP_String;
  elemLow, elemHigh: Int64;
  et: TTypeDecl;
  k: Integer;
begin
  Result := nil;
  if TypeList = nil then
      Exit;
  if SameText(Copy(Trim(ADecl.Text), 1, 5), 'array') then
    begin
      at := TTypeArrayDecl.Create(TypeList);
      at.Name := '';
      at.DeclText := ADecl;
      if not ParseArrayTypeDecl(ADecl, at.LowBound, at.HighBound,
        at.IsDynamic, at.ElementDecl) then
        begin
          DisposeObject(at);
          Exit;
        end;
      at.ElementType := ParseInlineType(TypeList, at.ElementDecl, AInImp);
      if at.ElementType = nil then
        begin
          { An unresolved element type (for example a class-reference alias
            declared in another unit) is harmless for a shim declaration.
            Strict parsing still rejects it. }
          if not PascalData.Tolerant then
            begin
              DisposeObject(at);
              Exit;
            end;
        end;
      TypeList.AddTypeDecl(at);
      Result := at;
      Exit;
    end;
  if SameText(Copy(Trim(ADecl.Text), 1, 3), 'set') then
    begin
      s := Trim(ADecl.Text);
      Delete(s, 1, 3);
      s := Trim(s);
      if SameText(Copy(s, 1, 2), 'of') then
        begin
          Delete(s, 1, 2);
          s := Trim(s);
        end;
      if s = '' then
          Exit;
      st := TTypeSetDecl.Create(TypeList);
      st.Name := '';
      st.DeclText := ADecl;
      st.ElementDecl := TP_String(s);
      p := Pos('..', s);
      if p > 0 then
        begin
          lowS := Trim(Copy(s, 1, p - 1));
          highS := Trim(Copy(s, p + 2, Length(s)));
          if (not ResolveOrdinalBound(TypeList, TP_String(lowS), lowB, lowBase)) or
            (not ResolveOrdinalBound(TypeList, TP_String(highS), highB, highBase)) or
            (not SameText(lowBase.Text, highBase.Text)) then
            begin
              DisposeObject(st);
              Exit;
            end;
          if (lowB < 0) or (highB > 63) then
            begin
              PostError('Set element range exceeds 0..63:' + st.ElementDecl, 0);
              DisposeObject(st);
              Exit;
            end;
          sr := TTypeSubRangeDecl.Create(TypeList);
          sr.Name := '';
          sr.DeclText := st.ElementDecl;
          sr.LowValue := lowB;
          sr.HighValue := highB;
          sr.BaseDecl := lowBase;
          TypeList.AddTypeDecl(sr);
          st.ElementType := sr;
        end
      else
          st.ElementType := ParseInlineType(TypeList, st.ElementDecl, AInImp);
      if st.ElementType = nil then
        begin
          DisposeObject(st);
          Exit;
        end;
      et := st.ElementType;
      while (et is TTypeLinkDecl) and (TTypeLinkDecl(et).Link <> nil) do
          et := TTypeLinkDecl(et).Link;
      elemLow := 0;
      elemHigh := 0;
      if et is TTypeSubRangeDecl then
        begin
          elemLow := TTypeSubRangeDecl(et).LowValue;
          elemHigh := TTypeSubRangeDecl(et).HighValue;
        end
      else if et is TTypeBoolDecl then
          elemHigh := 1
      else if et is TTypeByteDecl then
          elemHigh := 255
      else if et is TTypeCharDecl then
          elemHigh := 255
      else if et is TTypeShortIntDecl then
        begin
          elemLow := -128;
          elemHigh := 127;
        end
      else if et is TTypeWordDecl then
          elemHigh := 65535
      else if et is TTypeSmallIntDecl then
        begin
          elemLow := -32768;
          elemHigh := 32767;
        end
      else if et is TTypeCardinalDecl then
          elemHigh := Int64(4294967295)
      else if et is TTypeIntDecl then
        begin
          elemLow := Int64(-2147483648);
          elemHigh := 2147483647;
        end
      else if et is TTypeInt64Decl then
        begin
          elemLow := Low(Int64);
          elemHigh := High(Int64);
        end
      else if et is TTypeUInt64Decl then
          elemHigh := High(Int64)
      else if et is TTypeEnumDecl then
        begin
          if Length(TTypeEnumDecl(et).Values) > 0 then
            begin
              elemLow := TTypeEnumDecl(et).Values[0];
              elemHigh := elemLow;
              for k := 1 to Length(TTypeEnumDecl(et).Values) - 1 do
                begin
                  if TTypeEnumDecl(et).Values[k] < elemLow then
                      elemLow := TTypeEnumDecl(et).Values[k];
                  if TTypeEnumDecl(et).Values[k] > elemHigh then
                      elemHigh := TTypeEnumDecl(et).Values[k];
                end;
            end;
        end;
      if (elemLow < 0) or (elemHigh > 63) then
        begin
          PostError('Set element type exceeds 0..63:' + st.ElementDecl, 0);
          DisposeObject(st);
          Exit;
        end;
      TypeList.AddTypeDecl(st);
      Result := st;
      Exit;
    end;
  Result := PascalData.Engine.FindOverType(ADecl, True, AInImp);
end;

function SkipBalancedInitializer(const S: USystemString; AStart: Integer): Integer;
{ Return the position of the semicolon that terminates an initializer.
  Parenthesised record/array constants contain semicolons of their own, so a
  plain "scan to the first ;" truncates them and turns their fields into bogus
  top-level declarations. }
var
  i, depth: Integer;
  inString: Boolean;
  c: Char;

  procedure SkipBraceComment;
  begin
    while (i <= Length(S)) and (S[i] <> '}') do
        Inc(i);
    if i <= Length(S) then
        Inc(i);
  end;

  procedure SkipParenStarComment;
  begin
    Inc(i, 2);
    while (i <= Length(S)) do
      begin
        if (S[i] = '*') and (i < Length(S)) and (S[i + 1] = ')') then
          begin
            Inc(i, 2);
            Exit;
          end;
        Inc(i);
      end;
  end;

  procedure SkipLineComment;
  begin
    while (i <= Length(S)) and (S[i] <> #10) and (S[i] <> #13) do
        Inc(i);
  end;

begin
  i := AStart;
  depth := 0;
  inString := False;
  while i <= Length(S) do
    begin
      c := S[i];
      if inString then
        begin
          if c = '''' then
            begin
              if (i < Length(S)) and (S[i + 1] = '''') then
                  Inc(i)
              else
                  inString := False;
            end;
        end
      else
        begin
          (* Comments may contain unbalanced parentheses and semicolons, for
             example the FPC pasjpeg tables use "{ JMESSAGE(JTRC_... }".
             Skipping them here keeps the initializer depth balanced. *)
          if c = '{' then
            begin
              SkipBraceComment;
              Continue;
            end;
          if (c = '(') and (i < Length(S)) and (S[i + 1] = '*') then
            begin
              SkipParenStarComment;
              Continue;
            end;
          if (c = '/') and (i < Length(S)) and (S[i + 1] = '/') then
            begin
              SkipLineComment;
              Continue;
            end;
          case c of
            '''':
              inString := True;
            '(':
              Inc(depth);
            ')':
              if depth > 0 then
                  Dec(depth);
            ';':
              if depth = 0 then
                  Exit(i);
          end;
        end;
      Inc(i);
    end;
  Result := i;
end;

procedure TPascalParsing.ParsingVar(VarList: TVarDeclList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kid: TPascal_Keyword;
  VarNames: TP_ArrayString;
  VarType, VarValue: TP_String;
  VarAbsolute: TP_String;
  VarTextPos: Integer;
  VarTypePos: Integer;
  VarDecl: TVarDecl;
  V: Variant;
  t: TTypeDecl;
  pt: TTypePointerDecl;
  typeList: TTypeList;
  arrayEnd: Integer;
  setEnd: Integer;
  i: Integer;
  isPtr: Boolean;
  dup: Boolean;
  tailWord: TP_String;
  tailBegin, tailEnd: Integer;
  absPos: Integer;
  vtPos: Integer;
  LastPos: Integer;
  StallGuard: Integer;
begin
  ePos := ParsePos;
  bPos := ParsePos;
  LastPos := -1;
  StallGuard := 0;
  if False then
      WriteLn('DBGVAR unit=', PascalData.Engine.CodeStruct.Name.Text,
        ' pos=', bPos, ' at=[', Copy(PascalData.SourceText, bPos, 120), ']');
  VarType := '';
  VarValue := '';
  VarAbsolute := '';
  VarTypePos := ParsePos;

  while not Aborted do
    begin
      { A malformed declaration must not spin forever without moving the
        cursor. Skip it in tolerant mode, otherwise abort the parse. }
      if ePos = LastPos then
        begin
          Inc(StallGuard);
          if StallGuard > 100 then
            begin
              if PascalData.Tolerant then
                  ePos := SkipPascalDeclaration(PascalData.SourceText, ePos)
              else
                  Break;
              if ePos <= LastPos then
                  Break;
              StallGuard := 0;
            end;
        end
      else
        begin
          LastPos := ePos;
          StallGuard := 0;
        end;
      if (IsUnitEnd(ePos)) then
          Break;

      bPos := GetWordBeginPos(ePos, ',:=;');
      ePos := GetWordEndPos(bPos, ',:=;');
      PascalData.LastKeyword := GetStr(bPos, ePos);
      VarAbsolute := '';

      kid := Pascal_Keyword(PascalData.LastKeyword);
      if kid = kEmpty then
        begin
          PostError('empty keyword', bPos);
          Break;
        end;
      if kid <> kUnknow then
        begin
          ePos := bPos;
          Break;
        end;

      if SplitChar(bPos, ePos, ',', ':=;', VarNames) = 0 then
        begin
          PostError('Illegal decl in var [var-split]', bPos);
          Break;
        end;

      VarTextPos := bPos;

      dup := False;
      for i := 0 to length(VarNames) - 1 do
        begin
          if VarList[VarNames[i]] <> nil then
            begin
              dup := True;
              Break;
            end;
        end;
      if dup then
        begin
          if PascalData.Tolerant then
            begin
              { Conditional-compilation branches can repeat a variable under
                different defines.  A best-effort import keeps the first one. }
              ePos := SkipPascalDeclaration(PascalData.SourceText, VarTextPos);
              Continue;
            end;
          PostError('same decl:' + VarNames[i], VarTextPos);
          Break;
        end;

      isPtr := False;
      if SniffingNextChar(ePos, ':', ePos) then
        begin
          Inc(ePos);
          if SniffingNextChar(ePos, '^', ePos) then
            begin
              Inc(ePos);

              bPos := GetWordBeginPos(ePos, '^');
              VarTypePos := bPos;
              ePos := GetWordEndPos(bPos, '=;');
              PascalData.LastKeyword := GetStr(bPos, ePos);
              VarType := PascalData.LastKeyword;
              VarValue := '';
              isPtr := True;
            end
          else
            begin
              bPos := GetWordBeginPos(ePos, ':');
              VarTypePos := bPos;
              ePos := SkipTypeExpression(PascalData.SourceText, bPos);
              { "N: Integer = 7" keeps a blank before '='; trim the scan end
                only when an initializer follows, leaving normal declarations
                untouched. }
              vtPos := ePos;
              while (vtPos <= Length(PascalData.SourceText)) and
                (PascalData.SourceText[vtPos] in [' ', #9]) do
                  Inc(vtPos);
              if (vtPos <= Length(PascalData.SourceText)) and
                (PascalData.SourceText[vtPos] = '=') and VarList.Owner.InImp then
                while (ePos > bPos) and
                  (PascalData.SourceText[ePos - 1] in [' ', #9]) do
                    Dec(ePos);
              PascalData.LastKeyword := GetStr(bPos, ePos);
              VarType := PascalData.LastKeyword;
              if SameText(Copy(Trim(VarType.Text), 1, 5), 'array') then
                begin
                  arrayEnd := ePos;
                  while (arrayEnd <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, arrayEnd, 1) <> ';') do
                      Inc(arrayEnd);
                  ePos := arrayEnd;
                  VarType := GetStr(bPos, ePos);
                end
              else if SameText(Copy(Trim(VarType.Text), 1, 3), 'set') then
                begin
                  setEnd := ePos;
                  while (setEnd <= Length(PascalData.SourceText)) and
                    (Copy(PascalData.SourceText, setEnd, 1) <> ';') do
                      Inc(setEnd);
                  ePos := setEnd;
                  VarType := GetStr(bPos, ePos);
                end;
              VarValue := '';
            end;
        end
      else
        begin
          if PascalData.Tolerant then
            begin
              { Conditional directives inside a variable initializer can leave
                a fragment that looks like a new declaration.  Skip the
                complete declaration and keep the rest of the unit. }
              ePos := SkipPascalDeclaration(PascalData.SourceText, bPos);
              Continue;
            end;
          PostError('Illegal decl in var [var-no-colon]', bPos);
          Break;
        end;

      bPos := ePos;
      { FPC allows "X: T absolute Y;" to overlay two variables. Only a named
        variable target is meaningful in the interpreter; numeric/address
        targets stay unsupported so a typo cannot silently alias memory. }
      if not PascalData.Tolerant then
        begin
          tailBegin := GetWordBeginPos(ePos, ';');
          tailEnd := GetWordEndPos(tailBegin, ';');
          tailWord := GetStr(tailBegin, tailEnd);
          if SameText(Trim(tailWord.Text), 'absolute') then
            begin
              tailBegin := GetWordBeginPos(tailEnd, ';');
              tailEnd := GetWordEndPos(tailBegin, ';');
              tailWord := GetStr(tailBegin, tailEnd);
              if Trim(tailWord.Text) = '' then
                begin
                  PostError('absolute target expected', tailBegin);
                  Break;
                end
              else if tailWord.Text[1] in ['0'..'9', '$', '%', '&'] then
                begin
                  PostError('absolute address targets are not supported', tailBegin);
                  Break;
                end;
              VarAbsolute := TP_String(Trim(tailWord.Text));
              ePos := tailEnd;
              bPos := ePos;
            end;
        end;

      { A top-level variable may have a procedural type, for example
        "OpenThemeData: function(...): HTHEME; stdcall;". This is a routine
        signature, not a value initializer, and it is irrelevant for shim
        generation. Skip the whole declaration using the signature scanner. }
      if SameText(Copy(Trim(VarType.Text), 1, 8), 'function') or
        SameText(Copy(Trim(VarType.Text), 1, 9), 'procedure') then
        begin
          ePos := SkipProceduralTypeSignature(PascalData.SourceText, VarTypePos);
          ConsumeTrailingMethodDirectives(ePos);
          if ePos <= Length(PascalData.SourceText) then
              Inc(ePos);
          Continue;
        end;

      { Delphi permits trailing directives on a variable declaration, for
        example "ThemeServicesClass: TThemeServicesClassHelper deprecated
        'Use TStyleManager.SetStyle';". They are not initializers, and globals
        are irrelevant to shim generation, so skip the complete declaration. }
      if PascalData.Tolerant then
        begin
          tailBegin := GetWordBeginPos(ePos, ';');
          tailEnd := GetWordEndPos(tailBegin, ';');
          tailWord := GetStr(tailBegin, tailEnd);
          if SameText(Copy(Trim(tailWord.Text), 1, 10), 'deprecated') or
            SameText(Copy(Trim(tailWord.Text), 1, 8), 'platform') or
            SameText(Copy(Trim(tailWord.Text), 1, 7), 'library') or
            SameText(Copy(Trim(tailWord.Text), 1, 12), 'experimental') or
            SameText(Copy(Trim(tailWord.Text), 1, 8), 'absolute') then
            begin
              ePos := SkipBalancedInitializer(PascalData.SourceText, ePos);
              if ePos <= Length(PascalData.SourceText) then
                  Inc(ePos);
              Continue;
            end;
        end;

      if SniffingNextChar(bPos, '=;', ePos) then
        begin
          if ParsingData.Text[ePos] = '=' then
            begin
              if isPtr then
                begin
                  PostError('Illegal pointer in var define of value');
                  Break;
                end;
              bPos := GetWordBeginPos(ePos, True, '=');
              ePos := SkipBalancedInitializer(PascalData.SourceText, bPos);
              VarValue := GetStr(bPos, ePos);
            end
          else if ParsingData.Text[ePos] <> ';' then
            begin
              PostError('Illegal decl in var [var-value] type=' + VarType.Text +
                ' ctx=' + Copy(PascalData.SourceText, bPos, 140), bPos);
              Break;
            end;
        end
      else
        begin
          PostError('Illegal decl in var [var-value] type=' + VarType.Text +
            ' ctx=' + Copy(PascalData.SourceText, bPos, 140), bPos);
          Break;
        end;

      if False then
        begin
          WriteLn('DBGVAR typ=[', VarType.Text, '] inimp=', VarList.Owner.InImp,
            ' hdrlist=', NativeUInt(PascalData.Engine.CodeStruct.Header.TypeContainer.TypeList),
            ' implist=', NativeUInt(PascalData.Engine.CodeStruct.Imp.TypeContainer.TypeList),
            ' header=', PascalData.Engine.CodeStruct.Header.TypeContainer.TypeList[VarType] <> nil,
            ' imp=', PascalData.Engine.CodeStruct.Imp.TypeContainer.TypeList[VarType] <> nil);
        end;
      { Normalize by trimming only at lookup sites; do not rewrite the raw
        declaration text, some imported types are stored as null variants. }
      absPos := Pos(' absolute ', LowerCase(' ' + VarType.Text + ' '));
      if absPos > 0 then
        begin
          VarAbsolute := TP_String(Trim(Copy(VarType.Text, absPos + 9,
            Length(VarType.Text))));
          VarType := TP_String(Trim(Copy(VarType.Text, 1, absPos - 1)));
        end;
      t := PascalData.Engine.FindOverType(VarType, True, VarList.Owner.InImp);
      if t = nil then
        begin
          if SameText(Copy(Trim(VarType.Text), 1, 5), 'array') or
            SameText(Copy(Trim(VarType.Text), 1, 3), 'set') then
            begin
              typeList := PascalData.Engine.CodeStruct.Imp.TypeContainer.TypeList;
              t := ParseInlineType(typeList, VarType, VarList.Owner.InImp);
              if t = nil then
                begin
                  PostError('inline type decl invalidation:' + VarType, VarTextPos);
                  Break;
                end;
            end
          else
            begin
              if PascalData.Tolerant then
                begin
                  { Procedure-typed globals and platform-specific opaque types
                    are not needed for a shim declaration pass. Skip the
                    variable but keep the rest of the unit parseable. }
                  Continue;
                end;
              PostError(Format('var type invalidation:%s', [VarType.Text]), VarTextPos);
              Break;
            end;
        end;

      if isPtr then
        begin
          pt := TTypePointerDecl.Create(t.Owner);
          pt.LinkDecl := t.DeclText;
          pt.Link := t;
          pt.DeclText := '^' + t.Name;
          t.Owner.AddTypeDecl(pt);
        end;

      if (VarValue <> '') and
        not SameText(Copy(Trim(VarType.Text), 1, 5), 'array') then
        begin
          V := EvaluateConst(VarValue, VarList.Owner.InImp);
          if VarIsNull(V) then
            begin
              { Complex record/array initializers are irrelevant for a shim
                declaration pass. In tolerant mode keep the variable but drop
                the initializer instead of aborting the whole unit. }
              if PascalData.Tolerant then
                  V := Null
              else
                begin
                  PostError(Format('var value decl invalidation:%s', [VarValue.Text]), VarTextPos);
                  Break;
                end;
            end;
          if t is TTypeVarDecl then
              V := TTypeVarDecl(t).ConverValue(V);
        end
      else
          V := Null;

      for i := 0 to length(VarNames) - 1 do
        begin
          VarDecl := TVarDecl.Create(VarList);
          VarDecl.Name := VarNames[i];

          if isPtr then
            begin
              VarDecl.TypeDecl := pt.DeclText;
              VarDecl.ValueType := pt;
            end
          else
            begin
              VarDecl.TypeDecl := VarType;
              VarDecl.ValueType := t;
            end;

          VarDecl.InitValue := V;
          VarDecl.InitValueDecl := VarValue;
          VarDecl.AbsoluteTarget := VarAbsolute;
          VarDecl.bPos := VarTextPos;
          VarDecl.ePos := ePos;
          VarList.AddVarDecl(VarDecl);
        end;

    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

procedure TPascalParsing.ParsingVarDeclList(VarList: TVarDeclList; InImp: Boolean; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kid: TPascal_Keyword;
  operDecl: TP_String;
  varName: TP_ArrayString;
  varTyp: TP_String;
  i: Integer;
  Decl: TVarDecl;
  LastPos: Integer;
  NextPos: Integer;
  TypeEnd: Integer;
  TypeText: string;
  DefaultText: TP_String;
  DefaultStr: string;
  EnumIndex: Integer;
  EnumMember: string;
  DotPos: Integer;
  IterGuard: Integer;
begin
  PascalData.ParamParseFailed := False;
  ePos := ParsePos;
  bPos := ParsePos;
  LastPos := -1;
  IterGuard := 0;
  { An empty parameter list is legal and common in RTL/VCL declarations.
    Consume the closing parenthesis here; otherwise the caller mistakes it
    for a new declaration and the following signature is lost. }
  if SniffingNextChar(ePos, ')', NextPos) then
    begin
      ParsePos := NextPos + 1;
      Exit;
    end;

  while not Aborted do
    begin
      Inc(IterGuard);
      if IterGuard > 2000 then
        begin
          PostError('parameter list iteration guard exceeded', ePos);
          Break;
        end;
      if ePos <= LastPos then
        begin
          Inc(ePos);
          if ePos > Length(PascalData.SourceText) then
              Break;
        end;
      LastPos := ePos;

      bPos := GetWordBeginPos(ePos, '(:=);');
      ePos := GetWordEndPos(bPos, '(:=);');
      PascalData.LastKeyword := GetStr(bPos, ePos);

      if False then
          WriteLn('DBGPLOOP bPos=', bPos, ' ePos=', ePos, ' kw=[',
            PascalData.LastKeyword.Text, ']');

      kid := Pascal_Keyword(PascalData.LastKeyword);

      case kid of
        kVar, kConst, kIn, kOut:
          begin
            operDecl := PascalData.LastKeyword;
            { Stop at ')' and ';' as well as ':' so an untyped const/var
              parameter (for example "const Widths") cannot run into the
              following function declaration. }
            SplitChar(ePos, ePos, ',', ':);=', varName);
          end;
        kUnknow:
          begin
            operDecl := '';
            SplitChar(bPos, ePos, ',', '(:', varName);
          end;
        else
          begin
            if PascalData.Tolerant then
              begin

                PascalData.ParamParseFailed := True;
                operDecl := '';
                SplitChar(bPos, ePos, ',', '(:', varName);
              end
            else
              begin
                PostError('parameter operation decl invalidation:' + PascalData.LastKeyword, bPos);
                Break;
              end;
          end;
      end;

      bPos := ePos;
      DefaultText := '';

      if SniffingNextChar(bPos, ':', ePos) then
        begin
          bPos := GetWordBeginPos(ePos, ':);');
          if False then
              WriteLn('DBGPARAM start bPos=', bPos, ' ctx=[',
                Copy(PascalData.SourceText, bPos, 40), ']');
          TypeEnd := ReadParamTypeText(PascalData.SourceText, bPos, TypeText);
          ePos := TypeEnd;
          varTyp := TP_String(TypeText);
          if False then
              WriteLn('DBGPARAM type=[', varTyp.Text, '] ePos=', ePos,
                ' next=[', Copy(PascalData.SourceText, ePos, 24), ']');
        end
      else
        begin
          NextPos := NextCodePos(PascalData.SourceText, ePos);
          if (NextPos <= Length(PascalData.SourceText)) and
             (PascalData.SourceText[NextPos] in [')', ';']) then
            begin
              { Untyped const/var parameters such as "const Widths" are legal
                in Winapi declarations. Treat them as Pointer so the signature
                still participates in the parse instead of derailing the unit. }
              varTyp := 'Pointer';
            end
          else if PascalData.Tolerant then
            begin
              PascalData.ParamParseFailed := True;
              varTyp := 'Variant';
              ePos := bPos;
              while (ePos <= Length(PascalData.SourceText)) and
                (not (PascalData.SourceText[ePos] in [')', ';'])) do
                  Inc(ePos);
              Break;
            end
          else
            begin
              PostError('parameter type decl invalidation:' + varTyp, bPos);
              Break;
            end;
        end;

      NextPos := NextCodePos(PascalData.SourceText, ePos);
      if (NextPos <= Length(PascalData.SourceText)) and (PascalData.SourceText[NextPos] = '=') then
        begin
          ePos := ReadParamDefaultText(PascalData.SourceText, NextPos + 1, DefaultStr);
          DefaultText := TP_String(DefaultStr);
          if False then
              WriteLn('DBGPARAM default=[', DefaultText.Text, '] end=', ePos);
        end;

      for i := low(varName) to high(varName) do
        begin
          Decl := TVarDecl.Create(VarList);
          Decl.Name := varName[i];
          Decl.TypeDecl := varTyp;
          Decl.ValueType := PascalData.Engine.FindOverType(varTyp, True, InImp);
          Decl.InitValue := Null;
          Decl.InitValueDecl := '';
          if DefaultText.Text <> '' then
            begin
              Decl.InitValueDecl := DefaultText;
              { `nil` is not a constant expression for EvaluateConst.  The
                importer accepts it as the zero value for any parameter whose
                type is a class, interface, pointer, dynamic array, or a type
                that has not been resolved yet (forward declarations and
                cross-unit aliases are common in the Delphi RTL).  Rejecting
                unresolved types here made dozens of valid units unimportable. }
              if SameText(Trim(DefaultText.Text), 'nil') then
                  Decl.InitValue := Null
              { An enum member is not a TConstDecl, so EvaluateConst cannot see
                it. Resolve it against the parameter's own enum type; this is
                the common FPC form `C: TColor = Green`. FPC also accepts the
                qualified form `C: TColor = TColor.Green`, so strip the type
                prefix before the member lookup. }
              else if Decl.ValueType is TTypeEnumDecl then
                begin
                  EnumMember := DefaultText.Text;
                  DotPos := Length(EnumMember);
                  while (DotPos > 0) and (EnumMember[DotPos] <> '.') do
                      Dec(DotPos);
                  if (DotPos > 0) and (DotPos < Length(EnumMember)) then
                      EnumMember := Copy(EnumMember, DotPos + 1, MaxInt);
                  EnumIndex := TTypeEnumDecl(Decl.ValueType).IndexOf(
                    TP_String(EnumMember));
                  if (EnumIndex >= 0) and
                    (EnumIndex < Length(TTypeEnumDecl(Decl.ValueType).Values)) then
                      Decl.InitValue := Int64(TTypeEnumDecl(Decl.ValueType).Values[EnumIndex])
                  else
                      Decl.InitValue := EvaluateConst(DefaultText, InImp);
                end
              else
                  Decl.InitValue := EvaluateConst(DefaultText, InImp);
            end;
          Decl.OperationDecl := operDecl;
          Decl.IsOpenArray := SameText(Copy(Trim(varTyp.Text), 1, 8), 'array of');
          VarList.AddVarDecl(Decl);
        end;

      bPos := ePos;
      if SniffingNextChar(bPos, ')', ePos) then
        begin
          ePos := ePos + 1;
          Break;
        end;
    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

procedure TPascalParsing.ParsingParam(Param: TMethod_VarStruct; var ParsePos: Integer);
begin
  ParsingVarDeclList(Param.VarList, Param.InImp, ParsePos);
end;

procedure TPascalParsing.ParsingLocalDecls(md: TMethodDecl; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kw: TP_String;
begin
  ePos := ParsePos + 1;
  while not Aborted do
    begin
      bPos := GetWordBeginPos(ePos);
      ePos := GetWordEndPos(bPos);
      kw := GetStr(bPos, ePos);
      case Pascal_Keyword(kw) of
        kVar:
          ParsingVar(md.LocalVarList.VarList, ePos);
        kConst:
          ParsingConst(md.ConstContainer.ConstList, ePos);
        kResourcestring, kThreadVar:
          ePos := SkipPascalVarSection(ParsingData.Text, ePos);
        kType:
          ParsingTypeDecl(md.TypeContainer.TypeList, ePos);
        kBegin:
          begin
            ParsePos := bPos;
            Exit;
          end;
        else
          Exit;
      end;
    end;
end;

procedure TPascalParsing.ParseMethodBodyOf(md: TMethodDecl; var ParsePos: Integer);
var
  sp: TSyntaxParser;
  ast: TStatement;
begin
  ParsingLocalDecls(md, ParsePos);
  sp := nil;
  try
    sp := TSyntaxParser.Create(ParsingData.Text, ParsePos);
    sp.CollectErrors := SyntaxCheckActive;
    ast := sp.ParseMethodBody;
    md.CodeBlock.Body := ast;
    md.CodeBlock.Parsed := not FlushBodyIssues(sp);
    ParsePos := sp.CurrentPos;
  except
    on E: EPascalSyntaxError do
        ReportBodyParseError(sp, E.Message, E.Position, ParsePos);
    on E: Exception do
        ReportBodyParseError(sp, E.Message, ParsePos, ParsePos);
  end;
  if sp <> nil then
      sp.Free;
end;

procedure TPascalParsing.ParseMainBlock(MethodList: TMethodList; var ParsePos: Integer);
var
  md: TMethodDecl;
  sp: TSyntaxParser;
  ast: TStatement;
begin
  md := TMethodDecl.Create(MethodList);
  md.Name := ZPS_SCRIPT_MAIN_BLOCK;
  MethodList.AddMethodDecl(md);

  sp := nil;
  try
    sp := TSyntaxParser.Create(ParsingData.Text, ParsePos);
    sp.CollectErrors := SyntaxCheckActive;
    ast := sp.ParseMethodBody;
    md.CodeBlock.Body := ast;
    md.CodeBlock.Parsed := not FlushBodyIssues(sp);
    ParsePos := sp.CurrentPos;
  except
    on E: EPascalSyntaxError do
        ReportBodyParseError(sp, E.Message, E.Position, ParsePos);
    on E: Exception do
        ReportBodyParseError(sp, E.Message, ParsePos, ParsePos);
  end;
  if sp <> nil then
      sp.Free;
end;

procedure TPascalParsing.ParseSectionBlock(MethodList: TMethodList;
  const AName: TP_String; const AStopWords: array of string; var ParsePos: Integer);
var
  md: TMethodDecl;
  sp: TSyntaxParser;
  ast: TStatement;
begin
  md := TMethodDecl.Create(MethodList);
  md.Name := AName;
  MethodList.AddMethodDecl(md);

  sp := nil;
  try
    sp := TSyntaxParser.Create(ParsingData.Text, ParsePos);
    sp.CollectErrors := SyntaxCheckActive;
    ast := sp.ParseStatementSequence(AStopWords);
    md.CodeBlock.Body := ast;
    md.CodeBlock.Parsed := not FlushBodyIssues(sp);
    ParsePos := sp.CurrentPos;
  except
    on E: EPascalSyntaxError do
        ReportBodyParseError(sp, E.Message, E.Position, ParsePos);
    on E: Exception do
        ReportBodyParseError(sp, E.Message, ParsePos, ParsePos);
  end;
  if sp <> nil then
      sp.Free;
end;

procedure TPascalParsing.ParseUnitTail(MethodList: TMethodList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kw: TP_String;
  kid: TPascal_Keyword;
begin
  while not Aborted do
    begin
      bPos := GetWordBeginPos(ParsePos);
      ePos := GetWordEndPos(bPos);
      if bPos > Length(PascalData.SourceText) then
          Break;
      kw := GetStr(bPos, ePos);
      kid := Pascal_Keyword(kw);

      case kid of
        kInitialization:
          begin
            ParsePos := ePos;
            ParseSectionBlock(MethodList, ZPS_SCRIPT_INIT_BLOCK,
              ['finalization', 'end'], ParsePos);
          end;
        kFinalization:
          begin
            ParsePos := ePos;
            ParseSectionBlock(MethodList, ZPS_SCRIPT_FINAL_BLOCK,
              ['initialization', 'end'], ParsePos);
          end;
        kEnd:
          begin
            ParsePos := ePos;
            if SniffingNextChar(ParsePos, '.', ePos) then
                ParsePos := ePos + 1;
            Break;
          end;
      else
        Begin


          if ePos <= bPos then
              Break;
          ParsePos := ePos;
        end;
      end;
    end;
end;

procedure TPascalParsing.ParseClassMethodBodyOf(md: TClassMethod; var ParsePos: Integer);
var
  sp: TSyntaxParser;
  ast: TStatement;
begin
  ParsingClassMethodLocalDecls(md, ParsePos);
  sp := nil;
  try
    sp := TSyntaxParser.Create(ParsingData.Text, ParsePos);
    sp.CollectErrors := SyntaxCheckActive;
    ast := sp.ParseMethodBody;
    md.CodeBlock.Body := ast;
    md.CodeBlock.Parsed := not FlushBodyIssues(sp);
    ParsePos := sp.CurrentPos;
  except
    on E: EPascalSyntaxError do
        ReportBodyParseError(sp, E.Message, E.Position, ParsePos);
    on E: Exception do
        ReportBodyParseError(sp, E.Message, ParsePos, ParsePos);
  end;
  if sp <> nil then
      sp.Free;
end;

function TPascalParsing.SyntaxCheckActive: Boolean;
begin
  Result := (PascalData.Engine <> nil) and PascalData.Engine.SyntaxCheckMode;
end;

function TPascalParsing.FlushBodyIssues(sp: TSyntaxParser): Boolean;
var
  pe: TParsingEngine;
  i: Integer;
begin
  Result := False;
  pe := PascalData.Engine;
  if (sp = nil) or (pe = nil) then
      Exit;
  for i := 0 to sp.Issues.Count - 1 do
    pe.AddSyntaxIssue(TZPSSyntaxIssue(sp.Issues[i]).MessageText.Text,
      TZPSSyntaxIssue(sp.Issues[i]).Position, False);
  Result := sp.Issues.Count > 0;
end;

procedure TPascalParsing.ReportBodyParseError(sp: TSyntaxParser; const AMsg: string;
  AErrPos: Integer; var ParsePos: Integer);
var
  pe: TParsingEngine;
  resumeFrom: Integer;
begin
  pe := PascalData.Engine;
  if pe = nil then
    begin
      PostError(AMsg, AErrPos);
      Exit;
    end;
  if not pe.SyntaxCheckMode then
    begin
      { Normal mode: one precise fatal error, exactly as before but now with the
        real offending offset instead of the body start. }
      PostError(AMsg, AErrPos);
      if pe.Global <> nil then
          pe.Global.Aborted := True;
      Exit;
    end;
  { Checker mode: keep every recovered statement error, then this fatal one. }
  FlushBodyIssues(sp);
  if AErrPos < 1 then
    begin
      { No usable offset (typical at end of file). Falling back to the body start
        would rescan the same method forever, so use the parser cursor. }
      if sp <> nil then
          AErrPos := sp.CurrentPos
      else
          AErrPos := ParsePos;
    end;
  pe.AddSyntaxIssue(AMsg, AErrPos, True);
  { Panic-mode resume so the following method bodies are still checked. The
    search is strictly forward from the furthest known offset and must beat the
    body start, which makes an accidental rescan of the same body impossible. }
  resumeFrom := AErrPos;
  if (sp <> nil) and (sp.CurrentPos > resumeFrom) then
      resumeFrom := sp.CurrentPos;
  if resumeFrom <= ParsePos then
      resumeFrom := ParsePos + 1;
  ParsePos := FindDeclResync(resumeFrom + 1);
  if (ParsePos <= 0) or (ParsePos <= resumeFrom) then
    begin
      ParsePos := Length(PascalData.SourceText) + 1;
      if pe.Global <> nil then
          pe.Global.Aborted := True;
    end;
end;

function TPascalParsing.FindDeclResync(AFromPos: Integer): Integer;
const
  Keys: array[0..9] of string = (
    'procedure', 'function', 'constructor', 'destructor', 'class',
    'type', 'const', 'var', 'implementation', 'initialization');
var
  p, b, e: Integer;
  w: TP_String;
  i: Integer;
  hit: Boolean;
begin
  Result := 0;
  if AFromPos < 1 then
      AFromPos := 1;
  p := AFromPos;
  while p <= Length(PascalData.SourceText) do
    begin
      b := GetWordBeginPos(p, '');
      e := GetWordEndPos(b, '');
      if (b <= 0) or (e <= b) then
          Break;
      w := GetStr(b, e);
      hit := False;
      for i := Low(Keys) to High(Keys) do
        if SameText(w.Text, Keys[i]) then
          begin
            hit := True;
            Break;
          end;
      if hit then
          Exit(b);
      { Always move past the current word; otherwise a position inside a word
        would rescan it forever. }
      p := e + 1;
    end;
end;

procedure TPascalParsing.ParsingClassMethodLocalDecls(md: TClassMethod; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  kw: TP_String;
begin
  ePos := ParsePos + 1;
  while not Aborted do
    begin
      bPos := GetWordBeginPos(ePos);
      ePos := GetWordEndPos(bPos);
      kw := GetStr(bPos, ePos);
      case Pascal_Keyword(kw) of
        kVar:
          ParsingVar(md.LocalVarList.VarList, ePos);
        kConst:
          ParsingConst(md.ConstContainer.ConstList, ePos);
        kResourcestring, kThreadVar:
          ePos := SkipPascalVarSection(ParsingData.Text, ePos);
        kType:
          ParsingTypeDecl(md.TypeContainer.TypeList, ePos);
        kBegin:
          begin
            ParsePos := bPos;
            Exit;
          end;
        else
          Exit;
      end;
    end;
end;

procedure TPascalParsing.ParsingClassMethodImplementation(const AQualifiedName: TP_String;
{ Binds a qualified implementation body (TClass.Method) to the class shell
  created in the interface. The method is looked up by name, then its body is
  attached; missing declarations are an error, not an implicit creation. }
  MethodList: TMethodList; AIsFunction: Boolean; var ParsePos: Integer);
var
  bPos, ePos, dotPos, i: Integer;
  className, methodName, typName: TP_String;
  classDecl: TTypeClassDecl;
  baseType: TTypeDecl;
  member: TClassMember;
  meth: TClassMethod;
begin
  ePos := ParsePos;
  if not MethodList.Owner.InImp then
    begin
      PostError('class method implementation outside implementation section:' + AQualifiedName, ePos);
      Exit;
    end;
  dotPos := 0;
  for i := 1 to Length(AQualifiedName.Text) do
    if AQualifiedName.Text[i] = '.' then
        dotPos := i;
  if dotPos <= 1 then
    begin
      PostError('class method implementation name invalidation:' + AQualifiedName, ePos);
      Exit;
    end;

  className := Copy(AQualifiedName.Text, 1, dotPos - 1);
  methodName := Copy(AQualifiedName.Text, dotPos + 1, Length(AQualifiedName.Text) - dotPos);
  baseType := PascalData.Engine.FindOverType(className, True, True);
  if not (baseType is TTypeClassDecl) then
    begin
      PostError('class method owner class invalidation:' + className, ePos);
      Exit;
    end;
  classDecl := TTypeClassDecl(baseType);
  if classDecl.IsHostClass then
    begin
      PostError('host class method implementation is not supported:' + className, ePos);
      Exit;
    end;

  member := classDecl.Member[methodName];
  if not (member is TClassMethod) then
    begin
      PostError('class method declaration missing:' + AQualifiedName, ePos);
      Exit;
    end;
  meth := TClassMethod(member);
  if meth.Implemented then
    begin
      PostError('class method already implemented:' + AQualifiedName, ePos);
      Exit;
    end;
  if AIsFunction and (meth.ReturnDecl = nil) then
    begin
      PostError('class procedure implemented as function:' + AQualifiedName, ePos);
      Exit;
    end;
  if (not AIsFunction) and (meth.ReturnDecl <> nil) then
    begin
      PostError('class function implemented as procedure:' + AQualifiedName, ePos);
      Exit;
    end;

  if SniffingNextChar(ePos, '(', ePos) then
    begin
      Inc(ePos);
      ParsingVarDeclList(meth.ImplParamList.VarList, MethodList.Owner.InImp, ePos);
    end;

  typName := '';
  if SniffingNextChar(ePos, ':', ePos) then
    begin
      Inc(ePos);
      bPos := GetWordBeginPos(ePos, ';');
      ePos := GetWordEndPos(bPos, ';');
      typName := GetStr(bPos, ePos);
    end;

  if SniffingNextChar(ePos, ';', ePos) then
      Inc(ePos)
  else
    begin
      PostError('class method implementation signature invalidation:' + AQualifiedName, ePos);
      Exit;
    end;

  if meth.ReturnDecl <> nil then
    begin
      if typName = '' then
        begin
          PostError('class method implementation return type missing:' + AQualifiedName, ePos);
          Exit;
        end;
      if not SameText(typName.Text, meth.ReturnDecl.TypeDecl.Text) then
        begin
          PostError('class method implementation return type mismatch:' + AQualifiedName, ePos);
          Exit;
        end;
    end
  else if typName <> '' then
    begin
      PostError('class procedure implementation return type found:' + AQualifiedName, ePos);
      Exit;
    end;

  if meth.ParamList.VarList.FList.Count <> meth.ImplParamList.VarList.FList.Count then
    begin
      PostError('class method implementation parameter count mismatch:' + AQualifiedName, ePos);
      Exit;
    end;

  ParseClassMethodBodyOf(meth, ePos);
  if not Aborted then
    begin
      meth.Implemented := True;
      ParsePos := ePos;
    end;
end;

function TPascalParsing.IsMethodDirective(const AWord: TP_String): Boolean;
{ * Returns True for words that may legally follow a routine signature's
  * semicolon. Leaving these words at top level made the declaration loop treat
  * "stdcall" and similar modifiers as new routines, which polluted the symbol
  * tree and produced thousands of meaningless declarations in Winapi.Windows. }
var
  w: string;
begin
  w := AWord.Text;
  Result :=
    SameText(w, 'stdcall') or SameText(w, 'cdecl') or SameText(w, 'pascal') or
    SameText(w, 'register') or SameText(w, 'safecall') or SameText(w, 'winapi') or
    SameText(w, 'varargs') or SameText(w, 'syscall') or SameText(w, 'cppdecl') or
    SameText(w, 'mwpascal') or SameText(w, 'vectorcall') or SameText(w, 'nested') or
    SameText(w, 'overload') or SameText(w, 'inline') or SameText(w, 'static') or
    SameText(w, 'virtual') or SameText(w, 'dynamic') or SameText(w, 'abstract') or
    SameText(w, 'final') or SameText(w, 'override') or SameText(w, 'reintroduce') or
    SameText(w, 'message') or SameText(w, 'deprecated') or SameText(w, 'platform') or
    SameText(w, 'experimental') or SameText(w, 'library') or SameText(w, 'external') or
    SameText(w, 'forward') or SameText(w, 'local') or SameText(w, 'assembler') or
    SameText(w, 'export') or SameText(w, 'far') or SameText(w, 'near') or
    SameText(w, 'resident') or SameText(w, 'unsafe') or SameText(w, 'delayed') or
    SameText(w, 'dispid');
end;

procedure TPascalParsing.ConsumeTrailingMethodDirectives(var APos: Integer);
{ * Consumes zero or more directive clauses after a routine signature, for
  * example "stdcall;", "overload;", or "external 'user32.dll' name 'Foo';".
  * APos must point at the signature semicolon; on return it points at the last
  * consumed semicolon, or is unchanged when the next word is a real
  * declaration. }
var
  L, look, wb, we, semi: Integer;
  word: TP_String;
begin
  L := Length(PascalData.SourceText);
  while (APos >= 1) and (APos <= L) and (PascalData.SourceText[APos] = ';') do
    begin
      look := NextCodePos(PascalData.SourceText, APos + 1);
      if look > L then
          Break;
      wb := GetWordBeginPos(look, ';');
      we := GetWordEndPos(wb, ';');
      word := GetStr(wb, we);
      if not IsMethodDirective(word) then
          Break;
      if not SniffingNextChar(we, ';', semi) then
          Break;
      APos := semi;
    end;
end;

procedure TPascalParsing.SkipInterfaceMethodResolution(var APos: Integer);
{ * Consumes an interface method resolution clause such as
  * "function IInterfaceComponentReference.GetComponent = IntfGetComponent;".
  * These clauses are legal only inside a class/interface declaration. They do
  * not declare a new callable member, so shim generation records nothing and
  * must not route the dotted name through the implementation binder. }
var
  L, p, depth: Integer;
  ch: Char;
begin
  L := Length(PascalData.SourceText);
  p := APos;
  depth := 0;
  while (p <= L) do
    begin
      ch := PascalData.SourceText[p];
      case ch of
        '(', '[':
          Inc(depth);
        ')', ']':
          if depth > 0 then
              Dec(depth);
        ';':
          if depth = 0 then
            begin
              APos := p;
              Exit;
            end;
      end;
      Inc(p);
    end;
  APos := L;
end;

procedure TPascalParsing.ParsingProcMethod(MethodList: TMethodList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  fn: TP_String;
  md: TMethodDecl;
begin
  ePos := ParsePos;
  bPos := ParsePos;

  md := TMethodDecl.Create(MethodList);

  while not Aborted do
    begin
      if (IsUnitEnd(ePos)) then
          Break;

      bPos := GetWordBeginPos(ePos, '(;');
      ePos := GetWordEndPos(bPos, '(;');
      PascalData.LastKeyword := GetStr(bPos, ePos);

      fn := PascalData.LastKeyword;

      if Pos('.', fn.Text) > 0 then
        begin
          DisposeObject(md);
          if MethodList.Owner.InImp then
              ParsingClassMethodImplementation(fn, MethodList, False, ePos)
          else
            begin
              { A dotted name in an interface class member is an interface
                method resolution clause, not a TClass.Method implementation. }
              SkipInterfaceMethodResolution(ePos);
              if False then
                  WriteLn('DBGPROC interface resolution skipped name=[', fn.Text,
                    '] pos=', ePos);
            end;
          ParsePos := ePos;
          Exit;
        end;

      bPos := ePos;

      md.Name := fn;

      if SniffingNextChar(bPos, '(', ePos) then
        begin
          ePos := ePos + 1;
          ParsingParam(md.ParamList, ePos);
          bPos := ePos;
        end;

      if SniffingNextChar(bPos, ';', ePos) then
        begin
          ConsumeTrailingMethodDirectives(ePos);
          Break;
        end
      else
        begin
        end;
    end;

  if not Aborted then
    begin
      if md.Name <> '' then
        begin
          MethodList.AddMethodDecl(md);
          if MethodList.Owner.InImp then
              ParseMethodBodyOf(md, ePos);
        end
      else
          DisposeObject(md);

      ParsePos := ePos;
      Exit;
    end;
  DisposeObject(md);
end;

procedure TPascalParsing.ParsingFuncMethod(MethodList: TMethodList; var ParsePos: Integer);
var
  bPos, ePos: Integer;
  fn, typName: TP_String;
  md: TMethodDecl;
  rt: TVarDecl;
  TypeText: string;
begin
  ePos := ParsePos;
  bPos := ParsePos;

  md := TMethodDecl.Create(MethodList);

  while not Aborted do
    begin
      if (IsUnitEnd(ePos)) then
          Break;

      bPos := GetWordBeginPos(ePos, '(;:');
      ePos := GetWordEndPos(bPos, '(;:');
      fn := GetStr(bPos, ePos);
      if False then
          WriteLn('DBGFUNC name=[', fn.Text, '] b=', bPos, ' e=', ePos);
      if Pos('.', fn.Text) > 0 then
        begin
          DisposeObject(md);
          if MethodList.Owner.InImp then
              ParsingClassMethodImplementation(fn, MethodList, True, ePos)
          else
            begin
              { See ParsingProcMethod: interface method resolution clauses are
                legal declarations but do not introduce a shim member. }
              SkipInterfaceMethodResolution(ePos);
              if False then
                  WriteLn('DBGFUNC interface resolution skipped name=[', fn.Text,
                    '] pos=', ePos);
            end;
          ParsePos := ePos;
          Exit;
        end;
      md.Name := fn;
      bPos := ePos;

      if SniffingNextChar(bPos, '(', ePos) then
        begin
          Inc(ePos);
          ParsingParam(md.ParamList, ePos);
          bPos := ePos;
          if False then
              WriteLn('DBGFUNC params done name=[', fn.Text, '] pos=', ePos,
                ' next=[', Copy(PascalData.SourceText, ePos, 20), ']');
        end;

      if SniffingNextChar(bPos, ':', ePos) then
        begin
          { GetWordBeginPos scans backwards to the start of the current word.
            If ePos lands on ':' that is not a delimiter for it, and the scan
            would walk back into the last parameter type. Move forward instead. }
          bPos := NextCodePos(PascalData.SourceText, ePos + 1);
          if False then
              WriteLn('DBGFUNC return name=[', fn.Text, '] b=', bPos,
                ' ctx=[', Copy(PascalData.SourceText, bPos, 20), ']');
          ePos := ReadParamTypeText(PascalData.SourceText, bPos, TypeText);
          typName := TP_String(TypeText);

          rt := TVarDecl.Create(md.LocalVarList.VarList);
          rt.Name := 'Result';
          rt.TypeDecl := typName;
          rt.ValueType := PascalData.Engine.FindOverType(typName, True, MethodList.Owner.InImp);
          rt.InitValue := Null;
          rt.InitValueDecl := '';
          rt.OperationDecl := '';
          if rt.ValueType = nil then
            begin
              if not PascalData.Engine.TolerantParsing then
                begin
                  PostError('function return type invalidation:' + typName, bPos);
                  DisposeObject(rt);
                  Break;
                end;
              { Tolerance keeps the signature in the tree. Wrapper generation
                skips methods whose return kind cannot be marshalled. }
            end;
          md.ReturnDecl := rt;
          bPos := ePos;
        end
      else
        begin
          if not PascalData.Engine.TolerantParsing then
            begin
              PostError('function return type missing:' + fn, bPos);
              Break;
            end;
          { Tolerant scan keeps the parameter list and treats the declaration
            as a procedure; unsupported signatures are skipped by wrappers. }
        end;

      if SniffingNextChar(bPos, ';', ePos) then
        begin
          ConsumeTrailingMethodDirectives(ePos);
          Break;
        end;
    end;

  if not Aborted then
    begin
      if md.Name <> '' then
        begin
          MethodList.AddMethodDecl(md);
          if MethodList.Owner.InImp then
              ParseMethodBodyOf(md, ePos);
        end
      else
          DisposeObject(md);

      ParsePos := ePos;
      Exit;
    end;
  DisposeObject(md);
end;

procedure TPascalParsing.ParsingPrimary(
  IncludeList: TIncludeList;
  ConstList: TConstDeclList;
  VarList: TVarDeclList;
  TypeList: TTypeList;
  MethodList: TMethodList;
  var ParsePos: Integer);
{ Declaration-section loop for interface or implementation. TolerantParsing
  routes unsupported declarations through SkipPascalDeclaration instead of
  aborting, which keeps the rest of a unit available for generation. }
var
  kid: TPascal_Keyword;
  bPos, ePos: Integer;
  NextText: TP_String;
  LastLoopPos: Integer;
begin
  bPos := ParsePos;
  ePos := ParsePos;
  LastLoopPos := -1;

  while not Aborted do
    begin
    if ePos <= LastLoopPos then
      begin
        Inc(ePos);
        if ePos > Length(PascalData.SourceText) then
            Break;
      end;
    LastLoopPos := ePos;

    if (IsUnitEnd(ePos)) then
      begin
        { Interface-only sources (used by the shim generator after the
          implementation section has been stripped) legitimately end here. }
        Break;
      end
    else
      begin
        bPos := GetWordBeginPos(ePos, ':=;');
        ePos := GetWordEndPos(bPos, ':=;');
        PascalData.LastKeyword := GetStr(bPos, ePos);

        if False then
            WriteLn('DBGPRIMARY unit=', PascalData.Engine.CodeStruct.Name.Text,
              ' pos=', bPos, ' kw=', PascalData.LastKeyword.Text,
              ' types=', TypeList.FInternalList.Count);

        if PascalData.LastKeyword = '' then
          begin
            if ePos <= bPos then
                Break;
            Continue;
          end;

        kid := Pascal_Keyword(PascalData.LastKeyword);

        case kid of
          kEol:
            begin
              { "end." is a valid terminator for an interface-only unit. }
              ePos := bPos;
              Break;
            end;
          kUses:
            begin
              ParsingUses(IncludeList, ePos);
            end;
          kFunction:
            begin
              if PascalData.Tolerant and (not PascalData.CaptureTopLevel) then
                  ePos := SkipPascalDeclaration(ParsingData.Text, ePos)
              else
                  ParsingFuncMethod(MethodList, ePos);
            end;
          kClass:
            begin
              if PascalData.Tolerant then
                  ePos := SkipPascalDeclaration(ParsingData.Text, ePos)
              else
                begin
                  bPos := GetWordBeginPos(ePos + 1, ';(');
                  ePos := GetWordEndPos(bPos, ';(');
                  NextText := GetStr(bPos, ePos);
                  if SameText(NextText.Text, 'function') then
                      ParsingFuncMethod(MethodList, ePos)
                  else if SameText(NextText.Text, 'procedure') or
                    SameText(NextText.Text, 'constructor') or
                    SameText(NextText.Text, 'destructor') then
                      ParsingProcMethod(MethodList, ePos)
                  else
                      PostError('Illegal class declaration:' + NextText.Text, bPos);
                end;
            end;
          kProcedure:
            begin
              if PascalData.Tolerant and (not PascalData.CaptureTopLevel) then
                  ePos := SkipPascalDeclaration(ParsingData.Text, ePos)
              else
                  ParsingProcMethod(MethodList, ePos);
            end;
          kConstructor, kDestructor:
            begin
              if PascalData.Tolerant and (not PascalData.CaptureTopLevel) then
                  ePos := SkipPascalDeclaration(ParsingData.Text, ePos)
              else
                  ParsingProcMethod(MethodList, ePos);
            end;
          kInitialization, kFinalization, kBegin:
            begin


              ePos := bPos;
              Break;
            end;
          kEnd:
            begin
              { A unit that has been reduced to its interface may terminate
                directly with "end."; this is a normal stop, not an error. }
              ePos := bPos;
              Break;
            end;
          kImplementation:
            begin
              if not(IncludeList.Owner.InHeader) then
                  PostError('Illegal implementation', ePos)
              else
                  ePos := bPos;
              Break;
            end;
          kConst:
            begin
              if PascalData.Tolerant and (not PascalData.CaptureTopLevel) then
                  ePos := SkipPascalVarSection(ParsingData.Text, ePos)
              else
                  ParsingConst(ConstList, ePos);
            end;
          kVar:
            begin
              if PascalData.Tolerant and (not PascalData.CaptureTopLevel) then
                  ePos := SkipPascalVarSection(ParsingData.Text, ePos)
              else
                  ParsingVar(VarList, ePos);
            end;
          kResourcestring:
            begin
              { Resource strings are constant string declarations.  At unit
                capture level they are parsed into the const container so a
                resourcestring-only unit still yields a valid wrapper.  The
                runtime parser keeps its historical skip behavior. }
              if PascalData.CaptureTopLevel then
                  ParsingConst(ConstList, ePos)
              else
                  ePos := SkipPascalVarSection(ParsingData.Text, ePos);
            end;
          kThreadVar:
            begin
              { Thread variables are storage sections that the script host does
                not import.  Treat them as opaque blocks. }
              ePos := SkipPascalVarSection(ParsingData.Text, ePos);
            end;
          kType:
            begin
              ParsingTypeDecl(TypeList, ePos);
            end;
          kUnknow:
            begin
              if PascalData.Tolerant then
                  ePos := SkipPascalDeclaration(ParsingData.Text, ePos)
              else
                  PostError('dont identify :' + PascalData.LastKeyword);
            end;
          else
            begin
              if PascalData.Tolerant then
                begin
                  if SniffingNextChar(ePos, ';', ePos) then
                      Inc(ePos);
                end
              else
                  PostError('Illegal keyword:' + PascalData.LastKeyword);
            end;
        end;
      end;
    end;

  if not Aborted then
    begin
      ParsePos := ePos;
    end;
end;

function TPascalParsing.Aborted: Boolean;
begin
  Result := (PascalData.Engine = nil) or (PascalData.Engine.Global.Aborted);
end;

constructor TPascalParsing.Create(const AText: TP_String);
begin
  inherited Create(AText, tsPascal);
  PascalData.Engine := nil;
  PascalData.ParamParseFailed := False;
  InitSearchConstVar;
end;

destructor TPascalParsing.Destroy;
begin
  FreeSearchConstVar;
  inherited Destroy;
end;

function TPascalParsing.Parsing: Boolean;
{ Top-level driver for unit or program sources. Interface and implementation
  are parsed separately into the shared CodeStruct; the optional main block
  and unit tail are handled after implementation declarations. }
var
  kid: TPascal_Keyword;
  bPos, ePos: Integer;
  LastTopPos: Integer;
  nameText: string;
  nameSep: Integer;
begin
  Result := False;
  if PascalData.Engine = nil then
      Exit;

  if Aborted then
      Exit;

  LastTopPos := -1;
  bPos := SkipSourceTrivia(ParsingData.Text, 1);
  if bPos > Length(PascalData.SourceText) then
    begin
      PostError('empty source', bPos);
      Exit;
    end;
  ePos := GetWordEndPos(bPos);
  PascalData.LastKeyword := GetStr(bPos, ePos);

  kid := Pascal_Keyword(PascalData.LastKeyword);

  if kid = kUnit then
    begin
      bPos := GetWordBeginPos(ePos, ';');
      ePos := GetWordEndPos(bPos, ';');
      PascalData.LastKeyword := GetStr(bPos, ePos);
      { Delphi permits unit hints before the semicolon, e.g.
        "unit DSAzure deprecated;".  Only the first identifier is the unit
        name; the hint is harmless metadata for the importer. }
      nameText := Trim(PascalData.LastKeyword.Text);
      nameSep := Pos(' ', nameText);
      if nameSep > 0 then
          nameText := Copy(nameText, 1, nameSep - 1);
      PascalData.LastKeyword := TP_String(nameText);
      PascalData.Engine.CodeStruct.Name := PascalData.LastKeyword;


      if PascalData.Engine.Global.MainName = '' then
        begin
          PascalData.Engine.Global.MainName := PascalData.Engine.CodeStruct.Name;
        end;


      if False then
          WriteLn('DBGUNIT name=[', PascalData.LastKeyword.Text, '] e=', ePos,
            ' ch=[', Copy(PascalData.SourceText, ePos, 20), ']');
      if not SniffingNextChar(ePos, ';', ePos) then
        begin
          { Delphi unit hints ("unit X deprecated;", "unit X platform;") are
            allowed between the name and the semicolon.  GetWordEndPos stops
            at the whitespace, so consume the hint text explicitly. }
          while (ePos <= Length(PascalData.SourceText)) and
            (PascalData.SourceText[ePos] <> ';') do
              Inc(ePos);
          if ePos > Length(PascalData.SourceText) then
            begin
              PostError(Format('unit format illegal, or eof/end. illegal,', []), ePos);
              Exit;
            end;
        end;
      if ePos <= Length(PascalData.SourceText) then
          Inc(ePos);

      while not Aborted do
        begin

          bPos := GetWordBeginPos(ePos);
          if bPos <= LastTopPos then
            begin
              Inc(ePos);
              if ePos > Length(PascalData.SourceText) then
                  Break;
              Continue;
            end;
          LastTopPos := bPos;
          ePos := GetWordEndPos(bPos);
          PascalData.LastKeyword := GetStr(bPos, ePos);
          kid := Pascal_Keyword(PascalData.LastKeyword);

          if False then
              WriteLn('DBGTOP unit=', PascalData.Engine.CodeStruct.Name.Text,
                ' pos=', bPos, ' kw=', PascalData.LastKeyword.Text);

          case kid of
            kInterface:
              begin
                ParsingPrimary(
                  PascalData.Engine.CodeStruct.Header.IncludeContainer.IncludeList,
                  PascalData.Engine.CodeStruct.Header.ConstContainer.ConstList,
                  PascalData.Engine.CodeStruct.Header.VarContainer.VarList,
                  PascalData.Engine.CodeStruct.Header.TypeContainer.TypeList,
                  PascalData.Engine.CodeStruct.Header.MethodContainder.MethodList,
                  ePos);

                if Aborted then
                  begin
                    { Checker mode already recorded the precise diagnostic, so
                      the synthetic banner would only add a misleading header
                      line. Keep the historical message for normal parsing. }
                    if (PascalData.Engine = nil) or
                      (PascalData.Engine.SyntaxIssues = nil) or
                      (PascalData.Engine.SyntaxIssues.Count = 0) then
                        PostError(Format('parsing Interface error!', []), bPos);
                    Exit;
                  end;
              end;

            kImplementation:
              begin
                ParsingPrimary(
                  PascalData.Engine.CodeStruct.Imp.IncludeContainer.IncludeList,
                  PascalData.Engine.CodeStruct.Imp.ConstContainer.ConstList,
                  PascalData.Engine.CodeStruct.Imp.VarContainer.VarList,
                  PascalData.Engine.CodeStruct.Imp.TypeContainer.TypeList,
                  PascalData.Engine.CodeStruct.Imp.MethodContainder.MethodList,
                  ePos);
                if Aborted then
                  begin
                    { See the interface branch above: no synthetic banner once
                      a precise diagnostic has been recorded. }
                    if (PascalData.Engine = nil) or
                      (PascalData.Engine.SyntaxIssues = nil) or
                      (PascalData.Engine.SyntaxIssues.Count = 0) then
                        PostError(Format('parsing Implementation error!', []), bPos);
                    Exit;
                  end;


                ParseUnitTail(
                  PascalData.Engine.CodeStruct.Imp.MethodContainder.MethodList,
                  ePos);
                Break;
              end;

            kEol:
              Break;
            kEnd:
              Break;
          else
            begin
              { Unknown top-level tokens (for example a stray string literal
                inside a recoverable implementation section) must not keep the
                driver at the same position forever. Advance one character so
                the next iteration can recover or reach the real unit end. }
              if ePos <= bPos then
                  Break;
              ePos := bPos + 1;
            end;
          end;
        end;
    end
  else if kid = kProgram then
    begin


      bPos := GetWordBeginPos(ePos, ';');
      ePos := GetWordEndPos(bPos, ';');
      if bPos <= Length(PascalData.SourceText) then
        begin
          PascalData.LastKeyword := GetStr(bPos, ePos);
          PascalData.Engine.CodeStruct.Name := PascalData.LastKeyword;
          if SniffingNextChar(ePos, ';', ePos) then
              Inc(ePos);
        end;

      while not Aborted do
        begin
          bPos := GetWordBeginPos(ePos);
          if bPos <= LastTopPos then
            begin
              Inc(ePos);
              if ePos > Length(PascalData.SourceText) then
                  Break;
              Continue;
            end;
          LastTopPos := bPos;
          ePos := GetWordEndPos(bPos);
          if bPos > Length(PascalData.SourceText) then
              Break;
          kid := Pascal_Keyword(GetStr(bPos, ePos));
          if kid = kBegin then
            begin
              ParseMainBlock(
                PascalData.Engine.CodeStruct.Imp.MethodContainder.MethodList,
                bPos);
              if SniffingNextChar(bPos, '.', ePos) then
                  bPos := ePos + 1;
              Break;
            end
          else if (kid = kEnd) or (ePos <= bPos) then
              Break;
        end;
    end
  else if kid = kBegin then
    begin

      ParseMainBlock(
        PascalData.Engine.CodeStruct.Imp.MethodContainder.MethodList,
        bPos);
      if SniffingNextChar(bPos, '.', ePos) then
          bPos := ePos + 1;
    end;

  Result := not Aborted;
end;

function ParsingPascalCode(Code: TP_String; PasingEng: TParsingEngine): Boolean;
var
  t: TPascalParsing;
begin
  t := TPascalParsing.Create(Code);
  t.PascalData.Engine := PasingEng;
  t.PascalData.Tolerant := PasingEng.TolerantParsing;
  t.PascalData.CaptureTopLevel := PasingEng.CaptureTopLevelDecls;
  t.PascalData.SourceText := Code.Text;
  Result := t.Parsing;
  DisposeObject(t);
end;

{$IFDEF debug}


procedure _Check;
var
  k: TPascal_Keyword;
begin
  for k := low(TPascal_Keyword) to high(TPascal_Keyword) do
    begin
      Assert(Pascal_Keyword_DICT[k].key = k);
    end;
end;
{$ENDIF}

initialization

{$IFDEF debug}
  _Check;
{$ENDIF}

end.








