' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfUid.vb
' ============================================================================
' LfUid — the 32-byte session identity used by every LingoFuse routing call.
' ============================================================================
' The native type is TP2P_UID___ = array[0..31] of Byte on the Pascal side.
' It is passed BY VALUE for every argument position (LF_UID_Call,
' LF_UID_Notify, LF_Check_UID, ...) and returned BY POINTER for the single
' return position (LF_Get_P2P_UID).
'
' The structure below is four ULong fields laid out sequentially. That makes
' it blittable: the CLR passes the raw 32 bytes on the stack exactly as the
' C ABI expects for an aggregate larger than 16 bytes on x64, with no
' marshalling stub and no hidden copy of a different shape.
'
' A UID is a value, not a handle. Copying it, comparing it, storing it in a
' dictionary and sending it to another thread are all safe. The transient
' native buffer behind LF_Get_P2P_UID is never exposed: LfData copies the 32
' bytes immediately and builds a fully independent value.
' ============================================================================

Imports System.Runtime.InteropServices

Namespace LingoFuse

    ''' <summary>
    ''' Immutable 32-byte LingoFuse session UID with value semantics.
    ''' </summary>
    ''' <remarks>
    ''' Layout matches the Pascal array[0..31] of Byte byte for byte:
    ''' bytes 0..7 in <see cref="Part0"/>, 8..15 in <see cref="Part1"/>,
    ''' 16..23 in <see cref="Part2"/>, 24..31 in <see cref="Part3"/>,
    ''' every field little endian.
    ''' </remarks>
    <StructLayout(LayoutKind.Sequential)>
    Public Structure LfUid
        Implements IEquatable(Of LfUid)

        ''' <summary>Bytes 0..7.</summary>
        Public Part0 As ULong

        ''' <summary>Bytes 8..15.</summary>
        Public Part1 As ULong

        ''' <summary>Bytes 16..23.</summary>
        Public Part2 As ULong

        ''' <summary>Bytes 24..31.</summary>
        Public Part3 As ULong

        ''' <summary>Number of bytes in a UID. Constant by definition.</summary>
        Public Const SizeInBytes As Integer = 32

        ''' <summary>A zero-filled UID.</summary>
        Public Shared ReadOnly Empty As New LfUid(0UL, 0UL, 0UL, 0UL)

        ''' <summary>Creates a UID from its four 64-bit parts.</summary>
        Public Sub New(part0 As ULong, part1 As ULong, part2 As ULong, part3 As ULong)
            Me.Part0 = part0
            Me.Part1 = part1
            Me.Part2 = part2
            Me.Part3 = part3
        End Sub

        ''' <summary>True when all 32 bytes are zero.</summary>
        Public ReadOnly Property IsEmpty As Boolean
            Get
                Return Part0 = 0UL AndAlso Part1 = 0UL AndAlso Part2 = 0UL AndAlso Part3 = 0UL
            End Get
        End Property

        ''' <summary>
        ''' Builds a UID from exactly 32 bytes in wire order.
        ''' </summary>
        ''' <exception cref="ArgumentException">The array is not 32 bytes.</exception>
        Public Shared Function FromBytes(bytes As Byte()) As LfUid
            If bytes Is Nothing Then
                Throw New ArgumentNullException(NameOf(bytes))
            End If
            If bytes.Length <> SizeInBytes Then
                Throw New ArgumentException(
                    $"A UID needs exactly {SizeInBytes} bytes, got {bytes.Length}.", NameOf(bytes))
            End If

            Return New LfUid(
                BitConverter.ToUInt64(bytes, 0),
                BitConverter.ToUInt64(bytes, 8),
                BitConverter.ToUInt64(bytes, 16),
                BitConverter.ToUInt64(bytes, 24))
        End Function

        ''' <summary>Returns the 32 wire bytes, little endian.</summary>
        Public Function ToByteArray() As Byte()
            Dim bytes(SizeInBytes - 1) As Byte
            Buffer.BlockCopy(BitConverter.GetBytes(Part0), 0, bytes, 0, 8)
            Buffer.BlockCopy(BitConverter.GetBytes(Part1), 0, bytes, 8, 8)
            Buffer.BlockCopy(BitConverter.GetBytes(Part2), 0, bytes, 16, 8)
            Buffer.BlockCopy(BitConverter.GetBytes(Part3), 0, bytes, 24, 8)
            Return bytes
        End Function

        ''' <summary>
        ''' Returns the UID as 64 lowercase hex characters, byte order preserved.
        ''' This is the canonical textual form used by every LingoFuse binding.
        ''' </summary>
        Public Function ToHex() As String
            Return Convert.ToHexString(ToByteArray()).ToLowerInvariant()
        End Function

        ''' <summary>Same as <see cref="ToHex"/>.</summary>
        Public Overrides Function ToString() As String
            Return ToHex()
        End Function

        ''' <inheritdoc/>
        Public Overrides Function Equals(obj As Object) As Boolean
            If TypeOf obj Is LfUid Then
                Return Equals(DirectCast(obj, LfUid))
            End If
            Return False
        End Function

        ''' <inheritdoc/>
        Public Overloads Function Equals(other As LfUid) As Boolean Implements IEquatable(Of LfUid).Equals
            Return Part0 = other.Part0 AndAlso
                   Part1 = other.Part1 AndAlso
                   Part2 = other.Part2 AndAlso
                   Part3 = other.Part3
        End Function

        ''' <inheritdoc/>
        Public Overrides Function GetHashCode() As Integer
            ' Combine the four parts; the exact mixing is irrelevant because
            ' UIDs are almost always compared for equality, never hashed in
            ' bulk.
            Dim hash As Integer = Part0.GetHashCode()
            hash = (hash * 397) Xor Part1.GetHashCode()
            hash = (hash * 397) Xor Part2.GetHashCode()
            hash = (hash * 397) Xor Part3.GetHashCode()
            Return hash
        End Function

        ''' <summary>Value equality.</summary>
        Public Shared Operator =(left As LfUid, right As LfUid) As Boolean
            Return left.Equals(right)
        End Operator

        ''' <summary>Value inequality.</summary>
        Public Shared Operator <>(left As LfUid, right As LfUid) As Boolean
            Return Not left.Equals(right)
        End Operator

    End Structure

End Namespace
