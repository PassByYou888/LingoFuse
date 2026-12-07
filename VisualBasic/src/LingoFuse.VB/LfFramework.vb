' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfFramework.vb
' ============================================================================
' LfFramework — the process wide facade of the LingoFuse runtime.
' ============================================================================
' This class mirrors the C ABI one to one, but with .NET friendly shapes:
'
'   * strings in, strings out (UTF-8 handled internally)
'   * LfData in, LfData out (ownership documented per method)
'   * Task(Of LfData) for asynchronous calls
'   * Boolean for yes/no queries
'
' LIFECYCLE (the order matters, and it is the same in every binding)
' ------------------------------------------------------------------
'   Service side:  ResetPrepare -> PrepareService -> create LfApp ->
'                  register APIs -> PrepareClient -> PrepareDone
'   Client side:   ResetPrepare -> PrepareClient(endpoint, Nothing) ->
'                  PrepareDone -> Call / Notify
'   Teardown:      ExitMainThread -> app.Dispose -> Shutdown
'
' APIs MUST be registered before PrepareClient. Registering afterwards
' leaves the mesh advertisement with an empty API list and the first call
' against the new application can time out.
'
' THREE ADDRESSING MODES, ONE PAYLOAD TYPE
' ----------------------------------------
'   App name  : Call("demo", ...)            local-first routing
'   UID       : CallByUid(uid, ...)          universal route to one session
'   P2P group : CallByP2PName("workers", ...) not local-first, hashed to a
'                                             member of the group
'
' Only the address changes; the wire format never does.
'
' ASYNCHRONOUS CALLS
' ------------------
' Three styles are offered:
'
'   1. Task based        : Await LfFramework.CallAsync(...)
'   2. Callback based    : LfFramework.CallAsync(app, param, Sub(reply) ...)
'   3. Raw completion    : not exposed; the two above cover every use.
'
' The completion callback runs on a native worker thread and its result
' handle is owned by the framework. The binding copies the bytes into a fresh
' caller-owned handle before any user code sees it, so a VB handler can store
' the LfData, hand it to another thread, or dispose it, all safely.
'
' VALIDATION NOTE FOR P2PNAME ASYNC CALLS
' ---------------------------------------
' When the service side cannot find a member of the requested P2P group, the
' native layer never invokes the completion callback. Every async helper here
' therefore installs a watchdog: a task that would otherwise hang for ever is
' faulted with LfCallException after timeout + grace instead.
' ============================================================================

Imports System.Collections.Concurrent
Imports System.Collections.Generic
Imports System.Diagnostics
Imports System.Runtime.InteropServices
Imports System.Threading
Imports System.Threading.Tasks
Imports LingoFuse.Native

