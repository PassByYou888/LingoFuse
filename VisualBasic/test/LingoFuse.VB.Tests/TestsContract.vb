' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/TestsContract.vb
' ============================================================================
' Contract tests derived from the LingoFuse knowledge base (X:\lingofuse\doc).
' ============================================================================
' Each case pins one rule the engine states and the binding now enforces:
'
'   LF_Handle_Ownership / LF_ZeroCopy_Decode  — callback handles die with the
'       callback, so nothing may escape; the binding copies inside the callback
'       and the re-entrancy guard keeps user code from racing the engine.
'   LF_Concurrent_Send / LF_Error_In_Callback  — callbacks run on engine
'       threads; re-entering the engine there deadlocks, and an exception
'       escaping into the C stack kills the process.
'   LF_Cmd_Model_Choice / LF_WaitOnResult      — a timed-out Call never
'       releases the per-connection wait flag, so recovery means rebuilding the
'       connection rather than retrying.
'   LF_Debug_Mode                              — diagnostics live in the status
'       queue behind a static 64 KB buffer; reading it needs an immediate copy.
'
' These cases are registered last: the rebuild case owns a service and shuts
' the framework down, so nothing may depend on a running mesh after it.
' ============================================================================

Imports System.IO
Imports System.Threading
Imports LingoFuse

