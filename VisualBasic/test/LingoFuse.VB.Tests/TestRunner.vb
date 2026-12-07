' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/TestRunner.vb
' ============================================================================
' TestRunner — a self contained assertion harness.
' ============================================================================
' The suite deliberately avoids xUnit / NUnit / MSTest:
'
'   * no external package, so `dotnet build` works on an offline machine;
'   * the exact same shape as the C++ / Pascal / C# harnesses, which makes
'     cross-language result comparison possible;
'   * one JSONL line per case, so a CI script can diff results across
'     languages without parsing human text.
'
' Every case is isolated by name and reported even when it throws.
' ============================================================================

Imports System.Collections.Generic
Imports System.Diagnostics
Imports System.Globalization
Imports System.IO
Imports System.Text

Namespace LingoFuse.Tests

    ''' <summary>One recorded test outcome.</summary>
    Public NotInheritable Class TestResult

        Public Sub New(category As String, name As String, passed As Boolean, detail As String, elapsedMs As Long)
            Me.Category = category
            Me.Name = name
            Me.Passed = passed
            Me.Detail = If(detail, String.Empty)
            Me.ElapsedMs = elapsedMs
        End Sub

        Public ReadOnly Property Category As String
        Public ReadOnly Property Name As String
        Public ReadOnly Property Passed As Boolean
        Public ReadOnly Property Detail As String
        Public ReadOnly Property ElapsedMs As Long

    End Class

    ''' <summary>Raised by assertions to abort a single case with a message.</summary>
    Public Class TestAssertionException
        Inherits Exception

        Public Sub New(message As String)
            MyBase.New(message)
        End Sub
    End Class

    ''' <summary>Collects, runs and reports test cases.</summary>
    Public NotInheritable Class TestRunner

        Private ReadOnly _results As New List(Of TestResult)()
        Private _currentCategory As String = "general"
        Private _currentName As String = "<none>"

        ''' <summary>
        ''' Optional substring filter for diagnosis. When set, only cases whose
        ''' category or name contains it (case insensitive) are executed.
        ''' </summary>
        Public Shared Only As String = String.Empty

        Private Shared ReadOnly _traceClock As Stopwatch = Stopwatch.StartNew()

        ''' <summary>
        ''' Writes a stage line when LINGOFUSE_TEST_TRACE=1. Used to locate where
        ''' a slow or blocked case spends its time without changing behaviour.
        ''' </summary>
        Public Shared Sub Trace(message As String)
            If Environment.GetEnvironmentVariable("LINGOFUSE_TEST_TRACE") = "1" Then
                Console.WriteLine($"    [{_traceClock.ElapsedMilliseconds,7} ms] {message}")
            End If
        End Sub

        ''' <summary>Starts a new category; also printed as a section header.</summary>
        Public Sub Category(name As String)
            _currentCategory = name
            Console.WriteLine()
            Console.WriteLine($"--- {name} ---")
        End Sub

        ''' <summary>
        ''' Runs one case. Any exception fails the case but never aborts the run.
        ''' </summary>
        Public Sub Run(name As String, body As Action)
            _currentName = name

            If Not String.IsNullOrEmpty(Only) AndAlso
               name.IndexOf(Only, StringComparison.OrdinalIgnoreCase) < 0 AndAlso
               _currentCategory.IndexOf(Only, StringComparison.OrdinalIgnoreCase) < 0 Then
                Console.WriteLine($"[SKIP] {name} (filter: {Only})")
                Return
            End If

            Dim watch As Stopwatch = Stopwatch.StartNew()
            Dim passed As Boolean = True
            Dim detail As String = String.Empty

            Try
                body()
            Catch ex As TestAssertionException
                passed = False
                detail = ex.Message
            Catch ex As Exception
                passed = False
                detail = $"{ex.GetType().Name}: {ex.Message}"
            Finally
                watch.Stop()
            End Try

            Dim result As New TestResult(_currentCategory, name, passed, detail, watch.ElapsedMilliseconds)
            _results.Add(result)

            If passed Then
                Console.WriteLine($"[PASS] {name} ({watch.ElapsedMilliseconds} ms)")
            Else
                Console.WriteLine($"[FAIL] {name} ({watch.ElapsedMilliseconds} ms) -> {detail}")
            End If
        End Sub

        ''' <summary>Total number of executed cases.</summary>
        Public ReadOnly Property Total As Integer
            Get
                Return _results.Count
            End Get
        End Property

        ''' <summary>Number of failed cases.</summary>
        Public ReadOnly Property Failed As Integer
            Get
                Dim count As Integer = 0
                For Each item As TestResult In _results
                    If Not item.Passed Then
                        count += 1
                    End If
                Next
                Return count
            End Get
        End Property

        ''' <summary>Number of passed cases.</summary>
        Public ReadOnly Property Passed As Integer
            Get
                Return Total - Failed
            End Get
        End Property

        ''' <summary>Prints the per-category summary and the grand total.</summary>
        Public Sub PrintSummary()
            Console.WriteLine()
            Console.WriteLine("=== summary by category ===")

            Dim order As New List(Of String)()
            Dim totals As New Dictionary(Of String, Integer)(StringComparer.Ordinal)
            Dim failures As New Dictionary(Of String, Integer)(StringComparer.Ordinal)

            For Each item As TestResult In _results
                If Not totals.ContainsKey(item.Category) Then
                    totals(item.Category) = 0
                    failures(item.Category) = 0
                    order.Add(item.Category)
                End If
                totals(item.Category) = totals(item.Category) + 1
                If Not item.Passed Then
                    failures(item.Category) = failures(item.Category) + 1
                End If
            Next

            For Each category As String In order
                Console.WriteLine($"  {category,-34} {totals(category) - failures(category),3} / {totals(category),3} pass, {failures(category),3} fail")
            Next

            Console.WriteLine()
            Console.WriteLine($"TOTAL: {Passed} passed, {Failed} failed, {Total} cases")
        End Sub

        ''' <summary>Writes one JSON line per case to the given file.</summary>
        Public Sub WriteJsonLines(filePath As String)
            Dim directory As String = IO.Path.GetDirectoryName(filePath)
            If Not String.IsNullOrEmpty(directory) Then
                IO.Directory.CreateDirectory(directory)
            End If

            Dim builder As New StringBuilder()
            For Each item As TestResult In _results
                ' One template keeps the quote counting in a single place: every doubled
                ' quote below becomes one quote in the emitted line, {{ and }} become
                ' braces. Appending the fields piecemeal is what produced a malformed
                ' line before (an extra quote after the language value).
                builder.AppendFormat(
                    CultureInfo.InvariantCulture,
                    "{{""language"":""vbnet"",""category"":""{0}"",""case"":""{1}"",""status"":""{2}"",""ms"":{3},""detail"":""{4}""}}",
                    Escape(item.Category),
                    Escape(item.Name),
                    If(item.Passed, "pass", "fail"),
                    item.ElapsedMs,
                    Escape(item.Detail))
                builder.AppendLine()
            Next

            IO.File.WriteAllText(filePath, builder.ToString(), New UTF8Encoding(False))
            Console.WriteLine($"jsonl written: {filePath}")
        End Sub

        Private Shared Function Escape(value As String) As String
            If String.IsNullOrEmpty(value) Then
                Return String.Empty
            End If
            Dim escaped As New StringBuilder(value.Length + 8)
            For Each ch As Char In value
                Select Case ch
                    Case """"c
                        escaped.Append("\""")
                    Case "\"c
                        escaped.Append("\\")
                    Case ControlChars.Lf
                        escaped.Append("\n")
                    Case ControlChars.Cr
                        escaped.Append("\r")
                    Case ControlChars.Tab
                        escaped.Append("\t")
                    Case Else
                        If AscW(ch) < 32 Then
                            escaped.Append("\u").Append(AscW(ch).ToString("x4", CultureInfo.InvariantCulture))
                        Else
                            escaped.Append(ch)
                        End If
                End Select
            Next
            Return escaped.ToString()
        End Function

    End Class

    ''' <summary>Assertion helpers. Every failure throws with a readable message.</summary>
    Public NotInheritable Class Assert

        Private Sub New()
        End Sub

        Public Shared Sub IsTrue(condition As Boolean, message As String)
            If Not condition Then
                Throw New TestAssertionException(message)
            End If
        End Sub

        Public Shared Sub IsFalse(condition As Boolean, message As String)
            If condition Then
                Throw New TestAssertionException(message)
            End If
        End Sub

        Public Shared Sub AreEqual(expected As Long, actual As Long, what As String)
            If expected <> actual Then
                Throw New TestAssertionException($"{what}: expected {expected}, got {actual}")
            End If
        End Sub

        Public Shared Sub AreEqual(expected As String, actual As String, what As String)
            If Not String.Equals(If(expected, String.Empty), If(actual, String.Empty), StringComparison.Ordinal) Then
                Throw New TestAssertionException(
                    $"{what}: expected [{If(expected, "")}], got [{If(actual, "")}]")
            End If
        End Sub

        Public Shared Sub AreEqual(expected As Double, actual As Double, what As String)
            If Math.Abs(expected - actual) > 1.0E-9 Then
                Throw New TestAssertionException(
                    $"{what}: expected {expected.ToString("R", CultureInfo.InvariantCulture)}, got {actual.ToString("R", CultureInfo.InvariantCulture)}")
            End If
        End Sub

        Public Shared Sub AreClose(expected As Single, actual As Single, what As String)
            If Math.Abs(expected - actual) > 1.0E-6F Then
                Throw New TestAssertionException(
                    $"{what}: expected {expected.ToString("R", CultureInfo.InvariantCulture)}, got {actual.ToString("R", CultureInfo.InvariantCulture)}")
            End If
        End Sub
        Public Shared Sub AreEqual(expected As Boolean, actual As Boolean, what As String)
            If expected <> actual Then
                Throw New TestAssertionException($"{what}: expected {expected}, got {actual}")
            End If
        End Sub

        Public Shared Sub AreEqualBytes(expected As Byte(), actual As Byte(), what As String)
            AreEqual(CLng(expected.Length), CLng(actual.Length), $"{what} length")
            For index As Integer = 0 To expected.Length - 1
                If expected(index) <> actual(index) Then
                    Throw New TestAssertionException(
                        $"{what}: byte {index} expected 0x{expected(index):X2}, got 0x{actual(index):X2}")
                End If
            Next
        End Sub

        Public Shared Sub IsNothing(value As Object, what As String)
            If value IsNot Nothing Then
                Throw New TestAssertionException($"{what}: expected Nothing")
            End If
        End Sub

        Public Shared Sub IsNotNothing(value As Object, what As String)
            If value Is Nothing Then
                Throw New TestAssertionException($"{what}: expected a value, got Nothing")
            End If
        End Sub

        Public Shared Sub Contains(haystack As String, needle As String, what As String)
            If haystack Is Nothing OrElse haystack.IndexOf(needle, StringComparison.Ordinal) < 0 Then
                Throw New TestAssertionException($"{what}: [{If(haystack, "")}] does not contain [{needle}]")
            End If
        End Sub

        Public Shared Sub GreaterOrEqual(actual As Long, minimum As Long, what As String)
            If actual < minimum Then
                Throw New TestAssertionException($"{what}: expected >= {minimum}, got {actual}")
            End If
        End Sub

        ''' <summary>Asserts that the body throws exactly TException.</summary>
        Public Shared Sub Throws(Of TException As Exception)(body As Action, what As String)
            Try
                body()
            Catch ex As TException
                Return
            Catch ex As Exception
                Throw New TestAssertionException(
                    $"{what}: expected {GetType(TException).Name}, got {ex.GetType().Name} ({ex.Message})")
            End Try

            Throw New TestAssertionException($"{what}: expected {GetType(TException).Name}, nothing was thrown")
        End Sub

    End Class

End Namespace
