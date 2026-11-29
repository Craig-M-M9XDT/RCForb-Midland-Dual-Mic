package com.rcforb.android

import android.os.Bundle
import android.Manifest
import android.content.pm.PackageManager
import android.view.KeyEvent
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
        enableEdgeToEdge()
        setContent {
            RCForbTheme {
                val viewModel: ConnectionManagerViewModel = viewModel()
                vm = viewModel
                RCForbApp(viewModel, hardwarePtt)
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
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (::hardwarePtt.isInitialized) hardwarePtt.setForeground(hasFocus && resumed)
    }

    override fun onPause() {
        resumed = false
        hardwarePtt.setForeground(false)
        super.onPause()
    }

    override fun onDestroy() {
        hardwarePtt.close()
        super.onDestroy()
        if (isFinishing) {
            vm?.disconnect()
        }
    }
}

@Composable
fun RCForbApp(vm: ConnectionManagerViewModel, hardwarePtt: HardwarePttController) {
    val connectionState by vm.connectionState.collectAsState()
    val errorMessage by vm.errorMessage.collectAsState()
    LaunchedEffect(connectionState) {
        if (connectionState != ConnectionState.CONNECTED) hardwarePtt.release()
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(AppColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
    ) {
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
                TextButton(onClick = { hardwarePtt.learn() }) { Text("Map PTT") }
                TextButton(onClick = { hardwarePtt.clear() }) { Text("Clear") }
            }
        }
        when (connectionState) {
            ConnectionState.DISCONNECTED, ConnectionState.FAILED -> LoginScreen(vm)
            ConnectionState.AUTHENTICATING -> LoadingView("Authenticating...")
            ConnectionState.AUTHENTICATED -> LobbyScreen(vm)
            ConnectionState.CONNECTING -> LoadingView("Connecting to station...")
            ConnectionState.CONNECTED -> RadioScreen(vm)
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
