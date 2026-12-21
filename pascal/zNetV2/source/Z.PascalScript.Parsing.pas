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
  Unit: Z.PascalScript.Parsing
  Layer: lexical and declaration parsing core
  Purpose: owns source normalization, include handling, declaration trees,
           and the tolerant parser used by WrapperGen.
  Notes:
    - Declarations are parsed independently from executable statements.
    - TolerantParsing keeps the tree usable after recoverable syntax errors.
    - Type/var/method containers are shared by PascalStruct and Runtime.
  ----------------------------------------------------------------------------- }
unit Z.PascalScript.Parsing;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses SysUtils, Classes, Types, Variants, Z.ListEngine, Z.Core, Z.Parsing, Z.PascalStrings, Z.UPascalStrings,
  Z.PascalScript.Native, Z.PascalScript.BuiltinHost;

const
  { Synthetic method names. The parser wraps the unit's main begin..end block,
    its initialization section and its finalization section into three hidden
    routines, so script-level code can run without a named procedure. The '
    dollar prefix cannot collide with a Pascal identifier. }
  ZPS_SCRIPT_MAIN_BLOCK = '$main';
  ZPS_SCRIPT_INIT_BLOCK = '$init';
  ZPS_SCRIPT_FINAL_BLOCK = '$final';

