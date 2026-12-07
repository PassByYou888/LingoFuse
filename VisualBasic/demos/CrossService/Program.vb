' =============================================================================
'  CrossService — coordinator process for the shared demo endpoint.
' -----------------------------------------------------------------------------
'  Part of the Visual Basic .NET binding of LingoFuse. This program mirrors the
'  C++ / C# / Python "CrossService" demo so that a VB service can anchor the
'  same discovery endpoint ("ipc:cross") that the other language demos use.
'
'  What it does:
'    1. Creates the IPC service endpoint.
'    2. Prepares a local client with NO application attached, so the process
'       owns at least one physical tunnel and can observe the mesh.
'    3. Calls PrepareDone and then blocks until Enter (or the --seconds budget
'       when the program is driven by an automated cross-language test).
'    4. Shuts down in the documented LF-CLEAN-001 order:
'           NetworkEvents.Clear -> ExitMainThread -> Shutdown
'
'  It registers no API and never acts as a caller; workers (CrossNode) and
'  clients (CrossCall) attach to the endpoint afterwards.
'
'  Usage:
'      CrossService [--endpoint ipc:cross] [--seconds N]
'
'      --endpoint  IPC endpoint name shared with the other language demos.
'      --seconds   Exit automatically after N seconds instead of waiting for
'                  Enter. Used by the cross-language test scripts.
' =============================================================================

Imports System.Globalization
Imports System.Threading
Imports LingoFuse

Module Program

    Private Const DefaultEndpoint As String = "ipc:cross"

    Function Main(args As String()) As Integer
        Dim endpoint As String = DefaultEndpoint
        Dim seconds As Integer = 0
        Dim verbose As Boolean = False

        Dim index As Integer = 0
        While index < args.Length
            Select Case args(index).ToLowerInvariant()
                Case "--endpoint"
                    If index + 1 >= args.Length Then
                        Console.Error.WriteLine("[FATAL] --endpoint needs a value.")
                        Return 2
                    End If
                    endpoint = args(index + 1)
                    index += 2
                Case "--seconds"
                    If index + 1 >= args.Length Then
                        Console.Error.WriteLine("[FATAL] --seconds needs a value.")
                        Return 2
                    End If
                    seconds = Integer.Parse(args(index + 1), CultureInfo.InvariantCulture)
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

        Console.WriteLine("=== LingoFuse VB CrossService (coordinator) ===")
        Console.WriteLine($"[Service] endpoint = {endpoint}")

        Dim started As Boolean = False
        Try
            ' Wait until the internal client is really online, but cap the wait
            ' so a broken environment fails fast instead of blocking 30 s.
            LfOptions.WaitConnectionReadyOk = True
            LfOptions.OverlapConnection = True
            LfOptions.WaitConnectionTimeout = 10000
            LfOptions.ConsoleOutput = verbose

            LfFramework.ResetPrepare()

            Dim serviceTag As Integer = LfFramework.PrepareService(endpoint, endpoint)
            If serviceTag = -1 Then
                Console.Error.WriteLine($"[FATAL] PrepareService failed for {endpoint}.")
                Return 1
            End If

            ' A client without an application gives the mesh a local tunnel.
            Dim clientTag As Integer = LfFramework.PrepareClient(endpoint, Nothing)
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
            Console.WriteLine($"[Service] service tag={serviceTag} client tag={clientTag} done={done}")
            Console.WriteLine("[Service] online; other languages may attach now.")

            If seconds > 0 Then
                WaitWithHeartbeat(seconds)
            Else
                Console.WriteLine("[Service] press Enter to shut down...")
                Console.ReadLine()
            End If

            Console.WriteLine("[Service] shutting down...")
        Catch ex As LfException
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            Return 1
        Catch ex As Exception
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            Return 1
        Finally
            ' Idempotent, therefore safe on a partially started framework.
            ' The sequence runs on a helper thread because ExitMainThread can
            ' wait for transport work that never completes when a peer is
            ' flapping; the demo must still terminate.
            If started Then
                If Not ShutdownFramework(8000) Then
                    Console.Error.WriteLine("[WARN] framework shutdown overran 8 s; exiting anyway.")
                End If
            End If
        End Try

        Console.WriteLine("[Service] bye.")
        Return 0
    End Function

    ''' <summary>
    ''' Runs the documented LF-CLEAN-001 sequence (NetworkEvents.Clear ->
    ''' ExitMainThread -> Shutdown) on a helper thread and gives up after
    ''' <paramref name="milliseconds"/>. A flapping peer can make
    ''' ExitMainThread wait for transport work that never arrives; the demo
    ''' must not hang because of that.
    ''' </summary>
    Private Function ShutdownFramework(milliseconds As Integer) As Boolean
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

    ''' <summary>
    ''' Sleeps for the requested budget while printing a heartbeat once per
    ''' second, so an automated run shows progress in its captured log.
    ''' </summary>
    Private Sub WaitWithHeartbeat(seconds As Integer)
        Dim deadline As DateTime = DateTime.UtcNow.AddSeconds(seconds)
        Dim tick As Integer = 0
        While DateTime.UtcNow < deadline
            Thread.Sleep(1000)
            tick += 1
            Console.WriteLine($"[Service] alive {tick}s / {seconds}s")
        End While
    End Sub

    Private Sub PrintUsage()
        Console.WriteLine("usage: CrossService [--endpoint ipc:cross] [--seconds N] [--verbose]")
    End Sub

End Module
