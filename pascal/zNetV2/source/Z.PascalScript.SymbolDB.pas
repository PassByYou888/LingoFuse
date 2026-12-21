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
  Unit: Z.PascalScript.SymbolDB
  Layer: structural database for parsed scripts
  Purpose: turns the parser declaration tree into a stable, queryable and
           traversable model. Storage is backed by Z.Core TBigList containers;
           name lookups are accelerated by Z.Core hash pools.
  Ownership:
    - The database owns TZPSUnitInfo / TZPSymbolInfo metadata objects.
    - Decl fields are non-owning pointers into TParsingEngine's parse tree.
      Call Clear before the parser frees that tree.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.SymbolDB;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Variants, Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.ListEngine, Z.HashList.Templet, Z.PascalScript.Parsing;

type
  TZPSUnitKind = (ukMain, ukUsed, ukSystem, ukMissing);
  TZPSymbolKind = (skConst, skVar, skType, skClass, skRecord, skEnum,
    skEnumValue, skMethod, skField, skProperty, skParameter, skLocalVar,
    skResult, skUnknown);

  TZPSUnitInfo = class;
  TZPSymbolInfo = class;
  TZPSymbolBucket = class;

  { An ordered bucket of symbols sharing a lookup key. Buckets are owned by
    TZPSymbolDatabase and only contain non-owning symbol pointers. }
  TZPSymbolBucket = class(TBigList<TZPSymbolInfo>)
  public
    function FirstSymbol: TZPSymbolInfo;
    function LastSymbol: TZPSymbolInfo;
  end;

  { One declaration record. Fields are intentionally simple and read-only to
    callers; the database builds them from parser declarations. }
  TZPSymbolInfo = class(TCore_Object_Intermediate)
  private
    FID: Integer;
    FName: string;
    FFullName: string;
    FKind: TZPSymbolKind;
    FUnitInfo: TZPSUnitInfo;
    FParent: TZPSymbolInfo;
    FDecl: TObject;
    FTypeName: string;
    FBaseType: string;
    FDeclText: string;
    FSignature: string;
    FValueText: string;
    FVisibility: TClassMemberVisibility;
    FStartPos: Integer;
    FEndPos: Integer;
    FReturnType: string;
    FChildren: TBigList<TZPSymbolInfo>;
  public
    constructor Create(AID: Integer; const AName, AFullName: string;
      AKind: TZPSymbolKind; AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo);
    destructor Destroy; override;
    property ID: Integer read FID;
    property Name: string read FName;
    property FullName: string read FFullName;
    property Kind: TZPSymbolKind read FKind;
    property UnitInfo: TZPSUnitInfo read FUnitInfo;
    property Parent: TZPSymbolInfo read FParent;
    property Decl: TObject read FDecl write FDecl;
    property TypeName: string read FTypeName write FTypeName;
    property BaseType: string read FBaseType write FBaseType;
    property DeclText: string read FDeclText write FDeclText;
    property Signature: string read FSignature write FSignature;
    property ValueText: string read FValueText write FValueText;
    property Visibility: TClassMemberVisibility read FVisibility write FVisibility;
    property StartPos: Integer read FStartPos write FStartPos;
    property EndPos: Integer read FEndPos write FEndPos;
    property ReturnType: string read FReturnType write FReturnType;
    property Children: TBigList<TZPSymbolInfo> read FChildren;
    function ChildCount: NativeInt;
    function FindChild(const AName: string): TZPSymbolInfo;
    class function InstanceCount: Integer;
  end;

  { One source unit. Symbols is the flat list of every declaration in the unit,
    Roots contains only top-level declarations, Uses/UsedBy hold the directed
    unit graph. All lists are ordered and non-owning. }
  TZPSUnitInfo = class(TCore_Object_Intermediate)
  private
    FID: Integer;
    FName: string;
    FFileName: string;
    FKind: TZPSUnitKind;
    FParser: TParsingEngine;
    FSymbols: TBigList<TZPSymbolInfo>;
    FRoots: TBigList<TZPSymbolInfo>;
    FUses: TBigList<TZPSUnitInfo>;
    FUsedBy: TBigList<TZPSUnitInfo>;
  public
    constructor Create(AID: Integer; const AName: string; AKind: TZPSUnitKind;
      AParser: TParsingEngine; const AFileName: string);
    destructor Destroy; override;
    property ID: Integer read FID;
    property Name: string read FName;
    property FileName: string read FFileName write FFileName;
    property Kind: TZPSUnitKind read FKind write FKind;
    property Parser: TParsingEngine read FParser write FParser;
    property Symbols: TBigList<TZPSymbolInfo> read FSymbols;
    property Roots: TBigList<TZPSymbolInfo> read FRoots;
    property UsesUnits: TBigList<TZPSUnitInfo> read FUses;
    property UsedBy: TBigList<TZPSUnitInfo> read FUsedBy;
    function SymbolCount: NativeInt;
    function HasUse(AUnitInfo: TZPSUnitInfo): Boolean;
    class function InstanceCount: Integer;
  end;

  TZPSUnitProc = procedure(AUnitInfo: TZPSUnitInfo) of object;
  TZPSymbolProc = procedure(ASymbol: TZPSymbolInfo) of object;

  { Central database. BuildFromParser replaces the complete model atomically;
    callers must not retain metadata pointers across a rebuild or Unload. }
  TZPSymbolDatabase = class(TCore_Object_Intermediate)
  private
    FUnits: TBig_Object_List<TZPSUnitInfo>;
    FSymbols: TBig_Object_List<TZPSymbolInfo>;
    FBuckets: TBig_Object_List<TZPSymbolBucket>;
    FUnitByName: TString_Big_Hash_Pair_Pool<TZPSUnitInfo>;
    FUnitByID: TBig_Hash_Pair_Pool<Integer, TZPSUnitInfo>;
    FSymbolByID: TBig_Hash_Pair_Pool<Integer, TZPSymbolInfo>;
    FFullNameIndex: TString_Big_Hash_Pair_Pool<TZPSymbolBucket>;
    FSimpleNameIndex: TString_Big_Hash_Pair_Pool<TZPSymbolBucket>;
    FUnitSymbolIndex: TString_Big_Hash_Pair_Pool<TZPSymbolBucket>;
    FParentIndex: TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>;
    FKindIndex: TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>;
    FNextUnitID: Integer;
    FNextSymbolID: Integer;
    FLastBuildParser: TParsingEngine;
    function GetUnitCount: NativeInt;
    function GetSymbolCount: NativeInt;
    function GetOrCreateBucket(var AIndex: TString_Big_Hash_Pair_Pool<TZPSymbolBucket>;
      const AKey: string): TZPSymbolBucket;
    function GetOrCreateIntBucket(var AIndex: TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>;
      const AKey: Integer): TZPSymbolBucket;
    function GetUnitInfo(const AName: string; AKind: TZPSUnitKind;
      AParser: TParsingEngine; const AFileName: string): TZPSUnitInfo;
    function FindUnitOrStub(const AName: string): TZPSUnitInfo;
    function AddSymbol(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      const AName, ATypeName, ADeclText, ASignature, AValueText: string;
      AKind: TZPSymbolKind; ADecl: TObject;
      AVisibility: TClassMemberVisibility;
      AStartPos, AEndPos: Integer): TZPSymbolInfo;
    procedure BuildUnits(AParser: TParsingEngine; AUnitFiles: TStrings);
    procedure BuildUnitSymbols(AUnitInfo: TZPSUnitInfo);
    procedure BuildUses(AUnitInfo: TZPSUnitInfo);
    procedure AddUsesFrom(const AUnitInfo: TZPSUnitInfo; AIncludeList: TIncludeList);
    procedure AddConstList(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      AList: TConstDeclList);
    procedure AddVarList(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      AList: TVarDeclList; AKind: TZPSymbolKind);
    procedure AddTypeList(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      AList: TTypeList);
    procedure AddMethodList(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      AList: TMethodList);
    procedure AddTypeDecl(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TTypeDecl);
    procedure AddTypeChildren(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TTypeDecl);
    procedure AddClassMembers(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TTypeClassDecl);
    procedure AddRecordMembers(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TTypeRecordDecl);
    procedure AddEnumMembers(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TTypeEnumDecl);
    procedure AddMethodDecl(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TMethodDecl);
    procedure AddClassMethod(AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo;
      ADecl: TClassMethod);
    procedure DumpSymbol(ALines: TStrings; ASymbol: TZPSymbolInfo;
      AIndent: Integer; AIncludeSystem: Boolean);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure BuildFromParser(AParser: TParsingEngine; AUnitFiles: TStrings = nil);
    property Units: TBig_Object_List<TZPSUnitInfo> read FUnits;
    property Symbols: TBig_Object_List<TZPSymbolInfo> read FSymbols;
    property UnitCount: NativeInt read GetUnitCount;
    property SymbolCount: NativeInt read GetSymbolCount;
    property LastBuildParser: TParsingEngine read FLastBuildParser;
    function FindUnit(const AName: string): TZPSUnitInfo;
    function FindSymbol(const AFullName: string): TZPSymbolInfo;
    function FindSymbolInUnit(const AUnitName, ASymbolName: string): TZPSymbolInfo;
    function FindSymbolByName(const AName: string): TZPSymbolInfo;
    function FindSymbolByID(AID: Integer): TZPSymbolInfo;
    function FindUnitByID(AID: Integer): TZPSUnitInfo;
    function FindSymbols(const AFullName: string): TZPSymbolBucket;
    function SymbolsByName(const AName: string): TZPSymbolBucket;
    function SymbolsOfUnit(const AUnitName: string): TZPSymbolBucket;
    function SymbolsOfKind(AKind: TZPSymbolKind): TZPSymbolBucket;
    function ChildrenOf(ASymbol: TZPSymbolInfo): TZPSymbolBucket;
    function RootsOfUnit(const AUnitName: string): TBigList<TZPSymbolInfo>;
    procedure ForEachUnit(AProc: TZPSUnitProc);
    procedure ForEachSymbol(AProc: TZPSymbolProc);
    function Summary: string;
    procedure DumpTo(ALines: TStrings; AIncludeSystem: Boolean = False);
    class function InstanceCount: Integer;
  end;

