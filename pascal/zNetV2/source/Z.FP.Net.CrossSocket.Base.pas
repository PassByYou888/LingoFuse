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
unit Z.FP.Net.CrossSocket.Base;

{ *
  * CrossSocket.Base – Abstract foundation for cross‑platform asynchronous I/O.
  * Defines interfaces and base classes for listening, connection, and socket
  * management, along with threading and event handling infrastructure.
  *
  * This unit is the core abstraction layer upon which IOCP, epoll, and kqueue
  * implementations are built. It provides:
  *   - ICrossData, ICrossListen, ICrossConnection, ICrossSocket interfaces
  *   - TAbstractCrossSocket with connection/listen dictionaries, event triggers
  *   - TIoEventThread for running the I/O loop
  *   - Utility functions for UID tagging and logging
  *
  * All platform‑specific details are hidden behind these interfaces.
  * Usage example (server):
  *   var
  *     sock: ICrossSocket;
  *   begin
  *     sock := TCrossSocket.Create(4); // 4 I/O threads
  *     sock.OnConnected := MyConnectHandler;
  *     sock.Listen('0.0.0.0', 8080);
  *     while Running do
  *       CheckThreadSynchronize(10);
  *   end;
}

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils,
  Classes,
  Math,
  Generics.Collections,
  Z.FP.Net.SocketAPI,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Status;

const
  INVALID_HANDLE_VALUE__ = THandle(-1);

  /// <summary>
  ///   Number of accept operations that are kept posted per listener.
  ///   With a shallow pipeline (one accept per I/O thread) a burst of
  ///   connects drains slower than it arrives, the kernel backlog overflows
  ///   and the excess connects are reset - which looks like random connect
  ///   failures under load. A deeper pipeline keeps the backlog short.
  /// </summary>
  C_Cross_Accept_Depth = 64;

  /// <summary>
  ///   Requested listen backlog. The kernel may clamp it (Windows and Linux
  ///   both do), but asking for a large value is what allows thousands of
  ///   simultaneous connects to sit in the queue while they are accepted.
  /// </summary>
  C_Cross_Listen_Backlog = 4096;

  // UID categories: high 2 bits indicate the object type
  UID_RAW = $0;
  UID_LISTEN = $1;
  UID_CONNECTION = $2;

  // Mask for the lower 62 bits (the actual counter)
  UID_MASK = UInt64($3FFFFFFFFFFFFFFF);

  // Convenience constants for common IPv4/IPv6 addresses
  IPv4_ALL = '0.0.0.0';
  IPv6_ALL = '::';
  IPv4v6_ALL = ''; // empty means bind to both families
  IPv4_LOCAL = '127.0.0.1';
  IPv6_LOCAL = '::1';

