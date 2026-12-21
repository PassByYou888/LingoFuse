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
  Unit: Z.PascalScript.BuiltinHost
  Layer: built-in host surface
  Purpose: exposes TObject and TStringList to scripts without requiring a
           generated wrapper. RegisterBuiltinHost is the single entry point.
  Notes:
    - TStringList.Objects is intentionally not exposed yet.
    - Strings is registered as the default indexed property.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.BuiltinHost;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Z.Core, Z.PascalScript.Native;

type
  TZPSBuiltinHostModule = class
  public
    function TObject_Create(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TObject_ClassName(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Create(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Add(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Clear(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Delete(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_IndexOf(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Sort(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Count_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Text_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Text_Set(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Sorted_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Sorted_Set(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Strings_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringList_Strings_Set(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Create(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Append(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_AppendLine(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Clear(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_ToString(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Length_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Text_Get(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
    function TStringBuilder_Text_Set(AInstance: TObject; const Args: TZPSArgs): TZPSValue;
  end;

procedure RegisterBuiltinHost(ARegistry: TZPSHostRegistry);

var
  ZPSBuiltinModule: TZPSBuiltinHostModule;

implementation

function TZPSBuiltinHostModule.TObject_Create(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  Result := ZPSObj(TObject.Create);
end;

function TZPSBuiltinHostModule.TObject_ClassName(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance <> nil then
      Result := ZPSStr(AInstance.ClassName)
  else
      Result := ZPSStr('TObject');
end;

function TZPSBuiltinHostModule.TStringList_Create(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  Result := ZPSObj(TStringList.Create);
end;

function TZPSBuiltinHostModule.TStringList_Add(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSInt(TStringList(AInstance).Add(ZPSArgStr(Args, 0)))
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Clear(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Clear;
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Delete(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Delete(ZPSArgInt(Args, 0));
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_IndexOf(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSInt(TStringList(AInstance).IndexOf(ZPSArgStr(Args, 0)))
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Sort(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Sort;
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Count_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSInt(TStringList(AInstance).Count)
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Text_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSStr(TStringList(AInstance).Text)
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Text_Set(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Text := ZPSArgStr(Args, 0);
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Sorted_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSBool(TStringList(AInstance).Sorted)
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Sorted_Set(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Sorted := ZPSArgBool(Args, 0);
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Strings_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      Result := ZPSStr(TStringList(AInstance).Strings[ZPSArgInt(Args, 0)])
  else
      Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringList_Strings_Set(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringList then
      TStringList(AInstance).Strings[ZPSArgInt(Args, 1)] := ZPSArgStr(Args, 0);
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringBuilder_Create(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  Result := ZPSObj(TStringBuilder.Create);
end;

function TZPSBuiltinHostModule.TStringBuilder_Append(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      TStringBuilder(AInstance).Append(ZPSArgStr(Args, 0));
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringBuilder_AppendLine(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      TStringBuilder(AInstance).AppendLine(ZPSArgStr(Args, 0));
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringBuilder_Clear(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      TStringBuilder(AInstance).Clear;
  Result := ZPSVoid;
end;

function TZPSBuiltinHostModule.TStringBuilder_ToString(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      Result := ZPSStr(TStringBuilder(AInstance).ToString)
  else
      Result := ZPSStr('');
end;

function TZPSBuiltinHostModule.TStringBuilder_Length_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      Result := ZPSInt(TStringBuilder(AInstance).Length)
  else
      Result := ZPSInt(0);
end;

function TZPSBuiltinHostModule.TStringBuilder_Text_Get(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
      Result := ZPSStr(TStringBuilder(AInstance).ToString)
  else
      Result := ZPSStr('');
end;

function TZPSBuiltinHostModule.TStringBuilder_Text_Set(AInstance: TObject;
  const Args: TZPSArgs): TZPSValue;
begin
  if AInstance is TStringBuilder then
    begin
      TStringBuilder(AInstance).Clear;
      TStringBuilder(AInstance).Append(ZPSArgStr(Args, 0));
    end;
  Result := ZPSVoid;
end;

procedure RegisterBuiltinHost(ARegistry: TZPSHostRegistry);
var
  objClass, listClass, builderClass: TZPSHostClassInfo;
  stringsProp: TZPSHostPropertyInfo;
begin
  { TObject is the root of every built-in host class. TStringList derives from
    it so script-side `is`/inheritance checks have a real host base. }
  objClass := ARegistry.AddClass('TObject', '', TObject);
  objClass.AddMethodSimple('Create', [], zvObject, ZPSBuiltinModule.TObject_Create, True);
  objClass.AddMethodSimple('ClassName', [], zvString, ZPSBuiltinModule.TObject_ClassName, False, True);
  listClass := ARegistry.AddClass('TStringList', 'TObject', TStringList);
  listClass.AddMethodSimple('Create', [], zvObject, ZPSBuiltinModule.TStringList_Create, True);
  listClass.AddMethodSimple('Add', [zvString], zvInteger, ZPSBuiltinModule.TStringList_Add);
  listClass.AddMethodSimple('Clear', [], zvVoid, ZPSBuiltinModule.TStringList_Clear);
  listClass.AddMethodSimple('Delete', [zvInteger], zvVoid, ZPSBuiltinModule.TStringList_Delete);
  listClass.AddMethodSimple('IndexOf', [zvString], zvInteger, ZPSBuiltinModule.TStringList_IndexOf);
  listClass.AddMethodSimple('Sort', [], zvVoid, ZPSBuiltinModule.TStringList_Sort);
  listClass.AddProperty('Count', zvInteger, False, ZPSBuiltinModule.TStringList_Count_Get, nil);
  listClass.AddProperty('Text', zvString, False, ZPSBuiltinModule.TStringList_Text_Get, ZPSBuiltinModule.TStringList_Text_Set);
  listClass.AddProperty('Sorted', zvBoolean, False, ZPSBuiltinModule.TStringList_Sorted_Get, ZPSBuiltinModule.TStringList_Sorted_Set);
  stringsProp := listClass.AddProperty('Strings', zvString, True, ZPSBuiltinModule.TStringList_Strings_Get, ZPSBuiltinModule.TStringList_Strings_Set);
  stringsProp.IsDefault := True;
  builderClass := ARegistry.AddClass('TStringBuilder', 'TObject', TStringBuilder);
  builderClass.AddMethodSimple('Create', [], zvObject, ZPSBuiltinModule.TStringBuilder_Create, True);
  builderClass.AddMethodSimple('Append', [zvString], zvVoid, ZPSBuiltinModule.TStringBuilder_Append);
  builderClass.AddMethodSimple('AppendLine', [zvString], zvVoid, ZPSBuiltinModule.TStringBuilder_AppendLine);
  builderClass.AddMethodSimple('Clear', [], zvVoid, ZPSBuiltinModule.TStringBuilder_Clear);
  builderClass.AddMethodSimple('ToString', [], zvString, ZPSBuiltinModule.TStringBuilder_ToString);
  builderClass.AddProperty('Length', zvInteger, False, ZPSBuiltinModule.TStringBuilder_Length_Get, nil);
  builderClass.AddProperty('Text', zvString, False, ZPSBuiltinModule.TStringBuilder_Text_Get, ZPSBuiltinModule.TStringBuilder_Text_Set);
end;

initialization
  ZPSBuiltinModule := TZPSBuiltinHostModule.Create;

finalization
  ZPSBuiltinModule.Free;

end.