function ZPSUnitKindName(AKind: TZPSUnitKind): string;
function ZPSymbolKindName(AKind: TZPSymbolKind): string;

implementation

var
  GDatabaseInstances: Integer = 0;
  GSymbolInstances: Integer = 0;
  GUnitInstances: Integer = 0;

function ZPSUnitKindName(AKind: TZPSUnitKind): string;
begin
  case AKind of
    ukMain: Result := 'main';
    ukUsed: Result := 'unit';
    ukSystem: Result := 'system';
    ukMissing: Result := 'missing';
  else
    Result := 'unknown';
  end;
end;

function ZPSymbolKindName(AKind: TZPSymbolKind): string;
begin
  case AKind of
    skConst: Result := 'const';
    skVar: Result := 'var';
    skType: Result := 'type';
    skClass: Result := 'class';
    skRecord: Result := 'record';
    skEnum: Result := 'enum';
    skEnumValue: Result := 'enum-value';
    skMethod: Result := 'method';
    skField: Result := 'field';
    skProperty: Result := 'property';
    skParameter: Result := 'parameter';
    skLocalVar: Result := 'local-var';
    skResult: Result := 'result';
  else
    Result := 'unknown';
  end;
end;

{ TZPSymbolBucket }

function TZPSymbolBucket.FirstSymbol: TZPSymbolInfo;
begin
  if Num > 0 then
      Result := Items[0]
  else
      Result := nil;
