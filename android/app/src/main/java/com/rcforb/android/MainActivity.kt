package com.rcforb.android

import android.os.Bundle
import android.content.pm.ActivityInfo
import android.media.AudioManager
import android.media.AudioDeviceInfo
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import com.rcforb.android.ui.theme.RadioSkin
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import android.os.Build
import androidx.activity.result.contract.ActivityResultContracts
import android.Manifest
import android.content.pm.PackageManager
import android.view.KeyEvent
import com.rcforb.android.audio.MidlandAudioRoute
import androidx.core.content.ContextCompat
import androidx.compose.material3.TextButton
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.fragment.app.FragmentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rcforb.android.models.ConnectionState
import com.rcforb.android.services.ConnectionManagerViewModel
import com.rcforb.android.ui.theme.RCForbTheme
import com.rcforb.android.ui.theme.AppColors
import com.rcforb.android.ui.theme.noRippleClickable
import com.rcforb.android.ui.login.LoginScreen
import com.rcforb.android.ui.lobby.LobbyScreen
import com.rcforb.android.ui.radio.RadioScreen

class MainActivity : FragmentActivity() {
    private var vm: ConnectionManagerViewModel? = null
    private lateinit var hardwarePtt: HardwarePttController
    private var resumed = false
    private lateinit var midland: MidlandPttController
    private lateinit var midlandAudio: MidlandAudioRoute
    private fun requiredPermissions(): Array<String> = if (Build.VERSION.SDK_INT >= 31)
        arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.RECORD_AUDIO)
        else arrayOf(Manifest.permission.RECORD_AUDIO)
    private val midlandPermissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { _ ->
        if (::midland.isInitialized && requiredPermissions().all {
                ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
            }) midland.connect()
        else if (::midland.isInitialized) midland.permissionDenied()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        hardwarePtt = HardwarePttController(this,
            start = {
                val model = vm
                if (model == null || model.connectionState.value != ConnectionState.CONNECTED ||
                    model.pttRequested.value || ContextCompat.checkSelfPermission(this,
                        Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) false
                else model.sendPTT(true)
            },
            stop = { vm?.sendPTT(false) })
        midlandAudio = MidlandAudioRoute(this,
            apply = { input, output, required -> vm?.audioBridge?.setMidlandRoute(input, output, required) },
            onLoss = { if (::midland.isInitialized) midland.disarm(); vm?.sendPTT(false) })
        midland = MidlandPttController(this,
            start = {
                val model = vm
                if (model == null || model.connectionState.value != ConnectionState.CONNECTED ||
                    !midlandAudio.ready || model.pttRequested.value || ContextCompat.checkSelfPermission(this,
                        Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) false
                else model.sendPTT(true)
            }, stop = { vm?.sendPTT(false) },
            onLink = { address, name -> midlandAudio.select(address, name) },
            onUnlink = { midlandAudio.close() })
        requestedOrientation = getSharedPreferences("layout", MODE_PRIVATE).getInt("orientation", ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED)
        val appearance = getSharedPreferences("appearance", MODE_PRIVATE)
        AppColors.skin = RadioSkin.values().firstOrNull { it.name == appearance.getString("skin","COMPANION") } ?: RadioSkin.COMPANION
        AppColors.customAccent = appearance.getLong("accent",0L).takeIf { it != 0L }
        enableEdgeToEdge()
        setContent {
            RCForbTheme {
                val viewModel: ConnectionManagerViewModel = viewModel()
                vm = viewModel
                RCForbApp(viewModel, hardwarePtt, midland, midlandAudio,
                    enablePtt = {
                        if (viewModel.connectionState.value == ConnectionState.CONNECTED &&
                            midlandAudio.ready && !viewModel.pttRequested.value &&
                            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                            midland.arm()
                    }) {
                    val missing = requiredPermissions().filter {
                        ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
                    }
                    if (missing.isNotEmpty()) midlandPermissions.launch(missing.toTypedArray())
                    else midland.connect()
                }
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (::hardwarePtt.isInitialized && hardwarePtt.handle(event, "key")) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (::hardwarePtt.isInitialized) hardwarePtt.setForeground(hasWindowFocus())
        if (::midland.isInitialized) midland.setForeground(hasWindowFocus())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (::hardwarePtt.isInitialized) hardwarePtt.setForeground(hasFocus && resumed)
        if (::midland.isInitialized) midland.setForeground(hasFocus && resumed)
    }

    override fun onPause() {
        resumed = false
        hardwarePtt.setForeground(false)
        midland.setForeground(false)
        vm?.sendPTT(false)
        midland.disconnect()
        super.onPause()
    }

    override fun onDestroy() {
        hardwarePtt.close()
        midland.disconnect()
        super.onDestroy()
        if (isFinishing) {
            vm?.disconnect()
        }
    }
}

@Composable
fun RCForbApp(vm: ConnectionManagerViewModel, hardwarePtt: HardwarePttController,
             midland: MidlandPttController, midlandAudio: MidlandAudioRoute,
             enablePtt: () -> Unit, connectMidland: () -> Unit) {
    val connectionState by vm.connectionState.collectAsState()
    val errorMessage by vm.errorMessage.collectAsState()
    LaunchedEffect(connectionState) {
        if (connectionState != ConnectionState.CONNECTED) {
            hardwarePtt.release()
            midland.disarm()
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(AppColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
    ) {
        DeviceOptions(vm, hardwarePtt, midland)
        // Error banner
        errorMessage?.let { error ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(AppColors.ErrorBg)
                    .padding(horizontal = AppColors.dp16, vertical = AppColors.dp8),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    text = error,
                    color = AppColors.ErrorText,
                    fontSize = AppColors.sp13
                )
                Text(
                    text = "Dismiss",
                    color = AppColors.ErrorDismiss,
                    fontSize = AppColors.sp13,
                    modifier = Modifier.noRippleClickable { vm.clearError() }
                )
            }
        }

        if (connectionState == ConnectionState.AUTHENTICATED || connectionState == ConnectionState.CONNECTED) {
            Row(Modifier.fillMaxWidth().padding(horizontal = AppColors.dp8),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Text(hardwarePtt.status, modifier = Modifier.weight(1f),
                    color = AppColors.Cream, fontSize = AppColors.sp13)
                TextButton(enabled = !midland.connected, onClick = { hardwarePtt.learn() }) { Text("Map PTT") }
                TextButton(onClick = { hardwarePtt.clear() }) { Text("Clear") }
            }
        }
        Column {
            Text(midlandAudio.status, modifier = Modifier.fillMaxWidth().padding(horizontal = AppColors.dp8),
                color = AppColors.Cream, fontSize = AppColors.sp13)
            Text(midland.status, modifier = Modifier.fillMaxWidth().padding(horizontal = AppColors.dp8),
                color = AppColors.Cream, fontSize = AppColors.sp13)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                TextButton(onClick = { if (midland.connected) midland.disconnect() else { hardwarePtt.clear(); vm.audioBridge.setWiredInput(null); connectMidland() } }) {
                    Text(if (midland.connected) "Disconnect mic" else "Connect Midland")
                }
                TextButton(onClick = { midland.toggleReverse() }) { Text(if (midland.reversed) "Reversed" else "Normal") }
                TextButton(enabled = midland.verified && midlandAudio.ready && connectionState == ConnectionState.CONNECTED,
                    onClick = { if (midland.armed) midland.disarm() else enablePtt() }) {
                    Text(if (midland.armed) "Disarm" else "Enable PTT")
                }
            }
        }
        when (connectionState) {
            ConnectionState.DISCONNECTED, ConnectionState.FAILED -> LoginScreen(vm)
            ConnectionState.AUTHENTICATING -> LoadingView("Authenticating...")
            ConnectionState.AUTHENTICATED -> LobbyScreen(vm)
            ConnectionState.CONNECTING -> LoadingView("Connecting to station...")
            ConnectionState.CONNECTED -> RadioScreen(vm, hardwareOwnsPtt = midland.connected)
        }
    }
}

@Composable
fun LoadingView(text: String) {
    Box(
        modifier = Modifier.fillMaxSize(),
        contentAlignment = androidx.compose.ui.Alignment.Center
    ) {
        Text(
            text = text,
            color = AppColors.Cream,
            fontSize = AppColors.sp18
        )
    }
}

@Composable
private fun DeviceOptions(vm: ConnectionManagerViewModel, hardware: HardwarePttController, midland: MidlandPttController) {
    val context = LocalContext.current
    val activity = context as? android.app.Activity
    val prefs = remember { context.getSharedPreferences("layout", android.content.Context.MODE_PRIVATE) }
    var menu by remember { mutableStateOf(false) }
    var wired by remember { mutableStateOf(false) }
    var orientation by remember { mutableIntStateOf(prefs.getInt("orientation", ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED)) }
    val manager = remember { context.getSystemService(AudioManager::class.java) }
    var ports by remember { mutableStateOf<List<AudioDeviceInfo>>(emptyList()) }
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Box {
            TextButton(onClick={menu=true}) { Text(when(orientation) { ActivityInfo.SCREEN_ORIENTATION_PORTRAIT -> "Portrait"; ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE -> "Landscape"; else -> "Auto rotate" }) }
            DropdownMenu(expanded=menu,onDismissRequest={menu=false}) {
                listOf("Auto" to ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED, "Portrait" to ActivityInfo.SCREEN_ORIENTATION_PORTRAIT,
                    "Landscape" to ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE).forEach { (label,value) ->
                    DropdownMenuItem(text={Text(label)},onClick={
                        vm.sendPTT(false); hardware.release(); midland.disarm()
                        orientation=value; prefs.edit().putInt("orientation",value).apply(); activity?.requestedOrientation=value; menu=false
                    })
                }
            }
        }
        Box {
            TextButton(enabled=!midland.connected,onClick={
                ports = manager?.getDevices(AudioManager.GET_DEVICES_INPUTS)?.filter {
                    it.type in listOf(AudioDeviceInfo.TYPE_WIRED_HEADSET,AudioDeviceInfo.TYPE_USB_HEADSET,AudioDeviceInfo.TYPE_USB_DEVICE,AudioDeviceInfo.TYPE_USB_ACCESSORY,AudioDeviceInfo.TYPE_BUILTIN_MIC)
                }.orEmpty()
                wired=true
            }) { Text("Mic input") }
            DropdownMenu(expanded=wired,onDismissRequest={wired=false}) {
                DropdownMenuItem(text={Text("System default")},onClick={vm.sendPTT(false);vm.audioBridge.setWiredInput(null);wired=false})
                ports.forEach { port ->
                    DropdownMenuItem(text={Text(port.productName.toString()+" ("+port.id+")")},onClick={vm.sendPTT(false);vm.audioBridge.setWiredInput(port);wired=false})
                }
            }
        }
        TextButton(enabled=!midland.connected,onClick={hardware.learnIntegrated()}) { Text("Learn wired PTT") }
        AppearanceMenu()
    }
}

@Composable
private fun AppearanceMenu() {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("appearance",android.content.Context.MODE_PRIVATE) }
    var expanded by remember { mutableStateOf(false) }
    var custom by remember { mutableStateOf(false) }
    var hex by remember { mutableStateOf("") }
    Box {
        TextButton(onClick={expanded=true}) { Text("Skin: "+AppColors.skin.label) }
        DropdownMenu(expanded=expanded,onDismissRequest={expanded=false}) {
            RadioSkin.values().forEach { skin ->
                DropdownMenuItem(text={Text(skin.label)},onClick={
                    AppColors.skin=skin; AppColors.customAccent=null
                    prefs.edit().putString("skin",skin.name).remove("accent").apply(); expanded=false
                })
            }
            DropdownMenuItem(text={Text("Custom accent")},onClick={expanded=false;custom=true})
        }
    }
    if (custom) {
        val parsed=hex.removePrefix("#").takeIf{it.length==6}?.toLongOrNull(16)
        AlertDialog(onDismissRequest={custom=false},title={Text("Custom accent")},text={
            OutlinedTextField(hex,{hex=it.take(7)},label={Text("RGB hex, e.g. 00B4D8")},singleLine=true)
        },confirmButton={TextButton(enabled=parsed!=null,onClick={
            parsed?.let { AppColors.customAccent=0xFF000000L or it; prefs.edit().putLong("accent",0xFF000000L or it).apply() };custom=false
        }){Text("Apply")}},dismissButton={TextButton(onClick={custom=false}){Text("Cancel")}})
    }
}
