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
unit Z.PascalScript.ShimGenBatch;

{ -----------------------------------------------------------------------------
  Unit: Z.PascalScript.ShimGenBatch
  Layer: ShimGen tool - batch interface generation
  Purpose:
    Reads a batch of host Pascal units (*.pas), matches every `uses`
    reference against the configured system library roots, then emits one
    auto-registering wrapper unit per source, an optional aggregate unit and a
    report.

  Why this unit exists beside Z.PascalScript.ShimGenCodeTool:
    The single-target facade answers "wrap this one class or unit". A batch run
    has different concerns: index the library tree once, resolve dozens of
    dependencies per source, keep per-file diagnostics apart, survive files
    that are not units at all, and never let one bad file abort the run. The
    GUI, the console probe and any host integration must share one
    implementation of those rules, so they live here and not inside a form.

  Pipeline:
    collect inputs -> pick the shallow copy of duplicated unit names ->
    build one unit index over every library root -> per source:
      read header -> scan `uses` -> resolve each name against the index ->
      generate the whole-unit wrapper -> write the file -> collect counters.

  Design notes:
    - One TZPSWrapperGenerator is reused for the whole batch. Its resolver is
      the shared index, so a batch of N units pays one index build, not N.
    - Dependency matching is separate from generation: it reports which root
      served which unit even when generation itself fails, which is the
      information a library owner needs first.
    - Nothing here writes to the console or to Z.Status. Progress goes through
      OnProgress only, so the same code runs inside a GUI worker thread and
      inside a console tool.
  ----------------------------------------------------------------------------- }

{$DEFINE FPC_DELPHI_MODE}
{ Relative to this file, so neither compiler needs the library root on its include
  path: a drive root cannot be spelled as -FiX:\ (the trailing separator is eaten
  and X: becomes drive-relative), and the other three units of this folder that
  include the same file use this form for the same reason. }
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.ListEngine,
  Z.PascalScript.UnitResolver, Z.PascalScript.WrapperGen;

type
  { State of one batch item. bsNotUnit marks a file that is not a Pascal unit
    (a program/library source, a fragment, a text file with a .pas extension);
    it is skipped instead of being reported as a failure.

    bsIncludeOrphan is the include counterpart: the input is an include fragment
    (.inc) and no single unit in its folder includes it, so there is no unit
    whose API could be wrapped. It is a skip with its own tag because the cure is
    a different selection, not a retry. }
  TZPSShimBatchStatus = (bsPending, bsOK, bsFailed, bsDuplicate, bsEmptySource,
    bsNotUnit, bsIncludeOrphan);

  { How an item reached its unit name. skInclude means the user selected an
    include fragment and the batch located the unit whose include directive pulls it in; the
    wrapper is then generated from that host unit, because a fragment has no API
    of its own and cannot be `uses`-ed. }
  TZPSShimSourceKind = (skUnit, skInclude);

  { Batch request. Path fields accept semicolon separated lists; relative
    paths resolve against the process current directory where they are used,
    never against the tool binary, so a copied checkout keeps working. }
  TZPSShimBatchRequest = record
    { Files and/or directories to analyze, ';' separated. Directories are walked
      for *.pas / *.pp according to Recursive. An explicitly named file may also
      be an include fragment (*.inc): it is wrapped through the unit that
      includes it, see ZPSShimBatchFindIncludeHost. }
    InputPaths: string;
    { System library roots used to match `uses` names, highest priority first.
      The directory of every input file is appended automatically, and the
      host compiler source roots are appended last when
      IncludeRuntimeSources is True. }
    SearchPaths: string;
    { Wrapper output directory. Created when missing. }
    OutputDir: string;
    { Prefix of the generated unit names; '' falls back to 'Z.PascalScript.' so
      a batch never writes bare unit names into the global namespace. }
    UnitPrefix: string;
    { Optional aggregate unit that only `uses` every generated wrapper. It
      gives a host one unit to add to its uses clause. '' disables it. }
    CombineUnit: string;
    { '' -> OutputDir\shimgen-batch-<stamp>.md }
    ReportFile: string;
    Recursive: Boolean;
    { 0 = analyze every collected file. Used by smoke runs and by the GUI when
      the user wants to preview a large tree first. }
    MaxItems: Integer;
    { False turns an existing output file into a per-item failure instead of
      being overwritten. Generated wrappers are reproducible artifacts, so the
      GUI defaults this to True. }
    Overwrite: Boolean;
    { Append the host compiler's own source roots after the library roots.
      Needed for RTL units (System, SysUtils ...) referenced by almost every
      library unit; without it they would all show up as unresolved. }
    IncludeRuntimeSources: Boolean;
  end;

  { One analyzed source file. All counters describe the generated wrapper, not
    the source unit, so they can be compared across batch runs. }
  TZPSShimBatchItem = class(TCore_Object_Intermediate)
  private
    FIndex: Integer;
    FSourceFile: string;
    { For skInclude this is the .pas file whose include directive pulled the fragment in. It
      is the file the generator reads and the unit the wrapper imports. }
    FHostFile: string;
    FKind: TZPSShimSourceKind;
    FUnitName: string;
    FWrapUnit: string;
    FOutputFile: string;
    FStatus: TZPSShimBatchStatus;
    FError: string;
    FDiagnostics: string;
    FCodeChars: Integer;
    FClasses: Integer;
    FMethods: Integer;
    FProperties: Integer;
    FRoutines: Integer;
    FEnums: Integer;
    FGlobals: Integer;
    FElapsedMS: Int64;
    { The host unit's interface uses clause names a unit that only Delphi ships,
      so this wrapper cannot be compiled by FPC. It is still generated (valid
      Delphi code) but kept out of the aggregate unit, otherwise one Delphi-only
      library would break a lazbuild of the whole output folder. }
    FDelphiOnly: Boolean;
    { 'unit<TAB>file<TAB>root-kind' per resolved reference. }
    FDeps: TStringList;
    { Referenced units the index could not resolve. }
    FMissing: TStringList;
  public
    constructor Create(const ASourceFile: string);
    destructor Destroy; override;

    property Index: Integer read FIndex write FIndex;
    property SourceFile: string read FSourceFile;
    property HostFile: string read FHostFile write FHostFile;
    property Kind: TZPSShimSourceKind read FKind write FKind;
    property UnitName: string read FUnitName write FUnitName;
    property WrapUnit: string read FWrapUnit write FWrapUnit;
    property OutputFile: string read FOutputFile write FOutputFile;
    property Status: TZPSShimBatchStatus read FStatus write FStatus;
    property Error: string read FError write FError;
    property Diagnostics: string read FDiagnostics write FDiagnostics;
    property CodeChars: Integer read FCodeChars write FCodeChars;
    property Classes: Integer read FClasses write FClasses;
    property Methods: Integer read FMethods write FMethods;
    property Properties: Integer read FProperties write FProperties;
    property Routines: Integer read FRoutines write FRoutines;
    property Enums: Integer read FEnums write FEnums;
    property Globals: Integer read FGlobals write FGlobals;
    property ElapsedMS: Int64 read FElapsedMS write FElapsedMS;
    { True when the wrapper needs the Delphi RTL and must stay out of the
      aggregate unit. }
    property DelphiOnly: Boolean read FDelphiOnly write FDelphiOnly;
    property Dependencies: TStringList read FDeps;
    property Missing: TStringList read FMissing;

    function StatusTag: string;
    { 'unit' or 'include': which path produced the wrapper, printed in the
      report so a reader can tell a directly selected unit from a fragment. }
    function KindTag: string;
    { 'fpc' or 'delphi-only': whether the wrapper belongs in a lazbuild of the
      output folder. Printed per item and counted in the report header. }
    function FpcTag: string;
    function MissingText: string;
    function SymbolCount: Integer;
  end;

  { Batch driver. Create, fill Request, install OnProgress, call Run, then read
    the counters and ReportText. One instance serves one batch; Run clears the
    previous result so a GUI can reuse the object. }
  TZPSShimBatch = class(TCore_Object_Intermediate)
  private
    FRequest: TZPSShimBatchRequest;
    FItems: TCore_ObjectList;
    FInputs: TStringList;
    FRootPaths: TStringList;
    FRootKinds: TStringList;
    FRootHits: array of Integer;
    FMissingSummary: TStringList;
    FMissingCounts: TStringList;
    FGeneratedUnits: TStringList;
    FDiagnostics: TPascalStringList;
    FIncludeNote: string;
    FReportFile: string;
    FReportText: string;
    FSummaryText: string;
    FFatalError: string;
    FCancelled: Boolean;
    FIndexedUnits: Integer;
    FIndexedClasses: Integer;
    FElapsedMS: Int64;
    FStartTick: Cardinal;
    FOnProgress: TZPSWrapperProgressEvent;

    procedure Progress(const APhase, ADetail: string);
    function CollectInputs(out AError: string): Boolean;
    function BuildItems(out AError: string): Boolean;
    procedure MarkDuplicates;
    function BuildSearchRoots(out ASearchPath, AError: string): Boolean;
    function ClassifyRoot(const AFileName: string): Integer;
    procedure CountRoot(AIndex: Integer);
    procedure ScanDependencies(AResolver: TZPSUnitResolver;
      AItem: TZPSShimBatchItem; const ASourceText: string);
    procedure GenerateItem(AGen: TZPSWrapperGenerator; AItem: TZPSShimBatchItem);
    function WriteWrapper(const ACode, AOutputFile: string;
      AOverwrite: Boolean; out AError: string): Boolean;
    function WriteCombineUnit(out AError: string): Boolean;
    procedure EnsureIncludeHeader;
    function DefaultReportFile: string;
    procedure AggregateMissing;
    procedure BuildReport;
    procedure WriteReportFiles;
    function GetItemCount: Integer;
    function GetItem(AIndex: Integer): TZPSShimBatchItem;
    function GetSuccessCount: Integer;
    function GetFailCount: Integer;
    function GetSkipCount: Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { Runs the batch. Returns False only for a request level problem (no input,
      no search root, cancelled); per-file failures are counted in FailCount
      and do not fail the run. }
    function Run: Boolean;

    { Cooperative cancel; honored at the next item boundary. }
    procedure Cancel;

    property Request: TZPSShimBatchRequest read FRequest write FRequest;
    property OnProgress: TZPSWrapperProgressEvent read FOnProgress write FOnProgress;

    property ItemCount: Integer read GetItemCount;
    property Items[AIndex: Integer]: TZPSShimBatchItem read GetItem;
    property SuccessCount: Integer read GetSuccessCount;
    property FailCount: Integer read GetFailCount;
    property SkipCount: Integer read GetSkipCount;
    property IndexedUnits: Integer read FIndexedUnits;
    property IndexedClasses: Integer read FIndexedClasses;
    property ElapsedMS: Int64 read FElapsedMS;
    property FatalError: string read FFatalError;
    property ReportFile: string read FReportFile;
    property ReportText: string read FReportText;
    property SummaryText: string read FSummaryText;
    { Unique unresolved unit names, first reference order; FMissingCounts holds
      the aligned reference counters that the report prints. }
    property MissingSummary: TStringList read FMissingSummary;
    { Generated wrapper unit names, in emission order. }
    property GeneratedUnits: TStringList read FGeneratedUnits;
    property Diagnostics: TPascalStringList read FDiagnostics;

    function SummaryLine: string;
    function MissingCount(AIndex: Integer): Integer;
  end;

