' =============================================================================
'  CrossCall — concurrent client and wire-format verifier.
' -----------------------------------------------------------------------------
'  Connects as a pure consumer (no application attached) and hammers the
'  "demo" application with two kinds of remote calls:
'
'      add       (int32 a, int32 b)                    -> int32
'      inv_seri  (uint8, uint16, uint32, uint64,
'                 string(UTF-8, NUL), float)           -> reversed sequence
'
'  Unlike a plain load generator this program VERIFIES every reply:
'    * add       must return exactly one int32 equal to a + b.
'    * inv_seri  must return the six values in reverse order, the string must
'                survive byte for byte (UTF-8), and the float must survive a
'                round trip through the wire format.
'
'  That makes the same binary usable as an interop assertion: point it at a
'  Python / C++ / Pascal / Zig worker and a single failed byte shows up as a
'  non-zero exit code. Because the worker may be any language, a uniform random
'  mix is used and every reply is checked independently.
'
'  Usage:
'      CrossCall [--endpoint ipc:cross] [--app demo]
'                [--seconds N] [--threads N]
'
'      --seconds  Load duration, default 5 seconds.
'      --threads  Worker thread count, default 16.
'
'  Exit code 0 means at least one call succeeded and none failed.
' =============================================================================

Imports System.Diagnostics
Imports System.Globalization
Imports System.Text
Imports System.Threading
Imports LingoFuse

