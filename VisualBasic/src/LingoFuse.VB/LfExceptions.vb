' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfExceptions.vb
' ============================================================================
' LfExceptions — the binding's exception hierarchy.
' ============================================================================
' The native layer never throws; it signals failure through return values
' (empty handles, 0 / -1 results). The binding turns the failures that a
' caller cannot meaningfully continue from into exceptions, and keeps the
' ones that are part of normal operation (timeout -> size 0) as return
' values.
'
' Hierarchy:
'
'   LfException                base of everything the binding raises
'     LfDataException          short read / short write on a payload
'     LfCallException          call could not be delivered or timed out
'     LfRegistrationException  API registration was refused
'     LfNativeLoadException    the native runtime is missing
'
' ObjectDisposedException is used, unchanged, for use-after-dispose: that is
' the .NET convention and callers already understand it.
' ============================================================================

Namespace LingoFuse

    ''' <summary>Base type for every error raised by the LingoFuse binding.</summary>
    Public Class LfException
        Inherits Exception

        ''' <summary>Creates an exception with a message.</summary>
        Public Sub New(message As String)
            MyBase.New(message)
        End Sub

        ''' <summary>Creates an exception with a message and an inner cause.</summary>
        Public Sub New(message As String, innerException As Exception)
            MyBase.New(message, innerException)
        End Sub
    End Class

    ''' <summary>
    ''' Raised when the binding is used in a way the native engine cannot
    ''' support, for example calling [Call] from inside a callback. The engine
    ''' would deadlock, so the binding refuses with this exception instead.
    ''' </summary>
    Public Class LfUsageException
        Inherits LfException

        ''' <summary>Creates an exception with a message.</summary>
        Public Sub New(message As String)
            MyBase.New(message)
        End Sub
    End Class

    ''' <summary>
    ''' Raised when a payload read or write cannot be satisfied, for example a
    ''' fixed-size field that runs past the end of the buffer.
    ''' </summary>
    Public Class LfDataException
        Inherits LfException

        ''' <summary>Creates an exception with a message.</summary>
        Public Sub New(message As String)
            MyBase.New(message)
        End Sub
    End Class

    ''' <summary>
    ''' Raised when a Call cannot be delivered. A timeout or an unreachable
    ''' target is NOT an exception: those produce a size-0 handle, exactly like
    ''' the native API.
    ''' </summary>
    Public Class LfCallException
        Inherits LfException

        ''' <summary>Target application name, when known.</summary>
        Public ReadOnly Property AppName As String

        ''' <summary>Target API name, when known.</summary>
        Public ReadOnly Property ApiName As String

        ''' <summary>Creates an exception describing a failed call.</summary>
        Public Sub New(message As String, appName As String, apiName As String)
            MyBase.New(message)
            Me.AppName = If(appName, String.Empty)
            Me.ApiName = If(apiName, String.Empty)
        End Sub
    End Class

    ''' <summary>Raised when the native side refuses an API registration.</summary>
    Public Class LfRegistrationException
        Inherits LfException

        ''' <summary>API name that could not be registered.</summary>
        Public ReadOnly Property ApiName As String

        ''' <summary>Creates an exception describing a refused registration.</summary>
        Public Sub New(message As String, apiName As String)
            MyBase.New(message)
            Me.ApiName = If(apiName, String.Empty)
        End Sub
    End Class

    ''' <summary>
    ''' Raised when the native runtime cannot be loaded at all. The message
    ''' always includes the file name that was searched for.
    ''' </summary>
    Public Class LfNativeLoadException
        Inherits LfException

        ''' <summary>Creates an exception describing a load failure.</summary>
        Public Sub New(message As String, innerException As Exception)
            MyBase.New(message, innerException)
        End Sub
    End Class

End Namespace