{ Sensible defaults for a first run: no input, overwrite enabled, runtime
  sources appended. }
function ZPSShimBatchDefaultRequest: TZPSShimBatchRequest;

{ Copies every *.pas / *.pp file below ADir into AOut. Exposed because the GUI
  previews the file count before starting a run. Include fragments are not
  collected here on purpose: a folder walk that pulled in every .inc would wrap
  the same unit once per fragment it includes. }
procedure ZPSShimBatchCollectSources(const ADir: string; ARecurse: Boolean;
  AOut: TStrings);

{ File kinds the batch understands. A unit (.pas/.pp) can be wrapped directly; an
  include fragment (.inc) cannot, it is wrapped through its host unit. }
function ZPSShimBatchIsUnitFile(const AFileName: string): Boolean;
function ZPSShimBatchIsIncludeFile(const AFileName: string): Boolean;
function ZPSShimBatchIsSourceFile(const AFileName: string): Boolean;

{ Finds the unit that pulls AIncFile in through an I or INCLUDE directive naming it.
  Only a unique hit in the same folder counts: two units sharing one fragment
  would need two wrappers with the same unit name, and picking one of them would
  silently wrap the wrong unit. AHits receives every candidate so the caller can
  quote them in the report; ANote always explains the outcome. }
function ZPSShimBatchFindIncludeHost(const AIncFile: string; AHits: TStrings;
  out ANote: string): Boolean;

{ Reads the unit name from the source header ('unit Foo.Bar;'), ignoring
  comments. Returns '' when the file is not a unit. }
function ZPSShimBatchUnitName(const AText: string): string;

{ True when the unit can only be compiled by Delphi, because its interface uses
  clause names a unit that FPC does not ship at all. FPC 3.2 has no namespaced
  dual RTL (System.SysUtils, System.Classes ...) and no Winapi/Vcl/FMX tree, so
  such a unit fails at the very first `uses` line and drags the generated wrapper
  with it. The batch still generates the wrapper - it is valid Delphi code - but
  keeps it out of the aggregate unit so one Delphi-only library does not stop a
  lazbuild of the whole output folder. }
function ZPSShimBatchNeedsDelphiRtl(const AText: string): Boolean;

implementation

type
  TZPSBatchScanState = (ssCode, ssLineComment, ssBraceComment, ssParenComment,
    ssString);

const
  CStatusTags: array [TZPSShimBatchStatus] of string = (
    'pending', 'ok', 'failed', 'duplicate', 'empty', 'not-unit',
    'include-orphan');

function ZPSBatchStatusText(AStatus: TZPSShimBatchStatus): string;
begin
  Result := CStatusTags[AStatus];
end;

{ ---------------------------------------------------------------------------
  Source scanning helpers.

  The generator owns a conditional-compilation aware preprocessor; the batch
  tool only needs a dependency list and a unit header. This scanner is
  therefore deliberately small: it removes comments (respecting string
  literals, so a '//' inside a string cannot truncate code) and then reads
  identifier tokens. It never evaluates conditionals, so a `uses` clause inside
  an inactive conditional block is still reported as a reference. That
  over-approximation is harmless for library matching and avoids a second
  preprocessor that could drift from the real one.
  --------------------------------------------------------------------------- }

function PeekChar(const S: string; APos: Integer): Char;
begin
  if (APos >= 1) and (APos <= Length(S)) then
      Result := S[APos]
  else
      Result := #0;
end;

function IsIdentStartChar(const C: Char): Boolean;
begin
  Result := C in ['A'..'Z', 'a'..'z', '_'];
end;

function IsIdentChar(const C: Char): Boolean;
begin
  Result := C in ['A'..'Z', 'a'..'z', '_', '0'..'9'];
end;

function StripComments(const AText: string): string;
var
  i, n, len: Integer;
  state: TZPSBatchScanState;
  ch, next: Char;
begin
  len := Length(AText);
  SetLength(Result, len);
  n := 0;
  state := ssCode;
  i := 1;
  while i <= len do
    begin
      ch := AText[i];
      next := PeekChar(AText, i + 1);
      case state of
        ssCode:
          if (ch = '/') and (next = '/') then
            begin
              state := ssLineComment;
              Inc(i, 2);
            end
          else if ch = '{' then
            begin
              state := ssBraceComment;
              Inc(i);
            end
          else if (ch = '(') and (next = '*') then
            begin
              state := ssParenComment;
              Inc(i, 2);
            end
          else
            begin
              if ch = '''' then
                  state := ssString;
              Inc(n);
              Result[n] := ch;
              Inc(i);
            end;
        ssLineComment:
          begin
            if (ch = #13) or (ch = #10) then
              begin
                { Keep one space where the comment was, so two tokens cannot
                  be glued together. Consume the line break itself; the
                  scanner is token based and does not need it. }
                state := ssCode;
                Inc(n);
                Result[n] := ' ';
              end;
            Inc(i);
          end;
        ssBraceComment:
          begin
            if ch = '}' then
              begin
                state := ssCode;
                Inc(n);
                Result[n] := ' ';
              end;
            Inc(i);
          end;
        ssParenComment:
          if (ch = '*') and (next = ')') then
            begin
              state := ssCode;
              Inc(n);
              Result[n] := ' ';
              Inc(i, 2);
            end
          else
              Inc(i);
        ssString:
          begin
            Inc(n);
            Result[n] := ch;
            if ch = '''' then
              begin
                if next = '''' then
                  begin
                    { A doubled quote escapes a quote and keeps the scanner
                      inside the literal. }
                    Inc(i);
                    Inc(n);
                    Result[n] := '''';
                  end
                else
                    state := ssCode;
              end;
            Inc(i);
          end;
      end;
    end;
  SetLength(Result, n);
end;

procedure SkipBlank(const S: string; var APos: Integer);
begin
  while (APos <= Length(S)) and (S[APos] <= ' ') do
      Inc(APos);
end;

function ReadIdentToken(const S: string; var APos: Integer): string;
var
  start: Integer;
begin
  Result := '';
  if not IsIdentStartChar(PeekChar(S, APos)) then
      Exit;
  start := APos;
  while IsIdentChar(PeekChar(S, APos)) do
      Inc(APos);
  Result := Copy(S, start, APos - start);
end;

{ Reads Name or Name.Name or Name.Name.Name. Scoped unit names such as
  System.SysUtils are the normal case in modern Delphi sources. }
function ReadDottedName(const S: string; var APos: Integer): string;
var
  part: string;
begin
  Result := ReadIdentToken(S, APos);
  if Result = '' then
      Exit;
  while (PeekChar(S, APos) = '.') and IsIdentStartChar(PeekChar(S, APos + 1)) do
    begin
      Inc(APos);
      part := ReadIdentToken(S, APos);
      if part = '' then
          Break;
      Result := Result + '.' + part;
    end;
end;

