package lingofuse.errors

/**
 * Base type for every failure raised by the Kotlin binding.
 *
 * The Kotlin binding never maps a native failure onto a silent `false` or a
 * null pointer: the low-level layer reports "the call could not be made at
 * all" by throwing, and reports "the call was made and the peer did not
 * answer" by returning an EMPTY data handle (size == 0), exactly like the C
 * ABI documents for LF_Call / LF_LocalCall.
 *
 * Keeping those two cases apart is important: an empty handle means the mesh
 * behaved as designed (timeout, unknown app, no route), while an exception
 * means the binding or the native library is in a state where continuing
 * would be meaningless.
 */
open class LingoFuseException : RuntimeException {
    constructor(message: String) : super(message)
    constructor(message: String, cause: Throwable?) : super(message, cause)
}

/**
 * Raised when the native layer accepted fewer bytes than requested, or when a
 * multi-step read could not be completed.
 *
 * A partial write on a LingoFuse data handle is not recoverable in place: the
 * cursor has already advanced and the payload is already half-built, so the
 * only safe reaction is to discard the handle.
 */
class LingoFuseIoException(
    message: String,
    /** Name of the operation that failed, used to build diagnostics. */
    val operation: String
) : LingoFuseException(message)

/**
 * Raised when an operation is attempted on a handle that has already been
 * closed (or on a handle whose native pointer has already been released).
 *
 * This mirrors the Pascal-side rule that a freed TDataHnd / TAppHnd must not
 * be touched again; the binding turns that rule into a deterministic
 * exception instead of a use-after-free.
 */
class LingoFuseObjectDisposedException(
    /** Either "DataHandle" or "AppHandle". */
    val handleKind: String
) : LingoFuseException("$handleKind has already been closed")

/**
 * Raised when the native library rejects an API registration.
 *
 * The two namespaces are reported separately because they are independent on
 * the wire: a name taken in the app-bound namespace does not block the same
 * name in the process-wide P2P namespace, and vice versa.
 */
class LingoFuseRegistrationException(
    message: String,
    /** The API name that could not be registered. */
    val apiName: String,
    /** [NAMESPACE_APP] or [NAMESPACE_P2P]. */
    val namespace: String
) : LingoFuseException(message) {
    companion object {
        /** Registration through [lingofuse.AppHandle.registerCall] and friends. */
        const val NAMESPACE_APP: String = "app"

        /** Registration through [lingofuse.P2PRegistry]. */
        const val NAMESPACE_P2P: String = "p2p"
    }
}

/**
 * Raised by the blocking helpers that treat "no answer" as an error.
 *
 * The plain [lingofuse.Framework.call] family returns an empty handle on
 * timeout and never throws this. Only the convenience wrappers that promise a
 * non-empty answer (`callOrThrow`, `AsyncTask.awaitOrThrow`) raise it.
 */
class LingoFuseTimeoutException(
    message: String,
    /** How long the caller waited, in milliseconds. */
    val timeoutMs: Long
) : LingoFuseException(message)
