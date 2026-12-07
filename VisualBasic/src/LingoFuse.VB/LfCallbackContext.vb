' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfCallbackContext.vb
' ============================================================================
' LfCallbackContext — knows whether the current thread is inside a native
' callback, and refuses the calls that would deadlock there.
' ============================================================================
' The native engine invokes every registered callback on one of its worker
' threads. Those threads are already inside the engine when user code runs, so
' re-entering the engine from them is illegal: LF_Call, LF_Notify,
' LF_LocalCall, LF_PrepareDone and LF_Shutdown all take paths that wait for
' work the engine can only perform after the callback returns. The result is
' not an error code, it is a hang (or, for shutdown, a documented deadlock).
'
' The C ABI cannot report this, so the binding tracks it: every trampoline
' opens a scope on entry and closes it on exit, and the public entry points ask
' ThrowIfInsideCallback first. A caller that ignores the rule gets a clear
' exception instead of a process that freezes with no output.
'
' Thread static, not instance state: callbacks arrive on arbitrary worker
' threads and two threads may be inside callbacks at the same time.
' ============================================================================

Namespace LingoFuse

    ''' <summary>
    ''' Tracks native callback depth per thread and guards re-entrant calls.
    ''' </summary>
    Public NotInheritable Class LfCallbackContext

        Private Sub New()
        End Sub

        <ThreadStatic>
        Private Shared _depth As Integer

        ''' <summary>
        ''' True while the calling thread is executing a native callback
        ''' (call, notify, asynchronous completion or network event).
        ''' </summary>
        Public Shared ReadOnly Property IsInsideCallback As Boolean
            Get
                Return _depth > 0
            End Get
        End Property

        ''' <summary>
        ''' Marks the current thread as being inside a callback until the
        ''' returned scope is disposed. Always used with Using, so the flag is
        ''' cleared even when the callback body throws.
        ''' </summary>
        Friend Shared Function Enter() As Scope
            _depth += 1
            Return New Scope()
        End Function

        ''' <summary>
        ''' Throws when called from a callback. Use this in every public entry
        ''' point that would otherwise wait on the engine.
        ''' </summary>
        Friend Shared Sub ThrowIfInsideCallback(operation As String)
            If _depth <= 0 Then
                Return
            End If

            Throw New LfUsageException(
                $"{operation} cannot be called from inside a LingoFuse callback. " &
                "The engine runs callbacks on its own worker threads and re-entering it there " &
                "deadlocks. Move the work to a thread of your own (Task.Run, a queue consumed by " &
                "the main loop, and so on) and call it from there.")
        End Sub

        ''' <summary>Ends one callback. Disposing twice is harmless.</summary>
        Friend NotInheritable Class Scope
            Implements IDisposable

            Private _closed As Boolean

            Friend Sub New()
            End Sub

            Public Sub Dispose() Implements IDisposable.Dispose
                If _closed Then
                    Return
                End If

                _closed = True
                If _depth > 0 Then
                    _depth -= 1
                End If
            End Sub

        End Class

    End Class

End Namespace