procedure SkipStringLiteral(const S: string; var APos: Integer);
begin
  if PeekChar(S, APos) <> '''' then
      Exit;
  Inc(APos);
  while APos <= Length(S) do
    begin
      if S[APos] = '''' then
        begin
          Inc(APos);
          if PeekChar(S, APos) = '''' then
              Inc(APos)
          else
              Break;
        end
      else
          Inc(APos);
    end;
end;

{ Parses the list following `uses` / `contains`. APos is left after the
  terminating semicolon. Accepts the Delphi "Unit in 'file.pas'" form. }
procedure ParseUnitList(const S: string; var APos: Integer; AOut: TStringList);
var
  name, word: string;
begin
  while True do
    begin
      SkipBlank(S, APos);
      if PeekChar(S, APos) = ';' then
        begin
          Inc(APos);
          Exit;
        end;
      name := ReadDottedName(S, APos);
      if name = '' then
          Exit;
      if AOut.IndexOf(name) < 0 then
          AOut.Add(name);
      SkipBlank(S, APos);
      if IsIdentStartChar(PeekChar(S, APos)) then
        begin
          word := ReadIdentToken(S, APos);
          if SameText(word, 'in') then
            begin
              SkipBlank(S, APos);
              SkipStringLiteral(S, APos);
            end
          else
              Exit;
        end;
      SkipBlank(S, APos);
      if PeekChar(S, APos) = ',' then
        begin
          Inc(APos);
          Continue;
        end;
      if PeekChar(S, APos) = ';' then
          Inc(APos);
      Exit;
    end;
end;

function ExtractUsesNames(const AText: string): TStringList;
var
  src: string;
  p: Integer;
  token: string;
begin
  Result := TStringList.Create;
  Result.CaseSensitive := False;
  src := StripComments(AText);
  p := 1;
  while p <= Length(src) do
    begin
      if not IsIdentStartChar(src[p]) then
        begin
          Inc(p);
          Continue;
        end;
      token := ReadIdentToken(src, p);
      if SameText(token, 'uses') or SameText(token, 'contains') then
          ParseUnitList(src, p, Result);
    end;
end;

function ZPSShimBatchNeedsDelphiRtl(const AText: string): Boolean;
const
  { Namespaces FPC does not ship at all. FPC 3.2 has no namespaced dual RTL, so
    every System.* name fails, and the Winapi/Vcl/FMX trees do not exist there. }
  DelphiOnlyPrefixes: array [0 .. 6] of string = ('system.', 'winapi.',
    'vcl.', 'fmx.', 'datasnap.', 'winrt.', 'bde.');
var
  src, rest, nameText: string;
  i, p, q: Integer;
  pure: Boolean;

  function IsDelphiOnlyName(const AName: string): Boolean;
  var
    k: Integer;
    n: string;
  begin
    Result := False;
    n := LowerCase(Trim(AName));
    if n = '' then
        Exit;
    for k := Low(DelphiOnlyPrefixes) to High(DelphiOnlyPrefixes) do
      if Copy(n, 1, Length(DelphiOnlyPrefixes[k])) = DelphiOnlyPrefixes[k] then
          Exit(True);
  end;

begin
  Result := False;
  { Comments go first: a commented-out `uses System.SysUtils` must not mark the
    unit as Delphi-only. Directives are dropped with the comments, because a
    conditionally included name cannot be judged without the host's defines. }
  src := LowerCase(StripComments(AText));
  { Only the interface section matters; an implementation uses list does not
    affect the wrapper's own uses clause. }
  p := Pos('implementation', src);
  if p > 1 then
      src := Copy(src, 1, p - 1);
  { Find the first real `uses` token, skipping the ones inside identifiers. }
  i := 1;
  q := 0;
  while True do
    begin
      p := Pos('uses', src, i);
      if p = 0 then
          Break;
      if ((p = 1) or (not (src[p - 1] in ['a' .. 'z', '0' .. '9', '_']))) and
        ((p + 4 > Length(src)) or (not (src[p + 4] in ['a' .. 'z', '0' .. '9',
        '_']))) then
        begin
          q := p;
          Break;
        end;
      i := p + 4;
    end;
  if q = 0 then
      Exit;
  rest := Copy(src, q + 4, Length(src));
  p := Pos(';', rest);
  if p = 0 then
      Exit;
  rest := Copy(rest, 1, p - 1);
  while rest <> '' do
    begin
      p := Pos(',', rest);
      if p > 0 then
        begin
          nameText := Trim(Copy(rest, 1, p - 1));
          rest := Copy(rest, p + 1, Length(rest));
        end
      else
        begin
          nameText := Trim(rest);
          rest := '';
        end;
      p := Pos(' in ', nameText);
      if p > 0 then
          nameText := Trim(Copy(nameText, 1, p - 1));
      if nameText = '' then
          Continue;
      pure := True;
      for i := 1 to Length(nameText) do
        if not (nameText[i] in ['a' .. 'z', '0' .. '9', '_', '.']) then
          begin
            pure := False;
            Break;
          end;
      if (not pure) or IsDelphiOnlyName(nameText) then
          Exit(True);
    end;
end;

function ZPSShimBatchUnitName(const AText: string): string;
var
  src: string;
  p: Integer;
  token: string;
begin
  Result := '';
  src := StripComments(AText);
  p := 1;
  while p <= Length(src) do
    begin
      if not IsIdentStartChar(src[p]) then
        begin
          Inc(p);
          Continue;
        end;
      token := ReadIdentToken(src, p);
      if SameText(token, 'unit') then
        begin
          SkipBlank(src, p);
          Result := ReadDottedName(src, p);
          Exit;
        end;
      { A program / library / package source is not a unit: report nothing so
        the caller can skip it instead of inventing a wrapper for it. }
      if SameText(token, 'program') or SameText(token, 'library') or
        SameText(token, 'package') then
          Exit;
    end;
end;

{ ---------------------------------------------------------------------------
  Path and text helpers
  --------------------------------------------------------------------------- }

function CountOccurrences(const S, ASub: string): Integer;
var
  p, step: Integer;
begin
  Result := 0;
  if (S = '') or (ASub = '') then
      Exit;
  step := Length(ASub);
  p := 1;
  while True do
    begin
      p := Pos(ASub, S, p);
      if p <= 0 then
          Exit;
      Inc(Result);
      Inc(p, step);
    end;
end;

{ Milliseconds between a GetTickCount snapshot and now. Cardinal subtraction keeps
  the result correct across the 49-day wrap of the 32-bit tick counter. }
function TickDelta(ASince: Cardinal): Int64;
begin
  Result := Int64(Cardinal(TThread.GetTickCount) - ASince);
end;

function PathDepth(const APath: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 1 to Length(APath) do
    if APath[i] in ['\', '/'] then
        Inc(Result);
end;

{ Removes the trailing delimiter but keeps it on a drive root: 'X:' is
  drive-relative while 'X:\' is the volume root, and the resolver treats the two
  differently. }
function NormalizeRootPath(const APath: string): string;
begin
  Result := ExcludeTrailingPathDelimiter(Trim(APath));
  if (Length(Result) = 2) and (Result[2] = ':') then
      Result := Result + PathDelim;
end;

function IsPathUnder(const APath, ARoot: string): Boolean;
var
  p, r: string;
begin
  if (APath = '') or (ARoot = '') then
      Exit(False);
  p := ExcludeTrailingPathDelimiter(ExpandFileName(APath));
  r := NormalizeRootPath(ARoot);
  if r = '' then
      Exit(False);
  if SameText(p, r) then
      Exit(True);
  if Length(p) <= Length(r) then
      Exit(False);
  if SameText(Copy(p, 1, Length(r)), r) then
    begin
      { A root that already ends with a delimiter ('X:\') needs no boundary
        check; otherwise the next character must separate path components. }
      if r[Length(r)] in ['\', '/'] then
          Result := True
      else
          Result := p[Length(r) + 1] in ['\', '/'];
    end
  else
      Result := False;
end;

function ZPSShimBatchIsUnitFile(const AFileName: string): Boolean;
var
  ext: string;
begin
  ext := LowerCase(ExtractFileExt(AFileName));
  Result := (ext = '.pas') or (ext = '.pp');
end;

function ZPSShimBatchIsIncludeFile(const AFileName: string): Boolean;
begin
  Result := LowerCase(ExtractFileExt(AFileName)) = '.inc';
end;

function ZPSShimBatchIsSourceFile(const AFileName: string): Boolean;
begin
  Result := ZPSShimBatchIsUnitFile(AFileName) or
    ZPSShimBatchIsIncludeFile(AFileName);
end;

function IsSkippedInputDir(const AName: string): Boolean;
begin
  Result := (AName = '') or (AName[1] = '.') or
    SameText(AName, '__history') or SameText(AName, '__recovery');
end;

function SanitizeUnitName(const AName: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(AName) do
    if IsIdentChar(AName[i]) or (AName[i] = '.') then
        Result := Result + AName[i]
    else
        Result := Result + '_';
  while (Result <> '') and (Result[1] = '.') do
      Delete(Result, 1, 1);
  if Result = '' then
      Result := 'Host';
  if not IsIdentStartChar(Result[1]) then
      Result := 'U_' + Result;
end;

procedure ZPSShimBatchCollectSources(const ADir: string; ARecurse: Boolean;
  AOut: TStrings);
var
  rec: TSearchRec;
  path: string;
begin
  if (AOut = nil) or (not DirectoryExists(ADir)) then
      Exit;
  if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*', faAnyFile, rec) <> 0 then
      Exit;
  try
    repeat
      if (rec.Name = '.') or (rec.Name = '..') then
          Continue;
      path := IncludeTrailingPathDelimiter(ADir) + rec.Name;
      if (rec.Attr and faDirectory) <> 0 then
        begin
          if ARecurse and (not IsSkippedInputDir(rec.Name)) then
              ZPSShimBatchCollectSources(path, ARecurse, AOut);
        end
      else if ZPSShimBatchIsUnitFile(rec.Name) then
          AOut.Add(ExpandFileName(path));
    until FindNext(rec) <> 0;
  finally
    FindClose(rec);
  end;
end;

{ ---------------------------------------------------------------------------
  Include fragments
  --------------------------------------------------------------------------- }

{ Reads a whole file into AText. Returns False when the file cannot be read;
  callers treat that as 'not a candidate', never as an empty unit. }
function LoadSourceText(const AFileName: string; out AText: string): Boolean;
var
  sl: TPascalStringList;
begin
  Result := False;
  AText := '';
  sl := TPascalStringList.Create;
  try
    try
      sl.LoadFromFile(AFileName);
      AText := sl.Text;
      Result := True;
    except
      { An unreadable neighbour must not abort the search for a host unit. }
    end;
  finally
    DisposeObject(sl);
  end;
end;

{ Collects the argument of every I / INCLUDE directive in AText.
  The I+ and I- forms are the runtime I/O checking switches, not includes, and are
  skipped; otherwise a unit that only toggles I/O checking would look like it
  includes a fragment called '+'. The (*$I ...*) form is not handled: this
  codebase has none, and a wrong guess is worse than an honest miss. }
procedure CollectIncludeNames(const AText: string; AOut: TStrings);
var
  p, n, argStart: Integer;
  name: string;
begin
  if (AOut = nil) or (AText = '') then
      Exit;
  n := Length(AText);
  p := 1;
  while (p < n) do
    begin
      if (AText[p] <> '{') or (AText[p + 1] <> '$') then
        begin
          Inc(p);
          Continue;
        end;
      Inc(p, 2);
      { The keyword must be followed by something that cannot continue an
        identifier: without this check an IFDEF directive would be read as an
        include of a fragment called "FDEF FOO". }
      if UpperCase(Copy(AText, p, 7)) = 'INCLUDE' then
        begin
          Inc(p, 7);
          if (p <= n) and IsIdentChar(AText[p]) then
              Continue;
        end
      else if (p <= n) and (AText[p] in ['i', 'I']) then
        begin
          Inc(p);
          if (p <= n) and IsIdentChar(AText[p]) then
              Continue;
        end
      else
        { Some other compiler switch: keep scanning from the '$'. }
          Continue;
      while (p <= n) and (AText[p] in [' ', #9]) do
          Inc(p);
      if (p <= n) and ((AText[p] = '+') or (AText[p] = '-')) then
          Continue;
      argStart := p;
      while (p <= n) and (AText[p] <> '}') do
          Inc(p);
      name := Trim(Copy(AText, argStart, p - argStart));
      if (Length(name) >= 2) and (name[1] = '''') and
        (name[Length(name)] = '''') then
          name := Trim(Copy(name, 2, Length(name) - 2));
      if name <> '' then
          AOut.Add(name);
      Inc(p);
    end;
end;

function ZPSShimBatchFindIncludeHost(const AIncFile: string; AHits: TStrings;
  out ANote: string): Boolean;
var
  dir, target, path, text, name: string;
  rec: TSearchRec;
  names: TStringList;
  i, scanned: Integer;
  found: Boolean;
begin
  Result := False;
  ANote := '';
  if AHits <> nil then
      AHits.Clear;
  target := ExtractFileName(AIncFile);
  dir := ExtractFileDir(AIncFile);
  if (target = '') or (dir = '') then
    begin
      ANote := 'include file has no folder: ' + AIncFile;
      Exit;
    end;
  scanned := 0;
  names := TStringList.Create;
  try
    names.CaseSensitive := False;
    if FindFirst(IncludeTrailingPathDelimiter(dir) + '*.pas', faAnyFile,
      rec) = 0 then
      try
        repeat
          if (rec.Attr and faDirectory) <> 0 then
              Continue;
          path := ExpandFileName(IncludeTrailingPathDelimiter(dir) + rec.Name);
          if not LoadSourceText(path, text) then
              Continue;
          Inc(scanned);
          names.Clear;
          CollectIncludeNames(text, names);
          found := False;
          for i := 0 to names.Count - 1 do
            begin
              name := Trim(names[i]);
              name := StringReplace(name, '/', '\', [rfReplaceAll]);
              if SameText(ExtractFileName(name), target) then
                begin
                  found := True;
                  Break;
                end;
            end;
          if found and (AHits <> nil) and (AHits.IndexOf(path) < 0) then
              AHits.Add(path);
        until FindNext(rec) <> 0;
      finally
        FindClose(rec);
      end;
  finally
    names.Free;
  end;

  if (AHits <> nil) and (AHits.Count = 1) then
    begin
      { Exactly one host: the wrapper can name a real unit. }
      Result := True;
      ANote := 'included by ' + ExtractFileName(AHits[0]);
    end
  else if (AHits = nil) or (AHits.Count = 0) then
      ANote := Format('no unit in "%s" includes %s (units scanned: %d)',
        [dir, target, scanned])
  else
      ANote := Format('%s is included by %d units in "%s"; select the host unit instead',
        [target, AHits.Count, dir]);
end;

function ZPSShimBatchDefaultRequest: TZPSShimBatchRequest;
begin
  Result.InputPaths := '';
  Result.SearchPaths := '';
  Result.OutputDir := '';
  Result.UnitPrefix := '';
  Result.CombineUnit := '';
  Result.ReportFile := '';
  Result.Recursive := True;
  Result.MaxItems := 0;
  Result.Overwrite := True;
  Result.IncludeRuntimeSources := True;
end;

{ ---------------------------------------------------------------------------
  TZPSShimBatchItem
  --------------------------------------------------------------------------- }

constructor TZPSShimBatchItem.Create(const ASourceFile: string);
begin
  inherited Create;
  FSourceFile := ASourceFile;
  FHostFile := '';
  FKind := skUnit;
  FUnitName := '';
  FWrapUnit := '';
  FOutputFile := '';
  FStatus := bsPending;
  FError := '';
  FDiagnostics := '';
  FDeps := TStringList.Create;
  FDeps.CaseSensitive := False;
  FMissing := TStringList.Create;
  FMissing.CaseSensitive := False;
end;

destructor TZPSShimBatchItem.Destroy;
begin
  FDeps.Free;
  FMissing.Free;
  inherited Destroy;
end;

function TZPSShimBatchItem.StatusTag: string;
begin
  Result := ZPSBatchStatusText(FStatus);
end;

function TZPSShimBatchItem.KindTag: string;
begin
  if FKind = skInclude then
      Result := 'include<-' + ExtractFileName(FHostFile)
  else
      Result := 'unit';
end;

function TZPSShimBatchItem.FpcTag: string;
begin
  if FDelphiOnly then
      Result := 'delphi-only'
  else
      Result := 'fpc';
end;

function TZPSShimBatchItem.MissingText: string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to FMissing.Count - 1 do
    begin
      if Result <> '' then
          Result := Result + ';';
      Result := Result + FMissing[i];
    end;
end;

function TZPSShimBatchItem.SymbolCount: Integer;
begin
  Result := FClasses + FMethods + FProperties + FRoutines + FEnums + FGlobals;
end;

{ ---------------------------------------------------------------------------
  TZPSShimBatch
  --------------------------------------------------------------------------- }

constructor TZPSShimBatch.Create;
begin
  inherited Create;
  FRequest := ZPSShimBatchDefaultRequest;
  FItems := TCore_ObjectList.Create(True);
  FInputs := TStringList.Create;
  FInputs.CaseSensitive := False;
  FRootPaths := TStringList.Create;
  FRootPaths.CaseSensitive := False;
  FRootKinds := TStringList.Create;
  FMissingSummary := TStringList.Create;
  FMissingSummary.CaseSensitive := False;
  FMissingCounts := TStringList.Create;
  FMissingCounts.CaseSensitive := False;
  FGeneratedUnits := TStringList.Create;
  FGeneratedUnits.CaseSensitive := False;
  FDiagnostics := TPascalStringList.Create;
  FReportFile := '';
  FReportText := '';
  FSummaryText := '';
  FFatalError := '';
  FCancelled := False;
  FIndexedUnits := 0;
  FIndexedClasses := 0;
  FElapsedMS := 0;
  FStartTick := 0;
  FOnProgress := nil;
end;

destructor TZPSShimBatch.Destroy;
begin
  DisposeObject(FItems);
  DisposeObject(FInputs);
  DisposeObject(FRootPaths);
  DisposeObject(FRootKinds);
  DisposeObject(FMissingSummary);
  DisposeObject(FMissingCounts);
  DisposeObject(FGeneratedUnits);
  DisposeObject(FDiagnostics);
  inherited Destroy;
end;

procedure TZPSShimBatch.Progress(const APhase, ADetail: string);
begin
  if Assigned(FOnProgress) then
      FOnProgress(APhase, ADetail);
end;

procedure TZPSShimBatch.Cancel;
begin
  FCancelled := True;
end;

function TZPSShimBatch.GetItemCount: Integer;
begin
  Result := FItems.Count;
end;

function TZPSShimBatch.GetItem(AIndex: Integer): TZPSShimBatchItem;
begin
  if (AIndex >= 0) and (AIndex < FItems.Count) then
      Result := TZPSShimBatchItem(FItems[AIndex])
  else
      Result := nil;
end;

function TZPSShimBatch.GetSuccessCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to FItems.Count - 1 do
    if TZPSShimBatchItem(FItems[i]).Status = bsOK then
        Inc(Result);
end;

function TZPSShimBatch.GetFailCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to FItems.Count - 1 do
    if TZPSShimBatchItem(FItems[i]).Status = bsFailed then
        Inc(Result);
end;

function TZPSShimBatch.GetSkipCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to FItems.Count - 1 do
    case TZPSShimBatchItem(FItems[i]).Status of
      bsDuplicate, bsEmptySource, bsNotUnit, bsIncludeOrphan: Inc(Result);
    end;
end;

function TZPSShimBatch.MissingCount(AIndex: Integer): Integer;
begin
  if (AIndex >= 0) and (AIndex < FMissingCounts.Count) then
      Result := StrToIntDef(FMissingCounts[AIndex], 0)
  else
      Result := 0;
end;

function TZPSShimBatch.SummaryLine: string;
var
  i, delphiOnly: Integer;
begin
  delphiOnly := 0;
  for i := 0 to FItems.Count - 1 do
    if TZPSShimBatchItem(FItems[i]).DelphiOnly then
        Inc(delphiOnly);
  Result := Format('total=%d ok=%d failed=%d skipped=%d delphi_only=%d ' +
    'unresolved=%d elapsed_ms=%d',
    [ItemCount, SuccessCount, FailCount, SkipCount, delphiOnly,
     FMissingSummary.Count, Int64(FElapsedMS)]);
end;

function TZPSShimBatch.CollectInputs(out AError: string): Boolean;
var
  sl: TStringList;
  i: Integer;
  entry, full: string;
begin
  Result := False;
  AError := '';
  FInputs.Clear;
  sl := TStringList.Create;
  try
    sl.StrictDelimiter := True;
    sl.Delimiter := ';';
    sl.DelimitedText := FRequest.InputPaths;
    for i := 0 to sl.Count - 1 do
      begin
        entry := Trim(sl[i]);
        if entry = '' then
            Continue;
        full := ExpandFileName(entry);
        if DirectoryExists(full) then
            ZPSShimBatchCollectSources(full, FRequest.Recursive, FInputs)
        else if FileExists(full) then
          begin
            { An explicitly named file may be an include fragment: the user
              pointed at it, so the batch resolves its host unit later instead of
              dropping it here. }
            if ZPSShimBatchIsSourceFile(full) then
                FInputs.Add(ExpandFileName(full))
            else
                FDiagnostics.Add('skipped non-Pascal input: ' + full);
          end
        else
            FDiagnostics.Add('input not found: ' + full);
      end;
  finally
    sl.Free;
  end;
  { Sorted and de-duplicated so two runs over the same tree produce the same
    item order, the same indexes and a diffable report. }
  FInputs.Sort;
  for i := FInputs.Count - 1 downto 1 do
    if SameText(FInputs[i], FInputs[i - 1]) then
        FInputs.Delete(i);
  Result := FInputs.Count > 0;
  if not Result then
      AError := 'no Pascal source found in: ' + FRequest.InputPaths;
end;

function TZPSShimBatch.BuildItems(out AError: string): Boolean;
var
  i: Integer;
  item: TZPSShimBatchItem;
  src, note, hostText: string;
  hits: TStringList;
begin
  Result := False;
  AError := '';
  FItems.Clear;
  for i := 0 to FInputs.Count - 1 do
    begin
      item := TZPSShimBatchItem.Create(FInputs[i]);
      item.Index := i;
      FItems.Add(item);
    end;
  if FItems.Count = 0 then
    begin
      AError := 'no batch item';
      Exit;
    end;
  { The unit name comes from the source header, not from the file name: a
    library tree routinely stores Unit X in a file named differently, and the
    generated `uses` clause must name the real unit. }
  for i := 0 to FItems.Count - 1 do
    begin
      item := TZPSShimBatchItem(FItems[i]);

      if ZPSShimBatchIsIncludeFile(item.SourceFile) then
        begin
          { A fragment declares nothing that can be imported: the wrapper has to
            name its host unit. Resolve it here so generation, duplicate marking
            and the report all speak about the same unit. }
          item.Kind := skInclude;
          hits := TStringList.Create;
          try
            hits.CaseSensitive := False;
            if ZPSShimBatchFindIncludeHost(item.SourceFile, hits, note) then
              begin
                item.HostFile := hits[0];
                { The header must be read from the host FILE; passing its path to
                  the text scanner would only ever yield an empty name. }
                if LoadSourceText(hits[0], hostText) then
                    item.UnitName := ZPSShimBatchUnitName(hostText)
                else
                    item.UnitName := '';
                if Trim(item.UnitName) = '' then
                  begin
                    { The file that includes the fragment is not a unit itself
                      (a program or a package): nothing to wrap. }
                    item.Status := bsNotUnit;
                    item.UnitName := SanitizeUnitName(
                      ChangeFileExt(ExtractFileName(item.SourceFile), ''));
                    item.Error := 'include host has no unit header: ' +
                      ExtractFileName(hits[0]);
                  end
                else
                  begin
                    { The host file is kept on the item: the report prints it in
                      the `via` column, because the wrapper is generated from the
                      host, not from the fragment the user selected. }
                    item.UnitName := SanitizeUnitName(item.UnitName);
                    item.DelphiOnly := ZPSShimBatchNeedsDelphiRtl(hostText);
                  end;
              end
            else
              begin
                item.Status := bsIncludeOrphan;
                item.UnitName := SanitizeUnitName(
                  ChangeFileExt(ExtractFileName(item.SourceFile), ''));
                item.Error := 'include file: ' + note;
              end;
          finally
            hits.Free;
          end;
          Continue;
        end;

      src := '';
      if not LoadSourceText(item.SourceFile, src) then
        begin
          item.Status := bsFailed;
          item.Error := 'cannot read source';
          Continue;
        end;
      item.UnitName := ZPSShimBatchUnitName(src);
      item.DelphiOnly := ZPSShimBatchNeedsDelphiRtl(src);
      if Trim(item.UnitName) = '' then
        begin
          { Not a unit: keep a placeholder name so the report has a label, but
            the status stays bsNotUnit until GenerateItem confirms it. }
          item.UnitName := SanitizeUnitName(
            ChangeFileExt(ExtractFileName(item.SourceFile), ''));
          item.Status := bsNotUnit;
          item.Error := 'no unit header';
        end
      else
          item.UnitName := SanitizeUnitName(item.UnitName);
    end;
  Result := True;
end;

procedure TZPSShimBatch.MarkDuplicates;
var
  seen: TStringList;
  i, k: Integer;
  item, other: TZPSShimBatchItem;
begin
  { Mirrors of one unit exist on the library drives. Two wrappers with the same
    unit name cannot be compiled into one host, so the copy closest to a root
    wins and the others are reported as duplicates. }
  seen := TStringList.Create;
  try
    seen.CaseSensitive := False;
    for i := 0 to FItems.Count - 1 do
      begin
        item := TZPSShimBatchItem(FItems[i]);
        if item.Status in [bsFailed, bsNotUnit, bsIncludeOrphan] then
            Continue;
        k := seen.IndexOf(item.UnitName);
        if k < 0 then
          begin
            seen.AddObject(item.UnitName, item);
            Continue;
          end;
        other := TZPSShimBatchItem(seen.Objects[k]);
        { A unit the user selected directly wins over a unit that was only
          reached through an include fragment: the direct selection is what the
          user pointed at, and its folder depth says nothing about intent. }
        if (item.Kind = skUnit) and (other.Kind = skInclude) then
          begin
            other.Status := bsDuplicate;
            other.Error := 'same unit as ' + item.SourceFile + '; kept ' +
              item.SourceFile;
            seen.Objects[k] := item;
          end
        else if (item.Kind = skInclude) and (other.Kind = skUnit) then
          begin
            item.Status := bsDuplicate;
            item.Error := 'same unit as ' + other.SourceFile + '; kept ' +
              other.SourceFile;
          end
        else if PathDepth(item.SourceFile) < PathDepth(other.SourceFile) then
          begin
            other.Status := bsDuplicate;
            other.Error := 'duplicate unit ' + other.UnitName + '; kept ' +
              item.SourceFile;
            seen.Objects[k] := item;
          end
        else
          begin
            item.Status := bsDuplicate;
            item.Error := 'duplicate unit ' + item.UnitName + '; kept ' +
              other.SourceFile;
          end;
      end;
  finally
    seen.Free;
  end;
end;

function TZPSShimBatch.BuildSearchRoots(out ASearchPath, AError: string): Boolean;
var
  parts: TStringList;
  i, k: Integer;
  entry: string;
  covered: Boolean;

  procedure AddRoot(const APath, AKind: string);
  var
    p: string;
  begin
    p := NormalizeRootPath(APath);
    if (p = '') or (not DirectoryExists(p)) then
        Exit;
    if FRootPaths.IndexOf(p) >= 0 then
        Exit;
    FRootPaths.Add(p);
    FRootKinds.Add(AKind);
  end;

begin
  Result := False;
  AError := '';
  ASearchPath := '';
  FRootPaths.Clear;
  FRootKinds.Clear;
  parts := TStringList.Create;
  try
    parts.StrictDelimiter := True;
    parts.Delimiter := ';';

    { 1. Explicit system library roots, highest priority. }
    parts.DelimitedText := FRequest.SearchPaths;
    for i := 0 to parts.Count - 1 do
      begin
        entry := Trim(parts[i]);
        if entry = '' then
            Continue;
        if DirectoryExists(ExpandFileName(entry)) then
            AddRoot(ExpandFileName(entry), 'library')
        else
            FDiagnostics.Add('search root not found: ' + entry);
      end;

    { 2. The directory of every input, but only when no configured root already
      covers it: adding X:\Render\Sub for every file below X:\Render would
      index the same tree dozens of times. }
    for i := 0 to FInputs.Count - 1 do
      begin
        entry := ExtractFileDir(FInputs[i]);
        covered := False;
        for k := 0 to FRootPaths.Count - 1 do
          if IsPathUnder(entry, FRootPaths[k]) then
            begin
              covered := True;
              Break;
            end;
        if not covered then
            AddRoot(entry, 'input');
      end;

    { 3. Host compiler sources last, so a library unit always wins against an
      RTL unit that happens to share its name. }
    if FRequest.IncludeRuntimeSources then
      begin
        parts.DelimitedText := ZPSDefaultSourceSearchPath;
        for i := 0 to parts.Count - 1 do
          begin
            entry := Trim(parts[i]);
            if entry <> '' then
                AddRoot(ExpandFileName(entry), 'runtime');
          end;
      end;
  finally
    parts.Free;
  end;

  SetLength(FRootHits, FRootPaths.Count);
  for i := 0 to FRootPaths.Count - 1 do
    begin
      FRootHits[i] := 0;
      if ASearchPath <> '' then
          ASearchPath := ASearchPath + ';';
      ASearchPath := ASearchPath + FRootPaths[i];
    end;
  Result := FRootPaths.Count > 0;
  if not Result then
      AError := 'no source search root is available; set the library roots or ZPS_SOURCE_PATH';
end;

function TZPSShimBatch.ClassifyRoot(const AFileName: string): Integer;
var
  i, best: Integer;
begin
  { Longest matching prefix wins: X:\Render\Core must not be reported as X:\. }
  Result := -1;
  best := -1;
  for i := 0 to FRootPaths.Count - 1 do
    if IsPathUnder(AFileName, FRootPaths[i]) and
      (Length(FRootPaths[i]) > best) then
      begin
        best := Length(FRootPaths[i]);
        Result := i;
      end;
end;

procedure TZPSShimBatch.CountRoot(AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < Length(FRootHits)) then
      Inc(FRootHits[AIndex]);
end;

procedure TZPSShimBatch.ScanDependencies(AResolver: TZPSUnitResolver;
  AItem: TZPSShimBatchItem; const ASourceText: string);
var
  names: TStringList;
  i, rootIndex: Integer;
  fileName, kind: string;
begin
  names := ExtractUsesNames(ASourceText);
  try
    for i := 0 to names.Count - 1 do
      begin
        fileName := '';
        if AResolver.ResolveUnitFile(names[i], fileName) then
          begin
            rootIndex := ClassifyRoot(fileName);
            if rootIndex >= 0 then
                kind := FRootKinds[rootIndex]
            else
                kind := 'external';
            AItem.Dependencies.Add(names[i] + #9 + fileName + #9 + kind);
            CountRoot(rootIndex);
          end
        else
            AItem.Missing.Add(names[i]);
      end;
  finally
    names.Free;
  end;
end;

function TZPSShimBatch.WriteWrapper(const ACode, AOutputFile: string;
  AOverwrite: Boolean; out AError: string): Boolean;
var
  sl: TPascalStringList;
  dir: string;
begin
  Result := False;
  AError := '';
  if (not AOverwrite) and FileExists(AOutputFile) then
    begin
      AError := 'output exists (overwrite disabled): ' + AOutputFile;
      Exit;
    end;
  dir := ExtractFileDir(AOutputFile);
  if (dir <> '') and (not DirectoryExists(dir)) then
    begin
      if not ForceDirectories(dir) then
        begin
          AError := 'cannot create output directory: ' + dir;
          Exit;
        end;
    end;
  sl := TPascalStringList.Create;
  try
    try
      sl.AsText := ACode;
      sl.SaveToFile(AOutputFile);
      Result := True;
    except
      on e: Exception do
          AError := 'cannot write ' + AOutputFile + ': ' + e.Message;
    end;
  finally
    DisposeObject(sl);
  end;
end;

procedure TZPSShimBatch.GenerateItem(AGen: TZPSWrapperGenerator;
  AItem: TZPSShimBatchItem);
var
  src, code, err, prefix, outDir, srcFile: string;
  ok: Boolean;
  t0: Cardinal;
begin
  t0 := TThread.GetTickCount;
  AItem.Status := bsPending;
  AItem.Error := '';
  AItem.Diagnostics := '';
  { A fragment cannot be wrapped on its own: read, scan and generate through the
    unit that includes it, which is what the generated `uses` clause names. }
  srcFile := AItem.SourceFile;
  if AItem.Kind = skInclude then
      srcFile := AItem.HostFile;
  if not LoadSourceText(srcFile, src) then
    begin
      AItem.Status := bsFailed;
      AItem.Error := 'cannot read source: ' + srcFile;
      AItem.ElapsedMS := TickDelta(t0);
      Exit;
    end;

  if Trim(src) = '' then
    begin
      AItem.Status := bsEmptySource;
      AItem.Error := 'empty source file';
      AItem.ElapsedMS := TickDelta(t0);
      Exit;
    end;
  if Trim(AItem.UnitName) = '' then
    begin
      AItem.Status := bsNotUnit;
      AItem.Error := 'no unit header';
      AItem.ElapsedMS := TickDelta(t0);
      Exit;
    end;

  { Dependency matching runs before generation so the report still carries the
    library information when the parser rejects the unit. }
  ScanDependencies(AGen.Resolver, AItem, src);

  prefix := Trim(FRequest.UnitPrefix);
  if prefix = '' then
      prefix := 'Z.PascalScript.';
  outDir := ExpandFileName(FRequest.OutputDir);
  AItem.WrapUnit := prefix + AItem.UnitName + 'Wrapper';
  AItem.OutputFile := IncludeTrailingPathDelimiter(outDir) + AItem.WrapUnit + '.pas';

  code := '';
  err := '';
  ok := False;
  AGen.Diagnostics.Clear;
  try
    ok := AGen.GenerateUnitFile(srcFile, AItem.UnitName, AItem.WrapUnit,
      code, err);
  except
    on e: Exception do
      begin
        ok := False;
        err := e.ClassName + ': ' + e.Message;
      end;
  end;
  AItem.Diagnostics := AGen.Diagnostics.Text;

  if not ok then
    begin
      AItem.Status := bsFailed;
      AItem.Error := err;
      AItem.ElapsedMS := TickDelta(t0);
      Exit;
    end;

  AItem.CodeChars := Length(code);
  AItem.Classes := CountOccurrences(code, 'ARegistry.AddClass(''');
  AItem.Methods := CountOccurrences(code, 'info.AddMethodSimple(''');
  AItem.Properties := CountOccurrences(code, 'info.AddProperty(''');
  AItem.Routines := CountOccurrences(code, 'ARegistry.AddFunctionSimple(''');
  AItem.Enums := CountOccurrences(code, 'ARegistry.AddEnum(''');
  AItem.Globals := CountOccurrences(code, 'ARegistry.AddGlobal(''');

  if not WriteWrapper(code, AItem.OutputFile, FRequest.Overwrite, err) then
    begin
      AItem.Status := bsFailed;
      AItem.Error := err;
      AItem.ElapsedMS := TickDelta(t0);
      Exit;
    end;

  AItem.Status := bsOK;
  AItem.ElapsedMS := TickDelta(t0);
