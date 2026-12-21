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
unit Z.PascalScript.ShimGenCodeTool;

{ -----------------------------------------------------------------------------
  Source-level wrapper generation API for Z.PascalScript.

  This unit is the non-GUI entry point for ZPascalScript_Shim_gen. A host
  program can simply add this unit to its uses clause and call one of the
  BuildFromFile / BuildFromText functions. No form, dialog, or command-line
  executable is required.

  Responsibilities:
    - resolve default source/generated unit names;
    - forward an optional explicit import list to TZPSWrapperGenerator;
    - honor inline import(...) directives in the host source;
    - create the output directory when needed;
    - write the generated wrapper as a Pascal source file;
    - return code, diagnostics, and errors in a single result record.

  The implementation is platform-neutral. It uses SysUtils path helpers,
  ForceDirectories, and TPascalStringList only; it contains no Windows-only
  APIs and compiles under Delphi and FPC.
  ----------------------------------------------------------------------------- }

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Z.Core, Z.ListEngine, Z.PascalStrings, Z.PascalScript.UnitResolver,
  Z.PascalScript.WrapperGen;

type
  { Result of one source-level generation attempt.
    Code is valid when Success is True. Error is valid when Success is False. }
  TZPSShimGenCodeResult = record
    Success: Boolean;
    Code: string;
    Error: string;
    SourceFile: string;
    OutputFile: string;
    BaseUnit: string;
    GeneratedUnit: string;
    ImportNames: string;
    ClassNames: string;
    SearchPaths: string;
    Diagnostics: string;
  end;

  { Stateless facade around TZPSWrapperGenerator.
    Use the class functions when a structured result is convenient; use the
    unit-level aliases below when a plain function call reads better. }
  TZPSShimGenCodeTool = class
  public
    class function BuildFromFile(const ASourceFile, AOutputFile: string;
      const ABaseUnit: string = ''; const AGeneratedUnit: string = '';
      const AImportNames: string = ''): TZPSShimGenCodeResult; static;
    class function BuildFromText(const ASourceText, AOutputFile, ABaseUnit,
      AGeneratedUnit: string; const AImportNames: string = ''): TZPSShimGenCodeResult; static;
    { Class-first entry point. AClassName may contain comma/semicolon separated
      targets and Unit.Class qualifiers. SearchPaths defaults to the host
      compiler's source roots. }
    class function BuildAutoImport(const AClassName, AOutputFile: string;
      const AGeneratedUnit: string = '';
      const ASearchPaths: string = ''): TZPSShimGenCodeResult; static;
    { Whole-unit entry points: every interface class, routine, constant and
      enum member in the selected source becomes script-visible. }
    class function BuildUnitFromFile(const ASourceFile, AOutputFile: string;
      const ABaseUnit: string = ''; const AGeneratedUnit: string = ''): TZPSShimGenCodeResult; static;
    class function BuildUnitFromText(const ASourceText, AOutputFile, ABaseUnit,
      AGeneratedUnit: string): TZPSShimGenCodeResult; static;

    { Derive "RichHost" from "RichHost.pas" without touching the source file. }
    class function BaseUnitName(const ASourceFile: string): string; static;
    { Derive "Z.PascalScript.RichHostWrapper" from the source file name. }
    class function SuggestedUnitName(const ASourceFile: string): string; static;
  end;

function ZPSShimGenBuildFromFile(const ASourceFile, AOutputFile: string;
  const ABaseUnit: string = ''; const AGeneratedUnit: string = '';
  const AImportNames: string = ''): TZPSShimGenCodeResult;

function ZPSShimGenBuildFromText(const ASourceText, AOutputFile, ABaseUnit,
  AGeneratedUnit: string; const AImportNames: string = ''): TZPSShimGenCodeResult;

function ZPSShimGenBuildAutoImport(const AClassName, AOutputFile: string;
  const AGeneratedUnit: string = '';
  const ASearchPaths: string = ''): TZPSShimGenCodeResult;

function ZPSShimGenBuildUnitFromFile(const ASourceFile, AOutputFile: string;
  const ABaseUnit: string = ''; const AGeneratedUnit: string = ''): TZPSShimGenCodeResult;

function ZPSShimGenBuildUnitFromText(const ASourceText, AOutputFile, ABaseUnit,
  AGeneratedUnit: string): TZPSShimGenCodeResult;

implementation

procedure InitResult(var R: TZPSShimGenCodeResult;
  const ASourceFile, AOutputFile, ABaseUnit, AGeneratedUnit,
  AImportNames: string; const AClassNames: string = '';
  const ASearchPaths: string = '');
begin
  R.Success := False;
  R.Code := '';
  R.Error := '';
  R.SourceFile := ASourceFile;
  R.OutputFile := AOutputFile;
  R.BaseUnit := ABaseUnit;
  R.GeneratedUnit := AGeneratedUnit;
  R.ImportNames := AImportNames;
  R.ClassNames := AClassNames;
  R.SearchPaths := ASearchPaths;
  R.Diagnostics := '';
end;

function SaveCodeFile(const ACode, AOutputFile: string;
  out AError: string): Boolean;
var
  lines: TPascalStringList;
  outDir: string;
begin
  Result := False;
  AError := '';
  outDir := ExtractFileDir(ExpandFileName(AOutputFile));
  if (outDir <> '') and (not DirectoryExists(outDir)) then
    begin
      if not ForceDirectories(outDir) then
        begin
          AError := 'Cannot create output directory: ' + outDir;
          Exit;
        end;
    end;

  lines := TPascalStringList.Create;
  try
    lines.AsText := ACode;
    try
      lines.SaveToFile(AOutputFile);
      Result := True;
    except
      on E: Exception do
        AError := 'Failed to write output file: ' + E.Message;
    end;
  finally
    DisposeObject(lines);
  end;
end;

function ValidateNames(const ASourceFile, AOutputFile, ABaseUnit,
  AGeneratedUnit: string; out AError: string): Boolean;
begin
  Result := False;
  AError := '';

  if Trim(ASourceFile) = '' then
    begin
      AError := 'Source file cannot be empty.';
      Exit;
    end;
  if not FileExists(ASourceFile) then
    begin
      AError := 'Source file does not exist: ' + ASourceFile;
      Exit;
    end;
  if Trim(ABaseUnit) = '' then
    begin
      AError := 'Base unit name cannot be empty.';
      Exit;
    end;
  if Trim(AGeneratedUnit) = '' then
    begin
      AError := 'Generated unit name cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      AError := 'Output file cannot be empty.';
      Exit;
    end;
  if SameText(ExpandFileName(ASourceFile), ExpandFileName(AOutputFile)) then
    begin
      AError := 'Output file cannot overwrite source file: ' + AOutputFile;
      Exit;
    end;

  Result := True;
end;

class function TZPSShimGenCodeTool.BaseUnitName(
  const ASourceFile: string): string;
begin
  Result := ChangeFileExt(ExtractFileName(ASourceFile), '');
  if Trim(Result) = '' then
      Result := 'HostUnit';
end;

class function TZPSShimGenCodeTool.SuggestedUnitName(
  const ASourceFile: string): string;
begin
  Result := 'Z.PascalScript.' + BaseUnitName(ASourceFile) + 'Wrapper';
end;

class function TZPSShimGenCodeTool.BuildFromFile(const ASourceFile,
  AOutputFile, ABaseUnit, AGeneratedUnit,
  AImportNames: string): TZPSShimGenCodeResult;
var
  gen: TZPSWrapperGenerator;
  code, err, diag, saveErr: string;
  ok: Boolean;
begin
  InitResult(Result, ASourceFile, AOutputFile, ABaseUnit, AGeneratedUnit,
    AImportNames);

  if Trim(ASourceFile) = '' then
    begin
      Result.Error := 'Source file cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;

  Result.SourceFile := ExpandFileName(ASourceFile);
  Result.OutputFile := ExpandFileName(AOutputFile);

  if Trim(Result.BaseUnit) = '' then
      Result.BaseUnit := BaseUnitName(ASourceFile);
  if Trim(Result.GeneratedUnit) = '' then
      Result.GeneratedUnit := SuggestedUnitName(ASourceFile);

  if not ValidateNames(Result.SourceFile, Result.OutputFile, Result.BaseUnit,
    Result.GeneratedUnit, err) then
    begin
      Result.Error := err;
      Exit;
    end;

  gen := TZPSWrapperGenerator.Create;
  try
    try
      if Trim(AImportNames) <> '' then
        ok := gen.GenerateExFile(Result.SourceFile, Result.BaseUnit,
          Result.GeneratedUnit, AImportNames, code, err)
      else
        ok := gen.GenerateFile(Result.SourceFile, Result.BaseUnit,
          Result.GeneratedUnit, code, err);
      diag := gen.Diagnostics.Text;
    except
      on E: Exception do
        begin
          ok := False;
          err := E.Message;
          diag := '';
        end;
    end;

    Result.Diagnostics := diag;
    if not ok then
      begin
        Result.Error := 'Generation failed: ' + err;
        Exit;
      end;

    if not SaveCodeFile(code, Result.OutputFile, saveErr) then
      begin
        Result.Error := saveErr;
        Exit;
      end;

    Result.Code := code;
    Result.Success := True;
  finally
    DisposeObject(gen);
  end;
end;

class function TZPSShimGenCodeTool.BuildUnitFromFile(const ASourceFile,
  AOutputFile, ABaseUnit, AGeneratedUnit: string): TZPSShimGenCodeResult;
var
  gen: TZPSWrapperGenerator;
  code, err, diag, saveErr: string;
  ok: Boolean;
begin
  InitResult(Result, ASourceFile, AOutputFile, ABaseUnit, AGeneratedUnit, '');
  if Trim(ASourceFile) = '' then
    begin
      Result.Error := 'Source file cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;
  Result.SourceFile := ExpandFileName(ASourceFile);
  Result.OutputFile := ExpandFileName(AOutputFile);
  if Trim(Result.BaseUnit) = '' then
      Result.BaseUnit := BaseUnitName(ASourceFile);
  if Trim(Result.GeneratedUnit) = '' then
      Result.GeneratedUnit := SuggestedUnitName(ASourceFile);
  if not ValidateNames(Result.SourceFile, Result.OutputFile, Result.BaseUnit,
    Result.GeneratedUnit, err) then
    begin
      Result.Error := err;
      Exit;
    end;
  gen := TZPSWrapperGenerator.Create;
  try
    try
      ok := gen.GenerateUnitFile(Result.SourceFile, Result.BaseUnit,
        Result.GeneratedUnit, code, err);
      diag := gen.Diagnostics.Text;
    except
      on E: Exception do
        begin
          ok := False;
          err := E.Message;
          diag := '';
        end;
    end;
    Result.Diagnostics := diag;
    if not ok then
      begin
        Result.Error := 'Generation failed: ' + err;
        Exit;
      end;
    if not SaveCodeFile(code, Result.OutputFile, saveErr) then
      begin
        Result.Error := saveErr;
        Exit;
      end;
    Result.Code := code;
    Result.Success := True;
  finally
    DisposeObject(gen);
  end;
end;

class function TZPSShimGenCodeTool.BuildUnitFromText(const ASourceText,
  AOutputFile, ABaseUnit, AGeneratedUnit: string): TZPSShimGenCodeResult;
var
  gen: TZPSWrapperGenerator;
  code, err, diag, saveErr: string;
  ok: Boolean;
begin
  InitResult(Result, '<text>', AOutputFile, ABaseUnit, AGeneratedUnit, '');
  if Trim(ASourceText) = '' then
    begin
      Result.Error := 'Source text cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;
  if Trim(ABaseUnit) = '' then
    begin
      Result.Error := 'Base unit name cannot be empty.';
      Exit;
    end;
  if Trim(AGeneratedUnit) = '' then
    begin
      Result.Error := 'Generated unit name cannot be empty.';
      Exit;
    end;
  Result.OutputFile := ExpandFileName(AOutputFile);
  gen := TZPSWrapperGenerator.Create;
  try
    try
      ok := gen.GenerateUnit(ASourceText, Result.BaseUnit, Result.GeneratedUnit,
        code, err);
      diag := gen.Diagnostics.Text;
    except
      on E: Exception do
        begin
          ok := False;
          err := E.Message;
          diag := '';
        end;
    end;
    Result.Diagnostics := diag;
    if not ok then
      begin
        Result.Error := 'Generation failed: ' + err;
        Exit;
      end;
    if not SaveCodeFile(code, Result.OutputFile, saveErr) then
      begin
        Result.Error := saveErr;
        Exit;
      end;
    Result.Code := code;
    Result.Success := True;
  finally
    DisposeObject(gen);
  end;
end;

class function TZPSShimGenCodeTool.BuildFromText(const ASourceText,
  AOutputFile, ABaseUnit, AGeneratedUnit,
  AImportNames: string): TZPSShimGenCodeResult;
var
  gen: TZPSWrapperGenerator;
  code, err, diag, saveErr: string;
  ok: Boolean;
begin
  InitResult(Result, '<text>', AOutputFile, ABaseUnit, AGeneratedUnit,
    AImportNames);

  if Trim(ASourceText) = '' then
    begin
      Result.Error := 'Source text cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;
  Result.OutputFile := ExpandFileName(AOutputFile);

  if Trim(Result.BaseUnit) = '' then
    begin
      Result.Error := 'Base unit name cannot be empty.';
      Exit;
    end;
  if Trim(Result.GeneratedUnit) = '' then
    begin
      Result.Error := 'Generated unit name cannot be empty.';
      Exit;
    end;
  if Trim(Result.OutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;

  gen := TZPSWrapperGenerator.Create;
  try
    try
      if Trim(AImportNames) <> '' then
        ok := gen.GenerateEx(ASourceText, Result.BaseUnit, Result.GeneratedUnit,
          AImportNames, code, err)
      else
        ok := gen.Generate(ASourceText, Result.BaseUnit, Result.GeneratedUnit,
          code, err);
      diag := gen.Diagnostics.Text;
    except
      on E: Exception do
        begin
          ok := False;
          err := E.Message;
          diag := '';
        end;
    end;

    Result.Diagnostics := diag;
    if not ok then
      begin
        Result.Error := 'Generation failed: ' + err;
        Exit;
      end;

    if not SaveCodeFile(code, Result.OutputFile, saveErr) then
      begin
        Result.Error := saveErr;
        Exit;
      end;

    Result.Code := code;
    Result.Success := True;
  finally
    DisposeObject(gen);
  end;
end;

function SuggestedAutoUnitName(const AClassName: string): string;
var
  s, firstName: string;
  p, i: Integer;
begin
  s := Trim(AClassName);
  p := Length(s);
  for i := 1 to Length(s) do
    if (s[i] = ',') or (s[i] = ';') then
      begin
        p := i - 1;
        Break;
      end;
  firstName := Trim(Copy(s, 1, p));
  p := Length(firstName);
  while (p > 0) and (firstName[p] <> '.') do
      Dec(p);
  if (p > 0) and (p < Length(firstName)) then
      firstName := Copy(firstName, p + 1, Length(firstName));
  if firstName = '' then
      firstName := 'Host';
  Result := 'Z.PascalScript.' + firstName + 'Wrapper';
end;

class function TZPSShimGenCodeTool.BuildAutoImport(const AClassName,
  AOutputFile: string; const AGeneratedUnit: string;
  const ASearchPaths: string): TZPSShimGenCodeResult;
var
  gen: TZPSWrapperGenerator;
  code, err, diag, searchPath, genUnit: string;
  ok: Boolean;
begin
  InitResult(Result, '', AOutputFile, 'ZPSAutoImportRoot', AGeneratedUnit,
    '', AClassName, ASearchPaths);

  if Trim(AClassName) = '' then
    begin
      Result.Error := 'Class name cannot be empty.';
      Exit;
    end;
  if Trim(AOutputFile) = '' then
    begin
      Result.Error := 'Output file cannot be empty.';
      Exit;
    end;
  genUnit := Trim(AGeneratedUnit);
  if genUnit = '' then
      genUnit := SuggestedAutoUnitName(AClassName);
  searchPath := Trim(ASearchPaths);
  if searchPath = '' then
      searchPath := ZPSDefaultSourceSearchPath;
  Result.OutputFile := ExpandFileName(AOutputFile);
  Result.BaseUnit := 'ZPSAutoImportRoot';
  Result.GeneratedUnit := genUnit;
  Result.SearchPaths := searchPath;
  if Trim(searchPath) = '' then
    begin
      Result.Error := 'No source search path is available; set ZPS_SOURCE_PATH.';
      Exit;
    end;

  gen := TZPSWrapperGenerator.Create;
  try
    try
      ok := gen.GenerateAutoImportClasses(AClassName, genUnit, searchPath,
        code, err);
      diag := gen.Diagnostics.Text;
    except
      on E: Exception do
        begin
          ok := False;
          err := E.Message;
          diag := '';
        end;
    end;

    Result.Diagnostics := diag;
    if not ok then
      begin
        Result.Error := 'Auto import failed: ' + err;
        Exit;
      end;

    Result.Code := code;
    Result.Success := True;
  finally
    DisposeObject(gen);
  end;
end;

function ZPSShimGenBuildFromFile(const ASourceFile, AOutputFile, ABaseUnit,
  AGeneratedUnit, AImportNames: string): TZPSShimGenCodeResult;
begin
  Result := TZPSShimGenCodeTool.BuildFromFile(ASourceFile, AOutputFile,
    ABaseUnit, AGeneratedUnit, AImportNames);
end;

function ZPSShimGenBuildFromText(const ASourceText, AOutputFile, ABaseUnit,
  AGeneratedUnit, AImportNames: string): TZPSShimGenCodeResult;
begin
  Result := TZPSShimGenCodeTool.BuildFromText(ASourceText, AOutputFile,
    ABaseUnit, AGeneratedUnit, AImportNames);
end;

function ZPSShimGenBuildUnitFromFile(const ASourceFile, AOutputFile,
  ABaseUnit, AGeneratedUnit: string): TZPSShimGenCodeResult;
begin
  Result := TZPSShimGenCodeTool.BuildUnitFromFile(ASourceFile, AOutputFile,
    ABaseUnit, AGeneratedUnit);
end;

function ZPSShimGenBuildUnitFromText(const ASourceText, AOutputFile, ABaseUnit,
  AGeneratedUnit: string): TZPSShimGenCodeResult;
begin
  Result := TZPSShimGenCodeTool.BuildUnitFromText(ASourceText, AOutputFile,
    ABaseUnit, AGeneratedUnit);
end;

function ZPSShimGenBuildAutoImport(const AClassName, AOutputFile: string;
  const AGeneratedUnit: string; const ASearchPaths: string): TZPSShimGenCodeResult;
begin
  Result := TZPSShimGenCodeTool.BuildAutoImport(AClassName, AOutputFile,
    AGeneratedUnit, ASearchPaths);
end;

end.
