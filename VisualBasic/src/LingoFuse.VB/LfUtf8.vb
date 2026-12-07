' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfUtf8.vb
' ============================================================================
' LfUtf8 — UTF-8 marshalling helpers for the C ABI.
' ============================================================================
' The C ABI speaks UTF-8 everywhere:
'
'   * String ARGUMENTS      -> IntPtr to a NUL terminated UTF-8 buffer that
'                             the caller owns and frees right after the call.
'   * String RETURN VALUES  -> IntPtr to a library owned buffer that stays
'                             valid for about five seconds and must never be
'                             freed by the caller.
'
' Two rules follow from that, and both are enforced here:
'
'   1. Argument buffers are allocated per call and released in a Finally
'      block. Nothing is cached, so a string can never outlive its buffer.
'   2. Return buffers are copied immediately with PtrToStringUTF8. The raw
'      pointer never leaves this helper.
'
' The With1 / With2 / With3 helpers exist to keep call sites free of
' try/finally noise while still guaranteeing release on every path,
' including exceptions thrown by the native call itself.
' ============================================================================

Imports System.Runtime.InteropServices

Namespace LingoFuse.Native

    ''' <summary>UTF-8 allocation and invocation helpers.</summary>
    Friend Module LfUtf8

        ''' <summary>
        ''' Allocates a NUL terminated UTF-8 buffer. A Nothing string is
        ''' treated as an empty string: the C ABI never accepts a null
        ''' pointer for these parameters.
        ''' </summary>
        Friend Function Alloc(value As String) As IntPtr
            If value Is Nothing Then
                Return Marshal.StringToCoTaskMemUTF8(String.Empty)
            End If
            Return Marshal.StringToCoTaskMemUTF8(value)
        End Function

        ''' <summary>Releases a buffer created by <see cref="Alloc"/>.</summary>
        Friend Sub Free(pointer As IntPtr)
            If pointer <> IntPtr.Zero Then
                Marshal.FreeCoTaskMem(pointer)
            End If
        End Sub

        ''' <summary>
        ''' Copies a library owned UTF-8 buffer into a managed string. Never
        ''' returns Nothing and never keeps the pointer.
        ''' </summary>
        Friend Function FromPtr(pointer As IntPtr) As String
            If pointer = IntPtr.Zero Then
                Return String.Empty
            End If
            Dim text As String = Marshal.PtrToStringUTF8(pointer)
            Return If(text, String.Empty)
        End Function

        ''' <summary>Runs <paramref name="body"/> with one pinned UTF-8 string.</summary>
        Friend Function With1(Of TResult)(value As String, body As Func(Of IntPtr, TResult)) As TResult
            Dim pointer As IntPtr = Alloc(value)
            Try
                Return body(pointer)
            Finally
                Free(pointer)
            End Try
        End Function

        ''' <summary>Runs <paramref name="body"/> with two pinned UTF-8 strings.</summary>
        Friend Function With2(Of TResult)(
            first As String,
            second As String,
            body As Func(Of IntPtr, IntPtr, TResult)) As TResult

            Dim firstPtr As IntPtr = Alloc(first)
            Dim secondPtr As IntPtr = Alloc(second)
            Try
                Return body(firstPtr, secondPtr)
            Finally
                Free(secondPtr)
                Free(firstPtr)
            End Try
        End Function

        ''' <summary>Runs <paramref name="body"/> with three pinned UTF-8 strings.</summary>
        Friend Function With3(Of TResult)(
            first As String,
            second As String,
            third As String,
            body As Func(Of IntPtr, IntPtr, IntPtr, TResult)) As TResult

            Dim firstPtr As IntPtr = Alloc(first)
            Dim secondPtr As IntPtr = Alloc(second)
            Dim thirdPtr As IntPtr = Alloc(third)
            Try
                Return body(firstPtr, secondPtr, thirdPtr)
            Finally
                Free(thirdPtr)
                Free(secondPtr)
                Free(firstPtr)
            End Try
        End Function

        ''' <summary>Runs a void body with one pinned UTF-8 string.</summary>
        Friend Sub With1(value As String, body As Action(Of IntPtr))
            Dim pointer As IntPtr = Alloc(value)
            Try
                body(pointer)
            Finally
                Free(pointer)
            End Try
        End Sub

        ''' <summary>Runs a void body with two pinned UTF-8 strings.</summary>
        Friend Sub With2(first As String, second As String, body As Action(Of IntPtr, IntPtr))
            Dim firstPtr As IntPtr = Alloc(first)
            Dim secondPtr As IntPtr = Alloc(second)
            Try
                body(firstPtr, secondPtr)
            Finally
                Free(secondPtr)
                Free(firstPtr)
            End Try
        End Sub

    End Module

End Namespace