type
  TGetFileEvent = procedure(FileName: TP_String; output: TCore_Strings) of object;

  TParsingBase = class(TCore_Object_Intermediate)
  public
    constructor Create;
    procedure ReleaseSelf;
  end;

  TMethodDecl = class;
  TTypeVarDecl = class;
  TTypeDecl = class;

  TRecord_VarStruct = class;

  TMethod_ConstStruct = class;
  TMethod_VarStruct = class;
  TMethod_TypeStruct = class;
  TMethod_MethodStruct = class;

  TClassMethod_ConstStruct = class;
  TClassMethod_VarStruct = class;
  TClassMethod_TypeStruct = class;
  TClassMethod_MethodStruct = class;

  TIncludeList = class;
  TIncludeStruct = class;
  TConstStruct = class;
  TVarStruct = class;
  TTypeStruct = class;
  TTypeClassDecl = class;
  TConstDeclList = class;
  TVarDeclList = class;
  TMethodList = class;
  TMethodStruct = class;
  TTypeList = class;
  THeaderIncludeStruct = class;
  THeaderStruct = class;
  TImpIncludeStruct = class;
  TImpStruct = class;
  TCodeStruct = class;
  TParsingGlobal = class;
  TParsingEngine = class;

  TIncludeList = class(TParsingBase)
  public
    Owner: TIncludeStruct;
    FList: TCore_ListForObj;

    constructor Create(AOwner: TIncludeStruct);
    destructor Destroy; override;

    function Count: Integer;
    function GetItems(index: Integer): TParsingEngine;
    property Items[index: Integer]: TParsingEngine read GetItems; default;
    function AddIncludeUnit(uName: TP_String): Boolean;
    procedure Clear;
    function Exists(uName: TP_String): Boolean;
  end;

  TConstDecl = class(TParsingBase)
  public
    Owner: TConstDeclList;
    Name: TP_String;
    TypeDecl: TP_String;
    ValueType: TTypeVarDecl;
    Value: Variant;
    ValueTextDecl: TP_String;
    bPos: Integer;
    ePos: Integer;

    constructor Create(AOwner: TConstDeclList);
    destructor Destroy; override;
  end;

  TConstDeclList = class(TParsingBase)
  public
    Owner: TConstStruct;
    FList: THashObjectList;

    constructor Create(AOwner: TConstStruct);
    destructor Destroy; override;

    procedure AddConstDecl(Obj: TConstDecl);

    function GetDecl(DeclName: TP_String): TConstDecl;
    property Decl[DeclName: TP_String]: TConstDecl read GetDecl; default;
  end;

  TVarDecl = class(TParsingBase)
  public
    Owner: TVarDeclList;
    Name: TP_String;
    TypeDecl: TP_String;
    ValueType: TTypeDecl;

    InitValue: Variant;
    InitValueDecl: TP_String;
    OperationDecl: TP_String;
    { FPC "absolute": the declaration shares storage with an earlier variable
      in the same scope. Empty when the variable has ordinary storage. }
    AbsoluteTarget: TP_String;
    { FPC open-array parameter ("array of T" / "array of const"): the call
      binds every remaining actual argument into one array value. }
    IsOpenArray: Boolean;

    bPos: Integer;
    ePos: Integer;

    constructor Create(AOwner: TVarDeclList);
    destructor Destroy; override;
  end;

  TVarDeclList = class(TParsingBase)
  public
    Owner: TVarStruct;
    FList: THashObjectList;

    constructor Create(AOwner: TVarStruct);
    destructor Destroy; override;

    procedure AddVarDecl(Obj: TVarDecl);

    function GetDecl(Name: TP_String): TVarDecl;
    property Decl[Name: TP_String]: TVarDecl read GetDecl; default;
  end;

  TCodeBlock = class(TParsingBase)
  public
    Owner: TParsingBase;
    Parsed: Boolean;
    Body: TCore_Object_Intermediate;

    constructor Create(AOwner: TParsingBase);
    destructor Destroy; override;
  end;

  TMethodDecl = class(TParsingBase)
  public
    Owner: TMethodList;
    Name: TP_String;
    ReturnDecl: TVarDecl;
    ParamList: TMethod_VarStruct;
    LocalVarList: TMethod_VarStruct;
    CodeBlock: TCodeBlock;
    ConstContainer: TMethod_ConstStruct;
    TypeContainer: TMethod_TypeStruct;
    MethodContainder: TMethod_MethodStruct;

    constructor Create(AOwner: TMethodList);
    destructor Destroy; override;
  end;

  TMethodList = class(TParsingBase)
  public
    Owner: TMethodStruct;
    FList: THashObjectList;
    FMergeOld: TMethodDecl;
    FMergeTarget: TMethodList;

    constructor Create(AOwner: TMethodStruct);
    destructor Destroy; override;

    procedure AddMethodDecl(Obj: TMethodDecl);
    procedure MergeDefaultProc(const Name_: PSystemString; Obj_: TCore_Object);
    procedure MergeFromProc(const Name_: PSystemString; Obj_: TCore_Object);
    { Copies default parameter values from AOther into this list. Used to
      connect an implementation signature with its interface declaration. }
    procedure MergeDefaultsFrom(AOther: TMethodList);

    function GetDecl(Name: TP_String): TMethodDecl;
    property Decl[Name: TP_String]: TMethodDecl read GetDecl; default;
  end;

  TTypeDecl = class(TParsingBase)
  public
    Owner: TTypeList;
    Name: TP_String;
    DeclText: TP_String;
    bPos: Integer;
    ePos: Integer;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TTypeDeclClass = class of TTypeDecl;

  TTypeVarDecl = class(TTypeDecl)
    function ConverValue(v: Variant): Variant; virtual; abstract;
  end;

  TTypeStringDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeCharDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeBoolDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeByteDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeShortIntDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeWordDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeSmallIntDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeCardinalDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeIntDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeInt64Decl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeUInt64Decl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeSingleDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeDoubleDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeCurrencyDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypeVariantDecl = class(TTypeVarDecl)
    function ConverValue(v: Variant): Variant; override;
  end;

  TTypePointerDecl = class(TTypeDecl)
  public
    LinkDecl: TP_String;
    Link: TTypeDecl;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TTypeArrayDecl = class(TTypeDecl)
  public
    ElementDecl: TP_String;
    ElementType: TTypeDecl;
    LowBound: Int64;
    HighBound: Int64;
    IsDynamic: Boolean;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TTypeEnumDecl = class(TTypeDecl)
  public
    Names: TP_ArrayString;
    Values: TArray<Int64>;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
    function IndexOf(const AName: TP_String): Integer;
  end;

  TTypeSetDecl = class(TTypeDecl)
  public
    ElementDecl: TP_String;
    ElementType: TTypeDecl;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TTypeSubRangeDecl = class(TTypeDecl)
  public
    LowValue: Int64;
    HighValue: Int64;
    BaseDecl: TP_String;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TTypeLinkDecl = class(TTypeDecl)
  public
    LinkDecl: TP_String;
    Link: TTypeDecl;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
  end;

  TClassMemberVisibility = (cmvPrivate, cmvProtected, cmvPublic, cmvPublished);

  TClassMember = class(TParsingBase)
  public
    Owner: TTypeClassDecl;
    Name: TP_String;
    DeclText: TP_String;
    Visibility: TClassMemberVisibility;
    bPos: Integer;
    ePos: Integer;

    constructor Create(AOwner: TTypeClassDecl);
    destructor Destroy; override;
  end;

  TClassMethodTypes = set of (cmtVirtual, cmtOverride, cmtClass, cmtStatic,
    cmtAbstract, cmtOverload, cmdConstructor, cmdDestroy);

  TClassMethod = class(TClassMember)
  public
    ReturnDecl: TVarDecl;
    ParamList: TClassMethod_VarStruct;
    ImplParamList: TClassMethod_VarStruct;
    LocalVarList: TClassMethod_VarStruct;
    ClassMethodTypes: TClassMethodTypes;
    CodeBlock: TCodeBlock;
    Implemented: Boolean;
    NativeHandler: TZPSHostCall;
    NativeParamKinds: array of TZPSValueKind;
    NativeReturnKind: TZPSValueKind;

    ConstContainer: TClassMethod_ConstStruct;
    TypeContainer: TClassMethod_TypeStruct;
    MethodContainder: TClassMethod_MethodStruct;

    constructor Create(AOwner: TTypeClassDecl);
    destructor Destroy; override;
  end;

  TClassMemberProperty = class(TClassMember)
  public
    TypeDecl: TP_String;
    IndexType: TP_String;
    ValueType: TTypeDecl;
    ReadDecl: TP_String;
    WriteDecl: TP_String;
    IsClassProperty: Boolean;
    NativeIndexed: Boolean;
    NativeGetter: TZPSHostCall;
    NativeSetter: TZPSHostCall;

    constructor Create(AOwner: TTypeClassDecl);
  end;

  TClassMemberField = class(TClassMember)
  public
    TypeDecl: TP_String;
    ValueType: TTypeDecl;
    InitValue: Variant;
    IsClassVar: Boolean;

    constructor Create(AOwner: TTypeClassDecl);
  end;

  TTypeClassDecl = class(TTypeDecl)
  public
    InheritedDecl: TTypeClassDecl;
    { The textual base type name is kept even when the base class is not yet
      visible in the current type list. Wrapper generation must distinguish
      "inherits TObject" from "base declaration not resolved"; otherwise it
      emits a parameterless inherited constructor for classes such as
      EVariantInvalidOpError and the generated unit stops compiling. }
    InheritedName: string;
    Parpared: Boolean;
    HostClass: TClass;
    IsHostClass: Boolean;
    { Generic and helper declarations are tracked separately because the
      interpreter does not instantiate them: they only exist so member lookup
      and diagnostics can name the declaration the author actually wrote. }
    IsGeneric: Boolean;
    IsClassHelper: Boolean;
    NativeInfo: TZPSHostClassInfo;
    FList: THashObjectList;
    Overloads: TCore_ObjectList;
    DefaultProperty: TClassMemberProperty;

    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
    procedure Add(Obj: TClassMember);
    function GetMember(DeclName: TP_String): TClassMember;
    property Member[DeclName: TP_String]: TClassMember read GetMember; default;
  end;

  TTypeRecordDecl = class(TTypeDecl)
  public
    VarList: TRecord_VarStruct;
    Methods: THashObjectList;
    constructor Create(AOwner: TTypeList);
    destructor Destroy; override;
    procedure AddMethod(AMethod: TClassMethod);
    function FindMethod(const AName: TP_String): TClassMethod;
  end;

  TTypeList = class(TParsingBase)
  public
    Owner: TTypeStruct;
    FList: THashObjectList;
    FInternalList: TCore_ListForObj;

    constructor Create(AOwner: TTypeStruct);
    destructor Destroy; override;

    function GetDecl(Name: TP_String): TTypeDecl;
    procedure AddTypeDecl(Obj: TTypeDecl);

    property Decl[Name: TP_String]: TTypeDecl read GetDecl; default;
  end;

  
  TIncludeStruct = class(TParsingBase)
  public
    function OwnerParsingEngine: TParsingEngine;
    function InHeader: Boolean;
    function InImp: Boolean;
  end;

  TConstStruct = class(TParsingBase)
  public
    function OwnerParsingEngine: TParsingEngine;
    function InHeader: Boolean;
    function InImp: Boolean;
    function InMethod: Boolean;
    function InClassMethod: Boolean;
  end;

  TVarStruct = class(TParsingBase)
  public
    function OwnerParsingEngine: TParsingEngine;
    function InHeader: Boolean;
    function InImp: Boolean;
    function InMethod: Boolean;
    function InClassMethod: Boolean;
    function InRecord: Boolean;
  end;

  TTypeStruct = class(TParsingBase)
  public
    function OwnerParsingEngine: TParsingEngine;
    function InHeader: Boolean;
    function InImp: Boolean;
    function InMethod: Boolean;
    function InClassMethod: Boolean;
  end;

  TMethodStruct = class(TParsingBase)
  public
    function OwnerParsingEngine: TParsingEngine;
    function InHeader: Boolean;
    function InImp: Boolean;
    function InMethod: Boolean;
    function InClassMethod: Boolean;
  end;

  
  TRecord_VarStruct = class(TVarStruct)
  public
    Owner: TTypeRecordDecl;
    VarList: TVarDeclList;
    constructor Create(AOwner: TTypeRecordDecl);
    destructor Destroy; override;
  end;

  
  TMethod_ConstStruct = class(TConstStruct)
  public
    Owner: TMethodDecl;
    ConstList: TConstDeclList;
    constructor Create(AOwner: TMethodDecl);
    destructor Destroy; override;
  end;

  TMethod_VarStruct = class(TVarStruct)
  public
    Owner: TMethodDecl;
    VarList: TVarDeclList;
    constructor Create(AOwner: TMethodDecl);
    destructor Destroy; override;
  end;

  TMethod_TypeStruct = class(TTypeStruct)
  public
    Owner: TMethodDecl;
    TypeList: TTypeList;
    constructor Create(AOwner: TMethodDecl);
    destructor Destroy; override;
  end;

  TMethod_MethodStruct = class(TMethodStruct)
  public
    Owner: TMethodDecl;
    MethodList: TMethodList;
    constructor Create(AOwner: TMethodDecl);
    destructor Destroy; override;
  end;

  
  TClassMethod_ConstStruct = class(TConstStruct)
  public
    Owner: TClassMethod;
    ConstList: TConstDeclList;
    constructor Create(AOwner: TClassMethod);
    destructor Destroy; override;
  end;

  TClassMethod_VarStruct = class(TVarStruct)
  public
    Owner: TClassMethod;
    VarList: TVarDeclList;
    constructor Create(AOwner: TClassMethod);
    destructor Destroy; override;
  end;

  TClassMethod_TypeStruct = class(TTypeStruct)
  public
    Owner: TClassMethod;
    TypeList: TTypeList;
    constructor Create(AOwner: TClassMethod);
    destructor Destroy; override;
  end;

  TClassMethod_MethodStruct = class(TMethodStruct)
  public
    Owner: TClassMethod;
    MethodList: TMethodList;
    constructor Create(AOwner: TClassMethod);
    destructor Destroy; override;
  end;

  
  THeaderIncludeStruct = class(TIncludeStruct)
  public
    Owner: THeaderStruct;
    IncludeList: TIncludeList;

    constructor Create(AOwner: THeaderStruct);
    destructor Destroy; override;
  end;

  THeaderConstStruct = class(TConstStruct)
  public
    Owner: THeaderStruct;
    ConstList: TConstDeclList;
    constructor Create(AOwner: THeaderStruct);
    destructor Destroy; override;
  end;

  THeaderVarStruct = class(TVarStruct)
  public
    Owner: THeaderStruct;
    VarList: TVarDeclList;
    constructor Create(AOwner: THeaderStruct);
    destructor Destroy; override;
  end;

  THeaderTypeStruct = class(TTypeStruct)
  public
    Owner: THeaderStruct;
    TypeList: TTypeList;
    constructor Create(AOwner: THeaderStruct);
    destructor Destroy; override;
  end;

  THeaderMethodStruct = class(TMethodStruct)
  public
    Owner: THeaderStruct;
    MethodList: TMethodList;

    constructor Create(AOwner: THeaderStruct);
    destructor Destroy; override;
  end;

  THeaderStruct = class(TParsingBase)
  public
    Owner: TCodeStruct;
    IncludeContainer: THeaderIncludeStruct;
    ConstContainer: THeaderConstStruct;
    VarContainer: THeaderVarStruct;
    TypeContainer: THeaderTypeStruct;
    MethodContainder: THeaderMethodStruct;
    constructor Create(AOwner: TCodeStruct);
    destructor Destroy; override;
  end;

  
  TImpIncludeStruct = class(TIncludeStruct)
  public
    Owner: TImpStruct;
    IncludeList: TIncludeList;

    constructor Create(AOwner: TImpStruct);
    destructor Destroy; override;
  end;

  TImpConstStruct = class(TConstStruct)
  public
    Owner: TImpStruct;
    ConstList: TConstDeclList;
    constructor Create(AOwner: TImpStruct);
    destructor Destroy; override;
  end;

  TImpVarStruct = class(TVarStruct)
  public
    Owner: TImpStruct;
    VarList: TVarDeclList;
    constructor Create(AOwner: TImpStruct);
    destructor Destroy; override;
  end;

  TImpTypeStruct = class(TTypeStruct)
  public
    Owner: TImpStruct;
    TypeList: TTypeList;
    constructor Create(AOwner: TImpStruct);
    destructor Destroy; override;
  end;

  TImpMethodStruct = class(TMethodStruct)
  public
    Owner: TImpStruct;
    MethodList: TMethodList;

    constructor Create(AOwner: TImpStruct);
    destructor Destroy; override;
  end;

  TImpStruct = class(TParsingBase)
  public
    Owner: TCodeStruct;
    IncludeContainer: TImpIncludeStruct;
    ConstContainer: TImpConstStruct;
    VarContainer: TImpVarStruct;
    TypeContainer: TImpTypeStruct;
    MethodContainder: TImpMethodStruct;

    constructor Create(AOwner: TCodeStruct);
    destructor Destroy; override;
  end;

  
  TCodeStruct = class(TParsingBase)
  public
    Owner: TParsingEngine;
    Name: TP_String;
    Header: THeaderStruct;
    Imp: TImpStruct;

    constructor Create(AOwner: TParsingEngine);
    destructor Destroy; override;
  end;

  TParsingGlobal = class(TParsingBase)
  public
    MainName: TP_String;
    HeaderUnit: THashObjectList;
    ImpUnit: THashObjectList;
    Aborted: Boolean;
    MainUnit: TParsingEngine;
    SysUnit: TParsingEngine;

    constructor Create;
    destructor Destroy; override;
  end;

  { A single diagnostic produced by the parser. Position is the 1-based
    character offset into the source text; Line and Column are 1-based and are
    filled in by TParsingEngine.AddSyntaxIssue so that every consumer (engine,
    command line, editor) prints the exact spot without re-deriving it.
    Fatal means "parsing cannot continue reliably at this point". }
  TZPSSyntaxIssue = class(TCore_Object_Intermediate)
  public
    MessageText: TP_String;
    Position: Integer;
    Line: Integer;
    Column: Integer;
    Fatal: Boolean;
    { Human readable single line form: "line 12, col 5: semicolon expected". }
    function Description: string;
  end;

  { Parsing root. Global is valid only while Parsing() is executing; after it
    returns, SysUnitRef keeps built-in declarations alive. A parser instance is
    single-use: create a fresh TParsingEngine for each independent source. }
  TParsingEngine = class(TCore_Persistent_Intermediate)
  public
    Global: TParsingGlobal;
    CodeStruct: TCodeStruct;
    OnGetFile: TGetFileEvent;
    SysUnitRef: TParsingEngine;
    NativeHostRegistry: TZPSHostRegistry;
    OwnsNativeHostRegistry: Boolean;
    LastErrorText: TP_String;
    SourceText: TP_String;
    { Owns every parser created for a uses clause while this parse tree is
      alive. TParsingGlobal is only a name cache; it must not free children. }
    LoadedUnits: TCore_ObjectList;
    { TolerantParsing is what separates the syntax checker from WrapperGen:
      it keeps parsing after a bad declaration so the remaining source is still
      validated, and it suppresses the parser's own exceptions in favour of the
      structured error list. }
    TolerantParsing: Boolean;
    { When True, a uses clause whose OnGetFile callback returns an empty
      source is left unresolved instead of aborting the parse. The engine sets
      this from StrictUnitResolution; strict mode still reports the error. }
    TolerantUnitResolution: Boolean;
    { When True, tolerant mode still parses interface-level routines, constants
      and variables instead of skipping them. WrapperGen enables this for
      whole-unit generation; normal script parsing leaves it False. }
    CaptureTopLevelDecls: Boolean;
    { When True the parser behaves as a syntax checker: recoverable body errors
      are collected into SyntaxIssues and parsing continues at the next
      declaration instead of aborting on the first problem. Load semantics are
      unchanged (Parsing still returns False when issues exist). }
    SyntaxCheckMode: Boolean;
    { Owns TZPSSyntaxIssue instances for the current source. Cleared at the
      start of every Parsing() call. }
    SyntaxIssues: TCore_ObjectList;
    { Records one diagnostic, converting the character offset into 1-based
      line/column numbers. Returns the stored issue (owned by SyntaxIssues). }
    function AddSyntaxIssue(const AMsg: string; APos: Integer; AFatal: Boolean): TZPSSyntaxIssue;
    { Same, for diagnostics whose position is unknown. Line and Column stay 0
      and the formatter prints the message without a position prefix. }
    function AddSyntaxIssueRaw(const AMsg: string; AFatal: Boolean): TZPSSyntaxIssue;
    { All issues as "line L, col C: message" lines joined by the platform
      line-break, ready for logging. Empty when the source is clean. }
    function SyntaxIssueText: string;
    constructor Create;
    destructor Destroy; override;
    procedure AddNativeHostClass(AInfo: TZPSHostClassInfo);
    function FindNativeHostClass(const AName: TP_String): TZPSHostClassInfo;
  protected
    function AddHeaderUnit(uName: TP_String): TParsingEngine;
    function AddImpUnit(uName: TP_String): TParsingEngine;

    function InternalParsing(OriginText: TP_String): Boolean;

    function AddInternalType(typName: TP_String; typClass: TTypeDeclClass; typList: TTypeList): TTypeDecl;
    function AddInternalTypeLink(typName, Link2TypName: TP_String; typList: TTypeList): TTypeDecl;
    function AddInternalConst(cntName, cntTypName: TP_String; cntValue: Variant; cntList: TConstDeclList): TConstDecl;
    procedure InitGlobalOptions;
  public
    function Parsing(Code: TP_String): Boolean;

    function FindConst(cntName: TP_String; InclUnit, InclSelfImp: Boolean; SearchedUnitList: TCore_ListForObj): TConstDecl; overload;
    function FindConst(cntName: TP_String; InclUnit, InclSelfImp: Boolean): TConstDecl; overload;

    function FindType(typName: TP_String; InclUnit, InclSelfImp: Boolean; SearchedUnitList: TCore_ListForObj): TTypeDecl; overload;
    function FindType(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeDecl; overload;
    function FindOverType(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeDecl;
    function FindTypeVar(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeVarDecl;
  end;

  { Converts a 1-based character offset into 1-based line and column numbers.
    Shared by the diagnostic collector and the standalone syntax checker so both
    report identical positions. #10 starts a new line; #13 is ignored, matching
    TTextParsing.GetPoint. }
  procedure ZPS_Text_Pos_To_Line_Col(const AText: TP_String; APos: Integer;
    out ALine, ACol: Integer);

implementation

uses Z.PascalScript.PascalStruct, Z.Status, Z.Expression;

constructor TParsingBase.Create;
begin
  inherited Create;
end;

procedure TParsingBase.ReleaseSelf;
begin
  DisposeObject(Self);
end;

constructor TIncludeList.Create(AOwner: TIncludeStruct);
begin
  inherited Create;
  Owner := AOwner;
  FList := TCore_ListForObj.Create;
end;

destructor TIncludeList.Destroy;
begin
  DisposeObject(FList);
  inherited Destroy;
end;

function TIncludeList.Count: Integer;
begin
  Result := FList.Count;
end;

function TIncludeList.GetItems(index: Integer): TParsingEngine;
begin
  Result := TParsingEngine(FList[index]);
end;

function TIncludeList.AddIncludeUnit(uName: TP_String): Boolean;
var
  pe: TParsingEngine;
  eng: TParsingEngine;
begin
  Result := False;
  eng := Owner.OwnerParsingEngine;
  if (eng = nil) or (eng.Global = nil) then
      Exit;

  if Owner is THeaderIncludeStruct then
      pe := eng.AddHeaderUnit(uName)
  else if Owner is TImpIncludeStruct then
      pe := eng.AddImpUnit(uName)
  else
      pe := nil;

  if pe <> nil then
    begin
      { A cached unit is returned for every repeated uses reference and for
        cyclic units. Adding it again would duplicate the same parser in the
        include list, so every later lookup would scan the same declarations
        repeatedly and the list could grow without bound. }
      if FList.IndexOf(pe) < 0 then
          FList.Add(pe);
    end;

  Result := not eng.Global.Aborted;
end;

procedure TIncludeList.Clear;
begin
  FList.Clear;
end;

function TIncludeList.Exists(uName: TP_String): Boolean;
var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    if uName.Same(Items[i].CodeStruct.Name) then
        Exit(True);
  Exit(False);
end;

constructor TConstDecl.Create(AOwner: TConstDeclList);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  TypeDecl := '';
  ValueType := nil;
  Value := '';
  ValueTextDecl := '';
  bPos := -1;
  ePos := -1;
end;

destructor TConstDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TConstDeclList.Create(AOwner: TConstStruct);
begin
  inherited Create;
  Owner := AOwner;
  FList := THashObjectList.Create(True);
end;

destructor TConstDeclList.Destroy;
begin
  DisposeObject(FList);
  inherited Destroy;
end;

procedure TConstDeclList.AddConstDecl(Obj: TConstDecl);
begin
  FList.Add(Obj.Name.Text, Obj);
end;

function TConstDeclList.GetDecl(DeclName: TP_String): TConstDecl;
begin
  Result := TConstDecl(FList[DeclName.Text]);
end;

constructor TVarDecl.Create(AOwner: TVarDeclList);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  TypeDecl := '';
  ValueType := nil;
  InitValue := '';
  InitValueDecl := '';
  OperationDecl := '';
  AbsoluteTarget := '';
  IsOpenArray := False;
  bPos := -1;
  ePos := -1;
end;

destructor TVarDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TVarDeclList.Create(AOwner: TVarStruct);
begin
  inherited Create;
  Owner := AOwner;
  FList := THashObjectList.Create(True);
end;

destructor TVarDeclList.Destroy;
begin
  DisposeObject(FList);
  inherited Destroy;
end;

procedure TVarDeclList.AddVarDecl(Obj: TVarDecl);
begin
  FList.Add(Obj.Name.Text, Obj);
end;

function TVarDeclList.GetDecl(Name: TP_String): TVarDecl;
begin
  Result := TVarDecl(FList[Name.Text]);
end;

constructor TCodeBlock.Create(AOwner: TParsingBase);
begin
  inherited Create;
  Owner := AOwner;
  Parsed := False;
  Body := nil;
end;

destructor TCodeBlock.Destroy;
begin
  DisposeObject(Body);
  inherited Destroy;
end;

constructor TMethodDecl.Create(AOwner: TMethodList);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  ReturnDecl := nil;
  ParamList := TMethod_VarStruct.Create(Self);
  LocalVarList := TMethod_VarStruct.Create(Self);
  CodeBlock := TCodeBlock.Create(Self);
  ConstContainer := TMethod_ConstStruct.Create(Self);
  TypeContainer := TMethod_TypeStruct.Create(Self);
  MethodContainder := TMethod_MethodStruct.Create(Self);
end;

destructor TMethodDecl.Destroy;
begin
  if ReturnDecl <> nil then
      DisposeObject(ReturnDecl);
  ReturnDecl := nil;
  ParamList.ReleaseSelf;
  LocalVarList.ReleaseSelf;
  CodeBlock.ReleaseSelf;
  ConstContainer.ReleaseSelf;
  TypeContainer.ReleaseSelf;
  MethodContainder.ReleaseSelf;
  inherited Destroy;
end;

constructor TMethodList.Create(AOwner: TMethodStruct);
begin
  inherited Create;
  Owner := AOwner;
  FList := THashObjectList.Create(True);
end;

destructor TMethodList.Destroy;
begin
  DisposeObject(FList);
  inherited Destroy;
end;

procedure TMethodList.MergeDefaultProc(const Name_: PSystemString;
  Obj_: TCore_Object);
var
  d, od: TVarDecl;
begin
  d := TVarDecl(Obj_);
  if (FMergeOld = nil) or (d.InitValueDecl.Text <> '') then
      Exit;
  od := FMergeOld.ParamList.VarList.Decl[d.Name];
  if (od <> nil) and (od.InitValueDecl.Text <> '') then
    begin
      d.InitValueDecl := od.InitValueDecl;
      d.InitValue := od.InitValue;
    end;
end;

procedure TMethodList.MergeFromProc(const Name_: PSystemString;
  Obj_: TCore_Object);
var
  hmd, imd: TMethodDecl;
begin
  hmd := TMethodDecl(Obj_);
  imd := FMergeTarget.GetDecl(hmd.Name);
  if imd = nil then
      Exit;
  FMergeOld := hmd;
  try
    imd.ParamList.VarList.FList.ProgressM(MergeDefaultProc);
  finally
    FMergeOld := nil;
  end;
end;

procedure TMethodList.MergeDefaultsFrom(AOther: TMethodList);
begin
  if (AOther = nil) or (AOther = Self) then
      Exit;
  FMergeTarget := Self;
  try
    AOther.FList.ProgressM(MergeFromProc);
  finally
    FMergeTarget := nil;
  end;
end;

procedure TMethodList.AddMethodDecl(Obj: TMethodDecl);
var
  old: TMethodDecl;
begin
  old := GetDecl(Obj.Name);
  if (old <> nil) and (old <> Obj) then
    begin
      { Implementation signatures normally omit the default values written in
        the interface declaration. Copy them by parameter name before the new
        declaration replaces the old one. }
      FMergeOld := old;
      try
        Obj.ParamList.VarList.FList.ProgressM(MergeDefaultProc);
      finally
        FMergeOld := nil;
      end;
    end;
  FList.Add(Obj.Name.Text, Obj);
end;

function TMethodList.GetDecl(Name: TP_String): TMethodDecl;
begin
  Result := TMethodDecl(FList[Name.Text]);
end;

constructor TTypeDecl.Create(AOwner: TTypeList);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  DeclText := '';
  bPos := -1;
  ePos := -1;
end;

destructor TTypeDecl.Destroy;
begin
  inherited Destroy;
end;

function TTypeStringDecl.ConverValue(v: Variant): Variant;
begin
  Result := VarToStr(v);
end;

function TTypeCharDecl.ConverValue(v: Variant): Variant;
begin
  Result := VarToStr(v);
end;

function TTypeBoolDecl.ConverValue(v: Variant): Variant;
begin
  Result := Boolean(v);
end;

function TTypeByteDecl.ConverValue(v: Variant): Variant;
begin
  Result := Byte(v);
end;

function TTypeShortIntDecl.ConverValue(v: Variant): Variant;
begin
  Result := ShortInt(v);
end;

function TTypeWordDecl.ConverValue(v: Variant): Variant;
begin
  Result := Word(v);
end;

function TTypeSmallIntDecl.ConverValue(v: Variant): Variant;
begin
  Result := SmallInt(v);
end;

function TTypeCardinalDecl.ConverValue(v: Variant): Variant;
begin
  Result := Cardinal(v);
end;

function TTypeIntDecl.ConverValue(v: Variant): Variant;
begin
  Result := Integer(v);
end;

function TTypeInt64Decl.ConverValue(v: Variant): Variant;
begin
  Result := Int64(v);
end;

function TTypeUInt64Decl.ConverValue(v: Variant): Variant;
begin
  Result := UInt64(v);
end;

function TTypeSingleDecl.ConverValue(v: Variant): Variant;
begin
  Result := Single(v);
end;

function TTypeDoubleDecl.ConverValue(v: Variant): Variant;
begin
  Result := Double(v);
end;

function TTypeCurrencyDecl.ConverValue(v: Variant): Variant;
begin
  Result := Currency(v);
end;

function TTypeVariantDecl.ConverValue(v: Variant): Variant;
begin
  Result := v;
end;

constructor TTypePointerDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  LinkDecl := '';
  Link := nil;
end;

destructor TTypePointerDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TTypeArrayDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  ElementDecl := '';
  ElementType := nil;
  LowBound := 0;
  HighBound := -1;
  IsDynamic := True;
end;

constructor TTypeEnumDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  SetLength(Names, 0);
  SetLength(Values, 0);
end;

destructor TTypeEnumDecl.Destroy;
begin
  SetLength(Names, 0);
  SetLength(Values, 0);
  inherited Destroy;
end;

function TTypeEnumDecl.IndexOf(const AName: TP_String): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to Length(Names) - 1 do
    if Names[i].Same(AName) then
        Exit(i);
end;

destructor TTypeArrayDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TTypeSetDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  ElementDecl := '';
  ElementType := nil;
end;

destructor TTypeSetDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TTypeSubRangeDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  LowValue := 0;
  HighValue := 0;
  BaseDecl := '';
end;

destructor TTypeSubRangeDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TTypeLinkDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  LinkDecl := '';
  Link := nil;
end;

destructor TTypeLinkDecl.Destroy;
begin
  inherited Destroy;
end;

constructor TClassMember.Create(AOwner: TTypeClassDecl);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  DeclText := '';
  Visibility := cmvPublic;
  bPos := -1;
  ePos := -1;
end;

destructor TClassMember.Destroy;
begin
  inherited Destroy;
end;

constructor TClassMemberField.Create(AOwner: TTypeClassDecl);
begin
  inherited Create(AOwner);
  TypeDecl := '';
  ValueType := nil;
  InitValue := Null;
  IsClassVar := False;
end;

constructor TClassMemberProperty.Create(AOwner: TTypeClassDecl);
begin
  inherited Create(AOwner);
  TypeDecl := '';
  IndexType := '';
  ValueType := nil;
  ReadDecl := '';
  WriteDecl := '';
  IsClassProperty := False;
  NativeIndexed := False;
  NativeGetter := nil;
  NativeSetter := nil;
end;

constructor TClassMethod.Create(AOwner: TTypeClassDecl);
begin
  inherited Create(AOwner);
  ReturnDecl := nil;
  ParamList := TClassMethod_VarStruct.Create(Self);
  ImplParamList := TClassMethod_VarStruct.Create(Self);
  LocalVarList := TClassMethod_VarStruct.Create(Self);
  ClassMethodTypes := [];
  CodeBlock := TCodeBlock.Create(Self);
  Implemented := False;
  NativeHandler := nil;
  SetLength(NativeParamKinds, 0);
  NativeReturnKind := zvVoid;
  ConstContainer := TClassMethod_ConstStruct.Create(Self);
  TypeContainer := TClassMethod_TypeStruct.Create(Self);
  MethodContainder := TClassMethod_MethodStruct.Create(Self);
end;

destructor TClassMethod.Destroy;
begin
  if ReturnDecl <> nil then
      DisposeObject(ReturnDecl);
  ReturnDecl := nil;
  ParamList.ReleaseSelf;
  ImplParamList.ReleaseSelf;
  LocalVarList.ReleaseSelf;
  CodeBlock.ReleaseSelf;
  ConstContainer.ReleaseSelf;
  TypeContainer.ReleaseSelf;
  MethodContainder.ReleaseSelf;
  inherited Destroy;
end;

constructor TTypeClassDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  InheritedDecl := nil;
  Parpared := True;
  HostClass := nil;
  IsHostClass := False;
  IsGeneric := False;
  IsClassHelper := False;
  NativeInfo := nil;
  FList := THashObjectList.Create(False);
  Overloads := TCore_ObjectList.Create(True);
  DefaultProperty := nil;
end;

destructor TTypeClassDecl.Destroy;
begin
  DisposeObject(FList);
  DisposeObject(Overloads);
  inherited Destroy;
end;

procedure TTypeClassDecl.Add(Obj: TClassMember);
begin
  if Obj = nil then
      Exit;
  Overloads.Add(Obj);
  if FList[Obj.Name.Text] = nil then
      FList.Add(Obj.Name.Text, Obj);
end;

function TTypeClassDecl.GetMember(DeclName: TP_String): TClassMember;
begin
  Result := TClassMember(FList[DeclName.Text]);
end;

constructor TTypeRecordDecl.Create(AOwner: TTypeList);
begin
  inherited Create(AOwner);
  VarList := TRecord_VarStruct.Create(Self);
  Methods := THashObjectList.Create(True);
end;

destructor TTypeRecordDecl.Destroy;
begin
  DisposeObject(Methods);
  VarList.ReleaseSelf;
  inherited Destroy;
end;

procedure TTypeRecordDecl.AddMethod(AMethod: TClassMethod);
begin
  if AMethod <> nil then
      Methods.Add(AMethod.Name.Text, AMethod);
end;

function TTypeRecordDecl.FindMethod(const AName: TP_String): TClassMethod;
begin
  Result := TClassMethod(Methods[AName.Text]);
end;

constructor TTypeList.Create(AOwner: TTypeStruct);
begin
  inherited Create;
  Owner := AOwner;
  FList := THashObjectList.Create(True);
  { Pascal identifiers are case-insensitive. Without this, a declaration such
    as "HPALETTE" is invisible to a reference spelled "HPalette", which breaks
    otherwise valid VCL/RTL units. }
  FList.IgnoreCase := True;
  FInternalList := TCore_ListForObj.Create;
end;

destructor TTypeList.Destroy;
var
  i: Integer;
begin
  DisposeObject(FList);
  for i := 0 to FInternalList.Count - 1 do
    begin
      try
          DisposeObject(FInternalList[i]);
      except
      end;
    end;
  DisposeObject(FInternalList);
  inherited Destroy;
end;

function TTypeList.GetDecl(Name: TP_String): TTypeDecl;
begin
  Result := TTypeDecl(FList[Name.Text]);
end;

procedure TTypeList.AddTypeDecl(Obj: TTypeDecl);
begin
  if Obj.Name = '' then
      FInternalList.Add(Obj)
  else
      FList.Add(Obj.Name.Text, Obj);
end;

function TIncludeStruct.OwnerParsingEngine: TParsingEngine;
begin
  if InHeader then
      Result := THeaderIncludeStruct(Self).Owner.Owner.Owner
  else if InImp then
      Result := TImpIncludeStruct(Self).Owner.Owner.Owner
  else
      Result := nil;
end;

function TIncludeStruct.InHeader: Boolean;
begin
  Result := Self is THeaderIncludeStruct;
end;

function TIncludeStruct.InImp: Boolean;
begin
  Result := Self is TImpIncludeStruct;
end;

function TConstStruct.OwnerParsingEngine: TParsingEngine;
begin
  if Self is TMethod_ConstStruct then
      Result := TMethod_ConstStruct(Self).Owner.Owner.Owner.OwnerParsingEngine
  else if Self is TClassMethod_ConstStruct then
      Result := TClassMethod_ConstStruct(Self).Owner.Owner.Owner.Owner.OwnerParsingEngine
  else if Self is THeaderConstStruct then
      Result := THeaderConstStruct(Self).Owner.Owner.Owner
  else if Self is TImpConstStruct then
      Result := TImpConstStruct(Self).Owner.Owner.Owner
  else
      Result := nil;
end;

function TConstStruct.InHeader: Boolean;
begin
  if Self is TMethod_ConstStruct then
      Result := TMethod_ConstStruct(Self).Owner.Owner.Owner.InHeader
  else if Self is TClassMethod_ConstStruct then
      Result := TClassMethod_ConstStruct(Self).Owner.Owner.Owner.Owner.InHeader
  else if Self is THeaderConstStruct then
      Result := True
  else if Self is TImpConstStruct then
      Result := False
  else
      Result := False;
end;

function TConstStruct.InImp: Boolean;
begin
  if Self is TMethod_ConstStruct then
      Result := TMethod_ConstStruct(Self).Owner.Owner.Owner.InImp
  else if Self is TClassMethod_ConstStruct then
      Result := TClassMethod_ConstStruct(Self).Owner.Owner.Owner.Owner.InImp
  else if Self is THeaderConstStruct then
      Result := False
  else if Self is TImpConstStruct then
      Result := True
  else
      Result := False;
end;

function TConstStruct.InMethod: Boolean;
begin
  if Self is TMethod_ConstStruct then
      Result := True
  else if Self is TClassMethod_ConstStruct then
      Result := False
  else if Self is THeaderConstStruct then
      Result := False
  else if Self is TImpConstStruct then
      Result := False
  else
      Result := False;
end;

function TConstStruct.InClassMethod: Boolean;
begin
  if Self is TMethod_ConstStruct then
      Result := TMethod_ConstStruct(Self).Owner.Owner.Owner.InClassMethod
  else if Self is TClassMethod_ConstStruct then
      Result := True
  else if Self is THeaderConstStruct then
      Result := False
  else if Self is TImpConstStruct then
      Result := True
  else
      Result := False;
end;

function TVarStruct.OwnerParsingEngine: TParsingEngine;
begin
  if Self is TMethod_VarStruct then
      Result := TMethod_VarStruct(Self).Owner.Owner.Owner.OwnerParsingEngine
  else if Self is TClassMethod_VarStruct then
      Result := TClassMethod_VarStruct(Self).Owner.Owner.Owner.Owner.OwnerParsingEngine
  else if Self is TRecord_VarStruct then
      Result := TRecord_VarStruct(Self).Owner.Owner.Owner.OwnerParsingEngine
  else if Self is THeaderVarStruct then
      Result := THeaderVarStruct(Self).Owner.Owner.Owner
  else if Self is TImpVarStruct then
      Result := TImpVarStruct(Self).Owner.Owner.Owner
  else
      Result := nil;
end;

function TVarStruct.InHeader: Boolean;
begin
  if Self is TMethod_VarStruct then
      Result := TMethod_VarStruct(Self).Owner.Owner.Owner.InHeader
  else if Self is TClassMethod_VarStruct then
      Result := TClassMethod_VarStruct(Self).Owner.Owner.Owner.Owner.InHeader
  else if Self is TRecord_VarStruct then
      Result := TRecord_VarStruct(Self).Owner.Owner.Owner.InHeader
  else if Self is THeaderVarStruct then
      Result := True
  else if Self is TImpVarStruct then
      Result := False
  else
      Result := False;
end;

function TVarStruct.InImp: Boolean;
begin
  if Self is TMethod_VarStruct then
      Result := TMethod_VarStruct(Self).Owner.Owner.Owner.InImp
  else if Self is TClassMethod_VarStruct then
      Result := TClassMethod_VarStruct(Self).Owner.Owner.Owner.Owner.InImp
  else if Self is TRecord_VarStruct then
      Result := TRecord_VarStruct(Self).Owner.Owner.Owner.InImp
  else if Self is THeaderVarStruct then
      Result := False
  else if Self is TImpVarStruct then
      Result := True
  else
      Result := False;
end;

function TVarStruct.InMethod: Boolean;
begin
  if Self is TMethod_VarStruct then
      Result := True
  else if Self is TClassMethod_VarStruct then
      Result := False
  else if Self is TRecord_VarStruct then
      Result := False
  else if Self is THeaderVarStruct then
      Result := False
  else if Self is TImpVarStruct then
      Result := False
  else
      Result := False;
end;

function TVarStruct.InClassMethod: Boolean;
begin
  if Self is TMethod_VarStruct then
      Result := TMethod_VarStruct(Self).Owner.Owner.Owner.InClassMethod
  else if Self is TClassMethod_VarStruct then
      Result := True
  else if Self is TRecord_VarStruct then
      Result := False
  else if Self is THeaderVarStruct then
      Result := False
  else if Self is TImpVarStruct then
      Result := True
  else
      Result := False;
end;

function TVarStruct.InRecord: Boolean;
begin
  if Self is TRecord_VarStruct then
      Result := True
  else
      Result := False;
end;

function TTypeStruct.OwnerParsingEngine: TParsingEngine;
begin
  if Self is TMethod_TypeStruct then
      Result := TMethod_TypeStruct(Self).Owner.Owner.Owner.OwnerParsingEngine
  else if Self is TClassMethod_TypeStruct then
      Result := TClassMethod_TypeStruct(Self).Owner.Owner.Owner.Owner.OwnerParsingEngine
  else if Self is THeaderTypeStruct then
      Result := THeaderTypeStruct(Self).Owner.Owner.Owner
  else if Self is TImpTypeStruct then
      Result := TImpTypeStruct(Self).Owner.Owner.Owner
  else
      Result := nil;
end;

function TTypeStruct.InHeader: Boolean;
begin
  if Self is TMethod_TypeStruct then
      Result := TMethod_TypeStruct(Self).Owner.Owner.Owner.InHeader
  else if Self is TClassMethod_TypeStruct then
      Result := TClassMethod_TypeStruct(Self).Owner.Owner.Owner.Owner.InHeader
  else if Self is THeaderTypeStruct then
      Result := True
  else if Self is TImpTypeStruct then
      Result := False
  else
      Result := False;
end;

function TTypeStruct.InImp: Boolean;
begin
  if Self is TMethod_TypeStruct then
      Result := TMethod_TypeStruct(Self).Owner.Owner.Owner.InImp
  else if Self is TClassMethod_TypeStruct then
      Result := TClassMethod_TypeStruct(Self).Owner.Owner.Owner.Owner.InImp
  else if Self is THeaderTypeStruct then
      Result := False
  else if Self is TImpTypeStruct then
      Result := True
  else
      Result := False;
end;

function TTypeStruct.InMethod: Boolean;
begin
  if Self is TMethod_TypeStruct then
      Result := True
  else if Self is TClassMethod_TypeStruct then
      Result := False
  else if Self is THeaderTypeStruct then
      Result := False
  else if Self is TImpTypeStruct then
      Result := False
  else
      Result := False;
end;

function TTypeStruct.InClassMethod: Boolean;
begin
  if Self is TMethod_TypeStruct then
      Result := TMethod_TypeStruct(Self).Owner.Owner.Owner.InClassMethod
  else if Self is TClassMethod_TypeStruct then
      Result := True
  else if Self is THeaderTypeStruct then
      Result := False
  else if Self is TImpTypeStruct then
      Result := True
  else
      Result := False;
end;

function TMethodStruct.OwnerParsingEngine: TParsingEngine;
begin
  if Self is TMethod_MethodStruct then
      Result := TMethod_MethodStruct(Self).Owner.Owner.Owner.OwnerParsingEngine
  else if Self is TClassMethod_MethodStruct then
      Result := TClassMethod_MethodStruct(Self).Owner.Owner.Owner.Owner.OwnerParsingEngine
  else if Self is THeaderMethodStruct then
      Result := THeaderMethodStruct(Self).Owner.Owner.Owner
  else if Self is TImpMethodStruct then
      Result := TImpMethodStruct(Self).Owner.Owner.Owner
  else
      Result := nil;
end;

function TMethodStruct.InHeader: Boolean;
begin
  if Self is TMethod_MethodStruct then
      Result := TMethod_MethodStruct(Self).Owner.Owner.Owner.InHeader
  else if Self is TClassMethod_MethodStruct then
      Result := TClassMethod_MethodStruct(Self).Owner.Owner.Owner.Owner.InHeader
  else if Self is THeaderMethodStruct then
      Result := True
  else if Self is TImpMethodStruct then
      Result := False
  else
      Result := False;
end;

function TMethodStruct.InImp: Boolean;
begin
  if Self is TMethod_MethodStruct then
      Result := TMethod_MethodStruct(Self).Owner.Owner.Owner.InImp
  else if Self is TClassMethod_MethodStruct then
      Result := TClassMethod_MethodStruct(Self).Owner.Owner.Owner.Owner.InImp
  else if Self is THeaderMethodStruct then
      Result := False
  else if Self is TImpMethodStruct then
      Result := True
  else
      Result := False;
end;

function TMethodStruct.InMethod: Boolean;
begin
  if Self is TMethod_MethodStruct then
      Result := True
  else if Self is TClassMethod_MethodStruct then
      Result := False
  else if Self is THeaderMethodStruct then
      Result := False
  else if Self is TImpMethodStruct then
      Result := False
  else
      Result := False;
end;

function TMethodStruct.InClassMethod: Boolean;
begin
  if Self is TMethod_MethodStruct then
      Result := TMethod_MethodStruct(Self).Owner.Owner.Owner.InClassMethod
  else if Self is TClassMethod_MethodStruct then
      Result := True
  else if Self is THeaderMethodStruct then
      Result := False
  else if Self is TImpMethodStruct then
      Result := True
  else
      Result := False;
end;

constructor TRecord_VarStruct.Create(AOwner: TTypeRecordDecl);
begin
  inherited Create;
  Owner := AOwner;
  VarList := TVarDeclList.Create(Self);
end;

destructor TRecord_VarStruct.Destroy;
begin
  VarList.ReleaseSelf;
  inherited Destroy;
end;

constructor TMethod_ConstStruct.Create(AOwner: TMethodDecl);
begin
  inherited Create;
  Owner := AOwner;
  ConstList := TConstDeclList.Create(Self);
end;

destructor TMethod_ConstStruct.Destroy;
begin
  ConstList.ReleaseSelf;
  inherited Destroy;
end;

constructor TMethod_VarStruct.Create(AOwner: TMethodDecl);
begin
  inherited Create;
  Owner := AOwner;
  VarList := TVarDeclList.Create(Self);
end;

destructor TMethod_VarStruct.Destroy;
begin
  VarList.ReleaseSelf;
  inherited;
end;

constructor TMethod_TypeStruct.Create(AOwner: TMethodDecl);
begin
  inherited Create;
  Owner := AOwner;
  TypeList := TTypeList.Create(Self);
end;

destructor TMethod_TypeStruct.Destroy;
begin
  TypeList.ReleaseSelf;
  inherited;
end;

constructor TMethod_MethodStruct.Create(AOwner: TMethodDecl);
begin
  inherited Create;
  Owner := AOwner;
  MethodList := TMethodList.Create(Self);
end;

destructor TMethod_MethodStruct.Destroy;
begin
  MethodList.ReleaseSelf;
  inherited;
end;

constructor TClassMethod_ConstStruct.Create(AOwner: TClassMethod);
begin
  inherited Create;
  Owner := AOwner;
  ConstList := TConstDeclList.Create(Self);
end;

destructor TClassMethod_ConstStruct.Destroy;
begin
  ConstList.ReleaseSelf;
  inherited Destroy;
end;

constructor TClassMethod_VarStruct.Create(AOwner: TClassMethod);
begin
  inherited Create;
  Owner := AOwner;
  VarList := TVarDeclList.Create(Self);
end;

destructor TClassMethod_VarStruct.Destroy;
begin
  VarList.ReleaseSelf;
  inherited;
end;

constructor TClassMethod_TypeStruct.Create(AOwner: TClassMethod);
begin
  inherited Create;
  Owner := AOwner;
  TypeList := TTypeList.Create(Self);
end;

destructor TClassMethod_TypeStruct.Destroy;
begin
  TypeList.ReleaseSelf;
  inherited;
end;

constructor TClassMethod_MethodStruct.Create(AOwner: TClassMethod);
begin
  inherited Create;
  Owner := AOwner;
  MethodList := TMethodList.Create(Self);
end;

destructor TClassMethod_MethodStruct.Destroy;
begin
  MethodList.ReleaseSelf;
  inherited;
end;

constructor THeaderIncludeStruct.Create(AOwner: THeaderStruct);
begin
  inherited Create;
  Owner := AOwner;
  IncludeList := TIncludeList.Create(Self);
end;

destructor THeaderIncludeStruct.Destroy;
begin
  IncludeList.ReleaseSelf;
  inherited Destroy;
end;

constructor THeaderConstStruct.Create(AOwner: THeaderStruct);
begin
  inherited Create;
  Owner := AOwner;
  ConstList := TConstDeclList.Create(Self);
end;

destructor THeaderConstStruct.Destroy;
begin
  ConstList.ReleaseSelf;
  inherited Destroy;
end;

constructor THeaderVarStruct.Create(AOwner: THeaderStruct);
begin
  inherited Create;
  Owner := AOwner;
  VarList := TVarDeclList.Create(Self);
end;

destructor THeaderVarStruct.Destroy;
begin
  VarList.ReleaseSelf;
  inherited Destroy;
end;

constructor THeaderTypeStruct.Create(AOwner: THeaderStruct);
begin
  inherited Create;
  Owner := AOwner;
  TypeList := TTypeList.Create(Self);
end;

destructor THeaderTypeStruct.Destroy;
begin
  TypeList.ReleaseSelf;
  inherited Destroy;
end;

constructor THeaderMethodStruct.Create(AOwner: THeaderStruct);
begin
  inherited Create;
  Owner := AOwner;
  MethodList := TMethodList.Create(Self);
end;

destructor THeaderMethodStruct.Destroy;
begin
  MethodList.ReleaseSelf;
  inherited Destroy;
end;

constructor THeaderStruct.Create(AOwner: TCodeStruct);
begin
  inherited Create;
  Owner := AOwner;
  IncludeContainer := THeaderIncludeStruct.Create(Self);
  ConstContainer := THeaderConstStruct.Create(Self);
  VarContainer := THeaderVarStruct.Create(Self);
  TypeContainer := THeaderTypeStruct.Create(Self);
  MethodContainder := THeaderMethodStruct.Create(Self);
end;

destructor THeaderStruct.Destroy;
begin
  IncludeContainer.ReleaseSelf;
  ConstContainer.ReleaseSelf;
  VarContainer.ReleaseSelf;
  TypeContainer.ReleaseSelf;
  MethodContainder.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpIncludeStruct.Create(AOwner: TImpStruct);
begin
  inherited Create;
  Owner := AOwner;
  IncludeList := TIncludeList.Create(Self);
end;

destructor TImpIncludeStruct.Destroy;
begin
  IncludeList.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpConstStruct.Create(AOwner: TImpStruct);
begin
  inherited Create;
  Owner := AOwner;
  ConstList := TConstDeclList.Create(Self);
end;

destructor TImpConstStruct.Destroy;
begin
  ConstList.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpVarStruct.Create(AOwner: TImpStruct);
begin
  inherited Create;
  Owner := AOwner;
  VarList := TVarDeclList.Create(Self);
end;

destructor TImpVarStruct.Destroy;
begin
  VarList.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpTypeStruct.Create(AOwner: TImpStruct);
begin
  inherited Create;
  Owner := AOwner;
  TypeList := TTypeList.Create(Self);
end;

destructor TImpTypeStruct.Destroy;
begin
  TypeList.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpMethodStruct.Create(AOwner: TImpStruct);
begin
  inherited Create;
  Owner := AOwner;
  MethodList := TMethodList.Create(Self);
end;

destructor TImpMethodStruct.Destroy;
begin
  MethodList.ReleaseSelf;
  inherited Destroy;
end;

constructor TImpStruct.Create(AOwner: TCodeStruct);
begin
  inherited Create;
  Owner := AOwner;
  IncludeContainer := TImpIncludeStruct.Create(Self);
  ConstContainer := TImpConstStruct.Create(Self);
  VarContainer := TImpVarStruct.Create(Self);
  TypeContainer := TImpTypeStruct.Create(Self);
  MethodContainder := TImpMethodStruct.Create(Self);
end;

destructor TImpStruct.Destroy;
begin
  IncludeContainer.ReleaseSelf;
  ConstContainer.ReleaseSelf;
  VarContainer.ReleaseSelf;
  TypeContainer.ReleaseSelf;
  MethodContainder.ReleaseSelf;
  inherited Destroy;
end;

constructor TCodeStruct.Create(AOwner: TParsingEngine);
begin
  inherited Create;
  Owner := AOwner;
  Name := '';
  Header := THeaderStruct.Create(Self);
  Imp := TImpStruct.Create(Self);
end;

destructor TCodeStruct.Destroy;
begin
  Header.ReleaseSelf;
  Imp.ReleaseSelf;
  inherited Destroy;
end;

constructor TParsingGlobal.Create;
begin
  inherited Create;
  MainName := '';
  HeaderUnit := THashObjectList.Create(False);
  ImpUnit := THashObjectList.Create(False);
  MainUnit := nil;
  SysUnit := nil;
end;

destructor TParsingGlobal.Destroy;
begin
  if SysUnit <> nil then
      DisposeObject(SysUnit);
  SysUnit := nil;
  DisposeObject(HeaderUnit);
  DisposeObject(ImpUnit);
  inherited Destroy;
end;

function TParsingEngine.AddHeaderUnit(uName: TP_String): TParsingEngine;
{ Interface uses: resolves against the shared unit caches first, then asks
  OnGetFile to load source. A failed parse is removed from the cache so the
  unit is retried on the next reference rather than left half-registered. }
var
  ns: TCore_StringList;
  pe: TParsingEngine;
  TraceUnits: Boolean;
  StartTime: TDateTime;
begin
  Result := nil;
  TraceUnits := GetEnvironmentVariable('ZPS_TRACE_UNITS') <> '';

  if Global.MainName = uName then
    begin
      Result := Global.MainUnit;
      Exit;
    end;
  if CodeStruct.Name = uName then
    begin
      Result := Self;
      Exit;
    end;

  if Global.HeaderUnit.Exists(uName.Text) then
    begin
      Result := Global.HeaderUnit[uName.Text] as TParsingEngine;
      Exit;
    end;

  if Global.ImpUnit.Exists(uName.Text) then
    begin
      Result := Global.ImpUnit[uName.Text] as TParsingEngine;
      Exit;
    end;

  if not Assigned(OnGetFile) then
      Exit;

  ns := TCore_StringList.Create;
  OnGetFile(uName, ns);

  if Trim(ns.Text) = '' then
    begin
      if not TolerantUnitResolution then
          LastErrorText := 'unit source is empty: ' + uName.Text;
      DisposeObject(ns);
      Exit;
    end;

  pe := TParsingEngine.Create;
  pe.Global := Global;
  pe.OnGetFile := OnGetFile;
  pe.TolerantParsing := TolerantParsing;
  pe.CaptureTopLevelDecls := CaptureTopLevelDecls;
  if Global.MainUnit <> nil then
      Global.MainUnit.LoadedUnits.Add(pe);
  Global.HeaderUnit.Add(uName.Text, pe);
  if TraceUnits then
    begin
      StartTime := Now;
      WriteLn('DBGUNIT begin ', uName.Text, ' chars=', Length(ns.Text));
      {$IFDEF FPC}Flush(Output);{$ENDIF}
    end;
  if pe.InternalParsing(ns.Text) then
    begin
      Result := pe;
    end
  else
    begin
      Global.HeaderUnit.Delete(uName.Text);
    end;
  if TraceUnits then
    begin
      WriteLn('DBGUNIT end ', uName.Text, ' seconds=',
        FormatFloat('0.000', (Now - StartTime) * 86400.0), ' ok=', Result <> nil);
      {$IFDEF FPC}Flush(Output);{$ENDIF}
    end;
  DisposeObject(ns);
end;

function TParsingEngine.AddImpUnit(uName: TP_String): TParsingEngine;
{ Implementation uses shares the same cache as interface uses. Header-first
  lookup protects against a unit being loaded twice under both sections. }
var
  ns: TCore_StringList;
  pe: TParsingEngine;
begin
  Result := nil;

  if Global.MainName = uName then
    begin
      Result := Global.MainUnit;
      Exit;
    end;
  if CodeStruct.Name = uName then
    begin
      Result := Self;
      Exit;
    end;

  if Global.HeaderUnit.Exists(uName.Text) then
    begin
      Result := Global.HeaderUnit[uName.Text] as TParsingEngine;
      Exit;
    end;

  if Global.ImpUnit.Exists(uName.Text) then
    begin
      Result := Global.ImpUnit[uName.Text] as TParsingEngine;
      Exit;
    end;

  if not Assigned(OnGetFile) then
      Exit;

  ns := TCore_StringList.Create;
  OnGetFile(uName, ns);

  if Trim(ns.Text) = '' then
    begin
      if not TolerantUnitResolution then
          LastErrorText := 'unit source is empty: ' + uName.Text;
      DisposeObject(ns);
      Exit;
    end;

  pe := TParsingEngine.Create;
  pe.Global := Global;
  pe.OnGetFile := OnGetFile;
  pe.TolerantParsing := TolerantParsing;
  pe.CaptureTopLevelDecls := CaptureTopLevelDecls;
  if Global.MainUnit <> nil then
      Global.MainUnit.LoadedUnits.Add(pe);
  Global.ImpUnit.Add(uName.Text, pe);
  if pe.InternalParsing(ns.Text) then
    begin
      Result := pe;
    end
  else
    begin
      Global.ImpUnit.Delete(uName.Text);
    end;
  DisposeObject(ns);
end;

function TParsingEngine.InternalParsing(OriginText: TP_String): Boolean;
begin
  { Every parse starts from a clean CodeStruct. The system unit is inserted as
    an implicit include so built-in types are visible without a uses clause. }
  if CodeStruct <> nil then
      FreeAndNil(CodeStruct);
  CodeStruct := TCodeStruct.Create(Self);
  if Global.SysUnit <> nil then
      CodeStruct.Header.IncludeContainer.IncludeList.FList.Add(Global.SysUnit);

  Result := ParsingPascalCode(OriginText, Self);
  if Result then
      { Interface declarations may carry default parameter values while the
        implementation signature omits them; the runtime resolves the
        implementation method, so copy the defaults across now. }
      CodeStruct.Imp.MethodContainder.MethodList.MergeDefaultsFrom(
        CodeStruct.Header.MethodContainder.MethodList);
end;

function TParsingEngine.AddInternalType(typName: TP_String; typClass: TTypeDeclClass; typList: TTypeList): TTypeDecl;
var
  t: TTypeDecl;
begin
  Result := nil;
  if typList[typName] <> nil then
      Exit;
  t := typClass.Create(typList);
  t.Name := typName;
  t.DeclText := 'system';
  t.bPos := -1;
  t.ePos := -1;
  typList.AddTypeDecl(t);

  Result := t;
end;

function TParsingEngine.AddInternalTypeLink(typName, Link2TypName: TP_String; typList: TTypeList): TTypeDecl;
var
  t: TTypeLinkDecl;
  Link: TTypeDecl;
begin
  Result := nil;
  if typList[typName] <> nil then
      Exit;
  Link := FindOverType(typName, True, typList.Owner.InImp);
  if Link = nil then
      Exit;
  if typName.Same(Link2TypName) then
      Exit;

  t := TTypeLinkDecl.Create(typList);
  t.Name := typName;
  t.DeclText := 'system';
  t.bPos := -1;
  t.ePos := -1;
  t.LinkDecl := Link2TypName;
  t.Link := Link;
  typList.AddTypeDecl(t);

  Result := t;
end;

function TParsingEngine.AddInternalConst(cntName, cntTypName: TP_String; cntValue: Variant; cntList: TConstDeclList): TConstDecl;
var
  c: TConstDecl;
  t: TTypeDecl;
begin
  Result := nil;
  if cntList[cntName] <> nil then
      Exit;
  t := FindOverType(cntTypName, True, cntList.Owner.InImp);
  if not(t is TTypeVarDecl) then
      Exit;

  c := TConstDecl.Create(cntList);
  c.Name := cntName;
  c.TypeDecl := cntTypName;
  c.ValueType := TTypeVarDecl(t);
  c.Value := cntValue;
  c.ValueTextDecl := 'system';
  c.bPos := -1;
  c.ePos := -1;
  cntList.AddConstDecl(c);

  Result := c;
end;

function NativeKindTypeName(AKind: TZPSValueKind): string;
begin
  case AKind of
    zvInteger: Result := 'Integer';
    zvFloat: Result := 'Double';
    zvBoolean: Result := 'Boolean';
    zvString: Result := 'String';
    zvObject: Result := 'TObject';
    zvVariant: Result := 'Variant';
  else
    Result := '';
  end;
end;

function NativeHostMethodType(AKind: TZPSValueKind): string;
begin
  Result := NativeKindTypeName(AKind);
end;

procedure RegisterNativeHostMethod(AClass: TTypeClassDecl; AInfo: TZPSHostMethodInfo);
var
  meth: TClassMethod;
  d: TVarDecl;
  i: Integer;
  typeName: string;
begin
  { Materialize native host metadata as ordinary TClassMethod nodes so the
    parser and interpreter do not need a separate host-method lookup path. }
  if AClass.Member[TP_String(AInfo.Name)] <> nil then
      Exit;
  meth := TClassMethod.Create(AClass);
  meth.Name := AInfo.Name;
  meth.Implemented := True;
  meth.NativeHandler := AInfo.Handler;
  meth.NativeReturnKind := AInfo.ReturnKind;
  SetLength(meth.NativeParamKinds, AInfo.ParamCount);
  for i := 0 to AInfo.ParamCount - 1 do
      meth.NativeParamKinds[i] := AInfo.ParamKinds[i];
  if AInfo.IsConstructor then
      Include(meth.ClassMethodTypes, cmdConstructor);
  if AInfo.IsClassMethod then
      Include(meth.ClassMethodTypes, cmtClass);
  for i := 0 to AInfo.ParamCount - 1 do
    begin
      typeName := NativeHostMethodType(AInfo.ParamKinds[i]);
      if typeName = '' then
          Continue;
      d := TVarDecl.Create(meth.ParamList.VarList);
      if i < Length(AInfo.ParamNames) then
          d.Name := AInfo.ParamNames[i]
      else
          d.Name := 'A' + IntToStr(i);
      d.TypeDecl := typeName;
      meth.ParamList.VarList.AddVarDecl(d);
    end;
  typeName := NativeHostMethodType(AInfo.ReturnKind);
  if typeName <> '' then
    begin
      d := TVarDecl.Create(nil);
      d.Name := 'Result';
      d.TypeDecl := typeName;
      meth.ReturnDecl := d;
    end;
  AClass.Add(meth);
end;

procedure RegisterNativeHostProperty(AClass: TTypeClassDecl; AInfo: TZPSHostPropertyInfo);
var
  prop: TClassMemberProperty;
begin
  prop := TClassMemberProperty.Create(AClass);
  prop.Name := AInfo.Name;
  prop.TypeDecl := NativeKindTypeName(AInfo.ValueKind);
  prop.NativeGetter := AInfo.Getter;
  prop.NativeSetter := AInfo.Setter;
  prop.NativeIndexed := AInfo.IsIndexed;
  AClass.Add(prop);
  if AInfo.IsDefault then
      AClass.DefaultProperty := prop;
end;

function NativeVariantTypeName(const AValue: Variant): string;
begin
  if VarType(AValue) = varBoolean then
      Result := 'Boolean'
  else if VarIsOrdinal(AValue) then
      Result := 'Int64'
  else if VarIsFloat(AValue) then
      Result := 'Double'
  else if VarIsStr(AValue) then
      Result := 'String'
  else
      Result := 'Variant';
end;

procedure RegisterNativeHostEnums(TypeList: TTypeList; ARegistry: TZPSHostRegistry);
var
  i, j: Integer;
  info: TZPSHostEnumInfo;
  member: TZPSHostEnumMemberInfo;
  e: TTypeEnumDecl;
begin
  if (TypeList = nil) or (ARegistry = nil) then
      Exit;
  for i := 0 to ARegistry.Enums.Count - 1 do
    begin
      info := TZPSHostEnumInfo(ARegistry.Enums[i]);
      if (info.Name = '') or (TypeList.Decl[TP_String(info.Name)] <> nil) then
          Continue;
      e := TTypeEnumDecl.Create(TypeList);
      e.Name := info.Name;
      e.DeclText := 'native';
      e.bPos := -1;
      e.ePos := -1;
      SetLength(e.Names, info.Members.Count);
      SetLength(e.Values, info.Members.Count);
      for j := 0 to info.Members.Count - 1 do
        begin
          member := TZPSHostEnumMemberInfo(info.Members[j]);
          e.Names[j] := TP_String(member.Name);
          e.Values[j] := member.Value;
        end;
      TypeList.AddTypeDecl(e);
    end;
end;

procedure RegisterNativeHostClasses(TypeList: TTypeList; ARegistry: TZPSHostRegistry);
var
  classes: TCore_ObjectList;
  info: TZPSHostClassInfo;
  cd, baseCd: TTypeClassDecl;
  i, j: Integer;
  m: TZPSHostMethodInfo;
  p: TZPSHostPropertyInfo;
begin
  if (TypeList = nil) or (ARegistry = nil) then
      Exit;
  classes := TCore_ObjectList.Create(False);
  try
    for i := 0 to ARegistry.Count - 1 do
      begin
        info := ARegistry.GetClass(i);
        cd := TTypeClassDecl.Create(TypeList);
        cd.Name := info.Name;
        cd.DeclText := 'native';
        cd.bPos := -1;
        cd.ePos := -1;
        cd.HostClass := info.HostClass;
        cd.IsHostClass := True;
        cd.NativeInfo := info;
        TypeList.AddTypeDecl(cd);
        classes.Add(cd);
      end;
    for i := 0 to classes.Count - 1 do
      begin
        cd := TTypeClassDecl(classes[i]);
        info := cd.NativeInfo;
        if info.BaseName <> '' then
          begin
            baseCd := TTypeClassDecl(TypeList.Decl[TP_String(info.BaseName)]);
            if baseCd <> nil then
                cd.InheritedDecl := baseCd;
          end;
        for j := 0 to info.Methods.Count - 1 do
          begin
            m := TZPSHostMethodInfo(info.Methods[j]);
            RegisterNativeHostMethod(cd, m);
          end;
        for j := 0 to info.Properties.Count - 1 do
          begin
            p := TZPSHostPropertyInfo(info.Properties[j]);
            RegisterNativeHostProperty(cd, p);
          end;
      end;
  finally
    DisposeObject(classes);
  end;
end;

procedure TParsingEngine.InitGlobalOptions;
{ Builds the synthetic System unit: primitive aliases, integer/float widths,
  and built-in host classes. It is parsed like a normal unit so the regular
  type and const lookup paths work unchanged. }
var
  verCns: TConstDecl;
  g: TZPSHostGlobalInfo;
  i: Integer;

  VT: TTypeVarDecl;
  objClass, listClass: TTypeClassDecl;
begin
  CodeStruct := TCodeStruct.Create(Self);
  CodeStruct.Name := 'System';

  AddInternalType('String', TTypeStringDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Char', TTypeCharDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('AnsiChar', TTypeCharDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('WideChar', TTypeCharDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Boolean', TTypeBoolDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Bool', TTypeBoolDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Byte', TTypeByteDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('ShortInt', TTypeShortIntDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Word', TTypeWordDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('SmallInt', TTypeSmallIntDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('UInt', TTypeCardinalDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('DWORD', TTypeCardinalDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Cardinal', TTypeCardinalDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Integer', TTypeIntDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Int', TTypeIntDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Int64', TTypeInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('UInt64', TTypeUInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('QWORD', TTypeUInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  { Built-in scalar aliases are registered before user declarations, so a later
    'type X = NativeInt' reuses the same scalar instead of creating a second,
    incompatible numeric type with the same meaning. }
  AddInternalType('NativeInt', TTypeInt64Decl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('NativeInt', TTypeInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('NativeUInt', TTypeUInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('PtrInt', TTypeInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('PtrUInt', TTypeUInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('SizeInt', TTypeInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('SizeUInt', TTypeUInt64Decl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('LongInt', TTypeIntDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('LongWord', TTypeCardinalDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Int32', TTypeIntDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('UInt32', TTypeCardinalDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Int16', TTypeSmallIntDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('UInt16', TTypeWordDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Int8', TTypeShortIntDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('UInt8', TTypeByteDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Single', TTypeSingleDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Double', TTypeDoubleDecl, CodeStruct.Header.TypeContainer.TypeList);
  AddInternalType('Currency', TTypeCurrencyDecl, CodeStruct.Header.TypeContainer.TypeList);

  AddInternalType('Variant', TTypeVariantDecl, CodeStruct.Header.TypeContainer.TypeList);

  RegisterNativeHostClasses(CodeStruct.Header.TypeContainer.TypeList, NativeHostRegistry);
  RegisterNativeHostEnums(CodeStruct.Header.TypeContainer.TypeList, NativeHostRegistry);

  AddInternalConst('SystemVersion', 'String', '1.00.00', CodeStruct.Header.ConstContainer.ConstList);
  AddInternalConst('Pi', 'Double', Pi, CodeStruct.Header.ConstContainer.ConstList);
  AddInternalConst('MaxInt', 'Int64', High(Integer), CodeStruct.Header.ConstContainer.ConstList);
  AddInternalConst('MinInt', 'Int64', Low(Integer), CodeStruct.Header.ConstContainer.ConstList);

  { Host globals are materialized as ordinary System constants. This lets
    static expressions and runtime lookup use shim values without reading a
    used unit's source const table. AddInternalConst skips duplicates, so
    built-in System constants keep priority. }
  if NativeHostRegistry <> nil then
    for i := 0 to NativeHostRegistry.Globals.Count - 1 do
      begin
        g := TZPSHostGlobalInfo(NativeHostRegistry.Globals[i]);
        AddInternalConst(TP_String(g.Name), TP_String(NativeVariantTypeName(g.Value)),
          g.Value, CodeStruct.Header.ConstContainer.ConstList);
      end;
end;

constructor TParsingEngine.Create;
begin
  inherited Create;
  Global := nil;
  CodeStruct := nil;
  OnGetFile := nil;
  SysUnitRef := nil;
  LoadedUnits := TCore_ObjectList.Create(True);
  NativeHostRegistry := TZPSHostRegistry.Create;
  OwnsNativeHostRegistry := True;
  TolerantParsing := False;
  TolerantUnitResolution := False;
  CaptureTopLevelDecls := False;
  SyntaxCheckMode := False;
  SyntaxIssues := TCore_ObjectList.Create(True);
  RegisterBuiltinHost(NativeHostRegistry);
end;

destructor TParsingEngine.Destroy;
begin
  Global := nil;
  if CodeStruct <> nil then
      FreeAndNil(CodeStruct);
  if SysUnitRef <> nil then
      DisposeObject(SysUnitRef);
  SysUnitRef := nil;
  if OwnsNativeHostRegistry then
      DisposeObject(NativeHostRegistry);
  NativeHostRegistry := nil;
  if LoadedUnits <> nil then
      DisposeObject(LoadedUnits);
  LoadedUnits := nil;
  if SyntaxIssues <> nil then
      DisposeObject(SyntaxIssues);
  SyntaxIssues := nil;
  inherited Destroy;
end;

function TZPSSyntaxIssue.Description: string;
begin
  { A zero line means the parser had no usable offset for this diagnostic;
    printing "line 1, col 1" would point at the wrong place, so omit it. }
  if Line < 1 then
      Result := MessageText.Text
  else
      Result := Format('line %d, col %d: %s', [Line, Column, MessageText.Text]);
  if Fatal then
      Result := Result + ' (fatal)';
end;

procedure ZPS_Text_Pos_To_Line_Col(const AText: TP_String; APos: Integer;
  out ALine, ACol: Integer);
var
  i, limit: Integer;
  ch: TP_Char;
begin
  ALine := 1;
  ACol := 1;
  if AText.Text = '' then
      Exit;
  limit := APos;
  if limit > AText.Len then
      limit := AText.Len;
  { Column counts the offset within the current line: byte 1 of a line is
    column 1, so a newline increments the line and reset the column to 0 before
    the next character is counted. }
  for i := 1 to limit - 1 do
    begin
      ch := AText.Text[i];
      if ch = #10 then
        begin
          Inc(ALine);
          ACol := 1;
        end
      else if ch <> #13 then
          Inc(ACol);
    end;
end;

function TParsingEngine.AddSyntaxIssue(const AMsg: string; APos: Integer;
  AFatal: Boolean): TZPSSyntaxIssue;
var
  issue: TZPSSyntaxIssue;
  line, col: Integer;
begin
  if SyntaxIssues = nil then
      Exit(nil);
  issue := TZPSSyntaxIssue.Create;
  issue.MessageText := TP_String(AMsg);
  if APos < 1 then
      APos := 1;
  if (SourceText.Text <> '') and (APos > SourceText.Len) then
      APos := SourceText.Len;
  issue.Position := APos;
  issue.Fatal := AFatal;
  ZPS_Text_Pos_To_Line_Col(SourceText, APos, line, col);
  issue.Line := line;
  issue.Column := col;
  SyntaxIssues.Add(issue);
  Result := issue;
end;

function TParsingEngine.AddSyntaxIssueRaw(const AMsg: string;
  AFatal: Boolean): TZPSSyntaxIssue;
{ Records a diagnostic whose position is unknown (for example errors reported
  without an offset by declaration parsing). Line and Column stay 0 so the
  formatter prints the message alone instead of inventing a position. }
begin
  Result := nil;
  if SyntaxIssues = nil then
      Exit;
  Result := TZPSSyntaxIssue.Create;
  Result.MessageText := TP_String(AMsg);
  Result.Position := 0;
  Result.Line := 0;
  Result.Column := 0;
  Result.Fatal := AFatal;
  SyntaxIssues.Add(Result);
end;

function TParsingEngine.SyntaxIssueText: string;
var
  i: Integer;
begin
  Result := '';
  if SyntaxIssues = nil then
      Exit;
  for i := 0 to SyntaxIssues.Count - 1 do
    begin
      if Result <> '' then
          Result := Result + sLineBreak;
      Result := Result + TZPSSyntaxIssue(SyntaxIssues[i]).Description;
    end;
end;

procedure TParsingEngine.AddNativeHostClass(AInfo: TZPSHostClassInfo);
{ Registration must happen before Parsing; the parser materializes host
  metadata into TClassMethod entries, so later additions are not visible to
  an already parsed unit. }
begin
  if (NativeHostRegistry <> nil) and (AInfo <> nil) then
      NativeHostRegistry.AddClassInfo(AInfo);
end;

function TParsingEngine.FindNativeHostClass(const AName: TP_String): TZPSHostClassInfo;
begin
  if NativeHostRegistry <> nil then
      Result := NativeHostRegistry.FindClass(AName.Text)
  else
      Result := nil;
end;

function TParsingEngine.Parsing(Code: TP_String): Boolean;
begin
  { Parsing is one-shot per instance. Global lives only for the duration of
    this call; SysUnitRef escapes so later lookups can still see system types. }
  Result := False;
  LastErrorText := '';
  SourceText := Code;
  if SyntaxIssues <> nil then
      SyntaxIssues.Clear;
  if Global <> nil then
      Exit;

  if SysUnitRef <> nil then
    begin
      DisposeObject(SysUnitRef);
      SysUnitRef := nil;
    end;

  if LoadedUnits <> nil then
      LoadedUnits.Clear;

  Global := TParsingGlobal.Create;
  Global.Aborted := False;
  Global.MainUnit := Self;
  Global.SysUnit := TParsingEngine.Create;
  { The synthetic System parser must share the main registry. Release the
    registry created by its constructor first; otherwise that private registry
    (and every host metadata object inside it) is orphaned on each parse. }
  if Global.SysUnit.OwnsNativeHostRegistry and
    (Global.SysUnit.NativeHostRegistry <> nil) then
      DisposeObject(Global.SysUnit.NativeHostRegistry);
  Global.SysUnit.NativeHostRegistry := NativeHostRegistry;
  Global.SysUnit.OwnsNativeHostRegistry := False;

  try
    Global.SysUnit.InitGlobalOptions;
    Result := InternalParsing(Code);
    { A collected diagnostic always means "this source must not be loaded",
      even when error recovery let the scan reach the end of the file. }
    if (SyntaxIssues <> nil) and (SyntaxIssues.Count > 0) then
        Result := False;
  finally
    SysUnitRef := Global.SysUnit;
    Global.SysUnit := nil;
    Global.ReleaseSelf;
    Global := nil;
  end;
end;

function TParsingEngine.FindConst(cntName: TP_String; InclUnit, InclSelfImp: Boolean; SearchedUnitList: TCore_ListForObj): TConstDecl;
var
  allowUnits: Boolean;
  hostOnly: Boolean;

  function SearchInclUnit(icList: TIncludeList): TConstDecl;
  var
    i: Integer;
    pe: TParsingEngine;
  begin
    Result := nil;
    for i := icList.Count - 1 downto 0 do
      begin
        pe := icList[i];
        if (not allowUnits) and ((pe.CodeStruct = nil) or
          (not SameText(pe.CodeStruct.Name.Text, 'System'))) then
            Continue;
        if (allowUnits) and (SearchedUnitList.IndexOf(pe) >= 0) then
            Continue;

        Result := pe.FindConst(cntName, True, False, SearchedUnitList);
        if Result <> nil then
            Break;
      end;
  end;

begin
  Result := nil;
  if CodeStruct = nil then
      Exit;
  if (SearchedUnitList = nil) and (InclUnit) then
      Exit;

  { In host-only mode the shim registry is the sole source of imported
    symbols. The synthetic System unit carries the materialized host table;
    every other used unit's const table stays hidden. }
  hostOnly := (NativeHostRegistry <> nil) and
    NativeHostRegistry.HostOnlySymbols;
  allowUnits := InclUnit and (not hostOnly);

  if allowUnits then
      SearchedUnitList.Add(Self);

  if InclSelfImp then
    begin
      Result := CodeStruct.Imp.ConstContainer.ConstList[cntName];
      if Result <> nil then
          Exit;

      if hostOnly or (InclUnit and allowUnits) then
        begin
          Result := SearchInclUnit(CodeStruct.Imp.IncludeContainer.IncludeList);
          if Result <> nil then
              Exit;
        end;
    end;

  Result := CodeStruct.Header.ConstContainer.ConstList[cntName];
  if Result <> nil then
      Exit;

  if hostOnly or (InclUnit and allowUnits) then
    begin
      Result := SearchInclUnit(CodeStruct.Header.IncludeContainer.IncludeList);
      if Result <> nil then
          Exit;
    end;
end;

function TParsingEngine.FindConst(cntName: TP_String; InclUnit, InclSelfImp: Boolean): TConstDecl;
var
  L: TCore_ListForObj;
begin
  L := TCore_ListForObj.Create;
  Result := FindConst(cntName, InclUnit, InclSelfImp, L);
  DisposeObject(L);
end;

function TParsingEngine.FindType(typName: TP_String; InclUnit, InclSelfImp: Boolean; SearchedUnitList: TCore_ListForObj): TTypeDecl;
{ Pascal visibility order used here: implementation types before interface
  types, and local declarations before included units. SearchedUnitList breaks
  cycles when units reference each other. }
var
  s: string;
  p: Integer;
  allowUnits: Boolean;
  hostOnly: Boolean;

  function SearchInclUnit(icList: TIncludeList): TTypeDecl;
  var
    i: Integer;
    pe: TParsingEngine;
  begin
    Result := nil;
    for i := icList.Count - 1 downto 0 do
      begin
        pe := icList[i];
        if (not allowUnits) and ((pe.CodeStruct = nil) or
          (not SameText(pe.CodeStruct.Name.Text, 'System'))) then
            Continue;
        if (allowUnits) and (SearchedUnitList.IndexOf(pe) >= 0) then
            Continue;

        Result := pe.FindType(typName, True, False, SearchedUnitList);
        if (GetEnvironmentVariable('ZPS_TRACE_INCLUDE') <> '') and
          SameText(typName.Text, 'HPalette') then
            WriteLn('DBGINC unit=[', pe.CodeStruct.Name.Text, '] found=',
              Result <> nil);
        if Result <> nil then
            Break;
      end;
  end;

begin
  Result := nil;
  if CodeStruct = nil then
      Exit;
  if (SearchedUnitList = nil) and (InclUnit) then
      Exit;

  { Host-only mode resolves imported types exclusively from the shim
    registry. The synthetic System unit is the one include that carries the
    materialized host class/enum table; all other used units stay hidden. }
  hostOnly := (NativeHostRegistry <> nil) and
    NativeHostRegistry.HostOnlySymbols;
  allowUnits := InclUnit and (not hostOnly);

  { Unit-qualified references such as "System.UITypes.TColor" are common in
    VCL/RTL sources, but the index stores the unqualified type name. Fall back
    to the last segment before giving up. }
  if Pos('.', typName.Text) > 0 then
    begin
      s := typName.Text;
      p := Length(s);
      while (p > 0) and (s[p] <> '.') do
          Dec(p);
      if (p > 0) and (p < Length(s)) then
        begin
          Result := FindType(TP_String(Copy(s, p + 1, Length(s))),
            allowUnits, InclSelfImp, SearchedUnitList);
          if Result <> nil then
              Exit;
        end;
    end;

  if allowUnits then
      SearchedUnitList.Add(Self);

  if InclSelfImp then
    begin
      Result := CodeStruct.Imp.TypeContainer.TypeList[typName];
      if Result <> nil then
          Exit;

      if hostOnly or (InclUnit and allowUnits) then
        begin
          Result := SearchInclUnit(CodeStruct.Imp.IncludeContainer.IncludeList);
          if Result <> nil then
              Exit;
        end;
    end;

  Result := CodeStruct.Header.TypeContainer.TypeList[typName];
  if Result <> nil then
      Exit;

  if hostOnly or (InclUnit and allowUnits) then
    begin
      Result := SearchInclUnit(CodeStruct.Header.IncludeContainer.IncludeList);
      if Result <> nil then
          Exit;
    end;
end;

function TParsingEngine.FindType(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeDecl;
var
  L: TCore_ListForObj;
begin
  L := TCore_ListForObj.Create;
  Result := FindType(typName, InclUnit, InclSelfImp, L);
  DisposeObject(L);
end;

function TParsingEngine.FindOverType(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeDecl;
{ Type links are transparent: callers always receive the final target, never
  a TTypeLinkDecl, which keeps downstream type checks simple. The guard breaks
  malformed self-referential links instead of spinning forever. }
var
  Guard: Integer;
begin
  Result := FindType(typName, InclUnit, InclSelfImp);
  Guard := 0;
  while (Result <> nil) and (Result is TTypeLinkDecl) do
    begin
      Inc(Guard);
      if Guard > 256 then
        begin
          Result := nil;
          Break;
        end;
      Result := FindType(TTypeLinkDecl(Result).LinkDecl, InclUnit, InclSelfImp);
    end;
end;

function TParsingEngine.FindTypeVar(typName: TP_String; InclUnit, InclSelfImp: Boolean): TTypeVarDecl;
var
  t: TTypeDecl;
begin
  t := FindOverType(typName, InclUnit, InclSelfImp);
  if t is TTypeVarDecl then
      Result := TTypeVarDecl(t)
  else
      Result := nil;
end;

end.
