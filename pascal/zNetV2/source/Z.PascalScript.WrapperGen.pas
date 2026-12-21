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
  Unit: Z.PascalScript.WrapperGen
  Layer: source-to-registration generator
  Purpose: parses a host Pascal unit and emits a compilable wrapper with
           RegisterGeneratedHost, AddClass, AddMethod, and AddProperty calls.
  Pipeline:
    normalize source -> collect classes -> expand imports -> map member types
    -> emit handlers -> assemble unit text.
  Notes:
    - Only public/published members are considered.
    - Unsupported parameter shapes are skipped; check Diagnostics for context.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.WrapperGen;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Variants, Classes, Z.Core, Z.ListEngine, Z.PascalStrings, Z.UPascalStrings,
  Z.PascalScript.Native, Z.PascalScript.Parsing, Z.PascalScript.UnitResolver;

  { Public source-preparation helper. It selects the Win32 branch of
    conditional compilation and removes the implementation section exactly the
    same way GenerateAutoImport does. Exposed for diagnostics and tooling so a
    failing unit can be inspected without duplicating the generator internals. }
function PrepareUnitSourceText(const AText: string): string;

type
  { Streaming progress callback for long auto-import runs. APhase is a stable
    English tag; ADetail carries the unit name, counters or timing context. }
  TZPSWrapperProgressEvent = procedure(const APhase, ADetail: string) of object;

  TZPSWrapperGenerator = class(TCore_Object_Intermediate)
  private
    FEngine: TParsingEngine;
    FClasses: TCore_ObjectList;
    FEmitClasses: TCore_ObjectList;
    FMethods: TCore_ObjectList;
    FEnums: TCore_ObjectList;
    FEnumOwners: TStringList;
    FEnumDependencyUnits: TStringList;
    FEnumDependencies: TCore_ObjectList;
    FUnitConsts: TCore_ObjectList;
    FUnitVars: TCore_ObjectList;
    FGlobalNames: TStringList;
    FUnitConstOwners: TStringList;
    FUnitVarOwners: TStringList;
    FImportUnitNames: TStringList;
    FTypeUnits: TStringList;
    FDecls: TPascalStringList;
    FRegs: TPascalStringList;
    FBodies: TPascalStringList;
    FTemp: TCore_ObjectList;
    FMembers: TCore_ObjectList;
    FParams: TCore_ObjectList;
    FBaseUnit: string;
    FGenUnit: string;
    FSourceFile: string;
    FSourceDir: string;
    FWholeUnit: Boolean;
    FHandlerIndex: Integer;
    FImportNames: TPascalStringList;
    FImportFixed: Boolean;
    FDiagnostics: TPascalStringList;
    FResolver: TZPSUnitResolver;
    FUsedUnits: TStringList;
    FClassOwners: TStringList;
    FClassNameCounts: TStringList;
    { Names declared only inside a conditional directive block. The parser reads
      every branch, so a class that exists on Android only (TmaAAudioBackend
      under IFDEF ANDROID) would be emitted as if it existed here, and the
      generated unit then fails with "Identifier not found" on this platform. }
    FConditionalNames: TStringList;
    FMethodOwners: TStringList;
    FAutoMode: Boolean;
    FCollectUnit: string;
    FCollectSource: string;
    FUnitScopedNames: TStringList;
    FSourceTexts: TStringList;
    FOnProgress: TZPSWrapperProgressEvent;
    procedure ReportProgress(const APhase, ADetail: string);
    { Records every identifier that is declared inside a conditional directive
      block: "<Name> =" while a directive is open. Conservative by design - a
      name is only skipped when its declaration is conditional, and the skip is
      reported, because guessing which branch the current platform takes is not
      something a text scanner can do safely. }
    procedure CollectConditionalDecls(const ASource: string);
    procedure CollectClassProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure CollectTopMethodProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure CollectMemberProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure CollectParamProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure AddUnitScopedNames(const ASource: string; AClear: Boolean);
    function KindOfType(AType: TTypeDecl; ACurrentClass: TTypeClassDecl = nil): TZPSValueKind;
    function SafeKindOfType(AType: TTypeDecl; ACurrentClass: TTypeClassDecl = nil): TZPSValueKind;
    function KindName(AKind: TZPSValueKind): string;
    function KindEnum(AKind: TZPSValueKind): string;
    function ParamTypeName(AVar: TVarDecl; const AContextUnit: string = ''): string;
    function TypeRefName(AType: TTypeDecl; const ADeclared, AContextUnit: string): string;
    function UnitOfType(AType: TTypeDecl): string;
    function FindUsedEngine(const AUnitName: string): TParsingEngine;
    function FindLoadedNonGenericClass(const AName: string): TTypeClassDecl;
    function IdentFragment(const AText: string): string;
    function IsCleanIdentifier(const AText: string): Boolean;
    function HandlerName(const AClassName, AMemberName: string): string;
    function ArgExpr(const AVar: TVarDecl; AIndex: Integer; ACurrentClass: TTypeClassDecl = nil;
      const AContextUnit: string = ''): string;
    function ArgField(AKind: TZPSValueKind): string;
    function AssignExpr(AType: TTypeDecl; const ATypeName, AValue,
      AContextUnit: string): string;
    function WrapResult(AKind: TZPSValueKind; const AExpr: string): string;
    function WrapResultTyped(AType: TTypeDecl; AKind: TZPSValueKind;
      const AExpr: string): string;
    function HandlerRef(const AName: string): string;
    function JoinArgs(AArgs: TPascalStringList): string;
    function BaseNameOf(AClass: TTypeClassDecl): string;
    function HostTypeName(AClass: TTypeClassDecl): string;
    procedure EmitMethod(AClass: TTypeClassDecl; AMethod: TClassMethod);
    procedure EmitProperty(AClass: TTypeClassDecl; AProp: TClassMemberProperty);
    procedure EmitField(AClass: TTypeClassDecl; AField: TClassMemberField);
    procedure EmitDefaultConstructor(AClass: TTypeClassDecl);
    procedure EmitClass(AClass: TTypeClassDecl);
    procedure EmitUnitMethod(AMethod: TMethodDecl);
    procedure EmitUnitDeclarations(AWholeUnit: Boolean);
    procedure AddQualifiedUnitUses;
    procedure CollectSortedParams(AList: TVarDeclList; AOut: TCore_ObjectList);
    procedure HashObjects(AHash: THashObjectList; AOut: TCore_ObjectList);
    procedure CollectMembers(AClass: TTypeClassDecl; AOut: TCore_ObjectList);
    function ClassBodyEndPos(AClass: TTypeClassDecl): Integer;
    function FindClassByName(const AName: string): TTypeClassDecl;
    function FindInheritedProperty(AClass: TTypeClassDecl;
      const AName: string): TClassMemberProperty;
    function DeclHasInstanceConstructor(const AText: string): Boolean;
    function FindAnyClassByName(const AName: string): TTypeClassDecl;
    function ResolveClassType(AType: TTypeDecl; ACurrentClass: TTypeClassDecl): TTypeClassDecl;
    procedure AddDependencyClass(AClass: TTypeClassDecl);
    procedure ScanClassDependencies(AClass: TTypeClassDecl);
    procedure ExpandImportClosure;
    function IsImportedClass(const AName: string): Boolean;
    function VariantLiteral(const AValue: Variant): string;
    function NumericLiteralText(const AText: string): string;
    function ConstLiteral(c: TConstDecl; const AUnitTag: string): string;
    function VarLiteral(const AValue: Variant; const AName, AUnitTag: string): string;
    function GenerateMode(const ASource, ABaseUnit, AGenUnit: string;
      AWholeUnit: Boolean; out ACode, AError: string): Boolean;
    procedure ResetState;
    procedure HandleGetUnitFile(AUnitName: TP_String; AOutput: TCore_Strings);
    procedure CollectParserDeclarations(AEngine: TParsingEngine;
      const AUnitName: string; ARoot: Boolean);
    procedure CollectUnitGlobals(AEngine: TParsingEngine;
      const AUnitName: string);
    procedure EmitCollectedGlobals;
    function SelectImportClasses(const ATargets, ATargetUnits: TStringList;
      out AError: string): Boolean;
    procedure AddEmitClass(AClass: TTypeClassDecl; AImportUnitGlobals: Boolean);
    procedure AddEmitAncestors(AClass: TTypeClassDecl; AImportUnitGlobals: Boolean);
    procedure AddMemberTypeDependency(AType: TTypeDecl;
      AOwnerClass: TTypeClassDecl);
    procedure AddEnumDependency(AType: TTypeDecl);
    procedure ExpandImportDependencies;
    function FindClassInUnit(const AUnitName, AClassName: string): TTypeClassDecl;
    function ParentClassOf(AClass: TTypeClassDecl): TTypeClassDecl;
    function ClassDescendsFrom(AClass, AAncestor: TTypeClassDecl): Boolean;
    function UnitOfClass(AClass: TTypeClassDecl): string;
    function UnitOfMethod(AMethod: TMethodDecl): string;
    function AssembleUnit(out ACode, AError: string): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function Generate(const ASource, ABaseUnit, AGenUnit: string;
      out ACode, AError: string): Boolean;
    function GenerateEx(const ASource, ABaseUnit, AGenUnit, AImportNames: string;
      out ACode, AError: string): Boolean;
    function GenerateFile(const ASourceFile, ABaseUnit, AGenUnit: string;
      out ACode, AError: string): Boolean;
    function GenerateExFile(const ASourceFile, ABaseUnit, AGenUnit, AImportNames: string;
      out ACode, AError: string): Boolean;
    function GenerateUnit(const ASource, ABaseUnit, AGenUnit: string;
      out ACode, AError: string): Boolean;
    function GenerateUnitFile(const ASourceFile, ABaseUnit, AGenUnit: string;
      out ACode, AError: string): Boolean;
    { Resolves a target class through the source index, selects the class,
      its ancestors and all of its descendants, then emits a wrapper for that
      class tree. Sibling classes are excluded. }
    function GenerateAutoImport(const AClassName, AGenUnit, ASearchPaths: string;
      out ACode, AError: string): Boolean;
    { Resolves several class names and parses their owner units as one synthetic
      root. Names may be separated by comma or semicolon and may use the
      Unit.Class form when a class name is ambiguous. The selected class trees
      and their unit-level globals are merged by name. }
    function GenerateAutoImportClasses(const AClassNames, AGenUnit, ASearchPaths: string;
      out ACode, AError: string): Boolean;
    { Directive-level entry points. They read a source stub containing one or
      more import(ClassName) directives and merge all targets through the same
      class-tree selection and unit-global scan. Duplicate names are merged
      instead of rejected. }
    function GenerateAutoImportText(const ASourceText, AGenUnit,
      ASearchPaths: string; out ACode, AError: string): Boolean;
    function GenerateAutoImportFile(const ASourceFile, AGenUnit,
      ASearchPaths: string; out ACode, AError: string): Boolean;
    property Resolver: TZPSUnitResolver read FResolver;
    property Diagnostics: TPascalStringList read FDiagnostics;
    property Engine: TParsingEngine read FEngine;
    { Optional; called synchronously while a long generation is running. }
    property OnProgress: TZPSWrapperProgressEvent read FOnProgress write FOnProgress;
  end;

{ Source preparation helpers shared with diagnostics and external generators. }
function ZPSPreprocessUnitText(const AText: string): string;
function ZPSStripUnitImplementation(const AText: string): string;

implementation

{$IFDEF FPC}
type
  TGenScriptString = TUPascalString;
{$ELSE}
type
  TGenScriptString = TP_String;
{$ENDIF}

function ToU(const S: string): TGenScriptString;
begin
  Result := TP_String(S);
end;

constructor TZPSWrapperGenerator.Create;
begin
  inherited Create;
  FEngine := nil;
  FClasses := TCore_ObjectList.Create(False);
  FEmitClasses := TCore_ObjectList.Create(False);
  FMethods := TCore_ObjectList.Create(False);
  FEnums := TCore_ObjectList.Create(False);
  FEnumOwners := TStringList.Create;
  FEnumOwners.CaseSensitive := False;
  FEnumDependencyUnits := TStringList.Create;
  FEnumDependencyUnits.CaseSensitive := False;
  FEnumDependencyUnits.Sorted := True;
  FEnumDependencyUnits.Duplicates := dupIgnore;
  FEnumDependencies := TCore_ObjectList.Create(False);
  FUnitConsts := TCore_ObjectList.Create(False);
  FUnitVars := TCore_ObjectList.Create(False);
  FGlobalNames := TStringList.Create;
  FGlobalNames.CaseSensitive := False;
  FGlobalNames.Sorted := True;
  FGlobalNames.Duplicates := dupIgnore;
  FUnitConstOwners := TStringList.Create;
  FUnitConstOwners.CaseSensitive := False;
  FUnitVarOwners := TStringList.Create;
  FUnitVarOwners.CaseSensitive := False;
  FImportUnitNames := TStringList.Create;
  FImportUnitNames.CaseSensitive := False;
  FImportUnitNames.Sorted := True;
  FImportUnitNames.Duplicates := dupIgnore;
  FTypeUnits := TStringList.Create;
  FTypeUnits.CaseSensitive := False;
  FTypeUnits.Sorted := True;
  FTypeUnits.Duplicates := dupIgnore;
  FDecls := TPascalStringList.Create;
  FRegs := TPascalStringList.Create;
  FBodies := TPascalStringList.Create;
  FTemp := TCore_ObjectList.Create(False);
  FMembers := TCore_ObjectList.Create(False);
  FParams := TCore_ObjectList.Create(False);
  FImportNames := TPascalStringList.Create;
  FDiagnostics := TPascalStringList.Create;
  FResolver := TZPSUnitResolver.Create;
  FUsedUnits := TStringList.Create;
  FUsedUnits.CaseSensitive := False;
  FClassOwners := TStringList.Create;
  FClassOwners.CaseSensitive := False;
  { How many distinct owners export each short class name. Qualification is only
    needed when the answer is above one: a qualified name such as
    Z.MiniAudio.Backend.AAudio.TmaAAudioBackend stops resolving as soon as the
    uses clause also carries the prefix unit Z.MiniAudio, because the compiler
    binds the prefix first and looks for a member called Backend. }
  FClassNameCounts := TStringList.Create;
  FClassNameCounts.CaseSensitive := False;
  FConditionalNames := TStringList.Create;
  FConditionalNames.CaseSensitive := False;
  FConditionalNames.Sorted := True;
  FConditionalNames.Duplicates := dupIgnore;
  FMethodOwners := TStringList.Create;
  FMethodOwners.CaseSensitive := False;
  FUnitScopedNames := TStringList.Create;
  FUnitScopedNames.CaseSensitive := False;
  FUnitScopedNames.Sorted := True;
  FUnitScopedNames.Duplicates := dupIgnore;
  FSourceTexts := TStringList.Create;
  FSourceTexts.CaseSensitive := False;
  FSourceTexts.NameValueSeparator := #9;
  FAutoMode := False;
  FImportFixed := False;
  FHandlerIndex := 0;
  FWholeUnit := False;
  FSourceFile := '';
  FSourceDir := '';
end;

destructor TZPSWrapperGenerator.Destroy;
begin
  DisposeObject(FDecls);
  DisposeObject(FRegs);
  DisposeObject(FBodies);
  DisposeObject(FTemp);
  DisposeObject(FMembers);
  DisposeObject(FParams);
  DisposeObject(FImportNames);
  DisposeObject(FDiagnostics);
  DisposeObject(FResolver);
  DisposeObject(FUsedUnits);
  DisposeObject(FClassOwners);
  DisposeObject(FClassNameCounts);
  DisposeObject(FConditionalNames);
  DisposeObject(FMethodOwners);
  DisposeObject(FUnitScopedNames);
  DisposeObject(FSourceTexts);
  DisposeObject(FClasses);
  DisposeObject(FEmitClasses);
  DisposeObject(FMethods);
  DisposeObject(FEnums);
  DisposeObject(FEnumOwners);
  DisposeObject(FEnumDependencyUnits);
  DisposeObject(FEnumDependencies);
  DisposeObject(FUnitConsts);
  DisposeObject(FUnitVars);
  DisposeObject(FGlobalNames);
  DisposeObject(FUnitConstOwners);
  DisposeObject(FUnitVarOwners);
  DisposeObject(FImportUnitNames);
  DisposeObject(FTypeUnits);
  if FEngine <> nil then
      DisposeObject(FEngine);
  inherited Destroy;
end;

procedure TZPSWrapperGenerator.CollectClassProc(const Name_: PSystemString;
  Obj_: TCore_Object);
begin
  if Obj_ is TTypeClassDecl then
    begin
      if GetEnvironmentVariable('ZPS_TRACE_COLLECT') <> '' then
          FDiagnostics.Add('collect class ' + TTypeClassDecl(Obj_).Name.Text +
            ' <- ' + FCollectUnit);
      { Generic classes are deliberately not wrapped. A specialization is only
        valid for one type-argument combination, and a wrong one still compiles:
        it would fail later, at run time, inside the host. }
      if TTypeClassDecl(Obj_).IsGeneric or
        (Pos('<', TTypeClassDecl(Obj_).Name.Text) > 0) then
          Exit;
      { In manual import mode only the classes the host named are kept, which keeps
        the generated unit small and its uses clause predictable. }
      if (not FAutoMode) and (FImportNames.Count > 0) and
        (not IsImportedClass(TTypeClassDecl(Obj_).Name.Text)) then
          Exit;
      if not TTypeClassDecl(Obj_).IsHostClass then
          if FClasses.IndexOf(Obj_) < 0 then
            begin
              FClasses.Add(Obj_);
              FClassOwners.AddObject(FCollectUnit, Obj_);
            end;
    end;
end;

procedure TZPSWrapperGenerator.AddUnitScopedNames(const ASource: string;
  AClear: Boolean);
{ A method declaration is unit-level only when it appears outside a type
  declaration. Record and class members are indented in all supported RTL/VCL
  sources, while interface routines start at column zero. This is the reliable
  discriminator: the parser reports every nested method with the same
  THeaderMethodStruct owner, so owner type alone cannot separate
  Types.IsZero from a real unit function. The scan runs once per unit and the
  resulting name set drives CollectTopMethodProc. }
var
  sl: TStringList;
  i, indent, p: Integer;
  lineText, trimmed, kw, rest, nameToken: string;
begin
  if AClear then
      FUnitScopedNames.Clear;
  sl := TStringList.Create;
  try
    sl.Text := ASource;
    for i := 0 to sl.Count - 1 do
      begin
        lineText := sl[i];
        trimmed := TrimLeft(lineText);
        indent := Length(lineText) - Length(trimmed);
        if (trimmed = '') or (indent > 2) then
            Continue;
        kw := LowerCase(trimmed);
        if Copy(kw, 1, 6) = 'class ' then
          begin
            trimmed := TrimLeft(Copy(trimmed, 7, Length(trimmed)));
            kw := LowerCase(trimmed);
          end;
        p := Pos(' ', trimmed);
        if p = 0 then
            Continue;
        kw := LowerCase(Copy(trimmed, 1, p - 1));
        if (kw <> 'function') and (kw <> 'procedure') and
          (kw <> 'constructor') and (kw <> 'destructor') then
            Continue;
        rest := Trim(Copy(trimmed, p + 1, Length(trimmed)));
        p := 1;
        while (p <= Length(rest)) and not (rest[p] in [' ', '(', ':', ';', '<']) do
            Inc(p);
        nameToken := Copy(rest, 1, p - 1);
        if nameToken <> '' then
            FUnitScopedNames.Add(nameToken);
      end;
  finally
    sl.Free;
  end;
end;

procedure TZPSWrapperGenerator.CollectTopMethodProc(const Name_: PSystemString;
  Obj_: TCore_Object);
begin
  if Obj_ is TMethodDecl then
    begin
      if Pos('<', TMethodDecl(Obj_).Name.Text) > 0 then
          Exit;
      { Only declarations owned by the unit header are real unit-level
        routines. Nested routines of a record or class also surface in the
        parser's method walk; emitting those as Unit.Func produces identifiers
        that do not exist at unit scope (Windows.IsZero, Types.IsZero, ...). }
      if (TMethodDecl(Obj_).Owner = nil) or
        (TMethodDecl(Obj_).Owner.Owner = nil) or
        (not (TMethodDecl(Obj_).Owner.Owner is THeaderMethodStruct)) then
          Exit;
      { Owner type alone is not enough: record/class members also surface as
        THeaderMethodStruct. Confirm the name was found at unit scope while
        scanning the current unit source. }
      if FUnitScopedNames.IndexOf(TMethodDecl(Obj_).Name.Text) < 0 then
          Exit;
      if FMethods.IndexOf(Obj_) < 0 then
        begin
          FMethods.Add(Obj_);
          FMethodOwners.AddObject(FCollectUnit, Obj_);
        end;
    end;
end;

procedure TZPSWrapperGenerator.CollectMemberProc(const Name_: PSystemString;
  Obj_: TCore_Object);
begin
  if Obj_ is TClassMember then
      FMembers.Add(Obj_);
end;

procedure TZPSWrapperGenerator.CollectParamProc(const Name_: PSystemString;
  Obj_: TCore_Object);
begin
  if Obj_ is TVarDecl then
      FTemp.Add(Obj_);
end;

function TZPSWrapperGenerator.KindOfType(AType: TTypeDecl;
  ACurrentClass: TTypeClassDecl): TZPSValueKind;
