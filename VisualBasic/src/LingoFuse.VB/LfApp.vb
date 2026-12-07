' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfApp.vb
' ============================================================================
' LfApp — an application exposed on the LingoFuse mesh.
' ============================================================================
' An application is the unit of addressability: peers call it by application
' name, or reach it by UID / P2P group name. Its APIs must be registered
' BEFORE the app is bound to a client (PrepareClient), otherwise the mesh
' registration carries an empty API list and the first call can time out.
'
' The typical service shape is:
'
'     Using app As New LfApp("demo", "worker node")
'         app.RegisterCall("add", "adds two integers", AddressOf OnAdd)
'         LfFramework.PrepareClient("ipc:cross", app)
'         LfFramework.PrepareDone()
'         ' ... run ...
'     End Using
'
' CALLBACK THREADING
' ------------------
' Handlers run on a TCompute worker thread. They must not call blocking
' LingoFuse functions (Call / LocalCall / PrepareDone / Shutdown), because
' those wait on the very thread pool that has to deliver the reply. Read and
' write the handed-in LfData objects, copy what you need, and return.
'
' HANDLER EXCEPTIONS
' ------------------
' Any exception thrown by a handler is caught by the wrapper and reported to
' LfDiagnostics. It never reaches the native stack, and the peer always gets a
' reply (possibly empty).
' ============================================================================

Imports System.Collections.Generic
Imports System.Runtime.InteropServices
Imports LingoFuse.Native