end;

function TZPSymbolBucket.LastSymbol: TZPSymbolInfo;
begin
  if Num > 0 then
      Result := Items[Num - 1]
  else
      Result := nil;
end;

{ TZPSymbolInfo }

constructor TZPSymbolInfo.Create(AID: Integer; const AName, AFullName: string;
  AKind: TZPSymbolKind; AUnitInfo: TZPSUnitInfo; AParent: TZPSymbolInfo);
begin
  inherited Create;
  Inc(GSymbolInstances);
  FID := AID;
  FName := AName;
  FFullName := AFullName;
  FKind := AKind;
  FUnitInfo := AUnitInfo;
  FParent := AParent;
  FDecl := nil;
  FTypeName := '';
  FBaseType := '';
  FDeclText := '';
  FSignature := '';
  FValueText := '';
  FVisibility := cmvPublic;
  FStartPos := -1;
  FEndPos := -1;
  FReturnType := '';
  FChildren := TBigList<TZPSymbolInfo>.Create;
end;

destructor TZPSymbolInfo.Destroy;
begin
  if FChildren <> nil then
    begin
      FChildren.Clear;
      DisposeObject(FChildren);
      FChildren := nil;
    end;
  Dec(GSymbolInstances);
  inherited Destroy;
end;

function TZPSymbolInfo.ChildCount: NativeInt;
begin
  Result := FChildren.Num;
end;

function TZPSymbolInfo.FindChild(const AName: string): TZPSymbolInfo;
var
  i: NativeInt;
  s: TZPSymbolInfo;
begin
  Result := nil;
  for i := 0 to FChildren.Num - 1 do
    begin
      s := FChildren[i];
      if SameText(s.Name, AName) then
        begin
          Result := s;
          Exit;
        end;
    end;
end;

class function TZPSymbolInfo.InstanceCount: Integer;
begin
  Result := GSymbolInstances;
end;

{ TZPSUnitInfo }

constructor TZPSUnitInfo.Create(AID: Integer; const AName: string;
  AKind: TZPSUnitKind; AParser: TParsingEngine; const AFileName: string);
begin
  inherited Create;
  Inc(GUnitInstances);
  FID := AID;
  FName := AName;
  FFileName := AFileName;
  FKind := AKind;
  FParser := AParser;
  FSymbols := TBigList<TZPSymbolInfo>.Create;
  FRoots := TBigList<TZPSymbolInfo>.Create;
  FUses := TBigList<TZPSUnitInfo>.Create;
  FUsedBy := TBigList<TZPSUnitInfo>.Create;
end;

destructor TZPSUnitInfo.Destroy;
begin
  if FSymbols <> nil then
    begin
      FSymbols.Clear;
      DisposeObject(FSymbols);
      FSymbols := nil;
    end;
  if FRoots <> nil then
    begin
      FRoots.Clear;
      DisposeObject(FRoots);
      FRoots := nil;
    end;
  if FUses <> nil then
    begin
      FUses.Clear;
      DisposeObject(FUses);
      FUses := nil;
    end;
  if FUsedBy <> nil then
    begin
      FUsedBy.Clear;
      DisposeObject(FUsedBy);
      FUsedBy := nil;
    end;
  Dec(GUnitInstances);
  inherited Destroy;
end;

function TZPSUnitInfo.SymbolCount: NativeInt;
begin
  Result := FSymbols.Num;
end;

function TZPSUnitInfo.HasUse(AUnitInfo: TZPSUnitInfo): Boolean;
var
  i: NativeInt;
begin
  Result := False;
  if AUnitInfo = nil then
      Exit;
  for i := 0 to FUses.Num - 1 do
    if FUses[i] = AUnitInfo then
      begin
        Result := True;
        Exit;
      end;
end;

class function TZPSUnitInfo.InstanceCount: Integer;
begin
  Result := GUnitInstances;
end;

{ TZPSymbolDatabase }

constructor TZPSymbolDatabase.Create;
begin
  inherited Create;
  Inc(GDatabaseInstances);
  FUnits := TBig_Object_List<TZPSUnitInfo>.Create(True);
  FSymbols := TBig_Object_List<TZPSymbolInfo>.Create(True);
  FBuckets := TBig_Object_List<TZPSymbolBucket>.Create(True);
  FUnitByName := TString_Big_Hash_Pair_Pool<TZPSUnitInfo>.Create(256);
  FUnitByID := TBig_Hash_Pair_Pool<Integer, TZPSUnitInfo>.Create(256);
  FSymbolByID := TBig_Hash_Pair_Pool<Integer, TZPSymbolInfo>.Create(1024);
  FFullNameIndex := TString_Big_Hash_Pair_Pool<TZPSymbolBucket>.Create(1024);
  FSimpleNameIndex := TString_Big_Hash_Pair_Pool<TZPSymbolBucket>.Create(1024);
  FUnitSymbolIndex := TString_Big_Hash_Pair_Pool<TZPSymbolBucket>.Create(256);
  FParentIndex := TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>.Create(1024);
  FKindIndex := TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>.Create(32);
  FNextUnitID := 1;
  FNextSymbolID := 1;
  FLastBuildParser := nil;
end;

destructor TZPSymbolDatabase.Destroy;
begin
  Clear;
  if FFullNameIndex <> nil then begin DisposeObject(FFullNameIndex); FFullNameIndex := nil; end;
  if FSimpleNameIndex <> nil then begin DisposeObject(FSimpleNameIndex); FSimpleNameIndex := nil; end;
  if FUnitSymbolIndex <> nil then begin DisposeObject(FUnitSymbolIndex); FUnitSymbolIndex := nil; end;
  if FParentIndex <> nil then begin DisposeObject(FParentIndex); FParentIndex := nil; end;
  if FKindIndex <> nil then begin DisposeObject(FKindIndex); FKindIndex := nil; end;
  if FSymbolByID <> nil then begin DisposeObject(FSymbolByID); FSymbolByID := nil; end;
  if FUnitByID <> nil then begin DisposeObject(FUnitByID); FUnitByID := nil; end;
  if FUnitByName <> nil then begin DisposeObject(FUnitByName); FUnitByName := nil; end;
  if FBuckets <> nil then begin DisposeObject(FBuckets); FBuckets := nil; end;
  if FSymbols <> nil then begin DisposeObject(FSymbols); FSymbols := nil; end;
  if FUnits <> nil then begin DisposeObject(FUnits); FUnits := nil; end;
  Dec(GDatabaseInstances);
  inherited Destroy;
