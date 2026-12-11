package com.example.family_planner

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.CalendarContract
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val CALENDAR_CHANNEL = "family_planner/native_calendar"
    private val SPEECH_CHANNEL = "family_planner/native_speech"
    private val PERMISSION_REQUEST_CODE = 1001

    private var speechChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingStartSpeech = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. KALENDER-KANAL (unverändert)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getEvents") {
                val startMillis = call.argument<Long>("startMillis") ?: 0L
                val endMillis = call.argument<Long>("endMillis") ?: 0L
                result.success(readSystemCalendars(startMillis, endMillis))
            } else {
                result.notImplemented()
            }
        }

        // 2. MIKROFON / SPRACHERKENNUNG-KANAL
        speechChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SPEECH_CHANNEL)
        speechChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                        pendingStartSpeech = true
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST_CODE)
                        result.success(mapOf("status" to "permission_requested"))
                    } else {
                        startNativeSpeechRecognizer()
                        result.success(mapOf("status" to "started"))
                    }
                }
                "stopListening" -> {
                    stopNativeSpeechRecognizer()
                    result.success(mapOf("status" to "stopped"))
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST_CODE) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                if (pendingStartSpeech) {
                    pendingStartSpeech = false
                    startNativeSpeechRecognizer()
                }
            } else {
                pendingStartSpeech = false
                speechChannel?.invokeMethod("onSpeechError", "Mikrofon-Berechtigung wurde abgelehnt.")
            }
        }
    }

    private fun startNativeSpeechRecognizer() {
        runOnUiThread {
            try {
                if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                    speechChannel?.invokeMethod("onSpeechError", "Spracherkennung ist auf diesem Gerät nicht verfügbar (Google-App prüfen).")
                    return@runOnUiThread
                }

                speechRecognizer?.destroy()
                speechRecognizer = SpeechRecognizer.createSpeechRecognizer(this)
                speechRecognizer?.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        speechChannel?.invokeMethod("onSpeechStatus", "listening")
                    }
                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(rmsdB: Float) {}
                    override fun onBufferReceived(buffer: ByteArray?) {}
                    override fun onEndOfSpeech() {
                        speechChannel?.invokeMethod("onSpeechStatus", "processing")
                    }
                    override fun onError(error: Int) {
                        val msg = when (error) {
                            SpeechRecognizer.ERROR_AUDIO -> "Audio-Aufnahmefehler"
                            SpeechRecognizer.ERROR_CLIENT -> "Client-Fehler"
                            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Mikrofon-Berechtigung fehlt (AndroidManifest prüfen)"
                            SpeechRecognizer.ERROR_NETWORK -> "Netzwerkfehler bei Spracherkennung"
                            SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Netzwerk-Zeitüberschreitung"
                            SpeechRecognizer.ERROR_NO_MATCH -> "Nichts verstanden – bitte nochmal sprechen"
                            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Spracherkennung beschäftigt"
                            SpeechRecognizer.ERROR_SERVER -> "Serverfehler"
                            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Keine Sprache erkannt"
                            else -> "Sprachfehler ($error)"
                        }
                        speechChannel?.invokeMethod("onSpeechError", msg)
                    }
                    override fun onResults(results: Bundle?) {
                        val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val text = matches?.firstOrNull() ?: ""
                        speechChannel?.invokeMethod("onSpeechResult", text)
                    }
                    override fun onPartialResults(partialResults: Bundle?) {
                        val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val text = matches?.firstOrNull() ?: ""
                        if (text.isNotEmpty()) {
                            speechChannel?.invokeMethod("onSpeechPartial", text)
                        }
                    }
                    override fun onEvent(eventType: Int, params: Bundle?) {}
                })

                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, "de-DE")
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                }
                speechChannel?.invokeMethod("onSpeechStatus", "listening")
                speechRecognizer?.startListening(intent)
            } catch (e: Exception) {
                speechChannel?.invokeMethod("onSpeechError", "Startfehler: ${e.message}")
            }
        }
    }

    private fun stopNativeSpeechRecognizer() {
        runOnUiThread {
            try {
                speechRecognizer?.stopListening()
            } catch (_: Exception) {}
        }
    }

    private fun readSystemCalendars(startMillis: Long, endMillis: Long): Map<String, Any> {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
            return mapOf("error" to "Kalender-Berechtigung fehlt")
        }

        val calNames = mutableMapOf<Long, String>()
        val calCursor = contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.CALENDAR_DISPLAY_NAME),
            null, null, null
        )
        calCursor?.use {
            while (it.moveToNext()) {
                calNames[it.getLong(0)] = it.getString(1) ?: "Kalender"
            }
        }

        val events = mutableListOf<Map<String, Any>>()
        val uriBuilder = CalendarContract.Instances.CONTENT_URI.buildUpon()
        android.content.ContentUris.appendId(uriBuilder, startMillis)
        android.content.ContentUris.appendId(uriBuilder, endMillis)

        val evCursor = contentResolver.query(
            uriBuilder.build(),
            arrayOf(
                CalendarContract.Instances.TITLE,
                CalendarContract.Instances.BEGIN,
                CalendarContract.Instances.END,
                CalendarContract.Instances.ALL_DAY,
                CalendarContract.Instances.CALENDAR_ID
            ),
            null, null, "${CalendarContract.Instances.BEGIN} ASC"
        )
        evCursor?.use {
            while (it.moveToNext()) {
                val calId = it.getLong(4)
                events.add(
                    mapOf(
                        "title" to (it.getString(0) ?: "Ohne Titel"),
                        "begin" to it.getLong(1),
                        "end" to it.getLong(2),
                        "allDay" to (it.getInt(3) == 1),
                        "calendarName" to (calNames[calId] ?: "Kalender")
                    )
                )
            }
        }

        return mapOf(
            "calendarsCount" to calNames.size,
            "events" to events
        )
    }

    override fun onDestroy() {
        speechRecognizer?.destroy()
        super.onDestroy()
    }
}