Namespace LingoFuse

    ''' <summary>
    ''' Handle to a LingoFuse application plus its registered API handlers.
    ''' </summary>
    Public NotInheritable Class LfApp
        Implements IDisposable

        Private ReadOnly _pinnedCallbacks As New Dictionary(Of String, System.Delegate)(StringComparer.OrdinalIgnoreCase)
        Private _handle As IntPtr
        Private _disposed As Boolean
        Private _freedByShutdown As Boolean

        ''' <summary>
        ''' Creates an application with the given name and description.
        ''' </summary>
        ''' <param name="appName">
        ''' Application name used by App-name addressing. It must be unique
        ''' within the mesh, otherwise peers cannot tell the two apart.
        ''' </param>
        ''' <param name="description">Human readable description, may be empty.</param>
        Public Sub New(appName As String, description As String)
            If String.IsNullOrEmpty(appName) Then
                Throw New ArgumentException("An application needs a non-empty name.", NameOf(appName))
            End If

            _handle = LfUtf8.With2(
                appName,
                If(description, String.Empty),
                Function(namePtr As IntPtr, descPtr As IntPtr) As IntPtr
                    Return LfNative.LF_CreateApp(namePtr, descPtr)
                End Function)

            If _handle = IntPtr.Zero Then
                Throw New LfRegistrationException(
                    $"The native layer refused to create application '{appName}'.", appName)
            End If

            ' LF_Shutdown destroys every application in the process, not only the
            ' ones the caller remembers, so the framework keeps a weak registry
            ' in order to invalidate them all at that moment.
            LfFramework.TrackApp(Me)
        End Sub

        ''' <summary>Raw application handle. Internal: used by LfFramework.</summary>
        Friend ReadOnly Property Raw As IntPtr
            Get
                Return _handle
            End Get
        End Property

        ''' <summary>True while the application handle is alive.</summary>
        Public ReadOnly Property IsValid As Boolean
            Get
                Return Not _disposed AndAlso _handle <> IntPtr.Zero
            End Get
        End Property

        ''' <summary>Name of the application as the native layer sees it.</summary>
        Public ReadOnly Property Name As String
            Get
                EnsureNotDisposed()
                Return LfUtf8.FromPtr(LfNative.LF_Get_AppName(_handle))
            End Get
        End Property

        ' ====================================================================
        ' API registration
        ' ====================================================================

        ''' <summary>
        ''' Registers a Call (request/response) API.
        ''' </summary>
        ''' <param name="apiName">API name used by peers. Case insensitive.</param>
        ''' <param name="description">Human readable description, may be empty.</param>
        ''' <param name="handler">
        ''' Invoked with (input, output). Read the request from input, write the
        ''' reply to output.
        ''' </param>
        ''' <returns>True on success, False when the name is already taken.</returns>
        Public Function RegisterCall(
            apiName As String,
            description As String,
            handler As Action(Of LfData, LfData)) As Boolean

            EnsureNotDisposed()
            LfCallbackContext.ThrowIfInsideCallback("RegisterCall")
            ValidateApiName(apiName)

            Dim callback As LfCallCallback =
                Sub(trigger As IntPtr, input As IntPtr, output As IntPtr)
                    ' The engine owns this thread until the callback returns.
                    Using LfCallbackContext.Enter()
                        Dim request As LfData = LfData.FromHandle(input, apiName, ownsHandle:=False)
                        Dim reply As LfData = LfData.FromHandle(output, apiName, ownsHandle:=False)
                        Try
                            handler(request, reply)
                        Catch ex As Exception
                            LfDiagnostics.ReportCallbackError(apiName, ex)
                        End Try
                    End Using
                End Sub

            Dim ok As Boolean = LfUtf8.With2(
                apiName,
                If(description, String.Empty),
                Function(namePtr As IntPtr, descPtr As IntPtr) As Boolean
                    Return LfNative.LF_RegisterCall(
                        _handle, namePtr, descPtr, IntPtr.Zero,
                        Marshal.GetFunctionPointerForDelegate(callback)) <> 0
                End Function)

            PinCallback(apiName, callback, ok)
            Return ok
        End Function

        ''' <summary>
        ''' Registers a Notify (one way) API.
        ''' </summary>
        ''' <param name="apiName">API name used by peers. Case insensitive.</param>
        ''' <param name="description">Human readable description, may be empty.</param>
        ''' <param name="handler">Invoked with the input payload.</param>
        ''' <returns>True on success, False when the name is already taken.</returns>
        Public Function RegisterNotify(
            apiName As String,
            description As String,
            handler As Action(Of LfData)) As Boolean

            EnsureNotDisposed()
            LfCallbackContext.ThrowIfInsideCallback("RegisterNotify")
            ValidateApiName(apiName)

            Dim callback As LfNotifyCallback =
                Sub(trigger As IntPtr, input As IntPtr)
                    Using LfCallbackContext.Enter()
                        Dim request As LfData = LfData.FromHandle(input, apiName, ownsHandle:=False)
                        Try
                            handler(request)
                        Catch ex As Exception
                            LfDiagnostics.ReportCallbackError(apiName, ex)
                        End Try
                    End Using
                End Sub

            Dim ok As Boolean = LfUtf8.With2(
                apiName,
                If(description, String.Empty),
                Function(namePtr As IntPtr, descPtr As IntPtr) As Boolean
                    Return LfNative.LF_RegisterNotify(
                        _handle, namePtr, descPtr, IntPtr.Zero,
                        Marshal.GetFunctionPointerForDelegate(callback)) <> 0
                End Function)

            PinCallback(apiName, callback, ok)
            Return ok
        End Function

        ''' <summary>
        ''' Removes a previously registered API.
        ''' </summary>
        ''' <returns>True when the API existed and was removed.</returns>
        Public Function Unregister(apiName As String) As Boolean
            EnsureNotDisposed()
            ' Mutating the dispatch table while the engine is executing it is
            ' how use-after-free crashes start.
            LfCallbackContext.ThrowIfInsideCallback("Unregister")
            ValidateApiName(apiName)

            Dim removed As Boolean = LfUtf8.With1(
                apiName,
                Function(namePtr As IntPtr) As Boolean
                    Return LfNative.LF_Unregister(_handle, namePtr) <> 0
                End Function)

            If removed Then
                SyncLock _pinnedCallbacks
                    _pinnedCallbacks.Remove(apiName)
                End SyncLock
            End If

            Return removed
        End Function

        ' ====================================================================
        ' Local invocation (same process, no network)
        ' ====================================================================

        ''' <summary>
        ''' Invokes a registered Call API inside the current process, bypassing
        ''' transport entirely.
        ''' </summary>
        ''' <param name="param">
        ''' Request payload. Its ApiName selects the target API.
        ''' </param>
        ''' <returns>
        ''' A caller-owned reply handle. Unlike the network path, a local call
        ''' always produces a handle; its size is 0 when the handler wrote nothing.
        ''' </returns>
        Public Function LocalCall(param As LfData) As LfData
            EnsureNotDisposed()
            ' LF_LocalCall executes the handler on the calling thread. Doing that
            ' from inside another callback means nesting the engine in itself.
            LfCallbackContext.ThrowIfInsideCallback("LocalCall")
            If param Is Nothing Then
                Throw New ArgumentNullException(NameOf(param))
            End If

            Dim replyHandle As IntPtr = LfNative.LF_LocalCall(_handle, param.Raw)
            Return LfData.FromHandle(replyHandle, param.ApiName, ownsHandle:=True)
        End Function

        ''' <summary>
        ''' Invokes a registered Notify API inside the current process.
        ''' </summary>
        Public Sub LocalNotify(param As LfData)
            EnsureNotDisposed()
            LfCallbackContext.ThrowIfInsideCallback("LocalNotify")
            If param Is Nothing Then
                Throw New ArgumentNullException(NameOf(param))
            End If

            LfNative.LF_LocalNotify(_handle, param.Raw)
        End Sub

        ' ====================================================================
        ' Mesh binding
        ' ====================================================================

        ''' <summary>
        ''' Binds the application to every currently unbound client.
        ''' </summary>
        ''' <returns>
        ''' Number of clients bound. Zero means no free client, or that the
        ''' simulated main thread is not running yet (call it after PrepareDone).
        ''' </returns>
        Public Function Bind() As Integer
            EnsureNotDisposed()
            Return LfNative.LF_BindApp(_handle)
        End Function

        ' ====================================================================
        ' Lifetime
        ' ====================================================================

        ''' <summary>
        ''' Detaches the application from the mesh. The underlying native object
        ''' stays alive in the global pool until LfFramework.Shutdown.
        ''' </summary>
        Public Sub Dispose() Implements IDisposable.Dispose
            If _disposed Then
                Return
            End If

            ' Freeing the app while the engine is running one of its callbacks
            ' leaves the worker holding a dangling app pointer.
            If LfCallbackContext.IsInsideCallback Then
                Throw New LfUsageException(
                    "LfApp.Dispose cannot be called from inside a callback owned by this application.")
            End If

            _disposed = True

            If _handle <> IntPtr.Zero Then
                LfNative.LF_FreeApp(_handle)
                _handle = IntPtr.Zero
            End If

            LfFramework.UntrackApp(Me)

            ' Handlers are released here: the native side no longer holds their
            ' entry points once the app is detached.
            SyncLock _pinnedCallbacks
                _pinnedCallbacks.Clear()
            End SyncLock
        End Sub

        ''' <summary>
        ''' Marks the handle as dead because LF_Shutdown already destroyed it.
        ''' </summary>
        ''' <remarks>
        ''' LF_Shutdown tears down every TLF_App object in the process, which a
        ''' trace confirms with a "TLF_App.Destroy" line per application. Keeping
        ''' the old pointer would let the caller hand a dangling handle back to the
        ''' engine, so the binding drops it without calling LF_FreeApp a second
        ''' time. Called by LfFramework.Shutdown.
        ''' </remarks>
        Friend Sub InvalidateAfterShutdown()
            If _disposed Then
                Return
            End If

            _disposed = True
            _freedByShutdown = True
            _handle = IntPtr.Zero

            SyncLock _pinnedCallbacks
                _pinnedCallbacks.Clear()
            End SyncLock
        End Sub

        ' ====================================================================
        ' Internals
        ' ====================================================================

        Private Sub PinCallback(apiName As String, callback As System.Delegate, registered As Boolean)
            ' A rejected registration is not stored: there is no native pointer
            ' that could still reference the thunk.
            If Not registered Then
                Return
            End If

            SyncLock _pinnedCallbacks
                _pinnedCallbacks(apiName) = callback
            End SyncLock
        End Sub

        Private Shared Sub ValidateApiName(apiName As String)
            If String.IsNullOrEmpty(apiName) Then
                Throw New ArgumentException("An API needs a non-empty name.", NameOf(apiName))
            End If
        End Sub

        Private Sub EnsureNotDisposed()
            If _freedByShutdown Then
                Throw New ObjectDisposedException(
                    NameOf(LfApp),
                    "LfFramework.Shutdown destroyed this application handle; create a new LfApp instead of reusing it.")
            End If

            If _disposed Then
                Throw New ObjectDisposedException(NameOf(LfApp), "The application handle has already been released.")
            End If
        End Sub

    End Class

End Namespace