end;

procedure TZPSymbolDatabase.Clear;
begin
  FLastBuildParser := nil;
  if FFullNameIndex <> nil then FFullNameIndex.Clear;
  if FSimpleNameIndex <> nil then FSimpleNameIndex.Clear;
  if FUnitSymbolIndex <> nil then FUnitSymbolIndex.Clear;
  if FParentIndex <> nil then FParentIndex.Clear;
  if FKindIndex <> nil then FKindIndex.Clear;
  if FSymbolByID <> nil then FSymbolByID.Clear;
  if FUnitByID <> nil then FUnitByID.Clear;
  if FUnitByName <> nil then FUnitByName.Clear;
  if FBuckets <> nil then FBuckets.Clear;
  if FSymbols <> nil then FSymbols.Clear;
  if FUnits <> nil then FUnits.Clear;
  FNextUnitID := 1;
  FNextSymbolID := 1;
end;

function TZPSymbolDatabase.GetUnitCount: NativeInt;
begin
  Result := FUnits.Num;
end;

function TZPSymbolDatabase.GetSymbolCount: NativeInt;
begin
  Result := FSymbols.Num;
end;

function TZPSymbolDatabase.GetOrCreateBucket(
  var AIndex: TString_Big_Hash_Pair_Pool<TZPSymbolBucket>;
  const AKey: string): TZPSymbolBucket;
begin
  Result := AIndex[AKey];
  if Result = nil then
    begin
      Result := TZPSymbolBucket.Create;
      FBuckets.Add(Result);
      AIndex.Add(AKey, Result, False);
    end;
end;

function TZPSymbolDatabase.GetOrCreateIntBucket(
  var AIndex: TBig_Hash_Pair_Pool<Integer, TZPSymbolBucket>;
  const AKey: Integer): TZPSymbolBucket;
begin
  Result := AIndex[AKey];
  if Result = nil then
    begin
      Result := TZPSymbolBucket.Create;
      FBuckets.Add(Result);
      AIndex.Add(AKey, Result, False);
    end;
end;

function TZPSymbolDatabase.GetUnitInfo(const AName: string;
  AKind: TZPSUnitKind; AParser: TParsingEngine;
  const AFileName: string): TZPSUnitInfo;
begin
  Result := FUnitByName[AName];
  if Result <> nil then
    begin
      if (Result.Kind = ukMissing) and (AKind <> ukMissing) then
          Result.Kind := AKind;
      if (Result.Parser = nil) and (AParser <> nil) then
          Result.Parser := AParser;
      if (Result.FileName = '') and (AFileName <> '') then
          Result.FileName := AFileName;
      Exit;
    end;
  Result := TZPSUnitInfo.Create(FNextUnitID, AName, AKind, AParser, AFileName);
  Inc(FNextUnitID);
  FUnits.Add(Result);
  FUnitByName.Add(AName, Result, False);
  FUnitByID.Add(Result.ID, Result, True);
end;

function TZPSymbolDatabase.FindUnitOrStub(const AName: string): TZPSUnitInfo;
begin
  Result := FUnitByName[AName];
  if Result = nil then
      Result := GetUnitInfo(AName, ukMissing, nil, '');
end;

function TZPSymbolDatabase.AddSymbol(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; const AName, ATypeName, ADeclText, ASignature,
  AValueText: string; AKind: TZPSymbolKind; ADecl: TObject;
  AVisibility: TClassMemberVisibility; AStartPos, AEndPos: Integer): TZPSymbolInfo;
var
  fullName: string;
  b: TZPSymbolBucket;
begin
  Result := nil;
  if (AUnitInfo = nil) or (AName = '') then
      Exit;
  if AParent <> nil then
      fullName := AParent.FullName + '.' + AName
  else
      fullName := AUnitInfo.Name + '.' + AName;

  Result := TZPSymbolInfo.Create(FNextSymbolID, AName, fullName, AKind,
    AUnitInfo, AParent);
  Inc(FNextSymbolID);
  Result.TypeName := ATypeName;
  Result.DeclText := ADeclText;
  Result.Signature := ASignature;
  Result.ValueText := AValueText;
  Result.Visibility := AVisibility;
  Result.StartPos := AStartPos;
  Result.EndPos := AEndPos;
  Result.Decl := ADecl;

  FSymbols.Add(Result);
  AUnitInfo.Symbols.Add(Result);
  if AParent = nil then
      AUnitInfo.Roots.Add(Result)
  else
      AParent.Children.Add(Result);

  FSymbolByID.Add(Result.ID, Result, True);
  b := GetOrCreateBucket(FFullNameIndex, fullName);
  b.Add(Result);
  b := GetOrCreateBucket(FSimpleNameIndex, AName);
  b.Add(Result);
  b := GetOrCreateBucket(FUnitSymbolIndex, AUnitInfo.Name);
  b.Add(Result);
  if AParent = nil then
      b := GetOrCreateIntBucket(FParentIndex, 0)
  else
      b := GetOrCreateIntBucket(FParentIndex, AParent.ID);
  b.Add(Result);
  b := GetOrCreateIntBucket(FKindIndex, Ord(AKind));
  b.Add(Result);
end;

