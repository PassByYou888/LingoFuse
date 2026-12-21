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
  Unit: Z.PascalScript.UnitResolver
  Layer: source location and unit graph discovery
  Purpose: finds a Pascal unit by name or by a class declared inside it, then
           lets TParsingEngine recursively load the uses closure.
  Notes:
    - The index is source based, not RTTI based, so it works for VCL/FPC/Lazarus
      sources even when no compiled DCU/PPU is available.
    - Duplicate unit or class names are reported instead of silently choosing.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.UnitResolver;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, StrUtils, Classes, Z.Core, Z.ListEngine, Z.PascalStrings,
  Z.UPascalStrings;

type
  TZPSUnitResolver = class(TCore_Object_Intermediate)
  private
    FSearchPaths: TStringList;
    FExtensions: TStringList;
    FUnitHash: THashList;
    FClassHash: THashList;
    FDiagnostics: TPascalStringList;
    FIndexed: Boolean;
    FIndexCache: TStringList;
    FIndexCacheIndex: THashList;
    FSeenFiles: TStringList;
    FIncludeCache: TStringList;
    FIncludeTree: TStringList;
    FIncludeTreeBuilt: Boolean;
    FMacroAliases: TStringList;
    FUseIndexCache: Boolean;
    FCurrentUnitName: string;
    FCurrentClasses: TStringList;
    FCacheHits: Integer;
    FCacheMisses: Integer;
    FScanFiles: Integer;
    FScanStart: UInt64;
    procedure SetSearchPath(const AValue: string);
    function GetSearchPath: string;
    function GetIndexedUnits: Integer;
    function GetIndexedClasses: Integer;
    function GetIndexCacheFile: string;
    procedure ScanDirectory(const ADir: string);
    function IsSkippedSourceDir(const AName: string): Boolean;
    procedure IndexFile(const AFileName: string);
    procedure IndexFileCached(const AFileName: string; ASize: Int64;
      AStamp: Integer);
    procedure ApplyCachedFile(const AFileName, ARecord: string);
    procedure AddClassUnit(const AClassName, AUnitName: string);
    procedure AddUnitFile(const AUnitName, AFileName: string);
    function GetUnitFile(const AUnitName: string): string;
    procedure FreeUnitPath(p: Pointer);
    procedure FreeClassUnitList(p: Pointer);
    function GetClassUnitList(const AClassName: string;
      ACreate: Boolean): TStringList;
    procedure LoadIndexCache;
    procedure SaveIndexCache;
    procedure BuildMapsFromCache;
    function ExtractUnitName(const AText: string): string;
    procedure ExtractClassNames(const AText, AUnitName: string);
    function ExpandIncludes(const AText, AFileName: string;
      ADepth: Integer): string;
    function ExpandMacroAliases(const AText: string): string;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure AddSearchPath(const APath: string);
    function BuildIndex: Boolean;
    function ResolveUnitFile(const AUnitName: string; out AFileName: string): Boolean;
    { AClassName may be "TForm" or "Vcl.Forms.TForm". The qualified form must
      name an owner unit that actually contains the class; it is the deterministic
      escape hatch when several units declare the same class name. }
    function FindClassUnit(const AClassName: string; out AUnitName, AFileName: string;
      out AAmbiguous: Boolean): Boolean;
    { Returns every indexed owner unit for a class name, in search-path order.
      The caller can show these candidates instead of silently choosing one. }
    function ClassCandidates(const AClassName: string; AOut: TStrings): Integer;
    function ReadUnitText(const AUnitName: string; out AFileName, AText: string): Boolean;
    property SearchPaths: TStringList read FSearchPaths;
    property Extensions: TStringList read FExtensions;
    property Diagnostics: TPascalStringList read FDiagnostics;
    property Indexed: Boolean read FIndexed;
    property IndexedUnits: Integer read GetIndexedUnits;
    property IndexedClasses: Integer read GetIndexedClasses;
    property SearchPath: string read GetSearchPath write SetSearchPath;
  end;

{ Discovers the host compiler's own source roots. On FPC it looks for
  Lazarus/LCL and the matching FPC source tree; on Delphi it looks for the
  selected Studio installation. ZPS_SOURCE_PATH overrides discovery. }
function ZPSDefaultSourceSearchPath: string;

implementation

const
  { Delphi ships its RTL and VCL as unit scopes (`System.SysUtils.pas`,
    `Vcl.Forms.pas`, `Winapi.Windows.pas`), while source code keeps referring to
    the short name. Probing these prefixes before giving up keeps a Studio source
    tree usable as a search root next to an FPC one. }
  ZPSUnitScopePrefixes: array[0..7] of string = (
    'System.', 'System.Win.', 'Winapi.', 'Vcl.', 'Vcl.Imaging.',
    'Data.', 'Data.Win.', 'FMX.');

constructor TZPSUnitResolver.Create;
begin
  inherited Create;
  FSearchPaths := TStringList.Create;
  FSearchPaths.CaseSensitive := False;
  FExtensions := TStringList.Create;
  FExtensions.CaseSensitive := False;
  FExtensions.Add('.pas');
  FExtensions.Add('.pp');
  FExtensions.Add('.p');
  FUnitHash := THashList.Create;
  FUnitHash.IgnoreCase := True;
  FUnitHash.AutoFreeData := True;
  FUnitHash.OnFreePtr := FreeUnitPath;
  FClassHash := THashList.Create;
  FClassHash.IgnoreCase := True;
  FClassHash.AutoFreeData := True;
  FClassHash.OnFreePtr := FreeClassUnitList;
  FDiagnostics := TPascalStringList.Create;
  FIndexCache := TStringList.Create;
  FIndexCache.CaseSensitive := False;
  FIndexCache.NameValueSeparator := #9;
  FIndexCacheIndex := THashList.Create;
  FIndexCacheIndex.IgnoreCase := True;
  FSeenFiles := TStringList.Create;
  FSeenFiles.CaseSensitive := False;
  FSeenFiles.Sorted := True;
  FSeenFiles.Duplicates := dupIgnore;
  FIncludeCache := TStringList.Create;
  FIncludeCache.CaseSensitive := False;
  { Delphi raises "Operation not allowed on sorted list" when an existing
    name/value entry is overwritten. Include resolution legitimately refreshes
    an entry when a file disappears, so keep this list unsorted. }
  FIncludeCache.Sorted := False;
  FIncludeCache.Duplicates := dupIgnore;
  FIncludeTree := TStringList.Create;
  FIncludeTree.CaseSensitive := False;
  FIncludeTree.Sorted := False;
  FIncludeTree.Duplicates := dupIgnore;
  FIncludeTreeBuilt := False;
  FCurrentClasses := TStringList.Create;
  FMacroAliases := TStringList.Create;
  FMacroAliases.CaseSensitive := False;
  FMacroAliases.Sorted := True;
  FMacroAliases.Duplicates := dupIgnore;
  FCurrentClasses.CaseSensitive := False;
  FUseIndexCache := True;
  FIndexed := False;