end;

{ Generated wrappers include Z.Define.inc by bare name. Copying the header into
  the output folder makes that folder self-sufficient: a host project can add it
  to a search path and build without knowing where the source tree lives. The
  search walks the input folders upwards, then the configured roots, because the
  header sits at the root of the code library, not next to the sources. }
procedure TZPSShimBatch.EnsureIncludeHeader;
const
  HeaderName = 'Z.Define.inc';
var
  i, depth: Integer;
  dir, candidate, src, dst: string;
  fsIn, fsOut: TFileStream;

  function ProbeDir(const ADir: string): string;
  var
    d: string;
    k: Integer;
  begin
    Result := '';
    d := ExcludeTrailingPathDelimiter(ADir);
    for k := 0 to 4 do
      begin
        if d = '' then
            Exit;
        if FileExists(IncludeTrailingPathDelimiter(d) + HeaderName) then
          begin
            Result := IncludeTrailingPathDelimiter(d) + HeaderName;
            Exit;
          end;
        d := ExcludeTrailingPathDelimiter(ExtractFileDir(d));
      end;
  end;

begin
  FIncludeNote := '';
  src := '';
  depth := FInputs.Count;
  if depth > 200 then
      depth := 200;
  for i := 0 to depth - 1 do
    begin
      candidate := FInputs[i];
      if SysUtils.DirectoryExists(candidate) then
          dir := candidate
      else
          dir := ExtractFileDir(candidate);
      src := ProbeDir(dir);
      if src <> '' then
          Break;
    end;
  if src = '' then
    for i := 0 to FRootPaths.Count - 1 do
      begin
        src := ProbeDir(FRootPaths[i]);
        if src <> '' then
            Break;
      end;
  if src = '' then
    begin
      FIncludeNote := 'include header: not found; add -Fi<library root> when compiling the wrappers';
      FDiagnostics.Add(FIncludeNote);
      Exit;
    end;
  dst := IncludeTrailingPathDelimiter(ExpandFileName(FRequest.OutputDir)) + HeaderName;
  try
    if (not FileExists(dst)) or (FileAge(dst) <> FileAge(src)) then
        begin
          { Plain TFileStream copy: no Winapi.Windows dependency, so the same
            code builds under FPC and Delphi. }
          fsIn := TFileStream.Create(src, fmOpenRead or fmShareDenyNone);
          try
            fsOut := TFileStream.Create(dst, fmCreate);
            try
              fsOut.CopyFrom(fsIn, 0);
            finally
              fsOut.Free;
            end;
          finally
            fsIn.Free;
          end;
        end;
    FIncludeNote := 'include header: ' + src;
    FDiagnostics.Add('include header copied to output: ' + src);
  except
    on e: Exception do
      begin
        FIncludeNote := 'include header: copy failed (' + e.Message + ')';
        FDiagnostics.Add(FIncludeNote);
      end;
  end;