procedure TZPSymbolDatabase.BuildUnits(AParser: TParsingEngine;
  AUnitFiles: TStrings);
var
  i: Integer;
  pe: TParsingEngine;
  mainName: string;

  function FileForUnit(const AName: string): string;
  begin
    if AUnitFiles <> nil then
        Result := AUnitFiles.Values[AName]
    else
        Result := '';
  end;

  procedure AddParserUnit(AP: TParsingEngine; AKind: TZPSUnitKind);
  var
    name, fileName: string;
  begin
    if AP = nil then
        Exit;
    name := '';
    if AP.CodeStruct <> nil then
        name := AP.CodeStruct.Name.Text;
    if (name = '') and (AKind = ukMain) then
        name := '$main';
    if name = '' then
        name := '$unit';
    fileName := FileForUnit(name);
    GetUnitInfo(name, AKind, AP, fileName);
  end;

begin
  mainName := '';
  if AParser.CodeStruct <> nil then
      mainName := AParser.CodeStruct.Name.Text;
  if mainName = '' then
      mainName := '$main';
  GetUnitInfo(mainName, ukMain, AParser, FileForUnit(mainName));

  if AParser.SysUnitRef <> nil then
      AddParserUnit(AParser.SysUnitRef, ukSystem);

  if AParser.LoadedUnits <> nil then
    for i := 0 to AParser.LoadedUnits.Count - 1 do
      begin
        pe := TParsingEngine(AParser.LoadedUnits[i]);
        AddParserUnit(pe, ukUsed);
      end;
end;

procedure TZPSymbolDatabase.BuildFromParser(AParser: TParsingEngine;
  AUnitFiles: TStrings);
var
  i: NativeInt;
begin
  Clear;
  if AParser = nil then
      Exit;
  FLastBuildParser := AParser;
  BuildUnits(AParser, AUnitFiles);
  for i := 0 to FUnits.Num - 1 do
      BuildUnitSymbols(FUnits[i]);
  for i := 0 to FUnits.Num - 1 do
      BuildUses(FUnits[i]);
end;

procedure TZPSymbolDatabase.BuildUnitSymbols(AUnitInfo: TZPSUnitInfo);
var
  cs: TCodeStruct;
begin
  if (AUnitInfo = nil) or (AUnitInfo.Parser = nil) then
      Exit;
  cs := AUnitInfo.Parser.CodeStruct;
  if cs = nil then
      Exit;
  if cs.Header <> nil then
    begin
      AddConstList(AUnitInfo, nil, cs.Header.ConstContainer.ConstList);
      AddVarList(AUnitInfo, nil, cs.Header.VarContainer.VarList, skVar);
      AddTypeList(AUnitInfo, nil, cs.Header.TypeContainer.TypeList);
      AddMethodList(AUnitInfo, nil, cs.Header.MethodContainder.MethodList);
    end;
  if cs.Imp <> nil then
    begin
      AddConstList(AUnitInfo, nil, cs.Imp.ConstContainer.ConstList);
      AddVarList(AUnitInfo, nil, cs.Imp.VarContainer.VarList, skVar);
      AddTypeList(AUnitInfo, nil, cs.Imp.TypeContainer.TypeList);
      AddMethodList(AUnitInfo, nil, cs.Imp.MethodContainder.MethodList);
    end;
end;

procedure TZPSymbolDatabase.BuildUses(AUnitInfo: TZPSUnitInfo);
var
  cs: TCodeStruct;
begin
  if (AUnitInfo = nil) or (AUnitInfo.Parser = nil) then
      Exit;
  cs := AUnitInfo.Parser.CodeStruct;
  if cs = nil then
      Exit;
  if cs.Header <> nil then
      AddUsesFrom(AUnitInfo, cs.Header.IncludeContainer.IncludeList);
  if cs.Imp <> nil then
      AddUsesFrom(AUnitInfo, cs.Imp.IncludeContainer.IncludeList);
end;

procedure TZPSymbolDatabase.AddUsesFrom(const AUnitInfo: TZPSUnitInfo;
  AIncludeList: TIncludeList);
var
  i: Integer;
  pe: TParsingEngine;
  target: TZPSUnitInfo;
  targetName: string;
begin
  if (AUnitInfo = nil) or (AIncludeList = nil) then
      Exit;
  for i := 0 to AIncludeList.Count - 1 do
    begin
      pe := AIncludeList[i];
      if (pe = nil) or (pe = AUnitInfo.Parser) then
          Continue;
      targetName := '';
      if pe.CodeStruct <> nil then
          targetName := pe.CodeStruct.Name.Text;
      if targetName = '' then
          targetName := '$unit';
      target := FindUnitOrStub(targetName);
      if (target <> nil) and (target <> AUnitInfo) and
        (not AUnitInfo.HasUse(target)) then
        begin
          AUnitInfo.UsesUnits.Add(target);
          target.UsedBy.Add(AUnitInfo);
        end;
    end;
end;

procedure TZPSymbolDatabase.AddConstList(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; AList: TConstDeclList);
var
  names: TStringList;
  i: Integer;
  d: TConstDecl;
begin
  if (AList = nil) or (AList.FList = nil) then
      Exit;
  names := TStringList.Create;
  try
    AList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        d := TConstDecl(AList.FList[names[i]]);
        if d = nil then
            Continue;
        AddSymbol(AUnitInfo, AParent, d.Name.Text, d.TypeDecl.Text,
          d.Name.Text + ' = ' + d.ValueTextDecl.Text, '', d.ValueTextDecl.Text,
          skConst, d, cmvPublic, d.bPos, d.ePos);
      end;
  finally
    DisposeObject(names);
  end;
end;

procedure TZPSymbolDatabase.AddVarList(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; AList: TVarDeclList; AKind: TZPSymbolKind);
var
  names: TStringList;
  i: Integer;
  d: TVarDecl;
