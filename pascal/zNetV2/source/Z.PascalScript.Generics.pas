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
unit Z.PascalScript.Generics;
{ Compile-time expansion of FPC/Delphi-style generics for the script engine.
  Supported declarations:
    generic TBox<T> = record ... end;          // FPC type form
    TBox<T> = record ... end;                 // Delphi type form
    generic function Identity<T>(A: T): T;    // FPC routine form
    function Identity<T>(A: T): T;            // Delphi routine form
  Supported uses:
    specialize TBox<Integer> / specialize Identity<Integer>(5)   // FPC
    TBox<Integer> / Identity<Integer>(5)                           // Delphi
  Type templates may be record, class, object or interface. Routine templates
  are standalone functions/procedures. Methods of a generic class are cloned
  per concrete type; methods that introduce their own type parameters are not
  handled yet. Expansion is textual but type-parameter substitution is word
  based. }

interface

uses
  SysUtils, Classes;

function ExpandGenerics(const Source: string): string;
function GenericsExpandedCount: Integer;
procedure GenericsReset;
procedure RegisterGenericRoutines(const Source: string);

type
  TGenUnitResolve = function(const AUnitName: string;
    out AFileName: string): Boolean of object;
{ Walks the uses graph through Resolve and registers generic routines from every
  reachable unit. Call GenericsReset before a new load. }
procedure PreloadGenericRoutines(const Source: string; Resolve: TGenUnitResolve);

implementation

type
  TGenTemplate = class
    Name: string;
    Params: TStringList;
    ParamNames: TStringList;
    Body: string;
    StartPos: Integer;
    EndPos: Integer;
    Concretes: TStringList;
    ConcreteArgs: TStringList;
    constructor Create;
    destructor Destroy; override;
  end;

  TGenRoutine = class
    Name: string;
    Params: TStringList;
    ParamNames: TStringList;
    ArgCount: Integer;
    Header: string;
    Body: string;
    StartPos: Integer;
    EndPos: Integer;
    HasBody: Boolean;
    Concretes: TStringList;
    constructor Create;
    destructor Destroy; override;
  end;

  TGenMethod = class
    Template: TGenTemplate;
    Header: string;
    Body: string;
    StartPos: Integer;
    EndPos: Integer;
  end;

  TGenEdit = record
    StartPos: Integer;
    EndPos: Integer;
    Text: string;
  end;
  PTGenEdit = ^TGenEdit;

function SplitArgs(const S: string): TStringList; forward;

var
  GExpandedCount: Integer = 0;
  GRoutines: TList = nil;
  GCurrentTemplates: TList = nil;
  GBuilding: TStringList = nil;

constructor TGenTemplate.Create;
begin
  inherited Create;
  Params := TStringList.Create;
  ParamNames := TStringList.Create;
  Concretes := TStringList.Create;
  ConcreteArgs := TStringList.Create;
end;

destructor TGenTemplate.Destroy;
begin
  Params.Free;
  ParamNames.Free;
  Concretes.Free;
  ConcreteArgs.Free;
  inherited Destroy;
end;

constructor TGenRoutine.Create;
begin
  inherited Create;
  Params := TStringList.Create;
  ParamNames := TStringList.Create;
  Concretes := TStringList.Create;
end;

destructor TGenRoutine.Destroy;
begin
  Params.Free;
  ParamNames.Free;
  Concretes.Free;
  inherited Destroy;
end;

function GenericsExpandedCount: Integer;
begin
  Result := GExpandedCount;
end;

function IsIdentChar(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '0'..'9', '_']);
end;

function IsIdentStart(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '_']);
end;