end;

destructor TZPSUnitResolver.Destroy;
begin
  DisposeObject(FSearchPaths);
  DisposeObject(FExtensions);
  DisposeObject(FUnitHash);
  DisposeObject(FClassHash);
  DisposeObject(FDiagnostics);
  DisposeObject(FIndexCache);
  DisposeObject(FIndexCacheIndex);
  DisposeObject(FSeenFiles);
  DisposeObject(FIncludeCache);
  DisposeObject(FIncludeTree);
  DisposeObject(FCurrentClasses);
  DisposeObject(FMacroAliases);
  inherited Destroy;
end;

procedure TZPSUnitResolver.Clear;
begin
  FUnitHash.Clear;
  FClassHash.Clear;
  FIncludeCache.Clear;
  FIncludeTree.Clear;
  FIncludeTreeBuilt := False;
  FMacroAliases.Clear;
  FDiagnostics.Clear;
  FIndexed := False;
end;

procedure TZPSUnitResolver.AddSearchPath(const APath: string);
var
  p: string;
begin
  p := Trim(APath);
  if p = '' then
      Exit;
  p := ExpandFileName(p);
  if FSearchPaths.IndexOf(p) < 0 then
      FSearchPaths.Add(p);
  FIndexed := False;
end;

procedure TZPSUnitResolver.SetSearchPath(const AValue: string);
var
  sl: TStringList;
  i: Integer;
begin
  FSearchPaths.Clear;
  sl := TStringList.Create;
  try
    sl.Delimiter := ';';
    sl.StrictDelimiter := True;
    sl.DelimitedText := AValue;
    for i := 0 to sl.Count - 1 do
        AddSearchPath(sl[i]);
  finally
    sl.Free;
  end;
  FIndexed := False;
end;

function TZPSUnitResolver.GetSearchPath: string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to FSearchPaths.Count - 1 do
    begin
      if i > 0 then
          Result := Result + ';';
      Result := Result + FSearchPaths[i];
    end;
end;

function TZPSUnitResolver.GetIndexedUnits: Integer;
begin
  Result := FUnitHash.Count;
end;

function TZPSUnitResolver.GetIndexedClasses: Integer;
begin
  Result := FClassHash.Count;
end;

function TZPSUnitResolver.IsSkippedSourceDir(const AName: string): Boolean;
const
  SKIP = '|units|lib|tests|test|examples|example|demo|demos|docs|doc|' +
    'cocoaint|cocoa|carbon|pascocoa|appkit|qt|qt5|qt6|gtk|gtk1|gtk2|gtk3|' +
    'fpgtk|gnome|gnome1|android|ios|iosxlocale|darwin|palmos|palmunits|' +
    'wince|winceunits|win95|win16|winunits-jedi|os2|os2units|os4units|amiga|' +
    'amicommon|amunits|ami-extra|aros|arosunits|morphos|morphunits|haiku|' +
    'wii|nds|libndsfpc|gba|libgbafpc|psp|java|jvm|jni|wasm|webidl|objcrtl|' +
    'univint|x11|svgalib|ggi|ptc|xforms|tosunits|a52|hermes|aix|atari|' +
    'beos|embedded|freebsd|linux|netware|nintendo|qnx|solaris|symbian|unix|' +
    'bsd|dragonfly|emx|go32v2|macos|msdos|nativent|netbsd|netwlibc|openbsd|' +
    'watcom|aarch64|arm|avr|i386|i8086|m68k|mips|mipsel|powerpc|powerpc64|' +
    'sparc|sparc64|x86_64|tutorial|tutorials|sample|samples|';
begin
  Result := (AName <> '') and
    ((AName[1] = '.') or
     (Pos('|' + LowerCase(AName) + '|', SKIP) > 0));
end;

procedure TZPSUnitResolver.ScanDirectory(const ADir: string);
var
  rec: TSearchRec;
  i: Integer;
begin
  for i := 0 to FExtensions.Count - 1 do
    begin
      if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*' + FExtensions[i],
        faAnyFile, rec) = 0 then
        try
          repeat
            if (rec.Attr and faDirectory) = 0 then
                IndexFileCached(IncludeTrailingPathDelimiter(ADir) + rec.Name,
                  rec.Size, rec.Time);
          until FindNext(rec) <> 0;
        finally
          FindClose(rec);
        end;
    end;
  if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*', faDirectory, rec) = 0 then
    try
      repeat
        if ((rec.Attr and faDirectory) <> 0) and (rec.Name <> '.') and
          (rec.Name <> '..') and (not IsSkippedSourceDir(rec.Name)) then
            ScanDirectory(IncludeTrailingPathDelimiter(ADir) + rec.Name);
      until FindNext(rec) <> 0;
    finally
      FindClose(rec);
    end;
end;

function TZPSUnitResolver.ExtractUnitName(const AText: string): string;
var
  sl: TStringList;
  i, p: Integer;
  line: string;
