' =============================================================================
'  CrossNode — worker node that publishes the shared demo APIs.
' -----------------------------------------------------------------------------
'  Registers two APIs under the application name "demo" (overridable), exactly
'  like the C++ / C# / Pascal / Python workers, so that whichever language wins
'  the routing lottery the byte stream is the same:
'
'      add       (int32 a, int32 b)                    -> int32
'      inv_seri  (uint8, uint16, uint32, uint64,
'                 string(UTF-8, NUL), float)           -> reversed sequence
'
'  Wire format (little endian, no JSON, no length prefixes):
'      add        in : int32 + int32              out: int32
'      inv_seri   in : u8 + u16 + u32 + u64 + str out: f32 + str + u64 + u32 + u16 + u8
'
'  Startup order matters: register every API BEFORE PrepareClient, otherwise the
'  Init_App_Info broadcast leaves the mesh without the API list and callers get
'  empty replies ("no found api").
'
'  Usage:
'      CrossNode [--endpoint ipc:cross] [--app demo] [--seconds N]
'
'      --seconds  Exit automatically after N seconds (automation). Without it
'                 the process waits for Enter, which is what a human expects.
' =============================================================================

Imports System.Globalization
Imports System.Threading
Imports LingoFuse

Module Program

    Private Const DefaultEndpoint As String = "ipc:cross"
    Private Const DefaultApp As String = "demo"

    Private ReadOnly LogLock As New Object()

    Function Main(args As String()) As Integer
        Dim endpoint As String = DefaultEndpoint
        Dim appName As String = DefaultApp
        Dim seconds As Integer = 0
        Dim verbose As Boolean = False

        Dim index As Integer = 0
        While index < args.Length
            Select Case args(index).ToLowerInvariant()
                Case "--endpoint"
                    endpoint = NextValue(args, index)
                    index += 2
                Case "--app"
                    appName = NextValue(args, index)
                    index += 2
                Case "--seconds"
                    seconds = Integer.Parse(NextValue(args, index), CultureInfo.InvariantCulture)
                    index += 2
                Case "--verbose"
                    verbose = True
                    index += 1
                Case "--help", "-h", "/?"
                    PrintUsage()
                    Return 0
                Case Else
                    Console.Error.WriteLine($"[FATAL] Unknown argument: {args(index)}")
                    PrintUsage()
                    Return 2
            End Select
        End While

        Console.WriteLine("=== LingoFuse VB CrossNode (worker) ===")
        Console.WriteLine($"[Node] endpoint = {endpoint}, app = {appName}")

        Dim app As LfApp = Nothing
        Dim started As Boolean = False

        Try
            LfOptions.WaitConnectionReadyOk = True
            LfOptions.OverlapConnection = True
            LfOptions.WaitConnectionTimeout = 10000
            LfOptions.ConsoleOutput = verbose

            LfFramework.ResetPrepare()

            app = New LfApp(appName, "VB.NET worker node (ABI wire format)")

            If Not app.RegisterCall("add", "add(int32 a, int32 b) -> int32", AddressOf OnAdd) Then
                Console.Error.WriteLine("[FATAL] Failed to register API 'add'.")
                Return 1
            End If

            If Not app.RegisterCall("inv_seri", "echo a typed sequence back in reverse order", AddressOf OnInvSeri) Then
                Console.Error.WriteLine("[FATAL] Failed to register API 'inv_seri'.")
                Return 1
            End If

            ' Both APIs exist now, so the broadcast carries a complete list.
            Dim clientTag As Integer = LfFramework.PrepareClient(endpoint, app)
            If clientTag = -1 Then
                Console.Error.WriteLine($"[FATAL] PrepareClient failed for {endpoint}.")
                Return 1
            End If

            Dim done As Integer = LfFramework.PrepareDone()
            If done <> 1 AndAlso Not LfFramework.CheckMainThread() Then
                Console.Error.WriteLine(
                    $"[FATAL] PrepareDone returned {done} and the main thread is not running.")
                Return 1
            End If

            started = True
            Console.WriteLine($"[Node] registered 'add' and 'inv_seri' under '{appName}' (client tag={clientTag}).")

            If seconds > 0 Then
                WaitWithHeartbeat(seconds)
            Else
                Console.WriteLine("[Node] online, press Enter to shut down...")
                Console.ReadLine()
            End If

            Console.WriteLine("[Node] shutting down...")
        Catch ex As LfException
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            Return 1
        Catch ex As Exception
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            Return 1
        Finally
            ' The cleanup runs on a helper thread with a hard time budget:
            ' ExitMainThread can block while a flapping peer keeps transport
            ' work pending, and a demo must still terminate.
            If started Then
                If Not ShutdownFramework(app, 8000) Then
                    Console.Error.WriteLine("[WARN] framework shutdown overran 8 s; exiting anyway.")
                End If
                app = Nothing
            ElseIf app IsNot Nothing Then
                ' Startup aborted before the framework was live: release only the
                ' managed resources, leave the process-wide state alone.
                Try
                    app.Dispose()
                Catch
                End Try
                app = Nothing
            End If
        End Try

        Console.WriteLine("[Node] bye.")
        Return 0
    End Function

    ''' <summary>add(int32, int32) -> int32.</summary>
    ''' <remarks>
    ''' The sum is wrapped to 32 bits on purpose. Visual Basic performs CHECKED
    ''' integer arithmetic by default, so "a + b" throws OverflowException on
    ''' large operands, while the C++ / Pascal / Python workers all wrap
    ''' silently. Because the wire format is defined by two's complement int32,
    ''' the VB worker must wrap too; otherwise a Python caller that sends
    ''' int32.MaxValue values sees a size-0 reply.
    ''' </remarks>
    Private Sub OnAdd(input As LfData, output As LfData)
        Dim a As Integer = input.ReadInt32()
        Dim b As Integer = input.ReadInt32()
        Dim sum As Integer = WrappedAdd32(a, b)
        Log($"[Node] add({a}, {b}) = {sum}")
        output.WriteInt32(sum)
    End Sub

    ''' <summary>
    ''' 32-bit two's complement addition without the Visual Basic overflow trap.
    ''' </summary>
    Private Function WrappedAdd32(a As Integer, b As Integer) As Integer
        Dim wide As Long = CLng(a) + CLng(b)
        Dim low As UInteger = CUInt(wide And &HFFFFFFFFL)
        If low > &H7FFFFFFFUI Then
            Return CInt(CLng(low) - 4294967296L)
        End If
        Return CInt(low)
    End Function

    ''' <summary>inv_seri(): echo the typed sequence back in reverse order.</summary>
    Private Sub OnInvSeri(input As LfData, output As LfData)
        Dim b As Byte = input.ReadUInt8()
        Dim w As UShort = input.ReadUInt16()
        Dim c As UInteger = input.ReadUInt32()
        Dim u64 As ULong = input.ReadUInt64()
        Dim s As String = input.ReadString()
        Dim f As Single = input.ReadSingle()

        Log($"[Node] inv_seri received: [{b}, {w}, {c}, {u64}, ""{s}"", {f.ToString("R", CultureInfo.InvariantCulture)}]")

        output.WriteSingle(f)
        output.WriteString(s)
        output.WriteUInt64(u64)
        output.WriteUInt32(c)
        output.WriteUInt16(w)
        output.WriteUInt8(b)

        Log($"[Node] inv_seri replied: [{f.ToString("R", CultureInfo.InvariantCulture)}, ""{s}"", {u64}, {c}, {w}, {b}]")
    End Sub

    ''' <summary>
    ''' Runs the documented LF-CLEAN-001 sequence (NetworkEvents.Clear ->
    ''' ExitMainThread -> App.Dispose -> Shutdown) on a helper thread and gives
    ''' up after <paramref name="milliseconds"/>.
    ''' </summary>
    Private Function ShutdownFramework(app As LfApp, milliseconds As Integer) As Boolean
        Dim finished As New ManualResetEventSlim(False)
        Dim worker As New Thread(
            Sub()
                Try
                    LfFramework.ClearNetworkEvents()
                Catch
                End Try
                Try
                    LfFramework.ExitMainThread()
                Catch
                End Try
                Try
                    If app IsNot Nothing Then app.Dispose()
                Catch
                End Try
                Try
                    LfFramework.Shutdown()
                Catch
                End Try
                finished.Set()
            End Sub)
        worker.IsBackground = True
        worker.Name = "lf-shutdown"
        worker.Start()
        Return finished.Wait(milliseconds)
    End Function

    Private Sub Log(line As String)
        SyncLock LogLock
            Console.WriteLine(line)
        End SyncLock
    End Sub

    Private Function NextValue(args As String(), index As Integer) As String
        If index + 1 >= args.Length Then
            Console.Error.WriteLine($"[FATAL] {args(index)} needs a value.")
            Environment.Exit(2)
        End If
        Return args(index + 1)
    End Function

    Private Sub WaitWithHeartbeat(seconds As Integer)
        Dim deadline As DateTime = DateTime.UtcNow.AddSeconds(seconds)
        Dim tick As Integer = 0
        While DateTime.UtcNow < deadline
            Thread.Sleep(1000)
            tick += 1
            Console.WriteLine($"[Node] alive {tick}s / {seconds}s")
        End While
    End Sub

    Private Sub PrintUsage()
        Console.WriteLine("usage: CrossNode [--endpoint ipc:cross] [--app demo] [--seconds N] [--verbose]")
    End Sub

End Module