Namespace LingoFuse

    ''' <summary>Process wide entry point for the LingoFuse runtime.</summary>
    Public NotInheritable Class LfFramework

        ''' <summary>Default timeout used by synchronous and asynchronous calls.</summary>
        Public Const DefaultCallTimeout As ULong = 5000UL

        ''' <summary>
        ''' Grace period added to the caller supplied timeout before the
        ''' asynchronous watchdog faults an operation that never completes.
        ''' </summary>
        Private Const AsyncWatchdogGraceMs As Integer = 5000

        Private Shared ReadOnly AsyncOps As New ConcurrentDictionary(Of Long, AsyncOperation)()
        Private Shared AsyncToken As Long = 0

        ' Async delegates are pinned for the process lifetime. The native side
        ' may keep the function pointer after the binding has stopped waiting,
        ' and calling a collected thunk would crash the process. The set is
        ' small (one delegate per outstanding-then-abandoned call), so the
        ' retention is bounded in practice.
        Private Shared ReadOnly AsyncCallbackRoots As New List(Of LfAsyncResultCallback)()
        Private Shared ReadOnly AsyncRootLock As New Object()

        ' P2P API handlers and network event handlers are pinned until they are
        ' unregistered / cleared.
        Private Shared ReadOnly P2pCallbacks As New Dictionary(Of String, System.Delegate)(StringComparer.OrdinalIgnoreCase)
        Private Shared ReadOnly P2pLock As New Object()
        Private Shared _onConnect As LfNetworkEventCallback
        Private Shared _onDisconnect As LfNetworkEventCallback

        ' User handlers behind the network event trampolines, kept so that a
        ' rebuild can reinstall them after the engine was torn down.
        Private Shared _userOnConnect As Action(Of String)
        Private Shared _userOnDisconnect As Action(Of String)

        ' Prepare commands are replayed by Rebuild(). LingoFuse calls a timeout
        ' on Call a permanent stall of that connection (FWaitOnResult is never
        ' reset), so the documented recovery is shut down, reset, prepare again.
        ' Remembering the commands here is what makes that one call.
        Private Shared ReadOnly PrepareStash As New List(Of PreparedCommand)()
        Private Shared ReadOnly PrepareLock As New Object()

        ' Live applications, weakly referenced. LF_Shutdown destroys every
        ' TLF_App in the process (the trace shows one "TLF_App.Destroy" line per
        ' application, including ones another component created), so the binding
        ' has to invalidate all of them at that moment; otherwise a caller could
        ' hand a dangling pointer back to the engine.
        Private Shared ReadOnly LiveApps As New List(Of WeakReference)()
        Private Shared ReadOnly LiveAppsLock As New Object()

        ' How long Rebuild waits for the simulated main thread to run down.
        Private Const RebuildStopTimeoutMs As Integer = 8000

        Private Sub New()
        End Sub

        ' ====================================================================
        ' Diagnostics
        ' ====================================================================

        ''' <summary>
        ''' Directory the native library was loaded from, or an empty string when
        ''' it came from the operating system search path.
        ''' </summary>
        Public Shared ReadOnly Property NativeDirectory As String
            Get
                Return LfNative.ResolvedDirectory
            End Get
        End Property

        ''' <summary>File name of the native library for the current platform.</summary>
        Public Shared ReadOnly Property NativeFileName As String
            Get
                Return LfNative.PlatformFileName()
            End Get
        End Property

        ''' <summary>
        ''' Forces the native runtime to load and returns True when it is usable.
        ''' The exception carries the file name that was searched for.
        ''' </summary>
        Public Shared Function ProbeNativeRuntime() As Boolean
            Try
                ' Any export forces the resolver to run; the value is irrelevant.
                LfNative.LF_CheckMainThread()
                Return True
            Catch ex As DllNotFoundException
                Throw New LfNativeLoadException(
                    $"LingoFuse native runtime '{NativeFileName}' could not be loaded. " &
                    "Place it next to the executable, in a 'Binary' folder above it, " &
                    "or point LINGOFUSE_NATIVE_DIR at it.", ex)
            Catch ex As BadImageFormatException
                Throw New LfNativeLoadException(
                    $"LingoFuse native runtime '{NativeFileName}' has the wrong bitness for this process.", ex)
            End Try
        End Function

        ' ====================================================================
        ' Lifecycle
        ' ====================================================================

        ''' <summary>Clears the prepared service / client command list.</summary>
        Public Shared Sub ResetPrepare()
            LfCallbackContext.ThrowIfInsideCallback("ResetPrepare")

            SyncLock PrepareLock
                PrepareStash.Clear()
            End SyncLock

            LfNative.LF_ResetPrepare()
        End Sub

        ''' <summary>
        ''' Prepares a C4 service listening on one address and advertised as
        ''' another.
        ''' </summary>
        ''' <param name="listeningAddr">
        ''' Local bind address, for example "0.0.0.0:9898" or "ipc:cross".
        ''' </param>
        ''' <param name="physicsAddr">Address advertised to clients.</param>
        ''' <returns>An internal tag, or -1 when the address is a duplicate.</returns>
        Public Shared Function PrepareService(listeningAddr As String, physicsAddr As String) As Integer
            LfCallbackContext.ThrowIfInsideCallback("PrepareService")

            Dim tag As Integer = LfUtf8.With2(
                listeningAddr,
                physicsAddr,
                Function(listenPtr As IntPtr, physicsPtr As IntPtr) As Integer
                    Return LfNative.LF_PrepareService(listenPtr, physicsPtr)
                End Function)

            ' Only a command the engine accepted is worth replaying.
            If tag >= 0 Then
                SyncLock PrepareLock
                    PrepareStash.Add(PreparedCommand.ForService(listeningAddr, physicsAddr))
                End SyncLock
            End If

            Return tag
        End Function

        ''' <summary>
        ''' Prepares a C4 client for an endpoint.
        ''' </summary>
        ''' <param name="physicsAddr">Endpoint of the target service.</param>
        ''' <param name="app">
        ''' Application to expose, or Nothing for a pure consumer. When an
        ''' application is supplied its APIs must already be registered.
        ''' </param>
        ''' <returns>An internal tag, or -1 on a duplicate address.</returns>
        Public Shared Function PrepareClient(physicsAddr As String, app As LfApp) As Integer
            LfCallbackContext.ThrowIfInsideCallback("PrepareClient")

            Dim appHandle As IntPtr = If(app Is Nothing, IntPtr.Zero, app.Raw)
            Dim tag As Integer = LfUtf8.With1(
                physicsAddr,
                Function(addrPtr As IntPtr) As Integer
                    Return LfNative.LF_PrepareClient(addrPtr, appHandle)
                End Function)

            If tag >= 0 Then
                SyncLock PrepareLock
                    PrepareStash.Add(PreparedCommand.ForClient(physicsAddr, app))
                End SyncLock
            End If

            Return tag
        End Function

        ''' <summary>
        ''' Starts the framework with every prepared service and client.
        ''' </summary>
        ''' <returns>
        ''' 1 on success. A second call without an intervening Shutdown returns 0,
        ''' which is not a failure: the main thread is already running.
        ''' </returns>
        Public Shared Function PrepareDone() As Integer
            LfCallbackContext.ThrowIfInsideCallback("PrepareDone")
            Return LfNative.LF_PrepareDone()
        End Function

        ''' <summary>
        ''' Requests the simulated main thread to exit.
        ''' </summary>
        ''' <remarks>
        ''' DESTRUCTIVE: this call also flushes the data handle pool, releasing
        ''' every outstanding handle including permanent ones. Do not touch any
        ''' LfData after it returns.
        ''' </remarks>
        Public Shared Sub ExitMainThread()
            LfCallbackContext.ThrowIfInsideCallback("ExitMainThread")
            LfNative.LF_ExitMainThread()
        End Sub

        ''' <summary>Terminates the framework and releases every resource.</summary>
        ''' <remarks>
        ''' Idempotent. Call it last, after ExitMainThread and after disposing
        ''' every LfApp and LfData instance.
        ''' </remarks>
        Public Shared Sub Shutdown()
            ' Shutting the engine down from inside one of its own callbacks is
            ' the classic LingoFuse deadlock; the native header forbids it too.
            LfCallbackContext.ThrowIfInsideCallback("Shutdown")

            ' Stop our own background reader first: it polls the status queue,
            ' which stops answering once the engine is gone.
            LfDiagnostics.StopTraceLog()

            ' Drop our own references first: after this point the native side
            ' will not call any of them again.
            ClearNetworkEvents()

            SyncLock P2pLock
                P2pCallbacks.Clear()
            End SyncLock

            LfNative.LF_Shutdown()

            ' Every application handle is dangling now. Invalidate them before
            ' the caller can touch one, and forget the prepare commands: they
            ' describe a mesh that no longer exists.
            InvalidateApplications()

            SyncLock PrepareLock
                PrepareStash.Clear()
            End SyncLock
        End Sub

        ''' <summary>
        ''' Stops the simulated main thread and brings the same mesh back up.
        ''' </summary>
        ''' <returns>The result of the final PrepareDone, or -1 when the mesh
        ''' cannot be rebuilt.</returns>
        ''' <remarks>
        ''' <para>
        ''' This is the recovery path the engine expects after a Call timed out
        ''' against a dead peer: a timeout never resets the per-connection wait
        ''' flag, so retrying on the same connection stalls for ever, and the
        ''' documented recipe is "stop, reset the prepare list, prepare again".
        ''' </para>
        ''' <para>
        ''' It deliberately uses <see cref="ExitMainThread"/> and not Shutdown:
        ''' Shutdown also destroys every application object, and a rebuilt client
        ''' that points at a freed application reports "no app" and makes
        ''' PrepareDone return 0 (reproduced with a trace in
        ''' temp/probe/rebuild2). ExitMainThread destroys the clients and services
        ''' - which is exactly what clears the stuck wait flag - and leaves the
        ''' applications, their registered APIs and the network event handlers
        ''' intact, so the same handles can be prepared again.
        ''' </para>
        ''' <para>
        ''' As with ExitMainThread, the data handle pool is flushed: every LfData
        ''' handle obtained before the call is invalid afterwards, including
        ''' permanent ones. Any asynchronous call still in flight will never
        ''' complete; do not rebuild while the caller still waits on one.
        ''' </para>
        ''' </remarks>
        Public Shared Function Rebuild() As Integer
            LfCallbackContext.ThrowIfInsideCallback("Rebuild")

            Dim commands As List(Of PreparedCommand)
            SyncLock PrepareLock
                commands = New List(Of PreparedCommand)(PrepareStash)
            End SyncLock

            If commands.Count = 0 Then
                Return -1
            End If

            ' A client command whose application was already destroyed cannot be
            ' replayed: PrepareClient would silently receive a null handle and the
            ' engine would fall back to No_App_Info.
            For Each command As PreparedCommand In commands
                If Not command.IsService AndAlso command.Application IsNot Nothing AndAlso
                   Not command.Application.IsValid Then
                    Return -1
                End If
            Next

            Dim keepConnect As Action(Of String) = _userOnConnect
            Dim keepDisconnect As Action(Of String) = _userOnDisconnect

            ExitMainThread()

            If Not WaitMainThreadStopped(RebuildStopTimeoutMs) Then
                Return -1
            End If

            LfNative.LF_ResetPrepare()

            Dim tag As Integer = 0
            For Each command As PreparedCommand In commands
                If command.IsService Then
                    tag = LfUtf8.With2(command.Address, command.PhysicsAddress,
                        Function(listenPtr As IntPtr, physicsPtr As IntPtr) As Integer
                            Return LfNative.LF_PrepareService(listenPtr, physicsPtr)
                        End Function)
                Else
                    Dim appHandle As IntPtr = If(command.Application Is Nothing, IntPtr.Zero, command.Application.Raw)
                    tag = LfUtf8.With1(command.Address,
                        Function(addrPtr As IntPtr) As Integer
                            Return LfNative.LF_PrepareClient(addrPtr, appHandle)
                        End Function)
                End If

                If tag < 0 Then
                    ' A rejected address means the replay cannot reproduce the
                    ' original mesh; report it instead of pretending to recover.
                    Return -1
                End If
            Next

            If keepConnect IsNot Nothing OrElse keepDisconnect IsNot Nothing Then
                SetNetworkEvents(keepConnect, keepDisconnect)
            End If

            Return PrepareDone()
        End Function

        ''' <summary>
        ''' Polls CheckMainThread until the engine reports the thread has stopped.
        ''' </summary>
        Private Shared Function WaitMainThreadStopped(timeoutMs As Integer) As Boolean
            Dim clock As Stopwatch = Stopwatch.StartNew()

            Do
                If Not CheckMainThread() Then
                    Return True
                End If

                Thread.Sleep(20)
            Loop While clock.ElapsedMilliseconds < timeoutMs

            Return Not CheckMainThread()
        End Function

        ''' <summary>Registers an application so Shutdown can invalidate it.</summary>
        Friend Shared Sub TrackApp(app As LfApp)
            SyncLock LiveAppsLock
                For index As Integer = LiveApps.Count - 1 To 0 Step -1
                    If Not LiveApps(index).IsAlive Then
                        LiveApps.RemoveAt(index)
                    End If
                Next

                LiveApps.Add(New WeakReference(app))
            End SyncLock
        End Sub

        ''' <summary>Removes an application that was disposed normally.</summary>
        Friend Shared Sub UntrackApp(app As LfApp)
            SyncLock LiveAppsLock
                For index As Integer = LiveApps.Count - 1 To 0 Step -1
                    If ReferenceEquals(LiveApps(index).Target, app) Then
                        LiveApps.RemoveAt(index)
                    End If
                Next
            End SyncLock
        End Sub

        Private Shared Sub InvalidateApplications()
            Dim apps As New List(Of LfApp)

            SyncLock LiveAppsLock
                For Each entry As WeakReference In LiveApps
                    Dim app As LfApp = TryCast(entry.Target, LfApp)
                    If app IsNot Nothing Then
                        apps.Add(app)
                    End If
                Next

                LiveApps.Clear()
            End SyncLock

            For Each app As LfApp In apps
                app.InvalidateAfterShutdown()
            Next
        End Sub

        ''' <summary>True while the simulated main thread is running.</summary>
        Public Shared Function CheckMainThread() As Boolean
            Return LfNative.LF_CheckMainThread() <> 0
        End Function

        ' ====================================================================
        ' Runtime options
        ' ====================================================================

        ''' <summary>
        ''' Sets a global runtime option. Unknown names are silently ignored by
        ''' the native layer; use <see cref="LfOptions"/> for typed access.
        ''' </summary>
        Public Shared Sub SetOption(optionName As String, value As String)
            LfUtf8.With2(
                optionName,
                value,
                Sub(namePtr As IntPtr, valuePtr As IntPtr)
                    LfNative.LF_SetOption(namePtr, valuePtr)
                End Sub)
        End Sub

        ''' <summary>
        ''' Reads a global runtime option. Unknown names yield an empty string.
        ''' </summary>
        Public Shared Function GetOption(optionName As String) As String
            Return LfUtf8.With1(
                optionName,
                Function(namePtr As IntPtr) As String
                    ' The native buffer lives for about five seconds; copy now.
                    Return LfUtf8.FromPtr(LfNative.LF_GetOption(namePtr))
                End Function)
        End Function

        ' ====================================================================
        ' Application name helpers
        ' ====================================================================

        ''' <summary>
        ''' Generates a globally unique application name. Call only after
        ''' <see cref="PrepareDone"/> returned 1.
        ''' </summary>
        Public Shared Function GenerateAppName() As String
            Return LfUtf8.FromPtr(LfNative.LF_Generate_AppName())
        End Function

        ''' <summary>Returns the name of an application handle.</summary>
        Public Shared Function GetAppName(app As LfApp) As String
            If app Is Nothing Then
                Throw New ArgumentNullException(NameOf(app))
            End If
            Return LfUtf8.FromPtr(LfNative.LF_Get_AppName(app.Raw))
        End Function

        ' ====================================================================
        ' Synchronous invocation — application name addressing
        ' ====================================================================

        ''' <summary>
        ''' Performs a synchronous call addressed by application name.
        ''' </summary>
        ''' <param name="appName">Target application name.</param>
        ''' <param name="param">
        ''' Request payload. Its ApiName selects the target API; the native layer
        ''' copies the bytes synchronously, so the handle may be disposed as soon
        ''' as this method returns.
        ''' </param>
        ''' <param name="timeoutMs">
        ''' Timeout in milliseconds. Zero waits indefinitely. Defaults to
        ''' <see cref="DefaultCallTimeout"/>.
        ''' </param>
        ''' <returns>
        ''' A caller-owned reply handle. On timeout or an unreachable target the
        ''' handle has Size = 0; it is never Nothing, so always dispose it.
        ''' </returns>
        Public Shared Function [Call](appName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As LfData
            ValidatePayload(param)

            Dim replyHandle As IntPtr = LfUtf8.With1(
                appName,
                Function(namePtr As IntPtr) As IntPtr
                    Return LfNative.LF_Call(namePtr, param.Raw, timeoutMs)
                End Function)

            Dim reply As LfData = LfData.FromHandle(replyHandle, param.ApiName, ownsHandle:=True)
            If reply.Size = 0 Then
                LfDiagnostics.ReportEmptyReply("Call", appName, timeoutMs)
            End If
            Return reply
        End Function

        ''' <summary>
        ''' Like <see cref="Call"/> but returns Nothing instead of a size-0 handle
        ''' when the call times out or the target is unreachable.
        ''' </summary>
        Public Shared Function TryCall(appName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As LfData
            Dim reply As LfData = LfFramework.[Call](appName, param, timeoutMs)
            If reply.Size = 0 Then
                reply.Dispose()
                Return Nothing
            End If
            Return reply
        End Function

        ''' <summary>Sends a one-way notification; delivery order is not guaranteed.</summary>
        Public Shared Sub Notify(appName As String, param As LfData)
            ValidatePayload(param)
            LfUtf8.With1(
                appName,
                Sub(namePtr As IntPtr)
                    LfNative.LF_Notify(namePtr, param.Raw)
                End Sub)
        End Sub

        ''' <summary>
        ''' Sends a one-way notification with FIFO ordering inside the same
        ''' (application, API) pair.
        ''' </summary>
        Public Shared Sub SequencedNotify(appName As String, param As LfData)
            ValidatePayload(param)
            LfUtf8.With1(
                appName,
                Sub(namePtr As IntPtr)
                    LfNative.LF_Sequenced_Notify(namePtr, param.Raw)
                End Sub)
        End Sub

        ' ====================================================================
        ' Synchronous invocation — UID addressing
        ' ====================================================================

        ''' <summary>
        ''' Synchronous call addressed by session UID. A UID reaches every API the
        ''' target session registered, whether it was registered per application
        ''' or process wide.
        ''' </summary>
        Public Shared Function CallByUid(uid As LfUid, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As LfData
            ValidatePayload(param)
            Dim replyHandle As IntPtr = LfNative.LF_UID_Call(uid, param.Raw, timeoutMs)
            Dim reply As LfData = LfData.FromHandle(replyHandle, param.ApiName, ownsHandle:=True)
            If reply.Size = 0 Then
                LfDiagnostics.ReportEmptyReply("CallByUid", uid.ToHex(), timeoutMs)
            End If
            Return reply
        End Function

        ''' <summary>Sends a one-way notification to a session UID.</summary>
        Public Shared Sub NotifyByUid(uid As LfUid, param As LfData)
            ValidatePayload(param)
            LfNative.LF_UID_Notify(uid, param.Raw)
        End Sub

        ''' <summary>Sends an ordered one-way notification to a session UID.</summary>
        Public Shared Sub SequencedNotifyByUid(uid As LfUid, param As LfData)
            ValidatePayload(param)
            LfNative.LF_UID_Sequenced_Notify(uid, param.Raw)
        End Sub

        ' ====================================================================
        ' Synchronous invocation — P2P group name addressing
        ' ====================================================================

        ''' <summary>
        ''' Synchronous call addressed by P2P group name.
        ''' </summary>
        ''' <remarks>
        ''' P2PName routing is deliberately NOT local-first: even when the caller
        ''' hosts a member of the group, the request goes to the service for
        ''' dispatch.
        ''' </remarks>
        Public Shared Function CallByP2PName(p2pName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As LfData
            ValidatePayload(param)

            Dim replyHandle As IntPtr = LfUtf8.With1(
                p2pName,
                Function(namePtr As IntPtr) As IntPtr
                    Return LfNative.LF_P2PNAME_Call(namePtr, param.Raw, timeoutMs)
                End Function)

            Dim reply As LfData = LfData.FromHandle(replyHandle, param.ApiName, ownsHandle:=True)
            If reply.Size = 0 Then
                LfDiagnostics.ReportEmptyReply("CallByP2PName", p2pName, timeoutMs)
            End If
            Return reply
        End Function

        ''' <summary>Sends a one-way notification to a P2P group.</summary>
        Public Shared Sub NotifyByP2PName(p2pName As String, param As LfData)
            ValidatePayload(param)
            LfUtf8.With1(
                p2pName,
                Sub(namePtr As IntPtr)
                    LfNative.LF_P2PNAME_Notify(namePtr, param.Raw)
                End Sub)
        End Sub

        ''' <summary>Sends an ordered one-way notification to a P2P group.</summary>
        Public Shared Sub SequencedNotifyByP2PName(p2pName As String, param As LfData)
            ValidatePayload(param)
            LfUtf8.With1(
                p2pName,
                Sub(namePtr As IntPtr)
                    LfNative.LF_P2PNAME_Sequenced_Notify(namePtr, param.Raw)
                End Sub)
        End Sub

        ' ====================================================================
        ' Asynchronous invocation — Task style
        ' ====================================================================

        ''' <summary>Starts an asynchronous call addressed by application name.</summary>
        Public Shared Function CallAsync(appName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)

            Dim accepted As Integer = LfUtf8.With1(
                appName,
                Function(namePtr As IntPtr) As Integer
                    Return LfNative.LF_Async_Call(
                        namePtr, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
                End Function)

            Return CompleteDispatch(op, accepted)
        End Function

        ''' <summary>Starts an asynchronous sequenced call by application name.</summary>
        Public Shared Function CallSequencedAsync(appName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)

            Dim accepted As Integer = LfUtf8.With1(
                appName,
                Function(namePtr As IntPtr) As Integer
                    Return LfNative.LF_Async_Sequenced_Call(
                        namePtr, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
                End Function)

            Return CompleteDispatch(op, accepted)
        End Function

        ''' <summary>Starts an asynchronous call addressed by session UID.</summary>
        Public Shared Function CallByUidAsync(uid As LfUid, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)
            Dim accepted As Integer = LfNative.LF_UID_Async_Call(uid, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
            Return CompleteDispatch(op, accepted)
        End Function

        ''' <summary>Starts an asynchronous sequenced call by session UID.</summary>
        Public Shared Function CallByUidSequencedAsync(uid As LfUid, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)
            Dim accepted As Integer = LfNative.LF_UID_Async_Sequenced_Call(uid, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
            Return CompleteDispatch(op, accepted)
        End Function

        ''' <summary>Starts an asynchronous call addressed by P2P group name.</summary>
        Public Shared Function CallByP2PNameAsync(p2pName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)

            Dim accepted As Integer = LfUtf8.With1(
                p2pName,
                Function(namePtr As IntPtr) As Integer
                    Return LfNative.LF_P2PNAME_Async_Call(
                        namePtr, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
                End Function)

            Return CompleteDispatch(op, accepted)
        End Function

        ''' <summary>Starts an asynchronous sequenced call by P2P group name.</summary>
        Public Shared Function CallByP2PNameSequencedAsync(p2pName As String, param As LfData, Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)
            ValidatePayload(param)
            Dim op As AsyncOperation = CreateOperation(param.ApiName, timeoutMs)

            Dim accepted As Integer = LfUtf8.With1(
                p2pName,
                Function(namePtr As IntPtr) As Integer
                    Return LfNative.LF_P2PNAME_Async_Sequenced_Call(
                        namePtr, param.Raw, New IntPtr(op.Id), op.CallbackPointer)
                End Function)

            Return CompleteDispatch(op, accepted)
        End Function

        ' ====================================================================
        ' Asynchronous invocation — callback style
        ' ====================================================================

        ''' <summary>
        ''' Starts an asynchronous call addressed by application name and delivers
        ''' the reply to <paramref name="onResult"/> on a worker thread.
        ''' </summary>
        ''' <param name="appName">Target application name.</param>
        ''' <param name="param">Request payload.</param>
        ''' <param name="onResult">Receives a caller-owned reply handle.</param>
        ''' <param name="onError">Optional handler for timeouts and failures.</param>
        ''' <param name="timeoutMs">Call timeout; also feeds the watchdog.</param>
        ''' <returns>The underlying task, so the caller may await it as well.</returns>
        Public Shared Function CallAsync(
            appName As String,
            param As LfData,
            onResult As Action(Of LfData),
            Optional onError As Action(Of Exception) = Nothing,
            Optional timeoutMs As ULong = DefaultCallTimeout) As Task(Of LfData)

            If onResult Is Nothing Then
                Throw New ArgumentNullException(NameOf(onResult))
            End If

            Dim task As Task(Of LfData) = CallAsync(appName, param, timeoutMs)
            Return AttachCallback(task, onResult, onError)
        End Function

        ' ====================================================================
        ' Process wide P2P API registration
        ' ====================================================================

        ''' <summary>
        ''' Registers a process wide Call API on LF_P2P_APP. Reachable by UID and
        ''' P2PName addressing, never by application name.
        ''' </summary>
        Public Shared Function RegisterP2PCall(apiName As String, description As String, handler As Action(Of LfData, LfData)) As Boolean
            ValidateApiName(apiName)
            If handler Is Nothing Then
                Throw New ArgumentNullException(NameOf(handler))
            End If

            Dim callback As LfCallCallback =
                Sub(trigger As IntPtr, input As IntPtr, output As IntPtr)
                    Dim request As LfData = LfData.FromHandle(input, apiName, ownsHandle:=False)
                    Dim reply As LfData = LfData.FromHandle(output, apiName, ownsHandle:=False)
                    Try
                        handler(request, reply)
                    Catch ex As Exception
                        LfDiagnostics.ReportCallbackError(apiName, ex)
                    End Try
                End Sub

            Dim ok As Boolean = LfUtf8.With2(
                apiName,
                If(description, String.Empty),
                Function(namePtr As IntPtr, descPtr As IntPtr) As Boolean
                    Return LfNative.LF_Register_P2P_Call(
                        namePtr, descPtr, IntPtr.Zero,
                        Marshal.GetFunctionPointerForDelegate(callback)) <> 0
                End Function)

            PinP2pCallback(apiName, callback, ok)
            Return ok
        End Function

        ''' <summary>Registers a process wide Notify API on LF_P2P_APP.</summary>
        Public Shared Function RegisterP2PNotify(apiName As String, description As String, handler As Action(Of LfData)) As Boolean
            ValidateApiName(apiName)
            If handler Is Nothing Then
                Throw New ArgumentNullException(NameOf(handler))
            End If

            Dim callback As LfNotifyCallback =
                Sub(trigger As IntPtr, input As IntPtr)
                    Dim request As LfData = LfData.FromHandle(input, apiName, ownsHandle:=False)
                    Try
                        handler(request)
                    Catch ex As Exception
                        LfDiagnostics.ReportCallbackError(apiName, ex)
                    End Try
                End Sub

            Dim ok As Boolean = LfUtf8.With2(
                apiName,
                If(description, String.Empty),
                Function(namePtr As IntPtr, descPtr As IntPtr) As Boolean
                    Return LfNative.LF_Register_P2P_Notify(
                        namePtr, descPtr, IntPtr.Zero,
                        Marshal.GetFunctionPointerForDelegate(callback)) <> 0
                End Function)

            PinP2pCallback(apiName, callback, ok)
            Return ok
        End Function

        ''' <summary>Removes a process wide P2P API by name.</summary>
        Public Shared Function UnregisterP2P(apiName As String) As Boolean
            ValidateApiName(apiName)

            Dim removed As Boolean = LfUtf8.With1(
                apiName,
                Function(namePtr As IntPtr) As Boolean
                    Return LfNative.LF_Unregister_P2P(namePtr) <> 0
                End Function)

            If removed Then
                SyncLock P2pLock
                    P2pCallbacks.Remove(apiName)
                End SyncLock
            End If

            Return removed
        End Function

        ' ====================================================================
        ' Visibility queries
        ' ====================================================================

        ''' <summary>True when the application name is currently visible.</summary>
        ''' <remarks>
        ''' The lookup uses a local cache with roughly a three second broadcast
        ''' delay, so a freshly started peer may need a moment to appear.
        ''' </remarks>
        Public Shared Function CheckApp(appName As String) As Boolean
            Return LfUtf8.With1(appName, Function(namePtr As IntPtr) LfNative.LF_CheckApp(namePtr) <> 0)
        End Function

        ''' <summary>True when the API is currently visible for the application.</summary>
        Public Shared Function CheckApi(appName As String, apiName As String) As Boolean
            Return LfUtf8.With2(
                appName,
                apiName,
                Function(appPtr As IntPtr, apiPtr As IntPtr) As Boolean
                    Return LfNative.LF_CheckApi(appPtr, apiPtr) <> 0
                End Function)
        End Function

        ''' <summary>True when a client with the given UID is visible.</summary>
        Public Shared Function CheckUid(uid As LfUid) As Boolean
            Return LfNative.LF_Check_UID(uid) <> 0
        End Function

        ''' <summary>True when the given UID exposes the named API.</summary>
        Public Shared Function CheckUidApi(uid As LfUid, apiName As String) As Boolean
            Return LfUtf8.With1(
                apiName,
                Function(apiPtr As IntPtr) As Boolean
                    Return LfNative.LF_Check_UID_Api(uid, apiPtr) <> 0
                End Function)
        End Function

        ''' <summary>True when a client in the P2P group is visible.</summary>
        Public Shared Function CheckP2PName(p2pName As String) As Boolean
            Return LfUtf8.With1(p2pName, Function(namePtr As IntPtr) LfNative.LF_Check_P2PNAME(namePtr) <> 0)
        End Function

        ''' <summary>True when the P2P group exposes the named API.</summary>
        Public Shared Function CheckP2PNameApi(p2pName As String, apiName As String) As Boolean
            Return LfUtf8.With2(
                p2pName,
                apiName,
                Function(namePtr As IntPtr, apiPtr As IntPtr) As Boolean
                    Return LfNative.LF_Check_P2PNAME_Api(namePtr, apiPtr) <> 0
                End Function)
        End Function

        ' ====================================================================
        ' Status queue
        ' ====================================================================

        ''' <summary>Number of pending native status messages (capped at 1000).</summary>
        Public Shared Function GetStatusCount() As Integer
            Return LfNative.LF_GetStatusCount()
        End Function

        ''' <summary>
        ''' Reads one status message, or an empty string when the queue is empty.
        ''' </summary>
        Public Shared Function GetStatus() As String
            Return LfUtf8.FromPtr(LfNative.LF_GetStatus())
        End Function

        ''' <summary>Injects a custom message into the native status queue.</summary>
        Public Shared Sub PostStatus(message As String)
            LfUtf8.With1(message, Sub(ptr As IntPtr) LfNative.LF_PostStatus(ptr))
        End Sub

        ''' <summary>Drains the whole status queue into a list of strings.</summary>
        Public Shared Function DrainStatus() As List(Of String)
            Dim messages As New List(Of String)
            Dim pending As Integer = GetStatusCount()

            For index As Integer = 1 To pending
                Dim message As String = GetStatus()
                If message.Length = 0 Then
                    Exit For
                End If
                messages.Add(message)
            Next

            Return messages
        End Function

        ' ====================================================================
        ' Network events
        ' ====================================================================

        ''' <summary>
        ''' Installs global connect / disconnect handlers. Passing Nothing for a
        ''' handler disables that event.
        ''' </summary>
        ''' <param name="onConnect">Receives the endpoint string on connect.</param>
        ''' <param name="onDisconnect">Receives the endpoint string on disconnect.</param>
        Public Shared Sub SetNetworkEvents(onConnect As Action(Of String), onDisconnect As Action(Of String))
            Dim connectDelegate As LfNetworkEventCallback = Nothing
            Dim disconnectDelegate As LfNetworkEventCallback = Nothing

            If onConnect IsNot Nothing Then
                connectDelegate =
                    Sub(address As IntPtr)
                        ' Network events also arrive on engine owned threads.
                        Using LfCallbackContext.Enter()
                            InvokeNetworkHandler(onConnect, address)
                        End Using
                    End Sub
            End If

            If onDisconnect IsNot Nothing Then
                disconnectDelegate =
                    Sub(address As IntPtr)
                        Using LfCallbackContext.Enter()
                            InvokeNetworkHandler(onDisconnect, address)
                        End Using
                    End Sub
            End If

            ' The delegates must outlive this call: the native side keeps the
            ' function pointers until they are cleared.
            _onConnect = connectDelegate
            _onDisconnect = disconnectDelegate
            _userOnConnect = onConnect
            _userOnDisconnect = onDisconnect

            LfNative.LF_Set_Network_Event(
                If(connectDelegate Is Nothing, IntPtr.Zero, Marshal.GetFunctionPointerForDelegate(connectDelegate)),
                If(disconnectDelegate Is Nothing, IntPtr.Zero, Marshal.GetFunctionPointerForDelegate(disconnectDelegate)))
        End Sub

        ''' <summary>Removes both network event handlers.</summary>
        Public Shared Sub ClearNetworkEvents()
            _onConnect = Nothing
            _onDisconnect = Nothing
            _userOnConnect = Nothing
            _userOnDisconnect = Nothing
            LfNative.LF_Set_Network_Event(IntPtr.Zero, IntPtr.Zero)
        End Sub

        Private Shared Sub InvokeNetworkHandler(handler As Action(Of String), address As IntPtr)
            Try
                ' The address buffer is only valid inside the callback.
                handler(LfUtf8.FromPtr(address))
            Catch ex As Exception
                LfDiagnostics.ReportCallbackError("network_event", ex)
            End Try
        End Sub

        ' ====================================================================
        ' Asynchronous plumbing
        ' ====================================================================

        Private Shared Function CreateOperation(apiName As String, timeoutMs As ULong) As AsyncOperation
            Dim id As Long = Interlocked.Increment(AsyncToken)
            Dim watchdogMs As Integer = ComputeWatchdog(timeoutMs)
            Dim op As New AsyncOperation(id, apiName, watchdogMs, AddressOf RemoveOperation)

            If Not AsyncOps.TryAdd(id, op) Then
                ' Cannot happen while ids are unique, but never let it corrupt
                ' the table silently.
                op.Abort("could not register the asynchronous operation")
                Return op
            End If

            ' Pin the completion delegate for the process lifetime.
            SyncLock AsyncRootLock
                AsyncCallbackRoots.Add(op.Callback)
            End SyncLock

            Return op
        End Function

        Private Shared Function ComputeWatchdog(timeoutMs As ULong) As Integer
            If timeoutMs = 0UL Then
                ' "Wait forever" is not observable in a managed task; use the
                ' native async grace period instead of hanging the caller.
                Return 60000
            End If

            Dim total As ULong = timeoutMs + CULng(AsyncWatchdogGraceMs)
            If total > 120000UL Then
                total = 120000UL
            End If
            Return CInt(total)
        End Function

        Private Shared Function CompleteDispatch(op As AsyncOperation, accepted As Integer) As Task(Of LfData)
            If accepted = 0 Then
                ' The native side rejected the request before queueing it, so the
                ' completion callback will never fire.
                op.Abort("the native layer refused to queue the call")
            End If
            Return op.Completion.Task
        End Function

        Private Shared Sub RemoveOperation(id As Long)
            Dim removed As AsyncOperation = Nothing
            AsyncOps.TryRemove(id, removed)
        End Sub

        Private Shared Function AttachCallback(
            task As Task(Of LfData),
            onResult As Action(Of LfData),
            onError As Action(Of Exception)) As Task(Of LfData)

            task.ContinueWith(
                Sub(completed As Task(Of LfData))
                    If completed.IsFaulted Then
                        Dim cause As Exception = If(completed.Exception IsNot Nothing,
                                                    completed.Exception.GetBaseException(),
                                                    New LfException("Asynchronous call failed."))
                        If onError IsNot Nothing Then
                            Try
                                onError(cause)
                            Catch ex As Exception
                                LfDiagnostics.ReportCallbackError("async-callback", ex)
                            End Try
                        Else
                            LfDiagnostics.ReportCallbackError("async-callback", cause)
                        End If
                        Return
                    End If

                    If completed.IsCanceled Then
                        If onError IsNot Nothing Then
                            Try
                                onError(New LfException("Asynchronous call was canceled."))
                            Catch ex As Exception
                                LfDiagnostics.ReportCallbackError("async-callback", ex)
                            End Try
                        End If
                        Return
                    End If

                    Try
                        onResult(completed.Result)
                    Catch ex As Exception
                        LfDiagnostics.ReportCallbackError("async-callback", ex)
                    End Try
                End Sub,
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default)

            Return task
        End Function

        ''' <summary>
        ''' One in-flight asynchronous call: correlation id, completion source,
        ''' pinned delegate and watchdog.
        ''' </summary>
        Private NotInheritable Class AsyncOperation

            Friend ReadOnly Id As Long
            Friend ReadOnly ApiName As String

            ' RunContinuationsAsynchronously matters here: without it a user
            ' continuation would run on the engine's callback thread, inside the
            ' native callback. Any request issued there is refused by the
            ' re-entrancy guard, and any long work would stall the worker.
            Friend ReadOnly Completion As New TaskCompletionSource(Of LfData)(TaskCreationOptions.RunContinuationsAsynchronously)
            Friend ReadOnly Callback As LfAsyncResultCallback

            Private ReadOnly _removeSelf As Action(Of Long)
            Private _timer As Timer
            Private _settled As Integer

            Friend Sub New(id As Long, apiName As String, watchdogMs As Integer, removeSelf As Action(Of Long))
                Me.Id = id
                Me.ApiName = apiName
                _removeSelf = removeSelf
                Callback = AddressOf OnNativeResult

                If watchdogMs > 0 Then
                    _timer = New Timer(AddressOf OnWatchdog, Nothing, watchdogMs, Timeout.Infinite)
                End If
            End Sub

            Friend ReadOnly Property CallbackPointer As IntPtr
                Get
                    Return Marshal.GetFunctionPointerForDelegate(Callback)
                End Get
            End Property

            ''' <summary>Fails an operation that was never queued.</summary>
            Friend Sub Abort(reason As String)
                If Not TrySettle() Then
                    Return
                End If

                ReleaseResources()
                Completion.TrySetException(
                    New LfCallException($"Asynchronous call to '{ApiName}' failed: {reason}.", "(async)", ApiName))
            End Sub

            ''' <summary>
            ''' Native completion. Runs on a worker thread; the result handle is
            ''' framework owned and dies as soon as this method returns.
            ''' </summary>
            Private Sub OnNativeResult(data As IntPtr, result As IntPtr)
                Using LfCallbackContext.Enter()
                    Dim payload As Byte()
                    Try
                        payload = LfData.FromHandle(result, ApiName, ownsHandle:=False).CopyWholeBuffer()
                    Catch ex As Exception
                        If TrySettle() Then
                            ReleaseResources()
                            Completion.TrySetException(ex)
                        End If
                        Return
                    End Try

                    If Not TrySettle() Then
                        ' Already timed out. The handle must not be touched any more,
                        ' and nobody is waiting for the result.
                        Return
                    End If

                    ReleaseResources()

                    Dim reply As New LfData(ApiName)
                    If payload.Length > 0 Then
                        reply.WriteBytes(payload)
                    End If
                    reply.Rewind()

                    Completion.TrySetResult(reply)
                End Using
            End Sub

            Private Sub OnWatchdog(state As Object)
                If Not TrySettle() Then
                    Return
                End If

                ReleaseResources()
                Completion.TrySetException(
                    New LfCallException(
                        $"Asynchronous call to '{ApiName}' did not complete before the watchdog expired.",
                        "(async)", ApiName))
            End Sub

            Private Function TrySettle() As Boolean
                Return Interlocked.Exchange(_settled, 1) = 0
            End Function

            Private Sub ReleaseResources()
                Dim timer As Timer = _timer
                _timer = Nothing
                If timer IsNot Nothing Then
                    timer.Dispose()
                End If

                If _removeSelf IsNot Nothing Then
                    _removeSelf(Id)
                End If
            End Sub

        End Class

        ' ====================================================================
        ' Argument validation
        ' ====================================================================

        Private Shared Sub ValidatePayload(param As LfData)
            ' Every outbound path (call, notify, sequenced, uid, p2p, async)
            ' funnels through here, which makes it the one place where the
            ' "no re-entry from a callback" rule has to be enforced. See
            ' LfCallbackContext for why the engine cannot report this itself.
            LfCallbackContext.ThrowIfInsideCallback("A LingoFuse request")

            If param Is Nothing Then
                Throw New ArgumentNullException(NameOf(param))
            End If
            If Not param.IsValid Then
                Throw New ObjectDisposedException(NameOf(LfData), "The payload handle has already been released.")
            End If
        End Sub

        Private Shared Sub ValidateApiName(apiName As String)
            If String.IsNullOrEmpty(apiName) Then
                Throw New ArgumentException("An API needs a non-empty name.", NameOf(apiName))
            End If
        End Sub

        Private Shared Sub PinP2pCallback(apiName As String, callback As System.Delegate, registered As Boolean)
            If Not registered Then
                Return
            End If

            SyncLock P2pLock
                P2pCallbacks(apiName) = callback
            End SyncLock
        End Sub

        ''' <summary>
        ''' One remembered prepare command. A client command keeps a strong
        ''' reference to its application so that a rebuild can bind the same
        ''' handle again; the reference dies with the next ResetPrepare.
        ''' </summary>
        Private NotInheritable Class PreparedCommand

            Friend ReadOnly IsService As Boolean
            Friend ReadOnly Address As String
            Friend ReadOnly PhysicsAddress As String
            Friend ReadOnly Application As LfApp

            Private Sub New(isService As Boolean, address As String, physicsAddress As String, app As LfApp)
                Me.IsService = isService
                Me.Address = address
                Me.PhysicsAddress = physicsAddress
                Me.Application = app
            End Sub

            Friend Shared Function ForService(listeningAddr As String, physicsAddr As String) As PreparedCommand
                Return New PreparedCommand(True, listeningAddr, physicsAddr, Nothing)
            End Function

            Friend Shared Function ForClient(physicsAddr As String, app As LfApp) As PreparedCommand
                Return New PreparedCommand(False, physicsAddr, String.Empty, app)
            End Function

        End Class

    End Class

End Namespace
