package com.example.family_planner

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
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
    private val PERMISSION_REQUEST_CALENDAR = 1001
    private val PERMISSION_REQUEST_AUDIO = 1002

    private var pendingCalendarResult: MethodChannel.Result? = null
    private var pendingStartMillis: Long = 0L
    private var pendingEndMillis: Long = 0L

    private var speechRecognizer: SpeechRecognizer? = null
    private var speechChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Kalender-Kanal
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "getEvents") {
                    val startMillis = call.argument<Number>("startMillis")?.toLong() ?: 0L
                    val endMillis = call.argument<Number>("endMillis")?.toLong() ?: 0L

                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALENDAR)
                        != PackageManager.PERMISSION_GRANTED
                    ) {
                        pendingCalendarResult = result
                        pendingStartMillis = startMillis
                        pendingEndMillis = endMillis
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.READ_CALENDAR),
                            PERMISSION_REQUEST_CALENDAR
                        )
                    } else {
                        result.success(readEventsFromAndroid(startMillis, endMillis))
                    }
                } else {
                    result.notImplemented()
                }
            }

        // 2. Spracheingabe-Kanal
        speechChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SPEECH_CHANNEL)
        speechChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                        != PackageManager.PERMISSION_GRANTED
                    ) {
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            PERMISSION_REQUEST_AUDIO
                        )
                        result.success(mapOf("status" to "permission_requested"))
                    } else {
                        startNativeSpeechRecognition()
                        result.success(mapOf("status" to "listening"))
                    }
                }
                "stopListening" -> {
                    stopNativeSpeechRecognition()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startNativeSpeechRecognition() {
        runOnUiThread {
            try {
                if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                    speechChannel?.invokeMethod("onSpeechError", "Spracherkennung auf diesem Gerät nicht verfügbar.")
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
                            SpeechRecognizer.ERROR_NO_MATCH -> "Nichts verstanden – bitte nochmal versuchen."
                            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Keine Sprache erkannt."
                            SpeechRecognizer.ERROR_AUDIO -> "Mikrofon-Fehler."
                            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Mikrofon-Berechtigung fehlt."
                            else -> "Sprachfehler (Code $error)"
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
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "de-DE")
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                }
                speechRecognizer?.startListening(intent)
            } catch (e: Exception) {
                speechChannel?.invokeMethod("onSpeechError", "Startfehler: ${e.message}")
            }
        }
    }

    private fun stopNativeSpeechRecognition() {
        runOnUiThread {
            try {
                speechRecognizer?.stopListening()
            } catch (_: Exception) {}
        }
    }

    override fun onDestroy() {
        speechRecognizer?.destroy()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST_CALENDAR) {
            val res = pendingCalendarResult
            pendingCalendarResult = null
            if (res != null) {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    res.success(readEventsFromAndroid(pendingStartMillis, pendingEndMillis))
                } else {
                    res.success(mapOf("error" to "Kalender-Berechtigung abgelehnt", "events" to emptyList<Map<String, Any>>()))
                }
            }
        } else if (requestCode == PERMISSION_REQUEST_AUDIO) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startNativeSpeechRecognition()
            } else {
                speechChannel?.invokeMethod("onSpeechError", "Mikrofon-Berechtigung wurde abgelehnt.")
            }
        }
    }

    private fun readEventsFromAndroid(startMillis: Long, endMillis: Long): Map<String, Any> {
        val eventsList = mutableListOf<Map<String, Any>>()
        var calendarsCount = 0

        try {
            val calCursor: Cursor? = contentResolver.query(
                CalendarContract.Calendars.CONTENT_URI,
                arrayOf(CalendarContract.Calendars._ID),
                null,
                null,
                null
            )
            calCursor?.use { calendarsCount = it.count }

            val builder: Uri.Builder = CalendarContract.Instances.CONTENT_URI.buildUpon()
            android.content.ContentUris.appendId(builder, startMillis)
            android.content.ContentUris.appendId(builder, endMillis)

            val projection = arrayOf(
                CalendarContract.Instances.EVENT_ID,
                CalendarContract.Instances.TITLE,
                CalendarContract.Instances.BEGIN,
                CalendarContract.Instances.END,
                CalendarContract.Instances.ALL_DAY,
                CalendarContract.Instances.CALENDAR_DISPLAY_NAME
            )

            val cursor: Cursor? = contentResolver.query(
                builder.build(),
                projection,
                null,
                null,
                "${CalendarContract.Instances.BEGIN} ASC"
            )

            cursor?.use {
                val idxTitle = it.getColumnIndex(CalendarContract.Instances.TITLE)
                val idxBegin = it.getColumnIndex(CalendarContract.Instances.BEGIN)
                val idxEnd = it.getColumnIndex(CalendarContract.Instances.END)
                val idxAllDay = it.getColumnIndex(CalendarContract.Instances.ALL_DAY)
                val idxCalName = it.getColumnIndex(CalendarContract.Instances.CALENDAR_DISPLAY_NAME)

                while (it.moveToNext()) {
                    val title = if (idxTitle >= 0) it.getString(idxTitle) ?: "Ohne Titel" else "Ohne Titel"
                    val begin = if (idxBegin >= 0) it.getLong(idxBegin) else 0L
                    val end = if (idxEnd >= 0) it.getLong(idxEnd) else begin
                    val allDay = if (idxAllDay >= 0) it.getInt(idxAllDay) == 1 else false
                    val calName = if (idxCalName >= 0) it.getString(idxCalName) ?: "Kalender" else "Kalender"

                    eventsList.add(
                        mapOf(
                            "title" to title,
                            "begin" to begin,
                            "end" to end,
                            "allDay" to allDay,
                            "calendarName" to calName
                        )
                    )
                }
            }
        } catch (e: Exception) {
            return mapOf(
                "error" to (e.message ?: "Unbekannter Kalenderfehler"),
                "calendarsCount" to calendarsCount,
                "events" to eventsList
            )
        }

        return mapOf(
            "calendarsCount" to calendarsCount,
            "events" to eventsList
        )
    }
}