end;

function TZPSShimBatch.WriteCombineUnit(out AError: string): Boolean;
var
  text: string;
  i: Integer;
  item: TZPSShimBatchItem;
  fileName: string;
  sl: TPascalStringList;
  dir: string;
begin
  Result := True;
  AError := '';
  if Trim(FRequest.CombineUnit) = '' then
      Exit;
  text := '';
  for i := 0 to FItems.Count - 1 do
    begin
      item := TZPSShimBatchItem(FItems[i]);
      if item.Status <> bsOK then
          Continue;
      { A wrapper whose host unit needs the Delphi RTL cannot be compiled by
        FPC. Listing it here would make the whole aggregate unbuildable under
        lazbuild, so it stays an individual file the Delphi host can use. }
      if item.DelphiOnly then
          Continue;
      if text <> '' then
          text := text + ',' + #13#10 + '  ';
      text := text + item.WrapUnit;
    end;
  if text = '' then
      Exit;
  sl := TPascalStringList.Create;
  try
    sl.Add('unit ' + SanitizeUnitName(FRequest.CombineUnit) + ';');
    sl.Add('');
    sl.Add('{ Aggregate unit generated by ShimGen batch mode.');
    sl.Add('  It declares no symbols of its own: every listed wrapper registers');
    sl.Add('  itself in its initialization section, so adding this single unit to');
    sl.Add('  a host project makes the whole batch visible to the script engine. }');
    sl.Add('');
    sl.Add('{$DEFINE FPC_DELPHI_MODE}');
    sl.Add('{$I Z.Define.inc}');
    sl.Add('');
    sl.Add('interface');
    sl.Add('');
    sl.Add('uses');
    sl.Add('  ' + text + ';');
    sl.Add('');
    sl.Add('implementation');
    sl.Add('');
    sl.Add('end.');
    sl.Add('');
    fileName := IncludeTrailingPathDelimiter(ExpandFileName(FRequest.OutputDir)) +
      SanitizeUnitName(FRequest.CombineUnit) + '.pas';
    dir := ExtractFileDir(fileName);
    if (dir <> '') and (not DirectoryExists(dir)) then
        ForceDirectories(dir);
    try
      sl.SaveToFile(fileName);
    except
      on e: Exception do
        begin
          Result := False;
          AError := 'cannot write aggregate unit: ' + e.Message;
        end;
    end;
  finally
    DisposeObject(sl);
  end;