begin
  Result := '';
  sl := TStringList.Create;
  try
    sl.Text := AText;
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if SameText(Copy(line, 1, 5), 'unit ') then
          begin
            line := Trim(Copy(line, 6, Length(line) - 5));
            p := Pos(';', line);
            if p > 0 then
                line := Trim(Copy(line, 1, p - 1));
            Result := line;
            Exit;
          end;
      end;
  finally
    sl.Free;
  end;
end;

procedure TZPSUnitResolver.ExtractClassNames(const AText, AUnitName: string);
var
  i, j, L, eqPos, startPos, afterClass, idx: Integer;
  cls, rest: string;
  existing: string;
begin
  { A class declaration is recognized as `Name = class` or
    `Name = class(Base)`. `class of`, `class function`, and `class var`
    are explicitly rejected so method modifiers are not mistaken for types. }
  L := Length(AText);
  i := 1;
  while i <= L do
    begin
      if (AText[i] = '=') then
        begin
          eqPos := i;
          j := eqPos - 1;
          while (j >= 1) and (AText[j] in [' ', #9, #13, #10]) do
              Dec(j);
          startPos := j;
          while (startPos >= 1) and (AText[startPos] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Dec(startPos);
          Inc(startPos);
          cls := Trim(Copy(AText, startPos, j - startPos + 1));
          afterClass := eqPos + 1;
          while (afterClass <= L) and (AText[afterClass] in [' ', #9, #13, #10]) do
              Inc(afterClass);
          if (cls <> '') and (afterClass <= L) and
            (SameText(Copy(AText, afterClass, 5), 'class')) then
            begin
              rest := LowerCase(Trim(Copy(AText, afterClass + 5, 24)));
              if (Pos('of ', rest) = 1) or (Pos('function', rest) = 1) or
                (Pos('procedure', rest) = 1) or (Pos('var', rest) = 1) or
                (Pos('property', rest) = 1) or (Pos('operator', rest) = 1) or
                (Pos('helper', rest) = 1) or (Pos('constructor', rest) = 1) or
                (Pos('destructor', rest) = 1) then
                  begin
                    i := eqPos + 1;
                    Continue;
                  end;
              if (rest = '') or (rest[1] in ['(', ';']) or
                (Pos('private', rest) = 1) or (Pos('protected', rest) = 1) or
                (Pos('public', rest) = 1) or (Pos('published', rest) = 1) or
                (Pos('strict', rest) = 1) or (Pos('end', rest) = 1) then
                begin
                  if FCurrentClasses.IndexOf(cls) < 0 then
                      FCurrentClasses.Add(cls);
                  AddClassUnit(cls, AUnitName);
                end;
            end;
          i := eqPos + 1;
        end
      else
          Inc(i);
    end;
end;

function TZPSUnitResolver.ExpandIncludes(const AText, AFileName: string;
  ADepth: Integer): string;
{ Expands include directives (I / INCLUDE). FPC keeps many class
  declarations in include files (Classes declares TComponent in classesh.inc),
  so indexing or parsing only the main .pp misses entire hierarchies. Relative
  names are resolved against the including file; missing includes stay in the
  text so the parser reports the real directive. }
var
  i, p, q, k, pp: Integer;
  directive, token, name, path, subText: string;
  sl: TStringList;
  sb: TStringBuilder;

  procedure ScanIncludeDir(const ADir: string; ADepth: Integer);
  var
    sr: TSearchRec;
    candidate, existing, lowCandidate: string;
  begin
    if (ADepth > 10) or (not DirectoryExists(ADir)) then
        Exit;
    if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*.inc',
      faAnyFile, sr) = 0 then
      try
        repeat
          if (sr.Attr and faDirectory) = 0 then
            begin
              candidate := IncludeTrailingPathDelimiter(ADir) + sr.Name;
              existing := FIncludeTree.Values[sr.Name];
              lowCandidate := LowerCase(candidate);
              { Prefer the Windows-specific copy when one tree ships several
                platform variants under the same include name. }
              if (existing = '') or
                ((Pos('\win\', lowCandidate) > 0) or
                 (Pos('\win64\', lowCandidate) > 0)) then
                  FIncludeTree.Values[sr.Name] := candidate;
            end;
        until FindNext(sr) <> 0;
      finally
        FindClose(sr);
      end;
    if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*',
      faDirectory, sr) = 0 then
      try
        repeat
          if ((sr.Attr and faDirectory) <> 0) and (sr.Name <> '') and
            (sr.Name[1] <> '.') and
            (not SameText(sr.Name, 'units')) and
            (not SameText(sr.Name, 'lib')) and
            (not IsSkippedSourceDir(sr.Name)) then
              ScanIncludeDir(IncludeTrailingPathDelimiter(ADir) + sr.Name,
                ADepth + 1);
        until FindNext(sr) <> 0;
      finally
        FindClose(sr);
      end;
  end;

  procedure BuildIncludeTree;
  var
    i: Integer;
    t0: UInt64;
  begin
    if FIncludeTreeBuilt then
        Exit;
    t0 := TThread.GetTickCount;
    for i := 0 to FSearchPaths.Count - 1 do
        ScanIncludeDir(FSearchPaths[i], 0);
    FIncludeTreeBuilt := True;
    if GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '' then
        WriteLn('IDXTRACE include tree files=', FIncludeTree.Count,
          ' ms=', TThread.GetTickCount - t0);
  end;

  function ResolveInclude(const AName, ABaseFile: string): string;
  var
    baseDir, candidate, cached, normalized, suffix, p, cacheKey: string;
    i: Integer;
  begin
    Result := '';
    if (AName = '') or (Pos('%', AName) > 0) then
        Exit;
    normalized := StringReplace(AName, '/', PathDelim, [rfReplaceAll]);
    { The same include name can resolve differently next to different units,
      so the cache key must carry the including file. }
    cacheKey := ABaseFile + '|' + AName;
    cached := FIncludeCache.Values[cacheKey];
    if cached <> '' then
      begin
        if FileExists(cached) then
            Exit(cached);
        FIncludeCache.Delete(FIncludeCache.IndexOfName(cacheKey));
      end;
    if ((Length(normalized) >= 2) and (normalized[2] = ':')) or
      (Copy(normalized, 1, 1) = PathDelim) then
        candidate := normalized
    else
      begin
        baseDir := ExtractFileDir(ABaseFile);
        candidate := baseDir + PathDelim + normalized;
      end;
    if FileExists(candidate) then
        Result := candidate;
    if Result = '' then
      begin
        if ExtractFileExt(candidate) = '' then
          begin
            if FileExists(candidate + '.inc') then
                Result := candidate + '.inc'
            else if FileExists(candidate + '.pp') then
                Result := candidate + '.pp'
            else if FileExists(candidate + '.pas') then
                Result := candidate + '.pas';
          end;
      end;
    if Result = '' then
      begin
        BuildIncludeTree;
        suffix := PathDelim + normalized;
        if Pos(PathDelim, normalized) > 0 then
          begin
            { A bare filename fallback would make `sdf/fpmake.inc` resolve
              back to the including fpmake.inc and expand exponentially.
              Match the relative suffix instead, and never self-include. }
            for i := 0 to FIncludeTree.Count - 1 do
              begin
                p := FIncludeTree.ValueFromIndex[i];
                if (p <> '') and (not SameText(p, ABaseFile)) and
                  (Length(p) >= Length(suffix)) and
                  SameText(Copy(p, Length(p) - Length(suffix) + 1,
                    Length(suffix)), suffix) then
                  begin
                    Result := p;
                    Break;
                  end;
              end;
          end
        else
            Result := FIncludeTree.Values[ExtractFileName(normalized)];
      end;
    if SameText(Result, ABaseFile) then
        Result := '';
    if Result <> '' then
        FIncludeCache.Values[cacheKey] := Result;
  end;

begin
  Result := '';
  if ADepth = 0 then
      FMacroAliases.Clear;
  if ADepth > 8 then
      Exit(AText);
  sb := TStringBuilder.Create;
  try
    i := 1;
    while i <= Length(AText) do
      begin
        p := PosEx('{$', AText, i);
        if p = 0 then
          begin
            sb.Append(Copy(AText, i, Length(AText) - i + 1));
            Break;
          end;
        sb.Append(Copy(AText, i, p - i));
        q := PosEx('}', AText, p + 2);
        if q = 0 then
          begin
            sb.Append(Copy(AText, p, Length(AText) - p + 1));
            Break;
          end;
        directive := Trim(Copy(AText, p + 2, q - p - 2));
        k := 1;
        while (k <= Length(directive)) and
          not (directive[k] in [' ', #9, #10, #13]) do
            Inc(k);
        token := UpperCase(Copy(directive, 1, k - 1));
        if (token = 'I') or (token = 'INCLUDE') then
          begin
            name := Trim(Copy(directive, k, Length(directive) - k + 1));
            if (name <> '') and (name[1] <> '+') and (name[1] <> '-') then
              begin
                path := ResolveInclude(name, AFileName);
                if path <> '' then
                  begin
                    sl := TStringList.Create;
                    try
                      try
                        sl.LoadFromFile(path);
                        subText := ExpandIncludes(sl.Text, path, ADepth + 1);
                        sb.Append(subText);
                        i := q + 1;
                        Continue;
                      except
                        on E: Exception do
                            FDiagnostics.Add('include read failed: ' + path +
                              ': ' + E.Message);
                      end;
                    finally
                      sl.Free;
                    end;
                  end;
              end;
          end
        else if token = 'DEFINE' then
          begin
            { FPC macro aliases use a DEFINE directive that maps one identifier
              to another. Without expansion the declaration becomes a bogus
              class whose name only exists as a preprocessor token. }
            name := Trim(Copy(directive, k, Length(directive) - k + 1));
            pp := Pos(':=', name);
            if pp > 1 then
              begin
                subText := Trim(Copy(name, 1, pp - 1));
                path := Trim(Copy(name, pp + 2, Length(name) - pp - 1));
                if (subText <> '') and (path <> '') and
                  (FMacroAliases.IndexOfName(subText) < 0) then
                    FMacroAliases.Add(subText + '=' + path);
              end;
          end;
        sb.Append(Copy(AText, p, q - p + 1));
        i := q + 1;
      end;
    Result := sb.ToString;
    if ADepth = 0 then
        Result := ExpandMacroAliases(Result);
  finally
    sb.Free;
  end;
end;

{ Rewrites identifier tokens according to FPC macro DEFINE aliases. This is
  deliberately textual: the parser needs stable type names, while macro syntax
  is otherwise noise. Several passes handle aliases that point at aliases. }
function TZPSUnitResolver.ExpandMacroAliases(const AText: string): string;
var
  pass, i, len, start: Integer;
  sb: TStringBuilder;
  token, aliasValue, current: string;
  changed: Boolean;

  function IsIdentChar(const C: Char): Boolean;
  begin
    Result := (C in ['A'..'Z', 'a'..'z', '0'..'9', '_']);
  end;

begin
  Result := AText;
  if FMacroAliases.Count = 0 then
      Exit;
  for pass := 1 to 4 do
    begin
      changed := False;
      current := Result;
      sb := TStringBuilder.Create;
      try
        i := 1;
        len := Length(current);
        while i <= len do
          begin
            if IsIdentChar(current[i]) and
              ((i = 1) or (not IsIdentChar(current[i - 1]))) then
              begin
                start := i;
                while (i <= len) and IsIdentChar(current[i]) do
                    Inc(i);
                token := Copy(current, start, i - start);
                aliasValue := FMacroAliases.Values[token];
                if aliasValue <> '' then
                  begin
                    sb.Append(aliasValue);
                    changed := True;
                  end
                else
                    sb.Append(token);
              end
            else
              begin
                sb.Append(current[i]);
                Inc(i);
              end;
          end;
        Result := sb.ToString;
      finally
        sb.Free;
      end;
      if not changed then
          Break;
    end;
end;

procedure TZPSUnitResolver.IndexFile(const AFileName: string);
var
  text, unitName: string;
  sl: TStringList;
  t0: UInt64;
begin
  FCurrentUnitName := '';
  FCurrentClasses.Clear;
  if GetEnvironmentVariable('ZPS_INDEX_TRACE_FILE') <> '' then
      WriteLn('IDXTRACE begin ', AFileName);
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(AFileName);
    except
      on E: Exception do
        begin
          FDiagnostics.Add('index read failed: ' + AFileName + ': ' + E.Message);
          Exit;
        end;
    end;
    t0 := TThread.GetTickCount;
    text := ExpandIncludes(sl.Text, AFileName, 0);
    if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
      ((TThread.GetTickCount - t0) > 200) then
        WriteLn('IDXTRACE expand file=', AFileName, ' ms=',
          TThread.GetTickCount - t0, ' text=', Length(text));
    if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
      (Length(text) > 1000000) then
        WriteLn('IDXTRACE big text file=', AFileName, ' len=', Length(text));
  finally
    sl.Free;
  end;
  unitName := ExtractUnitName(text);
  if unitName = '' then
    begin
      FDiagnostics.Add('skip unit without unit header: ' + AFileName);
      Exit;
    end;
  FCurrentUnitName := unitName;
  AddUnitFile(unitName, ExpandFileName(AFileName));
  ExtractClassNames(text, unitName);
end;

function TZPSUnitResolver.GetIndexCacheFile: string;
var
  baseDir, key: string;
  h: THash;
begin
  Result := '';
  if not FUseIndexCache then
      Exit;
  { ZPS_INDEX_CACHE_DIR lets a host keep the index inside its own workspace
    (this repository uses tst\cache) instead of %LOCALAPPDATA%. The default
    stays per-user so unrelated projects do not fight over the same file. }
  baseDir := GetEnvironmentVariable('ZPS_INDEX_CACHE_DIR');
  if baseDir = '' then
      baseDir := GetEnvironmentVariable('LOCALAPPDATA');
  if baseDir = '' then
      baseDir := GetEnvironmentVariable('TEMP');
  if baseDir = '' then
      Exit;
  baseDir := IncludeTrailingPathDelimiter(baseDir) + 'ZPS' + PathDelim +
    'UnitIndex';
  key := GetSearchPath + #10 + FExtensions.Text;
  if key = '' then
      h := 0
  else
      h := Get_CRC32(PByte(@key[1]), Length(key));
  Result := IncludeTrailingPathDelimiter(baseDir) + 'idx_' +
    IntToHex(h, 8) + '.cache';
end;

procedure TZPSUnitResolver.LoadIndexCache;
var
  cacheFile, line, path, valueText: string;
  sl, parts: TStringList;
  i, p: Integer;
begin
  FIndexCache.Clear;
  FIndexCacheIndex.Clear;
  cacheFile := GetIndexCacheFile;
  if (cacheFile = '') or (not FileExists(cacheFile)) then
      Exit;
  sl := TStringList.Create;
  parts := TStringList.Create;
  try
    try
      sl.LoadFromFile(cacheFile);
    except
      Exit;
    end;
    parts.Delimiter := '|';
    parts.StrictDelimiter := True;
    { Include expansion changes which classes belong to a unit, so an older
      cache that only saw the main .pp file must not be reused. }
    if (sl.Count = 0) or (sl[0] <> 'ZPSIDX9') then
        Exit;
    for i := 1 to sl.Count - 1 do
      begin
        line := sl[i];
        if Copy(line, 1, 2) <> 'S' + #9 then
            Continue;
        { Line layout is S<TAB>path<TAB>size|stamp|unit|classes. Split the
          path and the value at the only two tabs, then validate the value's
          own pipe-separated fields. This keeps empty class lists intact. }
        Delete(line, 1, 2);
        p := Pos(#9, line);
        if p <= 0 then
            Continue;
        path := Copy(line, 1, p - 1);
        valueText := Copy(line, p + 1, Length(line) - p);
        parts.DelimitedText := valueText;
        if parts.Count < 2 then
            Continue;
        FIndexCache.Add(path + #9 + valueText);
        { A sorted TStringList lookup is still linear in this FPC build. Keep
          a hash of path -> one-based list index so every file lookup is O(1). }
        FIndexCacheIndex.KeyValue[path] := Pointer(NativeInt(FIndexCache.Count));
      end;
    if GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '' then
        WriteLn('IDXTRACE cachefile=', cacheFile, ' records=',
          FIndexCache.Count, ' lines=', sl.Count);
  finally
    sl.Free;
    parts.Free;
  end;
end;

procedure TZPSUnitResolver.SaveIndexCache;
var
  cacheFile: string;
  sl: TStringList;
  i: Integer;
begin
  cacheFile := GetIndexCacheFile;
  if cacheFile = '' then
      Exit;
  sl := TStringList.Create;
  try
    sl.Add('ZPSIDX9');
    for i := 0 to FIndexCache.Count - 1 do
      if FSeenFiles.IndexOf(FIndexCache.Names[i]) >= 0 then
          sl.Add('S' + #9 + FIndexCache.Names[i] + #9 + FIndexCache.ValueFromIndex[i]);
    try
      ForceDirectories(ExtractFileDir(cacheFile));
      sl.SaveToFile(cacheFile);
    except
      { A read-only or locked cache directory must never fail an index run. }
    end;
  finally
    sl.Free;
  end;
end;

procedure TZPSUnitResolver.ApplyCachedFile(const AFileName, ARecord: string);
var
  parts, classes: TStringList;
  unitName, cls, existing: string;
  i, idx: Integer;
begin
  parts := TStringList.Create;
  classes := TStringList.Create;
  try
    parts.Delimiter := '|';
    parts.StrictDelimiter := True;
    parts.DelimitedText := ARecord;
    if parts.Count < 3 then
        Exit;
    unitName := parts[2];
    if unitName <> '' then
        AddUnitFile(unitName, ExpandFileName(AFileName));
    if parts.Count >= 4 then
        classes.CommaText := parts[3];
    for i := 0 to classes.Count - 1 do
      begin
        cls := Trim(classes[i]);
        if cls = '' then
            Continue;
        AddClassUnit(cls, unitName);
      end;
  finally
    parts.Free;
    classes.Free;
  end;
end;

function TZPSUnitResolver.GetClassUnitList(const AClassName: string;
  ACreate: Boolean): TStringList;
var
  p: Pointer;
begin
  Result := nil;
  p := Pointer(FClassHash.KeyValue[AClassName]);
  if p <> nil then
      Exit(TStringList(p));
  if not ACreate then
      Exit;
  Result := TStringList.Create;
  Result.CaseSensitive := False;
  FClassHash.Add(AClassName, Result);
end;

procedure TZPSUnitResolver.AddClassUnit(const AClassName, AUnitName: string);
var
  units: TStringList;
begin
  if AUnitName = '' then
      Exit;
  units := GetClassUnitList(AClassName, True);
  if units.IndexOf(AUnitName) < 0 then
      units.Add(AUnitName);
end;

procedure TZPSUnitResolver.FreeUnitPath(p: Pointer);
begin
  if p <> nil then
      Dispose(PSystemString(p));
end;

function TZPSUnitResolver.GetUnitFile(const AUnitName: string): string;
var
  p: PSystemString;
begin
  Result := '';
  p := PSystemString(FUnitHash.KeyValue[AUnitName]);
  if p <> nil then
      Result := p^;
end;

procedure TZPSUnitResolver.AddUnitFile(const AUnitName, AFileName: string);
var
  p: PSystemString;
  existing: string;
begin
  existing := GetUnitFile(AUnitName);
  if existing = '' then
    begin
      New(p);
      p^ := ExpandFileName(AFileName);
      FUnitHash.Add(AUnitName, p);
    end
  else if not SameText(existing, ExpandFileName(AFileName)) then
      FDiagnostics.Add('duplicate unit ' + AUnitName + ': ' +
        existing + ' vs ' + AFileName);
end;

procedure TZPSUnitResolver.FreeClassUnitList(p: Pointer);
begin
  if p <> nil then
      TStringList(p).Free;
end;

procedure TZPSUnitResolver.IndexFileCached(const AFileName: string;
  ASize: Int64; AStamp: Integer);
var
  fullName, recordText: string;
  parts: TStringList;
  slot: NativeInt;
  t0: UInt64;
begin
  fullName := ExpandFileName(AFileName);
  Inc(FScanFiles);
  if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
    ((FScanFiles mod 500) = 0) then
      WriteLn('IDXTRACE scan=', FScanFiles, ' ms=',
        TThread.GetTickCount - FScanStart, ' file=', fullName);
  if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
    (((FCacheHits + FCacheMisses) mod 500) = 0) then
      WriteLn('IDXTRACE files=', FCacheHits + FCacheMisses,
        ' hits=', FCacheHits, ' misses=', FCacheMisses, ' file=', fullName);
  FSeenFiles.Add(fullName);
  recordText := '';
  slot := NativeInt(FIndexCacheIndex.KeyValue[fullName]);
  if (slot > 0) and (slot <= FIndexCache.Count) then
      recordText := FIndexCache.ValueFromIndex[slot - 1];
  if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
    ((FCacheHits + FCacheMisses) = 0) then
      WriteLn('IDXTRACE lookup=', fullName, ' len=', Length(recordText),
        ' records=', FIndexCache.Count);
  if recordText <> '' then
    begin
      parts := TStringList.Create;
      try
        parts.Delimiter := '|';
        parts.StrictDelimiter := True;
        parts.DelimitedText := recordText;
        if (parts.Count >= 2) and (parts[0] = IntToStr(ASize)) and
          (parts[1] = IntToStr(AStamp)) then
          begin
            Inc(FCacheHits);
            if GetEnvironmentVariable('ZPS_SKIP_INDEX_APPLY') = '' then
                ApplyCachedFile(AFileName, recordText);
            Exit;
          end;
      finally
        parts.Free;
      end;
    end;

  Inc(FCacheMisses);
  if GetEnvironmentVariable('ZPS_INDEX_TRACE_FILE') <> '' then
      WriteLn('IDXTRACE start ', fullName);
  t0 := TThread.GetTickCount;
  IndexFile(fullName);
  if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
    ((TThread.GetTickCount - t0) > 200) then
      WriteLn('IDXTRACE slow file=', fullName, ' ms=',
        TThread.GetTickCount - t0);
  { Cache files without a unit header too: on the FPC tree those are a
    substantial minority and re-reading them on every GUI run defeats the
    cache. }
  recordText := IntToStr(ASize) + '|' + IntToStr(AStamp) + '|' +
    FCurrentUnitName + '|' + FCurrentClasses.CommaText;
  slot := NativeInt(FIndexCacheIndex.KeyValue[fullName]);
  if (slot > 0) and (slot <= FIndexCache.Count) then
      FIndexCache[slot - 1] := fullName + #9 + recordText
  else
    begin
      FIndexCache.Add(fullName + #9 + recordText);
      FIndexCacheIndex.KeyValue[fullName] := Pointer(NativeInt(FIndexCache.Count));
    end;
end;

procedure TZPSUnitResolver.BuildMapsFromCache;
var
  i: Integer;
  t0, t1: UInt64;
  nm, vl: string;
begin
  t0 := TThread.GetTickCount;
  for i := 0 to FIndexCache.Count - 1 do
    begin
      t1 := TThread.GetTickCount;
      nm := FIndexCache.Names[i];
      vl := FIndexCache.ValueFromIndex[i];
      if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and (i < 3) then
          WriteLn('IDXPHASE read=', i, ' ms=', TThread.GetTickCount - t1,
            ' namelen=', Length(nm), ' vallen=', Length(vl));
      ApplyCachedFile(nm, vl);
      if (GetEnvironmentVariable('ZPS_INDEX_TRACE') <> '') and
        ((i mod 500) = 499) then
        begin
          FDiagnostics.Add(Format('cache map %d/%d ms=%d',
            [i + 1, FIndexCache.Count, TThread.GetTickCount - t0]));
          WriteLn('IDXTRACE map=', i + 1, '/', FIndexCache.Count, ' ms=',
            TThread.GetTickCount - t0);
        end;
    end;
end;

function TZPSUnitResolver.BuildIndex: Boolean;
var
  i: Integer;
begin
  Clear;
  FSeenFiles.Clear;
  FCacheHits := 0;
  FCacheMisses := 0;
  FScanFiles := 0;
  FScanStart := TThread.GetTickCount;
  LoadIndexCache;
  if (FIndexCache.Count > 0) and
    (GetEnvironmentVariable('ZPS_INDEX_CACHE_ONLY') <> '') then
    begin
      BuildMapsFromCache;
      FIndexed := True;
      Result := FUnitHash.Count > 0;
      FDiagnostics.Add(Format('index loaded from cache: records=%d units=%d classes=%d',
        [FIndexCache.Count, FUnitHash.Count, FClassHash.Count]));
      Exit;
    end;
  for i := 0 to FSearchPaths.Count - 1 do
    if DirectoryExists(FSearchPaths[i]) then
        ScanDirectory(FSearchPaths[i])
    else
        FDiagnostics.Add('search path not found: ' + FSearchPaths[i]);
  SaveIndexCache;
  FIndexed := True;
  Result := FUnitHash.Count > 0;
  FDiagnostics.Add(Format('index cache: records=%d hits=%d misses=%d',
    [FIndexCache.Count, FCacheHits, FCacheMisses]));
  FDiagnostics.Add(Format('indexed units=%d classes=%d paths=%d',
    [FUnitHash.Count, FClassHash.Count, FSearchPaths.Count]));
end;

function TZPSUnitResolver.ResolveUnitFile(const AUnitName: string;
  out AFileName: string): Boolean;
var
  i, j: Integer;
  base, candidate: string;
begin
  Result := False;
  AFileName := '';
  base := Trim(AUnitName);
  if base = '' then
      Exit;
  if not FIndexed then
      BuildIndex;
  Result := GetUnitFile(base) <> '';
  if Result then
      AFileName := GetUnitFile(base);
  if Result then
      Exit;
  for i := 0 to FSearchPaths.Count - 1 do
    begin
      candidate := IncludeTrailingPathDelimiter(FSearchPaths[i]) + base + '.pas';
      if FileExists(candidate) then
        begin
          AFileName := ExpandFileName(candidate);
          Exit(True);
        end;
      candidate := IncludeTrailingPathDelimiter(FSearchPaths[i]) + base + '.pp';
      if FileExists(candidate) then
        begin
          AFileName := ExpandFileName(candidate);
          Exit(True);
        end;
    end;

  { Second pass: the same name behind a unit scope prefix. `SysUtils` then finds
    `System.SysUtils.pas`, which is how a Delphi root stores it. }
  for i := 0 to FSearchPaths.Count - 1 do
    for j := Low(ZPSUnitScopePrefixes) to High(ZPSUnitScopePrefixes) do
      begin
        candidate := IncludeTrailingPathDelimiter(FSearchPaths[i]) +
          ZPSUnitScopePrefixes[j] + base + '.pas';
        if FileExists(candidate) then
          begin
            AFileName := ExpandFileName(candidate);
            Exit(True);
          end;
        candidate := IncludeTrailingPathDelimiter(FSearchPaths[i]) +
          ZPSUnitScopePrefixes[j] + base + '.pp';
        if FileExists(candidate) then
          begin
            AFileName := ExpandFileName(candidate);
            Exit(True);
          end;
      end;
end;

function TZPSUnitResolver.FindClassUnit(const AClassName: string;
  out AUnitName, AFileName: string; out AAmbiguous: Boolean): Boolean;

  function UnitListContains(const AUnitList, AUnitName: string): Boolean;
  begin
    Result := Pos('|' + AUnitName + '|', '|' + AUnitList + '|') > 0;
  end;

var
  classUnits: TStringList;
  requestedUnit, className: string;
  p: Integer;
  candidate: string;
begin
  Result := False;
  AUnitName := '';
  AFileName := '';
  AAmbiguous := False;
  requestedUnit := '';
  className := Trim(AClassName);
  if className = '' then
      Exit;

  { Split only on the last dot. Unit names themselves contain dots
    (System.Classes.TList), so the last segment is the class name. }
  p := Length(className);
  while (p > 0) and (className[p] <> '.') do
      Dec(p);
  if (p > 0) and (p < Length(className)) then
    begin
      requestedUnit := Copy(className, 1, p - 1);
      className := Copy(className, p + 1, Length(className));
    end;

  if not FIndexed then
      BuildIndex;
  classUnits := GetClassUnitList(className, False);
  if classUnits = nil then
      Exit;

  if requestedUnit <> '' then
    begin
      if classUnits.IndexOf(requestedUnit) < 0 then
          Exit;
      candidate := requestedUnit;
    end
  else
    begin
      AAmbiguous := classUnits.Count > 1;
      candidate := classUnits[0];
    end;

  AUnitName := candidate;
  Result := ResolveUnitFile(candidate, AFileName);
end;

function TZPSUnitResolver.ClassCandidates(const AClassName: string;
  AOut: TStrings): Integer;
var
  classUnits: TStringList;
  className: string;
  p, i: Integer;
begin
  if AOut <> nil then
      AOut.Clear;
  if not FIndexed then
      BuildIndex;
  className := Trim(AClassName);
  p := Length(className);
  while (p > 0) and (className[p] <> '.') do
      Dec(p);
  if (p > 0) and (p < Length(className)) then
      className := Copy(className, p + 1, Length(className));
  classUnits := GetClassUnitList(className, False);
  if classUnits = nil then
      Exit(0);
  if AOut <> nil then
      for i := 0 to classUnits.Count - 1 do
          AOut.Add(classUnits[i]);
  if AOut <> nil then
      Result := AOut.Count
  else
      Result := 0;
end;

function TZPSUnitResolver.ReadUnitText(const AUnitName: string;
  out AFileName, AText: string): Boolean;
var
  sl: TStringList;
begin
  Result := False;
  AFileName := '';
  AText := '';
  if not ResolveUnitFile(AUnitName, AFileName) then
      Exit;
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(AFileName);
      AText := ExpandIncludes(sl.Text, AFileName, 0);
      Result := True;
    except
      on E: Exception do
          FDiagnostics.Add('read unit failed: ' + AUnitName + ': ' + E.Message);
    end;
  finally
    sl.Free;
  end;
end;

function ZPSDefaultSourceSearchPath: string;
var
  paths: string;

  procedure AddPath(const APath: string);
  var
    p: string;
  begin
    p := ExcludeTrailingPathDelimiter(Trim(APath));
    if (p = '') or (not DirectoryExists(p)) then
        Exit;
    if paths = '' then
        paths := p
    else if Pos(';' + p + ';', ';' + paths + ';') = 0 then
        paths := paths + ';' + p;
  end;

  function FindLazarusRoot: string;
  var
    root, exePath, base: string;
  begin
    Result := '';
    root := GetEnvironmentVariable('LAZARUS_DIR');
    if root = '' then
        root := GetEnvironmentVariable('LAZARUS_ROOT');
    if (root <> '') and DirectoryExists(root) then
        Exit(root);
    exePath := FileSearch('lazbuild.exe', GetEnvironmentVariable('PATH'));
    if exePath <> '' then
        Exit(ExtractFileDir(exePath));
    base := GetEnvironmentVariable('SystemDrive');
    if base <> '' then
      begin
        root := IncludeTrailingPathDelimiter(base) + 'lazarus';
        if DirectoryExists(root) then
            Exit(root);
      end;
    base := GetEnvironmentVariable('LOCALAPPDATA');
    if base <> '' then
      begin
        root := IncludeTrailingPathDelimiter(base) + 'Programs\Lazarus';
        if DirectoryExists(root) then
            Exit(root);
      end;
    base := GetEnvironmentVariable('ProgramFiles');
    if base <> '' then
      begin
        root := IncludeTrailingPathDelimiter(base) + 'Lazarus';
        if DirectoryExists(root) then
            Exit(root);
      end;
  end;

  function FindFpcSource(const ALazarusRoot: string): string;
  var
    rec: TSearchRec;
  begin
    Result := '';
    if DirectoryExists(IncludeTrailingPathDelimiter(ALazarusRoot) +
      'fpc\3.2.2\source') then
      begin
        Result := IncludeTrailingPathDelimiter(ALazarusRoot) +
          'fpc\3.2.2\source';
        Exit;
      end;
    if FindFirst(IncludeTrailingPathDelimiter(ALazarusRoot) + 'fpc\*',
      faDirectory, rec) = 0 then
      try
        repeat
          if ((rec.Attr and faDirectory) <> 0) and (rec.Name <> '.') and
            (rec.Name <> '..') and
            DirectoryExists(IncludeTrailingPathDelimiter(ALazarusRoot) +
              'fpc\' + rec.Name + '\source') then
            begin
              Result := IncludeTrailingPathDelimiter(ALazarusRoot) +
                'fpc\' + rec.Name + '\source';
              Break;
            end;
        until FindNext(rec) <> 0;
      finally
        FindClose(rec);
      end;
  end;

  function FindDelphiRoot: string;
  var
    rec: TSearchRec;
    base: string;
  begin
    Result := GetEnvironmentVariable('BDS');
    if (Result <> '') and DirectoryExists(Result) then
        Exit;
    base := GetEnvironmentVariable('ProgramFiles(x86)');
    if base <> '' then
        base := IncludeTrailingPathDelimiter(base) + 'Embarcadero\Studio';
    if (base = '') or (not DirectoryExists(base)) then
      begin
        base := GetEnvironmentVariable('ProgramFiles');
        if base <> '' then
            base := IncludeTrailingPathDelimiter(base) + 'Embarcadero\Studio';
      end;
    if not DirectoryExists(base) then
      begin
        Result := '';
        Exit;
      end;
    Result := '';
    if FindFirst(IncludeTrailingPathDelimiter(base) + '*', faDirectory, rec) = 0 then
      try
        repeat
          if ((rec.Attr and faDirectory) <> 0) and (rec.Name <> '.') and
            (rec.Name <> '..') and
            DirectoryExists(IncludeTrailingPathDelimiter(base) + rec.Name +
              '\source') then
              Result := IncludeTrailingPathDelimiter(base) + rec.Name;
        until FindNext(rec) <> 0;
      finally
        FindClose(rec);
      end;
  end;

var
  lazRoot, fpcSource, delphiRoot: string;
begin
  paths := '';
  if Trim(GetEnvironmentVariable('ZPS_SOURCE_PATH')) <> '' then
      Exit(Trim(GetEnvironmentVariable('ZPS_SOURCE_PATH')));

  {$IFDEF FPC}
  lazRoot := FindLazarusRoot;
  if DirectoryExists(lazRoot) then
    begin
      AddPath(IncludeTrailingPathDelimiter(lazRoot) + 'lcl');
      AddPath(IncludeTrailingPathDelimiter(lazRoot) + 'components');
      fpcSource := FindFpcSource(lazRoot);
      AddPath(fpcSource);
    end;
  {$ELSE}
  delphiRoot := FindDelphiRoot;
  if delphiRoot <> '' then
    begin
      AddPath(IncludeTrailingPathDelimiter(delphiRoot) + 'source\vcl');
      AddPath(IncludeTrailingPathDelimiter(delphiRoot) + 'source\rtl\win');
      AddPath(IncludeTrailingPathDelimiter(delphiRoot) + 'source\rtl\common');
      AddPath(IncludeTrailingPathDelimiter(delphiRoot) + 'source\rtl\sys');
    end;
  {$ENDIF}

  if paths = '' then
      AddPath(GetCurrentDir);
  Result := paths;
end;

end.
