package com.example.manas3dmodelapp

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import java.util.concurrent.Executors

internal object BlenderNative {
    init { System.loadLibrary("godspeed_blend") }
    external fun convert(input: ByteArray, output: ByteArray): String?
}

/** Runs in the conversion process so native faults are isolated from the viewer. */
class BlenderWorkerService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val incoming = Messenger(Handler(Looper.getMainLooper()) { request ->
        if (request.what != 1) return@Handler false
        val reply = request.replyTo ?: return@Handler true
        val input = request.data.getString("input") ?: return@Handler true
        val output = request.data.getString("output") ?: return@Handler true
        executor.execute {
            val watchdog = Runnable { Process.killProcess(Process.myPid()) }
            handler.postDelayed(watchdog, 115_000)
            val error = try {
                BlenderNative.convert(input.toByteArray(Charsets.UTF_8), output.toByteArray(Charsets.UTF_8))
            } catch (e: Throwable) {
                "Model conversion unavailable: ${e.javaClass.simpleName}"
            } finally {
                handler.removeCallbacks(watchdog)
            }
            val response = Message.obtain(null, if (error == null) 2 else 3)
            response.data = Bundle().apply {
                putString("output", output)
                putString("error", error)
            }
            try { reply.send(response) } catch (_: Exception) {}
        }
        true
    })
    override fun onBind(intent: Intent?): IBinder = incoming.binder
    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }
}
