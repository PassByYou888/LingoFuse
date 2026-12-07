' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfData.vb
' ============================================================================
' LfData — owned or borrowed wrapper around a native LingoFuse data handle.
' ============================================================================
' A data handle is a growable byte buffer plus a read/write cursor plus the
' API name it was created for. It is the only payload type in LingoFuse:
' every Call, Notify and callback body moves bytes through one of these.
'
' OWNERSHIP (the single most important rule in the whole binding)
' ---------------------------------------------------------------
'   * Handles you create (New LfData(...)) are YOURS: Dispose them.
'   * Handles returned by LfFramework.Call / CallByUid / CallByP2PName are
'     YOURS: Dispose them. A timeout yields a size-0 handle, never Nothing.
'   * Handles received inside a callback (input / output) are the
'     FRAMEWORK's: never dispose them, never keep them past the callback.
'   * Handles delivered to an async completion callback are the
'     FRAMEWORK's: the binding copies the bytes into a fresh owned handle
'     before it hands anything to user code, so the rule cannot be broken
'     by accident.
'
' WIRE FORMAT
' -----------
' Integers are little endian. Floating point values use the IEEE-754 bit
' pattern of the platform (x64, ARM64, RISC-V are all little endian). Strings
' are UTF-8 followed by one NUL byte, with no length prefix. That is exactly
' what the C++, Pascal, Python, C#, Go, Rust and Java bindings write, so a
' payload produced here is readable by every other binding and vice versa.
'
' All multi byte helpers normalise the byte order themselves instead of
' relying on BitConverter being little endian, so the same code is correct on
' a hypothetical big endian host.
' ============================================================================

Imports System.Runtime.InteropServices
Imports LingoFuse.Native
Imports System.Text