begin
  if (AList = nil) or (AList.FList = nil) then
      Exit;
  names := TStringList.Create;
  try
    AList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        d := TVarDecl(AList.FList[names[i]]);
        if d = nil then
            Continue;
        AddSymbol(AUnitInfo, AParent, d.Name.Text, d.TypeDecl.Text,
          d.Name.Text + ': ' + d.TypeDecl.Text, '', d.InitValueDecl.Text,
          AKind, d, cmvPublic, d.bPos, d.ePos);
      end;
  finally
    DisposeObject(names);
  end;
end;

procedure TZPSymbolDatabase.AddTypeList(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; AList: TTypeList);
var
  names: TStringList;
  i: Integer;
  d: TTypeDecl;
begin
  if (AList = nil) or (AList.FList = nil) then
      Exit;
  names := TStringList.Create;
  try
    AList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        d := TTypeDecl(AList.FList[names[i]]);
        if d <> nil then
            AddTypeDecl(AUnitInfo, AParent, d);
      end;
  finally
    DisposeObject(names);
  end;
  if AList.FInternalList <> nil then
    for i := 0 to AList.FInternalList.Count - 1 do
      begin
        d := TTypeDecl(AList.FInternalList[i]);
        if (d <> nil) and (d.Name <> '') then
            AddTypeDecl(AUnitInfo, AParent, d);
      end;
end;

procedure TZPSymbolDatabase.AddMethodList(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; AList: TMethodList);
var
  names: TStringList;
  i: Integer;
  d: TMethodDecl;
begin
  if (AList = nil) or (AList.FList = nil) then
      Exit;
  names := TStringList.Create;
  try
    AList.FList.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        d := TMethodDecl(AList.FList[names[i]]);
        if d <> nil then
            AddMethodDecl(AUnitInfo, AParent, d);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TypeDisplayName(ADecl: TTypeDecl): string;
begin
  Result := '';
  if ADecl = nil then
      Exit;
  if ADecl is TTypeClassDecl then
      Result := ADecl.Name.Text
  else if ADecl is TTypeRecordDecl then
      Result := ADecl.Name.Text
  else if ADecl is TTypeEnumDecl then
      Result := ADecl.Name.Text
  else if ADecl is TTypeLinkDecl then
      Result := TTypeLinkDecl(ADecl).LinkDecl.Text
  else if ADecl is TTypeArrayDecl then
      Result := 'array of ' + TTypeArrayDecl(ADecl).ElementDecl.Text
  else if ADecl is TTypeSetDecl then
      Result := 'set of ' + TTypeSetDecl(ADecl).ElementDecl.Text
  else if ADecl is TTypeSubRangeDecl then
      Result := IntToStr(TTypeSubRangeDecl(ADecl).LowValue) + '..' +
        IntToStr(TTypeSubRangeDecl(ADecl).HighValue)
  else
      Result := ADecl.DeclText.Text;
  if Result = '' then
      Result := ADecl.Name.Text;
end;

function TypeKindOf(ADecl: TTypeDecl): TZPSymbolKind;
begin
  if ADecl is TTypeClassDecl then
      Result := skClass
  else if ADecl is TTypeRecordDecl then
      Result := skRecord
  else if ADecl is TTypeEnumDecl then
      Result := skEnum
  else
      Result := skType;
end;

procedure TZPSymbolDatabase.AddTypeDecl(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TTypeDecl);
var
  s: TZPSymbolInfo;
begin
  if (ADecl = nil) or (ADecl.Name = '') then
      Exit;
  s := AddSymbol(AUnitInfo, AParent, ADecl.Name.Text, TypeDisplayName(ADecl),
    ADecl.DeclText.Text, '', '', TypeKindOf(ADecl), ADecl, cmvPublic,
    ADecl.bPos, ADecl.ePos);
  if s <> nil then
      AddTypeChildren(AUnitInfo, s, ADecl);
end;

procedure TZPSymbolDatabase.AddTypeChildren(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TTypeDecl);
begin
  if ADecl is TTypeClassDecl then
      AddClassMembers(AUnitInfo, AParent, TTypeClassDecl(ADecl))
  else if ADecl is TTypeRecordDecl then
      AddRecordMembers(AUnitInfo, AParent, TTypeRecordDecl(ADecl))
  else if ADecl is TTypeEnumDecl then
      AddEnumMembers(AUnitInfo, AParent, TTypeEnumDecl(ADecl));
end;

procedure TZPSymbolDatabase.AddClassMembers(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TTypeClassDecl);
var
  i: Integer;
  m: TClassMember;
  s: TZPSymbolInfo;
begin
  if (ADecl = nil) or (ADecl.Overloads = nil) then
      Exit;
  if ADecl.InheritedDecl <> nil then
      AParent.BaseType := ADecl.InheritedDecl.Name.Text;
  for i := 0 to ADecl.Overloads.Count - 1 do
    begin
      m := TClassMember(ADecl.Overloads[i]);
      if m = nil then
          Continue;
      if m is TClassMethod then
          AddClassMethod(AUnitInfo, AParent, TClassMethod(m))
      else if m is TClassMemberField then
        begin
          s := AddSymbol(AUnitInfo, AParent, m.Name.Text,
            TClassMemberField(m).TypeDecl.Text,
            TClassMemberField(m).TypeDecl.Text, '', '',
            skField, m, m.Visibility, m.bPos, m.ePos);
          if (s <> nil) and (TClassMemberField(m).IsClassVar) then
              s.Signature := 'class-var';
        end
      else if m is TClassMemberProperty then
        begin
          s := AddSymbol(AUnitInfo, AParent, m.Name.Text,
            TClassMemberProperty(m).TypeDecl.Text,
            TClassMemberProperty(m).TypeDecl.Text, '', '',
            skProperty, m, m.Visibility, m.bPos, m.ePos);
          if s <> nil then
            begin
              if TClassMemberProperty(m).IsClassProperty then
                  s.Signature := 'class-property';
              if TClassMemberProperty(m).ReadDecl <> '' then
                  s.ValueText := 'read ' + TClassMemberProperty(m).ReadDecl.Text;
              if TClassMemberProperty(m).WriteDecl <> '' then
                  s.ValueText := s.ValueText + ' write ' +
                    TClassMemberProperty(m).WriteDecl.Text;
            end;
        end;
    end;
  if (ADecl.DefaultProperty <> nil) and
    (AParent.FindChild(ADecl.DefaultProperty.Name.Text) = nil) then
      AddSymbol(AUnitInfo, AParent, ADecl.DefaultProperty.Name.Text,
        ADecl.DefaultProperty.TypeDecl.Text,
        ADecl.DefaultProperty.TypeDecl.Text, 'default', '',
        skProperty, ADecl.DefaultProperty, ADecl.DefaultProperty.Visibility,
        ADecl.DefaultProperty.bPos, ADecl.DefaultProperty.ePos);