end;

function TZPSShimBatch.DefaultReportFile: string;
begin
  if Trim(FRequest.ReportFile) <> '' then
      Exit(ExpandFileName(FRequest.ReportFile));
  Result := IncludeTrailingPathDelimiter(ExpandFileName(FRequest.OutputDir)) +
    'shimgen-batch-' + FormatDateTime('yyyymmdd-hhnnss', Now) + '.md';
end;

procedure TZPSShimBatch.AggregateMissing;
var
  i, k, j: Integer;
  item: TZPSShimBatchItem;
  name: string;
begin
  FMissingSummary.Clear;
  FMissingCounts.Clear;
  for i := 0 to FItems.Count - 1 do
    begin
      item := TZPSShimBatchItem(FItems[i]);
      for j := 0 to item.Missing.Count - 1 do
        begin
          name := item.Missing[j];
          k := FMissingSummary.IndexOf(name);
          if k < 0 then
            begin
              FMissingSummary.Add(name);
              FMissingCounts.Add('1');
            end
          else
              FMissingCounts[k] := IntToStr(StrToIntDef(FMissingCounts[k], 0) + 1);
        end;
    end;
end;

procedure TZPSShimBatch.BuildReport;
var
  md: TStringList;
  i, j, best, bestCount, IncludeCount, DelphiOnlyCount: Integer;
  order: array of Integer;
  item: TZPSShimBatchItem;
  tmp: Integer;
  tmpS: string;