begin  { Map Pascal declaration types onto the seven script value kinds.
    TTypeLinkDecl needs special handling because a class can refer to itself
    before the type table has fully linked the name. }
  Result := zvVoid;
  if AType = nil then
      Exit;
  if AType is TTypeStringDecl then
      Result := zvString
  else if AType is TTypeBoolDecl then
      Result := zvBoolean
  else if (AType is TTypeByteDecl) or (AType is TTypeShortIntDecl) or
    (AType is TTypeWordDecl) or (AType is TTypeSmallIntDecl) or
    (AType is TTypeCardinalDecl) or (AType is TTypeIntDecl) or
    (AType is TTypeInt64Decl) or (AType is TTypeUInt64Decl) or
    (AType is TTypeSubRangeDecl) or (AType is TTypeEnumDecl) then
      Result := zvInteger
  else if (AType is TTypeSingleDecl) or (AType is TTypeDoubleDecl) or
    (AType is TTypeCurrencyDecl) then
      Result := zvFloat
  else if AType is TTypeClassDecl then
      Result := zvObject
  else if AType is TTypeLinkDecl then
    begin
      if (TTypeLinkDecl(AType).Link <> nil) and (TTypeLinkDecl(AType).Link <> AType) then
          Result := KindOfType(TTypeLinkDecl(AType).Link, ACurrentClass)
      else if (ACurrentClass <> nil) and
        (SameText(TTypeLinkDecl(AType).LinkDecl.Text, ACurrentClass.Name.Text) or
         SameText(AType.Name.Text, ACurrentClass.Name.Text) or
         SameText(AType.DeclText.Text, ACurrentClass.Name.Text)) then
          Result := zvObject;
    end
  else if AType is TTypeVariantDecl then
      Result := zvVariant;
end;

function TZPSWrapperGenerator.KindName(AKind: TZPSValueKind): string;
begin
  case AKind of
    zvInteger: Result := 'Integer';
    zvFloat: Result := 'Double';
    zvBoolean: Result := 'Boolean';
    zvString: Result := 'String';
    zvObject: Result := 'TObject';
    zvVariant: Result := 'Variant';
  else
    Result := 'Variant';
  end;
end;

function TZPSWrapperGenerator.SafeKindOfType(AType: TTypeDecl;
  ACurrentClass: TTypeClassDecl): TZPSValueKind;
begin
  { Tolerant parsing can leave a parameter type pointing at a declaration
    that was discarded after a syntax error. Ask for its kind defensively so
    one damaged routine cannot abort whole-unit generation. }
  Result := zvVoid;
  try
    Result := KindOfType(AType, ACurrentClass);
  except
    on E: Exception do
      begin
        Result := zvVoid;
        FDiagnostics.Add('type.kind skipped: ' + E.Message);
      end;
  end;
end;

function TZPSWrapperGenerator.KindEnum(AKind: TZPSValueKind): string;
begin
  case AKind of
    zvInteger: Result := 'zvInteger';
    zvFloat: Result := 'zvFloat';
    zvBoolean: Result := 'zvBoolean';
    zvString: Result := 'zvString';
    zvObject: Result := 'zvObject';
    zvVariant: Result := 'zvVariant';
  else
    Result := 'zvVoid';
  end;
end;

function TZPSWrapperGenerator.UnitOfType(AType: TTypeDecl): string;
var
  typeList: TTypeList;
  typeStruct: TTypeStruct;
  eng: TParsingEngine;
begin
  Result := '';
  if AType = nil then
      Exit;
  typeList := AType.Owner;
  if typeList = nil then
      Exit;
  typeStruct := typeList.Owner;
  if typeStruct = nil then
      Exit;
  eng := typeStruct.OwnerParsingEngine;
  if (eng = nil) or (eng.CodeStruct = nil) then
      Exit;
  Result := eng.CodeStruct.Name.Text;
end;

function TZPSWrapperGenerator.FindUsedEngine(const AUnitName: string): TParsingEngine;
var
  i: Integer;
  u: TParsingEngine;
begin
  Result := nil;
  if Trim(AUnitName) = '' then
      Exit;
  if (FEngine <> nil) and (FEngine.CodeStruct <> nil) and
    SameText(FEngine.CodeStruct.Name.Text, AUnitName) then
    begin
      Result := FEngine;
      Exit;
    end;
  if FEngine = nil then
      Exit;
  for i := 0 to FEngine.LoadedUnits.Count - 1 do
    if FEngine.LoadedUnits[i] is TParsingEngine then
      begin
        u := TParsingEngine(FEngine.LoadedUnits[i]);
        if (u.CodeStruct <> nil) and SameText(u.CodeStruct.Name.Text, AUnitName) then
          begin
            Result := u;
            Exit;
          end;
      end;
end;

function TZPSWrapperGenerator.FindLoadedNonGenericClass(
  const AName: string): TTypeClassDecl;

  function MatchEngine(AEng: TParsingEngine): TTypeClassDecl;
  var
    t: TTypeDecl;
  begin
    Result := nil;
    if (AEng = nil) or (AEng.CodeStruct = nil) then
        Exit;
    t := AEng.CodeStruct.Header.TypeContainer.TypeList[ToU(AName)];
    if (t is TTypeClassDecl) and (not TTypeClassDecl(t).IsGeneric) then
        Exit(TTypeClassDecl(t));
    t := AEng.CodeStruct.Imp.TypeContainer.TypeList[ToU(AName)];
    if (t is TTypeClassDecl) and (not TTypeClassDecl(t).IsGeneric) then
        Exit(TTypeClassDecl(t));
  end;

var
  i: Integer;
  eng: TParsingEngine;
begin
  Result := nil;
  if FEngine = nil then
      Exit;
  Result := MatchEngine(FEngine);
  if Result <> nil then
      Exit;
  for i := 0 to FEngine.LoadedUnits.Count - 1 do
    if FEngine.LoadedUnits[i] is TParsingEngine then
      begin
        eng := TParsingEngine(FEngine.LoadedUnits[i]);
        Result := MatchEngine(eng);
        if Result <> nil then
            Exit;
      end;
end;

function TZPSWrapperGenerator.TypeRefName(AType: TTypeDecl;
  const ADeclared, AContextUnit: string): string;
var
  eng: TParsingEngine;
  unitName, bareName, declaredText, prefix, suffix: string;
  localType: TTypeDecl;
  nestedOwner: TTypeClassDecl;
  p: Integer;
begin
  { FPC's `int` is both a 32-bit ordinal type and the floating `Int()` helper.
    `int(x)` then selects the float helper and fails argument type checks. Spell
    the ordinal type explicitly in generated code. }
  if SameText(ADeclared, 'int') or SameText(ADeclared, 'long') then
    begin
      Result := 'LongInt';
      Exit;
    end;
  Result := ADeclared;
  if (AType = nil) or (ADeclared = '') then
      Exit;
  declaredText := ADeclared;

  { Nested declarations are written as TList.TDirection. Resolve the prefix
    class and qualify the whole nested path; otherwise the first dot would make
    the generic check below skip the name entirely. }
  if Pos('.', declaredText) > 0 then
    begin
      p := Pos('.', declaredText);
      prefix := Copy(declaredText, 1, p - 1);
      suffix := Copy(declaredText, p + 1, Length(declaredText));
      nestedOwner := FindLoadedNonGenericClass(prefix);
      if nestedOwner <> nil then
        begin
          unitName := UnitOfType(nestedOwner);
          if (unitName <> '') and (not SameText(unitName, 'System')) then
              Result := unitName + '.' + prefix + '.' + suffix
          else
              Result := prefix + '.' + suffix;
          Exit;
        end;
      Exit;
    end;

  { Resolve the declaration again inside the current unit before trusting the
    cached type object. The parser's link field can be shared by name, and the
    first cached object may belong to another unit (the TList case). }
  if (AContextUnit <> '') and (Pos('.', declaredText) = 0) and
    not (AType is TTypePointerDecl) and not (AType is TTypeArrayDecl) then
    begin
      eng := FindUsedEngine(AContextUnit);
      if eng <> nil then
        begin
          localType := eng.FindOverType(ToU(declaredText), True, False);
          { An unqualified non-generic name must not be bound to a generic
            declaration from a later unit. Vcl.Controls uses both System.Classes
            and System.Generics.Collections; TList must mean the non-generic
            System.Classes class, not TList<T>. }
          if (localType is TTypeClassDecl) and
            TTypeClassDecl(localType).IsGeneric and
            (Pos('<', declaredText) = 0) then
              localType := FindLoadedNonGenericClass(declaredText);
          if localType <> nil then
              AType := localType;
        end;
    end;

  { Qualify every resolved non-System type, including aliases. The generated
    unit is outside the source unit, so an unqualified alias such as LCL's
    WParam is not visible merely because the declaring class is imported. The
    previous class/record/enum-only rule left WParam/LParam unresolved after
    unrelated closure units were removed. }
  if Pos('.', ADeclared) > 0 then
      Exit;
  if Pos('<', ADeclared) > 0 then
    begin
      Result := ADeclared;
      Exit;
    end;

  unitName := UnitOfType(AType);
  { The parser may bind an alias to its underlying System type (WParam ->
    Int64), losing the alias declaring unit. Prefer the name map when it names
    a real non-System unit, otherwise keep the System binding. }
  if SameText(unitName, 'System') or (unitName = '') then
    begin
      bareName := FTypeUnits.Values[ADeclared];
      if (bareName <> '') and (not SameText(bareName, 'System')) then
          unitName := bareName;
    end;
  if (unitName = '') or SameText(unitName, 'System') then
      Exit;

  { Keep the spelling used by the declaration for aliases: the alias object's
    own name may be a different casing or the underlying type name. }
  if (AType is TTypeClassDecl) or (AType is TTypeRecordDecl) or
    (AType is TTypeEnumDecl) then
    begin
      bareName := AType.Name.Text;
      if bareName = '' then
          bareName := ADeclared;
      p := Pos('.', bareName);
      if p > 0 then
          bareName := Copy(bareName, p + 1, Length(bareName));
    end
  else
      bareName := ADeclared;
  Result := unitName + '.' + bareName;
end;

function TZPSWrapperGenerator.ParamTypeName(AVar: TVarDecl;
  const AContextUnit: string): string;
begin
  Result := AVar.TypeDecl.Text;
  if Result = '' then
      Result := KindName(SafeKindOfType(AVar.ValueType));
  Result := TypeRefName(AVar.ValueType, Result, AContextUnit);
end;

{ Turns a parser name into an identifier fragment. A generic host class is
  recorded as "TMD5<T>" (or "TMD5<T, U>"), and pasting that into a method name
  produced "Gen_TMD5>_Create_2" - a hard syntax error. Keep only identifier
  characters; the '.' -> '_' rule is historical and stays. }
function TZPSWrapperGenerator.IdentFragment(const AText: string): string;
var
  i: Integer;
  ch: Char;