end;

procedure TZPSymbolDatabase.AddRecordMembers(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TTypeRecordDecl);
var
  names: TStringList;
  i: Integer;
  m: TClassMethod;
begin
  if ADecl = nil then
      Exit;
  AddVarList(AUnitInfo, AParent, ADecl.VarList.VarList, skField);
  if ADecl.Methods = nil then
      Exit;
  names := TStringList.Create;
  try
    ADecl.Methods.GetNameList(names);
    for i := 0 to names.Count - 1 do
      begin
        m := TClassMethod(ADecl.Methods[names[i]]);
        if m <> nil then
            AddClassMethod(AUnitInfo, AParent, m);
      end;
  finally
    DisposeObject(names);
  end;
end;

procedure TZPSymbolDatabase.AddEnumMembers(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TTypeEnumDecl);
var
  i: Integer;
  valueText: string;
begin
  if ADecl = nil then
      Exit;
  for i := 0 to Length(ADecl.Values) - 1 do
    begin
      if i <= High(ADecl.Names) then
        begin
          valueText := IntToStr(ADecl.Values[i]);
          AddSymbol(AUnitInfo, AParent, ADecl.Names[i].Text, '',
            ADecl.Names[i].Text + ' = ' + valueText, '', valueText,
            skEnumValue, nil, cmvPublic, -1, -1);
        end;
    end;
end;

function BuildSignature(const AName: string; AVars: TVarDeclList): string;
var
  names: TStringList;
  i: Integer;
  d: TVarDecl;
begin
  Result := AName + '(';
  if (AVars <> nil) and (AVars.FList <> nil) then
    begin
      names := TStringList.Create;
      try
        AVars.FList.GetNameList(names);
        for i := 0 to names.Count - 1 do
          begin
            d := TVarDecl(AVars.FList[names[i]]);
            if d = nil then
                Continue;
            if Result <> AName + '(' then
                Result := Result + ';';
            Result := Result + d.Name.Text + ':' + d.TypeDecl.Text;
          end;
      finally
        DisposeObject(names);
      end;
    end;
  Result := Result + ')';
end;

procedure TZPSymbolDatabase.AddMethodDecl(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TMethodDecl);
var
  s: TZPSymbolInfo;
  returnType: string;
begin
  if (ADecl = nil) or (ADecl.Name = '') then
      Exit;
  returnType := '';
  if ADecl.ReturnDecl <> nil then
      returnType := ADecl.ReturnDecl.TypeDecl.Text;
  // BuildSignature already returns "Name(params)" - do not prefix the name again.
  s := AddSymbol(AUnitInfo, AParent, ADecl.Name.Text, returnType,
    BuildSignature(ADecl.Name.Text, ADecl.ParamList.VarList),
    BuildSignature(ADecl.Name.Text, ADecl.ParamList.VarList), '',
    skMethod, ADecl, cmvPublic, -1, -1);
  if s <> nil then
      s.ReturnType := returnType;
  if ADecl.ReturnDecl <> nil then
      AddSymbol(AUnitInfo, s, 'Result', ADecl.ReturnDecl.TypeDecl.Text,
        'Result: ' + ADecl.ReturnDecl.TypeDecl.Text, '', '',
        skResult, ADecl.ReturnDecl, cmvPublic, ADecl.ReturnDecl.bPos,
        ADecl.ReturnDecl.ePos);
  AddVarList(AUnitInfo, s, ADecl.ParamList.VarList, skParameter);
  AddVarList(AUnitInfo, s, ADecl.LocalVarList.VarList, skLocalVar);
  AddConstList(AUnitInfo, s, ADecl.ConstContainer.ConstList);
  AddTypeList(AUnitInfo, s, ADecl.TypeContainer.TypeList);
  AddMethodList(AUnitInfo, s, ADecl.MethodContainder.MethodList);
end;

procedure TZPSymbolDatabase.AddClassMethod(AUnitInfo: TZPSUnitInfo;
  AParent: TZPSymbolInfo; ADecl: TClassMethod);
var
  s: TZPSymbolInfo;
  returnType: string;
  vis: TClassMemberVisibility;