Namespace LingoFuse.Tests

    ''' <summary>Knowledge-base contract tests: callback scope, trace, recovery.</summary>
    Friend Module TestsContract

        Public Sub Register(runner As TestRunner)

            runner.Category("Contract :: callback scope")

            runner.Run("callback scope is clear on a user thread",
                Sub()
                    Assert.IsFalse(LfCallbackContext.IsInsideCallback, "flag outside any callback")
                End Sub)

            runner.Run("callback scope is set inside a call handler",
                Sub()
                    Using app As New LfApp("vb_ctx_call", "callback scope probe")
                        Dim seenInside As Boolean = False
                        Dim seenAfter As Boolean = True

                        app.RegisterCall("probe", "reads the callback flag",
                            Sub(input As LfData, output As LfData)
                                seenInside = LfCallbackContext.IsInsideCallback
                            End Sub)

                        Using request As New LfData("probe")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(0L, reply.Size, "reply stays empty")
                            End Using
                        End Using

                        seenAfter = LfCallbackContext.IsInsideCallback

                        Assert.IsTrue(seenInside, "flag is set inside the handler")
                        Assert.IsFalse(seenAfter, "flag is cleared after the handler")
                    End Using
                End Sub)

            runner.Run("callback scope is set inside a notify handler",
                Sub()
                    Using app As New LfApp("vb_ctx_notify", "callback scope probe")
                        Dim seenInside As Boolean = False

                        app.RegisterNotify("ping", "reads the callback flag",
                            Sub(input As LfData)
                                seenInside = LfCallbackContext.IsInsideCallback
                            End Sub)

                        Using message As New LfData("ping")
                            app.LocalNotify(message)
                        End Using

                        Assert.IsTrue(seenInside, "flag is set inside the notify handler")
                        Assert.IsFalse(LfCallbackContext.IsInsideCallback, "flag is cleared after notify")
                    End Using
                End Sub)

            runner.Run("re-entrant call from a handler is refused",
                Sub()
                    Using app As New LfApp("vb_ctx_reenter", "callback re-entry probe")
                        Dim refused As Boolean = False

                        app.RegisterCall("reenter", "tries to call out of a callback",
                            Sub(input As LfData, output As LfData)
                                Try
                                    ' This is exactly the pattern that deadlocks the
                                    ' engine: a second request from its own worker.
                                    Dim outbound As New LfData("reenter")
                                    Try
                                        Dim ignored As LfData = LfFramework.[Call]("vb_ctx_reenter", outbound, 50UL)
                                        ignored.Dispose()
                                    Finally
                                        outbound.Dispose()
                                    End Try
                                Catch ex As LfUsageException
                                    refused = True
                                End Try
                            End Sub)

                        Using request As New LfData("reenter")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(0L, reply.Size, "refused handler wrote nothing")
                            End Using
                        End Using

                        Assert.IsTrue(refused, "LfUsageException raised instead of deadlock")
                    End Using
                End Sub)

            runner.Run("shutdown from a handler is refused",
                Sub()
                    Using app As New LfApp("vb_ctx_shutdown", "callback shutdown probe")
                        Dim refused As Boolean = False

                        app.RegisterCall("try_stop", "tries to shut the engine down",
                            Sub(input As LfData, output As LfData)
                                Try
                                    LfFramework.Shutdown()
                                Catch ex As LfUsageException
                                    refused = True
                                End Try
                            End Sub)

                        Using request As New LfData("try_stop")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(0L, reply.Size, "handler aborted")
                            End Using
                        End Using

                        Assert.IsTrue(refused, "Shutdown refused inside a callback")
                    End Using
                End Sub)

            runner.Category("Contract :: trace log")

            runner.Run("trace log captures native debug lines",
                Sub()
                    Dim logPath As String = IO.Path.Combine(AppContext.BaseDirectory, "contract-trace.log")
                    If File.Exists(logPath) Then
                        File.Delete(logPath)
                    End If

                    ' The suite normally silences the engine; a trace has to put
                    ' the quiet flag back to False or no [LF-DEBUG] line exists.
                    LfFramework.SetOption("Quiet", "True")

                    Try
                        LfDiagnostics.StartTraceLog(logPath)

                        Using app As New LfApp("vb_trace_probe", "trace probe")
                            app.RegisterNotify("tick", "generates a debug line",
                                Sub(input As LfData)
                                End Sub)

                            Using message As New LfData("tick")
                                app.LocalNotify(message)
                            End Using
                        End Using

                        ' The reader polls every 20 ms; give it a real chance.
                        Dim deadline As DateTime = DateTime.UtcNow.AddSeconds(5)
                        Dim text As String = String.Empty
                        While DateTime.UtcNow < deadline
                            If File.Exists(logPath) Then
                                ' Read with sharing so the reader keeps writing.
                                Using stream As New FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)
                                    Using reader As New StreamReader(stream)
                                        text = reader.ReadToEnd()
                                    End Using
                                End Using
                                If text.Contains("[LF-DEBUG]") Then
                                    Exit While
                                End If
                            End If
                            Thread.Sleep(50)
                        End While

                        Assert.Contains(text, "[LF-DEBUG]", "native debug line reached the file")
                        Assert.GreaterOrEqual(LfDiagnostics.TraceLineCount, 1L, "trace line counter")
                    Finally
                        LfDiagnostics.StopTraceLog()
                    End Try

                    Assert.AreEqual("True", LfFramework.GetOption("Quiet"), "Quiet restored after the trace")
                    Assert.IsFalse(LfDiagnostics.IsTracing, "reader stopped")
                End Sub)

            runner.Category("Contract :: empty replies")

            runner.Run("empty reply is counted and explained once",
                Sub()
                    Dim before As Long = LfDiagnostics.EmptyReplyCount

                    Using request As New LfData("add")
                        request.WriteInt32(1)
                        request.WriteInt32(2)
                        request.Rewind()

                        ' Without a running mesh this returns immediately with an
                        ' empty handle: the documented "no connection" outcome.
                        Using reply As LfData = LfFramework.[Call]("vb_absent_app_xyz", request, 300UL)
                            Assert.AreEqual(0L, reply.Size, "empty reply size")
                        End Using
                    End Using

                    Assert.IsTrue(LfDiagnostics.EmptyReplyCount > before, "empty reply counter advanced")
                End Sub)

            runner.Category("Contract :: rebuild")

            runner.Run("rebuild refuses to run without prepare commands",
                Sub()
                    ' Nothing prepared means there is nothing to replay; a silent
                    ' success here would hide a broken recovery path.
                    If LfFramework.CheckMainThread() Then
                        LfFramework.Shutdown()
                    End If
                    LfFramework.ResetPrepare()

                    Assert.AreEqual(-1L, CLng(LfFramework.Rebuild()), "no commands, no rebuild")
                End Sub)

            runner.Run("rebuild replays the prepare commands",
                Sub()
                    ' Random tail: a dead IPC queue left by an earlier process
                    ' with the same pid must never be adopted as this endpoint.
                    Dim endpoint As String = "ipc:vb_rb_" & Environment.ProcessId.ToString() & "_" &
                        Guid.NewGuid().ToString("N").Substring(0, 6)

                    ' The previous cases may have left the engine down; start from
                    ' a known state instead of assuming it.
                    If LfFramework.CheckMainThread() Then
                        LfFramework.Shutdown()
                    End If
                    LfFramework.ResetPrepare()

                    Dim serviceTag As Integer = LfFramework.PrepareService(endpoint, endpoint)
                    Assert.GreaterOrEqual(serviceTag, 0L, "service prepared")

                    Using app As New LfApp("vb_rb_app", "rebuild probe")
                        app.RegisterCall("ping", "answers 1",
                            Sub(input As LfData, output As LfData)
                                output.WriteInt32(1)
                            End Sub)

                        Dim clientTag As Integer = LfFramework.PrepareClient(endpoint, app)
                        Assert.GreaterOrEqual(clientTag, 0L, "client prepared")

                        Dim first As Integer = LfFramework.PrepareDone()
                        Assert.IsTrue(first <> 0, "first PrepareDone")

                        ' The knowledge base names this sequence as the recovery
                        ' path after a Call timed out against a dead peer.
                        Dim rebuilt As Integer = LfFramework.Rebuild()
                        Assert.IsTrue(rebuilt <> 0, "PrepareDone after rebuild")
                        Assert.IsTrue(LfFramework.CheckMainThread(), "main thread running after rebuild")

                        ' Rebuild must not cost the caller its applications: the
                        ' teardown it uses (ExitMainThread) leaves them alive,
                        ' unlike Shutdown.
                        Assert.IsTrue(app.IsValid, "application survives a rebuild")

                        Using request As New LfData("ping")
                            Using reply As LfData = LfFramework.TryCall("vb_rb_app", request, 5000UL)
                                Assert.IsNotNothing(reply, "mesh answers after rebuild")
                                reply.Rewind()
                                Assert.AreEqual(1L, CLng(reply.ReadInt32()), "rebuilt mesh returns the handler value")
                            End Using
                        End Using

                        LfFramework.Shutdown()
                        LfFramework.ResetPrepare()
                    End Using
                End Sub)

            runner.Run("shutdown invalidates every application handle",
                Sub()
                    ' LF_Shutdown destroys every TLF_App in the process, so a
                    ' handle kept by the caller turns into a dangling pointer. The
                    ' binding must retire it instead of letting it reach the
                    ' native layer again (that used to surface as
                    ' "remove app update error: Access violation").
                    Dim app As New LfApp("vb_rb_dead_" & Environment.ProcessId.ToString(), "shutdown probe")
                    Assert.IsTrue(app.IsValid, "application valid before shutdown")

                    LfFramework.Shutdown()

                    Assert.IsFalse(app.IsValid, "application invalid after shutdown")

                    Dim threw As Boolean = False
                    Try
                        Dim unused As String = app.Name
                    Catch ex As ObjectDisposedException
                        threw = True
                    End Try
                    Assert.IsTrue(threw, "using a retired application throws ObjectDisposedException")

                    ' Disposing it again must not call LF_FreeApp on freed memory.
                    app.Dispose()
                    Assert.IsFalse(app.IsValid, "dispose after shutdown is a no-op")
                End Sub)

        End Sub

    End Module

End Namespace
