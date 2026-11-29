package com.rcforb.android.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

enum class RadioSkin(val label: String,val bg: Long,val panel: Long,val secondary: Long,val line: Long,val text: Long,val muted: Long,val accent: Long,val light: Boolean=false) {
    COMPANION("Flex Companion",0xFF0F0F1A,0xFF1A2A3A,0xFF203040,0xFF304050,0xFFC8D8E8,0xFF8EA8C0,0xFF00B4D8),
    DARK("Dark",0xFF101114,0xFF202226,0xFF30343A,0xFF454A52,0xFFF2F4F8,0xFFB0B8C4,0xFF70B7FF),
    LIGHT("Light",0xFFF4F6F9,0xFFFFFFFF,0xFFE2E8F0,0xFFB9C7D5,0xFF182638,0xFF455B70,0xFF006B86,true),
    SCIFI("Sci-fi",0xFF07151B,0xFF122B34,0xFF1E3D48,0xFF375D67,0xFFD0F8F3,0xFF93C7C6,0xFF37E5C7),
    CYBERPUNK("Cyberpunk",0xFF170E23,0xFF2D173B,0xFF43224E,0xFF754267,0xFFFFE5F6,0xFFDAABD0,0xFFFF6BCB),
    CLASSIC("Classic olive",0xFF252520,0xFF373730,0xFF45453A,0xFF3D3D36,0xFFFCFCFA,0xFFB3B1A0,0xFFECEADE)
}

object AppColors {
    var skin by mutableStateOf(RadioSkin.COMPANION)
    var customAccent by mutableStateOf<Long?>(null)
    val Background get() = Color(skin.bg)
    val Card get() = Color(skin.panel)
    val Secondary get() = Color(skin.secondary)
    val SurfaceDark get() = Background
    val DarkPanel get() = Card
    val ChatBg get() = Card
    val Foreground get() = Color(skin.text)
    val MutedForeground get() = Color(skin.muted)
    val Cream get() = Foreground
    val CreamDark get() = Color(customAccent ?: skin.accent)
    val TextDark get() = if (CreamDark.luminance() > 0.179f) Color.Black else Color.White
    val Border get() = Color(skin.line)
    val InputBg get() = Secondary
    val PanelBorder get() = Border
    val MetalDarkBorder get() = Border
    val BtnBorder get() = Border
    val MetalLightBottom get() = CreamDark
    val MetalLightTop get() = CreamDark
    val MetalDarkTop get() = Secondary
    val MetalDarkBottom get() = Secondary
    val ChassisGradientFrom get() = Secondary
    val ChassisGradientTo get() = Secondary
    val PanelBgTop get() = Card
    val PanelBgBottom get() = Card
    val InputBgTop get() = InputBg
    val InputBgBottom get() = InputBg
    val LabelDim get() = MutedForeground
    val LabelMuted get() = MutedForeground
    val LabelSubtle get() = MutedForeground
    val LcdText = Color(0xFF3A0500)
    val LcdGlow = Color(0xFFAA6633)
    val LedGreen = Color(0xFF4DD87A)
    val LedRed = Color(0xFFFF4D4D)
    val Amber = Color(0xFFFFB84D)
    val StatusActive get() = CreamDark
    val ErrorBg = Color(0xCC6B2020.toInt())
    val ErrorText = Color(0xFFFCA5A5)
    val ErrorDismiss = Color(0xFFF87171)
    // Dp constants
    val dp2 = 2.dp
    val dp4 = 4.dp
    val dp6 = 6.dp
    val dp8 = 8.dp
    val dp12 = 12.dp
    val dp16 = 16.dp
    val dp24 = 24.dp
    val dp32 = 32.dp

    // Sp constants
    val sp9 = 9.sp
    val sp10 = 10.sp
    val sp11 = 11.sp
    val sp12 = 12.sp
    val sp13 = 13.sp
    val sp18 = 18.sp
    val sp24 = 24.sp
    val sp38 = 38.sp
}

fun hexColor(hex: String): Color {
    val clean = hex.removePrefix("#")
    return Color(android.graphics.Color.parseColor("#$clean"))
}