begin
  Result := '';
  for i := 1 to Length(AText) do
    begin
      ch := AText[i];
      if ch = '.' then
          Result := Result + '_'
      else if (ch in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_']) then
          Result := Result + ch;
    end;
  if Result = '' then
      Result := 'Item';
end;

{ Reserved words that must never be pasted in as a generated identifier.
  A tolerant parse can hand back a declaration name that collides with a
  keyword; emitting it produced "expected identifier" errors far from the cause. }
function ZPSIsReservedWord(const AText: string): Boolean;
const
  Reserved: array [0 .. 45] of string = ('and', 'array', 'as', 'asm', 'begin',
    'case', 'class', 'const', 'constructor', 'destructor', 'dispinterface',
    'div', 'do', 'downto', 'else', 'end', 'except', 'exports', 'file',
    'finalization', 'finally', 'for', 'function', 'goto', 'if', 'implementation',
    'in', 'inherited', 'initialization', 'inline', 'interface', 'is', 'label',
    'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'out', 'packed',
    'procedure', 'program', 'property', 'raise');
var
  i: Integer;
  n: string;
begin
  Result := False;
  n := LowerCase(Trim(AText));
  if n = '' then
      Exit;
  for i := Low(Reserved) to High(Reserved) do
    if n = Reserved[i] then
        Exit(True);
end;

{ True when AText can be pasted into generated code as a name. A tolerant parse
  of a generic declaration can leave fragments such as "TMD5>" behind; emitting
  those produced "Z.UnicodeMixedLib.TMD5>.Create()" and broke the build, so
  such classes are skipped with a diagnostic instead of guessed at. }
function TZPSWrapperGenerator.IsCleanIdentifier(const AText: string): Boolean;
var
  i: Integer;
  ch: Char;
begin
  Result := AText <> '';
  if not Result then
      Exit;
  if not (AText[1] in ['a' .. 'z', 'A' .. 'Z', '_']) then
      Exit(False);
  for i := 2 to Length(AText) do
    begin
      ch := AText[i];
      if not (ch in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_']) then
          Exit(False);
    end;
  if ZPSIsReservedWord(AText) then
      Exit(False);
end;

function TZPSWrapperGenerator.HandlerName(const AClassName, AMemberName: string): string;
begin
  Inc(FHandlerIndex);
  Result := 'Gen_' + IdentFragment(AClassName) + '_' +
    IdentFragment(AMemberName) + '_' + IntToStr(FHandlerIndex);
end;

function TZPSWrapperGenerator.ArgExpr(const AVar: TVarDecl; AIndex: Integer;
  ACurrentClass: TTypeClassDecl; const AContextUnit: string): string;
var
  kind: TZPSValueKind;
  typeName: string;
begin
  kind := SafeKindOfType(AVar.ValueType, ACurrentClass);
  if (kind = zvVoid) and (ACurrentClass <> nil) and
    SameText(AVar.TypeDecl.Text, ACurrentClass.Name.Text) then
      kind := zvObject;
  case kind of
    zvInteger:
      Result := AssignExpr(AVar.ValueType, ParamTypeName(AVar, AContextUnit),
        'AArgs[' + IntToStr(AIndex) + '].IntValue', AContextUnit);
    zvFloat:
      Result := AssignExpr(AVar.ValueType, ParamTypeName(AVar, AContextUnit),
        'AArgs[' + IntToStr(AIndex) + '].FloatValue', AContextUnit);
    zvBoolean: Result := 'AArgs[' + IntToStr(AIndex) + '].BoolValue';
    zvString: Result := 'AArgs[' + IntToStr(AIndex) + '].StrValue';
    zvObject:
      begin
        typeName := ParamTypeName(AVar, AContextUnit);
        if typeName = '' then
            typeName := 'TObject';
        Result := typeName + '(AArgs[' + IntToStr(AIndex) + '].ObjValue)';
      end;
    zvVariant: Result := 'AArgs[' + IntToStr(AIndex) + '].VariantValue';
  else
    Result := 'AArgs[' + IntToStr(AIndex) + '].VariantValue';
  end;
end;

{ Builds the expression that stores AValue into a slot of AType, adding the casts
  the variant-based storage needs: Ord for enumerations, the class name for object
  references, and a plain variant read for everything else. }
function TZPSWrapperGenerator.AssignExpr(AType: TTypeDecl;
  const ATypeName, AValue, AContextUnit: string): string;
var
  typeName: string;
begin
  { Enum assignments need an explicit ordinal cast. Object assignments also
    need an explicit class/interface cast: the runtime value is stored as
    TObject, while the target property or field is strongly typed (for example
    TWinControl or TCollectionItem). Without the cast Delphi rejects the
    generated unit with E2010. }
  typeName := TypeRefName(AType, ATypeName, AContextUnit);
  if (AType is TTypeEnumDecl) and (typeName <> '') then
      Result := typeName + '(' + AValue + ')'
  else if (typeName <> '') and (Pos('.IntValue', AValue) > 0) then
      { The VM stores ordinals as Int64. Passing that value to a parameter or
        property typed Integer/SmallInt/Byte can select the wrong overloaded
        method (for example ScaleValue(Double)) or fail the assignment. Cast
        to the declared ordinal type at the call site. }
      Result := typeName + '(' + AValue + ')'
  else if (typeName <> '') and (Pos('.FloatValue', AValue) > 0) then
    begin
      { Never cast a float argument. A type cast such as Single(x) or an alias
        of it (TGeoFloat(x)) is rejected by both compilers when x is a Double,
        and the cast buys nothing: the VM hands out a Double and assignment
        conversion widens or narrows it to whatever the parameter declares. }
      Result := AValue;
    end  else if (typeName <> '') and (Pos('.ObjValue', AValue) > 0) then
      Result := typeName + '(' + AValue + ')'
  else
      Result := AValue;
end;

function TZPSWrapperGenerator.ArgField(AKind: TZPSValueKind): string;
begin
  case AKind of
    zvInteger: Result := 'IntValue';
    zvFloat: Result := 'FloatValue';
    zvBoolean: Result := 'BoolValue';
    zvString: Result := 'StrValue';
    zvObject: Result := 'ObjValue';
    zvVariant: Result := 'VariantValue';
  else
    Result := 'VariantValue';
  end;
end;

function TZPSWrapperGenerator.WrapResult(AKind: TZPSValueKind; const AExpr: string): string;
begin
  case AKind of
    zvInteger: Result := 'ZPSInt(' + AExpr + ')';
    zvFloat: Result := 'ZPSFloat(' + AExpr + ')';
    zvBoolean: Result := 'ZPSBool(' + AExpr + ')';
    zvString: Result := 'ZPSStr(' + AExpr + ')';
    zvObject: Result := 'ZPSObj(' + AExpr + ')';
    zvVariant: Result := 'ZPSVariant(' + AExpr + ')';
  else
    Result := 'ZPSVoid';
  end;
end;

function TZPSWrapperGenerator.WrapResultTyped(AType: TTypeDecl;
  AKind: TZPSValueKind; const AExpr: string): string;
begin
  { An enumerated result reaches the host as its ordinal, never as a variant
    holding an enum, so narrow it here; other kinds only need WrapResult. }
  if (AKind = zvInteger) and (AType is TTypeEnumDecl) then
      Result := 'ZPSInt(Ord(' + AExpr + '))'
  else
      Result := WrapResult(AKind, AExpr);
end;

function TZPSWrapperGenerator.HandlerRef(const AName: string): string;
begin
  if AName = '' then
      Result := 'nil'
  else
      Result := 'FHost.' + AName;
end;

function TZPSWrapperGenerator.JoinArgs(AArgs: TPascalStringList): string;
var
  i: Integer;
begin
  Result := '';
  if AArgs = nil then
      Exit;
  for i := 0 to AArgs.Count - 1 do
    begin
      if i > 0 then
          Result := Result + ', ';
      Result := Result + AArgs[i];
    end;
end;

function TZPSWrapperGenerator.VariantLiteral(const AValue: Variant): string;
var
  fs: TFormatSettings;
  v: Double;
  s: string;
begin
  if VarIsNull(AValue) or VarIsEmpty(AValue) then
      Result := 'Null'
  else if VarIsStr(AValue) then
      Result := '''' + StringReplace(VarToStr(AValue), '''', '''''', [rfReplaceAll]) + ''''
  else if VarType(AValue) = varBoolean then
    begin
      if AValue then
          Result := 'True'
      else
          Result := 'False';
    end
  else if VarIsOrdinal(AValue) then
      Result := IntToStr(AValue)
  else if VarIsFloat(AValue) then
    begin
      { FloatToStr uses the process locale ("," as decimal separator on many
        European systems) and only 15 significant digits, so a generated unit
        could carry "3,5" - a compile error - or a value that no longer round
        trips. Format with an invariant separator and full precision instead.
        A non finite result is reported as empty so the caller can skip the
        declaration and explain why: "Inf" is not a Pascal literal. }
      v := AValue;
      { The global format settings variable has a different name per compiler;
        both are the machine defaults, only the decimal separator is forced. }
      {$IFDEF FPC}
      fs := DefaultFormatSettings;
      {$ELSE}
      fs := FormatSettings;
      {$ENDIF}
      fs.DecimalSeparator := '.';
      fs.ThousandSeparator := #0;
      { No Math unit on purpose: NaN fails the self comparison and an infinity
        exceeds the largest Double, so both are caught without IsNan/IsInfinite,
        which live in different units on FPC and Delphi. }
      if (v <> v) or (Abs(v) > 1.7976931348623157E308) then
          Result := ''
      else
        begin
          s := FloatToStrF(v, ffGeneral, 17, 0, fs);
          if (Pos('e', s) > 0) then
              s := StringReplace(s, 'e', 'E', [rfReplaceAll]);
          Result := s;
        end;
    end
  else
      Result := VarToStr(AValue);
end;

{ Accepts only a bare numeric literal and returns it with an invariant decimal
  separator, otherwise an empty string. The parser evaluates float constants
  through a Variant that can narrow them to Single (a Double constant declared
  as 1.7E+308 comes back as +Inf), so the emitter prefers the literal the unit
  actually wrote. }
function TZPSWrapperGenerator.NumericLiteralText(const AText: string): string;
var
  i, dotCount, expCount: Integer;
  s: string;
  hasDigit, hasExpDigit: Boolean;
  ch: Char;
begin
  Result := '';
  s := Trim(AText);
  if s = '' then
      Exit;
  { A trailing type cast or unit qualifier means this is not a plain literal. }
  dotCount := 0;
  expCount := 0;
  hasDigit := False;
  for i := 1 to Length(s) do
    begin
      ch := s[i];
      case ch of
        '0' .. '9':
          begin
            hasDigit := True;
            if expCount > 0 then
                hasExpDigit := True;
          end;
        ',':
          begin
            { Tolerate a locale written literal, but only before the exponent. }
            if (expCount > 0) or (dotCount > 0) then
                Exit;
            Inc(dotCount);
          end;
        '.':
          begin
            if (expCount > 0) or (dotCount > 0) then
                Exit;
            Inc(dotCount);
          end;
        'e', 'E':
          begin
            if (expCount > 0) or (not hasDigit) then
                Exit;
            Inc(expCount);
            hasExpDigit := False;
          end;
        '+', '-':
          begin
            { A sign is only legal right after the exponent marker, or as the
              very first character of a negative literal. }
            if not ((i = 1) or (s[i - 1] in ['e', 'E'])) then
                Exit;
          end;
        else
            Exit;
      end;
    end;
  if not hasDigit then
      Exit;
  if (expCount > 0) and (not hasExpDigit) then
      Exit;
  Result := StringReplace(s, ',', '.', [rfReplaceAll]);
end;

{ Literal text for a const: the source form when it is a plain number, else the
  evaluated value. Returns an empty string when neither can be emitted. }
function TZPSWrapperGenerator.ConstLiteral(c: TConstDecl;
  const AUnitTag: string): string;
var
  lit: string;
begin
  Result := '';
  if c = nil then
      Exit;
  { Integers, booleans and strings survive the parser exactly, so keep the
    evaluated value for them: re-emitting "9.223372036854775807E+18" would turn
    an Int64 constant into a real one. Only floats need the source text. }
  if not VarIsFloat(c.Value) then
    begin
      Result := VariantLiteral(c.Value);
      Exit;
    end;
  lit := NumericLiteralText(c.ValueTextDecl);
  if lit <> '' then
    begin
      { A single or double literal keeps its own digits, so nothing is lost. }
      Result := lit;
      Exit;
    end;
  Result := VariantLiteral(c.Value);
  if Result = '' then
      FDiagnostics.Add('skip non-finite const ' + c.Name.Text + AUnitTag);
end;

function TZPSWrapperGenerator.VarLiteral(const AValue: Variant;
  const AName, AUnitTag: string): string;
begin
  { Global variables have no source text to fall back on, so a value that does
    not fit a Pascal literal is reported and the declaration is skipped. }
  Result := VariantLiteral(AValue);
  if Result = '' then
      FDiagnostics.Add('skip non-finite global var ' + AName + AUnitTag);
end;

function TZPSWrapperGenerator.BaseNameOf(AClass: TTypeClassDecl): string;
begin
  { Prefer the resolved base class, then the literal base name recorded by the
    parser. Do not silently rewrite an unresolved base to TObject: that loses
    the real inheritance chain and makes EmitClass invent a parameterless
    constructor that the base class does not actually provide. }
  if (AClass <> nil) and (AClass.InheritedDecl <> nil) then
      Result := AClass.InheritedDecl.Name.Text
  else if (AClass <> nil) and (AClass.InheritedName <> '') then
      Result := AClass.InheritedName
  else if (AClass <> nil) and (not SameText(AClass.Name.Text, 'TObject')) then
      { "TMyClass = class" without parentheses means an implicit TObject
        ancestor. InheritedName is empty in that case, but it is a real base,
        unlike an unresolved explicit base name. }
      Result := 'TObject'
  else
      Result := '';
end;

function TZPSWrapperGenerator.HostTypeName(AClass: TTypeClassDecl): string;
var
  i: Integer;
begin
  if AClass = nil then
      Exit('');
  { Fully qualify the host class with its owning unit only when two units in the
    closure export the same short identifier (for example Vcl.Controls.TMargins
    and Winapi.UxTheme.TMargins); then Delphi's "last unit wins" rule would bind
    casts to the wrong type. A unique name stays bare, because a qualified name
    breaks as soon as a prefix of the owner is itself a unit in the uses clause:
    Z.MiniAudio.Backend.AAudio.TmaAAudioBackend does not resolve once Z.MiniAudio
    is visible, since the compiler takes the prefix unit first and then looks for
    a member named Backend. }
  i := FClassNameCounts.IndexOfName(AClass.Name.Text);
  if (i >= 0) and (FClassNameCounts.ValueFromIndex[i] = '*') then
    begin
      i := FClassOwners.IndexOfObject(AClass);
      if (i >= 0) and (FClassOwners[i] <> '') then
          Exit(FClassOwners[i] + '.' + AClass.Name.Text);
    end;
  Result := AClass.Name.Text;
end;

procedure TZPSWrapperGenerator.CollectSortedParams(AList: TVarDeclList;
  AOut: TCore_ObjectList);
var
  i, j: Integer;
  tmp: TObject;
begin
  AOut.Clear;
  if AList = nil then
      Exit;
  FTemp.Clear;
  AList.FList.ProgressM(CollectParamProc);
  for i := 0 to FTemp.Count - 1 do
      AOut.Add(FTemp[i]);
  for i := 1 to AOut.Count - 1 do
    begin
      j := i;
      while (j > 0) and (TVarDecl(AOut[j - 1]).bPos > TVarDecl(AOut[j]).bPos) do
        begin
          tmp := AOut[j - 1];
          AOut[j - 1] := AOut[j];
          AOut[j] := tmp;
          Dec(j);
        end;
    end;
end;

procedure TZPSWrapperGenerator.HashObjects(AHash: THashObjectList;
  AOut: TCore_ObjectList);
var
  names: TPascalStringList;
  i: Integer;
  obj: TCore_Object;
begin
  AOut.Clear;
  if AHash = nil then
      Exit;
  names := TPascalStringList.Create;
  try
    AHash.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        obj := AHash.Find(names[i]);
        if obj <> nil then
            AOut.Add(obj);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TZPSWrapperGenerator.ClassBodyEndPos(AClass: TTypeClassDecl): Integer;
var
  txt, word: string;
  i, j, L, depth, wordEnd: Integer;
  c: Char;
  prev: Char;
begin
  Result := MaxInt;
  if (AClass = nil) or (AClass.DeclText.Text = '') then
      Exit;
  { Use the explicit .Text conversion. Passing the TPascalString record
    directly to System.Copy can select a ShortString overload on FPC and
    silently truncate the declaration to 255 characters, which makes every
    member after the first screenful appear to be outside the class body. }
  txt := AClass.DeclText.Text;
  L := Length(txt);
  i := 1;
  depth := 0;
  while i <= L do
    begin
      c := txt[i];
      if c = '''' then
        begin
          Inc(i);
          while i <= L do
            if txt[i] = '''' then
              begin
                if (i < L) and (txt[i + 1] = '''') then
                    Inc(i, 2)
                else
                  begin
                    Inc(i);
                    Break;
                  end;
              end
            else
                Inc(i);
        end
      else if c = '{' then
        begin
          Inc(i);
          while (i <= L) and (txt[i] <> '}') do
              Inc(i);
          if i <= L then
              Inc(i);
        end
      else if (c = '/') and (i < L) and (txt[i + 1] = '/') then
        begin
          Inc(i, 2);
          while (i <= L) and (txt[i] <> #10) and (txt[i] <> #13) do
              Inc(i);
        end
      else if c in ['A'..'Z', 'a'..'z', '_'] then
        begin
          j := i;
          while (j <= L) and (txt[j] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
              Inc(j);
          wordEnd := j;
          word := LowerCase(Copy(txt, i, j - i));
          if (GetEnvironmentVariable('ZPS_TRACE_BODY') = '1') and
            SameText(AClass.Name.Text, 'TArray') then
              WriteLn('DBGBODYSCAN word=[', word, '] depth=', depth, ' i=', i);
          if depth = 0 then
            begin
              if SameText(word, 'class') then
                  depth := 1;
            end
          else
            begin
              if SameText(word, 'class') or SameText(word, 'record') or
                SameText(word, 'object') or SameText(word, 'interface') then
                begin
                  { Count only a real nested type body. A "class function" or
                    "class property" modifier is not a body, and a "class of"
                    reference is not a body either. }
                  j := i - 1;
                  while (j >= 1) and (txt[j] <= ' ') do
                      Dec(j);
                  prev := #0;
                  if j >= 1 then
                      prev := txt[j];
                  if (prev = '=') or (prev = ':') then
                    begin
                      wordEnd := i + Length(word);
                      while (wordEnd <= L) and (txt[wordEnd] <= ' ') do
                          Inc(wordEnd);
                      if not SameText(Copy(txt, wordEnd, 2), 'of') then
                          Inc(depth);
                    end;
                end
              else if SameText(word, 'end') then
                begin
                  Dec(depth);
                  if depth = 0 then
                    begin
                      Result := AClass.bPos + i - 1;
                      Exit;
                    end;
                end;
            end;
          i := wordEnd;
        end
      else
          Inc(i);
    end;
end;

procedure TZPSWrapperGenerator.CollectMembers(AClass: TTypeClassDecl;
  AOut: TCore_ObjectList);
var
  i, bodyEnd: Integer;
  member: TClassMember;
  bodyText: string;
begin
  AOut.Clear;
  if AClass = nil then
      Exit;
  bodyEnd := ClassBodyEndPos(AClass);
  bodyText := '';
  if (bodyEnd <> MaxInt) and (bodyEnd > AClass.bPos) then
      bodyText := Copy(AClass.DeclText.Text, 1, bodyEnd - AClass.bPos);
  FDiagnostics.Add(Format('body slice %s bPos=%d bodyEnd=%d declLen=%d sliceLen=%d tailStart=[%s]',
    [AClass.Name.Text, AClass.bPos, bodyEnd, Length(AClass.DeclText.Text),
     Length(bodyText), Copy(bodyText, Length(bodyText) - 40, 41)]));
  for i := 0 to AClass.Overloads.Count - 1 do
    begin
      member := TClassMember(AClass.Overloads[i]);
      { The tolerant parser can lose the end of a class when a generic method
        signature contains default values, causing the next class's members to
        be attached to the previous class. Keep only members whose declaration
        name actually occurs inside the class body computed from the
        declaration text. }
      if (bodyEnd = MaxInt) or (Pos(member.Name.Text, bodyText) > 0) then
          AOut.Add(member)
      else
          FDiagnostics.Add('body filter drop: ' + AClass.Name.Text + '.' +
            member.Name.Text);
    end;
end;

procedure TZPSWrapperGenerator.EmitMethod(AClass: TTypeClassDecl;
  AMethod: TClassMethod);
var
  args: TPascalStringList;
  i: Integer;
  kind, retKind: TZPSValueKind;
  retType: TTypeDecl;
  supported, isCtor, isClassMethod: Boolean;
  hname, callExpr, resultExpr, kinds, refExpr, hostType: string;
begin
  { Do not emit members that cannot be marshalled safely. Unsupported params
    (var/out, arrays, records, pointers) are recorded in Diagnostics and the
    whole method is skipped so the generated unit stays compilable. }
  if SameText(AMethod.Name.Text, 'Free') or SameText(AMethod.Name.Text, 'Destroy') then
      Exit;
  { Private and protected members are not reachable from the generated unit, so a
    shim that called them would not compile. }
  if AMethod.Visibility in [cmvPrivate, cmvProtected] then
      Exit;
  { Abstract methods have no implementation in the wrapped class; a shim calling
    one produces a compile error or an abstract-error at run time. }
  if cmtAbstract in AMethod.ClassMethodTypes then
      Exit;
  { A class constructor or class destructor is invoked by the compiler, not by
    a normal "TClass.Create" call. Emitting it as an ordinary method produces
    invalid code such as "TMessageManager.UnInitialize();". They have no shim
    call semantics, so skip them. }
  if (cmtClass in AMethod.ClassMethodTypes) and
    ((cmdConstructor in AMethod.ClassMethodTypes) or
     (cmdDestroy in AMethod.ClassMethodTypes)) then
      Exit;
  args := TPascalStringList.Create;
  try
    CollectSortedParams(AMethod.ParamList.VarList, FParams);
    supported := True;
    for i := 0 to FParams.Count - 1 do
      begin
        kind := SafeKindOfType(TVarDecl(FParams[i]).ValueType, AClass);
        if (kind = zvVoid) and SameText(TVarDecl(FParams[i]).TypeDecl.Text, AClass.Name.Text) then
            kind := zvObject;
        if kind = zvVoid then
          begin
            supported := False;
            if TVarDecl(FParams[i]).ValueType <> nil then
                FDiagnostics.Add('skip unsupported param type: ' + AClass.Name.Text + '.' +
                  AMethod.Name.Text + ' class=' + TVarDecl(FParams[i]).ValueType.ClassName +
                  ' type=' + TVarDecl(FParams[i]).ValueType.Name.Text +
                  ' decl=' + TVarDecl(FParams[i]).TypeDecl.Text);
          end;
        if SameText(TVarDecl(FParams[i]).OperationDecl.Text, 'var') or
          SameText(TVarDecl(FParams[i]).OperationDecl.Text, 'out') then
          begin
            FDiagnostics.Add('skip var/out param method: ' + AClass.Name.Text + '.' + AMethod.Name.Text);
            supported := False;
          end;
        args.Add(ArgExpr(TVarDecl(FParams[i]), i, AClass, UnitOfClass(AClass)));
      end;
    if not supported then
        Exit;
    isCtor := cmdConstructor in AMethod.ClassMethodTypes;
    isClassMethod := (cmtClass in AMethod.ClassMethodTypes) or
      (cmtStatic in AMethod.ClassMethodTypes);
    retType := nil;
    if AMethod.ReturnDecl <> nil then
        retType := AMethod.ReturnDecl.ValueType;
    if isCtor then
        retKind := zvObject
    else if AMethod.ReturnDecl <> nil then
      begin
        retKind := SafeKindOfType(AMethod.ReturnDecl.ValueType, AClass);
        if (retKind = zvVoid) and SameText(AMethod.ReturnDecl.TypeDecl.Text, AClass.Name.Text) then
            retKind := zvObject;
      end
    else
        retKind := zvVoid;
    if (not isCtor) and (AMethod.ReturnDecl <> nil) and (retKind = zvVoid) then
      begin
        if AMethod.ReturnDecl.ValueType <> nil then
            FDiagnostics.Add('skip unsupported return type: ' + AClass.Name.Text + '.' +
              AMethod.Name.Text + ' class=' + AMethod.ReturnDecl.ValueType.ClassName +
              ' type=' + AMethod.ReturnDecl.ValueType.Name.Text +
              ' decl=' + AMethod.ReturnDecl.TypeDecl.Text);
        Exit;
      end;
    if (AMethod.ReturnDecl <> nil) and (retKind = zvVoid) then
        Exit;
    hname := HandlerName(AClass.Name.Text, AMethod.Name.Text);
    hostType := HostTypeName(AClass);
    FDecls.Add('    function ' + hname + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
    if isCtor then
      begin
        { A class may declare named constructors such as CreateNew or
          CreateSize. Always calling "ClassName.Create" selects a different
          overload (or an inherited constructor) and causes E2034/E2010.
          Invoke the declared constructor name instead. }
        callExpr := hostType + '.' + AMethod.Name.Text;
        resultExpr := 'ZPSObj(' + callExpr + '(' + JoinArgs(args) + '))';
      end
    else if isClassMethod then
      begin
        callExpr := hostType + '.' + AMethod.Name.Text;
        resultExpr := WrapResultTyped(retType, retKind, callExpr + '(' + JoinArgs(args) + ')');
      end
    else
      begin
        callExpr := hostType + '(AInstance).' + AMethod.Name.Text;
        resultExpr := WrapResultTyped(retType, retKind, callExpr + '(' + JoinArgs(args) + ')');
      end;
    FBodies.Add('function TGeneratedHost.' + hname +
      '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
    FBodies.Add('begin');
    if (not isCtor) and (retKind = zvVoid) then
      begin
        FBodies.Add('  ' + callExpr + '(' + JoinArgs(args) + ');');
        FBodies.Add('  Result := ZPSVoid;');
      end
    else
        FBodies.Add('  Result := ' + resultExpr + ';');
    FBodies.Add('end;');
    FBodies.Add('');
    kinds := '';
    for i := 0 to FParams.Count - 1 do
      begin
        if i > 0 then
            kinds := kinds + ', ';
        kind := SafeKindOfType(TVarDecl(FParams[i]).ValueType, AClass);
        if (kind = zvVoid) and SameText(TVarDecl(FParams[i]).TypeDecl.Text, AClass.Name.Text) then
            kind := zvObject;
        kinds := kinds + KindEnum(kind);
      end;
    if kinds = '' then
        kinds := '[]'
    else
        kinds := '[' + kinds + ']';
    if isCtor then
        retKind := zvObject;
    FRegs.Add('  info.AddMethodSimple(''' + AMethod.Name.Text + ''', ' +
      kinds + ', ' + KindEnum(retKind) + ', FHost.' + hname + ', ' +
      BoolToStr(isCtor, True) + ', ' + BoolToStr(isClassMethod, True) + ');');
  finally
    DisposeObject(args);
  end;
end;

{ Returns the declared index type from a property index specification such as
  `Index: Integer` or `x,y:integer`. }
function PropertyIndexBaseType(const ASpec: string): string;
var
  p: Integer;
begin
  p := 0;
  if Length(ASpec) > 0 then
    begin
      p := Length(ASpec);
      while (p >= 1) and (ASpec[p] <> ':') do
          Dec(p);
    end;
  if p > 0 then
      Result := Trim(Copy(ASpec, p + 1, Length(ASpec) - p))
  else
      Result := Trim(ASpec);
end;

{ Counts index parameters in a property index specification. `x,y:integer`
  declares two. Multi-dimensional indexed properties are not emitted yet. }
function PropertyIndexParamCount(const ASpec: string): Integer;
var
  i, colonPos: Integer;
begin
  Result := 1;
  if ASpec = '' then
      Exit;
  colonPos := Pos(':', ASpec);
  if colonPos = 0 then
      colonPos := Length(ASpec) + 1;
  for i := 1 to colonPos - 1 do
    if ASpec[i] in [',', ';'] then
        Inc(Result);
end;

procedure TZPSWrapperGenerator.EmitProperty(AClass: TTypeClassDecl;
  AProp: TClassMemberProperty);
var
  kind: TZPSValueKind;
  hget, hset, hostType: string;
  indexBase: string;
begin
  if AProp.Visibility in [cmvPrivate, cmvProtected] then
      Exit;
  indexBase := PropertyIndexBaseType(AProp.IndexType.Text);
  if AProp.NativeIndexed and (PropertyIndexParamCount(AProp.IndexType.Text) > 1) then
    begin
      FDiagnostics.Add('skip multi-dimensional indexed property: ' +
        AClass.Name.Text + '.' + AProp.Name.Text);
      Exit;
    end;
  if AProp.NativeIndexed and not (SameText(indexBase, 'Integer') or
    SameText(indexBase, 'LongInt') or SameText(indexBase, 'LongWord') or
    SameText(indexBase, 'Cardinal') or SameText(indexBase, 'Int64') or
    SameText(indexBase, 'NativeInt') or SameText(indexBase, 'SmallInt') or
    SameText(indexBase, 'Word') or SameText(indexBase, 'Byte') or
    SameText(indexBase, 'ShortInt')) then
    begin
      FDiagnostics.Add('skip non-integer indexed property: ' + AClass.Name.Text + '.' + AProp.Name.Text);
      Exit;
    end;
  kind := SafeKindOfType(AProp.ValueType, AClass);
  if kind = zvVoid then
      Exit;
  hostType := HostTypeName(AClass);
  hget := '';
  hset := '';
  if AProp.ReadDecl <> '' then
    begin
      hget := HandlerName(AClass.Name.Text, 'Get_' + AProp.Name.Text);
      FDecls.Add('    function ' + hget + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
      FBodies.Add('function TGeneratedHost.' + hget +
        '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
      FBodies.Add('begin');
      if AProp.NativeIndexed then
          FBodies.Add('  Result := ' + WrapResultTyped(AProp.ValueType, kind,
            hostType + '(AInstance).' + AProp.Name.Text + '[AArgs[0].IntValue]') + ';')
      else
          FBodies.Add('  Result := ' + WrapResultTyped(AProp.ValueType, kind,
            hostType + '(AInstance).' + AProp.Name.Text) + ';');
      FBodies.Add('end;');
      FBodies.Add('');
    end;
  if AProp.WriteDecl <> '' then
    begin
      hset := HandlerName(AClass.Name.Text, 'Set_' + AProp.Name.Text);
      FDecls.Add('    function ' + hset + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
      FBodies.Add('function TGeneratedHost.' + hset +
        '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
      FBodies.Add('begin');
      if AProp.NativeIndexed then
          FBodies.Add('  ' + hostType + '(AInstance).' + AProp.Name.Text +
            '[AArgs[1].IntValue] := ' + AssignExpr(AProp.ValueType, AProp.TypeDecl.Text,
            'AArgs[0].' + ArgField(kind), UnitOfClass(AClass)) + ';')
      else
          FBodies.Add('  ' + hostType + '(AInstance).' + AProp.Name.Text +
            ' := ' + AssignExpr(AProp.ValueType, AProp.TypeDecl.Text,
            'AArgs[0].' + ArgField(kind), UnitOfClass(AClass)) + ';');
      FBodies.Add('  Result := ZPSVoid;');
      FBodies.Add('end;');
      FBodies.Add('');
    end;
  if (hget = '') and (hset = '') then
      Exit;
  FRegs.Add('  info.AddProperty(''' + AProp.Name.Text + ''', ' + KindEnum(kind) +
    ', ' + BoolToStr(AProp.NativeIndexed, True) + ', ' + HandlerRef(hget) + ', ' +
    HandlerRef(hset) + ');');
end;

procedure TZPSWrapperGenerator.EmitField(AClass: TTypeClassDecl;
  AField: TClassMemberField);
var
  kind: TZPSValueKind;
  hget, hset, hostType: string;
begin
  if AField.Visibility in [cmvPrivate, cmvProtected] then
      Exit;
  kind := SafeKindOfType(AField.ValueType, AClass);
  if kind = zvVoid then
      Exit;
  hostType := HostTypeName(AClass);
  hget := HandlerName(AClass.Name.Text, 'Get_' + AField.Name.Text);
  hset := HandlerName(AClass.Name.Text, 'Set_' + AField.Name.Text);
  FDecls.Add('    function ' + hget + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('function TGeneratedHost.' + hget +
    '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('begin');
  FBodies.Add('  Result := ' + WrapResultTyped(AField.ValueType, kind,
    hostType + '(AInstance).' + AField.Name.Text) + ';');
  FBodies.Add('end;');
  FBodies.Add('');
  FDecls.Add('    function ' + hset + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('function TGeneratedHost.' + hset +
    '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('begin');
  FBodies.Add('  ' + hostType + '(AInstance).' + AField.Name.Text +
    ' := ' + AssignExpr(AField.ValueType, AField.TypeDecl.Text,
    'AArgs[0].' + ArgField(kind), UnitOfClass(AClass)) + ';');
  FBodies.Add('  Result := ZPSVoid;');
  FBodies.Add('end;');
  FBodies.Add('');
  FRegs.Add('  info.AddProperty(''' + AField.Name.Text + ''', ' + KindEnum(kind) +
    ', False, FHost.' + hget + ', FHost.' + hset + ');');
end;

procedure TZPSWrapperGenerator.EmitDefaultConstructor(AClass: TTypeClassDecl);
var
  hname, hostType: string;
begin
  hname := HandlerName(AClass.Name.Text, 'Create');
  hostType := HostTypeName(AClass);
  FDecls.Add('    function ' + hname + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('function TGeneratedHost.' + hname +
    '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
  FBodies.Add('begin');
  FBodies.Add('  Result := ZPSObj(' + hostType + '.Create());');
  FBodies.Add('end;');
  FBodies.Add('');
  FRegs.Add('  info.AddMethodSimple(''Create'', [], zvObject, FHost.' + hname + ', True, False);');
  FDiagnostics.Add('emit inherited constructor: ' + AClass.Name.Text);
end;

procedure TZPSWrapperGenerator.EmitClass(AClass: TTypeClassDecl);
var
  i: Integer;
  hasCtor: Boolean;
  baseClass: TTypeClassDecl;
  prop, srcProp: TClassMemberProperty;
  ownerUnit: string;
begin
  if AClass.IsClassHelper then
    begin
      FDiagnostics.Add('skip class helper: ' + AClass.Name.Text);
      Exit;
    end;
  { Declared only inside a conditional directive block: skip here too, because
    the whole-unit path emits classes straight from the parsed structure and
    never goes through AddEmitClass. }
  if (FConditionalNames.Count > 0) and
    (FConditionalNames.IndexOf(AClass.Name.Text) >= 0) then
    begin
      FDiagnostics.Add('skip conditional declaration: ' + AClass.Name.Text);
      Exit;
    end;
  { The parsed closure does not always contain the unit that owns an exception
    or helper class reached through a type reference (Math, PNGComn). Every
    emitted class body names its owner unit, so make that unit available. }
  if not IsCleanIdentifier(AClass.Name.Text) then
    begin
      FDiagnostics.Add('skip class with unusable name: ' + AClass.Name.Text);
      Exit;
    end;
  ownerUnit := UnitOfClass(AClass);
  if (ownerUnit <> '') and (FUsedUnits.IndexOf(ownerUnit) < 0) then
      FUsedUnits.Add(ownerUnit);
  CollectMembers(AClass, FMembers);
  if GetEnvironmentVariable('ZPS_TRACE_CLASS') <> '' then
      WriteLn('DBGBODY name=', AClass.Name.Text, ' bPos=', AClass.bPos,
        ' bodyEnd=', ClassBodyEndPos(AClass), ' declLen=', Length(AClass.DeclText.Text),
        ' members=', FMembers.Count);
  FDiagnostics.Add(Format('emit %s members=%d', [AClass.Name.Text, FMembers.Count]));
  for i := 0 to FMembers.Count - 1 do
      FDiagnostics.Add(Format('  member %s visibility=%d',
        [TClassMember(FMembers[i]).Name.Text, Ord(TClassMember(FMembers[i]).Visibility)]));
  FRegs.Add('  info := ARegistry.AddClass(''' + AClass.Name.Text + ''', ''' +
    BaseNameOf(AClass) + ''', ' + HostTypeName(AClass) + ');');
  hasCtor := False;
  for i := 0 to FMembers.Count - 1 do
    begin
      { Delphi interface-delegation clauses surface as members such as
        `IInterfaceComponentReference.GetComponent=iicrgetcomponent`. They are
        aliases, not callable methods, and the `=` is illegal in an identifier. }
      if (Pos('=', TClassMember(FMembers[i]).Name.Text) > 0) or
        (Pos('.', TClassMember(FMembers[i]).Name.Text) > 0) then
          Continue;
      if FMembers[i] is TClassMethod then
        begin
          if (cmdConstructor in TClassMethod(FMembers[i]).ClassMethodTypes) and
            (not (cmtClass in TClassMethod(FMembers[i]).ClassMethodTypes)) and
            (not (TClassMethod(FMembers[i]).Visibility in [cmvPrivate, cmvProtected])) then
              hasCtor := True;
          EmitMethod(AClass, TClassMethod(FMembers[i]));
        end
      else if FMembers[i] is TClassMemberProperty then
        begin
          prop := TClassMemberProperty(FMembers[i]);
          { Delphi publishes inherited properties by name only, without
            repeating the type: "property Caption;". The tolerant parser stores
            such a redeclaration with an empty type, so the wrapper must borrow
            the type and accessors from an ancestor declaration. }
          if (prop.ValueType = nil) or (prop.TypeDecl.Text = '') then
            begin
              srcProp := FindInheritedProperty(AClass, prop.Name.Text);
              if srcProp <> nil then
                begin
                  prop.ValueType := srcProp.ValueType;
                  prop.TypeDecl := srcProp.TypeDecl;
                  prop.IndexType := srcProp.IndexType;
                  prop.NativeIndexed := srcProp.NativeIndexed;
                  prop.ReadDecl := srcProp.ReadDecl;
                  prop.WriteDecl := srcProp.WriteDecl;
                end
              else
                  FDiagnostics.Add('inherited property unresolved: ' +
                    AClass.Name.Text + '.' + prop.Name.Text);
            end;
          EmitProperty(AClass, prop);
        end
      else if FMembers[i] is TClassMemberField then
          EmitField(AClass, TClassMemberField(FMembers[i]));
    end;
  if not hasCtor then
    begin
      { The tolerant parser can miss a constructor declaration after a long
        property list. Emitting a synthetic parameterless Create for such a
        class still fails because the real constructor requires arguments
        (E2035). If the declaration text mentions a constructor, do not invent
        one; the class remains usable through inherited members and a later
        parser fix can expose the real signature. }
      if DeclHasInstanceConstructor(AClass.DeclText.Text) then
        begin
          FDiagnostics.Add('skip default constructor for class with unparsed constructor: ' +
            AClass.Name.Text);
          Exit;
        end;
      baseClass := FindClassByName(BaseNameOf(AClass));
      if baseClass = nil then
        begin
          if SameText(BaseNameOf(AClass), 'TObject') then
              EmitDefaultConstructor(AClass);
        end
      else
        begin
          CollectMembers(baseClass, FMembers);
          for i := 0 to FMembers.Count - 1 do
            if FMembers[i] is TClassMethod then
              if (cmdConstructor in TClassMethod(FMembers[i]).ClassMethodTypes) and
                (not (TClassMethod(FMembers[i]).Visibility in [cmvPrivate, cmvProtected])) then
                  EmitMethod(AClass, TClassMethod(FMembers[i]));
        end;
    end;
end;

function TZPSWrapperGenerator.UnitOfClass(AClass: TTypeClassDecl): string;
var
  i: Integer;
begin
  Result := FBaseUnit;
  if AClass = nil then
      Exit;
  i := FClassOwners.IndexOfObject(AClass);
  if i >= 0 then
      Result := FClassOwners[i];
end;

function TZPSWrapperGenerator.UnitOfMethod(AMethod: TMethodDecl): string;
var
  i: Integer;
begin
  Result := FBaseUnit;
  if AMethod = nil then
      Exit;
  i := FMethodOwners.IndexOfObject(AMethod);
  if i >= 0 then
      Result := FMethodOwners[i];
end;

procedure TZPSWrapperGenerator.EmitUnitMethod(AMethod: TMethodDecl);
var
  args: TPascalStringList;
  i: Integer;
  kind, retKind: TZPSValueKind;
  retType: TTypeDecl;
  supported: Boolean;
  hname, callExpr, resultExpr, kinds: string;
begin
  { Whole-unit mode exposes interface routines exactly like class methods:
    supported scalar/object parameters are marshalled and unsupported shapes
    are skipped with a diagnostic instead of breaking the generated unit. }
  if (AMethod = nil) or (AMethod.Name.Text = '') then
      Exit;
  args := TPascalStringList.Create;
  try
    CollectSortedParams(AMethod.ParamList.VarList, FParams);
    supported := True;
    for i := 0 to FParams.Count - 1 do
      begin
        kind := SafeKindOfType(TVarDecl(FParams[i]).ValueType);
        if kind = zvVoid then
          begin
            supported := False;
            if TVarDecl(FParams[i]).ValueType <> nil then
                FDiagnostics.Add('skip unsupported unit param: ' + AMethod.Name.Text +
                  ' decl=' + TVarDecl(FParams[i]).TypeDecl.Text);
          end;
        if SameText(TVarDecl(FParams[i]).OperationDecl.Text, 'var') or
          SameText(TVarDecl(FParams[i]).OperationDecl.Text, 'out') then
          begin
            FDiagnostics.Add('skip var/out unit routine: ' + AMethod.Name.Text);
            supported := False;
          end;
        if supported then
            args.Add(ArgExpr(TVarDecl(FParams[i]), i, nil, UnitOfMethod(AMethod)));
      end;
    if not supported then
        Exit;
    retType := nil;
    if AMethod.ReturnDecl <> nil then
      begin
        retType := AMethod.ReturnDecl.ValueType;
        retKind := SafeKindOfType(retType);
        if retKind = zvVoid then
          begin
            FDiagnostics.Add('skip unsupported unit return: ' + AMethod.Name.Text +
              ' decl=' + AMethod.ReturnDecl.TypeDecl.Text);
            Exit;
          end;
      end
    else
        retKind := zvVoid;
    hname := HandlerName(UnitOfMethod(AMethod), AMethod.Name.Text);
    FDecls.Add('    function ' + hname + '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
    callExpr := UnitOfMethod(AMethod) + '.' + AMethod.Name.Text;
    if retKind = zvVoid then
        resultExpr := 'ZPSVoid'
    else
        resultExpr := WrapResultTyped(retType, retKind, callExpr + '(' + JoinArgs(args) + ')');
    FBodies.Add('function TGeneratedHost.' + hname +
      '(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue;');
    FBodies.Add('begin');
    if retKind = zvVoid then
      begin
        FBodies.Add('  ' + callExpr + '(' + JoinArgs(args) + ');');
        FBodies.Add('  Result := ZPSVoid;');
      end
    else
        FBodies.Add('  Result := ' + resultExpr + ';');
    FBodies.Add('end;');
    FBodies.Add('');
    kinds := '';
    for i := 0 to FParams.Count - 1 do
      begin
        if i > 0 then
            kinds := kinds + ', ';
        kind := SafeKindOfType(TVarDecl(FParams[i]).ValueType);
        kinds := kinds + KindEnum(kind);
      end;
    if kinds = '' then
        kinds := '[]'
    else
        kinds := '[' + kinds + ']';
    FRegs.Add('  ARegistry.AddFunctionSimple(''' + AMethod.Name.Text + ''', ' +
      kinds + ', ' + KindEnum(retKind) + ', FHost.' + hname + ');');
  finally
    DisposeObject(args);
  end;
end;

{ Some emitted signatures carry a unit-qualified exception or helper class whose
  owner unit is not part of the parsed uses closure (Math, PNGComn). Scan the
  generated text for `Unit.` qualifiers and resolve them as real units. }
procedure TZPSWrapperGenerator.AddQualifiedUnitUses;
var
  text, token, fileName: string;
  i, len, start: Integer;

  function IsIdentChar(const C: Char): Boolean;
  begin
    Result := C in ['A'..'Z', 'a'..'z', '0'..'9', '_'];
  end;

begin
  text := FDecls.Text + #13#10 + FBodies.Text + #13#10 + FRegs.Text;
  i := 1;
  len := Length(text);
  while i <= len do
    begin
      if IsIdentChar(text[i]) and ((i = 1) or (not IsIdentChar(text[i - 1]))) then
        begin
          start := i;
          while (i <= len) and IsIdentChar(text[i]) do
              Inc(i);
          token := Copy(text, start, i - start);
          if (i <= len) and (text[i] = '.') and
            (FUsedUnits.IndexOf(token) < 0) and (FResolver <> nil) then
            if FResolver.ResolveUnitFile(token, fileName) then
                FUsedUnits.Add(token);
        end
      else
          Inc(i);
    end;
end;

procedure TZPSWrapperGenerator.EmitUnitDeclarations(AWholeUnit: Boolean);
var
  i, j, ownerIndex: Integer;
  c: TConstDecl;
  v: TVarDecl;
  e: TTypeEnumDecl;
  n: string;
begin
  { Constants and enum members become script identifiers. Global variables are
    exported as an initial-value snapshot because the script global store is not
    a live mirror of the host unit's variable. }
  if FAutoMode then
      EmitCollectedGlobals
  else if AWholeUnit then
    begin
      HashObjects(FEngine.CodeStruct.Header.ConstContainer.ConstList.FList, FTemp);
      for i := 0 to FTemp.Count - 1 do
        begin
          c := TConstDecl(FTemp[i]);
          if (c.Name.Text = '') or VarIsNull(c.Value) or VarIsEmpty(c.Value) then
              Continue;
          n := ConstLiteral(c, '');
          if n = '' then
              Continue;
          FRegs.Add('  ARegistry.AddGlobal(''' + c.Name.Text + ''', ' +
            n + ', True);');
        end;
      HashObjects(FEngine.CodeStruct.Header.VarContainer.VarList.FList, FTemp);
      for i := 0 to FTemp.Count - 1 do
        begin
          v := TVarDecl(FTemp[i]);
          if (v.Name.Text = '') or VarIsNull(v.InitValue) or VarIsEmpty(v.InitValue) then
              Continue;
          n := VarLiteral(v.InitValue, v.Name.Text, '');
          if n = '' then
              Continue;
          FRegs.Add('  ARegistry.AddGlobal(''' + v.Name.Text + ''', ' +
            n + ', False);');
        end;
    end;
  for i := 0 to FEnums.Count - 1 do
    begin
      e := TTypeEnumDecl(FEnums[i]);
      ownerIndex := FEnumOwners.IndexOfObject(e);
      if FAutoMode and (ownerIndex >= 0) and
        (FImportUnitNames.IndexOf(FEnumOwners[ownerIndex]) < 0) and
        (FEnumDependencies.IndexOf(e) < 0) then
          Continue;
      if e.Name.Text <> '' then
          FRegs.Add('  ARegistry.AddEnum(''' + e.Name.Text + ''');');
      for j := 0 to Length(e.Names) - 1 do
        begin
          n := Trim(string(e.Names[j]));
          if (n <> '') and (n[1] = '(') then
              Delete(n, 1, 1);
          if (n <> '') and (n[Length(n)] = ')') then
              Delete(n, Length(n), 1);
          if n = '' then
              Continue;
          if j < Length(e.Values) then
              FRegs.Add('  ARegistry.AddEnumMember(''' + e.Name.Text + ''', ''' +
                n + ''', ' + IntToStr(e.Values[j]) + ');')
          else
              FRegs.Add('  ARegistry.AddEnumMember(''' + e.Name.Text + ''', ''' +
                n + ''', ' + IntToStr(j) + ');');
        end;
    end;
end;


function TZPSWrapperGenerator.IsImportedClass(const AName: string): Boolean;
var
  i: Integer;
  s: string;
begin
  Result := False;
  for i := 0 to FImportNames.Count - 1 do
    begin
      s := FImportNames[i];
      if SameText(Trim(s), AName) then
        begin
          Result := True;
          Exit;
        end;
    end;
end;

function TZPSWrapperGenerator.FindAnyClassByName(const AName: string): TTypeClassDecl;
var
  t: TTypeDecl;
begin
  Result := nil;
  if FEngine = nil then
      Exit;
  t := FEngine.CodeStruct.Header.TypeContainer.TypeList.GetDecl(ToU(AName));
  if (t <> nil) and (t is TTypeClassDecl) and
    (not TTypeClassDecl(t).IsGeneric) then
      Result := TTypeClassDecl(t);
end;

{ Resolves a declared type to the class it really denotes, following aliases,
  'class of' links and forward declarations until a class body is reached. Nested
  names are looked up in ACurrentClass first so a member type never escapes it. }
function TZPSWrapperGenerator.ResolveClassType(AType: TTypeDecl;
  ACurrentClass: TTypeClassDecl): TTypeClassDecl;
var
  link: TTypeLinkDecl;
  name: string;
begin
  Result := nil;
  if AType = nil then
      Exit;
  if AType is TTypeClassDecl then
    begin
      if not TTypeClassDecl(AType).IsGeneric then
          Result := TTypeClassDecl(AType);
      Exit;
    end;
  if AType is TTypeLinkDecl then
    begin
      link := TTypeLinkDecl(AType);
      if link.Link is TTypeClassDecl then
        begin
          if not TTypeClassDecl(link.Link).IsGeneric then
              Result := TTypeClassDecl(link.Link);
          Exit;
        end;
      name := link.LinkDecl.Text;
      if name = '' then
          name := link.Name.Text;
      if name = '' then
          name := link.DeclText.Text;
      if (ACurrentClass <> nil) and SameText(name, ACurrentClass.Name.Text) then
        begin
          Result := ACurrentClass;
          Exit;
        end;
      Result := FindClassByName(name);
      if Result = nil then
          Result := FindAnyClassByName(name);
    end;
end;

procedure TZPSWrapperGenerator.AddDependencyClass(AClass: TTypeClassDecl);
begin
  if AClass = nil then
      Exit;
  if AClass.IsGeneric or (Pos('<', AClass.Name.Text) > 0) or AClass.IsHostClass then
      Exit;
  if SameText(AClass.Name.Text, 'TObject') then
      Exit;
  if FindClassByName(AClass.Name.Text) = nil then
      FClasses.Add(AClass);
end;

procedure TZPSWrapperGenerator.ScanClassDependencies(AClass: TTypeClassDecl);
var
  i, j: Integer;
  m: TClassMethod;
  f: TClassMemberField;
  p: TClassMemberProperty;
  t: TTypeDecl;

  procedure AddTypeDependency(AType: TTypeDecl);
  var
    c: TTypeClassDecl;
    e: TTypeEnumDecl;
  begin
    if AType = nil then
        Exit;
    c := ResolveClassType(AType, AClass);
    if c <> nil then
        AddDependencyClass(c);
    if AType is TTypeEnumDecl then
      begin
        e := TTypeEnumDecl(AType);
        if FEnums.IndexOf(e) < 0 then
            FEnums.Add(e);
      end
    else if AType is TTypeLinkDecl then
      begin
        if TTypeLinkDecl(AType).Link is TTypeEnumDecl then
          begin
            e := TTypeEnumDecl(TTypeLinkDecl(AType).Link);
            if FEnums.IndexOf(e) < 0 then
                FEnums.Add(e);
          end;
      end;
  end;

begin
  { The closure is transitive: base classes, parameter/return types, fields and
    properties are all crawled until no new class is appended. }
  AddDependencyClass(AClass.InheritedDecl);
  for i := 0 to AClass.Overloads.Count - 1 do
    begin
      if AClass.Overloads[i] is TClassMethod then
        begin
          m := TClassMethod(AClass.Overloads[i]);
          if m.ReturnDecl <> nil then
              AddTypeDependency(m.ReturnDecl.ValueType);
          if m.ParamList <> nil then
            begin
              HashObjects(m.ParamList.VarList.FList, FTemp);
              for j := 0 to FTemp.Count - 1 do
                begin
                  t := TVarDecl(FTemp[j]).ValueType;
                  AddTypeDependency(t);
                end;
            end;
        end
      else if AClass.Overloads[i] is TClassMemberField then
        begin
          f := TClassMemberField(AClass.Overloads[i]);
          AddTypeDependency(f.ValueType);
        end
      else if AClass.Overloads[i] is TClassMemberProperty then
        begin
          p := TClassMemberProperty(AClass.Overloads[i]);
          AddTypeDependency(p.ValueType);
        end;
    end;
end;

procedure TZPSWrapperGenerator.ExpandImportClosure;
var
  i: Integer;
begin
  i := 0;
  while i < FClasses.Count do
    begin
      ScanClassDependencies(TTypeClassDecl(FClasses[i]));
      Inc(i);
    end;
end;

function TZPSWrapperGenerator.DeclHasInstanceConstructor(
  const AText: string): Boolean;
var
  s: string;
  i, L, start: Integer;
  c: Char;
  word, prevWord: string;
begin
  { "class constructor" is invoked by the compiler and does not describe an
    instance constructor that can be inherited. Only a plain "constructor"
    means the parser may have lost a real instance signature. Scan tokens
    instead of searching substrings: comments and string literals may mention
    the word, and an identifier such as "Reconstructor" is not a constructor. }
  Result := False;
  s := LowerCase(AText);
  L := Length(s);
  i := 1;
  prevWord := '';
  while i <= L do
    begin
      c := s[i];
      if c = '''' then
        begin
          { Skip a Pascal string literal, including doubled quotes. }
          Inc(i);
          while i <= L do
            begin
              if s[i] = '''' then
                begin
                  if (i < L) and (s[i + 1] = '''') then
                      Inc(i, 2)
                  else
                    begin
                      Inc(i);
                      Break;
                    end;
                end
              else
                  Inc(i);
            end;
        end
      else if c = '{' then
        begin
          { Skip a brace comment. Compiler directives inside it cannot contain
            a constructor declaration. }
          Inc(i);
          while (i <= L) and (s[i] <> '}') do
              Inc(i);
          Inc(i);
        end
      else if (c = '(') and (i < L) and (s[i + 1] = '*') then
        begin
          { Skip an alternate block comment. }
          Inc(i, 2);
          while (i < L) and not ((s[i] = '*') and (s[i + 1] = ')')) do
              Inc(i);
          Inc(i, 2);
        end
      else if (c = '/') and (i < L) and (s[i + 1] = '/') then
        begin
          { Skip a line comment. }
          Inc(i, 2);
          while (i <= L) and not (s[i] in [#10, #13]) do
              Inc(i);
        end
      else if c in ['a'..'z', '_'] then
        begin
          start := i;
          while (i <= L) and (s[i] in ['a'..'z', '0'..'9', '_']) do
              Inc(i);
          word := Copy(s, start, i - start);
          if (word = 'constructor') and (prevWord <> 'class') then
            begin
              Result := True;
              Exit;
            end;
          prevWord := word;
        end
      else
        begin
          { Punctuation ends a keyword sequence, so "class function X;
            constructor" cannot be mistaken for "class constructor". }
          if not (c in [' ', #9, #10, #13]) then
              prevWord := '';
          Inc(i);
        end;
    end;
end;

function TZPSWrapperGenerator.FindInheritedProperty(AClass: TTypeClassDecl;
  const AName: string): TClassMemberProperty;
var
  base: TTypeClassDecl;
  member: TClassMember;
  guard: Integer;
begin
  Result := nil;
  base := AClass;
  guard := 0;
  while (base <> nil) and (guard < 64) do
    begin
      Inc(guard);
      if base.InheritedDecl <> nil then
          base := base.InheritedDecl
      else
          base := FindClassByName(BaseNameOf(base));
      if base = nil then
          Break;
      member := base.Member[TP_String(AName)];
      if (member is TClassMemberProperty) and
        (TClassMemberProperty(member).ValueType <> nil) then
        begin
          Result := TClassMemberProperty(member);
          Exit;
        end;
    end;
end;

function TZPSWrapperGenerator.FindClassByName(const AName: string): TTypeClassDecl;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FClasses.Count - 1 do
      if SameText(TTypeClassDecl(FClasses[i]).Name.Text, AName) then
        begin
          Result := TTypeClassDecl(FClasses[i]);
          Exit;
        end;
end;

// Removes brace and (* *) comment forms without disturbing anything the parser
// reads: strings, char literals and compiler directives are copied verbatim, and
// every newline is kept so reported line numbers still match the original file.
function StripBlockComments(const S: string): string;
var
  i, L: Integer;
  c: Char;
  sb: TStringBuilder;
begin
  { Comments are blanked out rather than deleted: the directive scan that runs
    afterwards still sees the original offsets. }
  L := Length(S);
  sb := TStringBuilder.Create(L);
  try
    i := 1;
    while i <= L do
      begin
        c := S[i];
        if c = '''' then
          begin
            sb.Append(c);
            Inc(i);
            while i <= L do
              begin
                sb.Append(S[i]);
                if S[i] = '''' then
                  begin
                    if (i < L) and (S[i + 1] = '''' ) then
                      begin
                        sb.Append(S[i + 1]);
                        Inc(i, 2);
                        Continue;
                      end;
                    Inc(i);
                    Break;
                  end;
                Inc(i);
              end;
          end
        else if (c = '/') and (i < L) and (S[i + 1] = '/') then
          begin
            { Line comments are consumed here as well, so a brace inside a
              line comment cannot open a block comment. }
            while (i <= L) and not (S[i] in [#10, #13]) do
                Inc(i);
          end
        else if c = '{' then
          begin
            Inc(i);
            while (i <= L) and (S[i] <> '}') do
              begin
                if S[i] in [#10, #13] then
                    sb.Append(S[i]);
                Inc(i);
              end;
            Inc(i);
          end
        else if (c = '(') and (i < L) and (S[i + 1] = '*') then
          begin
            Inc(i, 2);
            while (i + 1 <= L) and not ((S[i] = '*') and (S[i + 1] = ')')) do
              begin
                if S[i] in [#10, #13] then
                    sb.Append(S[i]);
                Inc(i);
              end;
            Inc(i, 2);
          end
        else
          begin
            sb.Append(c);
            Inc(i);
          end;
      end;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

function StripLineComments(const S: string): string;
var
  i, L: Integer;
  c: Char;
  sb: TStringBuilder;
begin
  L := Length(S);
  sb := TStringBuilder.Create(L);
  try
    i := 1;
    while i <= L do
      begin
        c := S[i];
        if c = '''' then
          begin
            sb.Append(c);
            Inc(i);
            while i <= L do
              begin
                sb.Append(S[i]);
                if S[i] = '''' then
                  begin
                    if (i < L) and (S[i + 1] = '''' ) then
                      begin
                        sb.Append(S[i + 1]);
                        Inc(i, 2);
                        Continue;
                      end;
                    Inc(i);
                    Break;
                  end;
                Inc(i);
              end;
          end
        else if (c = '/') and (i < L) and (S[i + 1] = '/') then
          begin
            while (i <= L) and not (S[i] in [#10, #13]) do
                Inc(i);
          end
        else
          begin
            sb.Append(c);
            Inc(i);
          end;
      end;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

{ Collects the names from include directives (dollar-I and dollar-INCLUDE) into
  AList and blanks the directive in the returned text, so each include is expanded
  exactly once - here, not again by the wrapper that receives this text. }
function ExtractImportDirectives(const S: string; AList: TPascalStringList): string;
var
  i, j, k, L, depth, nameStart: Integer;
  body: string;
  sb: TStringBuilder;

  function IsIdentChar(c: Char): Boolean;
  begin
    Result := (c in ['A'..'Z', 'a'..'z', '0'..'9', '_']);
  end;

  procedure AddName(const N: string);
  var
    t: string;
  begin
    t := Trim(N);
    if (t <> '') and (AList.IndexOf(t) < 0) then
        AList.Add(t);
  end;

  procedure ParseBody(const B: string);
  var
    x, startPos: Integer;
  begin
    startPos := 1;
    for x := 1 to Length(B) + 1 do
      if (x > Length(B)) or (B[x] = ',') or (B[x] = ';') then
        begin
          AddName(Copy(B, startPos, x - startPos));
          startPos := x + 1;
        end;
  end;

begin
  { Remove import(Name1, Name2) directives from the host source while collecting
    their names. The directive is replaced with spaces/newlines so source line
    positions remain stable for diagnostics. }
  Result := '';
  sb := TStringBuilder.Create;
  try
    L := Length(S);
    i := 1;
    while i <= L do
      begin
        if (i + 5 <= L) and SameText(Copy(S, i, 6), 'import') and
          ((i = 1) or (not IsIdentChar(S[i - 1]))) then
          begin
            j := i + 6;
            while (j <= L) and (S[j] in [' ', #9, #13, #10]) do
                Inc(j);
            if (j <= L) and (S[j] = '(') then
              begin
                depth := 1;
                k := j + 1;
                while (k <= L) and (depth > 0) do
                  begin
                    if S[k] = '(' then
                        Inc(depth)
                    else if S[k] = ')' then
                        Dec(depth);
                    if depth > 0 then
                        Inc(k);
                  end;
                if depth = 0 then
                  begin
                    body := Copy(S, j + 1, k - j - 1);
                    ParseBody(body);
                    { The include body is replaced by whitespace of the same length,
                      never by nothing, so the still-running scan keeps valid offsets. }
                    for nameStart := i to k do
                      if S[nameStart] in [#13, #10] then
                          sb.Append(S[nameStart])
                      else
                          sb.Append(' ');
                    i := k + 1;
                    Continue;
                  end;
              end;
          end;
        sb.Append(S[i]);
        Inc(i);
      end;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

function ExtractImportFileDirective(const S: string; out AFile: string): string;
var
  i, j, k, L: Integer;
  body: string;
  sb: TStringBuilder;

  function IsIdentChar(c: Char): Boolean;
  begin
    Result := (c in ['A'..'Z', 'a'..'z', '0'..'9', '_']);
  end;

begin
  { import_file('unit.pas') switches the generator into whole-unit mode and
    replaces the specification text with the referenced file. The directive is
    blanked out while preserving line breaks. }
  AFile := '';
  sb := TStringBuilder.Create;
  try
    L := Length(S);
    i := 1;
    while i <= L do
      begin
        if (i + 10 <= L) and SameText(Copy(S, i, 11), 'import_file') and
          ((i = 1) or (not IsIdentChar(S[i - 1]))) and
          ((i + 11 > L) or (not IsIdentChar(S[i + 11]))) then
          begin
            j := i + 11;
            while (j <= L) and (S[j] in [' ', #9, #13, #10]) do
                Inc(j);
            if (j <= L) and (S[j] = '(') then
              begin
                Inc(j);
                while (j <= L) and (S[j] in [' ', #9, #13, #10]) do
                    Inc(j);
                if (j <= L) and (S[j] = '''') then
                  begin
                    Inc(j);
                    body := '';
                    k := j;
                    while k <= L do
                      begin
                        if S[k] = '''' then
                          begin
                            if (k < L) and (S[k + 1] = '''') then
                              begin
                                body := body + '''';
                                Inc(k, 2);
                                Continue;
                              end;
                            Inc(k);
                            Break;
                          end;
                        body := body + S[k];
                        Inc(k);
                      end;
                    AFile := Trim(body);
                    while (k <= L) and (S[k] in [' ', #9, #13, #10]) do
                        Inc(k);
                    if (k <= L) and (S[k] = ')') then
                        Inc(k);
                    for j := i to k - 1 do
                      if S[j] in [#13, #10] then
                          sb.Append(S[j])
                      else
                          sb.Append(' ');
                    i := k;
                    Continue;
                  end;
              end;
          end;
        sb.Append(S[i]);
        Inc(i);
      end;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

function NormalizeWrapperSource(const S: string): string;
var
  p, L, e: Integer;
  c: Char;
begin
  Result := S;
  L := Length(Result);
  { Step 1: skip leading non-ASCII bytes (BOM remnants), otherwise the first token
    would be glued to a stray high byte and never match a keyword. }
  p := 1;
  while (p <= L) and (Ord(Result[p]) > 127) do
      Inc(p);
  if (p < L) and (Result[p] = '?') and (Result[p + 1] = '*') then
      Result := '(*' + Copy(Result, p + 2, L - p - 1)
  else if (p < L) and (Result[p] = '*') and (p > 1) then
      Result := '(*' + Copy(Result, p + 1, L - p);
  L := Length(Result);
  p := 1;
  while p <= L do
    begin
      c := Result[p];
      if (Ord(c) <= 32) or (Ord(c) > 127) then
          Inc(p)
      else if c = '{' then
        begin
          e := p + 1;
          while (e <= L) and (Result[e] <> '}') do
              Inc(e);
          p := e + 1;
        end
      else if (c = '(') and (p + 1 <= L) and (Result[p + 1] = '*') then
        begin
          e := p + 2;
          while (e + 1 <= L) and not ((Result[e] = '*') and (Result[e + 1] = ')')) do
              Inc(e);
          p := e + 2;
        end
      else if (c = '/') and (p + 1 <= L) and (Result[p + 1] = '/') then
        begin
          e := p + 2;
          while (e <= L) and not (Result[e] in [#10, #13]) do
              Inc(e);
          p := e;
        end
      else
          Break;
    end;
  if p > 1 then
      Result := Copy(Result, p, L - p + 1);
  { XMLDoc markers '///' and '///<' are reduced to plain '//' first; their markup
    must not survive into the generated unit. }
  Result := StringReplace(Result, '///<', '//', [rfReplaceAll]);
  Result := StringReplace(Result, '///', '//', [rfReplaceAll]);
  // Step 2: strip the remaining comments. Block comments go first, because a
  // double-slash sequence inside a block comment must not end it early.
  Result := StripBlockComments(Result);
  Result := StripLineComments(Result);
end;

procedure TZPSWrapperGenerator.ReportProgress(const APhase, ADetail: string);
begin
  if Assigned(FOnProgress) then
      FOnProgress(APhase, ADetail);
end;

procedure TZPSWrapperGenerator.CollectConditionalDecls(const ASource: string);
var
  i, j, k, len, depth, start: Integer;
  dir, token: string;

  function IsIdChar(const C: Char): Boolean;
  begin
    Result := C in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'];
  end;

  function IsIdStart(const C: Char): Boolean;
  begin
    Result := C in ['a' .. 'z', 'A' .. 'Z', '_'];
  end;

begin
  FConditionalNames.Clear;
  len := Length(ASource);
  depth := 0;
  i := 1;
  while i <= len do
    begin
      { A brace that starts with a dollar sign is a directive, not a comment. }
      if (ASource[i] = '{') and (i < len) and (ASource[i + 1] = '$') then
        begin
          j := i + 2;
          while (j <= len) and (ASource[j] <> '}') do
              Inc(j);
          dir := UpperCase(Trim(Copy(ASource, i + 2, j - i - 2)));
          if (Copy(dir, 1, 5) = 'IFDEF') or (Copy(dir, 1, 6) = 'IFNDEF') or
            (Copy(dir, 1, 2) = 'IF') and ((Length(dir) = 2) or
            (dir[3] = ' ')) then
              Inc(depth)
          else if Copy(dir, 1, 5) = 'ENDIF' then
            begin
              if depth > 0 then
                  Dec(depth);
            end;
          i := j + 1;
          Continue;
        end;
      if (depth > 0) and IsIdStart(ASource[i]) and
        ((i = 1) or (not IsIdChar(ASource[i - 1]))) then
        begin
          start := i;
          while (i <= len) and IsIdChar(ASource[i]) do
              Inc(i);
          token := Copy(ASource, start, i - start);
          k := i;
          while (k <= len) and (ASource[k] in [' ', #9, #13, #10]) do
              Inc(k);
          { "Name =" inside an open directive: a type or variable declaration
            that only exists on one platform or one compiler. }
          if (k <= len) and (ASource[k] = '=') then
              FConditionalNames.Add(token);
          Continue;
        end;
      Inc(i);
    end;
end;

procedure TZPSWrapperGenerator.ResetState;
begin
  FAutoMode := False;
  FWholeUnit := False;
  FBaseUnit := '';
  FGenUnit := '';
  FHandlerIndex := 0;
  FClasses.Clear;
  FEmitClasses.Clear;
  FMethods.Clear;
  FEnums.Clear;
  FEnumOwners.Clear;
  FEnumDependencyUnits.Clear;
  FEnumDependencies.Clear;
  FUnitConsts.Clear;
  FUnitVars.Clear;
  FGlobalNames.Clear;
  FUnitConstOwners.Clear;
  FUnitVarOwners.Clear;
  FImportUnitNames.Clear;
  FTypeUnits.Clear;
  FDecls.Clear;
  FRegs.Clear;
  FBodies.Clear;
  FUsedUnits.Clear;
  FClassOwners.Clear;
  FMethodOwners.Clear;
  FSourceTexts.Clear;
  FUnitScopedNames.Clear;
  FDiagnostics.Clear;
  FCollectUnit := '';
  if FEngine <> nil then
    begin
      DisposeObject(FEngine);
      FEngine := nil;
    end;
end;

type
  TZPSIfFrame = record
    ParentActive: Boolean;
    BranchTaken: Boolean;
  end;

function ZPSSymbolDefined(const AName: string; ADefines: TStringList): Boolean;
{ Symbol set for the current compiler target. ADefines carries the symbols
  accumulated from DEFINE and UNDEF directives while preprocessing one unit;
  unknown symbols are false so platform-specific alternatives are not mixed. }
var
  n: string;
begin
  n := UpperCase(Trim(AName));
  if (ADefines <> nil) and (ADefines.IndexOf(n) >= 0) then
      Exit(True);
{$IFDEF FPC}
  Result := (n = 'FPC') or (n = 'MSWINDOWS') or (n = 'WINDOWS') or
    (n = 'WIN32') or (n = 'CPUX86_64') or (n = 'CPU64') or
    (n = 'UNICODE') or (n = 'CONDITIONALEXPRESSIONS') or (n = 'LCL');
{$ELSE}
  Result := (n = 'MSWINDOWS') or (n = 'WIN32') or (n = 'CPU386') or
    (n = 'ASSEMBLER') or (n = 'UNICODE') or (n = 'CONDITIONALEXPRESSIONS') or
    (n = 'DELPHI');
{$ENDIF}
  { FPC exposes version symbols such as VER3_2_2, but the prefix must be
    followed by a digit. The earlier blanket Copy(n,1,3)='VER' check made every
    identifier starting with "Ver" defined, which activated the
    VerboseWSBrunoK branch and emitted DumpWSClassesList. }
  if (Copy(n, 1, 3) = 'VER') and (Length(n) > 3) and (n[4] in ['0'..'9']) then
      Result := True;
end;

function ZPSIfNumeric(const AName: string; out AValue: Double): Boolean;
begin
  Result := True;
{$IFDEF FPC}
  if SameText(AName, 'FPC_FULLVERSION') then
      AValue := 30202
  else if SameText(AName, 'FPC_VERSION') then
      AValue := 3
{$ELSE}
  if SameText(AName, 'CompilerVersion') or SameText(AName, 'RTLVersion') then
      AValue := 37.0
{$ENDIF}
  else
      Result := False;
end;

function EvalZPSIfExpr(const AExpr: string; ADefines: TStringList): Boolean;
{ Small conditional-expression evaluator for the directives that appear in
  RTL/VCL interfaces: Defined(), Declared(), and/or/not, and version
  comparisons. Anything unknown is false. }
var
  s, lo, lhs, rhs, op, inner: string;
  p, i: Integer;
  lv, rv: Double;
begin
  s := Trim(AExpr);
  while (Length(s) >= 2) and (s[1] = '(') and (s[Length(s)] = ')') do
      s := Trim(Copy(s, 2, Length(s) - 2));
  lo := LowerCase(s);

  i := Pos(' or ', lo);
  if i > 0 then
      Exit(EvalZPSIfExpr(Copy(s, 1, i - 1), ADefines) or
        EvalZPSIfExpr(Copy(s, i + 4, Length(s)), ADefines));
  i := Pos(' and ', lo);
  if i > 0 then
      Exit(EvalZPSIfExpr(Copy(s, 1, i - 1), ADefines) and
        EvalZPSIfExpr(Copy(s, i + 5, Length(s)), ADefines));
  if Copy(lo, 1, 4) = 'not ' then
      Exit(not EvalZPSIfExpr(Copy(s, 5, Length(s)), ADefines));

  if Copy(lo, 1, 8) = 'defined(' then
    begin
      p := Pos(')', s);
      if p > 0 then
          Exit(ZPSSymbolDefined(Copy(s, 9, p - 9), ADefines));
    end;
  if Copy(lo, 1, 9) = 'declared(' then
      Exit(False);

  for i := 1 to Length(s) do
    if s[i] in ['>', '<', '='] then
      begin
        lhs := Trim(Copy(s, 1, i - 1));
        op := s[i];
        if (i < Length(s)) and (s[i + 1] = '=') then
          begin
            op := s[i] + '=';
            rhs := Trim(Copy(s, i + 2, Length(s)));
          end
        else
            rhs := Trim(Copy(s, i + 1, Length(s)));
        if not ZPSIfNumeric(lhs, lv) then
            Exit(False);
        rv := StrToFloatDef(rhs, 0);
        if op = '>=' then Exit(lv >= rv);
        if op = '<=' then Exit(lv <= rv);
        if op = '<>' then Exit(lv <> rv);
        if op = '>' then Exit(lv > rv);
        if op = '<' then Exit(lv < rv);
        if op = '=' then Exit(lv = rv);
        Exit(False);
      end;

  Result := ZPSSymbolDefined(s, ADefines);
end;

function StripCommentsKeepDirectives(const S: string): string;
{ Removes ordinary Pascal comments but preserves compiler directives. The
  preprocessor must not see a line comment that mentions DEFINE X or a brace
  comment that starts with a dot, while it does need the real IFDEF X
  directives. Directives are copied verbatim and removed later by
  StripBlockComments after preprocessing. }
var
  i, L: Integer;
  c: Char;
  sb: TStringBuilder;
begin
  L := Length(S);
  sb := TStringBuilder.Create(L);
  try
    i := 1;
    while i <= L do
      begin
        c := S[i];
        if c = '''' then
          begin
            sb.Append(c);
            Inc(i);
            while i <= L do
              begin
                sb.Append(S[i]);
                if S[i] = '''' then
                  begin
                    if (i < L) and (S[i + 1] = '''') then
                      begin
                        sb.Append(S[i + 1]);
                        Inc(i, 2);
                        Continue;
                      end;
                    Inc(i);
                    Break;
                  end;
                Inc(i);
              end;
          end
        else if (c = '/') and (i < L) and (S[i + 1] = '/') then
          begin
            while (i <= L) and not (S[i] in [#10, #13]) do
                Inc(i);
          end
        else if c = '{' then
          begin
            if (i < L) and (S[i + 1] = '$') then
              begin
                { Real compiler directive: keep it for PreprocessUnitText. }
                while (i <= L) and (S[i] <> '}') do
                  begin
                    sb.Append(S[i]);
                    Inc(i);
                  end;
                if i <= L then
                  begin
                    sb.Append('}');
                    Inc(i);
                  end;
              end
            else
              begin
                Inc(i);
                while (i <= L) and (S[i] <> '}') do
                  begin
                    if S[i] in [#10, #13] then
                        sb.Append(S[i]);
                    Inc(i);
                  end;
                Inc(i);
              end;
          end
        else if (c = '(') and (i < L) and (S[i + 1] = '*') then
          begin
            { Parenthesis-star comments are removed wholesale, including
              HPPEMIT-style directives. Their payload can contain braces that
              would otherwise terminate a brace directive early. }
            Inc(i, 2);
            while (i + 1 <= L) and not ((S[i] = '*') and (S[i + 1] = ')')) do
              begin
                if S[i] in [#10, #13] then
                    sb.Append(S[i]);
                Inc(i);
              end;
            Inc(i, 2);
          end
        else
          begin
            sb.Append(c);
            Inc(i);
          end;
      end;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

function PreprocessUnitText(const AText: string): string;
(* Selects the Delphi Win32 branch of conditional compilation. Directives are
   scanned inside each line, so an inline conditional form such as IFDEF CLR
   [StructLayout(...)] ENDIF opens and closes its frame on the same line. The
   previous line-prefix implementation left that frame open and blanked the rest
   of the unit. Skipped text is replaced with spaces so parser diagnostics still
   map to the original file and column positions stay close.
   The comment delimiters use star-parenthesis on purpose: a brace comment would
   end at the first directive brace in the example above, which Delphi treats as
   code. *)
var
  src, outText: TStringList;
  defines: TStringList;
  frames: array of TZPSIfFrame;
  frameCount: Integer;
  active: Boolean;
  outLine: string;

  procedure AppendChunk(const S: string);
  begin
    if S = '' then
        Exit;
    if active then
        outLine := outLine + S
    else
        outLine := outLine + StringOfChar(' ', Length(S));
  end;

  procedure PushFrame(ACondition: Boolean);
  begin
    SetLength(frames, frameCount + 1);
    frames[frameCount].ParentActive := active;
    frames[frameCount].BranchTaken := ACondition;
    active := active and ACondition;
    Inc(frameCount);
  end;

  procedure HandleDirective(const ADirective: string);
  var
    d, lo, token, expr: string;
    i, tokenLen: Integer;

    function FirstToken(const S: string): string;
    var
      k: Integer;
    begin
      k := 1;
      while (k <= Length(S)) and not (S[k] in [' ', #9, #10, #13]) do
          Inc(k);
      Result := Copy(S, 1, k - 1);
    end;

  begin
    d := Trim(ADirective);
    lo := LowerCase(d);
    token := FirstToken(lo);
    tokenLen := Length(token);
    (* Delphi allows a trailing directive argument, for example
       ENDIF MACOS or IFEND MSWINDOWS. Match the first token so those
       forms close the correct frame instead of being treated as unknown. *)
    if (token = 'endif') or (token = 'ifend') then
      begin
        if frameCount > 0 then
          begin
            Dec(frameCount);
            active := frames[frameCount].ParentActive;
          end;
        Exit;
      end;
    if token = 'elseif' then
      begin
        if frameCount > 0 then
          begin
            expr := Trim(Copy(d, tokenLen + 1, Length(d) - tokenLen));
            if (Length(expr) > 1) and (expr[1] = '(') and
              (expr[Length(expr)] = ')') then
                expr := Trim(Copy(expr, 2, Length(expr) - 2));
            if not frames[frameCount - 1].BranchTaken then
              begin
                if frames[frameCount - 1].ParentActive and
                  EvalZPSIfExpr(expr, defines) then
                  begin
                    active := True;
                    frames[frameCount - 1].BranchTaken := True;
                  end
                else
                    active := False;
              end
            else
                active := False;
          end;
        Exit;
      end;
    if token = 'else' then
      begin
        if frameCount > 0 then
          begin
            active := (not frames[frameCount - 1].BranchTaken) and
              frames[frameCount - 1].ParentActive;
            frames[frameCount - 1].BranchTaken := True;
          end;
        Exit;
      end;
    if token = 'define' then
      begin
        if active then
          begin
            expr := UpperCase(Trim(Copy(d, tokenLen + 1,
              Length(d) - tokenLen)));
            if (expr <> '') and (defines.IndexOf(expr) < 0) then
                defines.Add(expr);
          end;
        Exit;
      end;
    if token = 'undef' then
      begin
        if active then
          begin
            expr := UpperCase(Trim(Copy(d, tokenLen + 1,
              Length(d) - tokenLen)));
            i := defines.IndexOf(expr);
            if i >= 0 then
                defines.Delete(i);
          end;
        Exit;
      end;
    if token = 'ifdef' then
      begin
        PushFrame(ZPSSymbolDefined(Trim(Copy(d, tokenLen + 1,
          Length(d) - tokenLen)), defines));
        Exit;
      end;
    if token = 'ifndef' then
      begin
        PushFrame(not ZPSSymbolDefined(Trim(Copy(d, tokenLen + 1,
          Length(d) - tokenLen)), defines));
        Exit;
      end;
    if token = 'ifopt' then
      begin
        { Compiler option switches are not modeled; skip the guarded branch. }
        PushFrame(False);
        Exit;
      end;
    if token = 'if' then
      begin
        PushFrame(EvalZPSIfExpr(Trim(Copy(d, tokenLen + 1,
          Length(d) - tokenLen)), defines));
        Exit;
      end;
    { Other directives such as $H+, $EXTERNALSYM, and $I have no effect on the
      conditional stack. }
  end;

var
  i, j, p, q: Integer;
  line: string;
begin
  src := TStringList.Create;
  outText := TStringList.Create;
  defines := TStringList.Create;
  defines.CaseSensitive := False;
  try
    src.Text := AText;
    active := True;
    frameCount := 0;
    for i := 0 to src.Count - 1 do
      begin
        line := src[i];
        outLine := '';
        j := 1;
        while j <= Length(line) do
          begin
            p := j;
            while (p < Length(line)) and
              not ((line[p] = '{') and (line[p + 1] = '$')) do
                Inc(p);
            if p >= Length(line) then
              begin
                AppendChunk(Copy(line, j, Length(line) - j + 1));
                Break;
              end;
            AppendChunk(Copy(line, j, p - j));
            q := p + 2;
            while (q <= Length(line)) and (line[q] <> '}') do
                Inc(q);
            if q > Length(line) then
              begin
                AppendChunk(Copy(line, p, Length(line) - p + 1));
                Break;
              end;
            HandleDirective(Copy(line, p + 2, q - p - 2));
            j := q + 1;
          end;
        outText.Add(outLine);
      end;
    Result := outText.Text;
  finally
    defines.Free;
    outText.Free;
    src.Free;
  end;
end;

function StripUnitImplementation(const AText: string): string;
{ Returns the interface section of a Pascal unit. A plain substring search is
  not safe here: VCL/RTL sources contain the word "implementation" inside
  comments long before the real section. Only a line whose first token is the
  implementation keyword terminates the interface. }
var
  i, lineStart, cutPos: Integer;
  lineText: string;
begin
  cutPos := 0;
  lineStart := 1;
  i := 1;
  while i <= Length(AText) + 1 do
    begin
      if (i > Length(AText)) or (AText[i] = #10) then
        begin
          lineText := Trim(Copy(AText, lineStart, i - lineStart));
          if (LowerCase(lineText) = 'implementation') or
             (Copy(LowerCase(lineText), 1, 15) = 'implementation ') then
            begin
              cutPos := lineStart;
              Break;
            end;
          lineStart := i + 1;
        end;
      Inc(i);
    end;

  if cutPos > 0 then
      { Keep only the interface section, followed by a normal unit terminator.
        A synthetic "implementation" marker would make the parser walk an
        otherwise empty implementation section and is unnecessary for shim
        generation, which only consumes interface declarations. }
      Result := Copy(AText, 1, cutPos - 1) + 'end.' + sLineBreak
  else
      Result := AText;
end;

function PrepareUnitSourceText(const AText: string): string;
begin
  { Strip ordinary comments before conditional preprocessing. A commented-out
    directive such as a line comment mentioning DEFINE, or a brace comment that
    begins with a dot, is not a compiler directive; feeding it to the
    preprocessor activates guarded code that the compiler never sees, which
    produced calls to debugproc and DumpWSClassesList in generated wrappers. }
  Result := StripUnitImplementation(StripBlockComments(
    PreprocessUnitText(StripCommentsKeepDirectives(AText))));
end;

procedure TZPSWrapperGenerator.HandleGetUnitFile(AUnitName: TP_String;
  AOutput: TCore_Strings);
var
  fileName, text: string;
begin
  AOutput.Text := '';
  ReportProgress('load', 'unit=' + AUnitName.Text);
  if not FResolver.ReadUnitText(AUnitName.Text, fileName, text) then
    begin
      FDiagnostics.Add('uses unit not found: ' + AUnitName.Text);
      Exit;
    end;
  { Remove ordinary comments before preprocessing, but keep real compiler
    directives so conditionals still select the right branch. }
  AOutput.Text := StripUnitImplementation(StripBlockComments(
    PreprocessUnitText(StripCommentsKeepDirectives(text))));
  FSourceTexts.Values[UpperCase(AUnitName.Text)] := AOutput.Text;
  ReportProgress('load', 'text ready unit=' + AUnitName.Text +
    ' chars=' + IntToStr(Length(AOutput.Text)));
  FDiagnostics.Add('uses resolved: ' + AUnitName.Text + ' -> ' + fileName);
end;

procedure TZPSWrapperGenerator.CollectUnitGlobals(AEngine: TParsingEngine;
  const AUnitName: string);
var
  i: Integer;
  c: TConstDecl;
  v: TVarDecl;
begin
  { Unit-level constants and variables are not reachable through class RTTI.
    The source parser is the only cross-compiler source for them, so keep the
    owning unit beside each declaration. Duplicate names are resolved later in
    EmitCollectedGlobals with a deterministic first-wins rule and a diagnostic. }
  if (AEngine = nil) or (AEngine.CodeStruct = nil) then
      Exit;
  FTemp.Clear;
  HashObjects(AEngine.CodeStruct.Header.ConstContainer.ConstList.FList, FTemp);
  for i := 0 to FTemp.Count - 1 do
    if FTemp[i] is TConstDecl then
      begin
        c := TConstDecl(FTemp[i]);
        if c.Name.Text = '' then
            Continue;
        FUnitConsts.Add(c);
        FUnitConstOwners.AddObject(AUnitName, c);
      end;
  FTemp.Clear;
  HashObjects(AEngine.CodeStruct.Header.VarContainer.VarList.FList, FTemp);
  for i := 0 to FTemp.Count - 1 do
    if FTemp[i] is TVarDecl then
      begin
        v := TVarDecl(FTemp[i]);
        if v.Name.Text = '' then
            Continue;
        FUnitVars.Add(v);
        FUnitVarOwners.AddObject(AUnitName, v);
      end;
end;

procedure TZPSWrapperGenerator.EmitCollectedGlobals;
var
  i, ownerIndex: Integer;
  c: TConstDecl;
  v: TVarDecl;
  n, ownerUnit, lit: string;

  function OwnerSelected(const AUnitName: string): Boolean;
  begin
    Result := (not FAutoMode) or (FImportUnitNames.IndexOf(AUnitName) >= 0);
  end;

begin
  { A script has one flat global namespace. Merge every imported unit by name:
    the first declaration wins, later duplicates are reported instead of being
    silently emitted twice. This is deliberately not unit-qualified because
    existing import(TForm) scripts use bare Caption/Constants names. Only units
    that declare the selected class tree contribute globals. }
  for i := 0 to FUnitConsts.Count - 1 do
    begin
      c := TConstDecl(FUnitConsts[i]);
      ownerIndex := FUnitConstOwners.IndexOfObject(c);
      if ownerIndex < 0 then
          Continue;
      ownerUnit := FUnitConstOwners[ownerIndex];
      if not OwnerSelected(ownerUnit) then
          Continue;
      n := c.Name.Text;
      if VarIsNull(c.Value) or VarIsEmpty(c.Value) then
        begin
          FDiagnostics.Add('skip non-literal const ' + n +
            ' unit=' + ownerUnit);
          Continue;
        end;
      if FGlobalNames.IndexOf(n) >= 0 then
        begin
          FDiagnostics.Add('duplicate global const ' + n +
            ' unit=' + ownerUnit + '; first declaration wins');
          Continue;
        end;
      FGlobalNames.Add(n);
      lit := ConstLiteral(c, ' unit=' + ownerUnit);
      if lit <> '' then
          FRegs.Add('  ARegistry.AddGlobal(''' + n + ''', ' +
            lit + ', True);');
    end;
  for i := 0 to FUnitVars.Count - 1 do
    begin
      v := TVarDecl(FUnitVars[i]);
      ownerIndex := FUnitVarOwners.IndexOfObject(v);
      if ownerIndex < 0 then
          Continue;
      ownerUnit := FUnitVarOwners[ownerIndex];
      if not OwnerSelected(ownerUnit) then
          Continue;
      n := v.Name.Text;
      if VarIsNull(v.InitValue) or VarIsEmpty(v.InitValue) then
        begin
          FDiagnostics.Add('skip uninitialized global var ' + n +
            ' unit=' + ownerUnit);
          Continue;
        end;
      if FGlobalNames.IndexOf(n) >= 0 then
        begin
          FDiagnostics.Add('duplicate global var ' + n +
            ' unit=' + ownerUnit + '; first declaration wins');
          Continue;
        end;
      FGlobalNames.Add(n);
      lit := VarLiteral(v.InitValue, n, ' unit=' + ownerUnit);
      if lit <> '' then
          FRegs.Add('  ARegistry.AddGlobal(''' + n + ''', ' +
            lit + ', False);');
    end;
  FDiagnostics.Add('unit globals: consts=' + IntToStr(FUnitConsts.Count) +
    ' vars=' + IntToStr(FUnitVars.Count) +
    ' related units=' + IntToStr(FImportUnitNames.Count) +
    ' unique=' + IntToStr(FGlobalNames.Count));
end;

function TZPSWrapperGenerator.FindClassInUnit(const AUnitName,
  AClassName: string): TTypeClassDecl;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FClasses.Count - 1 do
    if SameText(TTypeClassDecl(FClasses[i]).Name.Text, AClassName) and
      (i < FClassOwners.Count) and SameText(FClassOwners[i], AUnitName) then
        Exit(TTypeClassDecl(FClasses[i]));
end;

function TZPSWrapperGenerator.ParentClassOf(
  AClass: TTypeClassDecl): TTypeClassDecl;
var
  parentName: string;
begin
  Result := nil;
  if AClass = nil then
      Exit;
  if AClass.InheritedDecl <> nil then
      Exit(AClass.InheritedDecl);
  parentName := AClass.InheritedName;
  if parentName = '' then
    begin
      if not SameText(AClass.Name.Text, 'TObject') then
          Result := FindLoadedNonGenericClass('TObject');
      Exit;
    end;
  Result := FindLoadedNonGenericClass(parentName);
end;

function TZPSWrapperGenerator.ClassDescendsFrom(AClass,
  AAncestor: TTypeClassDecl): Boolean;
var
  cur: TTypeClassDecl;
  depth: Integer;
begin
  Result := False;
  if (AClass = nil) or (AAncestor = nil) then
      Exit;
  cur := AClass;
  depth := 0;
  while (cur <> nil) and (depth < 256) do
    begin
      if cur = AAncestor then
          Exit(True);
      cur := ParentClassOf(cur);
      Inc(depth);
    end;
end;

procedure TZPSWrapperGenerator.AddEmitClass(AClass: TTypeClassDecl;
  AImportUnitGlobals: Boolean);
var
  i: Integer;
  ownerUnit: string;
begin
  if (AClass = nil) or AClass.IsGeneric or AClass.IsHostClass or
    (not IsCleanIdentifier(AClass.Name.Text)) or
    SameText(AClass.Name.Text, 'TObject') then
      Exit;
  { Declared only inside a conditional directive: the parser sees every branch,
    the compiler sees one. Emitting it produced "Identifier not found" for
    TmaAAudioBackend (Android branch) and TmaALSABackend (Linux branch) on Win64. }
  if (FConditionalNames.Count > 0) and
    (FConditionalNames.IndexOf(AClass.Name.Text) >= 0) then
    begin
      FDiagnostics.Add('skip conditional declaration: ' + AClass.Name.Text);
      Exit;
    end;
  ownerUnit := UnitOfClass(AClass);
  { A dependency class keeps its own declaration visible through AddClass, but
    its unit's global namespace must not leak into the script. Target-tree
    classes opt in explicitly. The unit is added before the duplicate check so a
    later target can upgrade a dependency-only class to a global-bearing class. }
  if AImportUnitGlobals and (ownerUnit <> '') and
    (FImportUnitNames.IndexOf(ownerUnit) < 0) then
      FImportUnitNames.Add(ownerUnit);
  if FEmitClasses.IndexOf(AClass) >= 0 then
      Exit;
  FEmitClasses.Add(AClass);
  if FClasses.IndexOf(AClass) < 0 then
    begin
      FClasses.Add(AClass);
      i := FClassOwners.IndexOfObject(AClass);
      if i < 0 then
          FClassOwners.AddObject(ownerUnit, AClass);
      { Count distinct owners per short name; see HostTypeName. }
      i := FClassNameCounts.IndexOfName(AClass.Name.Text);
      if i < 0 then
          FClassNameCounts.Add(AClass.Name.Text + '=' + ownerUnit)
      else if not SameText(FClassNameCounts.ValueFromIndex[i], ownerUnit) then
          FClassNameCounts[i] := AClass.Name.Text + '=*';
    end;
end;

procedure TZPSWrapperGenerator.AddEmitAncestors(AClass: TTypeClassDecl;
  AImportUnitGlobals: Boolean);
var
  cur: TTypeClassDecl;
  depth: Integer;
begin
  if AClass = nil then
      Exit;
  cur := ParentClassOf(AClass);
  depth := 0;
  while (cur <> nil) and (depth < 256) do
    begin
      if SameText(cur.Name.Text, 'TObject') then
          Break;
      AddEmitClass(cur, AImportUnitGlobals);
      if cur = ParentClassOf(cur) then
          Break;
      cur := ParentClassOf(cur);
      Inc(depth);
    end;
end;

procedure TZPSWrapperGenerator.AddEnumDependency(AType: TTypeDecl);
var
  e: TTypeEnumDecl;
  ownerUnit: string;
  i: Integer;
begin
  e := nil;
  if AType is TTypeEnumDecl then
      e := TTypeEnumDecl(AType)
  else if (AType is TTypeLinkDecl) and
    (TTypeLinkDecl(AType).Link is TTypeEnumDecl) then
      e := TTypeEnumDecl(TTypeLinkDecl(AType).Link);
  if e = nil then
      Exit;
  ownerUnit := UnitOfType(e);
  if ownerUnit <> '' then
      FEnumDependencyUnits.Add(ownerUnit);
  if FEnumDependencies.IndexOf(e) < 0 then
      FEnumDependencies.Add(e);
  if FEnums.IndexOf(e) >= 0 then
      Exit;
  FEnums.Add(e);
  i := FEnumOwners.IndexOfObject(e);
  if i < 0 then
      FEnumOwners.AddObject(ownerUnit, e);
end;

procedure TZPSWrapperGenerator.AddMemberTypeDependency(AType: TTypeDecl;
  AOwnerClass: TTypeClassDecl);
var
  dep: TTypeClassDecl;
begin
  if AType = nil then
      Exit;
  AddEnumDependency(AType);
  dep := ResolveClassType(AType, AOwnerClass);
  if dep = nil then
      Exit;
  { Import the referenced class itself plus its ancestors. Descendants of a
    member-typed dependency are not part of this import contract; only a
    declared target expands downward. }
  AddEmitClass(dep, False);
  AddEmitAncestors(dep, False);
end;

procedure TZPSWrapperGenerator.ExpandImportDependencies;
var
  i, j, k, beforeCount: Integer;
  cls: TTypeClassDecl;
  member: TClassMember;
  m: TClassMethod;
  f: TClassMemberField;
  p: TClassMemberProperty;
  inheritedProp: TClassMemberProperty;
  varDecl: TVarDecl;

  procedure ScanMethodType(AType: TTypeDecl);
  begin
    if AType <> nil then
        AddMemberTypeDependency(AType, cls);
  end;

begin
  { Class-typed fields, properties and method signatures are visible through
    the generated shim. If the referenced class is not registered, the script
    receives an untyped TObject it cannot call. Pull those classes in without
    pulling their owner units' globals or sibling classes. The loop is
    transitive because a dependency class may itself expose a class-typed
    property. }
  beforeCount := FEmitClasses.Count;
  i := 0;
  while i < FEmitClasses.Count do
    begin
      cls := TTypeClassDecl(FEmitClasses[i]);
      CollectMembers(cls, FMembers);
      for j := 0 to FMembers.Count - 1 do
        begin
          member := TClassMember(FMembers[j]);
          if member is TClassMethod then
            begin
              m := TClassMethod(member);
              if m.Visibility in [cmvPrivate, cmvProtected] then
                  Continue;
              if cmtAbstract in m.ClassMethodTypes then
                  Continue;
              if m.ReturnDecl <> nil then
                  ScanMethodType(m.ReturnDecl.ValueType);
              if m.ParamList <> nil then
                begin
                  HashObjects(m.ParamList.VarList.FList, FTemp);
                  for k := 0 to FTemp.Count - 1 do
                    if FTemp[k] is TVarDecl then
                      begin
                        varDecl := TVarDecl(FTemp[k]);
                        if not (SameText(varDecl.OperationDecl.Text, 'var') or
                          SameText(varDecl.OperationDecl.Text, 'out')) then
                            ScanMethodType(varDecl.ValueType);
                      end;
                end;
            end
          else if member is TClassMemberField then
            begin
              f := TClassMemberField(member);
              if f.Visibility in [cmvPrivate, cmvProtected] then
                  Continue;
              ScanMethodType(f.ValueType);
            end
          else if member is TClassMemberProperty then
            begin
              p := TClassMemberProperty(member);
              if p.Visibility in [cmvPrivate, cmvProtected] then
                  Continue;
              if p.ValueType = nil then
                begin
                  inheritedProp := FindInheritedProperty(cls, p.Name.Text);
                  if inheritedProp <> nil then
                      p.ValueType := inheritedProp.ValueType;
                end;
              ScanMethodType(p.ValueType);
            end;
        end;
      Inc(i);
    end;
  if FEmitClasses.Count <> beforeCount then
      FDiagnostics.Add('member class dependencies added=' +
        IntToStr(FEmitClasses.Count - beforeCount));
end;

function TZPSWrapperGenerator.SelectImportClasses(const ATargets,
  ATargetUnits: TStringList; out AError: string): Boolean;
var
  i, j, descCount: Integer;
  targetName, unitName: string;
  target, cur, candidate: TTypeClassDecl;
begin
  Result := False;
  { The import contract is class-tree oriented: target + descendants are the
    script-visible class set, while ancestors are retained only to keep the
    generated host inheritance chain valid. Sibling classes in the same units
    are deliberately excluded. }
  AError := '';
  FEmitClasses.Clear;
  FImportUnitNames.Clear;
  FEnumDependencyUnits.Clear;
  if (ATargets = nil) or (ATargetUnits = nil) or
    (ATargets.Count <> ATargetUnits.Count) then
    begin
      AError := 'internal import target list mismatch';
      Exit;
    end;
  for i := 0 to ATargets.Count - 1 do
    begin
      targetName := Trim(ATargets[i]);
      if targetName = '' then
          Continue;
      j := LastDelimiter('.', targetName);
      if j > 0 then
          targetName := Copy(targetName, j + 1, Length(targetName) - j);
      unitName := ATargetUnits[i];
      target := FindClassInUnit(unitName, targetName);
      if target = nil then
          target := FindLoadedNonGenericClass(targetName);
      if (target = nil) or target.IsGeneric then
        begin
          AError := 'class declaration not found after parse: ' + targetName +
            ' (owner=' + unitName + ')';
          Exit;
        end;
      AddEmitClass(target, True);
      AddEmitAncestors(target, True);
      descCount := 0;
      for j := 0 to FClasses.Count - 1 do
        begin
          candidate := TTypeClassDecl(FClasses[j]);
          if ClassDescendsFrom(candidate, target) and (candidate <> target) then
            begin
              AddEmitClass(candidate, True);
              Inc(descCount);
            end;
        end;
      FDiagnostics.Add('import target ' + targetName + ' owner=' + unitName +
        ' descendants=' + IntToStr(descCount));
    end;
  if FEmitClasses.Count = 0 then
    begin
      AError := 'no class selected for import';
      Exit;
    end;
  ExpandImportDependencies;
  FDiagnostics.Add('selected classes=' + IntToStr(FEmitClasses.Count) +
    ' all indexed classes=' + IntToStr(FClasses.Count));
  Result := True;
end;

procedure TZPSWrapperGenerator.CollectParserDeclarations(AEngine: TParsingEngine;
  const AUnitName: string; ARoot: Boolean);
var
  i, j: Integer;
  u: TParsingEngine;
  unitSource: string;
begin
  if (AEngine = nil) or (AEngine.CodeStruct = nil) then
      Exit;
  FCollectUnit := AUnitName;
  FCollectSource := FSourceTexts.Values[UpperCase(AUnitName)];
  if FCollectSource = '' then
      FCollectSource := AEngine.SourceText;
  CollectUnitGlobals(AEngine, AUnitName);
  { Build a fallback name -> declaring-unit map. The parser leaves some
    external aliases (LCL WParam/LParam) unresolved on the type object, and the
    generated wrapper must still qualify them after the closure-wide uses list
    is trimmed to the selected class tree. First declaration wins; System
    names are ignored at the use site. }
  HashObjects(AEngine.CodeStruct.Header.TypeContainer.TypeList.FList, FTemp);
  for i := 0 to FTemp.Count - 1 do
    if FTemp[i] is TTypeDecl then
      if (TTypeDecl(FTemp[i]).Name.Text <> '') and
        (Pos('<', TTypeDecl(FTemp[i]).Name.Text) = 0) then
          FTypeUnits.Add(TTypeDecl(FTemp[i]).Name.Text + '=' + AUnitName);
  if ARoot then
    begin
      { The synthetic root's method container aggregates declarations from the
        whole closure. Build the unit-scope name union from every loaded unit
        before walking it, otherwise fixture functions such as CreateForm are
        rejected because the root source itself declares nothing. }
      AddUnitScopedNames(AEngine.SourceText, True);
      for j := 0 to AEngine.LoadedUnits.Count - 1 do
        if AEngine.LoadedUnits[j] is TParsingEngine then
          begin
            u := TParsingEngine(AEngine.LoadedUnits[j]);
            if u.CodeStruct = nil then
                Continue;
            unitSource := FSourceTexts.Values[UpperCase(u.CodeStruct.Name.Text)];
            if unitSource = '' then
                unitSource := u.SourceText;
            AddUnitScopedNames(unitSource, False);
          end;
    end
  else
      AddUnitScopedNames(FCollectSource, True);
  AEngine.CodeStruct.Header.TypeContainer.TypeList.FList.ProgressM(CollectClassProc);
  HashObjects(AEngine.CodeStruct.Header.TypeContainer.TypeList.FList, FTemp);
  for i := 0 to FTemp.Count - 1 do
    if FTemp[i] is TTypeEnumDecl then
      if FEnums.IndexOf(FTemp[i]) < 0 then
        begin
          FEnums.Add(FTemp[i]);
          FEnumOwners.AddObject(AUnitName, FTemp[i]);
        end;
  { Class-first auto import collects only header-level routines; the walk
    itself also sees nested methods, and CollectTopMethodProc rejects those by
    checking that the method list belongs to a THeaderMethodStruct. }
  AEngine.CodeStruct.Header.MethodContainder.MethodList.FList.ProgressM(CollectTopMethodProc);
  if GetEnvironmentVariable('ZPS_TRACE_COLLECT') <> '' then
      FDiagnostics.Add(Format('collect unit=%s classes=%d methods=%d',
        [AUnitName, AEngine.CodeStruct.Header.TypeContainer.TypeList.FList.Count,
         AEngine.CodeStruct.Header.MethodContainder.MethodList.FList.Count]));
  if ARoot then
      FDiagnostics.Add('root unit: ' + AUnitName)
  else
      FDiagnostics.Add('closure unit: ' + AUnitName);
end;

{ Removes brace comments and compiler directives, paren-star comments and
  line comments while keeping string literals intact. Only used to read a uses
  clause: directives are dropped on purpose, because a conditionally included
  unit name cannot be reproduced without also reproducing the condition. }
function ZPSStripCommentsForUses(const S: string): string;
var
  i, len: Integer;
  ch: Char;
begin
  Result := '';
  i := 1;
  len := Length(S);
  while i <= len do
    begin
      ch := S[i];
      if ch = '{' then
        begin
          while (i <= len) and (S[i] <> '}') do
              Inc(i);
          Inc(i);
          Result := Result + ' ';
          Continue;
        end;
      if (ch = '(') and (i < len) and (S[i + 1] = '*') then
        begin
          Inc(i, 2);
          while (i < len) and not ((S[i] = '*') and (S[i + 1] = ')')) do
              Inc(i);
          Inc(i, 2);
          Result := Result + ' ';
          Continue;
        end;
      if (ch = '/') and (i < len) and (S[i + 1] = '/') then
        begin
          while (i <= len) and (not (S[i] in [#13, #10])) do
              Inc(i);
          Result := Result + ' ';
          Continue;
        end;
      if ch = '''' then
        begin
          { Copy the literal verbatim so a unit path is never mistaken for code. }
          while i <= len do
            begin
              Result := Result + S[i];
              if (S[i] = '''') and ((i = 1) or (S[i - 1] <> '''')) then
                begin
                  Inc(i);
                  Break;
                end;
              Inc(i);
            end;
          Continue;
        end;
      Result := Result + ch;
      Inc(i);
    end;
end;

{ Interface-section uses clause of a host unit, as a clean comma separated
  list of plain unit names (paths, comments and directives removed). Delphi RTL
  units declare the Win32 types they expose in sibling units, so a wrapper must
  repeat those units; otherwise every UINT/GUID/HRESULT cast in the generated
  bodies is an undeclared identifier. }
function ZPSHostInterfaceUsesText(const ASource: string): string;
var
  s, low, clause, item, rest: string;
  p, q: Integer;
  i: Integer;
  pure: Boolean;
begin
  Result := '';
  s := ZPSStripCommentsForUses(ASource);
  low := LowerCase(s);
  { Only the interface clause matters: an implementation uses list carries
    private helpers that the generated bodies never call. }
  p := Pos('implementation', low);
  if p > 1 then
    begin
      s := Copy(s, 1, p - 1);
      low := Copy(low, 1, p - 1);
    end;
  p := 0;
  i := 1;
  while True do
    begin
      q := Pos('uses', low, i);
      if q = 0 then
          Break;
      { Reject the "uses" inside an identifier such as Reuses. }
      if ((q = 1) or (not (s[q - 1] in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'])))
        and ((q + 4 > Length(s)) or
        (not (s[q + 4] in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_']))) then
        begin
          p := q;
          Break;
        end;
      i := q + 4;
    end;
  if p = 0 then
      Exit;
  clause := Copy(s, p + 4, Length(s));
  q := Pos(';', clause);
  if q = 0 then
      Exit;
  clause := Copy(clause, 1, q - 1);
  rest := clause;
  while rest <> '' do
    begin
      p := Pos(',', rest);
      if p > 0 then
        begin
          item := Trim(Copy(rest, 1, p - 1));
          rest := Copy(rest, p + 1, Length(rest));
        end
      else
        begin
          item := Trim(rest);
          rest := '';
        end;
      { Drop a trailing "in 'file.pas'" form. }
      p := Pos(' in ', LowerCase(item));
      if p > 0 then
          item := Trim(Copy(item, 1, p - 1));
      if item = '' then
          Continue;
      pure := True;
      for i := 1 to Length(item) do
        if not (item[i] in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.']) then
          begin
            pure := False;
            Break;
          end;
      if (not pure) or (not (item[1] in ['a' .. 'z', 'A' .. 'Z', '_'])) then
          Continue;
      if Result = '' then
          Result := item
      else
          Result := Result + ', ' + item;
    end;
end;

{ Case-insensitive membership test on a comma separated uses text. The previous
  implementation compared ',name,' against ', name,' and therefore never
  matched, which let the same unit appear twice in the uses clause. }
function ZPSUsesContains(const AUses, AName: string): Boolean;
var
  rest, item: string;
  p: Integer;
begin
  Result := False;
  if (AUses = '') or (AName = '') then
      Exit;
  rest := AUses;
  while rest <> '' do
    begin
      p := Pos(',', rest);
      if p > 0 then
        begin
          item := Trim(Copy(rest, 1, p - 1));
          rest := Copy(rest, p + 1, Length(rest));
        end
      else
        begin
          item := Trim(rest);
          rest := '';
        end;
      if SameText(item, AName) then
          Exit(True);
    end;
end;

function TZPSWrapperGenerator.AssembleUnit(out ACode, AError: string): Boolean;
var
  i, p2, ownerIndex: Integer;
  cd: TTypeClassDecl;
  baseName: string;
  emitted: TPascalStringList;
  classList: TCore_ObjectList;
  usesText, declText, bodyText, regText, marker, regDefs, regCalls: string;

  function BuildRegistrationCode(out ACalls: string): string;
  var
    sb: TStringBuilder;
    chunk: TStringList;
    i, chunkNo, limit: Integer;
    lineText: string;
    inClass: Boolean;
    procedure FlushChunk;
    var
      k: Integer;
    begin
      if chunk.Count = 0 then
          Exit;
      sb.Append('procedure ZPSRegisterChunk' + IntToStr(chunkNo) +
        '(ARegistry: TZPSHostRegistry);' + #13#10);
      sb.Append('var' + #13#10 + '  info: TZPSHostClassInfo;' + #13#10 +
        'begin' + #13#10);
      for k := 0 to chunk.Count - 1 do
          sb.Append(chunk[k] + #13#10);
      sb.Append('end;' + #13#10 + #13#10);
      chunk.Clear;
      Inc(chunkNo);
    end;
  begin
    { FPC rejects a single registration routine above roughly a thousand
      statements with "Procedure too complex". Split the flat registration
      stream into bounded chunks, but never cut inside an AddClass block:
      AddMethod/AddProperty calls depend on the local info variable returned by
      AddClass. }
    ACalls := '';
    sb := TStringBuilder.Create;
    chunk := TStringList.Create;
    try
      chunkNo := 0;
      limit := 220;
      inClass := False;
      for i := 0 to FRegs.Count - 1 do
        begin
          lineText := FRegs[i];
          if Pos('info := ARegistry.AddClass(', lineText) > 0 then
            begin
              if (chunk.Count > 0) and (chunk.Count >= limit) then
                  FlushChunk;
              inClass := True;
            end
          else if Copy(lineText, 1, 7) = '  info.' then
              inClass := True
          else
            begin
              if inClass then
                  inClass := False;
              if (chunk.Count > 0) and (chunk.Count >= limit) then
                  FlushChunk;
            end;
          chunk.Add(lineText);
        end;
      FlushChunk;
      for i := 0 to chunkNo - 1 do
        ACalls := ACalls + '  ZPSRegisterChunk' + IntToStr(i) +
          '(ARegistry);' + #13#10;
      Result := sb.ToString;
    finally
      chunk.Free;
      sb.Free;
    end;
  end;

  function UnitNeeded(const AUnit: string): Boolean;
  begin
    { The closure contains implementation-only units (JmemDos and other
      platform helpers) that no generated signature references. Emitting every
      closure unit makes the wrapper uncompilable on the target platform.
      Types are emitted owner-qualified, so a real dependency always appears as
      `Unit.Type` in declarations, bodies, or registration calls. }
    marker := LowerCase(AUnit) + '.';
    Result := (Pos(marker, declText) > 0) or (Pos(marker, bodyText) > 0) or
      (Pos(marker, regText) > 0);
  end;

  procedure AddUse(const AName: string);
  begin
    if (AName = '') or SameText(AName, 'System') or
      SameText(AName, 'Z.Core') or
      SameText(AName, 'SysUtils') or SameText(AName, 'System.SysUtils') or
      SameText(AName, 'Classes') or SameText(AName, 'System.Classes') or
      SameText(AName, 'Z.PascalStrings') or
      SameText(AName, 'Z.PascalScript.Native') then
        Exit;
    if not ZPSUsesContains(usesText, AName) then
        usesText := usesText + ', ' + AName;
  end;

begin
  Result := False;
  ACode := '';
  AError := '';
  if FAutoMode then
      classList := FEmitClasses
  else
      classList := FClasses;
  if (classList.Count = 0) and (FMethods.Count = 0) and
    ((not FWholeUnit) or (FEnums.Count = 0)) then
    begin
      AError := 'no declaration found in unit closure';
      Exit;
    end;
  emitted := TPascalStringList.Create;
  try
    for i := 0 to classList.Count - 1 do
      begin
        cd := TTypeClassDecl(classList[i]);
        if emitted.IndexOf(cd.Name.Text) >= 0 then
            Continue;
        baseName := BaseNameOf(cd);
        if (baseName <> 'TObject') and (FindClassByName(baseName) <> nil) and
          (emitted.IndexOf(baseName) < 0) then
            Continue;
        EmitClass(cd);
        emitted.Add(cd.Name.Text);
      end;
    if emitted.Count < classList.Count then
      for i := 0 to classList.Count - 1 do
        begin
          cd := TTypeClassDecl(classList[i]);
          if emitted.IndexOf(cd.Name.Text) < 0 then
            begin
              EmitClass(cd);
              emitted.Add(cd.Name.Text);
            end;
        end;
  finally
    DisposeObject(emitted);
  end;
  for i := 0 to FMethods.Count - 1 do
    begin
      ownerIndex := FMethodOwners.IndexOfObject(FMethods[i]);
      if FAutoMode and ((ownerIndex < 0) or
        (FImportUnitNames.IndexOf(FMethodOwners[ownerIndex]) < 0)) then
          Continue;
      EmitUnitMethod(TMethodDecl(FMethods[i]));
    end;
  if FWholeUnit or (FEnums.Count > 0) then
      EmitUnitDeclarations(FWholeUnit);

  usesText := 'SysUtils, Classes, Z.Core, Z.PascalStrings, Z.PascalScript.Native';
  declText := LowerCase(FDecls.Text);
  bodyText := LowerCase(FBodies.Text);
  regText := LowerCase(FRegs.Text);
  if FAutoMode then
      AddQualifiedUnitUses;
  for i := 0 to FUsedUnits.Count - 1 do
    if UnitNeeded(FUsedUnits[i]) then
        AddUse(FUsedUnits[i]);

  regDefs := BuildRegistrationCode(regCalls);

  ACode := 'unit ' + FGenUnit + ';' + #13#10 +
    #13#10 + '{$DEFINE FPC_DELPHI_MODE}' + #13#10 +
    '{$I Z.Define.inc}' + #13#10 + #13#10 +
    'interface' + #13#10 + #13#10 +
    'uses ' + usesText + ';' + #13#10 + #13#10 +
    'type' + #13#10 +
    '  TGeneratedHost = class' + #13#10 +
    '  public' + #13#10 +
    FDecls.Text + #13#10 +
    '  end;' + #13#10 + #13#10 +
    'procedure RegisterGeneratedHost(ARegistry: TZPSHostRegistry);' + #13#10 + #13#10 +
    'implementation' + #13#10 + #13#10 +
    'var' + #13#10 +
    '  FHost: TGeneratedHost;' + #13#10 + #13#10 +
    FBodies.Text + #13#10 + regDefs +
    'procedure RegisterGeneratedHost(ARegistry: TZPSHostRegistry);' + #13#10 +
    'begin' + #13#10 +
    '  ARegistry.HostOnlySymbols := True;' + #13#10 +
    '  if FHost = nil then' + #13#10 +
    '      FHost := TGeneratedHost.Create;' + #13#10 +
    regCalls +
    'end;' + #13#10 + #13#10 +
    'initialization' + #13#10 +
    '  ZPSRegisterHostModule(@RegisterGeneratedHost);' + #13#10 + #13#10 +
    'finalization' + #13#10 +
    '  ZPSUnregisterHostModule(@RegisterGeneratedHost);' + #13#10 +
    '  if FHost <> nil then' + #13#10 +
    '      FreeAndNil(FHost);' + #13#10 + #13#10 +
    'end.' + #13#10;
  Result := True;
end;

function TZPSWrapperGenerator.GenerateAutoImportClasses(const AClassNames,
  AGenUnit, ASearchPaths: string; out ACode, AError: string): Boolean;
var
  targets: TStringList;
  targetOwners: TStringList;
  targetUnits: TStringList;
  candidates: TStringList;
  i: Integer;
  targetName, unitName, fileName, src, usesText, targetListText: string;
  ambiguous: Boolean;
  u: TParsingEngine;
  foundTarget: Boolean;

  function UnitLoaded(const AName: string): Boolean;
  var
    k: Integer;
  begin
    Result := False;
    if FEngine = nil then
        Exit;
    if (FEngine.CodeStruct <> nil) and SameText(FEngine.CodeStruct.Name.Text, AName) then
        Exit(True);
    for k := 0 to FEngine.LoadedUnits.Count - 1 do
      if FEngine.LoadedUnits[k] is TParsingEngine then
        if (TParsingEngine(FEngine.LoadedUnits[k]).CodeStruct <> nil) and
          SameText(TParsingEngine(FEngine.LoadedUnits[k]).CodeStruct.Name.Text, AName) then
            Exit(True);
  end;

begin
  Result := False;
  ACode := '';
  AError := '';
  ResetState;
  FAutoMode := True;
  FWholeUnit := True;
  FGenUnit := AGenUnit;
  ReportProgress('start', 'targets=' + AClassNames + ' generator=' + AGenUnit);
  FResolver.SearchPath := ASearchPaths;
  FResolver.BuildIndex;
  ReportProgress('index', 'units=' + IntToStr(FResolver.IndexedUnits) +
    ' classes=' + IntToStr(FResolver.IndexedClasses));
  for i := 0 to FResolver.Diagnostics.Count - 1 do
      FDiagnostics.Add(FResolver.Diagnostics[i]);

  targets := TStringList.Create;
  targetOwners := TStringList.Create;
  targetUnits := TStringList.Create;
  candidates := TStringList.Create;
  try
    targets.CaseSensitive := False;
    targets.StrictDelimiter := True;
    targets.Delimiter := ',';
    targetListText := StringReplace(AClassNames, ';', ',', [rfReplaceAll]);
    targets.DelimitedText := targetListText;
    for i := 0 to targets.Count - 1 do
      begin
        targetName := Trim(targets[i]);
        if targetName = '' then
          begin
            targetOwners.Add('');
            Continue;
          end;
        if not FResolver.FindClassUnit(targetName, unitName, fileName, ambiguous) then
          begin
            AError := 'class not found in search paths: ' + targetName;
            Exit;
          end;
        if ambiguous then
          begin
            candidates.Clear;
            FResolver.ClassCandidates(targetName, candidates);
            FDiagnostics.Add('ambiguous class ' + targetName +
              '; chose ' + unitName + '; candidates=' + candidates.CommaText +
              '; use Unit.Class to select another owner');
          end;
        FDiagnostics.Add('target ' + targetName + ' -> ' + unitName +
          ' (' + fileName + ')');
        targetOwners.Add(unitName);
        if targetUnits.IndexOf(unitName) < 0 then
            targetUnits.Add(unitName);
      end;
    if targetUnits.Count = 0 then
      begin
        AError := 'no import class target provided';
        Exit;
      end;

    { A synthetic root unit is the only safe way to parse several independent
      owner units in one TParsingEngine pass: the parser follows one uses clause,
      and the wrapper needs the union of all closures. }
    usesText := '';
    for i := 0 to targetUnits.Count - 1 do
      begin
        if usesText <> '' then
            usesText := usesText + ', ';
        usesText := usesText + targetUnits[i];
      end;
    src := 'unit ZPSAutoImportRoot;' + #13#10 +
      'interface' + #13#10 +
      'uses ' + usesText + ';' + #13#10 +
      'implementation' + #13#10 +
      'end.';
    FBaseUnit := targetUnits[0];
    ReportProgress('root', 'parse begin synthetic root uses=' + usesText);
    FEngine := TParsingEngine.Create;
    FEngine.TolerantParsing := True;
    FEngine.CaptureTopLevelDecls := True;
    FEngine.OnGetFile := HandleGetUnitFile;
    if not FEngine.Parsing(ToU(src)) then
      begin
        AError := 'synthetic auto-import root parse failed';
        if FEngine.LastErrorText <> '' then
            AError := AError + sLineBreak + FEngine.LastErrorText;
        ReportProgress('failed', AError);
        Exit;
      end;
    ReportProgress('root', 'parse done loaded=' + IntToStr(FEngine.LoadedUnits.Count));

    CollectParserDeclarations(FEngine, 'ZPSAutoImportRoot', True);
    for i := 0 to FEngine.LoadedUnits.Count - 1 do
      if FEngine.LoadedUnits[i] is TParsingEngine then
        begin
          u := TParsingEngine(FEngine.LoadedUnits[i]);
          if u.CodeStruct = nil then
              Continue;
          if FUsedUnits.IndexOf(u.CodeStruct.Name.Text) < 0 then
            begin
              FUsedUnits.Add(u.CodeStruct.Name.Text);
              ReportProgress('collect', 'unit=' + u.CodeStruct.Name.Text +
                ' index=' + IntToStr(FUsedUnits.Count));
              CollectParserDeclarations(u, u.CodeStruct.Name.Text, False);
            end;
        end;

    foundTarget := True;
    for i := 0 to targetUnits.Count - 1 do
      if not UnitLoaded(targetUnits[i]) then
        begin
          foundTarget := False;
          FDiagnostics.Add('target owner unit was not loaded: ' + targetUnits[i]);
        end;
    if not foundTarget then
      begin
        AError := 'not all target owner units could be loaded; see diagnostics';
        ReportProgress('failed', AError);
        Exit;
      end;

    if not SelectImportClasses(targets, targetOwners, AError) then
      begin
        ReportProgress('failed', AError);
        Exit;
      end;

    FDiagnostics.Add('auto import targets=' + targets.CommaText);
    FDiagnostics.Add('used units=' + IntToStr(FUsedUnits.Count));
    FDiagnostics.Add('classes=' + IntToStr(FClasses.Count) +
      ' selected=' + IntToStr(FEmitClasses.Count) +
      ' methods=' + IntToStr(FMethods.Count) +
      ' enums=' + IntToStr(FEnums.Count));
    ReportProgress('assemble', 'begin units=' + IntToStr(FUsedUnits.Count) +
      ' classes=' + IntToStr(FEmitClasses.Count) +
      ' methods=' + IntToStr(FMethods.Count));
    Result := AssembleUnit(ACode, AError);
    if Result then
        ReportProgress('done', 'chars=' + IntToStr(Length(ACode)))
    else
        ReportProgress('failed', AError);
  finally
    targets.Free;
    targetOwners.Free;
    targetUnits.Free;
    candidates.Free;
  end;
end;

function TZPSWrapperGenerator.GenerateAutoImport(const AClassName, AGenUnit,
  ASearchPaths: string; out ACode, AError: string): Boolean;
begin
  Result := GenerateAutoImportClasses(AClassName, AGenUnit, ASearchPaths,
    ACode, AError);
end;

function TZPSWrapperGenerator.GenerateAutoImportText(const ASourceText,
  AGenUnit, ASearchPaths: string; out ACode, AError: string): Boolean;
var
  names: TPascalStringList;
  i: Integer;
  nameText: string;
begin
  Result := False;
  ACode := '';
  AError := '';
  names := TPascalStringList.Create;
  try
    ExtractImportDirectives(ASourceText, names);
    if names.Count = 0 then
      begin
        AError := 'no import(ClassName) directive found';
        Exit;
      end;
    nameText := '';
    for i := 0 to names.Count - 1 do
      begin
        if nameText <> '' then
            nameText := nameText + ',';
        nameText := nameText + Trim(string(names[i]));
      end;
    Result := GenerateAutoImportClasses(nameText, AGenUnit,
      ASearchPaths, ACode, AError);
    if Result then
        FDiagnostics.Add('import directives=' + nameText);
  finally
    DisposeObject(names);
  end;
end;

function TZPSWrapperGenerator.GenerateAutoImportFile(const ASourceFile,
  AGenUnit, ASearchPaths: string; out ACode, AError: string): Boolean;
var
  sl: TPascalStringList;
  text: string;
begin
  Result := False;
  ACode := '';
  AError := '';
  if not FileExists(ASourceFile) then
    begin
      AError := 'import source file does not exist: ' + ASourceFile;
      Exit;
    end;
  sl := TPascalStringList.Create;
  try
    try
      sl.LoadFromFile(ASourceFile);
      text := sl.Text;
    except
      on E: Exception do
        begin
          AError := 'cannot read import source file: ' + E.Message;
          Exit;
        end;
    end;
  finally
    DisposeObject(sl);
  end;
  Result := GenerateAutoImportText(text, AGenUnit, ASearchPaths, ACode, AError);
end;

function TZPSWrapperGenerator.GenerateMode(const ASource, ABaseUnit, AGenUnit: string;
  AWholeUnit: Boolean; out ACode, AError: string): Boolean;
var
  src, codeUnit, baseName, importFile, importPath: string;
  usesText, fileName: string;
  i, p, q, lineStart: Integer;
  lineText: string;
  cd: TTypeClassDecl;
  emitted: TPascalStringList;
  sl: TPascalStringList;
  hasDecls: Boolean;

  { Appends every unit that the emitted text names as an owner qualifier
    ("Z.Core.TCore_Object", "Winapi.Windows.TRect") and that the unit index can
    resolve. Longest match first, so a two-segment host unit is never mistaken
    for a one-segment unit of the same head name. Only a name directly followed
    by a dot is considered, and every probe is cached: the index lives on an SMB
    share, and probing one identifier at a time cost a full second per wrapper
    before the cache existed. }
  procedure AddTextReferencedUses(const AText: string; AMax: Integer);
  var
    cache: TStringList;
    k, len, start, stop, i2, added: Integer;
    token, three, two: string;

    function IsIdChar(const C: Char): Boolean;
    begin
      Result := C in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'];
    end;

    function UnitKnown(const AName: string): Boolean;
    var
      idx: Integer;
      file2: string;
    begin
      idx := cache.IndexOfName(AName);
      if idx >= 0 then
          Exit(cache.ValueFromIndex[idx] <> '');
      Result := (FResolver <> nil) and FResolver.ResolveUnitFile(AName, file2);
      if Result then
          cache.Add(AName + '=' + file2)
      else
          cache.Add(AName + '=');
    end;

    function TryAdd(const AName: string): Boolean;
    begin
      Result := False;
      if (AName = '') or ZPSUsesContains(usesText, AName) then
          Exit;
      if not UnitKnown(AName) then
          Exit;
      usesText := usesText + ', ' + AName;
      Inc(added);
      Result := True;
    end;

  begin
    added := 0;
    cache := TStringList.Create;
    try
      cache.CaseSensitive := False;
      cache.NameValueSeparator := '=';
      len := Length(AText);
      k := 1;
      while (k <= len) and (added < AMax) do
        begin
          { A segment that starts right after a dot is the tail of a name that
            already started earlier; treating it as a unit resolved "D3D11" out
            of "Winapi.D3D11.D3D11CalcSubresource" and added a unit that does
            not exist. }
          if IsIdChar(AText[k]) and ((k = 1) or
            ((not IsIdChar(AText[k - 1])) and (AText[k - 1] <> '.'))) then
            begin
              start := k;
              while (k <= len) and IsIdChar(AText[k]) do
                  Inc(k);
              token := Copy(AText, start, k - start);
              stop := k;
              if (stop <= len) and (AText[stop] = '.') then
                begin
                  three := token;
                  two := token;
                  i2 := stop + 1;
                  while (i2 <= len) and IsIdChar(AText[i2]) do
                      Inc(i2);
                  two := Copy(AText, start, i2 - start);
                  if (i2 <= len) and (AText[i2] = '.') then
                    begin
                      Inc(i2);
                      while (i2 <= len) and IsIdChar(AText[i2]) do
                          Inc(i2);
                      three := Copy(AText, start, i2 - start);
                    end;
                  if not TryAdd(three) then
                    if not TryAdd(two) then
                        TryAdd(token);
                end;
            end
          else
              Inc(k);
        end;
    finally
      cache.Free;
    end;
  end;

  { Repeats every resolvable unit from the host unit's interface uses clause, so
    the wrapper sees exactly the names the host wanted to see. }
  procedure AddHostInterfaceUses(const AHostSource: string);
  var
    rest, nameText: string;
    p: Integer;
    file2: string;
  begin
    rest := ZPSHostInterfaceUsesText(AHostSource);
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
        if (nameText = '') or ZPSUsesContains(usesText, nameText) then
            Continue;
        if (FResolver = nil) or
          (not FResolver.ResolveUnitFile(nameText, file2)) then
            Continue;
        usesText := usesText + ', ' + nameText;
      end;
  end;
begin
  { Pipeline entry point. Class mode keeps the historical import whitelist and
    now expands it into a transitive dependency closure. Whole-unit mode emits
    every interface class and top-level routine from the selected source file. }
  Result := False;
  ACode := '';
  AError := '';
  FBaseUnit := ABaseUnit;
  FGenUnit := AGenUnit;
  FCollectUnit := ABaseUnit;
  FAutoMode := False;
  FUsedUnits.Clear;
  FClassOwners.Clear;
  FMethodOwners.Clear;
  FClassNameCounts.Clear;
  FConditionalNames.Clear;
  FHandlerIndex := 0;
  FWholeUnit := AWholeUnit;
  if not FImportFixed then
    begin
      FImportNames.Clear;
      FImportNames.Text := '';
    end;
  FClasses.Clear;
  FMethods.Clear;
  FEnums.Clear;
  FDecls.Clear;
  FRegs.Clear;
  FBodies.Clear;
  if FEngine <> nil then
      DisposeObject(FEngine);
  FEngine := TParsingEngine.Create;
  FEngine.TolerantParsing := True;
  FEngine.CaptureTopLevelDecls := FWholeUnit;
  src := NormalizeWrapperSource(ASource);
  src := ExtractImportDirectives(src, FImportNames);
  src := ExtractImportFileDirective(src, importFile);
  { Select the Delphi Win32 conditional-compilation branch before parsing.
    Without this, units such as Winapi.Direct3D9.pas expose both the
    SUPPORTS_EXPL_ENUMS and fallback enum bodies, which look like duplicate
    items separated by a missing comma. }
  src := PrepareUnitSourceText(src);
  { The directive branches were just flattened, so remember which names were
    only declared inside a conditional block. PrepareUnitSourceText keeps the
    selected branch; this scan runs on the original text so a platform-exclusive
    type (TmaAAudioBackend under IFDEF ANDROID) is never emitted. }
  CollectConditionalDecls(ASource);
  if importFile <> '' then
    begin
      importPath := importFile;
      if (FSourceDir <> '') and (ExtractFileDrive(importPath) = '') then
          importPath := ExpandFileName(IncludeTrailingPathDelimiter(FSourceDir) + importPath);
      sl := TPascalStringList.Create;
      try
        try
          sl.LoadFromFile(importPath);
        except
          on E: Exception do
            begin
              AError := 'import_file failed: ' + E.Message;
              Exit;
            end;
        end;
        src := NormalizeWrapperSource(sl.Text);
      finally
        DisposeObject(sl);
      end;
      FWholeUnit := True;
      FImportNames.Clear;
      FSourceFile := importPath;
    end;
  FEngine.CaptureTopLevelDecls := FWholeUnit;
  { Cut at the implementation section, but only when the line itself is the
    keyword.  A plain Pos('implementation', LowerCase(src)) also matched
    identifiers such as "fpImplementation" inside an enum and truncated the
    interface mid-declaration. }
  p := 0;
  lineStart := 1;
  while lineStart <= Length(src) do
    begin
      q := lineStart;
      while (q <= Length(src)) and (src[q] <> #10) do
          Inc(q);
      lineText := Trim(Copy(src, lineStart, q - lineStart));
      if SameText(lineText, 'implementation') then
        begin
          p := lineStart;
          Break;
        end;
      lineStart := q + 1;
    end;
  if p > 0 then
      src := Copy(src, 1, p - 1);
  if not SameText(Trim(Copy(src, 1, 4)), 'unit') then
      src := 'unit UWrapperSpec;' + #13#10 + 'interface' + #13#10 + src;
  src := src + #13#10 + 'implementation' + #13#10 + 'end.';
  if not FEngine.Parsing(ToU(src)) then
    begin
      { Whole-unit import is best effort: a single unsupported declaration
        must not make an otherwise usable unit unimportable.  Keep the
        declarations collected before the error and emit a diagnostic; class
        mode remains strict because an incomplete class is not a valid shim. }
      if not FWholeUnit then
        begin
          AError := 'parse failed';
          Exit;
        end;
      FDiagnostics.Add('parse.aborted=true');
    end;
  FEngine.CodeStruct.Header.TypeContainer.TypeList.FList.ProgressM(CollectClassProc);
  FCollectSource := FEngine.SourceText;
  AddUnitScopedNames(FCollectSource, True);
  if FWholeUnit then
    begin
      HashObjects(FEngine.CodeStruct.Header.TypeContainer.TypeList.FList, FTemp);
      for i := 0 to FTemp.Count - 1 do
        if FTemp[i] is TTypeEnumDecl then
            FEnums.Add(FTemp[i]);
      FEngine.CodeStruct.Header.MethodContainder.MethodList.FList.ProgressM(CollectTopMethodProc);
    end;
  if FClasses.Count > 0 then
    try
      ExpandImportClosure;
    except
      on E: Exception do
          FDiagnostics.Add('dependency closure skipped: ' + E.Message);
    end;
  FDiagnostics.Clear;
  FDiagnostics.Add('source.chars=' + IntToStr(Length(src)));
  FDiagnostics.Add('type.decls=' + IntToStr(FEngine.CodeStruct.Header.TypeContainer.TypeList.FList.Count));
  FDiagnostics.Add('collected.classes=' + IntToStr(FClasses.Count));
  FDiagnostics.Add('collected.methods=' + IntToStr(FMethods.Count));
  FDiagnostics.Add('collected.enums=' + IntToStr(FEnums.Count));
  for i := 0 to FClasses.Count - 1 do
    begin
      cd := TTypeClassDecl(FClasses[i]);
      FDiagnostics.Add(Format('class %s members=%d bPos=%d ePos=%d',
        [cd.Name.Text, cd.FList.Count, cd.bPos, cd.ePos]));
    end;
  hasDecls := (FClasses.Count > 0) or (FMethods.Count > 0) or
    (FWholeUnit and ((FEnums.Count > 0) or
     (FEngine.CodeStruct.Header.ConstContainer.ConstList.FList.Count > 0) or
     (FEngine.CodeStruct.Header.VarContainer.VarList.FList.Count > 0)));
  if not hasDecls then
    begin
      if FImportNames.Count > 0 then
        begin
          AError := 'imported class not found: ' + FImportNames.Text;
          Exit;
        end;
      if not FWholeUnit then
        begin
          AError := 'no class declaration found';
          Exit;
        end;
      { Whole-unit mode accepts an interface with no script-visible symbols.
        Some Delphi units are compatibility shims whose entire body lives in
        implementation; an empty generated wrapper is still a valid result. }
      FDiagnostics.Add('empty.interface=true');
    end;
  { Classes whose base is also emitted are ordered base-first; the second pass
    flushes any class skipped in the first pass so mutual/unknown bases cannot
    silently drop a registration. }
  emitted := TPascalStringList.Create;
  try
    for i := 0 to FClasses.Count - 1 do
      begin
        cd := TTypeClassDecl(FClasses[i]);
        if emitted.IndexOf(cd.Name.Text) >= 0 then
            Continue;
        baseName := BaseNameOf(cd);
        if (baseName <> 'TObject') and (FindClassByName(baseName) <> nil) and
          (emitted.IndexOf(baseName) < 0) then
            Continue;
        EmitClass(cd);
        emitted.Add(cd.Name.Text);
      end;
    if emitted.Count < FClasses.Count then
      for i := 0 to FClasses.Count - 1 do
        begin
          cd := TTypeClassDecl(FClasses[i]);
          if emitted.IndexOf(cd.Name.Text) < 0 then
            begin
              EmitClass(cd);
              emitted.Add(cd.Name.Text);
            end;
        end;
  finally
    DisposeObject(emitted);
  end;
  for i := 0 to FMethods.Count - 1 do
      EmitUnitMethod(TMethodDecl(FMethods[i]));
  if FWholeUnit or (FEnums.Count > 0) then
      EmitUnitDeclarations(FWholeUnit);
  codeUnit := '';
  codeUnit := codeUnit + 'unit ' + FGenUnit + ';' + #13#10;
  codeUnit := codeUnit + #13#10 + '{$DEFINE FPC_DELPHI_MODE}' + #13#10;
  codeUnit := codeUnit + '{$I Z.Define.inc}' + #13#10 + #13#10;
  { The prologue already names those four units. Appending the host unit again
    would produce "uses ..., Z.PascalStrings, Z.PascalStrings;" - a duplicate
    identifier error - whenever the host is one of them (Z.PascalStrings,
    Z.Core, SysUtils). }
  usesText := 'SysUtils, Z.Core, Z.PascalStrings, Z.PascalScript.Native';
  if (not SameText(FBaseUnit, 'Z.Core')) and
    (not SameText(FBaseUnit, 'Z.PascalStrings')) and
    (not SameText(FBaseUnit, 'SysUtils')) and
    (not SameText(FBaseUnit, 'Z.PascalScript.Native')) then
      usesText := usesText + ', ' + FBaseUnit;
  { Anything the bodies reference as "Unit.Type" has to be in the uses clause
    even though the host unit never named it that way; the index decides what is
    real, so an unknown token is silently ignored. }
  AddTextReferencedUses(FDecls.Text + #13#10 + FBodies.Text + #13#10 + FRegs.Text, 32);

  { Every unit the host unit itself imports becomes visible to the wrapper, just
    as it was visible to the host declarations. A signature can name a type the
    host only re-exported from its own uses clause (TmaAAudioBackend arrives from
    the MiniAudio base unit); without repeating that unit the emitted code stops
    at an undeclared identifier. Only names the index can resolve are added, so
    RTL units stay behind the fixed prologue. }
  AddHostInterfaceUses(src);

  codeUnit := codeUnit + 'interface' + #13#10 + #13#10;
  codeUnit := codeUnit + 'uses ' + usesText + ';' + #13#10 + #13#10;
  codeUnit := codeUnit + 'type' + #13#10;
  codeUnit := codeUnit + '  TGeneratedHost = class' + #13#10;
  codeUnit := codeUnit + '  public' + #13#10;
  codeUnit := codeUnit + FDecls.Text + #13#10;
  codeUnit := codeUnit + '  end;' + #13#10 + #13#10;
  codeUnit := codeUnit + 'procedure RegisterGeneratedHost(ARegistry: TZPSHostRegistry);' + #13#10 + #13#10;
  codeUnit := codeUnit + 'implementation' + #13#10 + #13#10;
  codeUnit := codeUnit + 'var' + #13#10;
  codeUnit := codeUnit + '  FHost: TGeneratedHost;' + #13#10 + #13#10;
  codeUnit := codeUnit + FBodies.Text + #13#10;
  codeUnit := codeUnit + 'procedure RegisterGeneratedHost(ARegistry: TZPSHostRegistry);' + #13#10;
  codeUnit := codeUnit + 'var' + #13#10;
  codeUnit := codeUnit + '  info: TZPSHostClassInfo;' + #13#10;
  codeUnit := codeUnit + 'begin' + #13#10;
  codeUnit := codeUnit + '  if FHost = nil then' + #13#10;
  codeUnit := codeUnit + '      FHost := TGeneratedHost.Create;' + #13#10;
  codeUnit := codeUnit + FRegs.Text + #13#10;
  codeUnit := codeUnit + 'end;' + #13#10 + #13#10;
  codeUnit := codeUnit + 'initialization' + #13#10;
  codeUnit := codeUnit + '  ZPSRegisterHostModule(@RegisterGeneratedHost);' + #13#10 + #13#10;
  codeUnit := codeUnit + 'finalization' + #13#10;
  codeUnit := codeUnit + '  ZPSUnregisterHostModule(@RegisterGeneratedHost);' + #13#10;
  codeUnit := codeUnit + '  if FHost <> nil then' + #13#10;
  codeUnit := codeUnit + '      FreeAndNil(FHost);' + #13#10;
  codeUnit := codeUnit + #13#10 + 'end.' + #13#10;
  ACode := codeUnit;
  Result := True;
end;

function TZPSWrapperGenerator.Generate(const ASource, ABaseUnit, AGenUnit: string;
  out ACode, AError: string): Boolean;
begin
  Result := GenerateMode(ASource, ABaseUnit, AGenUnit, False, ACode, AError);
end;

{ Convenience entry point for callers that already know the unit pair; it delegates
  to GenerateMode so the GUI path and the batch path share one implementation. }
function TZPSWrapperGenerator.GenerateUnit(const ASource, ABaseUnit,
  AGenUnit: string; out ACode, AError: string): Boolean;
begin
  Result := GenerateMode(ASource, ABaseUnit, AGenUnit, True, ACode, AError);
end;

function TZPSWrapperGenerator.GenerateUnitFile(const ASourceFile, ABaseUnit,
  AGenUnit: string; out ACode, AError: string): Boolean;
var
  sl: TPascalStringList;
begin
  FSourceFile := ExpandFileName(ASourceFile);
  FSourceDir := ExtractFileDir(FSourceFile);
  sl := TPascalStringList.Create;
  try
    sl.LoadFromFile(FSourceFile);
    try
      Result := GenerateMode(sl.Text, ABaseUnit, AGenUnit, True, ACode, AError);
    finally
      FSourceFile := '';
      FSourceDir := '';
    end;
  finally
    DisposeObject(sl);
  end;
end;

function TZPSWrapperGenerator.GenerateEx(const ASource, ABaseUnit, AGenUnit,
  AImportNames: string; out ACode, AError: string): Boolean;
{ Explicit import names are loaded before Generate. FImportFixed prevents
  Generate from clearing them, so inline import(...) directives are additive
  rather than replacing the caller-provided filter. }
var
  sl: TPascalStringList;
  i: Integer;
  s: string;
begin
  sl := TPascalStringList.Create;
  try
    sl.Text := StringReplace(AImportNames, ';', ',', [rfReplaceAll]);
    sl.Text := StringReplace(sl.Text, ',', #13#10, [rfReplaceAll]);
    FImportNames.Clear;
    for i := 0 to sl.Count - 1 do
      begin
        s := sl[i];
        s := Trim(s);
        if s <> '' then
            FImportNames.Add(s);
      end;
    FImportFixed := True;
    try
      Result := Generate(ASource, ABaseUnit, AGenUnit, ACode, AError);
    finally
      FImportFixed := False;
    end;
  finally
    DisposeObject(sl);
  end;
end;

function TZPSWrapperGenerator.GenerateExFile(const ASourceFile, ABaseUnit,
  AGenUnit, AImportNames: string; out ACode, AError: string): Boolean;
var
  sl: TPascalStringList;
  savedDir, savedFile: string;
begin
  savedDir := FSourceDir;
  savedFile := FSourceFile;
  FSourceFile := ExpandFileName(ASourceFile);
  FSourceDir := ExtractFileDir(FSourceFile);
  sl := TPascalStringList.Create;
  try
    sl.LoadFromFile(FSourceFile);
    try
      Result := GenerateEx(sl.Text, ABaseUnit, AGenUnit, AImportNames, ACode, AError);
    finally
      FSourceFile := savedFile;
      FSourceDir := savedDir;
    end;
  finally
    DisposeObject(sl);
  end;
end;

function TZPSWrapperGenerator.GenerateFile(const ASourceFile, ABaseUnit, AGenUnit: string;
  out ACode, AError: string): Boolean;
{ File variants read the whole source with TPascalStringList.LoadFromFile,
  which handles CRLF/LF uniformly on Delphi and FPC. }
var
  sl: TPascalStringList;
  savedDir, savedFile: string;
begin
  savedDir := FSourceDir;
  savedFile := FSourceFile;
  FSourceFile := ExpandFileName(ASourceFile);
  FSourceDir := ExtractFileDir(FSourceFile);
  sl := TPascalStringList.Create;
  try
    sl.LoadFromFile(FSourceFile);
    try
      Result := GenerateMode(sl.Text, ABaseUnit, AGenUnit, False, ACode, AError);
    finally
      FSourceFile := savedFile;
      FSourceDir := savedDir;
    end;
  finally
    DisposeObject(sl);
  end;
end;

function ZPSPreprocessUnitText(const AText: string): string;
begin
  Result := PreprocessUnitText(AText);
end;

function ZPSStripUnitImplementation(const AText: string): string;
begin
  Result := StripUnitImplementation(AText);
end;

end.
