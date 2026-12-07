' ============================================================================
' File: VisualBasic/src/LingoFuse.VB/LfOptions.vb
' ============================================================================
' LfOptions — strongly typed access to the native runtime options.
' ============================================================================
' LF_SetOption / LF_GetOption take strings, and an unknown name is silently
' ignored: a typo would therefore look like success. This class removes that
' failure mode by exposing one property per documented option, always with the
' canonical name and the canonical value format ("True"/"False" for booleans,
' invariant decimal digits for integers).
'
' Timing matters for three of them:
'
'   Overlap_Connection        before PrepareClient
'   Wait_Connection_ReadyOk   before PrepareDone
'   Wait_Connection_Timeout   before PrepareDone
'
' The rest take effect immediately.
' ============================================================================

Namespace LingoFuse

    ''' <summary>Typed wrapper over the LingoFuse runtime option table.</summary>
    Public NotInheritable Class LfOptions

        Private Const OptionOverlapConnection As String = "Overlap_Connection"
        Private Const OptionWaitReadyOk As String = "Wait_Connection_ReadyOk"
        Private Const OptionWaitTimeout As String = "Wait_Connection_Timeout"
        Private Const OptionPassword As String = "password"
        Private Const OptionIpcThreadCount As String = "IPC_Serv_ThreadCount"
        Private Const OptionIpcMaxQueueLength As String = "IPC_Serv_MaxQueueLength"
        Private Const OptionIpcMaxMsgSize As String = "IPC_Serv_MaxMsgSize"
        Private Const OptionShowThreadId As String = "ShowThreadID"
        Private Const OptionConsoleOutput As String = "ConsoleOutput"
        Private Const OptionQuiet As String = "Quiet"
        Private Const OptionDataIdleTimeout As String = "DataHandle_Idle_Timeout"
        Private Const OptionDataScanInterval As String = "DataHandle_Pool_Scan_Interval"
        Private Const OptionP2PName As String = "LF_P2P_name"
        Private Const OptionFixedSequencedTime As String = "Fixed_Sequenced_Time"
        Private Const OptionNotifyFlushThreshold As String = "No_Reponse_Cmd_NULL_Flush_Threshold"

        Private Sub New()
        End Sub

        ''' <summary>
        ''' Allows several clients to share one endpoint address. Enable it
        ''' before PrepareClient when several clients live in one process.
        ''' </summary>
        Public Shared Property OverlapConnection As Boolean
            Get
                Return ReadBoolean(OptionOverlapConnection)
            End Get
            Set(value As Boolean)
                WriteBoolean(OptionOverlapConnection, value)
            End Set
        End Property

        ''' <summary>
        ''' When True, PrepareDone blocks until the client is really online.
        ''' Recommended for tests; set it before PrepareDone.
        ''' </summary>
        Public Shared Property WaitConnectionReadyOk As Boolean
            Get
                Return ReadBoolean(OptionWaitReadyOk)
            End Get
            Set(value As Boolean)
                WriteBoolean(OptionWaitReadyOk, value)
            End Set
        End Property

        ''' <summary>
        ''' Handshake wait in milliseconds. Set it before PrepareDone.
        ''' </summary>
        Public Shared Property WaitConnectionTimeout As Integer
            Get
                Return ReadInteger(OptionWaitTimeout)
            End Get
            Set(value As Integer)
                WriteInteger(OptionWaitTimeout, value)
            End Set
        End Property

        ''' <summary>
        ''' Mesh password. Different passwords form isolated meshes. The default
        ''' value is public knowledge, so a production deployment must change it;
        ''' reading it back returns a masked value.
        ''' </summary>
        Public Shared Property Password As String
            Get
                Return LfFramework.GetOption(OptionPassword)
            End Get
            Set(value As String)
                LfFramework.SetOption(OptionPassword, value)
            End Set
        End Property

        ''' <summary>IPC server worker thread count. Set before the IPC service starts.</summary>
        Public Shared Property IpcThreadCount As Integer
            Get
                Return ReadInteger(OptionIpcThreadCount)
            End Get
            Set(value As Integer)
                WriteInteger(OptionIpcThreadCount, value)
            End Set
        End Property

        ''' <summary>IPC server pending queue length. Set before the IPC service starts.</summary>
        Public Shared Property IpcMaxQueueLength As Integer
            Get
                Return ReadInteger(OptionIpcMaxQueueLength)
            End Get
            Set(value As Integer)
                WriteInteger(OptionIpcMaxQueueLength, value)
            End Set
        End Property

        ''' <summary>IPC server maximum message size. Set before the IPC service starts.</summary>
        Public Shared Property IpcMaxMsgSize As Integer
            Get
                Return ReadInteger(OptionIpcMaxMsgSize)
            End Get
            Set(value As Integer)
                WriteInteger(OptionIpcMaxMsgSize, value)
            End Set
        End Property

        ''' <summary>Includes the thread id in native status lines.</summary>
        Public Shared Property ShowThreadId As Boolean
            Get
                Return ReadBoolean(OptionShowThreadId)
            End Get
            Set(value As Boolean)
                WriteBoolean(OptionShowThreadId, value)
            End Set
        End Property

        ''' <summary>Echoes native status lines to the console.</summary>
        Public Shared Property ConsoleOutput As Boolean
            Get
                Return ReadBoolean(OptionConsoleOutput)
            End Get
            Set(value As Boolean)
                WriteBoolean(OptionConsoleOutput, value)
            End Set
        End Property

        ''' <summary>
        ''' Suppresses the C4 quiet-mode banner and most native chatter. On by
        ''' default after the library loads.
        ''' </summary>
        Public Shared Property Quiet As Boolean
            Get
                Return ReadBoolean(OptionQuiet)
            End Get
            Set(value As Boolean)
                WriteBoolean(OptionQuiet, value)
            End Set
        End Property

        ''' <summary>
        ''' Idle timeout in milliseconds after which an unused auto-recycled data
        ''' handle is reclaimed. Zero disables reclaiming.
        ''' </summary>
        Public Shared Property DataHandleIdleTimeout As Integer
            Get
                Return ReadInteger(OptionDataIdleTimeout)
            End Get
            Set(value As Integer)
                WriteInteger(OptionDataIdleTimeout, value)
            End Set
        End Property

        ''' <summary>Reclaim scan interval in milliseconds.</summary>
        Public Shared Property DataHandlePoolScanInterval As Integer
            Get
                Return ReadInteger(OptionDataScanInterval)
            End Get
            Set(value As Integer)
                WriteInteger(OptionDataScanInterval, value)
            End Set
        End Property

        ''' <summary>
        ''' P2P group this client belongs to. Peers reach the group by P2P name;
        ''' changes take effect on the next request.
        ''' </summary>
        Public Shared Property P2PName As String
            Get
                Return LfFramework.GetOption(OptionP2PName)
            End Get
            Set(value As String)
                LfFramework.SetOption(OptionP2PName, value)
            End Set
        End Property

        ''' <summary>
        ''' Sticky window in milliseconds for sequenced routing.
        ''' </summary>
        Public Shared Property FixedSequencedTime As Integer
            Get
                Return ReadInteger(OptionFixedSequencedTime)
            End Get
            Set(value As Integer)
                WriteInteger(OptionFixedSequencedTime, value)
            End Set
        End Property

        ''' <summary>
        ''' Number of one-way notifications after which a flush command is sent.
        ''' </summary>
        Public Shared Property NotifyFlushThreshold As Integer
            Get
                Return ReadInteger(OptionNotifyFlushThreshold)
            End Get
            Set(value As Integer)
                WriteInteger(OptionNotifyFlushThreshold, value)
            End Set
        End Property

        ' ====================================================================
        ' Conversion helpers
        ' ====================================================================

        Private Shared Function ReadBoolean(optionName As String) As Boolean
            Return String.Equals(LfFramework.GetOption(optionName), "True", StringComparison.OrdinalIgnoreCase)
        End Function

        Private Shared Sub WriteBoolean(optionName As String, value As Boolean)
            LfFramework.SetOption(optionName, If(value, "True", "False"))
        End Sub

        Private Shared Function ReadInteger(optionName As String) As Integer
            Dim raw As String = LfFramework.GetOption(optionName)
            Dim parsed As Integer
            If Integer.TryParse(raw, Globalization.NumberStyles.Integer, Globalization.CultureInfo.InvariantCulture, parsed) Then
                Return parsed
            End If
            Return 0
        End Function

        Private Shared Sub WriteInteger(optionName As String, value As Integer)
            LfFramework.SetOption(optionName, value.ToString(Globalization.CultureInfo.InvariantCulture))
        End Sub

    End Class

End Namespace