type
  { *
    * 前向声明：ICrossSocket / TCrossData 都要引用引擎类，引擎类在后面才声明。
  }
  TAbstractCrossSocket = class;

  ECrossSocket = class(Exception);

  ICrossSocket = interface;

  /// <summary>
  /// How the connection was established.
  /// </summary>
  TConnectType = (
    ctUnknown, // not yet determined
    ctAccept, // accepted from a listening socket
    ctConnect // initiated by a Connect() call
    );

  /// <summary>
  /// Current state of a connection.
  /// </summary>
  TConnectStatus = (
    csUnknown, // initial state
    csConnecting, // TCP handshake in progress
    csHandshaking, // TLS/SSL negotiation (not used in this base)
    csConnected, // fully established
    csDisconnected, // gracefully shut down
    csClosed // forcibly closed
    );

  /// <summary>
  /// Common interface for any socket‑based object (listen or connection).
  /// </summary>
  ICrossData = interface
    ['{41416836-6448-48CE-9FCC-0AFBB2A3A283}']
    function GetOwner: ICrossSocket;
    function GetUID: UInt64;
    function GetSocket: THandle;
    function GetLocalAddr: SystemString;
    function GetLocalPort: Word;
    function GetIsClosed: Boolean;
    function GetUserData: Pointer;
    function GetUserObject: TCore_Object;
    function GetUserInterface: IInterface;

    procedure SetUserData(const AValue: Pointer);
    procedure SetUserObject(const AValue: TCore_Object);
    procedure SetUserInterface(const AValue: IInterface);

    /// <summary>
    /// Refresh cached local address/port from the underlying socket.
    /// Called internally when the socket becomes bound or connected.
    /// </summary>
    procedure UpdateAddr;

    /// <summary>
    /// Close the socket and release associated resources.
    /// After this, IsClosed returns True.
    /// </summary>
    procedure Close;

    property Owner: ICrossSocket read GetOwner;
    property UID: UInt64 read GetUID;
    property Socket: THandle read GetSocket;
    property LocalAddr: SystemString read GetLocalAddr;
    property LocalPort: Word read GetLocalPort;
    property IsClosed: Boolean read GetIsClosed;
    property UserData: Pointer read GetUserData write SetUserData;
    property UserObject: TCore_Object read GetUserObject write SetUserObject;
    property UserInterface: IInterface read GetUserInterface write SetUserInterface;
  end;

  TCrossDatas = TDictionary<UInt64, ICrossData>;

  /// <summary>
  /// Interface for a listening socket.
  /// </summary>
  ICrossListen = interface(ICrossData)
    ['{F4E7DC40-03FA-4161-ADC6-B3CC10DBB16D}']
    function GetFamily: Integer;
    function GetSockType: Integer;
    function GetProtocol: Integer;

    property Family: Integer read GetFamily;
    property SockType: Integer read GetSockType;
    property Protocol: Integer read GetProtocol;
  end;

  TCrossListens = TDictionary<UInt64, ICrossListen>;

  ICrossConnection = Interface;

  TProc_ICrossConnection_Boolean = procedure(AConnection: ICrossConnection; ASuccessed: Boolean) of object;
  TProc_ICrossListen_Boolean = procedure(AListen: ICrossListen; ASuccessed: Boolean) of object;

  /// <summary>
  /// Interface for a connected socket (client or accepted).
  /// </summary>
  ICrossConnection = interface(ICrossData)
    ['{3C2F05EB-706E-47E7-9D5A-D0AF026615AB}']
    function GetPeerAddr: SystemString;
    function GetPeerPort: Word;
    function GetConnectType: TConnectType;
    function GetConnectStatus: TConnectStatus;
    procedure SetConnectStatus(const Value: TConnectStatus);
    function ConnectionIntf: TCore_Object;

    /// <summary>
    /// Gracefully disconnect (send FIN, then close). Data in flight is delivered.
    /// </summary>
    procedure Disconnect;

    /// <summary>
    /// Send a buffer asynchronously.
    /// @param ABuffer  pointer to the data to send
    /// @param ACount   number of bytes to send
    /// @param ACallback called when the send completes (or fails); can be nil
    /// </summary>
    procedure SendBuf(ABuffer: Pointer; ACount: Integer;
      const ACallback: TProc_ICrossConnection_Boolean = nil); overload;

    property PeerAddr: SystemString read GetPeerAddr;
    property PeerPort: Word read GetPeerPort;
    property ConnectType: TConnectType read GetConnectType;
    property ConnectStatus: TConnectStatus read GetConnectStatus write SetConnectStatus;
  end;

  TCrossConnections = TDictionary<UInt64, ICrossConnection>;

  // Event handler types for the socket engine
  TCrossAcceptEvent = procedure(Sender: TCore_Object; AListen: ICrossListen; var Accept: Boolean) of object;
  TCrossListenEvent = procedure(Sender: TCore_Object; AListen: ICrossListen) of object;
  TCrossConnectEvent = procedure(Sender: TCore_Object; AConnection: ICrossConnection) of object;
  TCrossDataEvent = procedure(Sender: TCore_Object; AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer) of object;

  /// <summary>
  /// Main interface for the cross‑platform socket engine.
  /// All I/O operations are asynchronous; events are fired on the I/O threads.
  /// </summary>
  ICrossSocket = interface
    ['{52DBB95B-2AAB-4369-ADE6-FD61F080B94F}']
    function GetIoThreads: Integer;
    function GetConnectionsCount: Integer;
    function GetListensCount: Integer;

    function GetOnConnected: TCrossConnectEvent;
    function GetOnDisconnected: TCrossConnectEvent;
    function GetOnListened: TCrossListenEvent;
    function GetOnListenEnd: TCrossListenEvent;
    function GetOnReceived: TCrossDataEvent;
    function GetOnSent: TCrossDataEvent;

    procedure SetOnConnected(const Value: TCrossConnectEvent);
    procedure SetOnDisconnected(const Value: TCrossConnectEvent);
    procedure SetOnListened(const Value: TCrossListenEvent);
    procedure SetOnListenEnd(const Value: TCrossListenEvent);
    procedure SetOnReceived(const Value: TCrossDataEvent);
    procedure SetOnSent(const Value: TCrossDataEvent);

    /// <summary>
    /// Start the I/O threads and begin processing events.
    /// Called automatically in AfterConstruction if using TAbstractCrossSocket.
    /// </summary>
    procedure StartLoop;

    /// <summary>
    /// Stop all I/O threads and close all sockets. Called in BeforeDestruction.
    /// </summary>
    procedure StopLoop;

    /// <summary>
    /// Process one I/O event (blocking). Returns False when the loop should exit.
    /// Called repeatedly by each I/O thread.
    /// </summary>
    function ProcessIoEvent: Boolean;

    /// <summary>
    /// Start listening on the given address/port.
    /// @param AHost  IP or hostname; empty for all interfaces (IPv4+IPv6)
    /// @param APort  port number; 0 to let the system choose a free port
    /// @param ACallback called when the listen operation completes (success or failure)
    /// </summary>
    procedure Listen(const AHost: SystemString; APort: Word;
      const ACallback: TProc_ICrossListen_Boolean = nil);

    /// <summary>
    /// Initiate an outbound connection.
    /// @param AHost  remote host (IP or name)
    /// @param APort  remote port
    /// @param ACallback called when the connection is established (or fails)
    /// </summary>
    procedure Connect(const AHost: SystemString; APort: Word;
      const ACallback: TProc_ICrossConnection_Boolean = nil);

    /// <summary>
    ///   Initiate an outbound connection from a specific local address.
    ///   Useful for multi homed hosts and for load generators that must open
    ///   more connections than one source address allows (the ephemeral port
    ///   range is per source address).
    /// @param ALocalHost local address to bind first; empty = system choice
    /// </summary>
    procedure Connect_From(const AHost: SystemString; APort: Word;
      const ALocalHost: SystemString;
      const ACallback: TProc_ICrossConnection_Boolean = nil);

    /// <summary>
    /// Send data on a connection. The buffer must remain valid until the callback fires.
    /// @param AConnection the target connection
    /// @param ABuf       data pointer
    /// @param ALen       bytes to send
    /// @param ACallback  called on completion (or error)
    /// </summary>
    procedure Send(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer;
      const ACallback: TProc_ICrossConnection_Boolean = nil);

    /// <summary>
    /// Close all connections immediately (data may be lost).
    /// </summary>
    procedure CloseAllConnections;

    /// <summary>
    /// Close all listening sockets.
    /// </summary>
    procedure CloseAllListens;

    /// <summary>
    /// Close everything (listens and connections).
    /// </summary>
    procedure CloseAll;

    /// <summary>
    ///   Stop the engine: close everything, wake and join the worker threads,
    ///   release the backend handles. Idempotent and terminal.
    /// </summary>
    procedure Shutdown;

    /// <summary>
    /// Disconnect all connections gracefully (data is sent before closing).
    /// </summary>
    procedure DisconnectAll;

    // --- Thread‑safe access to internal collections ---
    function LockConnections: TCrossConnections;
    procedure UnlockConnections;
    function LockListens: TCrossListens;
    procedure UnlockListens;

    // --- Factory methods (overridden by platform implementations) ---
    function CreateConnection(AOwner: TAbstractCrossSocket; AClientSocket: THandle;
      AConnectType: TConnectType): ICrossConnection;
    function CreateListen(AOwner: TAbstractCrossSocket; AListenSocket: THandle;
      AFamily, ASockType, AProtocol: Integer): ICrossListen;

    // --- Internal event triggers (used by platform code) ---
    procedure TriggerListened(AListen: ICrossListen);
    procedure TriggerListenEnd(AListen: ICrossListen);
    procedure TriggerConnecting(AConnection: ICrossConnection);
    procedure TriggerConnected(AConnection: ICrossConnection);
    procedure TriggerDisconnected(AConnection: ICrossConnection);

    property IoThreads: Integer read GetIoThreads;
    property ConnectionsCount: Integer read GetConnectionsCount;
    property ListensCount: Integer read GetListensCount;

    property OnListened: TCrossListenEvent read GetOnListened write SetOnListened;
    property OnListenEnd: TCrossListenEvent read GetOnListenEnd write SetOnListenEnd;
    property OnConnected: TCrossConnectEvent read GetOnConnected write SetOnConnected;
    property OnDisconnected: TCrossConnectEvent read GetOnDisconnected write SetOnDisconnected;
    property OnReceived: TCrossDataEvent read GetOnReceived write SetOnReceived;
    property OnSent: TCrossDataEvent read GetOnSent write SetOnSent;
  end;

  { *
    * TCrossData – base implementation of ICrossData.
    * Manages a unique 64‑bit identifier (UID) and the socket handle.
    * The UID's high 2 bits identify the type (listener/connection).
  }
  TCrossData = class abstract(TInterfacedObject, ICrossData)
  private
    class var FCrossUID: UInt64; // global counter for unique IDs (62 bits)
  private
    { *
      * FOwner 是弱引用（裸对象指针，不参与引用计数）。
      * 引擎用 FConnections / FListens 强引用连接与监听对象；如果这里再强引用引擎，
      * 就形成"引擎 -> 连接 -> 引擎"的引用环，宿主写 Engine := nil 时计数永远回不到 0，
      * 引擎连同它的 socket 全部泄漏（实测 200 连接每轮漏 78 个句柄）。
    }
    FOwner: TAbstractCrossSocket;
    FUID: UInt64;
    FSocket: THandle;
    FLocalAddr: SystemString;
    FLocalPort: Word;
    FUserData: Pointer;
    FUserObject: TCore_Object;
    FUserInterface: IInterface;
  protected
    function GetOwner: ICrossSocket;
    function GetUIDTag: Byte; virtual; // returns UID_LISTEN or UID_CONNECTION
    function GetUID: UInt64;
    function GetSocket: THandle;
    function GetLocalAddr: SystemString;
    function GetLocalPort: Word;
    function GetIsClosed: Boolean; virtual; abstract;
    function GetUserData: Pointer;
    function GetUserObject: TCore_Object;
    function GetUserInterface: IInterface;

    procedure SetUserData(const AValue: Pointer);
    procedure SetUserObject(const AValue: TCore_Object);
    procedure SetUserInterface(const AValue: IInterface);
  public
    constructor Create(AOwner: TAbstractCrossSocket; ASocket: THandle); virtual;
    destructor Destroy; override;

    procedure UpdateAddr; virtual;
    procedure Close; virtual; abstract;

    property Owner: ICrossSocket read GetOwner;
    property UID: UInt64 read GetUID;
    property Socket: THandle read GetSocket;
    property LocalAddr: SystemString read GetLocalAddr;
    property LocalPort: Word read GetLocalPort;
    property IsClosed: Boolean read GetIsClosed;
    property UserData: Pointer read GetUserData write SetUserData;
    property UserObject: TCore_Object read GetUserObject write SetUserObject;
    property UserInterface: IInterface read GetUserInterface write SetUserInterface;
  end;

  { *
    * Abstract implementation of ICrossListen.
    * Stores the address family, socket type, and protocol.
  }
  TAbstractCrossListen = class(TCrossData, ICrossListen)
  private
    FFamily: Integer;
    FSockType: Integer;
    FProtocol: Integer;
    FClosed: Integer; // 0 = open, 1 = closed
  protected
    function GetUIDTag: Byte; override;
    function GetFamily: Integer;
    function GetSockType: Integer;
    function GetProtocol: Integer;
    function GetIsClosed: Boolean; override;
  public
    constructor Create(AOwner: TAbstractCrossSocket; AListenSocket: THandle;
      AFamily, ASockType, AProtocol: Integer); reintroduce; virtual;

    procedure Close; override;

    property Owner: ICrossSocket read GetOwner;
    property Socket: THandle read GetSocket;
    property LocalAddr: SystemString read GetLocalAddr;
    property LocalPort: Word read GetLocalPort;
    property IsClosed: Boolean read GetIsClosed;
  end;

  { *
    * Abstract implementation of ICrossConnection.
    *
    * Concurrency note (IMPORTANT):
    *   Close() and Disconnect() may be invoked simultaneously from:
    *     - the framework's main thread (through TPeerIO.Disconnect),
    *     - the CrossSocket I/O thread (through _HandleRead / _HandleAccept /
    *       _HandleConnect).
    *
    *   A naive "guard flag" stored as an instance field is NOT safe: the
    *   guard field itself would have to be read/written, and if the object
    *   has already been freed by the winning thread, that access becomes a
    *   use-after-free (FastMM reports "block has been modified after being
    *   freed").
    *
    *   The correct approach used here:
    *     1. FLifeCycleLock is a CLASS-level lock, so it survives even when
    *        the instance has been destroyed. Close() and Disconnect() are
    *        serialized through it.
    *     2. Both methods take an interface reference to Self (LSelf) at the
    *        very beginning. That reference keeps the object alive for the
    *        whole duration of the call, so no code inside may observe a
    *        freed instance.
  }
  TAbstractCrossConnection = class(TCrossData, ICrossConnection)
  public const
    SND_BUF_SIZE = 16384; // default send chunk size (not used in all platforms)
  public
    // Class-level lifecycle lock. Serializes Close()/Disconnect() across
    // all connection instances and all threads. Initialized in the unit's
    // initialization section, freed in finalization.
    class var FLifeCycleLock: TCritical;
  private
    FPeerAddr: SystemString;
    FPeerPort: Word;
    FConnectType: TConnectType;
    FConnectStatus: Integer; // stored as TConnectStatus
  protected
    function GetUIDTag: Byte; override;
    function GetPeerAddr: SystemString;
    function GetPeerPort: Word;
    function GetConnectType: TConnectType;
    function GetConnectStatus: TConnectStatus;
    function GetIsClosed: Boolean; override;

    function _SetConnectStatus(const AStatus: TConnectStatus): TConnectStatus; inline;
    procedure SetConnectStatus(const Value: TConnectStatus);

    function ConnectionIntf: TCore_Object;

    /// <summary>
    /// Actually send the buffer using the engine's Send method.
    /// This is called by SendBuf; can be overridden for SSL etc.
    /// </summary>
    procedure DirectSend(ABuffer: Pointer; ACount: Integer;
      const ACallback: TProc_ICrossConnection_Boolean = nil); virtual;
  public
    constructor Create(AOwner: TAbstractCrossSocket; AClientSocket: THandle;
      AConnectType: TConnectType); reintroduce; virtual;
    destructor Destroy; override;

    procedure UpdateAddr; override;
    procedure Close; override;
    procedure Disconnect; virtual;

    procedure SendBuf(ABuffer: Pointer; ACount: Integer;
      const ACallback: TProc_ICrossConnection_Boolean = nil);

    property Owner: ICrossSocket read GetOwner;
    property Socket: THandle read GetSocket;
    property LocalAddr: SystemString read GetLocalAddr;
    property LocalPort: Word read GetLocalPort;
    property IsClosed: Boolean read GetIsClosed;

    property PeerAddr: SystemString read GetPeerAddr;
    property PeerPort: Word read GetPeerPort;
    property ConnectType: TConnectType read GetConnectType;
    property ConnectStatus: TConnectStatus read GetConnectStatus write SetConnectStatus;
  end;

  { *
    * Bridge class used by DirectSend to wrap the callback and trigger Sent event.
  }
  TDirectSend_Bridge_ = class
  public
    FOwner: TAbstractCrossSocket;   // 同上：弱引用，避免引用环
    LBuffer: Pointer;
    ACount: Integer;
    ACallback: TProc_ICrossConnection_Boolean;
    procedure Do_CallBack(AConnection: ICrossConnection; ASuccess: Boolean);
  end;

  { *
    * Worker thread that continuously calls ProcessIoEvent.
    * Each instance runs its own loop on a separate thread.
    *
    * The engine reference is deliberately a *non owning* raw reference: the
    * engine owns its threads and joins them in StopLoop before it is freed.
    * Holding an ICrossSocket interface here would create the cycle
    * engine -> threads -> engine, and then neither the destructor nor
    * StopLoop would ever run: the engine would leak and its threads would
    * keep calling user callbacks after the program has finished.
  }
  TIoEventThread = class(TThread)
  private
    FCrossSocket: TAbstractCrossSocket;
  protected
    procedure Execute; override;
  public
    IO_Is_Busy: Boolean; // True until Execute returns
    constructor Create(ACrossSocket: TAbstractCrossSocket); reintroduce;
  end;

  { *
    * Abstract base for the main socket engine.
    * Manages connection/listen dictionaries, event callbacks, and threading.
    * All platform implementations (IOCP, Epoll, Kqueue) inherit from this.
  }
  // NOTE: TCore_InterfacedObject stubs _AddRef/_Release (they always return 1 and
  // never free), which is fine for objects that are freed by hand. An engine is
  // used through ICrossSocket and hosts write `Engine := nil`, so it needs the
  // real reference counting of TInterfacedObject: otherwise every engine ever
  // created stays alive together with its dictionaries and locks.
  TAbstractCrossSocket = class abstract(TInterfacedObject, ICrossSocket)
  protected const
    RCV_BUF_SIZE = 32768; // per‑thread receive buffer size
  protected
    class threadvar
      FRecvBuf: array [0 .. RCV_BUF_SIZE - 1] of Byte; // thread‑local receive buffer
  protected
    FIoThreads: Integer;   // number of I/O threads requested
    FAcceptDepth: Integer; // number of accept operations kept posted per listener
    FShut_Down: Boolean;   // True once Shutdown ran (idempotency guard)

    /// <summary>
    /// Set TCP keep‑alive parameters on a new socket.
    /// Default: 2s idle, 1s interval, 2 probes.
    /// </summary>
    function SetKeepAlive(ASocket: THandle): Integer;
  private
    FConnections: TCrossConnections;
    FConnectionsLock: TCritical;

    FListens: TCrossListens;
    FListensLock: TCritical;

    FOnListened: TCrossListenEvent;
    FOnListenEnd: TCrossListenEvent;
    FOnAccept: TCrossAcceptEvent;
    FOnConnected: TCrossConnectEvent;
    FOnDisconnected: TCrossConnectEvent;
    FOnReceived: TCrossDataEvent;
    FOnSent: TCrossDataEvent;

    procedure _LockConnections; inline;
    procedure _UnlockConnections; inline;
    procedure _LockListens; inline;
    procedure _UnlockListens; inline;

    function GetConnectionsCount: Integer;
    function GetListensCount: Integer;

    function GetOnConnected: TCrossConnectEvent;
    function GetOnDisconnected: TCrossConnectEvent;
    function GetOnListened: TCrossListenEvent;
    function GetOnListenEnd: TCrossListenEvent;
    function GetOnAccept: TCrossAcceptEvent;
    function GetOnReceived: TCrossDataEvent;
    function GetOnSent: TCrossDataEvent;

    procedure SetOnConnected(const Value: TCrossConnectEvent);
    procedure SetOnDisconnected(const Value: TCrossConnectEvent);
    procedure SetOnListened(const Value: TCrossListenEvent);
    procedure SetOnListenEnd(const Value: TCrossListenEvent);
    procedure SetOnAccept(const Value: TCrossAcceptEvent);
    procedure SetOnReceived(const Value: TCrossDataEvent);
    procedure SetOnSent(const Value: TCrossDataEvent);
  protected
    FConnectionsCount: Integer;
    FListensCount: Integer;

    function ProcessIoEvent: Boolean; virtual; abstract;
    function GetIoThreads: Integer; virtual;

    { Joins and frees the worker threads. Called by every backend's StopLoop
      after the stop command has been posted. }
    procedure Stop_Io_Threads(var AThreads: TArray<TIoEventThread>);

    // Factory methods (must be implemented in descendants)
    function CreateConnection(AOwner: TAbstractCrossSocket; AClientSocket: THandle;
      AConnectType: TConnectType): ICrossConnection; virtual; abstract;
    function CreateListen(AOwner: TAbstractCrossSocket; AListenSocket: THandle;
      AFamily, ASockType, AProtocol: Integer): ICrossListen; virtual; abstract;

    // Event triggers (can be overridden for logging or custom behaviour)
    procedure TriggerListened(AListen: ICrossListen); virtual;
    procedure TriggerListenEnd(AListen: ICrossListen); virtual;
    function TriggerAccept(AListen: ICrossListen): Boolean; virtual;
    procedure TriggerConnecting(AConnection: ICrossConnection); virtual;
    procedure TriggerConnected(AConnection: ICrossConnection); virtual;
    procedure TriggerDisconnected(AConnection: ICrossConnection); virtual;
    procedure TriggerReceived(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer); virtual;
    procedure TriggerSent(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer); virtual;

    // Logic events (for SSL etc. – not used in base)
    procedure LogicConnected(AConnection: ICrossConnection); virtual;
    procedure LogicDisconnected(AConnection: ICrossConnection); virtual;
    procedure LogicReceived(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer); virtual;
    procedure LogicSent(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer); virtual;

    procedure StartLoop; virtual; abstract;
    procedure StopLoop; virtual; abstract;

    procedure Listen(const AHost: SystemString; APort: Word;
      const ACallback: TProc_ICrossListen_Boolean = nil); virtual; abstract;
    procedure Connect(const AHost: SystemString; APort: Word;
      const ACallback: TProc_ICrossConnection_Boolean = nil); virtual; abstract;
    { Default implementation just ignores the local address; backends that can
      bind before connecting (epoll, iocp, kqueue) override this. }
    procedure Connect_From(const AHost: SystemString; APort: Word;
      const ALocalHost: SystemString;
      const ACallback: TProc_ICrossConnection_Boolean = nil); virtual;
    procedure Send(AConnection: ICrossConnection; ABuf: Pointer; ALen: Integer;
      const ACallback: TProc_ICrossConnection_Boolean = nil); virtual; abstract;

    procedure CloseAllConnections; virtual;
    procedure CloseAllListens; virtual;
    procedure CloseAll; virtual;
    procedure DisconnectAll; virtual;
  public
    constructor Create(AIoThreads: Integer); virtual;
    destructor Destroy; override;

    procedure AfterConstruction; override;
    procedure BeforeDestruction; override;

    function LockConnections: TCrossConnections;
    procedure UnlockConnections;
    function LockListens: TCrossListens;
    procedure UnlockListens;

    /// <summary>
    ///   Stop the engine: close every listener and connection, wake the worker
    ///   threads, join them, release the backend handles. Idempotent and
    ///   terminal - after Shutdown the engine cannot be reused, create a new
    ///   one. The destructor calls it automatically if the host forgot.
    /// </summary>
    procedure Shutdown;

    /// <summary>
    ///   Depth of the accept pipeline (accept operations kept posted per
    ///   listener). Raise it for servers that face connect storms, lower it
    ///   to save handles. Class level only: ICrossSocket stays minimal.
    /// </summary>
    property AcceptDepth: Integer read FAcceptDepth write FAcceptDepth;

    property IoThreads: Integer read GetIoThreads;
    property ConnectionsCount: Integer read GetConnectionsCount;
    property ListensCount: Integer read GetListensCount;

    property OnListened: TCrossListenEvent read GetOnListened write SetOnListened;
    property OnListenEnd: TCrossListenEvent read GetOnListenEnd write SetOnListenEnd;
    property OnAccept: TCrossAcceptEvent read GetOnAccept write SetOnAccept;
    property OnConnected: TCrossConnectEvent read GetOnConnected write SetOnConnected;
    property OnDisconnected: TCrossConnectEvent read GetOnDisconnected write SetOnDisconnected;
    property OnReceived: TCrossDataEvent read GetOnReceived write SetOnReceived;
    property OnSent: TCrossDataEvent read GetOnSent write SetOnSent;
  end;

  { *
    * Utility: extract the high 2 bits of a UID to get the object type.
  }
function GetTagByUID(const AUID: UInt64): Byte;

{ *
  * Logging helpers (only active in DEBUG builds).
}
procedure _LogLastOsError(const ATag: SystemString);
procedure _Log(const S: SystemString); overload;
procedure _Log(const Fmt: SystemString; const Args: array of const); overload;

{ *
  * Number of TAbstractCrossConnection objects that are currently alive
  * (created minus destroyed). Used by the leak lab: if this returns to 0 after
  * Shutdown, the connection objects were really freed.
}
function Cross_Live_Connections: Integer;

implementation

{$IFDEF MSWINDOWS}
{$IFDEF DEBUG}

uses windows;
{$ENDIF}
{$ENDIF MSWINDOWS}

var
  G_Live_Conns: Int64 = 0;

{$IFDEF FPC}
function Leak_Heap_Line: string; forward;
{$ENDIF}

{ *
  * GetTagByUID – extract the high two bits.
}
function GetTagByUID(const AUID: UInt64): Byte;
begin
  Result := (AUID shr 62) and $03;
end;

{ *
  * _Log – output a SystemString for debugging (only if DEBUG defined).
}
procedure _Log(const S: SystemString); overload;
begin
{$IFDEF DEBUG}
  DoStatus(S);
{$ENDIF}
end;

{ *
  * _Log – formatted debug output.
}
procedure _Log(const Fmt: SystemString; const Args: array of const); overload;
begin
  _Log(Format(Fmt, Args));
end;

{ *
  * _LogLastOsError – prints the last OS error with an optional tag.
}
procedure _LogLastOsError(const ATag: SystemString);
{$IFDEF MSWINDOWS}
{$IFDEF DEBUG}
var
  LError: Integer;
  LErrMsg: TPascalString;
{$ENDIF}
{$ENDIF MSWINDOWS}
begin
{$IFDEF MSWINDOWS}
{$IFDEF DEBUG}
  LError := GetLastError;
  if (ATag <> '') then
      LErrMsg := ATag + ' : '
  else
      LErrMsg := '';
  LErrMsg := LErrMsg + Format('System Error.  Code: %0:d(%0:.4x), %1:s', [LError, SysErrorMessage(LError)]);
  _Log(LErrMsg);
{$ENDIF}
{$ENDIF MSWINDOWS}
end;

{ *
  * TIoEventThread – constructor: starts suspended, sets flag.
}
constructor TIoEventThread.Create(ACrossSocket: TAbstractCrossSocket);
begin
  inherited Create(True);
  FCrossSocket := ACrossSocket;   // non owning, see the class comment
  FreeOnTerminate := False;
  IO_Is_Busy := True;
  Suspended := False;
end;

{ *
  * TIoEventThread.Execute – main loop: call ProcessIoEvent until it returns False.
}
procedure TIoEventThread.Execute;
begin
  try
    while not Terminated do
      begin
        try
          if not FCrossSocket.ProcessIoEvent then Break;
        except
          // A dying engine must not take the process down with it.
        end;
      end;
  finally
    IO_Is_Busy := False;
  end;
end;

{ *
  * Stop_Io_Threads – deterministic shutdown of the worker threads.
  *
  * Terminate() only raises a flag: a thread blocked inside epoll_wait /
  * kevent / GetQueuedCompletionStatus must be woken by the backend specific
  * stop command before the join below. Waiting with WaitFor (instead of
  * polling IO_Is_Busy) guarantees the thread has really left ThreadProc,
  * so no user callback can run after StopLoop returns and the thread object
  * is safe to free.
}
procedure TAbstractCrossSocket.Stop_Io_Threads(var AThreads: TArray<TIoEventThread>);
var
  i: Integer;
  LSelf: TThreadID;
begin
  if AThreads = nil then
    Exit;

  { Portable current thread id: GetCurrentThreadId() is a Windows API that
    Delphi does not expose outside of Winapi.Windows, while FPC pulls it in
    through the RTL. TThread.CurrentThread.ThreadID works on both. }
  LSelf := TThread.CurrentThread.ThreadID;

  for i := 0 to Length(AThreads) - 1 do
    if (AThreads[i] <> nil) and (AThreads[i].ThreadID <> LSelf) then
      AThreads[i].Terminate;

  for i := 0 to Length(AThreads) - 1 do
    begin
      if AThreads[i] = nil then
        Continue;
      if AThreads[i].ThreadID = LSelf then
        raise ECrossSocket.Create('Cannot call StopLoop from within an I/O thread!');
      AThreads[i].WaitFor;
      FreeAndNil(AThreads[i]);
    end;

  AThreads := nil;
end;

{ *
  * TAbstractCrossSocket – constructor: initialises dictionaries and locks.
}
constructor TAbstractCrossSocket.Create(AIoThreads: Integer);
begin
  {$IFDEF LEAK_TRACE}
  WriteLn(StdErr, '[leak] engine create ', ClassName);
  {$ENDIF}
  FIoThreads := AIoThreads;
  FAcceptDepth := C_Cross_Accept_Depth;

  FListens := TCrossListens.Create;
  FListensLock := TCritical.Create(ClassName + '.FListensLock');

  FConnections := TCrossConnections.Create;
  FConnectionsLock := TCritical.Create(ClassName + '.FConnectionsLock');
end;

{ *
  * Destructor: free dictionaries and locks.
}
destructor TAbstractCrossSocket.Destroy;
begin
  {$IFDEF LEAK_TRACE}
  WriteLn(StdErr, '[leak] engine destroy ', ClassName,
    ' conns=', ConnectionsCount, ' live=', Cross_Live_Connections);
  {$ENDIF}
  DisposeObjectAndNil(FListens);
  DisposeObjectAndNil(FListensLock);

  DisposeObjectAndNil(FConnections);
  DisposeObjectAndNil(FConnectionsLock);

  inherited;
end;

{ *
  * AfterConstruction – starts the I/O loop.
}
procedure TAbstractCrossSocket.AfterConstruction;
begin
  inherited AfterConstruction;
  StartLoop;
end;

{ *
  * BeforeDestruction – stops the I/O loop (Shutdown is idempotent).
}
procedure TAbstractCrossSocket.BeforeDestruction;
begin
  { *
    * 宿主如果已经显式 Shutdown 过（CloseAll + Shutdown + nil 的标准写法），
    * 这里什么都不用做：再走一遍关闭只会让后端把监听/连接重开一次
    * —— IOCP 上实测每轮多漏 C_Cross_Accept_Depth(128) 个句柄。
    * 只有"只写 Engine := nil"这种用法才需要在这里补关闭动作，
    * 否则 socket 会跟着对象一起被丢掉 —— 实测 200 连接每轮漏 78 个句柄。
  }
  if not FShut_Down then
    begin
      try
        CloseAll;
      except
        // 析构期间吞掉异常：这里失败也不能让对象半销毁
      end;
      Shutdown;
    end;
  inherited BeforeDestruction;
end;

{ *
  * Shutdown – close everything, wake and join the workers, release handles.
  *
  * The flag makes it idempotent: the host may call it explicitly and the
  * destructor will call it again later without doing the work twice.
}
procedure TAbstractCrossSocket.Shutdown;
begin
  {$IFDEF LEAK_TRACE}
  WriteLn(StdErr, '[leak] Shutdown enter live_conns=', Cross_Live_Connections,
    ' registered=', ConnectionsCount);
  {$ENDIF}
  if FShut_Down then
    Exit;
  FShut_Down := True;
  StopLoop;
  {$IFDEF LEAK_TRACE}
  WriteLn(StdErr, '[leak] Shutdown leave live_conns=', Cross_Live_Connections,
    ' registered=', ConnectionsCount, ' listens=', ListensCount);
  {$IFDEF FPC}
  WriteLn(StdErr, '[leak] ', Leak_Heap_Line);
  {$ENDIF}
  {$ENDIF}
end;

{ *
  * Connect_From – default: local binding not supported by this backend.
}
procedure TAbstractCrossSocket.Connect_From(const AHost: SystemString;
  APort: Word; const ALocalHost: SystemString;
  const ACallback: TProc_ICrossConnection_Boolean);
begin
  Connect(AHost, APort, ACallback);
end;

{ *
  * CloseAll – close listens and connections.
}
procedure TAbstractCrossSocket.CloseAll;
begin
  CloseAllListens;
  CloseAllConnections;
end;

{ *
  * CloseAllConnections – iterate through a snapshot and close each.
}
procedure TAbstractCrossSocket.CloseAllConnections;
var
  LLConnectionArr: TArray<ICrossConnection>;
  LConnection: ICrossConnection;
begin
  _LockConnections;
  try
      LLConnectionArr := FConnections.Values.ToArray;
  finally
      _UnlockConnections;
  end;

  for LConnection in LLConnectionArr do
      LConnection.Close;
  {$IFDEF KQ_TRACE}
  WriteLn(StdErr, '[base] CloseAllConnections closed ', Length(LLConnectionArr));
  {$ENDIF}
end;

{ *
  * CloseAllListens – iterate through a snapshot and close each.
}
procedure TAbstractCrossSocket.CloseAllListens;
var
  LListenArr: TArray<ICrossListen>;
  LListen: ICrossListen;
begin
  _LockListens;
  try
      LListenArr := FListens.Values.ToArray;
  finally
      _UnlockListens;
  end;

  for LListen in LListenArr do
      LListen.Close;
end;

{ *
  * DisconnectAll – gracefully disconnect each connection.
}
procedure TAbstractCrossSocket.DisconnectAll;
var
  LLConnectionArr: TArray<ICrossConnection>;
  LConnection: ICrossConnection;
begin
  _LockConnections;
  try
      LLConnectionArr := FConnections.Values.ToArray;
  finally
      _UnlockConnections;
  end;

  for LConnection in LLConnectionArr do
      LConnection.Disconnect;
end;

// -- Getters for properties --

function TAbstractCrossSocket.GetConnectionsCount: Integer;
begin
  Result := FConnectionsCount;
end;

function TAbstractCrossSocket.GetIoThreads: Integer;
begin
  if (FIoThreads > 0) then
      Result := FIoThreads
  else
      Result := CPUCount * 2 + 1; // default heuristic
end;

function TAbstractCrossSocket.GetListensCount: Integer;
begin
  Result := FListensCount;
end;

function TAbstractCrossSocket.GetOnConnected: TCrossConnectEvent;
begin
  Result := FOnConnected;
end;

function TAbstractCrossSocket.GetOnDisconnected: TCrossConnectEvent;
begin
  Result := FOnDisconnected;
end;

function TAbstractCrossSocket.GetOnListened: TCrossListenEvent;
begin
  Result := FOnListened;
end;

function TAbstractCrossSocket.GetOnListenEnd: TCrossListenEvent;
begin
  Result := FOnListenEnd;
end;

function TAbstractCrossSocket.GetOnAccept: TCrossAcceptEvent;
begin
  Result := FOnAccept;
end;

function TAbstractCrossSocket.GetOnReceived: TCrossDataEvent;
begin
  Result := FOnReceived;
end;

function TAbstractCrossSocket.GetOnSent: TCrossDataEvent;
begin
  Result := FOnSent;
end;

// -- Setters --

procedure TAbstractCrossSocket.SetOnConnected(const Value: TCrossConnectEvent);
begin
  FOnConnected := Value;
end;

procedure TAbstractCrossSocket.SetOnDisconnected(const Value: TCrossConnectEvent);
begin
  FOnDisconnected := Value;
end;

procedure TAbstractCrossSocket.SetOnListened(const Value: TCrossListenEvent);
begin
  FOnListened := Value;
end;

procedure TAbstractCrossSocket.SetOnListenEnd(const Value: TCrossListenEvent);
begin
  FOnListenEnd := Value;
end;

procedure TAbstractCrossSocket.SetOnAccept(const Value: TCrossAcceptEvent);
begin
  FOnAccept := Value;
end;

procedure TAbstractCrossSocket.SetOnReceived(const Value: TCrossDataEvent);
begin
  FOnReceived := Value;
end;

procedure TAbstractCrossSocket.SetOnSent(const Value: TCrossDataEvent);
begin
  FOnSent := Value;
end;

// -- Lock/unlock methods --

function TAbstractCrossSocket.LockConnections: TCrossConnections;
begin
  _LockConnections;
  Result := FConnections;
end;

function TAbstractCrossSocket.LockListens: TCrossListens;
begin
  _LockListens;
  Result := FListens;
end;

procedure TAbstractCrossSocket.UnlockConnections;
begin
  _UnlockConnections;
end;

procedure TAbstractCrossSocket.UnlockListens;
begin
  _UnlockListens;
end;

procedure TAbstractCrossSocket._LockConnections;
begin
  FConnectionsLock.Lock;
end;

procedure TAbstractCrossSocket._LockListens;
begin
  FListensLock.Lock;
end;

procedure TAbstractCrossSocket._UnlockConnections;
begin
  FConnectionsLock.UnLock;
end;

procedure TAbstractCrossSocket._UnlockListens;
begin
  FListensLock.UnLock;
end;

// -- SetKeepAlive --

function TAbstractCrossSocket.SetKeepAlive(ASocket: THandle): Integer;
begin
  Result := TSocketAPI.SetKeepAlive(ASocket, 2, 1, 2);
end;

// -- Trigger methods (called by platform code) --

procedure TAbstractCrossSocket.TriggerConnecting(AConnection: ICrossConnection);
begin
  AConnection.ConnectStatus := csConnecting;

  _LockConnections;
  try
    FConnections.AddOrSetValue(AConnection.UID, AConnection);
    FConnectionsCount := FConnections.Count;
  finally
      _UnlockConnections;
  end;
end;

procedure TAbstractCrossSocket.TriggerConnected(AConnection: ICrossConnection);
begin
  AConnection.UpdateAddr;
  AConnection.ConnectStatus := csConnected;

  LogicConnected(AConnection);

  if Assigned(FOnConnected) then
      FOnConnected(Self, AConnection);
end;

procedure TAbstractCrossSocket.TriggerDisconnected(AConnection: ICrossConnection);
begin
  AConnection.ConnectStatus := csClosed;

  _LockConnections;
  try
    if not FConnections.ContainsKey(AConnection.UID) then
    begin
      {$IFDEF LEAK_TRACE}
      WriteLn(StdErr, '[leak] disconnect miss uid=', AConnection.UID);
      {$ENDIF}
      Exit;
    end;
    FConnections.Remove(AConnection.UID);
    FConnectionsCount := FConnections.Count;
  finally
      _UnlockConnections;
  end;

  LogicDisconnected(AConnection);

  if Assigned(FOnDisconnected) then
      FOnDisconnected(Self, AConnection);
end;

procedure TAbstractCrossSocket.TriggerListened(AListen: ICrossListen);
begin
  AListen.UpdateAddr;

  _LockListens;
  try
    FListens.AddOrSetValue(AListen.UID, AListen);
    FListensCount := FListens.Count;
  finally
      _UnlockListens;
  end;

  if Assigned(FOnListened) then
      FOnListened(Self, AListen);
end;

procedure TAbstractCrossSocket.TriggerListenEnd(AListen: ICrossListen);
begin
  _LockListens;
  try
    if not FListens.ContainsKey(AListen.UID) then Exit;
    FListens.Remove(AListen.UID);
    FListensCount := FListens.Count;
  finally
      _UnlockListens;
  end;

  if Assigned(FOnListenEnd) then
      FOnListenEnd(Self, AListen);
end;

function TAbstractCrossSocket.TriggerAccept(AListen: ICrossListen): Boolean;
begin
  Result := True;
  if Assigned(FOnAccept) then
      FOnAccept(Self, AListen, Result);
end;

procedure TAbstractCrossSocket.TriggerReceived(AConnection: ICrossConnection;
  ABuf: Pointer; ALen: Integer);
begin
  LogicReceived(AConnection, ABuf, ALen);

  if Assigned(FOnReceived) then
      FOnReceived(Self, AConnection, ABuf, ALen);
end;

procedure TAbstractCrossSocket.TriggerSent(AConnection: ICrossConnection;
  ABuf: Pointer; ALen: Integer);
begin
  LogicSent(AConnection, ABuf, ALen);

  if Assigned(FOnSent) then
      FOnSent(Self, AConnection, ABuf, ALen);
end;

// -- Logic event stubs (do nothing in base) --

procedure TAbstractCrossSocket.LogicConnected(AConnection: ICrossConnection);
begin
end;

procedure TAbstractCrossSocket.LogicDisconnected(AConnection: ICrossConnection);
begin
end;

procedure TAbstractCrossSocket.LogicReceived(AConnection: ICrossConnection;
  ABuf: Pointer; ALen: Integer);
begin
end;

procedure TAbstractCrossSocket.LogicSent(AConnection: ICrossConnection;
  ABuf: Pointer; ALen: Integer);
begin
end;

{ *
  * TCrossData – constructor: generate a new unique ID with the appropriate tag.
}
constructor TCrossData.Create(AOwner: TAbstractCrossSocket; ASocket: THandle);
begin
  FUID :=
    (UInt64(GetUIDTag and $03) shl 62) or
    (UID_MASK and AtomInc(FCrossUID));

  FOwner := AOwner;
  FSocket := ASocket;
end;

{ *
  * Destructor: close the socket if still open.
}
destructor TCrossData.Destroy;
begin
  if (FSocket <> INVALID_HANDLE_VALUE__) then
    begin
      TSocketAPI.CloseSocket(FSocket);
      FSocket := THandle(INVALID_HANDLE_VALUE__);
    end;
  inherited;
end;

function TCrossData.GetLocalAddr: SystemString;
begin
  Result := FLocalAddr;
end;

function TCrossData.GetLocalPort: Word;
begin
  Result := FLocalPort;
end;

function TCrossData.GetOwner: ICrossSocket;
begin
  if FOwner <> nil then
    Result := FOwner as ICrossSocket
  else
    Result := nil;
end;

function TCrossData.GetSocket: THandle;
begin
  Result := FSocket;
end;

function TCrossData.GetUID: UInt64;
begin
  Result := FUID;
end;

function TCrossData.GetUIDTag: Byte;
begin
  Result := UID_RAW;
end;

function TCrossData.GetUserData: Pointer;
begin
  Result := FUserData;
end;

function TCrossData.GetUserInterface: IInterface;
begin
  Result := FUserInterface;
end;

function TCrossData.GetUserObject: TCore_Object;
begin
  Result := FUserObject;
end;

procedure TCrossData.SetUserData(const AValue: Pointer);
begin
  FUserData := AValue;
end;

procedure TCrossData.SetUserInterface(const AValue: IInterface);
begin
  FUserInterface := AValue;
end;

procedure TCrossData.SetUserObject(const AValue: TCore_Object);
begin
  FUserObject := AValue;
end;

{ *
  * UpdateAddr – fills LocalAddr and LocalPort by calling getsockname.
}
procedure TCrossData.UpdateAddr;
var
  LAddr: TRawSockAddrIn;
begin
  FillChar(LAddr, SizeOf(TRawSockAddrIn), 0);
  LAddr.AddrLen := SizeOf(LAddr.Addr6);
  if (TSocketAPI.GetSockName(FSocket, @LAddr.Addr, LAddr.AddrLen) = 0) then
      TSocketAPI.ExtractAddrInfo(@LAddr.Addr, LAddr.AddrLen,
      FLocalAddr, FLocalPort);
end;

{ *
  * TAbstractCrossListen – constructor: store family/type/protocol.
}
constructor TAbstractCrossListen.Create(AOwner: TAbstractCrossSocket; AListenSocket: THandle;
  AFamily, ASockType, AProtocol: Integer);
begin
  inherited Create(AOwner, AListenSocket);

  FFamily := AFamily;
  FSockType := ASockType;
  FProtocol := AProtocol;
  FClosed := 0;
end;

{ *
  * Close – mark closed and close the underlying socket.
}
procedure TAbstractCrossListen.Close;
begin
  if FClosed = 1 then Exit;
  FClosed := 1;

  if (FSocket <> INVALID_HANDLE_VALUE__) then
    begin
      TSocketAPI.CloseSocket(FSocket);
      if FOwner <> nil then
        FOwner.TriggerListenEnd(Self);
      FSocket := INVALID_HANDLE_VALUE__;
    end;
end;

function TAbstractCrossListen.GetFamily: Integer;
begin
  Result := FFamily;
end;

function TAbstractCrossListen.GetIsClosed: Boolean;
begin
  Result := (FClosed = 1);
end;

function TAbstractCrossListen.GetProtocol: Integer;
begin
  Result := FProtocol;
end;

function TAbstractCrossListen.GetSockType: Integer;
begin
  Result := FSockType;
end;

function TAbstractCrossListen.GetUIDTag: Byte;
begin
  Result := UID_LISTEN;
end;

{ *
  * TAbstractCrossConnection – constructor.
}
constructor TAbstractCrossConnection.Create(AOwner: TAbstractCrossSocket;
  AClientSocket: THandle; AConnectType: TConnectType);
begin
  inherited Create(AOwner, AClientSocket);

  FConnectType := AConnectType;
  FConnectStatus := Integer(csUnknown);
  AtomInc(G_Live_Conns);
end;

{ *
  * TAbstractCrossConnection – destructor. Only used to keep the live-object
  * counter honest for leak measurements.
}
destructor TAbstractCrossConnection.Destroy;
begin
  AtomDec(G_Live_Conns);
  inherited;
end;

{$IFDEF FPC}
function Leak_Heap_Line: string;
var
  HS: TFPCHeapStatus;
begin
  HS := GetFPCHeapStatus;
  Result := 'heap used=' + IntToStr(HS.CurrHeapUsed div 1024) +
    ' free=' + IntToStr(HS.CurrHeapFree div 1024) +
    ' size=' + IntToStr(HS.CurrHeapSize div 1024) + ' KB';
end;
{$ENDIF}

function Cross_Live_Connections: Integer;
begin
  Result := G_Live_Conns;
end;

procedure TAbstractCrossConnection.SetConnectStatus(const Value: TConnectStatus);
begin
  _SetConnectStatus(Value);
end;

function TAbstractCrossConnection.ConnectionIntf: TCore_Object;
begin
  Result := Self;
end;

{ *
  * Close - immediately close the socket and trigger the disconnect event.
  *
  * Concurrency-safe:
  *   - LSelf keeps the object alive for the whole duration of this call.
  *   - FLifeCycleLock serializes Close()/Disconnect() across all threads.
  *   - Only the thread that observes a non-closed status inside the lock
  *     performs the actual teardown.
  *
  * FSocket is invalidated inside the lock, before TriggerDisconnected, so
  * no subsequent field access on Self is required after the object may
  * have been released by the engine.
}
procedure TAbstractCrossConnection.Close;
var
  LSock: THandle;
  LSelf: ICrossData;
  LDoClose: Boolean;
begin
  // Interface reference keeps Self alive for the entire call.
  LSelf := Self;
  try
    LDoClose := False;
    LSock := THandle(INVALID_HANDLE_VALUE__);

    FLifeCycleLock.Lock;
    try
      // Only the first caller transitions to csClosed.
      if TConnectStatus(FConnectStatus) <> csClosed then
        begin
          FConnectStatus := Integer(csClosed);
          LSock := FSocket;
          FSocket := THandle(INVALID_HANDLE_VALUE__);
          LDoClose := True;
        end;
    finally
      FLifeCycleLock.UnLock;
    end;

    if LDoClose and (LSock <> INVALID_HANDLE_VALUE__) then
      begin
        {$IFDEF LEAK_TRACE}
        WriteLn(StdErr, '[leak] close uid=', UID, ' fd=', LSock);
        {$ENDIF}
        TSocketAPI.CloseSocket(LSock);
        // TriggerDisconnected may remove the last entry from FConnections.
        // LSelf still holds an interface reference, so Self remains valid
        // until this procedure exits.
        if FOwner <> nil then
          FOwner.TriggerDisconnected(Self);
      end;
  finally
    LSelf := nil;
  end;
end;

{ *
  * Disconnect - gracefully shutdown the socket (send FIN).
  * Uses the same lifecycle lock as Close(), so Close()/Disconnect() cannot
  * race with each other.
}
procedure TAbstractCrossConnection.Disconnect;
var
  LSock: THandle;
  LSelf: ICrossData;
  LDoShutdown: Boolean;
begin
  LSelf := Self;
  try
    LDoShutdown := False;
    LSock := THandle(INVALID_HANDLE_VALUE__);

    FLifeCycleLock.Lock;
    try
      if not(ConnectStatus in [csDisconnected, csClosed]) then
        begin
          FConnectStatus := Integer(csDisconnected);
          LSock := FSocket;
          LDoShutdown := True;
        end;
    finally
      FLifeCycleLock.UnLock;
    end;

    if LDoShutdown and (LSock <> INVALID_HANDLE_VALUE__) then
      TSocketAPI.Shutdown(LSock, 2);
  finally
    LSelf := nil;
  end;
end;

function TAbstractCrossConnection.GetConnectStatus: TConnectStatus;
begin
  Result := TConnectStatus(FConnectStatus);
end;

function TAbstractCrossConnection.GetConnectType: TConnectType;
begin
  Result := FConnectType;
end;

function TAbstractCrossConnection.GetIsClosed: Boolean;
begin
  Result := (TConnectStatus(FConnectStatus) = csClosed);
end;

function TAbstractCrossConnection.GetPeerAddr: SystemString;
begin
  Result := FPeerAddr;
end;

function TAbstractCrossConnection.GetPeerPort: Word;
begin
  Result := FPeerPort;
end;

function TAbstractCrossConnection.GetUIDTag: Byte;
begin
  Result := UID_CONNECTION;
end;

procedure TAbstractCrossConnection.SendBuf(ABuffer: Pointer; ACount: Integer;
  const ACallback: TProc_ICrossConnection_Boolean);
begin
  DirectSend(ABuffer, ACount, ACallback);
end;

{ *
  * UpdateAddr - also fetch peer address/port via getpeername.
}
procedure TAbstractCrossConnection.UpdateAddr;
var
  LAddr: TRawSockAddrIn;
begin
  inherited;

  FillChar(LAddr, SizeOf(TRawSockAddrIn), 0);
  LAddr.AddrLen := SizeOf(LAddr.Addr6);
  if (TSocketAPI.GetPeerName(FSocket, @LAddr.Addr, LAddr.AddrLen) = 0) then
      TSocketAPI.ExtractAddrInfo(@LAddr.Addr, LAddr.AddrLen, FPeerAddr, FPeerPort);
end;

function TAbstractCrossConnection._SetConnectStatus(
  const AStatus: TConnectStatus): TConnectStatus;
begin
  FConnectStatus := Integer(AStatus);
  Result := TConnectStatus(FConnectStatus);
end;

{ *
  * DirectSend - wraps the engine's Send method with a bridge callback.
  * The bridge releases itself after the callback fires.
}
procedure TAbstractCrossConnection.DirectSend(ABuffer: Pointer; ACount: Integer;
  const ACallback: TProc_ICrossConnection_Boolean);
var
  LConnection: ICrossConnection;
  bridge_: TDirectSend_Bridge_;
begin
  LConnection := Self as ICrossConnection;

  if (FSocket = INVALID_HANDLE_VALUE__)
    or IsClosed then
    begin
      if Assigned(ACallback) then
          ACallback(LConnection, False);
      Exit;
    end;

  bridge_ := TDirectSend_Bridge_.Create;
  bridge_.FOwner := FOwner;
  bridge_.LBuffer := ABuffer;
  bridge_.ACount := ACount;
  bridge_.ACallback := ACallback;
  FOwner.Send(LConnection, bridge_.LBuffer, bridge_.ACount, bridge_.Do_CallBack);
end;

procedure TDirectSend_Bridge_.Do_CallBack(AConnection: ICrossConnection; ASuccess: Boolean);
begin
  if ASuccess then
    if FOwner <> nil then
      FOwner.TriggerSent(AConnection, LBuffer, ACount);

  if Assigned(ACallback) then
    begin
      try
          ACallback(AConnection, ASuccess);
      except
      end;
    end;
  DisposeObject(Self);
end;

initialization
  // Class-level lifecycle lock shared by every TAbstractCrossConnection.
  // Must exist before any connection instance is created.
  TAbstractCrossConnection.FLifeCycleLock := TCritical.Create('TAbstractCrossConnection.FLifeCycleLock');

finalization
  DisposeObjectAndNil(TAbstractCrossConnection.FLifeCycleLock);

end.
