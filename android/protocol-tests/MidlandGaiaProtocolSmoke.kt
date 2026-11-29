package com.rcforb.android

import java.io.ByteArrayInputStream

// Standalone JVM smoke test: compile with MidlandGaiaProtocol.kt, run main.
fun main() {
    fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }
    check(MidlandGaiaProtocol.subscribe().contentEquals(bytes(255,1,0,1,0,10,64,1,11)))
    val down = bytes(255,1,0,3,0,10,64,3,11,64,114)
    val up = bytes(255,1,0,3,0,10,64,3,11,64,115)
    val stream = ByteArrayInputStream(bytes(42,0,17) + down + up)
    fun event() = MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.readFrame(stream))!!
    check(MidlandGaiaProtocol.edge(event(), false) == MidlandGaiaProtocol.Edge.DOWN)
    check(MidlandGaiaProtocol.edge(event(), false) == MidlandGaiaProtocol.Edge.UP)
    check(MidlandGaiaProtocol.edge(112, true) == MidlandGaiaProtocol.Edge.DOWN)
    check(MidlandGaiaProtocol.edge(113, true) == MidlandGaiaProtocol.Edge.UP)
    check(MidlandGaiaProtocol.edge(112, false) == null)
    check(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.Frame(9,0x4003,bytes(11,64,114))) == null)
    check(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.Frame(10,0xC003,bytes(11,64,114))) == null)
    check(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.Frame(10,0x4003,bytes(11,64))) == null)
    println("GAIA protocol smoke test passed")
}
