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
  Unit: Z.PascalScript.CodeRunTime
  Layer: legacy compatibility surface
  Purpose: keeps the historical container type names available to old code.
           The active interpreter and executor live in
           Z.PascalScript.Runtime and Z.PascalScript.Engine.
  Important: these classes are declaration shells; do not add execution logic
             here without checking all legacy callers.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.CodeRunTime;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses Z.Core, Z.UnicodeMixedLib, Z.OpCode, Z.Parsing,
  Z.PascalScript.Runtime, Z.PascalScript.Host;

type
  { Historical aliases kept for old callers. They deliberately point at the
    active runtime classes instead of duplicating their implementations. }
  TRTEngine = class;
  TRTUnit = class;
  TRTContainer = class;
  TRTTypeList = class;

  TRTValue = Z.PascalScript.Runtime.TRTValue;
  TRTScope = Z.PascalScript.Runtime.TRTScope;
  TRTInterpreter = Z.PascalScript.Runtime.TRTInterpreter;
  TRTHostBinding = Z.PascalScript.Host.TRTHostBinding;

  TRTBase = class(TCore_Object)
  public
  end;

  TRTIncludeList = class(TRTBase)
  public
    Owner: TRTBase;
    FList: TCore_ListForObj;
  end;

  TRTTypeBase = class(TRTBase)
  public
    Owner: TRTTypeList;
  end;

  TRTTypeVar = class(TRTTypeBase)
  public
  end;

  TRTTypeList = class(TRTBase)
  public
    Owner: TRTBase;
    FList: TCore_ListForObj;
  end;

  TRTVarList = class(TRTBase)
  public
    Owner: TRTBase;
    FList: TCore_ListForObj;
  end;

  TRTMethodList = class(TRTBase)
  public
    Owner: TRTBase;
    FList: TCore_ListForObj;
  end;

  TRTContainer = class(TRTBase)
  public
    Owner: TRTBase;
  end;

  TRTDeclContainer = class(TRTContainer)
  public
    TypeList: TRTTypeList;
    VarList: TRTVarList;
  end;

  TRTCodeContainer = class(TRTDeclContainer)
  public
    MethodList: TRTMethodList;
  end;

  TRTHeader = class(TRTBase)
  public
    IncludeList: TRTIncludeList;
    Decl: TRTDeclContainer;
  end;

  TRTImp = class(TRTBase)
  public
    IncludeList: TRTIncludeList;
    Code: TRTCodeContainer;
  end;

  TRTUnit = class(TRTBase)
  public
    Owner: TRTEngine;
    Header: TRTHeader;
    Imp: TRTImp;
    Name: TP_String;
  end;

  TRTEngine = class(TRTBase)
  public
    UnitList: TCore_ListForObj;
  end;

implementation

end.
