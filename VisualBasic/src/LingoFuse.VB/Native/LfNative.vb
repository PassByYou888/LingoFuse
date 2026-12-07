' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/Native/LfNative.vb
' ============================================================================
' LfNative — the complete P/Invoke surface of the LingoFuse C ABI.
' ============================================================================
' This is the ONLY file in the binding that declares native imports.
' Every managed wrapper (LfData, LfApp, LfFramework) goes through these
' declarations, which keeps the ABI contract in a single auditable place.
'
' The declarations are grouped and ordered to match the export section of
' Z.LingoFuse_Export.pas. All 59 exported symbols are declared; EntryPoint
' strings are case sensitive and match the Pascal source exactly.
'
' CALLING CONVENTION
' ------------------
' Every function and every callback uses cdecl. On x64 Windows the calling
' convention is unified, but declaring cdecl keeps the 32-bit build correct
' as well.
'
' STRING PARAMETERS
' -----------------
' String parameters are passed as IntPtr pointing to UTF-8, NUL terminated
' buffers. They are produced by LfUtf8.Alloc and released immediately after
' the call, because the native side copies the text synchronously.
'
' String and buffer RETURN values are also IntPtr. The native side owns that
' memory and releases it about five seconds after the call, so the value must
' be copied immediately (LfUtf8.FromPtr never keeps the pointer).
'
' UID PARAMETERS
' --------------
' A UID is a 32-byte aggregate (Pascal TP2P_UID___ = array[0..31] of Byte).
' It is passed BY VALUE for argument positions, expressed here as the
' blittable LfUid structure (four ULong fields, 32 bytes, no padding).
' The single RETURN position (LF_Get_P2P_UID) returns an IntPtr to a
' library-owned 32-byte buffer and is handled separately.
'
' CALLBACK PARAMETERS
' -------------------
' Callback parameters are declared as IntPtr, not as delegates. The binding
' converts a managed delegate with Marshal.GetFunctionPointerForDelegate and
' keeps a strong reference to the delegate for as long as the native side
' may call it. Declaring IntPtr makes that lifetime explicit, avoids VB
' delegate marshalling surprises, and produces exactly the same ABI as the
' C# binding's direct delegate parameters.
'
' LIBRARY RESOLUTION
' ------------------
' The logical library name is "LingoFuse". A DllImport resolver maps it to
' the platform file name and searches, in order:
'
'   1. %LINGOFUSE_NATIVE_DIR%
'   2. the directory of the running assembly
'   3. any "Binary" directory found by walking up from the assembly directory
'   4. the operating system default search path
'
' Step 3 makes the repository layout work without touching PATH, and without
' any absolute path being written into source or project files.
' ============================================================================

Imports System.IO
Imports System.Reflection
Imports System.Runtime.InteropServices