Namespace LingoFuse

    ''' <summary>
    ''' Growable native byte buffer with a cursor, bound to an API name.
    ''' </summary>
    ''' <remarks>
    ''' Writes append at the cursor and grow the buffer as needed. Reads consume
    ''' from the cursor. Both operations advance it, so a sequence of typed
    ''' writes produces exactly the byte sequence a peer binding expects to read
    ''' back in the same order.
    ''' </remarks>
    Public NotInheritable Class LfData
        Implements IDisposable

        Private Shared ReadOnly Utf8 As Encoding = New UTF8Encoding(False, False)
        Private Shared ReadOnly NullByte As Byte() = New Byte() {0}

        Private _handle As IntPtr
        Private ReadOnly _apiName As String
        Private ReadOnly _ownsHandle As Boolean
        Private _disposed As Boolean

        ''' <summary>
        ''' Creates an auto-recycled data handle for the given API name.
        ''' </summary>
        ''' <param name="apiName">
        ''' API (method) name this payload targets. Required by every routing
        ''' call: the name travels with the handle, not with the call.
        ''' </param>
        ''' <remarks>
        ''' The handle joins the library's idle pool. LF_FreeData only marks it
        ''' as deleted; the pool scan releases it within about five seconds.
        ''' </remarks>
        Public Sub New(apiName As String)
            Me.New(apiName, permanent:=False, ownsHandle:=True, handle:=CreateHandle(apiName, False))
        End Sub

        ''' <summary>
        ''' Creates a permanent data handle for the given API name.
        ''' </summary>
        ''' <param name="apiName">API (method) name this payload targets.</param>
        ''' <param name="permanent">
        ''' When True the handle is excluded from the idle pool, survives any
        ''' amount of idle time, and is released synchronously by Dispose.
        ''' Use it only for process-lifetime scratch buffers or templates.
        ''' </param>
        Public Sub New(apiName As String, permanent As Boolean)
            Me.New(apiName, permanent, ownsHandle:=True, handle:=CreateHandle(apiName, permanent))
        End Sub

        ''' <summary>Internal constructor used by factories.</summary>
        Private Sub New(apiName As String, permanent As Boolean, ownsHandle As Boolean, handle As IntPtr)
            _apiName = If(apiName, String.Empty)
            _ownsHandle = ownsHandle
            _handle = handle
        End Sub

        ''' <summary>
        ''' Wraps an existing native handle. Ownership is explicit: the caller
        ''' decides whether Dispose should release it.
        ''' </summary>
        Friend Shared Function FromHandle(handle As IntPtr, apiName As String, ownsHandle As Boolean) As LfData
            Return New LfData(apiName, permanent:=False, ownsHandle:=ownsHandle, handle:=handle)
        End Function

        Private Shared Function CreateHandle(apiName As String, permanent As Boolean) As IntPtr
            Return LfUtf8.With1(
                apiName,
                Function(pointer As IntPtr) As IntPtr
                    If permanent Then
                        Return LfNative.LF_CreateData_Permanent(pointer)
                    End If
                    Return LfNative.LF_CreateData(pointer)
                End Function)
        End Function

        ''' <summary>API name this payload is bound to.</summary>
        Public ReadOnly Property ApiName As String
            Get
                Return _apiName
            End Get
        End Property

        ''' <summary>True while the handle is alive and not disposed.</summary>
        Public ReadOnly Property IsValid As Boolean
            Get
                Return Not _disposed AndAlso _handle <> IntPtr.Zero
            End Get
        End Property

        ''' <summary>True when this instance is responsible for releasing the handle.</summary>
        Public ReadOnly Property IsOwning As Boolean
            Get
                Return _ownsHandle
            End Get
        End Property

        ''' <summary>Raw native handle. Internal: user code must not free it.</summary>
        Friend ReadOnly Property Raw As IntPtr
            Get
                Return _handle
            End Get
        End Property

        ''' <summary>Current cursor position in bytes.</summary>
        Public Property Position As Long
            Get
                EnsureNotDisposed()
                Return LfNative.LF_GetPos(_handle)
            End Get
            Set(value As Long)
                EnsureNotDisposed()
                If value < 0 Then
                    Throw New ArgumentOutOfRangeException(NameOf(value), value, "Position cannot be negative.")
                End If
                LfNative.LF_SetPos(_handle, value)
            End Set
        End Property

        ''' <summary>
        ''' Total buffer size in bytes. Assigning a larger value grows the
        ''' buffer; the new bytes are uninitialized.
        ''' </summary>
        Public Property Size As Long
            Get
                EnsureNotDisposed()
                Return LfNative.LF_GetSize(_handle)
            End Get
            Set(value As Long)
                EnsureNotDisposed()
                If value < 0 Then
                    Throw New ArgumentOutOfRangeException(NameOf(value), value, "Size cannot be negative.")
                End If
                LfNative.LF_SetSize(_handle, value)
            End Set
        End Property

        ' ====================================================================
        ' Raw byte I/O
        ' ====================================================================

        ''' <summary>
        ''' Appends <paramref name="data"/> at the cursor and advances it.
        ''' Returns the number of bytes written.
        ''' </summary>
        ''' <exception cref="LfDataException">The native side wrote fewer bytes.</exception>
        Public Function WriteBytes(data As Byte()) As Long
            If data Is Nothing Then
                Throw New ArgumentNullException(NameOf(data))
            End If
            Return WriteBytes(data, 0, data.Length)
        End Function

        ''' <summary>Appends a slice of <paramref name="data"/> at the cursor.</summary>
        Public Function WriteBytes(data As Byte(), offset As Integer, count As Integer) As Long
            EnsureNotDisposed()
            If data Is Nothing Then
                Throw New ArgumentNullException(NameOf(data))
            End If
            If offset < 0 OrElse count < 0 OrElse offset + count > data.Length Then
                Throw New ArgumentOutOfRangeException(NameOf(count), "Slice is outside the source array.")
            End If
            If count = 0 Then
                Return 0
            End If

            Dim slice As Byte()
            If offset = 0 AndAlso count = data.Length Then
                slice = data
            Else
                slice = New Byte(count - 1) {}
                Buffer.BlockCopy(data, offset, slice, 0, count)
            End If

            Dim written As Long = LfNative.LF_WriteBuffer(_handle, slice, count)
            If written <> count Then
                Throw New LfDataException(
                    $"Short write: requested {count} bytes, native layer accepted {written}.")
            End If
            Return written
        End Function

        ''' <summary>
        ''' Reads up to <paramref name="count"/> bytes from the cursor. The
        ''' returned array may be shorter when the buffer ends early.
        ''' </summary>
        Public Function ReadBytes(count As Integer) As Byte()
            EnsureNotDisposed()
            If count < 0 Then
                Throw New ArgumentOutOfRangeException(NameOf(count), count, "Count cannot be negative.")
            End If
            If count = 0 Then
                Return Array.Empty(Of Byte)()
            End If

            ' NOTE: the local is named "storage", not "buffer": VB identifiers
            ' are case insensitive and a local called "buffer" would shadow the
            ' System.Buffer type used for BlockCopy below.
            Dim storage(count - 1) As Byte
            Dim read As Long = LfNative.LF_ReadBuffer(_handle, storage, count)
            If read = count Then
                Return storage
            End If
            If read <= 0 Then
                Return Array.Empty(Of Byte)()
            End If

            Dim trimmed(CInt(read) - 1) As Byte
            System.Buffer.BlockCopy(storage, 0, trimmed, 0, CInt(read))
            Return trimmed
        End Function

        ''' <summary>
        ''' Reads exactly <paramref name="count"/> bytes or throws. Use this for
        ''' fixed-size fields where a short read means a protocol violation.
        ''' </summary>
        ''' <exception cref="LfDataException">Fewer bytes were available.</exception>
        Public Function ReadBytesExact(count As Integer) As Byte()
            Dim value As Byte() = ReadBytes(count)
            If value.Length <> count Then
                Throw New LfDataException(
                    $"Expected {count} bytes but only {value.Length} were available.")
            End If
            Return value
        End Function

        ''' <summary>
        ''' Non-throwing variant of <see cref="ReadBytesExact"/>.
        ''' </summary>
        Public Function TryReadBytes(count As Integer, ByRef value As Byte()) As Boolean
            value = ReadBytes(count)
            Return value.Length = count
        End Function

        ''' <summary>Reads every remaining byte from the cursor to the end.</summary>
        Public Function ReadAllBytes() As Byte()
            EnsureNotDisposed()
            Dim remaining As Long = Size - Position
            If remaining <= 0 Then
                Return Array.Empty(Of Byte)()
            End If
            Return ReadBytes(CInt(remaining))
        End Function

        ''' <summary>
        ''' Copies the whole buffer without moving the cursor. Used by the async
        ''' bridge to duplicate a framework-owned result handle.
        ''' </summary>
        Friend Function CopyWholeBuffer() As Byte()
            EnsureNotDisposed()
            Dim total As Long = LfNative.LF_GetSize(_handle)
            If total <= 0 Then
                Return Array.Empty(Of Byte)()
            End If

            Dim pointer As IntPtr = LfNative.LF_GetBuffer(_handle)
            If pointer = IntPtr.Zero Then
                Return Array.Empty(Of Byte)()
            End If

            Dim bytes(CInt(total) - 1) As Byte
            Marshal.Copy(pointer, bytes, 0, CInt(total))
            Return bytes
        End Function

        ' ====================================================================
        ' Typed little-endian writers
        ' ====================================================================

        ''' <summary>Writes one unsigned byte.</summary>
        Public Sub WriteUInt8(value As Byte)
            WriteBytes(New Byte() {value})
        End Sub

        ''' <summary>Writes one signed byte.</summary>
        Public Sub WriteInt8(value As SByte)
            ' CByte on a negative SByte would raise OverflowException under
            ' Option Strict, so the two's-complement byte is computed by hand.
            Dim stored As Byte = If(value < 0, CByte(256 + CInt(value)), CByte(value))
            WriteBytes(New Byte() {stored})
        End Sub

        ''' <summary>Writes a little-endian 16-bit unsigned integer.</summary>
        Public Sub WriteUInt16(value As UShort)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a little-endian 16-bit signed integer.</summary>
        Public Sub WriteInt16(value As Short)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a little-endian 32-bit unsigned integer.</summary>
        Public Sub WriteUInt32(value As UInteger)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a little-endian 32-bit signed integer.</summary>
        Public Sub WriteInt32(value As Integer)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a little-endian 64-bit unsigned integer.</summary>
        Public Sub WriteUInt64(value As ULong)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a little-endian 64-bit signed integer.</summary>
        Public Sub WriteInt64(value As Long)
            WriteBytes(Le(BitConverter.GetBytes(value)))
        End Sub

        ''' <summary>Writes a 32-bit IEEE-754 float.</summary>
        Public Sub WriteSingle(value As Single)
            Dim bytes As Byte() = BitConverter.GetBytes(value)
            If Not BitConverter.IsLittleEndian Then
                Array.Reverse(bytes)
            End If
            WriteBytes(bytes)
        End Sub

        ''' <summary>Writes a 64-bit IEEE-754 double.</summary>
        Public Sub WriteDouble(value As Double)
            Dim bytes As Byte() = BitConverter.GetBytes(value)
            If Not BitConverter.IsLittleEndian Then
                Array.Reverse(bytes)
            End If
            WriteBytes(bytes)
        End Sub

        ''' <summary>
        ''' Writes a UTF-8 string followed by a single NUL byte. An empty string
        ''' writes exactly one byte. This is the cross-language string encoding.
        ''' </summary>
        Public Sub WriteString(value As String)
            If value Is Nothing Then
                Throw New ArgumentNullException(NameOf(value))
            End If

            Dim payload As Byte() = Utf8.GetBytes(value)
            If payload.Length > 0 Then
                WriteBytes(payload)
            End If
            WriteBytes(NullByte)
        End Sub

        ' ====================================================================
        ' Typed little-endian readers
        ' ====================================================================

        ''' <summary>Reads one unsigned byte.</summary>
        Public Function ReadUInt8() As Byte
            Return ReadBytesExact(1)(0)
        End Function

        ''' <summary>Reads one signed byte.</summary>
        Public Function ReadInt8() As SByte
            Dim stored As Byte = ReadBytesExact(1)(0)
            ' CSByte would raise OverflowException for values above 127.
            Return If(stored <= 127, CSByte(stored), CSByte(CInt(stored) - 256))
        End Function

        ''' <summary>Reads a little-endian 16-bit unsigned integer.</summary>
        Public Function ReadUInt16() As UShort
            Return BitConverter.ToUInt16(Le(ReadBytesExact(2)), 0)
        End Function

        ''' <summary>Reads a little-endian 16-bit signed integer.</summary>
        Public Function ReadInt16() As Short
            Return BitConverter.ToInt16(Le(ReadBytesExact(2)), 0)
        End Function

        ''' <summary>Reads a little-endian 32-bit unsigned integer.</summary>
        Public Function ReadUInt32() As UInteger
            Return BitConverter.ToUInt32(Le(ReadBytesExact(4)), 0)
        End Function

        ''' <summary>Reads a little-endian 32-bit signed integer.</summary>
        Public Function ReadInt32() As Integer
            Return BitConverter.ToInt32(Le(ReadBytesExact(4)), 0)
        End Function

        ''' <summary>Reads a little-endian 64-bit unsigned integer.</summary>
        Public Function ReadUInt64() As ULong
            Return BitConverter.ToUInt64(Le(ReadBytesExact(8)), 0)
        End Function

        ''' <summary>Reads a little-endian 64-bit signed integer.</summary>
        Public Function ReadInt64() As Long
            Return BitConverter.ToInt64(Le(ReadBytesExact(8)), 0)
        End Function

        ''' <summary>Reads a 32-bit IEEE-754 float.</summary>
        Public Function ReadSingle() As Single
            Return BitConverter.ToSingle(Le(ReadBytesExact(4)), 0)
        End Function

        ''' <summary>Reads a 64-bit IEEE-754 double.</summary>
        Public Function ReadDouble() As Double
            Return BitConverter.ToDouble(Le(ReadBytesExact(8)), 0)
        End Function

        ''' <summary>
        ''' Reads a UTF-8 string terminated by a NUL byte, advancing the cursor
        ''' past the terminator.
        ''' </summary>
        ''' <remarks>
        ''' When no NUL byte exists before the end of the buffer, every remaining
        ''' byte is consumed and returned; the cursor moves one byte past the end,
        ''' which mirrors the native fault tolerant read so that repeated calls
        ''' cannot loop forever on a malformed payload.
        ''' </remarks>
        Public Function ReadString() As String
            EnsureNotDisposed()

            Dim buffer As IntPtr = LfNative.LF_GetBuffer(_handle)
            Dim start As Long = LfNative.LF_GetPos(_handle)
            Dim total As Long = LfNative.LF_GetSize(_handle)

            If buffer = IntPtr.Zero OrElse start >= total Then
                Return String.Empty
            End If

            Dim scan As Long = start
            While scan < total
                If Marshal.ReadByte(buffer, CInt(scan)) = 0 Then
                    Exit While
                End If
                scan += 1L
            End While

            Dim length As Integer = CInt(scan - start)
            Dim text As String = String.Empty
            If length > 0 Then
                Dim bytes(length - 1) As Byte
                Marshal.Copy(New IntPtr(buffer.ToInt64() + start), bytes, 0, length)
                text = Utf8.GetString(bytes)
            End If

            LfNative.LF_SetPos(_handle, If(scan < total, scan + 1L, total + 1L))
            Return text
        End Function

        ' ====================================================================
        ' Sender identity (side data)
        ' ====================================================================
        ' The identity is written into the payload header by the SENDER's
        ' transport layer. It therefore exists only on the input handle of a
        ' Call / Notify callback; a local call does NOT inject one (the engine
        ' short circuits before the transport), so reading it there returns the
        ' zero UID and an empty P2P name. It never exists on an output handle
        ' and never on a handle you created yourself. On a wrong handle the
        ' native layer logs a warning and returns zeros / an empty string.
        ' ====================================================================

        ''' <summary>
        ''' Returns the 32-byte UID of the sender of the current callback.
        ''' </summary>
        Public Function GetSenderUid() As LfUid
            EnsureNotDisposed()

            Dim pointer As IntPtr = LfNative.LF_Get_P2P_UID(_handle)
            If pointer = IntPtr.Zero Then
                Return LfUid.Empty
            End If

            ' Copy immediately: the native buffer is released about five
            ' seconds after the call returns.
            Dim bytes(LfUid.SizeInBytes - 1) As Byte
            Marshal.Copy(pointer, bytes, 0, LfUid.SizeInBytes)
            Return LfUid.FromBytes(bytes)
        End Function

        ''' <summary>
        ''' Returns the P2P group name of the sender of the current callback, or
        ''' an empty string when the sender did not publish one.
        ''' </summary>
        Public Function GetSenderP2PName() As String
            EnsureNotDisposed()
            Return LfUtf8.FromPtr(LfNative.LF_Get_P2P_Name(_handle))
        End Function

        ' ====================================================================
        ' Lifetime
        ' ====================================================================

        ''' <summary>Moves the cursor back to the start without touching the data.</summary>
        Public Sub Rewind()
            Position = 0
        End Sub

        ''' <summary>Releases the native handle when this instance owns it.</summary>
        Public Sub Dispose() Implements IDisposable.Dispose
            If _disposed Then
                Return
            End If
            _disposed = True

            If _ownsHandle AndAlso _handle <> IntPtr.Zero Then
                LfNative.LF_FreeData(_handle)
            End If
            _handle = IntPtr.Zero
        End Sub

        Private Sub EnsureNotDisposed()
            If _disposed Then
                Throw New ObjectDisposedException(NameOf(LfData), "The data handle has already been released.")
            End If
        End Sub

        ' ====================================================================
        ' Byte order helpers
        ' ====================================================================

        ''' <summary>Returns the bytes in little-endian order.</summary>
        Private Shared Function Le(bytes As Byte()) As Byte()
            If BitConverter.IsLittleEndian Then
                Return bytes
            End If
            Dim copy As Byte() = CType(bytes.Clone(), Byte())
            Array.Reverse(copy)
            Return copy
        End Function

    End Class

End Namespace
