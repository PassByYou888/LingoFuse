' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/Native/LfCallbacks.vb
' ============================================================================
' LfCallbacks — managed delegate shapes for the four native callbacks.
' ============================================================================
' All four prototypes are cdecl. The default managed convention (stdcall on
' x86) would misalign the stack and crash the process on 32-bit Windows, so
' the attribute is mandatory rather than decorative.
'
' LIFETIME
' --------
' A delegate becomes a native function pointer through
' Marshal.GetFunctionPointerForDelegate. The thunk behind that pointer is only
' valid while the managed delegate itself is reachable. The binding therefore
' pins every registered delegate:
'
'   * App / P2P API handlers are pinned by the LfApp instance that owns them.
'   * Network event handlers are pinned by LfFramework until cleared.
'   * Async completion handlers are pinned for the process lifetime, because
'     the native side may still hold the pointer long after the binding has
'     given up waiting (see LfFramework.CallAsync).
'
' THREADING
' ---------
' Every callback runs on a TCompute worker thread, never on the thread that
' created the handle. Callback bodies must not:
'
'   * call a blocking LingoFuse function (LF_Call, LF_LocalCall,
'     PrepareDone, Shutdown)  -> self deadlock;
'   * touch UI directly         -> wrong thread;
'   * let an exception escape   -> the binding catches it, see LfDiagnostics.
' ============================================================================

Imports System.Runtime.InteropServices

Namespace LingoFuse.Native

    ''' <summary>
    ''' Callback prototype for Call (request/response) APIs.
    ''' </summary>
    ''' <param name="trigger">
    ''' Caller supplied pointer passed at registration time. This binding always
    ''' passes IntPtr.Zero.
    ''' </param>
    ''' <param name="input">Read-only input handle. Valid during the call only.</param>
    ''' <param name="output">Writable output handle. Valid during the call only.</param>
    <UnmanagedFunctionPointer(CallingConvention.Cdecl)>
    Friend Delegate Sub LfCallCallback(trigger As IntPtr, input As IntPtr, output As IntPtr)

    ''' <summary>
    ''' Callback prototype for Notify (one way) APIs.
    ''' </summary>
    ''' <param name="trigger">Caller supplied pointer, always IntPtr.Zero here.</param>
    ''' <param name="input">Read-only input handle. Valid during the call only.</param>
    <UnmanagedFunctionPointer(CallingConvention.Cdecl)>
    Friend Delegate Sub LfNotifyCallback(trigger As IntPtr, input As IntPtr)

    ''' <summary>
    ''' Callback prototype for network connect / disconnect events.
    ''' </summary>
    ''' <param name="address">
    ''' UTF-8 endpoint string. The buffer is valid only inside the callback, so
    ''' the binding copies it to a managed string immediately.
    ''' </param>
    <UnmanagedFunctionPointer(CallingConvention.Cdecl)>
    Friend Delegate Sub LfNetworkEventCallback(address As IntPtr)

    ''' <summary>
    ''' Callback prototype for asynchronous call completion.
    ''' </summary>
    ''' <param name="data">
    ''' Opaque token supplied at the call site. LingoFuse neither owns nor frees
    ''' it; this binding uses it as a correlation id.
    ''' </param>
    ''' <param name="result">
    ''' A data handle OWNED BY THE FRAMEWORK. It is released immediately after
    ''' the callback returns. The binding copies the payload out inside the
    ''' callback and never frees or retains the handle.
    ''' </param>
    <UnmanagedFunctionPointer(CallingConvention.Cdecl)>
    Friend Delegate Sub LfAsyncResultCallback(data As IntPtr, result As IntPtr)

End Namespace
