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
  Unit: Z.PascalScript.Native
  Layer: host ABI and registry metadata
  Purpose: defines the narrow value record and class/method descriptors that
           generated wrappers and the interpreter share.
  Invariants:
    - TZPSValue is a tagged union; Kind selects the valid payload field.
    - Host method metadata is immutable after registration.
    - Names are matched case-insensitively by the registry.
  Platform: Delphi and FPC; this unit has no OS-specific code.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Native;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Variants, Z.Core, Z.ListEngine;

type
  { Tagged native value used at the script/host boundary.
    Only the field selected by Kind is meaningful; constructors below always
    start from ZPSVoid so unused payload fields stay deterministic. }
  TZPSValueKind = (zvVoid, zvInteger, zvFloat, zvBoolean, zvString, zvObject, zvVariant);

  TZPSValue = record
    Kind: TZPSValueKind;
    IntValue: Int64;
    FloatValue: Double;
    BoolValue: Boolean;
    StrValue: string;
    ObjValue: TObject;
    VariantValue: Variant;
  end;

  TZPSArgs = array of TZPSValue;

  TZPSHostCall = function(AInstance: TObject; const AArgs: TZPSArgs): TZPSValue of object;

  { Immutable metadata for one registered method. ParamKinds drives both
    overload selection and strict argument marshalling. }
  TZPSHostMethodInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    ParamNames: array of string;
    ParamKinds: array of TZPSValueKind;
    ReturnKind: TZPSValueKind;
    IsConstructor: Boolean;
    IsClassMethod: Boolean;
    IsStatic: Boolean;
    Handler: TZPSHostCall;
    constructor Create(const AName: string);
    procedure SetParams(const ANames: array of string; const AKinds: array of TZPSValueKind);
    function ParamCount: Integer;
  end;

  TZPSHostPropertyInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    ValueKind: TZPSValueKind;
    IsIndexed: Boolean;
    IsDefault: Boolean;
    Getter: TZPSHostCall;
    Setter: TZPSHostCall;
    constructor Create(const AName: string);
  end;

  { A host class plus its methods/properties. Derived classes keep the host
    RTTI class pointer so wrappers can construct real instances. }
  TZPSHostClassInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    BaseName: string;
    HostClass: TClass;
    Methods: TCore_ListForObj;
    Properties: TCore_ListForObj;
    constructor Create(const AName, ABaseName: string; AHostClass: TClass);
    destructor Destroy; override;
    function AddMethod(const AName: string; const AParamNames: array of string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall; AIsConstructor: Boolean = False;
      AIsClassMethod: Boolean = False; AIsStatic: Boolean = False): TZPSHostMethodInfo;
    function AddMethodSimple(const AName: string; const AParamKinds: array of TZPSValueKind;
      AReturnKind: TZPSValueKind; AHandler: TZPSHostCall;
      AIsConstructor: Boolean = False; AIsClassMethod: Boolean = False;
      AIsStatic: Boolean = False): TZPSHostMethodInfo;
    function AddProperty(const AName: string; AValueKind: TZPSValueKind;
      AIsIndexed: Boolean; AGetter, ASetter: TZPSHostCall): TZPSHostPropertyInfo;
    function FindMethod(const AName: string; AArgCount: Integer): TZPSHostMethodInfo;
    function FindProperty(const AName: string): TZPSHostPropertyInfo;
  end;

  { Global value exported by a generated unit. Constants and enum members are
    registered as read-only snapshots; variables can be refreshed by the host. }
  TZPSHostGlobalInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    Value: Variant;
    IsConstant: Boolean;
    constructor Create(const AName: string; const AValue: Variant; AIsConstant: Boolean);
  end;

  { One enum member exported through the shim layer. Members are also mirrored
    as read-only globals so runtime identifier lookup never needs the original
    unit's const/enum tables. }
  TZPSHostEnumMemberInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    Value: Int64;
    constructor Create(const AName: string; AValue: Int64);
  end;

  { A named enum type exported by a generated unit. The parser materializes
    this metadata as a host type declaration, which gives scripts enum-typed
    variables without reading the source unit. }
  TZPSHostEnumInfo = class(TCore_Object_Intermediate)
  public
    Name: string;
    Members: TCore_ListForObj;
    constructor Create(const AName: string);
    destructor Destroy; override;
    function AddMember(const AName: string; AValue: Int64): TZPSHostEnumMemberInfo;
    function FindMember(const AName: string): TZPSHostEnumMemberInfo;
  end;

  TZPSHostRegistry = class(TCore_Object_Intermediate)
  public
    { When True, script symbol resolution is restricted to this registry and
      script-local declarations. Generated import units set this flag so a
      `uses` clause can never expose the original unit's consts, enums or
      types behind the shim's back. }
    HostOnlySymbols: Boolean;
    Classes: TCore_ListForObj;
    Functions: TCore_ListForObj;
    Globals: TCore_ListForObj;
    Enums: TCore_ListForObj;
    constructor Create;
    destructor Destroy; override;
    function AddClass(const AName, ABaseName: string; AHostClass: TClass): TZPSHostClassInfo;
    procedure AddClassInfo(AInfo: TZPSHostClassInfo);
    function FindClass(const AName: string): TZPSHostClassInfo;
    function AddFunction(const AName: string; const AParamNames: array of string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall): TZPSHostMethodInfo;
    function AddFunctionSimple(const AName: string;
      const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
      AHandler: TZPSHostCall): TZPSHostMethodInfo;
    function FindFunction(const AName: string; AArgCount: Integer): TZPSHostMethodInfo;
    function AddGlobal(const AName: string; const AValue: Variant;
      AIsConstant: Boolean = True): TZPSHostGlobalInfo;
    function FindGlobal(const AName: string): TZPSHostGlobalInfo;
    function AddEnum(const AName: string): TZPSHostEnumInfo;
    function FindEnum(const AName: string): TZPSHostEnumInfo;
    function AddEnumMember(const AEnumName, AMemberName: string;
      AValue: Int64): TZPSHostEnumMemberInfo;
    function FindEnumMember(const AMemberName: string): TZPSHostEnumMemberInfo;
    function Count: Integer;
    function GetClass(AIndex: Integer): TZPSHostClassInfo;
  end;

  { A generated unit registers one module procedure here during its
    initialization. Engines apply every registered module to their own host
    registry, which makes `uses GeneratedUnit` sufficient for script visibility. }
  TZPSHostModuleProc = procedure(ARegistry: TZPSHostRegistry);

procedure ZPSRegisterHostModule(AProc: TZPSHostModuleProc);
procedure ZPSUnregisterHostModule(AProc: TZPSHostModuleProc);
function ZPSHostModuleCount: Integer;
function ZPSHostModule(AIndex: Integer): TZPSHostModuleProc;

function ZPSVoid: TZPSValue;
function ZPSInt(AValue: Int64): TZPSValue;
function ZPSFloat(AValue: Double): TZPSValue;
function ZPSBool(AValue: Boolean): TZPSValue;
function ZPSStr(const AValue: string): TZPSValue;
function ZPSObj(AValue: TObject): TZPSValue;
function ZPSVariant(const AValue: Variant): TZPSValue;

function ZPSArgCount(const Args: TZPSArgs): Integer;
function ZPSArg(const Args: TZPSArgs; AIndex: Integer): TZPSValue;
function ZPSArgInt(const Args: TZPSArgs; AIndex: Integer): Int64;
function ZPSArgFloat(const Args: TZPSArgs; AIndex: Integer): Double;
function ZPSArgBool(const Args: TZPSArgs; AIndex: Integer): Boolean;
function ZPSArgStr(const Args: TZPSArgs; AIndex: Integer): string;
function ZPSArgObj(const Args: TZPSArgs; AIndex: Integer): TObject;

function ZPSValueAsInt(const AValue: TZPSValue): Int64;
function ZPSValueAsFloat(const AValue: TZPSValue): Double;
function ZPSValueAsBool(const AValue: TZPSValue): Boolean;
function ZPSValueAsString(const AValue: TZPSValue): string;
function ZPSValueAsObject(const AValue: TZPSValue): TObject;

implementation

var
  { Process-wide module list populated by generated units during their unit
    initialization. Engines copy these procedures into their own applied list. }
  FHostModules: array of TZPSHostModuleProc;

{ Canonical zero value. Every typed constructor starts here to avoid stale
  payload data when a record is reused by the compiler. }
function ZPSVoid: TZPSValue;
begin
  Result.Kind := zvVoid;
  Result.IntValue := 0;
  Result.FloatValue := 0;
  Result.BoolValue := False;
  Result.StrValue := '';
  Result.ObjValue := nil;
  Result.VariantValue := Null;
end;

function ZPSInt(AValue: Int64): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvInteger;
  Result.IntValue := AValue;
end;

function ZPSFloat(AValue: Double): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvFloat;
  Result.FloatValue := AValue;
end;

function ZPSBool(AValue: Boolean): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvBoolean;
  Result.BoolValue := AValue;
end;

function ZPSStr(const AValue: string): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvString;
  Result.StrValue := AValue;
end;

function ZPSObj(AValue: TObject): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvObject;
  Result.ObjValue := AValue;
end;

function ZPSVariant(const AValue: Variant): TZPSValue;
begin
  Result := ZPSVoid;
  Result.Kind := zvVariant;
  Result.VariantValue := AValue;
end;

function ZPSArgCount(const Args: TZPSArgs): Integer;
begin
  Result := Length(Args);
end;

function ZPSArg(const Args: TZPSArgs; AIndex: Integer): TZPSValue;
{ Out-of-range access returns ZPSVoid instead of raising, so generated
  wrappers can use uniform index access on optional argument lists. }
begin
  if (AIndex >= 0) and (AIndex < Length(Args)) then
      Result := Args[AIndex]
  else
      Result := ZPSVoid;
end;

function ZPSArgInt(const Args: TZPSArgs; AIndex: Integer): Int64;
begin
  Result := ZPSValueAsInt(ZPSArg(Args, AIndex));
end;

function ZPSArgFloat(const Args: TZPSArgs; AIndex: Integer): Double;
begin
  Result := ZPSValueAsFloat(ZPSArg(Args, AIndex));
end;

function ZPSArgBool(const Args: TZPSArgs; AIndex: Integer): Boolean;
begin
  Result := ZPSValueAsBool(ZPSArg(Args, AIndex));
end;

function ZPSArgStr(const Args: TZPSArgs; AIndex: Integer): string;
begin
  Result := ZPSValueAsString(ZPSArg(Args, AIndex));
end;

function ZPSArgObj(const Args: TZPSArgs; AIndex: Integer): TObject;
begin
  Result := ZPSValueAsObject(ZPSArg(Args, AIndex));
end;

function ZPSValueAsInt(const AValue: TZPSValue): Int64;
{ Lenient accessors are for host-side convenience only. Invalid or void
  payloads collapse to 0/0.0/False/'' instead of raising, because the
  interpreter performs strict kind checks before marshalling. }
begin
  case AValue.Kind of
    zvInteger: Result := AValue.IntValue;
    zvFloat: Result := Trunc(AValue.FloatValue);
    zvBoolean: Result := Ord(AValue.BoolValue);
    zvString: Result := StrToInt64Def(AValue.StrValue, 0);
    zvVariant:
      if VarIsNull(AValue.VariantValue) or VarIsEmpty(AValue.VariantValue) then
          Result := 0
      else if VarIsStr(AValue.VariantValue) then
          Result := StrToInt64Def(VarToStr(AValue.VariantValue), 0)
      else
          Result := AValue.VariantValue;
  else
    Result := 0;
  end;
end;

function ZPSValueAsFloat(const AValue: TZPSValue): Double;
begin
  case AValue.Kind of
    zvInteger: Result := AValue.IntValue;
    zvFloat: Result := AValue.FloatValue;
    zvBoolean: Result := Ord(AValue.BoolValue);
    zvString: Result := StrToFloatDef(AValue.StrValue, 0);
    zvVariant:
      if VarIsNull(AValue.VariantValue) or VarIsEmpty(AValue.VariantValue) then
          Result := 0
      else if VarIsStr(AValue.VariantValue) then
          Result := StrToFloatDef(VarToStr(AValue.VariantValue), 0)
      else
          Result := AValue.VariantValue;
  else
    Result := 0;
  end;
end;

function ZPSValueAsBool(const AValue: TZPSValue): Boolean;
begin
  case AValue.Kind of
    zvInteger: Result := AValue.IntValue <> 0;
    zvFloat: Result := AValue.FloatValue <> 0;
    zvBoolean: Result := AValue.BoolValue;
    zvString: Result := SameText(AValue.StrValue, 'True') or (AValue.StrValue = '1');
    zvVariant:
      if VarIsNull(AValue.VariantValue) or VarIsEmpty(AValue.VariantValue) then
          Result := False
      else if VarIsStr(AValue.VariantValue) then
          Result := SameText(VarToStr(AValue.VariantValue), 'True') or (VarToStr(AValue.VariantValue) = '1')
      else
          Result := AValue.VariantValue;
  else
    Result := False;
  end;
end;

function ZPSValueAsString(const AValue: TZPSValue): string;
begin
  case AValue.Kind of
    zvInteger: Result := IntToStr(AValue.IntValue);
    zvFloat: Result := FloatToStr(AValue.FloatValue);
    zvBoolean:
      if AValue.BoolValue then
          Result := 'True'
      else
          Result := 'False';
    zvString: Result := AValue.StrValue;
    zvVariant: Result := VarToStr(AValue.VariantValue);
  else
    Result := '';
  end;
end;

function ZPSValueAsObject(const AValue: TZPSValue): TObject;
begin
  if AValue.Kind = zvObject then
      Result := AValue.ObjValue
  else
      Result := nil;
end;

constructor TZPSHostMethodInfo.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
  SetLength(ParamNames, 0);
  SetLength(ParamKinds, 0);
  ReturnKind := zvVoid;
  IsConstructor := False;
  IsClassMethod := False;
  IsStatic := False;
  Handler := nil;
end;

procedure TZPSHostMethodInfo.SetParams(const ANames: array of string;
  const AKinds: array of TZPSValueKind);
var
  i: Integer;
begin
  SetLength(ParamNames, Length(ANames));
  for i := 0 to Length(ANames) - 1 do
      ParamNames[i] := ANames[i];
  SetLength(ParamKinds, Length(AKinds));
  for i := 0 to Length(AKinds) - 1 do
      ParamKinds[i] := AKinds[i];
end;

function TZPSHostMethodInfo.ParamCount: Integer;
begin
  Result := Length(ParamKinds);
end;

constructor TZPSHostPropertyInfo.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
  ValueKind := zvVoid;
  IsIndexed := False;
  IsDefault := False;
  Getter := nil;
  Setter := nil;
end;

constructor TZPSHostClassInfo.Create(const AName, ABaseName: string; AHostClass: TClass);
begin
  inherited Create;
  Name := AName;
  BaseName := ABaseName;
  HostClass := AHostClass;
  Methods := TCore_ObjectList.Create(True);
  Properties := TCore_ObjectList.Create(True);
end;

destructor TZPSHostClassInfo.Destroy;
begin
  DisposeObject(Methods);
  DisposeObject(Properties);
  inherited Destroy;
end;

function TZPSHostClassInfo.AddMethod(const AName: string;
  const AParamNames: array of string; const AParamKinds: array of TZPSValueKind;
  AReturnKind: TZPSValueKind; AHandler: TZPSHostCall;
  AIsConstructor, AIsClassMethod, AIsStatic: Boolean): TZPSHostMethodInfo;
begin
  Result := TZPSHostMethodInfo.Create(AName);
  Result.SetParams(AParamNames, AParamKinds);
  Result.ReturnKind := AReturnKind;
  Result.Handler := AHandler;
  Result.IsConstructor := AIsConstructor;
  Result.IsClassMethod := AIsClassMethod;
  Result.IsStatic := AIsStatic;
  Methods.Add(Result);
end;

function TZPSHostClassInfo.AddMethodSimple(const AName: string;
  const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
  AHandler: TZPSHostCall; AIsConstructor, AIsClassMethod, AIsStatic: Boolean): TZPSHostMethodInfo;
var
  Names: array of string;
  i: Integer;
begin
  SetLength(Names, Length(AParamKinds));
  for i := 0 to Length(AParamKinds) - 1 do
      Names[i] := 'A' + IntToStr(i);
  Result := AddMethod(AName, Names, AParamKinds, AReturnKind, AHandler,
    AIsConstructor, AIsClassMethod, AIsStatic);
end;

function TZPSHostClassInfo.AddProperty(const AName: string;
  AValueKind: TZPSValueKind; AIsIndexed: Boolean;
  AGetter, ASetter: TZPSHostCall): TZPSHostPropertyInfo;
begin
  Result := TZPSHostPropertyInfo.Create(AName);
  Result.ValueKind := AValueKind;
  Result.IsIndexed := AIsIndexed;
  Result.Getter := AGetter;
  Result.Setter := ASetter;
  Properties.Add(Result);
end;

function TZPSHostClassInfo.FindMethod(const AName: string;
  AArgCount: Integer): TZPSHostMethodInfo;
var
  i: Integer;
  m: TZPSHostMethodInfo;
begin
  for i := 0 to Methods.Count - 1 do
    begin
      m := TZPSHostMethodInfo(Methods[i]);
      if SameText(m.Name, AName) and (m.ParamCount = AArgCount) then
          Exit(m);
    end;
  Result := nil;
end;

function TZPSHostClassInfo.FindProperty(const AName: string): TZPSHostPropertyInfo;
var
  i: Integer;
  p: TZPSHostPropertyInfo;
begin
  for i := 0 to Properties.Count - 1 do
    begin
      p := TZPSHostPropertyInfo(Properties[i]);
      if SameText(p.Name, AName) then
          Exit(p);
    end;
  Result := nil;
end;

constructor TZPSHostEnumMemberInfo.Create(const AName: string; AValue: Int64);
begin
  inherited Create;
  Name := AName;
  Value := AValue;
end;

constructor TZPSHostEnumInfo.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
  Members := TCore_ObjectList.Create(True);
end;

destructor TZPSHostEnumInfo.Destroy;
begin
  DisposeObject(Members);
  inherited Destroy;
end;

function TZPSHostEnumInfo.AddMember(const AName: string;
  AValue: Int64): TZPSHostEnumMemberInfo;
begin
  Result := FindMember(AName);
  if Result <> nil then
    begin
      Result.Value := AValue;
      Exit;
    end;
  Result := TZPSHostEnumMemberInfo.Create(AName, AValue);
  Members.Add(Result);
end;

function TZPSHostEnumInfo.FindMember(const AName: string): TZPSHostEnumMemberInfo;
var
  i: Integer;
  m: TZPSHostEnumMemberInfo;
begin
  for i := 0 to Members.Count - 1 do
    begin
      m := TZPSHostEnumMemberInfo(Members[i]);
      if SameText(m.Name, AName) then
          Exit(m);
    end;
  Result := nil;
end;

constructor TZPSHostGlobalInfo.Create(const AName: string;
  const AValue: Variant; AIsConstant: Boolean);
begin
  inherited Create;
  Name := AName;
  Value := AValue;
  IsConstant := AIsConstant;
end;

constructor TZPSHostRegistry.Create;
begin
  inherited Create;
  HostOnlySymbols := False;
  Classes := TCore_ObjectList.Create(True);
  Functions := TCore_ObjectList.Create(True);
  Globals := TCore_ObjectList.Create(True);
  Enums := TCore_ObjectList.Create(True);
end;

destructor TZPSHostRegistry.Destroy;
begin
  DisposeObject(Classes);
  DisposeObject(Functions);
  DisposeObject(Globals);
  DisposeObject(Enums);
  inherited Destroy;
end;

function TZPSHostRegistry.AddClass(const AName, ABaseName: string;
  AHostClass: TClass): TZPSHostClassInfo;
begin
  Result := FindClass(AName);
  if Result <> nil then
    begin
      Result.BaseName := ABaseName;
      Result.HostClass := AHostClass;
      Exit;
    end;
  Result := TZPSHostClassInfo.Create(AName, ABaseName, AHostClass);
  Classes.Add(Result);
end;

procedure TZPSHostRegistry.AddClassInfo(AInfo: TZPSHostClassInfo);
begin
  if AInfo <> nil then
      Classes.Add(AInfo);
end;

function TZPSHostRegistry.FindClass(const AName: string): TZPSHostClassInfo;
var
  i: Integer;
  c: TZPSHostClassInfo;
begin
  for i := 0 to Classes.Count - 1 do
    begin
      c := TZPSHostClassInfo(Classes[i]);
      if SameText(c.Name, AName) then
          Exit(c);
    end;
  Result := nil;
end;

function TZPSHostRegistry.AddFunction(const AName: string;
  const AParamNames: array of string; const AParamKinds: array of TZPSValueKind;
  AReturnKind: TZPSValueKind; AHandler: TZPSHostCall): TZPSHostMethodInfo;
begin
  Result := TZPSHostMethodInfo.Create(AName);
  Result.SetParams(AParamNames, AParamKinds);
  Result.ReturnKind := AReturnKind;
  Result.Handler := AHandler;
  Functions.Add(Result);
end;

function TZPSHostRegistry.AddFunctionSimple(const AName: string;
  const AParamKinds: array of TZPSValueKind; AReturnKind: TZPSValueKind;
  AHandler: TZPSHostCall): TZPSHostMethodInfo;
var
  Names: array of string;
  i: Integer;
begin
  SetLength(Names, Length(AParamKinds));
  for i := 0 to Length(AParamKinds) - 1 do
      Names[i] := 'A' + IntToStr(i);
  Result := AddFunction(AName, Names, AParamKinds, AReturnKind, AHandler);
end;

function TZPSHostRegistry.FindFunction(const AName: string;
  AArgCount: Integer): TZPSHostMethodInfo;
var
  i: Integer;
  m: TZPSHostMethodInfo;
begin
  for i := 0 to Functions.Count - 1 do
    begin
      m := TZPSHostMethodInfo(Functions[i]);
      if SameText(m.Name, AName) and (m.ParamCount = AArgCount) then
          Exit(m);
    end;
  Result := nil;
end;

function TZPSHostRegistry.AddGlobal(const AName: string;
  const AValue: Variant; AIsConstant: Boolean): TZPSHostGlobalInfo;
begin
  Result := TZPSHostGlobalInfo.Create(AName, AValue, AIsConstant);
  Globals.Add(Result);
end;

function TZPSHostRegistry.FindGlobal(const AName: string): TZPSHostGlobalInfo;
var
  i: Integer;
  g: TZPSHostGlobalInfo;
begin
  for i := 0 to Globals.Count - 1 do
    begin
      g := TZPSHostGlobalInfo(Globals[i]);
      if SameText(g.Name, AName) then
          Exit(g);
    end;
  Result := nil;
end;

function TZPSHostRegistry.AddEnum(const AName: string): TZPSHostEnumInfo;
begin
  Result := FindEnum(AName);
  if Result <> nil then
      Exit;
  Result := TZPSHostEnumInfo.Create(AName);
  Enums.Add(Result);
end;

function TZPSHostRegistry.FindEnum(const AName: string): TZPSHostEnumInfo;
var
  i: Integer;
  e: TZPSHostEnumInfo;
begin
  for i := 0 to Enums.Count - 1 do
    begin
      e := TZPSHostEnumInfo(Enums[i]);
      if SameText(e.Name, AName) then
          Exit(e);
    end;
  Result := nil;
end;

function TZPSHostRegistry.AddEnumMember(const AEnumName, AMemberName: string;
  AValue: Int64): TZPSHostEnumMemberInfo;
var
  e: TZPSHostEnumInfo;
begin
  e := AddEnum(AEnumName);
  Result := e.AddMember(AMemberName, AValue);
  { Enum members are also global identifiers. Mirroring them here keeps
    runtime lookup on the shim path and independent of parser enum tables. }
  AddGlobal(AMemberName, AValue, True);
end;

function TZPSHostRegistry.FindEnumMember(const AMemberName: string): TZPSHostEnumMemberInfo;
var
  i: Integer;
  e: TZPSHostEnumInfo;
begin
  for i := 0 to Enums.Count - 1 do
    begin
      e := TZPSHostEnumInfo(Enums[i]);
      Result := e.FindMember(AMemberName);
      if Result <> nil then
          Exit;
    end;
  Result := nil;
end;

function TZPSHostRegistry.Count: Integer;
begin
  Result := Classes.Count;
end;

function TZPSHostRegistry.GetClass(AIndex: Integer): TZPSHostClassInfo;
begin
  Result := TZPSHostClassInfo(Classes[AIndex]);
end;

procedure ZPSRegisterHostModule(AProc: TZPSHostModuleProc);
var
  i: Integer;
begin
  if not Assigned(AProc) then
      Exit;
  for i := 0 to Length(FHostModules) - 1 do
    if @FHostModules[i] = @AProc then
        Exit;
  SetLength(FHostModules, Length(FHostModules) + 1);
  FHostModules[Length(FHostModules) - 1] := AProc;
end;

procedure ZPSUnregisterHostModule(AProc: TZPSHostModuleProc);
var
  i, j: Integer;
begin
  for i := 0 to Length(FHostModules) - 1 do
    if @FHostModules[i] = @AProc then
      begin
        for j := i to Length(FHostModules) - 2 do
            FHostModules[j] := FHostModules[j + 1];
        SetLength(FHostModules, Length(FHostModules) - 1);
        Exit;
      end;
end;

function ZPSHostModuleCount: Integer;
begin
  Result := Length(FHostModules);
end;

function ZPSHostModule(AIndex: Integer): TZPSHostModuleProc;
begin
  if (AIndex >= 0) and (AIndex < Length(FHostModules)) then
      Result := FHostModules[AIndex]
  else
      Result := nil;
end;

end.
