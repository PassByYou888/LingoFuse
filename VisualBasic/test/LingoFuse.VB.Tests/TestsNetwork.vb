' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/TestsNetwork.vb
' ============================================================================
' Transport plane tests: one process that is both service and client.
' ============================================================================
' A NetworkSession prepares an IPC service on a unique endpoint, creates an
' application, registers the APIs the case needs, binds a client to it and
' starts the framework. Because the endpoint is unique per case, cases cannot
' interfere with each other, and because the session is disposed in a Finally
' block, a failing case cannot poison the rest of the run.
'
' What is covered here:
'
'   * App-name addressing, including the "missing target" contract
'   * Notify / SequencedNotify delivery and FIFO order
'   * Large payloads over the real transport (not just the local buffer)
'   * Sender identity side data, then UID addressing with that identity
'   * P2P group addressing through a process-wide API
'   * Task style and callback style asynchronous calls
'   * Concurrency: many threads, many handles, one mesh
' ============================================================================

Imports System.Collections.Concurrent
Imports System.Collections.Generic
Imports System.Threading
Imports System.Threading.Tasks

Namespace LingoFuse.Tests

    ''' <summary>
    ''' A self contained service + client pair on a private IPC endpoint.
    ''' </summary>
    Friend NotInheritable Class NetworkSession
        Implements IDisposable

        Private Shared _sequence As Integer = 0

        Private _app As LfApp
        Private _started As Boolean

        Private Sub New(endpoint As String, appName As String)
            Me.Endpoint = endpoint
            Me.AppName = appName
        End Sub

        Public ReadOnly Property Endpoint As String
        Public ReadOnly Property AppName As String

        Public ReadOnly Property App As LfApp
            Get
                Return _app
            End Get
        End Property

        ''' <summary>
        ''' Starts a session. <paramref name="configure"/> runs after the app is
        ''' created and before the client is bound, which is where APIs must be
        ''' registered.
        ''' </summary>
        Public Shared Function Start(appName As String, Optional configure As Action(Of NetworkSession) = Nothing) As NetworkSession
            Dim index As Integer = Interlocked.Increment(_sequence)
            ' The random tail matters: an IPC queue outlives the process that
            ' created it, and Windows reuses process ids, so a name built from
            ' the pid alone can attach to a dead queue from an earlier run and
            ' every call on that connection then waits out its timeout.
            Dim endpoint As String = $"ipc:vb_t_{Environment.ProcessId}_{index}_{Guid.NewGuid().ToString("N").Substring(0, 6)}"
            Dim session As New NetworkSession(endpoint, appName)

            LfOptions.WaitConnectionReadyOk = True
            LfOptions.OverlapConnection = True
            LfOptions.WaitConnectionTimeout = 10000
            LfOptions.Quiet = True
            LfOptions.ConsoleOutput = False

            LfFramework.ResetPrepare()

            Dim serviceTag As Integer = LfFramework.PrepareService(endpoint, endpoint)
            TestRunner.Trace($"session {appName}: PrepareService -> {serviceTag}")
            If serviceTag = -1 Then
                Throw New InvalidOperationException($"PrepareService returned -1 for {endpoint}.")
            End If

            session._app = New LfApp(appName, "VB test application")
            If configure IsNot Nothing Then
                configure(session)
            End If

            Dim clientTag As Integer = LfFramework.PrepareClient(endpoint, session._app)
            TestRunner.Trace($"session {appName}: PrepareClient -> {clientTag}")
            If clientTag = -1 Then
                Throw New InvalidOperationException($"PrepareClient returned -1 for {endpoint}.")
            End If

            Dim done As Integer = LfFramework.PrepareDone()
            TestRunner.Trace($"session {appName}: PrepareDone -> {done}, main={LfFramework.CheckMainThread()}")
            If done <> 1 AndAlso Not LfFramework.CheckMainThread() Then
                Throw New InvalidOperationException($"PrepareDone returned {done} and the main thread is not running.")
            End If

            session._started = True
            Return session
        End Function

        Public Sub Dispose() Implements IDisposable.Dispose
            If Not _started Then
                If _app IsNot Nothing Then
                    _app.Dispose()
                    _app = Nothing
                End If
                Return
            End If
            _started = False

            LfFramework.ClearNetworkEvents()

            Try
                LfFramework.ExitMainThread()
            Catch
            End Try

            Try
                If _app IsNot Nothing Then
                    _app.Dispose()
                End If
            Catch
            End Try

            Try
                LfFramework.Shutdown()
            Catch
            End Try

            TestRunner.Trace($"session {AppName}: disposed")

            _app = Nothing

            ' Give the native workers a moment to unwind before the next case
            ' claims the process-wide framework again.
            Thread.Sleep(150)
        End Sub

    End Class

    ''' <summary>Network, async and concurrency test bodies.</summary>
    Friend Module TestsNetwork

        Public Sub Register(runner As TestRunner)
            runner.Category("Network :: app name addressing")

            runner.Run("remote call returns the handler result",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_add",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("add", "adds two int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        Using request As New LfData("add")
                            request.WriteInt32(20)
                            request.WriteInt32(22)
                            Using reply As LfData = LfFramework.[Call](session.AppName, request, 3000UL)
                                Assert.AreEqual(4L, reply.Size, "reply size")
                                Assert.AreEqual(42L, CLng(reply.ReadInt32()), "sum")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("missing target yields a size 0 handle",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start("vb_net_missing")

                        Using request As New LfData("add")
                            request.WriteInt32(1)
                            request.WriteInt32(2)
                            Using reply As LfData = LfFramework.[Call]("vb_app_that_does_not_exist", request, 400UL)
                                Assert.AreEqual(0L, reply.Size, "timeout produces an empty handle")
                            End Using
                        End Using

                        ' TryCall is the same thing with a Nothing contract.
                        Using request As New LfData("add")
                            request.WriteInt32(1)
                            request.WriteInt32(2)
                            Using reply As LfData = LfFramework.TryCall("vb_app_that_does_not_exist", request, 400UL)
                                Assert.IsNothing(reply, "TryCall returns Nothing")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("long string survives the transport (96 KiB)",
                Sub()
                    Dim payload As String = New String("A"c, 98304)

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_long",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("echo", "echoes a string",
                                Sub(input As LfData, output As LfData)
                                    output.WriteString(input.ReadString())
                                End Sub)
                        End Sub)

                        Using request As New LfData("echo")
                            request.WriteString(payload)
                            Using reply As LfData = LfFramework.[Call](session.AppName, request, 5000UL)
                                Assert.IsTrue(reply.Size > 0, "non-empty reply")
                                Assert.AreEqual(payload, reply.ReadString(), "payload")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Category("Network :: notify")

            runner.Run("notify reaches the handler",
                Sub()
                    Dim received As New ManualResetEventSlim(False)
                    Dim value As Integer = 0

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_notify",
                        Sub(s As NetworkSession)
                            s.App.RegisterNotify("ping", "one way",
                                Sub(input As LfData)
                                    value = input.ReadInt32()
                                    received.Set()
                                End Sub)
                        End Sub)

                        Using request As New LfData("ping")
                            request.WriteInt32(1234)
                            LfFramework.Notify(session.AppName, request)
                        End Using

                        Assert.IsTrue(received.Wait(3000), "notify arrived")
                        Assert.AreEqual(1234L, CLng(value), "payload")
                    End Using
                End Sub)

            runner.Run("sequenced notify preserves FIFO order",
                Sub()
                    Dim seen As New ConcurrentQueue(Of Integer)()
                    Dim done As New ManualResetEventSlim(False)
                    Const Total As Integer = 40

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_seq",
                        Sub(s As NetworkSession)
                            s.App.RegisterNotify("seq", "ordered one way",
                                Sub(input As LfData)
                                    seen.Enqueue(input.ReadInt32())
                                    If seen.Count = Total Then
                                        done.Set()
                                    End If
                                End Sub)
                        End Sub)

                        For index As Integer = 1 To Total
                            Using request As New LfData("seq")
                                request.WriteInt32(index)
                                LfFramework.SequencedNotify(session.AppName, request)
                            End Using
                        Next

                        Assert.IsTrue(done.Wait(5000), $"all {Total} notifications arrived, got {seen.Count}")

                        Dim previous As Integer = 0
                        For Each current As Integer In seen
                            Assert.IsTrue(current = previous + 1,
                                $"expected {previous + 1} but got {current}")
                            previous = current
                        Next
                    End Using
                End Sub)

            runner.Run("notify to a missing target is harmless",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start("vb_net_notify_missing")
                        Using request As New LfData("ping")
                            request.WriteInt32(1)
                            LfFramework.Notify("vb_app_that_does_not_exist", request)
                            LfFramework.SequencedNotify("vb_app_that_does_not_exist", request)
                        End Using
                    End Using
                End Sub)

            runner.Category("Network :: queries and identity")

            runner.Run("check app and check api report the live mesh",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_check",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("known", "known api", Sub(i, o) o.WriteInt32(1))
                        End Sub)

                        Assert.IsTrue(LfFramework.CheckApp(session.AppName), "CheckApp")
                        Assert.IsTrue(LfFramework.CheckApi(session.AppName, "known"), "CheckApi")
                        Assert.IsFalse(LfFramework.CheckApi(session.AppName, "unknown"), "unknown api")
                        Assert.IsFalse(LfFramework.CheckApp("vb_app_that_does_not_exist"), "unknown app")
                    End Using
                End Sub)

            runner.Run("sender identity is delivered to the handler",
                Sub()
                    Dim senderUid As LfUid = LfUid.Empty
                    Dim senderGroup As String = Nothing

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_identity",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("whoami", "reports sender identity",
                                Sub(input As LfData, output As LfData)
                                    senderUid = input.GetSenderUid()
                                    senderGroup = input.GetSenderP2PName()
                                    output.WriteInt32(1)
                                End Sub)
                        End Sub)

                        Using request As New LfData("whoami")
                            Using reply As LfData = LfFramework.[Call](session.AppName, request, 3000UL)
                                Assert.AreEqual(4L, reply.Size, "reply")
                            End Using
                        End Using
                    End Using

                    Assert.IsFalse(senderUid.IsEmpty, "sender uid is present")
                    Assert.IsNotNothing(senderGroup, "sender p2p name is readable")
                End Sub)

            runner.Run("uid addressing reaches the same application",
                Sub()
                    Dim senderUid As LfUid = LfUid.Empty

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_uid",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("whoami", "returns a marker",
                                Sub(input As LfData, output As LfData)
                                    senderUid = input.GetSenderUid()
                                    output.WriteInt32(1)
                                End Sub)
                            s.App.RegisterCall("add", "adds two int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        Using request As New LfData("whoami")
                            Using reply As LfData = LfFramework.[Call](session.AppName, request, 3000UL)
                                Assert.AreEqual(4L, reply.Size, "identity probe")
                            End Using
                        End Using

                        Assert.IsFalse(senderUid.IsEmpty, "captured a uid")
                        Assert.IsTrue(LfFramework.CheckUid(senderUid), "uid is visible")
                        Assert.IsTrue(LfFramework.CheckUidApi(senderUid, "add"), "uid exposes add")

                        Using request As New LfData("add")
                            request.WriteInt32(11)
                            request.WriteInt32(31)
                            Using reply As LfData = LfFramework.CallByUid(senderUid, request, 3000UL)
                                Assert.AreEqual(4L, reply.Size, "uid call reply size")
                                Assert.AreEqual(42L, CLng(reply.ReadInt32()), "uid call value")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Category("Network :: p2p group addressing")

            runner.Run("p2p group call reaches a process wide api",
                Sub()
                    Dim group As String = $"vb_group_{Environment.ProcessId}"
                    Dim online As Boolean = False

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_p2p",
                        Sub(s As NetworkSession)
                            LfOptions.P2PName = group
                            LfFramework.RegisterP2PCall("p2padd", "adds two int32 in a p2p group",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        ' The group registration is broadcast on a one second
                        ' cadence, so poll instead of sleeping a fixed time.
                        For attempt As Integer = 1 To 60
                            If LfFramework.CheckP2PName(group) Then
                                online = True
                                Exit For
                            End If
                            Thread.Sleep(100)
                        Next

                        Assert.IsTrue(online, "p2p group became visible")
                        Assert.IsTrue(LfFramework.CheckP2PNameApi(group, "p2padd"), "group exposes p2padd")

                        Using request As New LfData("p2padd")
                            request.WriteInt32(40)
                            request.WriteInt32(2)
                            Using reply As LfData = LfFramework.CallByP2PName(group, request, 3000UL)
                                Assert.AreEqual(4L, reply.Size, "group call reply size")
                                Assert.AreEqual(42L, CLng(reply.ReadInt32()), "group call value")
                            End Using
                        End Using

                        Using request As New LfData("p2padd")
                            request.WriteInt32(1)
                            request.WriteInt32(1)
                            Using reply As LfData = LfFramework.CallByP2PName(group, request, 3000UL)
                                Assert.AreEqual(2L, CLng(reply.ReadInt32()), "second group call")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Category("Network :: asynchronous calls")

            runner.Run("task style async call completes",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_async",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("add", "adds two int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        Using request As New LfData("add")
                            request.WriteInt32(21)
                            request.WriteInt32(21)

                            Dim task As Task(Of LfData) = LfFramework.CallAsync(session.AppName, request, 3000UL)
                            Assert.IsTrue(task.Wait(5000), "async task completed")

                            Using reply As LfData = task.Result
                                Assert.IsTrue(reply.IsOwning, "reply is caller owned")
                                Assert.AreEqual(42L, CLng(reply.ReadInt32()), "async value")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("callback style async call completes",
                Sub()
                    Dim completed As New ManualResetEventSlim(False)
                    Dim observed As Integer = 0

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_async_cb",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("add", "adds two int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        Using request As New LfData("add")
                            request.WriteInt32(30)
                            request.WriteInt32(12)

                            LfFramework.CallAsync(
                                session.AppName,
                                request,
                                Sub(reply As LfData)
                                    Using reply
                                        observed = reply.ReadInt32()
                                    End Using
                                    completed.Set()
                                End Sub,
                                Sub(ex As Exception)
                                    completed.Set()
                                End Sub,
                                3000UL)
                        End Using

                        Assert.IsTrue(completed.Wait(5000), "callback fired")
                        Assert.AreEqual(42L, CLng(observed), "callback value")
                    End Using
                End Sub)

            runner.Run("async call to a dead target completes with an empty reply",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start("vb_net_async_dead")
                        Using request As New LfData("add")
                            request.WriteInt32(1)
                            request.WriteInt32(2)

                            ' Measured contract: the native layer answers an
                            ' unroutable asynchronous call with an EMPTY result
                            ' instead of withholding the callback. The caller
                            ' must therefore check Size, exactly like the
                            ' synchronous path. The binding watchdog remains the
                            ' safety net for the documented P2PName case where
                            ' no callback is delivered at all; that path cannot
                            ' be forced from a single process, so it is covered
                            ' by the contract in LfFramework and not by a flaky
                            ' timing test here.
                            Dim task As Task(Of LfData) = LfFramework.CallAsync(
                                "vb_app_that_does_not_exist", request, 500UL)

                            Assert.IsTrue(task.Wait(12000), "async call completed")
                            Assert.IsFalse(task.IsFaulted, "async call did not fault")

                            Using reply As LfData = task.Result
                                Assert.AreEqual(0L, reply.Size, "unroutable call yields an empty reply")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Category("Network :: concurrency")

            runner.Run("32 threads issue 640 interleaved calls",
                Sub()
                    Const ThreadCount As Integer = 32
                    Const CallsPerThread As Integer = 20
                    Dim failures As New ConcurrentBag(Of String)()

                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_concurrent",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("add", "adds two int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                                End Sub)
                        End Sub)

                        Dim workers(ThreadCount - 1) As Task
                        For index As Integer = 0 To ThreadCount - 1
                            Dim seed As Integer = index
                            workers(index) = Task.Run(
                                Sub()
                                    For round As Integer = 1 To CallsPerThread
                                        Dim a As Integer = seed + round
                                        Dim b As Integer = round
                                        Try
                                            Using request As New LfData("add")
                                                request.WriteInt32(a)
                                                request.WriteInt32(b)
                                                Using reply As LfData = LfFramework.[Call](session.AppName, request, 5000UL)
                                                    If reply.Size <> 4 Then
                                                        failures.Add($"thread {seed} round {round}: empty reply")
                                                    Else
                                                        Dim value As Integer = reply.ReadInt32()
                                                        If value <> a + b Then
                                                            failures.Add($"thread {seed} round {round}: {a}+{b} returned {value}")
                                                        End If
                                                    End If
                                                End Using
                                            End Using
                                        Catch ex As Exception
                                            failures.Add($"thread {seed} round {round}: {ex.GetType().Name} {ex.Message}")
                                        End Try
                                    Next
                                End Sub)
                        Next

                        Assert.IsTrue(Task.WaitAll(workers, 60000), "all workers finished")
                        Assert.AreEqual(0L, CLng(failures.Count),
                            $"failures: {String.Join("; ", failures)}")
                    End Using
                End Sub)

            runner.Run("sequential calls reuse one handle safely",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start(
                        "vb_net_reuse",
                        Sub(s As NetworkSession)
                            s.App.RegisterCall("echo", "echoes int32",
                                Sub(input As LfData, output As LfData)
                                    output.WriteInt32(input.ReadInt32())
                                End Sub)
                        End Sub)

                        For index As Integer = 1 To 50
                            Using request As New LfData("echo")
                                request.WriteInt32(index)
                                Using reply As LfData = LfFramework.[Call](session.AppName, request, 3000UL)
                                    Assert.AreEqual(CLng(index), CLng(reply.ReadInt32()), $"round {index}")
                                End Using
                            End Using
                        Next
                    End Using
                End Sub)

            runner.Category("Network :: lifecycle")

            runner.Run("second PrepareDone returns 0 while running",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start("vb_net_done_twice")
                        Assert.AreEqual(0L, CLng(LfFramework.PrepareDone()), "second PrepareDone")
                        Assert.IsTrue(LfFramework.CheckMainThread(), "main thread still running")
                    End Using
                End Sub)

            runner.Run("shutdown is idempotent",
                Sub()
                    Using session As NetworkSession = NetworkSession.Start("vb_net_shutdown")
                        ' Dispose performs the full teardown sequence.
                    End Using

                    LfFramework.Shutdown()
                    LfFramework.Shutdown()
                End Sub)

        End Sub

    End Module

End Namespace
