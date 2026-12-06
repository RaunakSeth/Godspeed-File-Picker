package com.example.manas3dmodelapp

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val handler = Handler(Looper.getMainLooper())
    private val activeConversions = mutableSetOf<BlendRequest>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "godspeed/blender_worker")
            .setMethodCallHandler { call, result ->
                if (call.method != "convert") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val input = call.argument<String>("input")
                val output = call.argument<String>("output")
                if (input == null || output == null) {
                    result.error("BAD_INPUT", "Missing conversion path", null)
                    return@setMethodCallHandler
                }
                val request = BlendRequest(input, output, result)
                activeConversions.add(request)
                request.start()
            }
    }

    private inner class BlendRequest(
        private val input: String,
        private val output: String,
        private val result: MethodChannel.Result
    ) : ServiceConnection {
        private var finished = false
        private var bound = false
        private val timeout = Runnable { fail("TIMEOUT", "Blender conversion timed out") }
        private val responses = Messenger(Handler(Looper.getMainLooper()) { message ->
            when (message.what) {
                2 -> finish(null, null)
                3 -> fail("BLEND_IMPORT_FAILED", message.data.getString("error") ?: "Import failed")
                else -> return@Handler false
            }
            true
        })

        fun start() {
            try {
                bound = bindService(Intent(this@MainActivity, BlenderWorkerService::class.java),
                    this, Context.BIND_AUTO_CREATE)
                if (bound) handler.postDelayed(timeout, 120_000)
                else fail("WORKER_UNAVAILABLE", "Cannot start Blender import worker")
            } catch (_: Exception) {
                fail("WORKER_UNAVAILABLE", "Cannot start Blender import worker")
            }
        }

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (finished) return
            try {
                val request = Message.obtain(null, 1).apply {
                    data = Bundle().apply {
                        putString("input", this@BlendRequest.input)
                        putString("output", this@BlendRequest.output)
                    }
                    replyTo = responses
                }
                Messenger(binder).send(request)
            } catch (_: Exception) {
                fail("WORKER_CRASH", "Blender import worker disconnected")
            }
        }

        override fun onServiceDisconnected(name: ComponentName) {
            fail("WORKER_CRASH", "Blender import worker crashed")
        }
        override fun onBindingDied(name: ComponentName) {
            fail("WORKER_CRASH", "Blender import worker crashed")
        }
        override fun onNullBinding(name: ComponentName) {
            fail("WORKER_UNAVAILABLE", "Blender import worker refused connection")
        }

        fun fail(code: String, message: String) = finish(code, message)
        private fun finish(code: String?, message: String?) {
            if (finished) return
            finished = true
            handler.removeCallbacks(timeout)
            if (bound) {
                try { unbindService(this) } catch (_: IllegalArgumentException) {}
                bound = false
            }
            activeConversions.remove(this)
            if (code == null) result.success(output) else result.error(code, message, null)
        }
    }

    override fun onDestroy() {
        activeConversions.toList().forEach { it.fail("CANCELLED", "Activity closed") }
        super.onDestroy()
    }
}
