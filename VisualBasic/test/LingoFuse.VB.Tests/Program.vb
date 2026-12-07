' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/Program.vb
' ============================================================================
' Entry point of the Visual Basic .NET test suite.
' ============================================================================
' Sections run in this order and intentionally so:
'
'   1. Data    — pure buffer work, no framework involved.
'   2. App     — registration and local invocation, still no transport.
'   3. Network — real IPC service + client, one private endpoint per case.
'
' If section 1 fails, the wire format is wrong and section 3 results are
' meaningless. If section 2 fails, handler plumbing is broken and section 3
' cannot be trusted either. This ordering localises the fault.
'
' Exit code: 0 when every case passed, 1 otherwise, so a script can gate on it.
' ============================================================================

Imports System.Globalization
Imports System.IO
Imports System.Text
Imports System.Threading
Imports LingoFuse
Imports LingoFuse.Tests

Module Program

    Private _callbackErrors As Integer = 0

    Function Main(args As String()) As Integer
        Try
            Console.OutputEncoding = Encoding.UTF8
        Catch
            ' A legacy console may refuse; our output is mostly ASCII anyway.
        End Try

        Dim jsonlPath As String = ParseJsonlArgument(args)
        TestRunner.Only = ParseFilterArgument(args)

        Console.WriteLine("===================================================================")
        Console.WriteLine(" LingoFuse Visual Basic .NET binding — test suite")
        Console.WriteLine("===================================================================")
        Console.WriteLine($"runtime        : {Environment.Version}")
        Console.WriteLine($"os             : {Environment.OSVersion}")
        Console.WriteLine($"architecture   : {System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture}")

        Try
            LfFramework.ProbeNativeRuntime()
            Console.WriteLine($"native library : {LfFramework.NativeFileName}")
            Console.WriteLine($"native folder  : {If(LfFramework.NativeDirectory = String.Empty, "(from search path)", LfFramework.NativeDirectory)}")
        Catch ex As LfNativeLoadException
            Console.Error.WriteLine($"[FATAL] {ex.Message}")
            Return 2
        End Try

        ' Callback errors are expected in a few cases; count them instead of
        ' letting the default handler write noise into the transcript.
        LfDiagnostics.CallbackErrorHandler =
            Sub(apiName As String, ex As Exception)
                Interlocked.Increment(_callbackErrors)
            End Sub

        ' The native status queue is still populated (and still tested), but
        ' echoing it to stdout would drown the test transcript.
        LfOptions.ConsoleOutput = False

        Dim runner As New TestRunner()

        TestsData.Register(runner)
        TestsApp.Register(runner)
        TestsNetwork.Register(runner)
        ' Contract cases come last: the rebuild case owns a service and shuts
        ' the framework down on purpose.
        TestsContract.Register(runner)

        runner.PrintSummary()

        If Not String.IsNullOrEmpty(jsonlPath) Then
            runner.WriteJsonLines(jsonlPath)
        End If

        Console.WriteLine($"callback errors observed (expected in some cases): {_callbackErrors}")
        Console.WriteLine(If(runner.Failed = 0, "RESULT: ALL PASS", $"RESULT: {runner.Failed} FAILED"))

        LfDiagnostics.CallbackErrorHandler = Nothing

        Return If(runner.Failed = 0, 0, 1)
    End Function

    ''' <summary>
    ''' Accepts "--jsonl path" or a bare path as the first argument.
    ''' </summary>
    Private Function ParseJsonlArgument(args As String()) As String
        If args Is Nothing OrElse args.Length = 0 Then
            Return String.Empty
        End If

        For index As Integer = 0 To args.Length - 1
            If String.Equals(args(index), "--jsonl", StringComparison.OrdinalIgnoreCase) Then
                If index + 1 < args.Length Then
                    Return args(index + 1)
                End If
                Return String.Empty
            End If
        Next

        Return args(0)
    End Function

    ''' <summary>
    ''' Reads "--only text", the substring filter used when diagnosing a single
    ''' case. Absent means run everything.
    ''' </summary>
    Private Function ParseFilterArgument(args As String()) As String
        If args Is Nothing Then
            Return String.Empty
        End If

        For index As Integer = 0 To args.Length - 2
            If String.Equals(args(index), "--only", StringComparison.OrdinalIgnoreCase) Then
                Return args(index + 1)
            End If
        Next

        Return String.Empty
    End Function

End Module