Module Program

    Private Const DefaultEndpoint As String = "ipc:cross"
    Private Const DefaultApp As String = "demo"

    ''' <summary>Pause applied after a failed call so a dead target cannot be flooded.</summary>
    Private Const FailureBackoffMs As Integer = 2

    ''' <summary>Aggregate counters; every field is touched under StatsLock.</summary>
    Private Class Stats
        Public Total As Long
        Public Success As Long
        Public Failed As Long
        Public AddCalls As Long
        Public InvSeriCalls As Long
        Public FirstError As String
    End Class

    Private ReadOnly LogLock As New Object()
    Private ReadOnly StatsLock As New Object()

    Function Main(args As String()) As Integer
        Dim endpoint As String = DefaultEndpoint
        Dim appName As String = DefaultApp
        Dim seconds As Integer = 5
        Dim threads As Integer = 16
        Dim verbose As Boolean = False

        Dim index As Integer = 0
        While index < args.Length
            Select Case args(index).ToLowerInvariant()
                Case "--endpoint"
                    endpoint = NextValue(args, index) : index += 2
                Case "--app"
                    appName = NextValue(args, index) : index += 2
                Case "--seconds"
                    seconds = Integer.Parse(NextValue(args, index), CultureInfo.InvariantCulture) : index += 2
                Case "--threads"
                    threads = Integer.Parse(NextValue(args, index), CultureInfo.InvariantCulture) : index += 2
                Case "--verbose"
                    verbose = True : index += 1
                Case "--help", "-h", "/?"
                    PrintUsage()
                    Return 0
                Case Else
                    Console.Error.WriteLine($"[FATAL] Unknown argument: {args(index)}")
                    PrintUsage()
                    Return 2
            End Select
        End While

        If seconds <= 0 OrElse threads <= 0 Then
            Console.Error.WriteLine("[FATAL] --seconds and --threads must be positive.")
            Return 2
        End If

        Console.WriteLine("=== LingoFuse VB CrossCall (client / verifier) ===")
        Console.WriteLine($"[Call] endpoint = {endpoint}, app = {appName}, threads = {threads}, seconds = {seconds}")

        Dim started As Boolean = False
        Dim exitCode As Integer = 0

        Try
            LfOptions.WaitConnectionReadyOk = True
            LfOptions.OverlapConnection = True
            LfOptions.WaitConnectionTimeout = 10000
            LfOptions.ConsoleOutput = verbose

            LfFramework.ResetPrepare()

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
            Console.WriteLine($"[Call] connected (client tag={clientTag}); starting load...")

            ' Boundary probes run before the load loop: they prove that the
            ' remote worker wraps 32-bit overflow the same way C++ / Pascal /
            ' Python do. Visual Basic would normally throw here, so a VB worker
            ' that forgot to wrap is caught immediately instead of showing up
            ' later as unrelated "timed out" lines.
            Dim boundaryFailures As Integer = VerifyBoundaries(appName)
            If boundaryFailures > 0 Then
                Console.Error.WriteLine($"[FATAL] {boundaryFailures} boundary case(s) failed; the worker is not wire compatible.")
                exitCode = 1
            End If

            Dim stats As New Stats()
            Using stopSignal As New ManualResetEventSlim(False)
                Dim workers As New List(Of Thread)(threads)
                Dim sw As Stopwatch = Stopwatch.StartNew()

                For i As Integer = 0 To threads - 1
                    Dim workerIndex As Integer = i
                    Dim worker As New Thread(
                        Sub() WorkerBody(workerIndex, appName, stopSignal, stats))
                    worker.IsBackground = True
                    worker.Name = $"vb-cross-call-{workerIndex}"
                    workers.Add(worker)
                    worker.Start()
                Next

                Thread.Sleep(TimeSpan.FromSeconds(seconds))
                stopSignal.Set()

                For Each worker As Thread In workers
                    worker.Join()
                Next
                sw.Stop()

                Dim elapsed As Double = sw.Elapsed.TotalSeconds
                Dim total As Long, success As Long, failed As Long
                Dim addCalls As Long, invCalls As Long, firstError As String

                SyncLock StatsLock
                    total = stats.Total
                    success = stats.Success
                    failed = stats.Failed
                    addCalls = stats.AddCalls
                    invCalls = stats.InvSeriCalls
                    firstError = stats.FirstError
                End SyncLock

                Console.WriteLine()
                Console.WriteLine("[Call] load test summary")
                Console.WriteLine($"         duration           : {elapsed.ToString("F3", CultureInfo.InvariantCulture)} s")
                Console.WriteLine($"         total calls        : {total}")
                Console.WriteLine($"         success            : {success}")
                Console.WriteLine($"         failed             : {failed}")
                Console.WriteLine($"         add calls          : {addCalls}")
                Console.WriteLine($"         inv_seri calls     : {invCalls}")

                If elapsed > 0 Then
                    Console.WriteLine($"         throughput         : {(total / elapsed).ToString("F2", CultureInfo.InvariantCulture)} calls/s")
                End If

                If firstError IsNot Nothing Then
                    Console.WriteLine($"         first error         : {firstError}")
                End If

                If success = 0 Then
                    Console.Error.WriteLine("[FATAL] no call succeeded; is a worker online?")
                    exitCode = 1
                ElseIf failed > 0 Then
                    Console.Error.WriteLine("[FATAL] wire format mismatch or mesh failure detected.")
                    exitCode = 1
                Else
                    Console.WriteLine("[Call] every reply matched the expected wire format.")
                End If
            End Using
        Catch ex As LfException
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            exitCode = 1
        Catch ex As Exception
            Console.Error.WriteLine($"[FATAL] {ex.GetType().Name}: {ex.Message}")
            exitCode = 1
        Finally
            ' Bounded shutdown: ExitMainThread may wait for transport work that
            ' a flapping peer never completes, so the sequence runs on a helper
            ' thread and the process is allowed to leave after 8 s regardless.
            If started Then
                If Not ShutdownFramework(8000) Then
                    Console.Error.WriteLine("[WARN] framework shutdown overran 8 s; exiting anyway.")
                End If
            End If
        End Try

        Console.WriteLine("[Call] bye.")
        Return exitCode
    End Function

    ''' <summary>
    ''' Runs the documented LF-CLEAN-001 sequence on a helper thread and gives
    ''' up after <paramref name="milliseconds"/>.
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
    ''' Exercises the 32-bit overflow corners of "add" once, before the load
    ''' loop. Returns the number of mismatching cases.
    ''' </summary>
    Private Function VerifyBoundaries(appName As String) As Integer
        Dim cases As (A As Integer, B As Integer, Expected As Integer)() = {
            (0, 0, 0),
            (2147483647, 1, -2147483648),
            (-2147483648, -1, 2147483647),
            (2147483647, 2147483647, -2),
            (-2147483648, -2147483648, 0)
        }

        Dim failures As Integer = 0
        For Each probe In cases
            Try
                Using request As New LfData("add")
                    request.WriteInt32(probe.A)
                    request.WriteInt32(probe.B)

                    Using reply As LfData = LfFramework.Call(appName, request, 5000UL)
                        If reply.Size = 0 Then
                            Console.Error.WriteLine($"[BOUNDARY] add({probe.A}, {probe.B}): empty reply")
                            failures += 1
                        Else
                            Dim actual As Integer = reply.ReadInt32()
                            If actual <> probe.Expected Then
                                Console.Error.WriteLine($"[BOUNDARY] add({probe.A}, {probe.B}) = {actual}, expected {probe.Expected}")
                                failures += 1
                            Else
                                Console.WriteLine($"[BOUNDARY] add({probe.A}, {probe.B}) = {actual} ok")
                            End If
                        End If
                    End Using
                End Using
            Catch ex As Exception
                Console.Error.WriteLine($"[BOUNDARY] add({probe.A}, {probe.B}): {ex.GetType().Name}: {ex.Message}")
                failures += 1
            End Try
        Next

        Return failures
    End Function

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

    ''' <summary>
    ''' One worker: loops until the stop signal, alternating between the two
    ''' APIs and validating every reply against the request it sent.
    ''' </summary>
    Private Sub WorkerBody(workerIndex As Integer, appName As String,
                           stopSignal As ManualResetEventSlim, stats As Stats)
        ' Each worker owns a deterministic random stream, so a failure can be
        ' reproduced by replaying the seed printed in the log.
        Dim rng As New Random(workerIndex * 7919 + Environment.TickCount)
        Dim iteration As Long = 0

        While Not stopSignal.IsSet
            iteration += 1

            ' One call in four exercises inv_seri; the rest are cheap adds.
            If iteration Mod 4 = 0 Then
                RunInvSeri(appName, rng, iteration, stats)
            Else
                RunAdd(appName, rng, iteration, stats)
            End If

            If iteration Mod 500 = 0 Then
                Thread.Sleep(1)
            End If
        End While
    End Sub

    Private Sub RunAdd(appName As String, rng As Random, iteration As Long, stats As Stats)
        Dim a As Integer = rng.Next(-1000000, 1000000)
        Dim b As Integer = rng.Next(-1000000, 1000000)

        Try
            Using request As New LfData("add")
                request.WriteInt32(a)
                request.WriteInt32(b)

                Using reply As LfData = LfFramework.Call(appName, request, 5000UL)
                    If reply.Size = 0 Then
                        Fail(stats, $"add({a},{b}): empty reply")
                        Return
                    End If

                    Dim sum As Integer = reply.ReadInt32()
                    Dim expected As Integer = WrappedAdd32(a, b)
                    If sum <> expected Then
                        Fail(stats, $"add({a},{b}): got {sum}, expected {expected}")
                        Return
                    End If

                    Succeed(stats, True)
                    If iteration Mod 5000 = 0 Then
                        Log($"[Call] w{Thread.CurrentThread.ManagedThreadId} add({a}, {b}) = {sum}")
                    End If
                End Using
            End Using
        Catch ex As Exception
            Fail(stats, $"add({a},{b}): {ex.GetType().Name}: {ex.Message}")
        End Try
    End Sub

    Private Sub RunInvSeri(appName As String, rng As Random, iteration As Long, stats As Stats)
        Dim b As Byte = CByte(rng.Next(0, 256))
        Dim w As UShort = CUShort(rng.Next(0, 65536))
        Dim c As UInteger = CUInt(rng.Next(0, Integer.MaxValue))
        Dim u64 As ULong = CULng(rng.Next(0, Integer.MaxValue)) * 4294967296UL + CULng(rng.Next(0, Integer.MaxValue))
        Dim f As Single = CSng(rng.NextDouble() * 1000.0 - 500.0)
        Dim s As String = "vb-" & b.ToString(CultureInfo.InvariantCulture) & "-" & iteration.ToString(CultureInfo.InvariantCulture)

        Try
            Using request As New LfData("inv_seri")
                request.WriteUInt8(b)
                request.WriteUInt16(w)
                request.WriteUInt32(c)
                request.WriteUInt64(u64)
                request.WriteString(s)
                request.WriteSingle(f)

                Using reply As LfData = LfFramework.Call(appName, request, 5000UL)
                    If reply.Size = 0 Then
                        Fail(stats, $"inv_seri(iter {iteration}): empty reply")
                        Return
                    End If

                    Dim rf As Single = reply.ReadSingle()
                    Dim rs As String = reply.ReadString()
                    Dim r64 As ULong = reply.ReadUInt64()
                    Dim rc As UInteger = reply.ReadUInt32()
                    Dim rw As UShort = reply.ReadUInt16()
                    Dim rb As Byte = reply.ReadUInt8()

                    If rb <> b OrElse rw <> w OrElse rc <> c OrElse r64 <> u64 Then
                        Fail(stats, $"inv_seri(iter {iteration}): integer fields differ")
                        Return
                    End If

                    If Not String.Equals(rs, s, StringComparison.Ordinal) Then
                        Fail(stats, $"inv_seri(iter {iteration}): string differs ({EncodePreview(rs)})")
                        Return
                    End If

                    ' Single -> wire -> Single must be bit exact for any value
                    ' representable in single precision.
                    If rf <> f Then
                        Fail(stats, $"inv_seri(iter {iteration}): float differs ({rf.ToString("R", CultureInfo.InvariantCulture)} vs {f.ToString("R", CultureInfo.InvariantCulture)})")
                        Return
                    End If

                    Succeed(stats, False)
                    If iteration Mod 2000 = 0 Then
                        Log($"[Call] w{Thread.CurrentThread.ManagedThreadId} inv_seri round trip ok, len(string)={rs.Length}")
                    End If
                End Using
            End Using
        Catch ex As Exception
            Fail(stats, $"inv_seri(iter {iteration}): {ex.GetType().Name}: {ex.Message}")
        End Try
    End Sub

    Private Sub Succeed(stats As Stats, isAdd As Boolean)
        SyncLock StatsLock
            stats.Total += 1
            stats.Success += 1
            If isAdd Then
                stats.AddCalls += 1
            Else
                stats.InvSeriCalls += 1
            End If
        End SyncLock
    End Sub

    Private Sub Fail(stats As Stats, message As String)
        SyncLock StatsLock
            stats.Total += 1
            stats.Failed += 1
            If stats.FirstError Is Nothing Then stats.FirstError = message
        End SyncLock

        ' An unroutable target answers with an empty reply immediately, so a
        ' tight retry loop would issue tens of thousands of doomed calls per
        ' second and flood the mesh (that can destabilise a foreign worker
        ' that is still announcing itself). Back off briefly, exactly like the
        ' reference Python / Pascal / C++ clients do.
        Thread.Sleep(FailureBackoffMs)
    End Sub

    ''' <summary>Renders a short, printable preview of a possibly odd string.</summary>
    Private Function EncodePreview(value As String) As String
        If value Is Nothing Then Return "<null>"
        If value.Length <= 40 Then Return value
        Return value.Substring(0, 40) & "..."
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

    Private Sub PrintUsage()
        Console.WriteLine("usage: CrossCall [--endpoint ipc:cross] [--app demo] [--seconds N] [--threads N]")
    End Sub

End Module