Namespace LingoFuse.Native

    ''' <summary>
    ''' Raw C ABI imports for LingoFuse plus the platform library resolver.
    ''' </summary>
    ''' <remarks>
    ''' All members are Friend: user code must use the managed wrappers so that
    ''' handle ownership rules (who frees what, and when) are enforced in one
    ''' place.
    ''' </remarks>
    Friend NotInheritable Class LfNative

        ''' <summary>Logical library name used by every DllImport attribute.</summary>
        Friend Const LibLogicalName As String = "LingoFuse"

        ''' <summary>
        ''' Directory the native library was loaded from, or an empty string
        ''' when the operating system search path was used.
        ''' </summary>
        Friend Shared ReadOnly Property ResolvedDirectory As String
            Get
                SyncLock _resolveLock
                    Return _resolvedDirectory
                End SyncLock
            End Get
        End Property

        Private Shared _resolvedDirectory As String = String.Empty
        Private Shared _resolveLock As New Object()

        Shared Sub New()
            NativeLibrary.SetDllImportResolver(GetType(LfNative).Assembly, AddressOf ResolveLibrary)
        End Sub

        Private Sub New()
        End Sub

        ''' <summary>
        ''' DllImport resolver: maps the logical name "LingoFuse" to a concrete
        ''' platform file and returns its module handle.
        ''' </summary>
        Private Shared Function ResolveLibrary(
            libraryName As String,
            assembly As Assembly,
            searchPath As DllImportSearchPath?) As IntPtr

            If Not String.Equals(libraryName, LibLogicalName, StringComparison.Ordinal) Then
                ' Not our library: returning Zero lets the CLR continue with
                ' its default resolution for unrelated imports.
                Return IntPtr.Zero
            End If

            Dim fileName As String = PlatformFileName()
            Dim directory As String = FindNativeDirectory(fileName)

            If Not String.IsNullOrEmpty(directory) Then
                ' Dependencies of the core library (zIPC, mimalloc) are loaded
                ' first by absolute path. Once a module is in the process, the
                ' Windows loader satisfies the core library's imports by name,
                ' which avoids depending on PATH.
                PreloadDependencies(directory)

                Dim handle As IntPtr
                If NativeLibrary.TryLoad(Path.Combine(directory, fileName), handle) Then
                    SyncLock _resolveLock
                        _resolvedDirectory = directory
                    End SyncLock
                    Return handle
                End If
            End If

            Dim fallback As IntPtr
            If NativeLibrary.TryLoad(fileName, assembly, searchPath, fallback) Then
                Return fallback
            End If

            ' Returning Zero makes the CLR raise its own DllNotFoundException
            ' that names the missing module, which is the clearest diagnostic.
            Return IntPtr.Zero
        End Function

        ''' <summary>Platform specific file name of the core library.</summary>
        Friend Shared Function PlatformFileName() As String
            If RuntimeInformation.IsOSPlatform(OSPlatform.Windows) Then
                Return If(IntPtr.Size = 8, "LingoFuse64.dll", "LingoFuse32.dll")
            End If
            If RuntimeInformation.IsOSPlatform(OSPlatform.OSX) Then
                Return "liblingofuse.dylib"
            End If
            Return "liblingofuse.so"
        End Function

        ''' <summary>
        ''' Locates the directory that holds the core library, or returns an
        ''' empty string when it has to be taken from the system search path.
        ''' </summary>
        Friend Shared Function FindNativeDirectory(fileName As String) As String
            Dim overrideDir As String = Environment.GetEnvironmentVariable("LINGOFUSE_NATIVE_DIR")
            If Not String.IsNullOrWhiteSpace(overrideDir) Then
                If File.Exists(Path.Combine(overrideDir, fileName)) Then
                    Return overrideDir
                End If
            End If

            Dim baseDirectory As String = AppContext.BaseDirectory
            If File.Exists(Path.Combine(baseDirectory, fileName)) Then
                Return baseDirectory
            End If

            ' Repository layout: <repo>\Binary\LingoFuse64.dll. Walk up from the
            ' running assembly and stop at the first match.
            Dim current As DirectoryInfo = New DirectoryInfo(baseDirectory)
            Dim depth As Integer = 0
            While current IsNot Nothing AndAlso depth < 8
                Dim candidate As String = Path.Combine(current.FullName, "Binary")
                If File.Exists(Path.Combine(candidate, fileName)) Then
                    Return candidate
                End If
                current = current.Parent
                depth += 1
            End While

            Return String.Empty
        End Function

        ''' <summary>
        ''' Loads optional native dependencies from the same directory. Missing
        ''' files are ignored: they are only needed by certain build flavours.
        ''' </summary>
        Private Shared Sub PreloadDependencies(directory As String)
            If Not RuntimeInformation.IsOSPlatform(OSPlatform.Windows) Then
                Return
            End If

            Dim dependencies As String() = If(
                IntPtr.Size = 8,
                New String() {"mimalloc64.dll", "z_ipc_64.dll"},
                New String() {"mimalloc32.dll", "z_ipc_32.dll"})

            For Each name As String In dependencies
                Dim fullPath As String = Path.Combine(directory, name)
                If Not File.Exists(fullPath) Then
                    Continue For
                End If
                Dim handle As IntPtr
                ' A failure here is tolerated: the core library may still load
                ' its dependency through its own search order.
                NativeLibrary.TryLoad(fullPath, handle)
            Next
        End Sub

        ' ====================================================================
        ' Data handle operations (12 exports)
        ' ====================================================================

        ''' <summary>Creates an auto-recycled data handle bound to an API name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CreateData", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CreateData(methodName As IntPtr) As IntPtr
        End Function

        ''' <summary>Creates a permanent data handle (never auto-recycled).</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CreateData_Permanent", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CreateData_Permanent(methodName As IntPtr) As IntPtr
        End Function

        ''' <summary>Releases a data handle. A null handle is ignored.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_FreeData", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_FreeData(hnd As IntPtr)
        End Sub

        ''' <summary>Returns the internal buffer pointer; invalidated by resizes.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetBuffer", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetBuffer(hnd As IntPtr) As IntPtr
        End Function

        ''' <summary>Writes bytes at the cursor and advances it.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_WriteBuffer", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_WriteBuffer(
            hnd As IntPtr,
            <MarshalAs(UnmanagedType.LPArray)> buffer As Byte(),
            size As Long) As Long
        End Function

        ''' <summary>Reads bytes at the cursor and advances it.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_ReadBuffer", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_ReadBuffer(
            hnd As IntPtr,
            <MarshalAs(UnmanagedType.LPArray)> buffer As Byte(),
            size As Long) As Long
        End Function

        ''' <summary>Returns the read/write cursor position.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetPos", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetPos(hnd As IntPtr) As Long
        End Function

        ''' <summary>Sets the read/write cursor position.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_SetPos", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_SetPos(hnd As IntPtr, position As Long)
        End Sub

        ''' <summary>Returns the total buffer size in bytes.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetSize", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetSize(hnd As IntPtr) As Long
        End Function

        ''' <summary>Resizes the buffer; new bytes are uninitialized.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_SetSize", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_SetSize(hnd As IntPtr, size As Long)
        End Sub

        ''' <summary>
        ''' Returns a pointer to the sender's 32-byte UID. Valid only on an
        ''' INPUT handle, and only for about five seconds.
        ''' </summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Get_P2P_UID", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Get_P2P_UID(hnd As IntPtr) As IntPtr
        End Function

        ''' <summary>
        ''' Returns a pointer to the sender's P2P group name. Valid only on an
        ''' INPUT handle, and only for about five seconds.
        ''' </summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Get_P2P_Name", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Get_P2P_Name(hnd As IntPtr) As IntPtr
        End Function

        ' ====================================================================
        ' Application handle operations (5 exports)
        ' ====================================================================

        ''' <summary>Creates an application with the given name and description.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CreateApp", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CreateApp(appName As IntPtr, desc As IntPtr) As IntPtr
        End Function

        ''' <summary>Detaches an application; the object itself lives until shutdown.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_FreeApp", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_FreeApp(appHnd As IntPtr)
        End Sub

        ''' <summary>Generates a unique application name. Valid for ~5 seconds.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Generate_AppName", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Generate_AppName() As IntPtr
        End Function

        ''' <summary>Returns an application's name. Valid for ~5 seconds.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Get_AppName", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Get_AppName(appHnd As IntPtr) As IntPtr
        End Function

        ''' <summary>Binds the application to every currently unbound client.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_BindApp", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_BindApp(appHnd As IntPtr) As Integer
        End Function

        ' ====================================================================
        ' API registration — application bound (3 exports)
        ' ====================================================================

        ''' <summary>Registers a Call (request/response) API on an application.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_RegisterCall", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_RegisterCall(
            appHnd As IntPtr,
            methodName As IntPtr,
            desc As IntPtr,
            trigger As IntPtr,
            onCall As IntPtr) As Integer
        End Function

        ''' <summary>Registers a Notify (one way) API on an application.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_RegisterNotify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_RegisterNotify(
            appHnd As IntPtr,
            methodName As IntPtr,
            desc As IntPtr,
            trigger As IntPtr,
            onNotify As IntPtr) As Integer
        End Function

        ''' <summary>Removes an application bound API by name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Unregister", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Unregister(appHnd As IntPtr, methodName As IntPtr) As Integer
        End Function

        ' ====================================================================
        ' API registration — process wide P2P (3 exports)
        ' ====================================================================

        ''' <summary>Registers a process-wide Call API on LF_P2P_APP.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Register_P2P_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Register_P2P_Call(
            methodName As IntPtr,
            desc As IntPtr,
            trigger As IntPtr,
            onCall As IntPtr) As Integer
        End Function

        ''' <summary>Registers a process-wide Notify API on LF_P2P_APP.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Register_P2P_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Register_P2P_Notify(
            methodName As IntPtr,
            desc As IntPtr,
            trigger As IntPtr,
            onNotify As IntPtr) As Integer
        End Function

        ''' <summary>Removes a process-wide P2P API by name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Unregister_P2P", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Unregister_P2P(methodName As IntPtr) As Integer
        End Function

        ' ====================================================================
        ' Local execution (2 exports)
        ' ====================================================================

        ''' <summary>Runs a Call API locally; the result handle belongs to the caller.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_LocalCall", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_LocalCall(appHnd As IntPtr, param As IntPtr) As IntPtr
        End Function

        ''' <summary>Runs a Notify API locally.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_LocalNotify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_LocalNotify(appHnd As IntPtr, param As IntPtr)
        End Sub

        ' ====================================================================
        ' Network preparation (5 exports)
        ' ====================================================================

        ''' <summary>Clears the prepared service and client command list.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_ResetPrepare", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_ResetPrepare()
        End Sub

        ''' <summary>Prepares a C4 service. Returns a tag, or -1 on a duplicate.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_PrepareService", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_PrepareService(listeningAddr As IntPtr, physicsAddr As IntPtr) As Integer
        End Function

        ''' <summary>Prepares a C4 client. Returns a tag, or -1 on a duplicate.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_PrepareClient", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_PrepareClient(physicsAddr As IntPtr, appHnd As IntPtr) As Integer
        End Function

        ''' <summary>Starts the framework with everything that was prepared.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_PrepareDone", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_PrepareDone() As Integer
        End Function

        ''' <summary>Requests the simulated main thread to exit.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_ExitMainThread", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_ExitMainThread()
        End Sub

        ' ====================================================================
        ' Remote invocation — application name addressing (5 exports)
        ' ====================================================================

        ''' <summary>Synchronous call by application name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Call(appName As IntPtr, param As IntPtr, timeoutMs As ULong) As IntPtr
        End Function

        ''' <summary>Asynchronous call by application name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Async_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Async_Call(
            appName As IntPtr,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>Asynchronous sequenced (FIFO) call by application name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Async_Sequenced_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Async_Sequenced_Call(
            appName As IntPtr,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>One way notification by application name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_Notify(appName As IntPtr, param As IntPtr)
        End Sub

        ''' <summary>One way ordered notification by application name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Sequenced_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_Sequenced_Notify(appName As IntPtr, param As IntPtr)
        End Sub

        ' ====================================================================
        ' Remote invocation — UID addressing (5 exports)
        ' ====================================================================

        ''' <summary>Synchronous call by session UID.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_UID_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_UID_Call(uid As LfUid, param As IntPtr, timeoutMs As ULong) As IntPtr
        End Function

        ''' <summary>Asynchronous call by session UID.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_UID_Async_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_UID_Async_Call(
            uid As LfUid,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>Asynchronous sequenced call by session UID.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_UID_Async_Sequenced_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_UID_Async_Sequenced_Call(
            uid As LfUid,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>One way notification by session UID.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_UID_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_UID_Notify(uid As LfUid, param As IntPtr)
        End Sub

        ''' <summary>One way ordered notification by session UID.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_UID_Sequenced_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_UID_Sequenced_Notify(uid As LfUid, param As IntPtr)
        End Sub

        ' ====================================================================
        ' Remote invocation — P2P group name addressing (5 exports)
        ' ====================================================================

        ''' <summary>Synchronous call by P2P group name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_P2PNAME_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_P2PNAME_Call(p2pName As IntPtr, param As IntPtr, timeoutMs As ULong) As IntPtr
        End Function

        ''' <summary>Asynchronous call by P2P group name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_P2PNAME_Async_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_P2PNAME_Async_Call(
            p2pName As IntPtr,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>Asynchronous sequenced call by P2P group name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_P2PNAME_Async_Sequenced_Call", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_P2PNAME_Async_Sequenced_Call(
            p2pName As IntPtr,
            param As IntPtr,
            data As IntPtr,
            onResult As IntPtr) As Integer
        End Function

        ''' <summary>One way notification by P2P group name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_P2PNAME_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_P2PNAME_Notify(p2pName As IntPtr, param As IntPtr)
        End Sub

        ''' <summary>One way ordered notification by P2P group name.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_P2PNAME_Sequenced_Notify", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_P2PNAME_Sequenced_Notify(p2pName As IntPtr, param As IntPtr)
        End Sub

        ' ====================================================================
        ' Queries (7 exports)
        ' ====================================================================

        ''' <summary>Returns 1 while the simulated main thread is running.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CheckMainThread", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CheckMainThread() As Integer
        End Function

        ''' <summary>Returns 1 when the application name is visible.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CheckApp", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CheckApp(appName As IntPtr) As Integer
        End Function

        ''' <summary>Returns 1 when the API is visible for the application.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_CheckApi", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_CheckApi(appName As IntPtr, apiName As IntPtr) As Integer
        End Function

        ''' <summary>Returns 1 when a client with the UID is visible.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Check_UID", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Check_UID(uid As LfUid) As Integer
        End Function

        ''' <summary>Returns 1 when the UID exposes the named API.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Check_UID_Api", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Check_UID_Api(uid As LfUid, apiName As IntPtr) As Integer
        End Function

        ''' <summary>Returns 1 when a client in the P2P group is visible.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Check_P2PNAME", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Check_P2PNAME(p2pName As IntPtr) As Integer
        End Function

        ''' <summary>Returns 1 when the P2P group exposes the named API.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Check_P2PNAME_Api", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_Check_P2PNAME_Api(p2pName As IntPtr, apiName As IntPtr) As Integer
        End Function

        ' ====================================================================
        ' Options (2 exports)
        ' ====================================================================

        ''' <summary>Adjusts a global runtime option.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_SetOption", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_SetOption(optionName As IntPtr, value As IntPtr)
        End Sub

        ''' <summary>Reads a global runtime option. Valid for ~5 seconds.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetOption", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetOption(optionName As IntPtr) As IntPtr
        End Function

        ' ====================================================================
        ' Status queue (3 exports)
        ' ====================================================================

        ''' <summary>Returns the number of pending status messages (max 1000).</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetStatusCount", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetStatusCount() As Integer
        End Function

        ''' <summary>Returns the next status message from a shared buffer.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_GetStatus", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Function LF_GetStatus() As IntPtr
        End Function

        ''' <summary>Injects a custom message into the status queue.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_PostStatus", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_PostStatus(message As IntPtr)
        End Sub

        ' ====================================================================
        ' Network events (1 export)
        ' ====================================================================

        ''' <summary>Installs or clears the global connect / disconnect callbacks.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Set_Network_Event", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_Set_Network_Event(onConnect As IntPtr, onDisconnect As IntPtr)
        End Sub

        ' ====================================================================
        ' Shutdown (1 export)
        ' ====================================================================

        ''' <summary>Terminates the framework and releases every resource.</summary>
        <DllImport("LingoFuse", EntryPoint:="LF_Shutdown", CallingConvention:=CallingConvention.Cdecl, ExactSpelling:=True)>
        Friend Shared Sub LF_Shutdown()
        End Sub

    End Class

End Namespace
