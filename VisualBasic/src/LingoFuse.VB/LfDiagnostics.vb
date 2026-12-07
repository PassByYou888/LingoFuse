' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfDiagnostics.vb
' ============================================================================
' LfDiagnostics — the binding's log tap.
' ============================================================================
' Three jobs:
'
'   1. Callback errors. A callback runs on a native worker thread and an
'      exception escaping into the C stack kills the process without a usable
'      trace, so the binding catches everything and reports it here.
'
'   2. Trace log. LingoFuse writes its diagnostics into a status queue; the
'      queue is readable only through GetStatus, which returns a pointer to a
'      64 KB static buffer that the next call overwrites. This class runs a
'      small background reader that copies each line immediately and appends it
'      to a file, which is the only practical way to debug a mesh from .NET.
'      Native debug lines appear when the "Quiet" option is False; the reader
'      turns that on for the duration of the trace if asked.
'
'   3. Empty replies. A Call that returns Size = 0 is not an exception: it is
'      a timeout, an unreachable target, a missing API or a handler that wrote
'      nothing. The four are indistinguishable by design, and after a timeout
'      the engine never releases the per-connection wait flag, so the next call
'      on that connection silently stalls. Counting these events and saying so
'      once in the log is what turns a mysterious hang into a diagnosis.
' ============================================================================

Imports System.Globalization
Imports System.IO
Imports System.Threading

