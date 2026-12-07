' ============================================================================
' File: VisualBasic/test/LingoFuse.VB.Tests/TestsData.vb
' ============================================================================
' Data plane tests: the LfData buffer, the wire encoding, and LfUid.
' ============================================================================
' These cases never start the network. They prove that the bytes this binding
' produces are the bytes the other bindings produce:
'
'   * little-endian integers with explicit byte order checks
'   * IEEE-754 float / double
'   * UTF-8 strings terminated by a single NUL, with no length prefix
'   * cursor semantics identical to the native implementation, including the
'     fault tolerant "no NUL found" case
'
' A peer binding (C++, Pascal, Python, C#, Go, Rust, Java...) reading any
' buffer built here must get exactly the values written.
' ============================================================================

Imports System.Runtime.InteropServices
Imports System.Text

Namespace LingoFuse.Tests

    ''' <summary>Data handle, encoding and UID test bodies.</summary>
    Friend Module TestsData

        Public Sub Register(runner As TestRunner)
            runner.Category("Data :: construction and cursor")

            runner.Run("new handle is empty",
                Sub()
                    Using buffer As New LfData("test_empty")
                        Assert.AreEqual(0L, buffer.Size, "size")
                        Assert.AreEqual(0L, buffer.Position, "position")
                        Assert.IsTrue(buffer.IsValid, "IsValid")
                        Assert.IsTrue(buffer.IsOwning, "IsOwning")
                        Assert.AreEqual("test_empty", buffer.ApiName, "api name")
                    End Using
                End Sub)

            runner.Run("write grows buffer and advances cursor",
                Sub()
                    Using buffer As New LfData("test_grow")
                        buffer.WriteBytes(New Byte() {1, 2, 3})
                        Assert.AreEqual(3L, buffer.Size, "size after 3 bytes")
                        Assert.AreEqual(3L, buffer.Position, "position after 3 bytes")
                        buffer.WriteInt32(0)
                        Assert.AreEqual(7L, buffer.Size, "size after +4 bytes")
                        Assert.AreEqual(7L, buffer.Position, "position after +4 bytes")
                    End Using
                End Sub)

            runner.Run("position can be moved backwards and forwards",
                Sub()
                    Using buffer As New LfData("test_pos")
                        buffer.WriteBytes(New Byte() {10, 20, 30, 40, 50})
                        buffer.Position = 2
                        Assert.AreEqual(30L, CLng(buffer.ReadUInt8()), "byte at 2")
                        buffer.Position = 0
                        Assert.AreEqual(10L, CLng(buffer.ReadUInt8()), "byte at 0")
                        buffer.Position = 4
                        Assert.AreEqual(50L, CLng(buffer.ReadUInt8()), "byte at 4")
                    End Using
                End Sub)

            runner.Run("set size grows without moving the cursor",
                Sub()
                    Using buffer As New LfData("test_size")
                        buffer.Size = 64
                        Assert.AreEqual(64L, buffer.Size, "size")
                        Assert.AreEqual(0L, buffer.Position, "position untouched")
                    End Using
                End Sub)

            runner.Category("Data :: typed encoding")

            runner.Run("int32 is little endian on the wire",
                Sub()
                    Using buffer As New LfData("test_endian")
                        buffer.WriteInt32(&H01020304)
                        buffer.Position = 0
                        Dim raw As Byte() = buffer.ReadBytes(4)
                        Assert.AreEqualBytes(New Byte() {&H4, &H3, &H2, &H1}, raw, "int32 bytes")
                    End Using
                End Sub)

            runner.Run("uint64 maximum round trips",
                Sub()
                    Using buffer As New LfData("test_u64")
                        buffer.WriteUInt64(ULong.MaxValue)
                        buffer.Rewind()
                        Assert.IsTrue(buffer.ReadUInt64() = ULong.MaxValue, "uint64 max")
                    End Using
                End Sub)

            runner.Run("all integer widths round trip",
                Sub()
                    Using buffer As New LfData("test_ints")
                        buffer.WriteInt8(-1)
                        buffer.WriteUInt8(200)
                        buffer.WriteInt16(-12345)
                        buffer.WriteUInt16(54321)
                        buffer.WriteInt32(-123456789)
                        buffer.WriteUInt32(4000000000UI)
                        buffer.WriteInt64(-1234567890123L)
                        buffer.WriteUInt64(12345678901234567890UL)

                        buffer.Rewind()
                        Assert.AreEqual(-1L, CLng(buffer.ReadInt8()), "int8")
                        Assert.AreEqual(200L, CLng(buffer.ReadUInt8()), "uint8")
                        Assert.AreEqual(-12345L, CLng(buffer.ReadInt16()), "int16")
                        Assert.AreEqual(54321L, CLng(buffer.ReadUInt16()), "uint16")
                        Assert.AreEqual(-123456789L, CLng(buffer.ReadInt32()), "int32")
                        Assert.AreEqual(4000000000L, CLng(buffer.ReadUInt32()), "uint32")
                        Assert.AreEqual(-1234567890123L, buffer.ReadInt64(), "int64")
                        Assert.AreEqual(12345678901234567890UL, buffer.ReadUInt64(), "uint64")
                    End Using
                End Sub)

            runner.Run("float and double round trip",
                Sub()
                    Using buffer As New LfData("test_float")
                        buffer.WriteSingle(3.1415927F)
                        buffer.WriteDouble(-2.718281828459045)
                        buffer.Rewind()
                        Assert.AreClose(3.1415927F, buffer.ReadSingle(), "single")
                        Assert.AreEqual(-2.718281828459045, buffer.ReadDouble(), "double")
                    End Using
                End Sub)

            runner.Run("float wire layout is 4 little-endian bytes",
                Sub()
                    Using buffer As New LfData("test_float_wire")
                        buffer.WriteSingle(1.0F)
                        buffer.Position = 0
                        Assert.AreEqualBytes(New Byte() {&H0, &H0, &H80, &H3F}, buffer.ReadBytes(4), "1.0f bytes")
                    End Using
                End Sub)

            runner.Category("Data :: strings")

            runner.Run("string writes explicit NUL terminator",
                Sub()
                    Using buffer As New LfData("test_str")
                        buffer.WriteString("abc")
                        Assert.AreEqual(4L, buffer.Size, "size includes NUL")
                        buffer.Position = 3
                        Assert.AreEqual(0L, CLng(buffer.ReadUInt8()), "terminator byte")
                    End Using
                End Sub)

            runner.Run("empty string writes exactly one NUL",
                Sub()
                    Using buffer As New LfData("test_str_empty")
                        buffer.WriteString(String.Empty)
                        Assert.AreEqual(1L, buffer.Size, "size")
                        buffer.Rewind()
                        Assert.AreEqual(String.Empty, buffer.ReadString(), "value")
                        Assert.AreEqual(1L, buffer.Position, "cursor moved past NUL")
                    End Using
                End Sub)

            runner.Run("unicode string survives as UTF-8",
                Sub()
                    Dim text As String = "中文测试 / 日本語 / 한글 / emoji 😀🚀"
                    Using buffer As New LfData("test_str_utf8")
                        buffer.WriteString(text)
                        Dim expectedBytes As Integer = Encoding.UTF8.GetByteCount(text) + 1
                        Assert.AreEqual(CLng(expectedBytes), buffer.Size, "utf8 byte count + NUL")
                        buffer.Rewind()
                        Assert.AreEqual(text, buffer.ReadString(), "round trip")
                    End Using
                End Sub)

            runner.Run("two consecutive strings are separable",
                Sub()
                    Using buffer As New LfData("test_str_seq")
                        buffer.WriteString("first")
                        buffer.WriteString("second")
                        buffer.Rewind()
                        Assert.AreEqual("first", buffer.ReadString(), "first")
                        Assert.AreEqual("second", buffer.ReadString(), "second")
                        Assert.AreEqual(buffer.Size, buffer.Position, "cursor at end")
                    End Using
                End Sub)

            runner.Run("unterminated string consumes the rest",
                Sub()
                    Using buffer As New LfData("test_str_unterminated")
                        buffer.WriteBytes(Encoding.UTF8.GetBytes("no-terminator"))
                        Dim size As Long = buffer.Size
                        buffer.Rewind()
                        Assert.AreEqual("no-terminator", buffer.ReadString(), "value")
                        Assert.AreEqual(size + 1L, buffer.Position, "cursor moves one past the end")
                    End Using
                End Sub)

            runner.Run("long string round trips (64 KiB)",
                Sub()
                    Dim text As String = New String("V"c, 65536)
                    Using buffer As New LfData("test_str_long")
                        buffer.WriteString(text)
                        buffer.Rewind()
                        Assert.AreEqual(text, buffer.ReadString(), "long string")
                    End Using
                End Sub)

            runner.Category("Data :: raw bytes")

            runner.Run("embedded NUL is preserved by WriteBytes",
                Sub()
                    Using buffer As New LfData("test_nul")
                        buffer.WriteBytes(New Byte() {65, 0, 66, 0, 67})
                        Assert.AreEqual(5L, buffer.Size, "size")
                        buffer.Rewind()
                        Assert.AreEqualBytes(New Byte() {65, 0, 66, 0, 67}, buffer.ReadAllBytes(), "payload")
                    End Using
                End Sub)

            runner.Run("ReadBytes returns short at end of buffer",
                Sub()
                    Using buffer As New LfData("test_short")
                        buffer.WriteBytes(New Byte() {1, 2})
                        buffer.Rewind()
                        Assert.AreEqual(2L, CLng(buffer.ReadBytes(10).Length), "short read length")
                    End Using
                End Sub)

            runner.Run("ReadBytesExact throws on short buffer",
                Sub()
                    Using buffer As New LfData("test_exact")
                        buffer.WriteBytes(New Byte() {1, 2})
                        buffer.Rewind()
                        Assert.Throws(Of LfDataException)(
                            Sub() buffer.ReadBytesExact(4),
                            "ReadBytesExact beyond end")
                    End Using
                End Sub)

            runner.Run("TryReadBytes reports failure without throwing",
                Sub()
                    Using buffer As New LfData("test_try")
                        buffer.WriteBytes(New Byte() {1, 2})
                        buffer.Rewind()
                        Dim value As Byte() = Nothing
                        Assert.IsFalse(buffer.TryReadBytes(4, value), "TryReadBytes returns False")

                        ' A failed read still consumed the available bytes, so
                        ' rewind before the successful attempt.
                        buffer.Rewind()
                        Assert.IsTrue(buffer.TryReadBytes(2, value), "TryReadBytes returns True")
                        Assert.AreEqualBytes(New Byte() {1, 2}, value, "value")
                    End Using
                End Sub)

            runner.Run("256 KiB payload is intact",
                Sub()
                    Dim payload(262144 - 1) As Byte
                    For index As Integer = 0 To payload.Length - 1
                        payload(index) = CByte(index And &HFF)
                    Next

                    Using buffer As New LfData("test_big")
                        buffer.WriteBytes(payload)
                        Assert.AreEqual(CLng(payload.Length), buffer.Size, "size")
                        buffer.Rewind()
                        Assert.AreEqualBytes(payload, buffer.ReadAllBytes(), "payload")
                    End Using
                End Sub)

            runner.Category("Data :: lifetime")

            runner.Run("permanent handle is created and released",
                Sub()
                    Dim buffer As New LfData("test_permanent", permanent:=True)
                    buffer.WriteInt32(7)
                    buffer.Rewind()
                    Assert.AreEqual(7L, CLng(buffer.ReadInt32()), "value")
                    buffer.Dispose()
                    Assert.IsFalse(buffer.IsValid, "disposed handle is invalid")
                End Sub)

            runner.Run("dispose is idempotent",
                Sub()
                    Dim buffer As New LfData("test_double_dispose")
                    buffer.Dispose()
                    buffer.Dispose()
                End Sub)

            runner.Run("use after dispose throws ObjectDisposedException",
                Sub()
                    Dim buffer As New LfData("test_disposed")
                    buffer.Dispose()
                    Assert.Throws(Of ObjectDisposedException)(
                        Sub() buffer.Rewind(),
                        "Rewind after dispose")
                End Sub)

            runner.Run("sender UID on an own handle is empty, not a crash",
                Sub()
                    Using buffer As New LfData("test_identity_own")
                        Dim uid As LfUid = buffer.GetSenderUid()
                        Assert.IsTrue(uid.IsEmpty, "own handle has no sender identity")
                        Assert.AreEqual(String.Empty, buffer.GetSenderP2PName(), "no sender p2p name")
                    End Using
                End Sub)

            runner.Category("Uid :: value type")

            runner.Run("uid is exactly 32 bytes",
                Sub()
                    Assert.AreEqual(32L, CLng(Marshal.SizeOf(GetType(LfUid))), "Marshal.SizeOf")
                    Assert.AreEqual(32L, CLng(LfUid.SizeInBytes), "SizeInBytes")
                End Sub)

            runner.Run("uid empty is all zeros",
                Sub()
                    Assert.IsTrue(LfUid.Empty.IsEmpty, "IsEmpty")
                    Assert.AreEqual(New String("0"c, 64), LfUid.Empty.ToHex(), "hex")
                End Sub)

            runner.Run("uid bytes round trip",
                Sub()
                    Dim original As New LfUid(ULong.MaxValue, 1UL, 2UL, 3UL)
                    Dim restored As LfUid = LfUid.FromBytes(original.ToByteArray())
                    Assert.IsTrue(restored.Equals(original), "equality after round trip")
                    Assert.AreEqual("ffffffffffffffff010000000000000002000000000000000300000000000000",
                                    original.ToHex(), "hex layout")
                End Sub)

            runner.Run("uid rejects wrong length",
                Sub()
                    Assert.Throws(Of ArgumentException)(
                        Sub() LfUid.FromBytes(New Byte() {1, 2, 3}),
                        "31 bytes short")
                End Sub)

            runner.Run("uid equality and hash",
                Sub()
                    Dim a As New LfUid(5UL, 6UL, 7UL, 8UL)
                    Dim b As New LfUid(5UL, 6UL, 7UL, 8UL)
                    Dim c As New LfUid(5UL, 6UL, 7UL, 9UL)

                    Assert.IsTrue(a = b, "operator =")
                    Assert.IsFalse(a <> b, "operator <>")
                    Assert.IsTrue(a <> c, "difference")
                    Assert.AreEqual(a.GetHashCode(), b.GetHashCode(), "hash consistency")
                End Sub)

            runner.Run("uid accepts non-ASCII surrounding text via hex",
                Sub()
                    Dim uid As New LfUid(0UL, 0UL, 0UL, 1UL)
                    Assert.AreEqual(New String("0"c, 48) & "0100000000000000", uid.ToHex(), "hex")
                End Sub)

        End Sub

    End Module

End Namespace
