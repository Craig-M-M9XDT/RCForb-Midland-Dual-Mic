package com.rcforb.android.services

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rcforb.android.audio.AudioBridge
import com.rcforb.android.audio.CodecType
import com.rcforb.android.models.*
import com.rcforb.android.networking.TCPClientV7
import com.rcforb.android.networking.UDPClient
import com.rcforb.android.protocol.CommandParser
import com.rcforb.android.protocol.md5
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class ConnectionManagerViewModel : ViewModel() {
    override fun onCleared() {
        super.onCleared()
        disconnect()
    }

    private val _connectionState = MutableStateFlow(ConnectionState.DISCONNECTED)
    val connectionState: StateFlow<ConnectionState> = _connectionState

    private val _errorMessage = MutableStateFlow<String?>(null)
    val errorMessage: StateFlow<String?> = _errorMessage

    private val _stations = MutableStateFlow<List<RemoteStation>>(emptyList())
    val stations: StateFlow<List<RemoteStation>> = _stations

    private val _radioStateData = MutableStateFlow<RadioStateData?>(null)
    val radioStateData: StateFlow<RadioStateData?> = _radioStateData

    private val _serverInfoData = MutableStateFlow<ServerInfoData?>(null)
    val serverInfoData: StateFlow<ServerInfoData?> = _serverInfoData

    private val _chatMessages = MutableStateFlow<List<ChatMessage>>(emptyList())
    val chatMessages: StateFlow<List<ChatMessage>> = _chatMessages

    private val _rotatorStateData = MutableStateFlow<RotatorStateData?>(null)
    val rotatorStateData: StateFlow<RotatorStateData?> = _rotatorStateData

    private val _ampStateData = MutableStateFlow<AmpStateData?>(null)
    val ampStateData: StateFlow<AmpStateData?> = _ampStateData

    private val _switchStateData = MutableStateFlow<SwitchStateData?>(null)
    val switchStateData: StateFlow<SwitchStateData?> = _switchStateData

    private val _sliderOverrides = MutableStateFlow<Map<String, Double>>(emptyMap())
    val sliderOverrides: StateFlow<Map<String, Double>> = _sliderOverrides

    private val _connectedStationName = MutableStateFlow("")
    val connectedStationName: StateFlow<String> = _connectedStationName

    private val _connectedStation = MutableStateFlow<RemoteStation?>(null)
    val connectedStation: StateFlow<RemoteStation?> = _connectedStation

    private var udpClient: UDPClient? = null
    private var tcpClient: TCPClientV7? = null
    private var username = ""
    private var passwordMD5 = ""

    private val radioState = RadioState()
    private val serverInfo = ServerInfoState()
    private val rotatorState = RotatorStateModel()
    private val ampState = AmpStateModel()
    private val switchState = SwitchStateModel()
    val audioBridge = AudioBridge().apply {
        onTxAudioFailure = {
            sendPTT(false)
            _errorMessage.value = "TX audio route lost — transmission stopped"
        }
    }

    private var commandCount = 0
    private val _pttRequested = MutableStateFlow(false)
    val pttRequested: StateFlow<Boolean> = _pttRequested
    private var pttSendJob: Job? = null
    private var requestedTxButton: String? = null

    // MARK: - Authentication

    fun authenticate(user: String, password: String, onResult: (AuthResult) -> Unit) {
        username = user
        passwordMD5 = md5(password)
        _connectionState.value = ConnectionState.AUTHENTICATING

        viewModelScope.launch {
            val result = AuthService.authenticate(user, password)
            if (!result.success) {
                _connectionState.value = ConnectionState.FAILED
            } else {
                _connectionState.value = ConnectionState.AUTHENTICATED
            }
            onResult(result)
        }
    }

    // MARK: - Lobby

    suspend fun refreshLobby(): List<RemoteStation> {
        val fetched = LobbyService.fetchStations()
        val sorted = fetched
            .filter { it.online }
            .sortedBy { it.serverName.lowercase() }
        _stations.value = sorted
        return sorted
    }

    // MARK: - Connect to Station

    fun connectToStation(station: RemoteStation) {
        viewModelScope.launch {
            _connectionState.value = ConnectionState.CONNECTING
            _connectedStationName.value = station.serverName
            _connectedStation.value = station
            commandCount = 0

            val host = station.host
            val port = station.port

            Log.i("Connection", "Trying V10 UDP to $host:$port...")
            val udpOk = tryV10(host, port)

            if (udpOk) {
                Log.i("Connection", "V10 UDP connected!")
                audioBridge.start(CodecType.OPUS)
                audioBridge.onEncodedAudio = { data -> udpClient?.sendAudio(data) }
            } else {
                Log.i("Connection", "V10 failed, trying V7 TCP...")
                val tcpOk = tryV7(host, port, station.voipPort)
                if (!tcpOk) {
                    _connectionState.value = ConnectionState.AUTHENTICATED
                    _errorMessage.value = "Could not connect to ${station.serverName}"
                    return@launch
                }
                Log.i("Connection", "V7 TCP connected!")
                audioBridge.start(CodecType.SPEEX)
                audioBridge.onEncodedAudio = { data -> tcpClient?.sendAudio(data) }
            }

            // Match C# client connection sequence exactly:
            // 1. "get id" (C# sends this immediately after connect)
            // 2. login command on cmd socket
            // 3. session login on audio socket (C# does this inside SendCommandString)
            // 4. set protocol and request state
            sendCommand("get id")
            sendCommand(CommandParser.loginCmd(username, passwordMD5))
            withContext(Dispatchers.IO) {
                tcpClient?.sendSessionLogin(username, passwordMD5)
            }
            sendCommand(CommandParser.setProtocolRCS())
            sendCommand(CommandParser.requestRadioState())

            _connectionState.value = ConnectionState.CONNECTED

            launch {
                if (!station.serverId.startsWith("private:")) AuthService.trackOnline(username, passwordMD5, station.serverId)
            }

        }
    }

    private suspend fun tryV10(host: String, port: Int): Boolean {
        val udp = UDPClient()
        udp.onAudio = { data -> audioBridge.pushRXAudio(data) }
        udp.onCommand = { text ->
            viewModelScope.launch(Dispatchers.Main) { dispatchCommand(text) }
        }
        udp.onControl = { byte ->
            viewModelScope.launch(Dispatchers.Main) { handleControlByte(byte) }
        }
        udp.onDisconnected = {
            viewModelScope.launch(Dispatchers.Main) {
                if (udpClient === udp) { _pttRequested.value = false; audioBridge.stopTX(); _connectionState.value = ConnectionState.DISCONNECTED }
            }
        }

        val connected = udp.connect(host, port)
        if (!connected) return false

        val flowing = udp.waitForDataFlow(3000)
        if (!flowing) {
            udp.disconnect()
            return false
        }

        udpClient = udp
        tcpClient = null
        return true
    }

    private suspend fun tryV7(host: String, port: Int, voipPort: Int): Boolean {
        val tcp = TCPClientV7(if (voipPort > 0) voipPort else 4524)
        tcp.onAudio = { data -> audioBridge.pushRXAudio(data) }
        tcp.onCommand = { text ->
            viewModelScope.launch(Dispatchers.Main) { dispatchCommand(text) }
        }
        tcp.onControl = { byte ->
            viewModelScope.launch(Dispatchers.Main) { handleControlByte(byte) }
        }
        tcp.onDisconnected = {
            viewModelScope.launch(Dispatchers.Main) {
                if (tcpClient === tcp) { _pttRequested.value = false; audioBridge.stopTX(); _connectionState.value = ConnectionState.DISCONNECTED }
            }
        }

        val connected = tcp.connect(host, port)
        if (!connected) return false

        val flowing = tcp.waitForDataFlow(5000)
        if (!flowing) {
            tcp.disconnect()
            return false
        }

        tcpClient = tcp
        udpClient = null
        return true
    }

    // MARK: - Disconnect

    fun disconnect() {
        if (_pttRequested.value) sendPTT(false)
        val pendingPtt = pttSendJob
        _pttRequested.value = false
        audioBridge.stop()
        val udp = udpClient; val tcp = tcpClient
        udpClient = null; tcpClient = null
        viewModelScope.launch(Dispatchers.IO) {
            pendingPtt?.join()
            udp?.disconnect(); tcp?.disconnect()
        }
        radioState.reset(); serverInfo.reset()
        rotatorState.reset(); ampState.reset(); switchState.reset()
        _radioStateData.value = null; _serverInfoData.value = null
        _rotatorStateData.value = null; _ampStateData.value = null; _switchStateData.value = null
        _chatMessages.value = emptyList()
        _connectedStationName.value = ""
        _connectedStation.value = null
        _connectionState.value = ConnectionState.AUTHENTICATED
    }

    fun logout() {
        disconnect()
        username = ""; passwordMD5 = ""
        _connectionState.value = ConnectionState.DISCONNECTED
    }

    // MARK: - Send Commands

    fun sendCommand(command: String) {
        if (command.contains("frequency")) {
            Log.d("SendCommand", command)
        }
        viewModelScope.launch(Dispatchers.IO) {
            tcpClient?.sendCommandString(command)
            udpClient?.sendCommandString(command)
        }
    }

    private fun getTXButton(): String? {
        val buttons = _radioStateData.value?.buttons ?: return null
        if ("TX" in buttons) return "TX"
        if ("TXd" in buttons) return "TXd"
        return null
    }

    // Shared by touchscreen and explicitly learned hardware buttons. Keep wire edges ordered.
    fun sendPTT(on: Boolean): Boolean {
        if (on && (_connectionState.value != ConnectionState.CONNECTED ||
                (tcpClient == null && udpClient == null))) return false
        val txButton = if (on) getTXButton() else requestedTxButton
        val tcp = tcpClient
        val udp = udpClient
        // V7 requires the command socket's TX button for both edges.
        if (on && tcp != null && txButton == null) return false
        if (_pttRequested.value == on) return false
        if (on && !audioBridge.startTX()) {
            _errorMessage.value = "Microphone unavailable — TX blocked"
            return false
        }
        _pttRequested.value = on
        requestedTxButton = if (on) txButton else null
        val previous = pttSendJob
        pttSendJob = viewModelScope.launch(Dispatchers.IO) {
            previous?.join()
            txButton?.let {
                val command = CommandParser.setButton(it, if (on) "1" else "0")
                tcp?.sendCommandString(command)
                udp?.sendCommandString(command)
            }
            tcp?.sendPTT(on)
            udp?.sendPTT(on)
        }
        if (!on) audioBridge.stopTX()
        return true
    }

    fun clearError() {
        _errorMessage.value = null
    }

    fun clearSliderOverrides() {
        _sliderOverrides.value = emptyMap()
    }

    fun setSliderOverride(name: String, value: Double) {
        _sliderOverrides.value = _sliderOverrides.value + (name to value)
    }

    // MARK: - Command Dispatch

    private fun dispatchCommand(command: String) {
        commandCount++
        if (commandCount <= 30 || command.contains("button::TX")) {
            val preview = command.take(120)
            Log.d("Dispatch", "#$commandCount: $preview")
        }

        val radioCommand = translateV7Command(command)

        if (radioCommand != null) {
            val changed = radioState.processCommand(radioCommand)
            if (changed) _radioStateData.value = radioState.toData()
        } else if (command.startsWith("radio::") || command.startsWith("chat::")) {
            val changed = radioState.processCommand(command)
            if (changed) _radioStateData.value = radioState.toData()
        }

        if (command.startsWith("post::") || command.startsWith("chat::") ||
            command.startsWith("mem::") || command.startsWith("log::")) {
            if (command.startsWith("chat::")) {
                Log.d("Chat", "Received: ${command.take(100)}")
            }
            val chatMsg = serverInfo.processCommand(command)
            _serverInfoData.value = serverInfo.toData()
            if (chatMsg != null) {
                val msgs = _chatMessages.value.toMutableList()
                msgs.add(chatMsg)
                if (msgs.size > 200) msgs.removeAt(0)
                _chatMessages.value = msgs
            }
        }

        if (command.startsWith("rotator::")) {
            rotatorState.processCommand(command)
            _rotatorStateData.value = rotatorState.toData()
        }
        if (command.startsWith("amp::")) {
            ampState.processCommand(command)
            _ampStateData.value = ampState.toData()
        }
        if (command.startsWith("switch::")) {
            switchState.processCommand(command)
            _switchStateData.value = switchState.toData()
        }
    }

    private fun translateV7Command(command: String): String? {
        if (!command.startsWith("post::")) return null
        return command.replace("post::", "radio::")
    }

    private fun handleControlByte(byte: Byte) {
        when (byte) {
            com.rcforb.android.protocol.ControlByte.PTT -> {
                if (!_pttRequested.value || _connectionState.value != ConnectionState.CONNECTED) return
                Log.i("Connection", "Server granted PTT — starting TX audio")
                val data = radioState.toData().copy(txEnabled = true)
                _radioStateData.value = data
                audioBridge.startTX()
            }
            com.rcforb.android.protocol.ControlByte.PTT_OFF -> {
                Log.i("Connection", "Server revoked PTT — stopping TX audio")
                val data = radioState.toData().copy(txEnabled = false)
                _radioStateData.value = data
                audioBridge.stopTX()
            }
        }
    }
}