Namespace LingoFuse

    ''' <summary>Central error reporting and optional trace logging.</summary>
    Public NotInheritable Class LfDiagnostics

        Private Sub New()
        End Sub

        ' ====================================================================
        ' Callback errors
        ' ====================================================================

        ''' <summary>
        ''' Optional handler invoked whenever a callback body throws. Receives the
        ''' API name and the exception.
        ''' </summary>
        Public Shared Property CallbackErrorHandler As Action(Of String, Exception)

        ''' <summary>
        ''' When True an informational line is written for every callback error
        ''' even if a handler is installed. Off by default.
        ''' </summary>
        Public Shared Property Verbose As Boolean = False

        Private Shared _callbackErrorCount As Long

        ''' <summary>Number of exceptions caught inside native callbacks so far.</summary>
        Public Shared ReadOnly Property CallbackErrorCount As Long
            Get
                Return Interlocked.Read(_callbackErrorCount)
            End Get
        End Property

        ''' <summary>
        ''' Records a callback failure. Never throws, never rethrows, and never
        ''' lets the failure reach the native layer.
        ''' </summary>
        Friend Shared Sub ReportCallbackError(apiName As String, ex As Exception)
            Interlocked.Increment(_callbackErrorCount)

            Dim handler As Action(Of String, Exception) = CallbackErrorHandler

            If handler IsNot Nothing Then
                Try
                    handler(apiName, ex)
                    If Not Verbose Then
                        Return
                    End If
                Catch handlerError As Exception
                    ' A failing error handler is itself reported, then ignored.
                    WriteDefault(apiName, handlerError)
                    Return
                End Try
            End If

            WriteDefault(apiName, ex)
        End Sub

        Private Shared Sub WriteDefault(apiName As String, ex As Exception)
            Try
                Console.Error.WriteLine(
                    $"[LF-VB] callback '{apiName}' threw {ex.GetType().Name}: {ex.Message}")
            Catch
                ' Writing to a closed console must not crash a worker thread.
            End Try
        End Sub

        ' ====================================================================
        ' Empty replies
        ' ====================================================================

        Private Shared _emptyReplyCount As Long
        Private Shared _emptyReplyWarned As Integer

        ''' <summary>
        ''' Number of calls that produced a size-0 reply. A handful of these is
        ''' normal traffic; a stream of them against the same target is a symptom.
        ''' </summary>
        Public Shared ReadOnly Property EmptyReplyCount As Long
            Get
                Return Interlocked.Read(_emptyReplyCount)
            End Get
        End Property

        ''' <summary>
        ''' Records a size-0 reply. The first one is explained in the status
        ''' queue, because "the call returned nothing" is the single most common
        ''' question when a mesh misbehaves.
        ''' </summary>
        Friend Shared Sub ReportEmptyReply(operation As String, target As String, timeoutMs As ULong)
            Interlocked.Increment(_emptyReplyCount)

            ' Explain once, not once per call: a dead peer produces thousands of
            ' these and the explanation would bury everything else in the queue.
            If Interlocked.Exchange(_emptyReplyWarned, 1) = 0 Then
                Dim text As String =
                    $"[LF-VB] {operation} to '{target}' returned an empty reply (timeout {timeoutMs} ms). " &
                    "LingoFuse reports a timeout, an unreachable target, a missing API and an " &
                    "empty handler identically. A timeout against a dead peer also leaves that " &
                    "connection's wait flag set, so further calls on it stall: rebuild the " &
                    "connection (LfFramework.Rebuild) instead of retrying on the same one."

                LfFramework.PostStatus(text)
                If Verbose Then
                    Try
                        Console.Error.WriteLine(text)
                    Catch
                    End Try
                End If
            End If
        End Sub

        ' ====================================================================
        ' Trace log
        ' ====================================================================

        Private Shared ReadOnly TraceLock As New Object()
        Private Shared _traceThread As Thread
        Private Shared _traceStop As ManualResetEventSlim
        Private Shared _traceLines As Long
        Private Shared _traceDropped As Long
        Private Shared _traceOwnsQuiet As Boolean
        Private Shared _tracePath As String

        ''' <summary>True while the background reader is appending to a file.</summary>
        Public Shared ReadOnly Property IsTracing As Boolean
            Get
                SyncLock TraceLock
                    Return _traceThread IsNot Nothing
                End SyncLock
            End Get
        End Property

        ''' <summary>Path of the current trace file, or an empty string.</summary>
        Public Shared ReadOnly Property TraceLogPath As String
            Get
                SyncLock TraceLock
                    Return If(_tracePath, String.Empty)
                End SyncLock
            End Get
        End Property

        ''' <summary>Lines written to the current trace file.</summary>
        Public Shared ReadOnly Property TraceLineCount As Long
            Get
                Return Interlocked.Read(_traceLines)
            End Get
        End Property

        ''' <summary>Status messages lost because the queue was full.</summary>
        Public Shared ReadOnly Property TraceDroppedCount As Long
            Get
                Return Interlocked.Read(_traceDropped)
            End Get
        End Property

        ''' <summary>
        ''' Starts a background reader that copies every status message the engine
        ''' produces into a file, timestamped, newest last.
        ''' </summary>
        ''' <param name="path">
        ''' Destination file. Created or appended to; the parent directory is
        ''' created when missing.
        ''' </param>
        ''' <param name="enableNativeDebug">
        ''' When True the "Quiet" option is set to False for the lifetime of the
        ''' trace, which is what makes the engine emit its [LF-DEBUG] lines. The
        ''' previous value is restored by <see cref="StopTraceLog"/>.
        ''' </param>
        Public Shared Sub StartTraceLog(path As String, Optional enableNativeDebug As Boolean = True)
            If String.IsNullOrEmpty(path) Then
                Throw New ArgumentException("A trace needs a destination path.", NameOf(path))
            End If

            StopTraceLog()

            Dim directory As String = IO.Path.GetDirectoryName(path)
            If Not String.IsNullOrEmpty(directory) Then
                IO.Directory.CreateDirectory(directory)
            End If

            Dim writer As New StreamWriter(New FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite),
                                           New Text.UTF8Encoding(False))
            writer.AutoFlush = False

            If enableNativeDebug Then
                ' C40_QuietMode is what gates [LF-DEBUG]; the option is the only
                ' supported way to flip it.
                _traceOwnsQuiet = String.Equals(LfFramework.GetOption("Quiet"), "True", StringComparison.OrdinalIgnoreCase)
                If _traceOwnsQuiet Then
                    LfFramework.SetOption("Quiet", "False")
                End If
            End If

            Dim stopSignal As New ManualResetEventSlim(False)
            Dim worker As New Thread(
                Sub()
                    Dim pending As Integer = 0
                    Try
                        While Not stopSignal.IsSet
                            Dim lines As List(Of String) = LfFramework.DrainStatus()
                            If lines.Count = 0 Then
                                ' 20 ms keeps latency low without spinning a core.
                                stopSignal.Wait(20)
                                Continue While
                            End If

                            Dim stamp As String = DateTime.Now.ToString("HH:mm:ss.fff", CultureInfo.InvariantCulture)
                            For Each line As String In lines
                                writer.Write(stamp)
                                writer.Write(" "c)
                                writer.WriteLine(line)
                                Interlocked.Increment(_traceLines)
                            Next

                            pending += lines.Count
                            If pending >= 16 Then
                                ' Small batches: a crash still leaves recent lines
                                ' on disk instead of a lost buffer.
                                writer.Flush()
                                pending = 0
                            End If
                        End While
                    Catch ex As Exception
                        ' The reader must die quietly; the engine is unaffected.
                        Try
                            writer.WriteLine($"[LF-VB] trace reader stopped: {ex.GetType().Name}: {ex.Message}")
                        Catch
                        End Try
                    Finally
                        Try
                            writer.Flush()
                            writer.Dispose()
                        Catch
                        End Try
                    End Try
                End Sub)

            worker.IsBackground = True
            worker.Name = "LingoFuse.VB.Trace"

            SyncLock TraceLock
                _tracePath = path
                _traceStop = stopSignal
                _traceThread = worker
                Interlocked.Exchange(_traceLines, 0)
                Interlocked.Exchange(_traceDropped, 0)
            End SyncLock

            worker.Start()
        End Sub

        ''' <summary>
        ''' Stops the reader, flushes the file and restores the "Quiet" option when
        ''' this trace changed it. Safe to call when no trace is running.
        ''' </summary>
        Public Shared Sub StopTraceLog()
            Dim worker As Thread
            Dim stopSignal As ManualResetEventSlim

            SyncLock TraceLock
                worker = _traceThread
                stopSignal = _traceStop
                _traceThread = Nothing
                _traceStop = Nothing
                _tracePath = Nothing
            End SyncLock

            If worker Is Nothing Then
                Return
            End If

            If stopSignal IsNot Nothing Then
                stopSignal.Set()
            End If

            ' The reader only polls a queue, so a short join is enough.
            If Not worker.Join(2000) Then
                ' Never block a shutdown on a stuck reader thread.
                LfFramework.PostStatus("[LF-VB] trace reader did not stop in time; it will exit with the process.")
            End If

            If _traceOwnsQuiet Then
                _traceOwnsQuiet = False
                LfFramework.SetOption("Quiet", "True")
            End If
        End Sub

    End Class

End Namespace