procedure SkipWs(const S: string; var P: Integer);
begin
  while (P <= Length(S)) and (S[P] in [' ', #9, #10, #13]) do
      Inc(P);
end;

procedure SkipTrivia(const S: string; var P: Integer);
{ Skips whitespace, line comments, brace comments, star-paren comments and
  quoted strings. Keeps the scanners from mistaking a comment or a literal
  for a generic declaration or a specialize expression. }
var
  L: Integer;
begin
  L := Length(S);
  while P <= L do
    begin
      if S[P] in [' ', #9, #10, #13] then
          Inc(P)
      else if (S[P] = '/') and (P < L) and (S[P + 1] = '/') then
        begin
          Inc(P, 2);
          while (P <= L) and not (S[P] in [#10, #13]) do
              Inc(P);
        end
      else if S[P] = '{' then
        begin
          Inc(P);
          while (P <= L) and (S[P] <> '}') do
              Inc(P);
          if P <= L then
              Inc(P);
        end
      else if (S[P] = '(') and (P < L) and (S[P + 1] = '*') then
        begin
          Inc(P, 2);
          while (P < L) and not ((S[P] = '*') and (S[P + 1] = ')')) do
              Inc(P);
          Inc(P, 2);
        end
      else if S[P] = '''' then
        begin
          Inc(P);
          while P <= L do
            begin
              if S[P] = '''' then
                begin
                  if (P < L) and (S[P + 1] = '''') then
                      Inc(P, 2)
                  else
                    begin
                      Inc(P);
                      Break;
                    end;
                end
              else
                  Inc(P);
            end;
        end
      else
          Break;
    end;
end;

function ReadWord(const S: string; var P: Integer): string;
var
  Start: Integer;
begin
  SkipTrivia(S, P);
  Start := P;
  while (P <= Length(S)) and IsIdentChar(S[P]) do
      Inc(P);
  if P > Start then
      Result := Copy(S, Start, P - Start)
  else
      Result := '';
end;

function LowerWord(const W: string): string;
begin
  Result := LowerCase(W);
end;

function FindMatchingAngle(const S: string; P: Integer): Integer;
var
  Depth: Integer;
begin
  Result := 0;
  if (P > Length(S)) or (S[P] <> '<') then
      Exit;
  Depth := 0;
  while P <= Length(S) do
    begin
      if S[P] = '<' then
          Inc(Depth)
      else if S[P] = '>' then
        begin
          Dec(Depth);
          if Depth = 0 then
            begin
              Result := P;
              Exit;
            end;
        end;
      Inc(P);
    end;
end;

function SplitArgs(const S: string): TStringList;
var
  P, Start, Depth: Integer;
begin
  Result := TStringList.Create;
  Depth := 0;
  Start := 1;
  P := 1;
  while P <= Length(S) do
    begin
      if S[P] = '<' then
          Inc(Depth)
      else if S[P] = '>' then
          Dec(Depth)
      else if (S[P] = ',') and (Depth = 0) then
        begin
          Result.Add(Trim(Copy(S, Start, P - Start)));
          Start := P + 1;
        end;
      Inc(P);
    end;
  Result.Add(Trim(Copy(S, Start, Length(S) - Start + 1)));
end;

procedure FillParamNames(const Raw: TStringList; Names: TStringList);
var
  I, P: Integer;
  Item, N: string;
begin
  Names.Clear;
  for I := 0 to Raw.Count - 1 do
    begin
      Item := Trim(Raw[I]);
      P := Pos(':', Item);
      if P > 0 then
          N := Trim(Copy(Item, 1, P - 1))
      else
          N := Item;
      if N = '' then
          N := Item;
      Names.Add(N);
    end;
end;

function ReplaceWord(const S, OldWord, NewWord: string): string;
var
  I, L: Integer;
  OutS: string;
  BeforeOk, AfterOk: Boolean;
begin
  OutS := '';
  I := 1;
  L := Length(S);
  while I <= L do
    begin
      if (I + Length(OldWord) - 1 <= L) and
         (Copy(S, I, Length(OldWord)) = OldWord) then
        begin
          BeforeOk := (I = 1) or (not IsIdentChar(S[I - 1]));
          if I + Length(OldWord) <= L then
              AfterOk := not IsIdentChar(S[I + Length(OldWord)])
          else
              AfterOk := True;
          if BeforeOk and AfterOk then
            begin
              OutS := OutS + NewWord;
              I := I + Length(OldWord);
              Continue;
            end;
        end;
      OutS := OutS + S[I];
      Inc(I);
    end;
  Result := OutS;
end;

function FindTemplateEnd(const S: string; BodyStart: Integer): Integer;
var
  P, Depth: Integer;
  W: string;
begin
  Result := 0;
  P := BodyStart;
  Depth := 0;
  while P <= Length(S) do
    begin
      W := ReadWord(S, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      W := LowerWord(W);
      if (W = 'record') or (W = 'class') or (W = 'object') or
         (W = 'interface') then
          Inc(Depth)
      else if W = 'end' then
        begin
          Dec(Depth);
          if Depth = 0 then
            begin
              SkipTrivia(S, P);
              if (P <= Length(S)) and (S[P] = ';') then
                  Inc(P);
              Result := P;
              Exit;
            end;
        end;
    end;
end;

procedure CollectTemplates(const S: string; Templates: TList);
var
  P, NameP, AngleEnd, EqPos, BodyStart, TemplateStart, TemplateEnd, SemiPos: Integer;
  Name, W, Body: string;
  GT: TGenTemplate;
  ArgList: TStringList;
begin
  P := 1;
  while P <= Length(S) do
    begin
      W := ReadWord(S, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      TemplateStart := P - Length(W);
      if LowerWord(W) = 'generic' then
        begin
          NameP := P;
          Name := ReadWord(S, NameP);
        end
      else
        begin
          { Delphi-style declaration: TBox<T> = record, with no generic
            keyword. Any identifier followed by <...> = record is a template. }
          Name := W;
          NameP := P;
        end;
      if Name = '' then
          Continue;
      SkipWs(S, NameP);
      if (NameP > Length(S)) or (S[NameP] <> '<') then
          Continue;
      AngleEnd := FindMatchingAngle(S, NameP);
      if AngleEnd = 0 then
          Continue;
      EqPos := AngleEnd + 1;
      while (EqPos <= Length(S)) and (S[EqPos] in [' ', #9, #10, #13]) do
          Inc(EqPos);
      if (EqPos > Length(S)) or (S[EqPos] <> '=') then
          Continue;
      Inc(EqPos);
      BodyStart := EqPos;
      SkipWs(S, BodyStart);
      W := LowerWord(ReadWord(S, BodyStart));
      if (W <> 'record') and (W <> 'class') and (W <> 'object') and
         (W <> 'interface') then
          Continue;
      BodyStart := BodyStart - Length(W);
      while (BodyStart > 1) and (S[BodyStart - 1] in [' ', #9, #10, #13]) do
          Dec(BodyStart);
      TemplateEnd := FindTemplateEnd(S, BodyStart);
      if TemplateEnd = 0 then
          Continue;
      Body := Copy(S, BodyStart, TemplateEnd - BodyStart);
      SemiPos := TemplateEnd;
      while (SemiPos > BodyStart) and (S[SemiPos - 1] in [' ', #9, #10, #13, ';']) do
          Dec(SemiPos);
      Body := Trim(Copy(S, BodyStart, SemiPos - BodyStart));
      GT := TGenTemplate.Create;
      GT.Name := Name;
      ArgList := SplitArgs(Copy(S, NameP + 1, AngleEnd - NameP - 1));
      try
        for SemiPos := 0 to ArgList.Count - 1 do
            GT.Params.Add(Trim(ArgList[SemiPos]));
      finally
        ArgList.Free;
      end;
      FillParamNames(GT.Params, GT.ParamNames);
      GT.Body := Body;
      GT.StartPos := TemplateStart;
      GT.EndPos := TemplateEnd;
      Templates.Add(GT);
      P := TemplateEnd;
    end;
end;

function FindTemplate(Templates: TList; const AName: string): TGenTemplate;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to Templates.Count - 1 do
      if SameText(TGenTemplate(Templates[I]).Name, AName) then
        begin
          Result := TGenTemplate(Templates[I]);
          Exit;
        end;
end;

function MangledFor(T: TGenTemplate; Args: TStringList): string; forward;

function BuildConcrete(T: TGenTemplate; Args: TStringList): string;
var
  I, J, K, P, NameP, AngleEnd, Start: Integer;
  Mangled, Body, Arg, W, ArgsText: string;
  Inner: TGenTemplate;
  InnerArgs: TStringList;
  InnerMangled: string;
begin
  Mangled := T.Name + '__';
  for I := 0 to Args.Count - 1 do
    begin
      Arg := Trim(Args[I]);
      for J := 1 to Length(Arg) do
          if not IsIdentChar(Arg[J]) then
              Arg[J] := '_';
      if I > 0 then
          Mangled := Mangled + '__';
      Mangled := Mangled + Arg;
    end;
  if (GBuilding <> nil) and (GBuilding.IndexOf(Mangled) >= 0) then
    begin
      Result := Mangled;
      Exit;
    end;
  if GBuilding = nil then
      GBuilding := TStringList.Create;
  GBuilding.Add(Mangled);
  try
    Body := T.Body;
    for I := 0 to T.ParamNames.Count - 1 do
        if I < Args.Count then
            Body := ReplaceWord(Body, T.ParamNames[I], Trim(Args[I]));
    { Expand nested template references such as TBox<TBox<Integer>>. The
      outer replacement can expose an inner reference that was hidden behind
      a type parameter. Build that concrete type too and rewrite the field. }
    if GCurrentTemplates <> nil then
      begin
        P := 1;
        while P <= Length(Body) do
          begin
            W := ReadWord(Body, P);
            if W = '' then
              begin
                Inc(P);
                Continue;
              end;
            Inner := FindTemplate(GCurrentTemplates, W);
            if Inner = nil then
                Continue;
            NameP := P;
            SkipWs(Body, NameP);
            if (NameP > Length(Body)) or (Body[NameP] <> '<') then
                Continue;
            AngleEnd := FindMatchingAngle(Body, NameP);
            if AngleEnd = 0 then
                Continue;
            ArgsText := Copy(Body, NameP + 1, AngleEnd - NameP - 1);
            InnerArgs := SplitArgs(ArgsText);
            try
              if InnerArgs.Count <> Inner.Params.Count then
                  Continue;
              InnerMangled := MangledFor(Inner, InnerArgs);
              BuildConcrete(Inner, InnerArgs);
              Start := P - Length(W);
              Body := Copy(Body, 1, Start - 1) + InnerMangled +
                Copy(Body, AngleEnd + 1, Length(Body) - AngleEnd);
              P := Start + Length(InnerMangled);
            finally
              InnerArgs.Free;
            end;
          end;
      end;
    Result := Mangled + ' = ' + Body + ';';
  finally
    GBuilding.Delete(GBuilding.Count - 1);
  end;
  J := 0;
  while J < T.Concretes.Count do
    begin
      K := Pos(#1, T.Concretes[J]);
      if (K > 1) and SameText(Copy(T.Concretes[J], 1, K - 1), Mangled) then
          Exit;
      Inc(J);
    end;
  T.Concretes.Add(Mangled + #1 + Result);
  T.ConcreteArgs.Add(Mangled + #1 + Args.DelimitedText);
end;

procedure AddEdit(Edits: TList; AStart, AEnd: Integer; const AText: string);
var
  E: PTGenEdit;
begin
  New(E);
  E^.StartPos := AStart;
  E^.EndPos := AEnd;
  E^.Text := AText;
  Edits.Add(E);
end;

function BuildMethodConcrete(M: TGenMethod; Args: TStringList): string;
{ Clone one generic class method implementation for a concrete class. The
  class prefix before the dot is replaced wholesale, then type parameters are
  substituted in the signature and body. }
var
  I, NamePos, DotPos: Integer;
begin
  Result := '';
  NamePos := Pos(M.Template.Name, M.Body);
  DotPos := Pos('.', M.Body);
  if (NamePos = 0) or (DotPos = 0) then
      Exit;
  Result := Copy(M.Body, 1, NamePos - 1) + MangledFor(M.Template, Args) +
    Copy(M.Body, DotPos, Length(M.Body) - DotPos + 1);
  if LowerCase(Copy(Result, 1, 8)) = 'generic ' then
      Delete(Result, 1, 8);
  for I := 0 to M.Template.ParamNames.Count - 1 do
      if I < Args.Count then
          Result := ReplaceWord(Result, M.Template.ParamNames[I],
            Trim(Args[I]));
end;

function MangledFor(T: TGenTemplate; Args: TStringList): string;
var
  I, J: Integer;
  Arg: string;
begin
  Result := T.Name + '__';
  for I := 0 to Args.Count - 1 do
    begin
      Arg := Trim(Args[I]);
      for J := 1 to Length(Arg) do
          if not IsIdentChar(Arg[J]) then
              Arg[J] := '_';
      if I > 0 then
          Result := Result + '__';
      Result := Result + Arg;
    end;
end;

function EditStart(Edits: TList; Index: Integer): Integer;
begin
  Result := TGenEdit(Edits[Index]^).StartPos;
end;

function EditEnd(Edits: TList; Index: Integer): Integer;
begin
  Result := TGenEdit(Edits[Index]^).EndPos;
end;

function EditText(Edits: TList; Index: Integer): string;
begin
  Result := TGenEdit(Edits[Index]^).Text;
end;

function PreviousWord(const S: string; P: Integer): string;
{ Returns the identifier immediately before P, skipping whitespace. Used to
  tell a Delphi-style TBox<Integer> use from the FPC-style
  specialize TBox<Integer> form already handled by the first pass. }
var
  E: Integer;
begin
  E := P - 1;
  while (E >= 1) and (S[E] in [' ', #9, #10, #13]) do
      Dec(E);
  P := E;
  while (E >= 1) and IsIdentChar(S[E]) do
      Dec(E);
  if P > E then
      Result := Copy(S, E + 1, P - E)
  else
      Result := '';
end;

function InsideTemplate(const Templates: TList; Pos: Integer): Boolean;
var
  I: Integer;
  T: TGenTemplate;
begin
  Result := False;
  for I := 0 to Templates.Count - 1 do
    begin
      T := TGenTemplate(Templates[I]);
      if (Pos >= T.StartPos) and (Pos < T.EndPos) then
        begin
          Result := True;
          Exit;
        end;
    end;
end;

function FindRoutineBodyEnd(const S: string; BodyStart: Integer): Integer;
var
  P, Depth: Integer;
  W: string;
begin
  Result := 0;
  P := BodyStart;
  Depth := 0;
  while P <= Length(S) do
    begin
      W := LowerWord(ReadWord(S, P));
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      if (W = 'begin') or (W = 'case') or (W = 'try') or (W = 'asm') or
         (W = 'record') or (W = 'class') or (W = 'object') then
          Inc(Depth)
      else if W = 'end' then
        begin
          Dec(Depth);
          if Depth = 0 then
            begin
              SkipTrivia(S, P);
              if (P <= Length(S)) and (S[P] = ';') then
                  Inc(P);
              Result := P;
              Exit;
            end;
        end;
    end;
end;

function CountHeaderParams(const Header: string): Integer;
{ Counts the declared routine parameters, not the generic type parameters.
  A,B: T and A: T; B: T both count as two. Bracketed array ranges are skipped
  so their commas do not inflate the count. }
var
  P, I, Depth, Brackets: Integer;
begin
  Result := 0;
  P := Pos('(', Header);
  if P = 0 then
      Exit;
  Depth := 0;
  Brackets := 0;
  Result := 1;
  for I := P to Length(Header) do
    begin
      if Header[I] = '(' then
          Inc(Depth)
      else if Header[I] = ')' then
        begin
          Dec(Depth);
          if Depth = 0 then
              Exit;
        end
      else if Header[I] = '[' then
          Inc(Brackets)
      else if Header[I] = ']' then
          Dec(Brackets)
      else if (Depth = 1) and (Brackets = 0) and
              ((Header[I] = ',') or (Header[I] = ';')) then
          Inc(Result);
    end;
end;

procedure CollectRoutines(const S: string; Routines: TList);
var
  P, WordStart, PrevStart, NameP, AngleEnd, HeaderEnd, BodyStart, BodyBegin, BodyEnd: Integer;
  W, PrevWord, Name, BodyWord: string;
  R: TGenRoutine;
  Header: string;
  I: Integer;
  ArgList: TStringList;
begin
  P := 1;
  PrevWord := '';
  PrevStart := 0;
  while P <= Length(S) do
    begin
      W := ReadWord(S, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      WordStart := P - Length(W);
      if (LowerWord(W) <> 'function') and (LowerWord(W) <> 'procedure') then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      NameP := P;
      Name := ReadWord(S, NameP);
      if Name = '' then
          Continue;
      SkipWs(S, NameP);
      if (NameP > Length(S)) or (S[NameP] <> '<') then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      AngleEnd := FindMatchingAngle(S, NameP);
      if AngleEnd = 0 then
          Continue;
      { TBox<T>.Method is a generic class method, not a standalone routine. }
      HeaderEnd := AngleEnd + 1;
      SkipWs(S, HeaderEnd);
      if (HeaderEnd <= Length(S)) and (S[HeaderEnd] = '.') then
          Continue;
      { Find the semicolon that closes the routine header. Parenthesized
        parameter lists are skipped as a unit, so their separators cannot end
        the header early. }
      HeaderEnd := 0;
      P := AngleEnd + 1;
      while P <= Length(S) do
        begin
          if S[P] = '''' then
            begin
              Inc(P);
              while (P <= Length(S)) and (S[P] <> '''') do
                  Inc(P);
              if P <= Length(S) then
                  Inc(P);
            end
          else if S[P] = '(' then
            begin
              Inc(P);
              while (P <= Length(S)) and (S[P] <> ')') do
                begin
                  if S[P] = '''' then
                    begin
                      Inc(P);
                      while (P <= Length(S)) and (S[P] <> '''') do
                          Inc(P);
                    end;
                  Inc(P);
                end;
              if P <= Length(S) then
                  Inc(P);
            end
          else if S[P] = ';' then
            begin
              HeaderEnd := P;
              Break;
            end
          else
              Inc(P);
        end;
      if HeaderEnd = 0 then
          Continue;
      Header := Copy(S, WordStart, HeaderEnd - WordStart + 1);
      BodyStart := HeaderEnd + 1;
      SkipTrivia(S, BodyStart);
      BodyEnd := 0;
      BodyWord := LowerWord(ReadWord(S, BodyStart));
      if (BodyWord = 'begin') or (BodyWord = 'var') or (BodyWord = 'const') or
         (BodyWord = 'type') or (BodyWord = 'label') then
        begin
          { Keep local declarations in the clone, but start depth counting at
            the first begin keyword. }
          BodyStart := BodyStart - Length(BodyWord);
          BodyBegin := BodyStart;
          while BodyBegin <= Length(S) do
            begin
              BodyWord := LowerWord(ReadWord(S, BodyBegin));
              if BodyWord = '' then
                begin
                  Inc(BodyBegin);
                  Continue;
                end;
              if BodyWord = 'begin' then
                begin
                  BodyBegin := BodyBegin - Length('begin');
                  Break;
                end;
            end;
          if BodyBegin > Length(S) then
              Continue;
          BodyEnd := FindRoutineBodyEnd(S, BodyBegin);
        end;
      R := TGenRoutine.Create;
      R.Name := Name;
      ArgList := SplitArgs(Copy(S, NameP + 1, AngleEnd - NameP - 1));
      try
        for I := 0 to ArgList.Count - 1 do
            R.Params.Add(Trim(ArgList[I]));
      finally
        ArgList.Free;
      end;
      FillParamNames(R.Params, R.ParamNames);
      R.Header := Header;
      R.ArgCount := CountHeaderParams(Header);
      R.HasBody := BodyEnd > 0;
      if R.HasBody then
          R.Body := Copy(S, BodyStart, BodyEnd - BodyStart);
      if LowerWord(PrevWord) = 'generic' then
          R.StartPos := PrevStart
      else
          R.StartPos := WordStart;
      if R.HasBody then
          R.EndPos := BodyEnd
      else
          R.EndPos := HeaderEnd + 1;
      Routines.Add(R);
      P := R.EndPos;
      PrevWord := '';
      PrevStart := 0;
    end;
end;
procedure CollectMethods(const S: string; Templates: TList; Methods: TList);
{ Collects external implementations of generic class methods:
    generic procedure TBox<T>.SetValue(A: T);
    procedure TBox<T>.SetValue(A: T);
  The concrete type body only carries the declaration; these bodies must be
  cloned per specialization with the class prefix rewritten. }
var
  P, WordStart, PrevStart, NameP, NameEnd, AngleEnd, DotP, HeaderEnd,
  BodyStart, BodyBegin, BodyEnd: Integer;
  W, PrevWord, Name, BodyWord: string;
  T: TGenTemplate;
  M: TGenMethod;
  AArgs: TStringList;
  Clause: Boolean;
  I: Integer;
begin
  P := 1;
  PrevWord := '';
  PrevStart := 0;
  while P <= Length(S) do
    begin
      W := ReadWord(S, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      WordStart := P - Length(W);
      if not ((LowerWord(W) = 'function') or (LowerWord(W) = 'procedure') or
        (LowerWord(W) = 'constructor') or (LowerWord(W) = 'destructor')) then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      NameP := P;
      Name := ReadWord(S, NameP);
      T := FindTemplate(Templates, Name);
      if T = nil then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      SkipWs(S, NameP);
      NameEnd := NameP;
      AngleEnd := 0;
      if (NameP <= Length(S)) and (S[NameP] = '<') then
        begin
          AngleEnd := FindMatchingAngle(S, NameP);
          if AngleEnd = 0 then
              Continue;
          NameEnd := AngleEnd + 1;
          Clause := False;
          AArgs := SplitArgs(Copy(S, NameP + 1, AngleEnd - NameP - 1));
          try
            if AArgs.Count = T.ParamNames.Count then
              begin
                Clause := True;
                for I := 0 to AArgs.Count - 1 do
                    if not SameText(Trim(AArgs[I]), T.ParamNames[I]) then
                      begin
                        Clause := False;
                        Break;
                      end;
              end;
          finally
            AArgs.Free;
          end;
          if not Clause then
            begin
              PrevWord := W;
              PrevStart := WordStart;
              Continue;
            end;
          SkipWs(S, NameEnd);
        end
      else
          NameEnd := NameP;
      DotP := NameEnd;
      if (DotP > Length(S)) or (S[DotP] <> '.') then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      HeaderEnd := DotP + 1;
      while HeaderEnd <= Length(S) do
        begin
          if S[HeaderEnd] = '''' then
            begin
              Inc(HeaderEnd);
              while (HeaderEnd <= Length(S)) and (S[HeaderEnd] <> '''') do
                  Inc(HeaderEnd);
              if HeaderEnd <= Length(S) then
                  Inc(HeaderEnd);
            end
          else if S[HeaderEnd] = '(' then
            begin
              Inc(HeaderEnd);
              while (HeaderEnd <= Length(S)) and (S[HeaderEnd] <> ')') do
                begin
                  if S[HeaderEnd] = '''' then
                    begin
                      Inc(HeaderEnd);
                      while (HeaderEnd <= Length(S)) and (S[HeaderEnd] <> '''') do
                          Inc(HeaderEnd);
                    end;
                  Inc(HeaderEnd);
                end;
              if HeaderEnd <= Length(S) then
                  Inc(HeaderEnd);
            end
          else if S[HeaderEnd] = ';' then
              Break
          else
              Inc(HeaderEnd);
        end;
      if HeaderEnd > Length(S) then
          Continue;
      BodyStart := HeaderEnd + 1;
      SkipTrivia(S, BodyStart);
      BodyWord := LowerWord(ReadWord(S, BodyStart));
      if not ((BodyWord = 'begin') or (BodyWord = 'var') or
        (BodyWord = 'const') or (BodyWord = 'type') or
        (BodyWord = 'label')) then
        begin
          PrevWord := W;
          PrevStart := WordStart;
          Continue;
        end;
      BodyStart := BodyStart - Length(BodyWord);
      BodyBegin := BodyStart;
      while BodyBegin <= Length(S) do
        begin
          BodyWord := LowerWord(ReadWord(S, BodyBegin));
          if BodyWord = '' then
            begin
              Inc(BodyBegin);
              Continue;
            end;
          if BodyWord = 'begin' then
            begin
              BodyBegin := BodyBegin - Length('begin');
              Break;
            end;
        end;
      if BodyBegin > Length(S) then
          Continue;
      BodyEnd := FindRoutineBodyEnd(S, BodyBegin);
      if BodyEnd = 0 then
          Continue;
      M := TGenMethod.Create;
      M.Template := T;
      M.StartPos := WordStart;
      if LowerWord(PrevWord) = 'class' then
          M.StartPos := PrevStart;
      if LowerWord(PrevWord) = 'generic' then
          M.StartPos := PrevStart;
      M.Header := Copy(S, M.StartPos, HeaderEnd - M.StartPos + 1);
      M.Body := Copy(S, M.StartPos, BodyEnd - M.StartPos);
      M.EndPos := BodyEnd;
      Methods.Add(M);
      P := BodyEnd;
      PrevWord := '';
      PrevStart := 0;
    end;
end;

procedure GenericsReset;
var
  I: Integer;
begin
  if GRoutines <> nil then
    begin
      for I := 0 to GRoutines.Count - 1 do
          TGenRoutine(GRoutines[I]).Free;
      GRoutines.Free;
      GRoutines := nil;
    end;
end;

procedure RegisterGenericRoutines(const Source: string);
var
  Temp: TList;
  I, J: Integer;
  R, G: TGenRoutine;
  Found: Boolean;
begin
  Temp := TList.Create;
  try
    CollectRoutines(Source, Temp);
    if GRoutines = nil then
        GRoutines := TList.Create;
    for I := 0 to Temp.Count - 1 do
      begin
        R := TGenRoutine(Temp[I]);
        Found := False;
        for J := 0 to GRoutines.Count - 1 do
          begin
            G := TGenRoutine(GRoutines[J]);
            if SameText(G.Name, R.Name) and (G.ArgCount = R.ArgCount) and
               (G.HasBody = R.HasBody) and SameText(G.Header, R.Header) then
              begin
                Found := True;
                Break;
              end;
          end;
        if Found then
            R.Free
        else
            GRoutines.Add(R);
      end;
    Temp.Clear;
  finally
    Temp.Free;
  end;
end;

procedure GenExtractUsesNames(const S: string; Names: TStringList);
{ Collect unit names from uses clauses without a full parser. Comments and
  string literals are skipped so a commented-out uses clause is ignored. }
var
  I, J, L: Integer;
  W, N: string;
  Ch: Char;

  procedure SkipLine;
  begin
    while (I <= L) and (S[I] <> #10) do
        Inc(I);
  end;

begin
  L := Length(S);
  I := 1;
  while I <= L do
    begin
      Ch := S[I];
      if Ch = '''' then
        begin
          Inc(I);
          while (I <= L) and (S[I] <> '''') do
              Inc(I);
          Inc(I);
          Continue;
        end;
      if (Ch = '/') and (I < L) and (S[I + 1] = '/') then
        begin
          SkipLine;
          Continue;
        end;
      if Ch = '{' then
        begin
          while (I <= L) and (S[I] <> '}') do
              Inc(I);
          Inc(I);
          Continue;
        end;
      if (Ch = '(') and (I < L) and (S[I + 1] = '*') then
        begin
          Inc(I, 2);
          while (I < L) and not ((S[I] = '*') and (S[I + 1] = ')')) do
              Inc(I);
          Inc(I, 2);
          Continue;
        end;
      if Ch in ['A'..'Z', 'a'..'z', '_'] then
        begin
          J := I;
          while (J <= L) and (S[J] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(J);
          W := LowerCase(Copy(S, I, J - I));
          I := J;
          if W <> 'uses' then
              Continue;
          while I <= L do
            begin
              while (I <= L) and (S[I] in [' ', #9, #10, #13]) do
                  Inc(I);
              if (I > L) or (S[I] = ';') then
                begin
                  if I <= L then
                      Inc(I);
                  Break;
                end;
              N := '';
              while (I <= L) and (S[I] in ['A'..'Z', 'a'..'z', '0'..'9',
                '_', '.']) do
                begin
                  N := N + S[I];
                  Inc(I);
                end;
              if N <> '' then
                  Names.Add(N);
              while (I <= L) and (S[I] in [' ', #9, #10, #13]) do
                  Inc(I);
              if (I <= L) and (S[I] = ',') then
                  Inc(I)
              else if (I <= L) and (S[I] = ';') then
                begin
                  Inc(I);
                  Break;
                end
              else
                  Break;
            end;
          Continue;
        end;
      Inc(I);
    end;
end;

function GenReadText(const AFile: string): string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(AFile);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure PreloadGenericRoutines(const Source: string; Resolve: TGenUnitResolve);
var
  Seen: TStringList;

  procedure ScanText(const S: string);
  var
    Names: TStringList;
    I: Integer;
    Path, UnitSrc: string;
  begin
    RegisterGenericRoutines(S);
    Names := TStringList.Create;
    try
      GenExtractUsesNames(S, Names);
      for I := 0 to Names.Count - 1 do
        begin
          if not Resolve(Names[I], Path) then
              Continue;
          if not FileExists(Path) then
              Continue;
          if Seen.IndexOf(Path) >= 0 then
              Continue;
          Seen.Add(Path);
          UnitSrc := GenReadText(Path);
          ScanText(UnitSrc);
        end;
    finally
      Names.Free;
    end;
  end;

begin
  Seen := TStringList.Create;
  try
    ScanText(Source);
  finally
    Seen.Free;
  end;
end;

function FindRoutine(Routines: TList; const AName: string): TGenRoutine;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to Routines.Count - 1 do
      if SameText(TGenRoutine(Routines[I]).Name, AName) then
        begin
          Result := TGenRoutine(Routines[I]);
          Exit;
        end;
end;

function FindRoutineArity(Routines: TList; const AName: string;
  ArgCount: Integer): TGenRoutine;
var
  I: Integer;
  R: TGenRoutine;
begin
  Result := nil;
  for I := 0 to Routines.Count - 1 do
    begin
      R := TGenRoutine(Routines[I]);
      if SameText(R.Name, AName) and (R.ArgCount = ArgCount) then
        begin
          Result := R;
          Exit;
        end;
    end;
  if GRoutines <> nil then
    for I := 0 to GRoutines.Count - 1 do
      begin
        R := TGenRoutine(GRoutines[I]);
        if SameText(R.Name, AName) and (R.ArgCount = ArgCount) then
          begin
            Result := R;
            Exit;
          end;
      end;
end;

function ReplaceGenericHeader(const Text, AName, Mangled: string): string;
var
  P, NameStart, AngleEnd: Integer;
  W: string;
begin
  Result := Text;
  P := 1;
  while P <= Length(Text) do
    begin
      W := ReadWord(Text, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      NameStart := P - Length(W);
      if not SameText(W, AName) then
          Continue;
      if (NameStart > 1) and IsIdentChar(Text[NameStart - 1]) then
          Continue;
      SkipWs(Text, P);
      if (P > Length(Text)) or (Text[P] <> '<') then
          Continue;
      AngleEnd := FindMatchingAngle(Text, P);
      if AngleEnd = 0 then
          Continue;
      Result := Copy(Text, 1, NameStart - 1) + Mangled +
        Copy(Text, AngleEnd + 1, Length(Text) - AngleEnd);
      Exit;
    end;
end;

function ReplaceGenericRefs(const Text, AName, Mangled: string): string;
var
  P, Last, NameStart, AngleEnd: Integer;
  OutText, W: string;
begin
  OutText := '';
  Last := 1;
  P := 1;
  while P <= Length(Text) do
    begin
      W := ReadWord(Text, P);
      if W = '' then
        begin
          Inc(P);
          Continue;
        end;
      NameStart := P - Length(W);
      if not SameText(W, AName) then
          Continue;
      if (NameStart > 1) and IsIdentChar(Text[NameStart - 1]) then
          Continue;
      SkipWs(Text, P);
      if (P > Length(Text)) or (Text[P] <> '<') then
          Continue;
      AngleEnd := FindMatchingAngle(Text, P);
      if AngleEnd = 0 then
          Continue;
      OutText := OutText + Copy(Text, Last, NameStart - Last) + Mangled;
      Last := AngleEnd + 1;
      P := Last;
    end;
  Result := OutText + Copy(Text, Last, Length(Text) - Last + 1);
end;
function BuildRoutineConcrete(R: TGenRoutine; Args: TStringList): string;
var
  I, K: Integer;
  Mangled, H, B: string;
begin
  Mangled := R.Name + '__' + IntToStr(R.ArgCount) + '__';
  for I := 0 to Args.Count - 1 do
    begin
      if I > 0 then
          Mangled := Mangled + '__';
      Mangled := Mangled + Trim(Args[I]);
    end;
  H := ReplaceGenericHeader(R.Header, R.Name, Mangled);
  B := ReplaceGenericRefs(R.Body, R.Name, Mangled);
  for I := 0 to R.ParamNames.Count - 1 do
      if I < Args.Count then
        begin
          H := ReplaceWord(H, R.ParamNames[I], Trim(Args[I]));
          B := ReplaceWord(B, R.ParamNames[I], Trim(Args[I]));
        end;
  if R.HasBody then
      Result := H + #10 + B
  else
      Result := H;
  I := 0;
  while I < R.Concretes.Count do
    begin
      K := Pos(#1, R.Concretes[I]);
      if (K > 1) and SameText(Copy(R.Concretes[I], 1, K - 1), Mangled) then
          Exit;
      Inc(I);
    end;
  R.Concretes.Add(Mangled + #1 + Result);
end;

function MangledRoutine(R: TGenRoutine; Args: TStringList): string;
var
  I, J: Integer;
  Arg: string;
begin
  Result := R.Name + '__' + IntToStr(R.ArgCount) + '__';
  for I := 0 to Args.Count - 1 do
    begin
      Arg := Trim(Args[I]);
      for J := 1 to Length(Arg) do
          if not IsIdentChar(Arg[J]) then
              Arg[J] := '_';
      if I > 0 then
          Result := Result + '__';
      Result := Result + Arg;
    end;
end;

function CountCallArgs(const S: string; P: Integer): Integer;
{ Counts actual call arguments after the closing angle bracket. Used only for
  selecting a generic routine overload; nested parentheses are respected. }
var
  Depth: Integer;
begin
  Result := 0;
  while (P <= Length(S)) and (S[P] in [' ', #9, #10, #13]) do
      Inc(P);
  if (P > Length(S)) or (S[P] <> '(') then
      Exit;
  Inc(P);
  Depth := 1;
  Result := 1;
  while (P <= Length(S)) and (Depth > 0) do
    begin
      if S[P] = '(' then
          Inc(Depth)
      else if S[P] = ')' then
        begin
          Dec(Depth);
          if Depth = 0 then
              Exit;
        end
      else if (Depth = 1) and (S[P] = ',') then
          Inc(Result);
      Inc(P);
    end;
end;

procedure BuildRoutineFamily(Routines: TList; const Name: string;
  ArgCount: Integer; Args: TStringList; Extra: TStringList);
{ A generic routine can appear twice: an interface header and a separate
  implementation body. Both must receive the same concrete specialization.
  Routines registered from another unit are emitted into Extra so the caller
  source gets a local concrete copy. }
var
  I: Integer;
  R: TGenRoutine;
  Text, Mangled: string;
  LocalFound, HasBodyEntry: Boolean;

  procedure AddExtraOnce(const AMangled, AText: string);
  var
    J, P: Integer;
  begin
    for J := 0 to Extra.Count - 1 do
      begin
        P := Pos(#1, Extra[J]);
        if (P > 0) and SameText(Copy(Extra[J], P + 1,
          Length(Extra[J]) - P), AText) then
            Exit;
      end;
    Extra.Add(AMangled + #1 + AText);
  end;

begin
  LocalFound := False;
  for I := 0 to Routines.Count - 1 do
    begin
      R := TGenRoutine(Routines[I]);
      if SameText(R.Name, Name) and (R.ArgCount = ArgCount) then
        begin
          BuildRoutineConcrete(R, Args);
          LocalFound := True;
        end;
    end;
  if LocalFound or (GRoutines = nil) then
      Exit;
  HasBodyEntry := False;
  for I := 0 to GRoutines.Count - 1 do
    begin
      R := TGenRoutine(GRoutines[I]);
      if SameText(R.Name, Name) and (R.ArgCount = ArgCount) and R.HasBody then
        begin
          HasBodyEntry := True;
          Break;
        end;
    end;
  for I := 0 to GRoutines.Count - 1 do
    begin
      R := TGenRoutine(GRoutines[I]);
      if SameText(R.Name, Name) and (R.ArgCount = ArgCount) then
        begin
          if HasBodyEntry and not R.HasBody then
              Continue;
          Mangled := MangledRoutine(R, Args);
          Text := BuildRoutineConcrete(R, Args);
          AddExtraOnce(Mangled, Text);
        end;
    end;
end;
function InsideRoutine(const Routines: TList; Pos: Integer): Boolean;
var
  I: Integer;
  R: TGenRoutine;
begin
  Result := False;
  for I := 0 to Routines.Count - 1 do
    begin
      R := TGenRoutine(Routines[I]);
      if (Pos >= R.StartPos) and (Pos < R.EndPos) then
        begin
          Result := True;
          Exit;
        end;
    end;
end;

function InsertRoutineText(const Source, Text: string): string;
{ External generic routines and generic method bodies are appended before the
  final end. Keeping them at the end guarantees that every class/record type
  they mention is already declared. }
var
  P, Last: Integer;
  Lower: string;
begin
  Result := Source;
  if Text = '' then
      Exit;
  Lower := LowerCase(Source);
  Last := 0;
  P := 1;
  while P <= Length(Lower) do
    begin
      P := Pos('end.', Lower, P);
      if P = 0 then
          Break;
      Last := P;
      P := P + 4;
    end;
  if Last > 0 then
      Result := Copy(Source, 1, Last - 1) + Text + #10 +
        Copy(Source, Last, Length(Source) - Last + 1);
end;

function ExpandGenerics(const Source: string): string;
var
  Templates: TList;
  Routines: TList;
  Methods: TList;
  Edits: TList;
  P, NameP, AngleEnd, EndPos, CallArgCount, I, J, K: Integer;
  W, Name, ArgsText, Text: string;
  T: TGenTemplate;
  R: TGenRoutine;
  M: TGenMethod;
  Args: TStringList;
  Extra: TStringList;
  E: PTGenEdit;
  Temp: Pointer;
  AllText, Decls, ExtraText: string;
begin
  Result := Source;
  Templates := TList.Create;
  Routines := TList.Create;
  Methods := TList.Create;
  Edits := TList.Create;
  Extra := TStringList.Create;
  GBuilding := TStringList.Create;
  GCurrentTemplates := Templates;
  try
    CollectTemplates(Source, Templates);
    CollectRoutines(Source, Routines);
    CollectMethods(Source, Templates, Methods);
    for I := Routines.Count - 1 downto 0 do
      if InsideTemplate(Templates, TGenRoutine(Routines[I]).StartPos) then
        begin
          TGenRoutine(Routines[I]).Free;
          Routines.Delete(I);
        end;
    if (Templates.Count = 0) and (Routines.Count = 0) and
       (Methods.Count = 0) and ((GRoutines = nil) or (GRoutines.Count = 0)) then
        Exit;

    { Pass 1: generate concretes and record template-removal edits. }
    for I := 0 to Templates.Count - 1 do
      begin
        T := TGenTemplate(Templates[I]);
        AddEdit(Edits, T.StartPos, T.EndPos, '');
      end;
    for I := 0 to Routines.Count - 1 do
      begin
        R := TGenRoutine(Routines[I]);
        AddEdit(Edits, R.StartPos, R.EndPos, '');
      end;
    for I := 0 to Methods.Count - 1 do
      begin
        M := TGenMethod(Methods[I]);
        AddEdit(Edits, M.StartPos, M.EndPos + 1, '');
      end;

    { Pass 2: rewrite every specialize expression. }
    P := 1;
    while P <= Length(Source) do
      begin
        W := ReadWord(Source, P);
        if W = '' then
          begin
            Inc(P);
            Continue;
          end;
        if LowerWord(W) <> 'specialize' then
            Continue;
        NameP := P;
        Name := ReadWord(Source, NameP);
        if Name = '' then
            Continue;
        SkipWs(Source, NameP);
        if (NameP > Length(Source)) or (Source[NameP] <> '<') then
            Continue;
        AngleEnd := FindMatchingAngle(Source, NameP);
        if AngleEnd = 0 then
            Continue;
        T := FindTemplate(Templates, Name);
        if T = nil then
            Continue;
        ArgsText := Copy(Source, NameP + 1, AngleEnd - NameP - 1);
        Args := SplitArgs(ArgsText);
        try
          if Args.Count <> T.Params.Count then
              Continue;
          BuildConcrete(T, Args);
          AddEdit(Edits, P - Length(W), AngleEnd + 1, MangledFor(T, Args));
          Inc(GExpandedCount);
        finally
          Args.Free;
        end;
        P := AngleEnd + 1;
      end;

    { Pass 3: Delphi-style bare specialization, TBox<Integer>, with no
      specialize keyword. Only known template names are touched, and the
      declaration header itself is excluded by InsideTemplate. }
    P := 1;
    while P <= Length(Source) do
      begin
        W := ReadWord(Source, P);
        if W = '' then
          begin
            Inc(P);
            Continue;
          end;
        T := FindTemplate(Templates, W);
        if T = nil then
            Continue;
        NameP := P;
        SkipWs(Source, NameP);
        if (NameP > Length(Source)) or (Source[NameP] <> '<') then
            Continue;
        AngleEnd := FindMatchingAngle(Source, NameP);
        if AngleEnd = 0 then
            Continue;
        K := AngleEnd + 1;
        SkipWs(Source, K);
        if (K <= Length(Source)) and (Source[K] = '.') then
          begin
            { A generic class method implementation header is handled by
              CollectMethods. A constructor call such as TBox<Integer>.Create
              must still be rewritten. }
            Name := LowerWord(PreviousWord(Source, P - Length(W)));
            if (Name = 'procedure') or (Name = 'function') or
               (Name = 'constructor') or (Name = 'destructor') then
                Continue;
          end;
        if InsideTemplate(Templates, P - Length(W)) then
            Continue;
        if LowerWord(PreviousWord(Source, P - Length(W))) = 'specialize' then
            Continue;
        ArgsText := Copy(Source, NameP + 1, AngleEnd - NameP - 1);
        Args := SplitArgs(ArgsText);
        try
          if Args.Count <> T.Params.Count then
              Continue;
          BuildConcrete(T, Args);
          AddEdit(Edits, P - Length(W), AngleEnd + 1, MangledFor(T, Args));
          Inc(GExpandedCount);
        finally
          Args.Free;
        end;
        P := AngleEnd + 1;
      end;

    { Pass 4: FPC-style generic routine calls,
      specialize Identity<Integer>(5). }
    P := 1;
    while P <= Length(Source) do
      begin
        W := ReadWord(Source, P);
        if W = '' then
          begin
            Inc(P);
            Continue;
          end;
        if LowerWord(W) <> 'specialize' then
            Continue;
        NameP := P;
        Name := ReadWord(Source, NameP);
        if Name = '' then
            Continue;
        SkipWs(Source, NameP);
        if (NameP > Length(Source)) or (Source[NameP] <> '<') then
            Continue;
        AngleEnd := FindMatchingAngle(Source, NameP);
        if AngleEnd = 0 then
            Continue;
        ArgsText := Copy(Source, NameP + 1, AngleEnd - NameP - 1);
        Args := SplitArgs(ArgsText);
        try
          CallArgCount := CountCallArgs(Source, AngleEnd + 1);
          R := FindRoutineArity(Routines, Name, CallArgCount);
          if R = nil then
              Continue;
          BuildRoutineFamily(Routines, R.Name, CallArgCount, Args, Extra);
          AddEdit(Edits, P - Length(W), AngleEnd + 1, MangledRoutine(R, Args));
          Inc(GExpandedCount);
        finally
          Args.Free;
        end;
        P := AngleEnd + 1;
      end;

    { Pass 5: Delphi-style bare generic routine calls,
      Identity<Integer>(5). }
    P := 1;
    while P <= Length(Source) do
      begin
        W := ReadWord(Source, P);
        if W = '' then
          begin
            Inc(P);
            Continue;
          end;
        NameP := P;
        SkipWs(Source, NameP);
        if (NameP > Length(Source)) or (Source[NameP] <> '<') then
            Continue;
        AngleEnd := FindMatchingAngle(Source, NameP);
        if AngleEnd = 0 then
            Continue;
        if InsideRoutine(Routines, P - Length(W)) then
            Continue;
        if LowerWord(PreviousWord(Source, P - Length(W))) = 'specialize' then
            Continue;
        ArgsText := Copy(Source, NameP + 1, AngleEnd - NameP - 1);
        Args := SplitArgs(ArgsText);
        try
          CallArgCount := CountCallArgs(Source, AngleEnd + 1);
          R := FindRoutineArity(Routines, W, CallArgCount);
          if R = nil then
              Continue;
          BuildRoutineFamily(Routines, R.Name, CallArgCount, Args, Extra);
          AddEdit(Edits, P - Length(W), AngleEnd + 1, MangledRoutine(R, Args));
          Inc(GExpandedCount);
        finally
          Args.Free;
        end;
        P := AngleEnd + 1;
      end;

    { Insert concrete declarations in front of the first template removal. }
    for I := 0 to Templates.Count - 1 do
      begin
        T := TGenTemplate(Templates[I]);
        Decls := '';
        for J := 0 to T.Concretes.Count - 1 do
          begin
            K := Pos(#1, T.Concretes[J]);
            if K > 0 then
                Decls := Decls + Copy(T.Concretes[J], K + 1,
                  Length(T.Concretes[J]) - K) + #10;
          end;
        if Decls <> '' then
          begin
            for J := 0 to Edits.Count - 1 do
              begin
                E := Edits[J];
                if (E^.StartPos = T.StartPos) and (E^.EndPos = T.EndPos) then
                  begin
                    E^.Text := Decls;
                    Break;
                  end;
              end;
          end;
      end;

    { Replace routine template blocks with their concrete routines. }
    for I := 0 to Routines.Count - 1 do
      begin
        R := TGenRoutine(Routines[I]);
        Decls := '';
        for J := 0 to R.Concretes.Count - 1 do
          begin
            K := Pos(#1, R.Concretes[J]);
            if K > 0 then
                Decls := Decls + Copy(R.Concretes[J], K + 1,
                  Length(R.Concretes[J]) - K) + #10;
          end;
        if Decls <> '' then
          begin
            for J := 0 to Edits.Count - 1 do
              begin
                E := Edits[J];
                if (E^.StartPos = R.StartPos) and (E^.EndPos = R.EndPos) then
                  begin
                    E^.Text := Decls;
                    Break;
                  end;
              end;
          end;
      end;

    { Clone generic class method bodies for every concrete specialization. }
    for I := 0 to Templates.Count - 1 do
      begin
        T := TGenTemplate(Templates[I]);
        for J := 0 to T.ConcreteArgs.Count - 1 do
          begin
            K := Pos(#1, T.ConcreteArgs[J]);
            if K = 0 then
                Continue;
            ArgsText := Copy(T.ConcreteArgs[J], K + 1,
              Length(T.ConcreteArgs[J]) - K);
            Args := SplitArgs(ArgsText);
            try
              for K := 0 to Methods.Count - 1 do
                begin
                  M := TGenMethod(Methods[K]);
                  if M.Template <> T then
                      Continue;
                  Text := BuildMethodConcrete(M, Args);
                  if Text = '' then
                      Continue;
                  { Deduplicate by generated body; the same concrete method can
                    be requested by several call sites. }
                  EndPos := 0;
                  for NameP := 0 to Extra.Count - 1 do
                    begin
                      P := Pos(#1, Extra[NameP]);
                      if (P > 0) and SameText(Copy(Extra[NameP], P + 1,
                        Length(Extra[NameP]) - P), Text) then
                        begin
                          EndPos := 1;
                          Break;
                        end;
                    end;
                  if EndPos = 0 then
                      Extra.Add(MangledFor(T, Args) + '|' + M.Header + #1 + Text);
                end;
            finally
              Args.Free;
            end;
          end;
      end;

    { Sort edits by position. A template removal and its concrete text share
      one edit, so no overlapping edits remain. }
    for I := 0 to Edits.Count - 2 do
        for J := 0 to Edits.Count - 2 - I do
          if EditStart(Edits, J) > EditStart(Edits, J + 1) then
            begin
              Temp := Edits[J];
              Edits[J] := Edits[J + 1];
              Edits[J + 1] := Temp;
            end;

    AllText := '';
    P := 1;
    for I := 0 to Edits.Count - 1 do
      begin
        { Skip an edit that starts before the cursor; template and specialize
          edits never overlap in valid input. }
        if EditStart(Edits, I) < P then
            Continue;
        AllText := AllText + Copy(Source, P, EditStart(Edits, I) - P);
        AllText := AllText + EditText(Edits, I);
        P := EditEnd(Edits, I);
      end;
    AllText := AllText + Copy(Source, P, Length(Source) - P + 1);
    ExtraText := '';
    for I := 0 to Extra.Count - 1 do
      begin
        K := Pos(#1, Extra[I]);
        if K > 0 then
            ExtraText := ExtraText + Copy(Extra[I], K + 1,
              Length(Extra[I]) - K) + #10;
      end;
    Result := InsertRoutineText(AllText, ExtraText);
  finally
    for I := 0 to Edits.Count - 1 do
        Dispose(PTGenEdit(Edits[I]));
    Extra.Free;
    Edits.Free;
    for I := 0 to Templates.Count - 1 do
        TGenTemplate(Templates[I]).Free;
    Templates.Free;
    GBuilding.Free;
    GBuilding := nil;
    GCurrentTemplates := nil;
    for I := 0 to Routines.Count - 1 do
        TGenRoutine(Routines[I]).Free;
    Routines.Free;
    for I := 0 to Methods.Count - 1 do
        TGenMethod(Methods[I]).Free;
    Methods.Free;
  end;
end;

end.