begin
  IncludeCount := 0;
  DelphiOnlyCount := 0;
  for i := 0 to FItems.Count - 1 do
    begin
      if TZPSShimBatchItem(FItems[i]).Kind = skInclude then
          Inc(IncludeCount);
      if TZPSShimBatchItem(FItems[i]).DelphiOnly then
          Inc(DelphiOnlyCount);
    end;
  { Most referenced unresolved unit first: that is the root the user probably
    forgot to configure. }
  SetLength(order, FMissingSummary.Count);
  for i := 0 to FMissingSummary.Count - 1 do
      order[i] := i;
  for i := 0 to High(order) - 1 do
    begin
      best := i;
      bestCount := StrToIntDef(FMissingCounts[order[i]], 0);
      for j := i + 1 to High(order) do
        if StrToIntDef(FMissingCounts[order[j]], 0) > bestCount then
          begin
            best := j;
            bestCount := StrToIntDef(FMissingCounts[order[j]], 0);
          end;
      if best <> i then
        begin
          tmp := order[i];
          order[i] := order[best];
          order[best] := tmp;
        end;
    end;

  md := TStringList.Create;
  try
    md.Add('# ShimGen batch report');
    md.Add('');
    md.Add('- finished: ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));
    md.Add('- elapsed_ms: ' + IntToStr(FElapsedMS));
    md.Add('- inputs: ' + IntToStr(FInputs.Count) + ' file(s) from "' +
      FRequest.InputPaths + '"');
    md.Add('- include fragments: ' + IntToStr(IncludeCount) + ' of ' +
      IntToStr(FItems.Count) + ' item(s)');
    md.Add('- output_dir: ' + ExpandFileName(FRequest.OutputDir));
    md.Add('- unit_prefix: ' + FRequest.UnitPrefix);
    if Trim(FRequest.CombineUnit) <> '' then
        md.Add('- combine_unit: ' + FRequest.CombineUnit);
    if DelphiOnlyCount > 0 then
        md.Add('- delphi-only wrappers: ' + IntToStr(DelphiOnlyCount) + ' of ' +
          IntToStr(FItems.Count) + ' item(s); kept out of the aggregate unit ' +
          'because their host units need the Delphi RTL');
    if FIncludeNote <> '' then
        md.Add('- ' + FIncludeNote);
    md.Add('- indexed: units=' + IntToStr(FIndexedUnits) + ' classes=' +
      IntToStr(FIndexedClasses));
    md.Add('- result: ' + SummaryLine);
    md.Add('');
    md.Add('## System library match');
    md.Add('');
    md.Add('| root | kind | resolved units |');
    md.Add('| --- | --- | --- |');
    for i := 0 to FRootPaths.Count - 1 do
        md.Add('| ' + FRootPaths[i] + ' | ' + FRootKinds[i] + ' | ' +
          IntToStr(FRootHits[i]) + ' |');
    md.Add('');
    md.Add('## Unresolved units');
    md.Add('');
    if FMissingSummary.Count = 0 then
        md.Add('None: every referenced unit was found in the configured roots.')
    else
      begin
        md.Add('| unit | references |');
        md.Add('| --- | --- |');
        for i := 0 to High(order) do
          begin
            tmpS := FMissingSummary[order[i]];
            md.Add('| ' + tmpS + ' | ' + FMissingCounts[order[i]] + ' |');
          end;
        md.Add('');
        md.Add('A name listed here is either an RTL unit outside the configured');
        md.Add('roots (enable IncludeRuntimeSources) or a unit that is not part');
        md.Add('of this source tree yet. Generation still runs; the wrapper may');
        md.Add('reference types it could not resolve.');
      end;
    md.Add('');
    md.Add('## Items');
    md.Add('');
    md.Add('| # | status | via | fpc | unit | wrapper | cls | mth | prop | rout | enum | glob | chars | ms | missing | error | source |');
    md.Add('| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |');
    for i := 0 to FItems.Count - 1 do
      begin
        item := TZPSShimBatchItem(FItems[i]);
        md.Add(Format('| %d | %s | %s | %s | %s | %s | %d | %d | %d | %d | %d | %d | %d | %d | %d | %s | %s |',
          [item.Index, item.StatusTag, item.KindTag, item.FpcTag, item.UnitName,
           item.WrapUnit,
           item.Classes, item.Methods, item.Properties, item.Routines,
           item.Enums, item.Globals, item.CodeChars, item.ElapsedMS,
           item.Missing.Count, Trim(item.Error), item.SourceFile]));
      end;
    md.Add('');
    FReportText := md.Text;
  finally
    md.Free;
  end;
  SetLength(order, 0);
end;

procedure TZPSShimBatch.WriteReportFiles;
var
  sl: TPascalStringList;
  dir, tsvFile: string;
  i: Integer;
  item: TZPSShimBatchItem;
  lines: TStringList;
begin
  FReportFile := DefaultReportFile;
  dir := ExtractFileDir(FReportFile);
  if (dir <> '') and (not DirectoryExists(dir)) then
      ForceDirectories(dir);

  sl := TPascalStringList.Create;
  try
    sl.Text := FReportText;
    try
      sl.SaveToFile(FReportFile);
    except
      on e: Exception do
          FDiagnostics.Add('cannot write report: ' + e.Message);
    end;
  finally
    DisposeObject(sl);
  end;

  { A tab separated twin of the item table: spreadsheets and diff tools read it
    without a markdown parser. }
  tsvFile := ChangeFileExt(FReportFile, '.tsv');
  lines := TStringList.Create;
  try
    lines.Add('index' + #9 + 'status' + #9 + 'via' + #9 + 'fpc' + #9 + 'unit' + #9 + 'wrapper' + #9 +
      'output' + #9 + 'classes' + #9 + 'methods' + #9 + 'properties' + #9 +
      'routines' + #9 + 'enums' + #9 + 'globals' + #9 + 'chars' + #9 +
      'elapsed_ms' + #9 + 'missing' + #9 + 'error' + #9 + 'source');
    for i := 0 to FItems.Count - 1 do
      begin
        item := TZPSShimBatchItem(FItems[i]);
        lines.Add(IntToStr(item.Index) + #9 + item.StatusTag + #9 +
          item.KindTag + #9 + item.FpcTag + #9 +
          item.UnitName + #9 + item.WrapUnit + #9 + item.OutputFile + #9 +
          IntToStr(item.Classes) + #9 + IntToStr(item.Methods) + #9 +
          IntToStr(item.Properties) + #9 + IntToStr(item.Routines) + #9 +
          IntToStr(item.Enums) + #9 + IntToStr(item.Globals) + #9 +
          IntToStr(item.CodeChars) + #9 + IntToStr(item.ElapsedMS) + #9 +
          item.MissingText + #9 +
          StringReplace(item.Error, #9, ' ', [rfReplaceAll]) + #9 +
          item.SourceFile);
      end;
    try
      lines.SaveToFile(tsvFile);
    except
      on e: Exception do
          FDiagnostics.Add('cannot write tsv report: ' + e.Message);
    end;
  finally
    lines.Free;
  end;
end;

function TZPSShimBatch.Run: Boolean;
var
  err, searchPath: string;
  gen: TZPSWrapperGenerator;
  i: Integer;
  item: TZPSShimBatchItem;
begin
  Result := False;
  FFatalError := '';
  FReportText := '';
  FSummaryText := '';
  FElapsedMS := 0;
  FIndexedUnits := 0;
  FIndexedClasses := 0;
  FCancelled := False;
  FItems.Clear;
  FGeneratedUnits.Clear;
  FMissingSummary.Clear;
  FMissingCounts.Clear;
  FDiagnostics.Clear;
  FStartTick := TThread.GetTickCount;

  if Trim(FRequest.InputPaths) = '' then
    begin
      FFatalError := 'input paths cannot be empty';
      Exit;
    end;
  if Trim(FRequest.OutputDir) = '' then
      FRequest.OutputDir := GetCurrentDir;
  if Trim(FRequest.UnitPrefix) = '' then
      FRequest.UnitPrefix := 'Z.PascalScript.';

  Progress('collect', 'begin inputs=' + FRequest.InputPaths);
  if not CollectInputs(err) then
    begin
      FFatalError := err;
      Progress('failed', err);
      Exit;
    end;
  Progress('collect', 'files=' + IntToStr(FInputs.Count));
  if (FRequest.MaxItems > 0) and (FInputs.Count > FRequest.MaxItems) then
    begin
      while FInputs.Count > FRequest.MaxItems do
          FInputs.Delete(FInputs.Count - 1);
      FDiagnostics.Add('input limited to ' + IntToStr(FRequest.MaxItems) + ' file(s)');
      Progress('collect', 'limited to ' + IntToStr(FInputs.Count) + ' file(s)');
    end;

  if not BuildItems(err) then
    begin
      FFatalError := err;
      Progress('failed', err);
      Exit;
    end;
  MarkDuplicates;

  if not BuildSearchRoots(searchPath, err) then
    begin
      FFatalError := err;
      Progress('failed', err);
      Exit;
    end;

  gen := TZPSWrapperGenerator.Create;
  try
    { The generator owns the index; the batch reports its counters and reuses
      the same resolver for dependency matching, so one build serves both. }
    gen.Resolver.SearchPath := searchPath;
    Progress('index', 'begin roots=' + IntToStr(FRootPaths.Count));
    try
      gen.Resolver.BuildIndex;
    except
      on e: Exception do
        begin
          FFatalError := 'index build failed: ' + e.Message;
          Progress('failed', FFatalError);
          Exit;
        end;
    end;
    FIndexedUnits := gen.Resolver.IndexedUnits;
    FIndexedClasses := gen.Resolver.IndexedClasses;
    Progress('index', Format('units=%d classes=%d',
      [FIndexedUnits, FIndexedClasses]));

    for i := 0 to FItems.Count - 1 do
      begin
        if FCancelled then
          begin
            FFatalError := 'cancelled';
            Progress('cancel', 'batch cancelled at item ' + IntToStr(i + 1));
            Exit;
          end;
        item := TZPSShimBatchItem(FItems[i]);
        if item.Status = bsDuplicate then
          begin
            Progress('item', Format('%d/%d duplicate %s',
              [i + 1, FItems.Count, item.UnitName]));
            Continue;
          end;
        if item.Status = bsNotUnit then
          begin
            Progress('item', Format('%d/%d not-unit %s',
              [i + 1, FItems.Count, ExtractFileName(item.SourceFile)]));
            Continue;
          end;
        if item.Status = bsIncludeOrphan then
          begin
            Progress('item', Format('%d/%d include-orphan %s',
              [i + 1, FItems.Count, ExtractFileName(item.SourceFile)]));
            Continue;
          end;
        if item.Status = bsFailed then
          begin
            Progress('item', Format('%d/%d failed %s',
              [i + 1, FItems.Count, ExtractFileName(item.SourceFile)]));
            Continue;
          end;
        GenerateItem(gen, item);
        if item.Status = bsOK then
            FGeneratedUnits.Add(item.WrapUnit);
        Progress('item', Format('%d/%d %s %s ms=%d',
          [i + 1, FItems.Count, item.StatusTag, item.UnitName, item.ElapsedMS]));
      end;
  finally
    DisposeObject(gen);
  end;

  FElapsedMS := TickDelta(FStartTick);

  { A generated wrapper includes Z.Define.inc by bare name. Put a copy beside
    the wrappers so the output folder compiles with no compiler switch at all;
    the caller can still override it with -Fi. }
  EnsureIncludeHeader;

  { Aggregate and report are best effort: a failure there must not hide the
    per-item result the user already sees. }
  if not WriteCombineUnit(err) then
      FDiagnostics.Add(err);

  AggregateMissing;
  BuildReport;
  WriteReportFiles;
  FSummaryText := SummaryLine;
  Progress('done', SummaryLine);
  Result := True;
end;

end.