begin
  if (ADecl = nil) or (ADecl.Name = '') then
      Exit;
  returnType := '';
  if ADecl.ReturnDecl <> nil then
      returnType := ADecl.ReturnDecl.TypeDecl.Text;
  vis := ADecl.Visibility;
  // BuildSignature already returns "Name(params)" - do not prefix the name again.
  s := AddSymbol(AUnitInfo, AParent, ADecl.Name.Text, returnType,
    BuildSignature(ADecl.Name.Text, ADecl.ParamList.VarList),
    BuildSignature(ADecl.Name.Text, ADecl.ParamList.VarList), '',
    skMethod, ADecl, vis, -1, -1);
  if s <> nil then
    begin
      s.ReturnType := returnType;
      if cmtClass in ADecl.ClassMethodTypes then
          s.Signature := s.Signature + ' class';
    end;
  if ADecl.ReturnDecl <> nil then
      AddSymbol(AUnitInfo, s, 'Result', ADecl.ReturnDecl.TypeDecl.Text,
        'Result: ' + ADecl.ReturnDecl.TypeDecl.Text, '', '',
        skResult, ADecl.ReturnDecl, cmvPublic, ADecl.ReturnDecl.bPos,
        ADecl.ReturnDecl.ePos);
  AddVarList(AUnitInfo, s, ADecl.ParamList.VarList, skParameter);
  AddVarList(AUnitInfo, s, ADecl.LocalVarList.VarList, skLocalVar);
  AddConstList(AUnitInfo, s, ADecl.ConstContainer.ConstList);
  AddTypeList(AUnitInfo, s, ADecl.TypeContainer.TypeList);
  AddMethodList(AUnitInfo, s, ADecl.MethodContainder.MethodList);
end;

function TZPSymbolDatabase.FindUnit(const AName: string): TZPSUnitInfo;
begin
  Result := FUnitByName[AName];
end;

function TZPSymbolDatabase.FindSymbol(const AFullName: string): TZPSymbolInfo;
var
  b: TZPSymbolBucket;
begin
  b := FFullNameIndex[AFullName];
  if b = nil then
      Result := nil
  else
      Result := b.LastSymbol;
end;

function TZPSymbolDatabase.FindSymbolInUnit(const AUnitName,
  ASymbolName: string): TZPSymbolInfo;
begin
  Result := FindSymbol(AUnitName + '.' + ASymbolName);
end;

function TZPSymbolDatabase.FindSymbolByName(const AName: string): TZPSymbolInfo;
var
  b: TZPSymbolBucket;
begin
  b := FSimpleNameIndex[AName];
  if b = nil then
      Result := nil
  else
      Result := b.LastSymbol;
end;

function TZPSymbolDatabase.FindSymbolByID(AID: Integer): TZPSymbolInfo;
begin
  Result := FSymbolByID[AID];
end;

function TZPSymbolDatabase.FindUnitByID(AID: Integer): TZPSUnitInfo;
begin
  Result := FUnitByID[AID];
end;

function TZPSymbolDatabase.FindSymbols(const AFullName: string): TZPSymbolBucket;
begin
  Result := FFullNameIndex[AFullName];
end;

function TZPSymbolDatabase.SymbolsByName(const AName: string): TZPSymbolBucket;
begin
  Result := FSimpleNameIndex[AName];
end;

function TZPSymbolDatabase.SymbolsOfUnit(const AUnitName: string): TZPSymbolBucket;
begin
  Result := FUnitSymbolIndex[AUnitName];
end;

function TZPSymbolDatabase.SymbolsOfKind(AKind: TZPSymbolKind): TZPSymbolBucket;
begin
  Result := FKindIndex[Ord(AKind)];
end;

function TZPSymbolDatabase.ChildrenOf(ASymbol: TZPSymbolInfo): TZPSymbolBucket;
begin
  if ASymbol = nil then
      Result := nil
  else
      Result := FParentIndex[ASymbol.ID];
end;

function TZPSymbolDatabase.RootsOfUnit(const AUnitName: string): TBigList<TZPSymbolInfo>;
var
  u: TZPSUnitInfo;
begin
  Result := nil;
  u := FUnitByName[AUnitName];
  if u <> nil then
      Result := u.Roots;
end;

procedure TZPSymbolDatabase.ForEachUnit(AProc: TZPSUnitProc);
var
  i: NativeInt;
begin
  if not Assigned(AProc) then
      Exit;
  for i := 0 to FUnits.Num - 1 do
      AProc(FUnits[i]);
end;

procedure TZPSymbolDatabase.ForEachSymbol(AProc: TZPSymbolProc);
var
  i: NativeInt;
begin
  if not Assigned(AProc) then
      Exit;
  for i := 0 to FSymbols.Num - 1 do
      AProc(FSymbols[i]);
end;

function TZPSymbolDatabase.Summary: string;
begin
  Result := Format('units=%d symbols=%d', [FUnits.Num, FSymbols.Num]);
end;

procedure TZPSymbolDatabase.DumpSymbol(ALines: TStrings;
  ASymbol: TZPSymbolInfo; AIndent: Integer; AIncludeSystem: Boolean);
var
  i: NativeInt;
  prefix: string;
begin
  if ASymbol = nil then
      Exit;
  prefix := StringOfChar(' ', AIndent * 2);
  ALines.Add(prefix + ZPSymbolKindName(ASymbol.Kind) + ' ' +
    ASymbol.FullName + ' : ' + ASymbol.TypeName);
  for i := 0 to ASymbol.Children.Num - 1 do
      DumpSymbol(ALines, ASymbol.Children[i], AIndent + 1, AIncludeSystem);
end;

procedure TZPSymbolDatabase.DumpTo(ALines: TStrings;
  AIncludeSystem: Boolean);
var
  i, j: NativeInt;
  u: TZPSUnitInfo;
begin
  if ALines = nil then
      Exit;
  ALines.BeginUpdate;
  try
    for i := 0 to FUnits.Num - 1 do
      begin
        u := FUnits[i];
        if (not AIncludeSystem) and (u.Kind = ukSystem) then
            Continue;
        ALines.Add(Format('UNIT %s %s file=%s uses=%d',
          [ZPSUnitKindName(u.Kind), u.Name, u.FileName, u.UsesUnits.Num]));
        for j := 0 to u.Roots.Num - 1 do
            DumpSymbol(ALines, u.Roots[j], 1, AIncludeSystem);
      end;
  finally
    ALines.EndUpdate;
  end;
end;

class function TZPSymbolDatabase.InstanceCount: Integer;
begin
  Result := GDatabaseInstances;
end;

end.
