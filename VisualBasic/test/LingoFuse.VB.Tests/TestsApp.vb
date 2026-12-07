' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/TestsApp.vb
' ============================================================================
' Application plane tests: registration, local invocation, options, status.
' ============================================================================
' Every case here runs without any network: LF_LocalCall / LF_LocalNotify
' execute the registered handler inside the current process. That isolates
' registration and handler plumbing from transport, so a failure immediately
' tells you which layer is broken.
'
' Note on identity: a local call does NOT inject the sender identity (the same
' rule the Pascal binding documents). The tests assert that explicitly, because
' code that depends on the sender UID must use LF_Call and rely on the local
' short circuit instead.
' ============================================================================

Namespace LingoFuse.Tests

    ''' <summary>Application, local call, option and status test bodies.</summary>
    Friend Module TestsApp

        Public Sub Register(runner As TestRunner)
            runner.Category("App :: registration")

            runner.Run("application exposes its name",
                Sub()
                    Using app As New LfApp("vb_test_app_name", "unit test app")
                        Assert.AreEqual("vb_test_app_name", app.Name, "app name")
                        Assert.IsTrue(app.IsValid, "IsValid")
                    End Using
                End Sub)

            runner.Run("empty application name is rejected",
                Sub()
                    Assert.Throws(Of ArgumentException)(
                        Sub()
                            Using app As New LfApp(String.Empty, "bad")
                                Assert.IsTrue(False, "should never be reached")
                            End Using
                        End Sub,
                        "empty app name")
                End Sub)

            runner.Run("empty API name is rejected",
                Sub()
                    Using app As New LfApp("vb_test_bad_api", "unit test app")
                        Assert.Throws(Of ArgumentException)(
                            Sub() app.RegisterCall(String.Empty, "bad", Sub(i, o) o.WriteInt32(0)),
                            "empty api name")
                    End Using
                End Sub)

            runner.Run("duplicate registration is refused",
                Sub()
                    Using app As New LfApp("vb_test_dup", "unit test app")
                        Assert.IsTrue(app.RegisterCall("dup", "first", Sub(i, o) o.WriteInt32(1)), "first")
                        Assert.IsFalse(app.RegisterCall("dup", "second", Sub(i, o) o.WriteInt32(2)), "second must fail")
                    End Using
                End Sub)

            runner.Run("unregister removes the API",
                Sub()
                    Using app As New LfApp("vb_test_unreg", "unit test app")
                        app.RegisterCall("gone", "removable", Sub(i, o) o.WriteInt32(7))
                        Assert.IsTrue(app.Unregister("gone"), "unregister")

                        Using request As New LfData("gone")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(0L, reply.Size, "no handler means an empty reply")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("unregister of an unknown API returns False",
                Sub()
                    Using app As New LfApp("vb_test_unreg_unknown", "unit test app")
                        Assert.IsFalse(app.Unregister("no_such_api"), "unregister unknown")
                    End Using
                End Sub)

            runner.Run("re-register after unregister succeeds",
                Sub()
                    Using app As New LfApp("vb_test_rereg", "unit test app")
                        app.RegisterCall("again", "v1", Sub(i, o) o.WriteInt32(1))
                        app.Unregister("again")
                        Assert.IsTrue(app.RegisterCall("again", "v2", Sub(i, o) o.WriteInt32(2)), "re-register")

                        Using request As New LfData("again")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(2L, CLng(reply.ReadInt32()), "new handler wins")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("API names are case insensitive",
                Sub()
                    Using app As New LfApp("vb_test_case", "unit test app")
                        app.RegisterCall("Echo", "mixed case", Sub(i, o) o.WriteInt32(i.ReadInt32()))

                        Using request As New LfData("echo")
                            request.WriteInt32(99)
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(99L, CLng(reply.ReadInt32()), "lower case call")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Category("App :: local call and notify")

            runner.Run("local call returns handler output",
                Sub()
                    Using app As New LfApp("vb_test_local_add", "unit test app")
                        app.RegisterCall("add",
                            "adds two values",
                            Sub(input As LfData, output As LfData)
                                output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                            End Sub)

                        Using request As New LfData("add")
                            request.WriteInt32(19)
                            request.WriteInt32(23)
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(4L, reply.Size, "reply size")
                                Assert.AreEqual(42L, CLng(reply.ReadInt32()), "sum")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("local call echoes a mixed typed payload",
                Sub()
                    Using app As New LfApp("vb_test_local_mixed", "unit test app")
                        app.RegisterCall("echo",
                            "echoes a typed tuple",
                            Sub(input As LfData, output As LfData)
                                Dim b As Byte = input.ReadUInt8()
                                Dim w As UShort = input.ReadUInt16()
                                Dim u As UInteger = input.ReadUInt32()
                                Dim l As ULong = input.ReadUInt64()
                                Dim s As String = input.ReadString()
                                Dim f As Single = input.ReadSingle()

                                output.WriteSingle(f)
                                output.WriteString(s)
                                output.WriteUInt64(l)
                                output.WriteUInt32(u)
                                output.WriteUInt16(w)
                                output.WriteUInt8(b)
                            End Sub)

                        Using request As New LfData("echo")
                            request.WriteUInt8(200)
                            request.WriteUInt16(&H10US)
                            request.WriteUInt32(&H2FUI)
                            request.WriteUInt64(&H3FUL)
                            request.WriteString("hello 世界")
                            request.WriteSingle(3.14F)

                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreClose(3.14F, reply.ReadSingle(), "float")
                                Assert.AreEqual("hello 世界", reply.ReadString(), "string")
                                Assert.AreEqual(&H3FL, CLng(reply.ReadUInt64()), "uint64")
                                Assert.AreEqual(&H2FL, CLng(reply.ReadUInt32()), "uint32")
                                Assert.AreEqual(&H10L, CLng(reply.ReadUInt16()), "uint16")
                                Assert.AreEqual(200L, CLng(reply.ReadUInt8()), "uint8")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("local notify reaches the handler",
                Sub()
                    Dim counter As Integer = 0
                    Using app As New LfApp("vb_test_local_notify", "unit test app")
                        app.RegisterNotify("ping",
                            "one way",
                            Sub(input As LfData)
                                counter = input.ReadInt32()
                            End Sub)

                        Using request As New LfData("ping")
                            request.WriteInt32(77)
                            app.LocalNotify(request)
                        End Using
                    End Using

                    Assert.AreEqual(77L, CLng(counter), "notify payload")
                End Sub)

            runner.Run("local call to a missing API yields an empty reply",
                Sub()
                    Using app As New LfApp("vb_test_local_missing", "unit test app")
                        Using request As New LfData("not_registered")
                            Using reply As LfData = app.LocalCall(request)
                                Assert.AreEqual(0L, reply.Size, "empty reply")
                            End Using
                        End Using
                    End Using
                End Sub)

            runner.Run("handler exception does not propagate to the caller",
                Sub()
                    Dim reported As Boolean = False
                    LfDiagnostics.CallbackErrorHandler =
                        Sub(apiName As String, ex As Exception)
                            reported = True
                        End Sub

                    Try
                        Using app As New LfApp("vb_test_handler_throw", "unit test app")
                            app.RegisterCall("boom",
                                "throws",
                                Sub(input As LfData, output As LfData)
                                    Throw New InvalidOperationException("handler failure on purpose")
                                End Sub)

                            Using request As New LfData("boom")
                                Using reply As LfData = app.LocalCall(request)
                                    Assert.AreEqual(0L, reply.Size, "empty reply after a throwing handler")
                                End Using
                            End Using
                        End Using
                    Finally
                        LfDiagnostics.CallbackErrorHandler = Nothing
                    End Try

                    Assert.IsTrue(reported, "the error reached LfDiagnostics")
                End Sub)

            runner.Run("local call does not inject sender identity",
                Sub()
                    Dim senderIsEmpty As Boolean = False

                    Using app As New LfApp("vb_test_local_identity", "unit test app")
                        app.RegisterCall("whoami",
                            "reads sender identity",
                            Sub(input As LfData, output As LfData)
                                senderIsEmpty = input.GetSenderUid().IsEmpty
                            End Sub)

                        Using request As New LfData("whoami")
                            Using reply As LfData = app.LocalCall(request)
                                ' Nothing is expected in the reply; the flag is the assertion.
                            End Using
                        End Using
                    End Using

                    Assert.IsTrue(senderIsEmpty, "local call has no sender identity, by design")
                End Sub)

            runner.Run("disposed application refuses registration",
                Sub()
                    Dim app As New LfApp("vb_test_disposed_app", "unit test app")
                    app.Dispose()
                    Assert.IsFalse(app.IsValid, "IsValid after dispose")
                    Assert.Throws(Of ObjectDisposedException)(
                        Sub() app.RegisterCall("x", "y", Sub(i, o) o.WriteInt32(0)),
                        "register after dispose")
                End Sub)

            runner.Run("bind before the main thread returns zero",
                Sub()
                    Using app As New LfApp("vb_test_bind_early", "unit test app")
                        ' LF_BindApp is documented to return 0 when the simulated
                        ' main thread is not running yet.
                        Assert.AreEqual(0L, CLng(app.Bind()), "bind before PrepareDone")
                    End Using
                End Sub)

            runner.Category("Options and status")

            runner.Run("native runtime is loaded",
                Sub()
                    Assert.IsTrue(LfFramework.ProbeNativeRuntime(), "probe")
                    Assert.Contains(LfFramework.NativeFileName, "LingoFuse", "library file name")
                End Sub)

            runner.Run("integer option round trips",
                Sub()
                    Dim original As Integer = LfOptions.WaitConnectionTimeout
                    Try
                        LfOptions.WaitConnectionTimeout = 12345
                        Assert.AreEqual(12345L, CLng(LfOptions.WaitConnectionTimeout), "timeout")
                    Finally
                        LfOptions.WaitConnectionTimeout = original
                    End Try
                End Sub)

            runner.Run("boolean option round trips",
                Sub()
                    Dim original As Boolean = LfOptions.Quiet
                    Try
                        LfOptions.Quiet = Not original
                        Assert.AreEqual(Not original, LfOptions.Quiet, "quiet toggled")
                    Finally
                        LfOptions.Quiet = original
                    End Try
                End Sub)

            runner.Run("p2p name option round trips",
                Sub()
                    Dim original As String = LfOptions.P2PName
                    Try
                        LfOptions.P2PName = "vb_group_probe"
                        Assert.AreEqual("vb_group_probe", LfOptions.P2PName, "p2p name")
                    Finally
                        LfOptions.P2PName = original
                    End Try
                End Sub)

            runner.Run("unknown option reads as empty",
                Sub()
                    Assert.AreEqual(String.Empty, LfFramework.GetOption("no_such_option_xyz"), "unknown option")
                End Sub)

            runner.Run("password reads back masked",
                Sub()
                    Dim masked As String = LfFramework.GetOption("password")
                    Assert.IsTrue(masked.Length > 0, "password option is readable")
                    Assert.AreEqual(New String("*"c, masked.Length), masked, "password is masked")
                End Sub)

            runner.Run("posted status message is drained",
                Sub()
                    LfFramework.DrainStatus()
                    LfFramework.PostStatus("vb-test-status-marker")
                    Dim messages As Collections.Generic.List(Of String) = LfFramework.DrainStatus()

                    Dim found As Boolean = False
                    For Each message As String In messages
                        If message.Contains("vb-test-status-marker") Then
                            found = True
                            Exit For
                        End If
                    Next

                    Assert.IsTrue(found, "marker appears in the drained queue")
                End Sub)

            runner.Run("status count is never negative",
                Sub()
                    Assert.GreaterOrEqual(CLng(LfFramework.GetStatusCount()), 0L, "status count")
                End Sub)

        End Sub

    End Module

End Namespace
