package io.github.kai_id.familienplaner

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private val calendarChannelName = "family_planner/native_calendar"
    private val speechChannelName = "family_planner/native_speech"
    private val remindersChannelName = "family_planner/native_reminders"

    private var speechRecognizer: SpeechRecognizer? = null
    private var speechChannel: MethodChannel? = null
    private var currentSpeechLocale: String = "de-DE"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ==================== 1. NATIVER KALENDER-KANAL ====================
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, calendarChannelName).setMethodCallHandler { call, result ->
            val isEn = (call.argument<String>("lang") ?: "de") == "en"

            when (call.method) {
                "getCalendars" -> {
                    if (!hasCalendarPermissions()) {
                        requestCalendarPermissions(101)
                        result.success(
                            mapOf(
                                "error" to if (isEn)
                                    "Calendar permission requested – please allow and tap again."
                                else
                                    "Kalender-Berechtigung angefragt – bitte erlauben und erneut tippen."
                            )
                        )
                        return@setMethodCallHandler
                    }
                    try {
                        val list = mutableListOf<Map<String, Any>>()
                        val projection = arrayOf(
                            CalendarContract.Calendars._ID,
                            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
                            CalendarContract.Calendars.ACCOUNT_NAME,
                            CalendarContract.Calendars.ACCOUNT_TYPE,
                            CalendarContract.Calendars.IS_PRIMARY
                        )
                        val selection = "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ?"
                        val selectionArgs = arrayOf(CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString())

                        contentResolver.query(
                            CalendarContract.Calendars.CONTENT_URI,
                            projection,
                            selection,
                            selectionArgs,
                            null
                        )?.use { c ->
                            while (c.moveToNext()) {
                                list.add(
                                    mapOf(
                                        "id" to c.getLong(0),
                                        "name" to (c.getString(1) ?: if (isEn) "Calendar" else "Kalender"),
                                        "accountName" to (c.getString(2) ?: ""),
                                        "accountType" to (c.getString(3) ?: ""),
                                        "isPrimary" to (c.getInt(4) == 1)
                                    )
                                )
                            }
                        }
                        result.success(mapOf("calendars" to list))
                    } catch (e: Exception) {
                        result.success(mapOf("error" to (e.message ?: if (isEn) "Error loading calendars" else "Fehler beim Laden der Kalender")))
                    }
                }

                "getEvents" -> {
                    if (!hasCalendarPermissions()) {
                        requestCalendarPermissions(100)
                        result.success(
                            mapOf(
                                "error" to if (isEn)
                                    "Calendar permission requested – please allow."
                                else
                                    "Kalender-Berechtigung angefragt – bitte erlauben."
                            )
                        )
                        return@setMethodCallHandler
                    }
                    try {
                        val startMillis = call.argument<Number>("startMillis")?.toLong()
                            ?: (System.currentTimeMillis() - 35L * 24 * 3600 * 1000)
                        val endMillis = call.argument<Number>("endMillis")?.toLong()
                            ?: (System.currentTimeMillis() + 65L * 24 * 3600 * 1000)

                        var calendarsCount = 0
                        contentResolver.query(
                            CalendarContract.Calendars.CONTENT_URI,
                            arrayOf(CalendarContract.Calendars._ID),
                            null,
                            null,
                            null
                        )?.use { c ->
                            calendarsCount = c.count
                        }

                        val eventsList = mutableListOf<Map<String, Any>>()
                        val builder = CalendarContract.Instances.CONTENT_URI.buildUpon()
                        ContentUris.appendId(builder, startMillis)
                        ContentUris.appendId(builder, endMillis)

                        val projection = arrayOf(
                            CalendarContract.Instances.EVENT_ID,
                            CalendarContract.Instances.TITLE,
                            CalendarContract.Instances.BEGIN,
                            CalendarContract.Instances.END,
                            CalendarContract.Instances.ALL_DAY,
                            CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
                            CalendarContract.Instances.DESCRIPTION
                        )

                        contentResolver.query(
                            builder.build(),
                            projection,
                            null,
                            null,
                            "${CalendarContract.Instances.BEGIN} ASC"
                        )?.use { cursor ->
                            while (cursor.moveToNext()) {
                                eventsList.add(
                                    mapOf(
                                        "eventId" to cursor.getLong(0),
                                        "title" to (cursor.getString(1) ?: if (isEn) "Untitled" else "Ohne Titel"),
                                        "begin" to cursor.getLong(2),
                                        "end" to cursor.getLong(3),
                                        "allDay" to (cursor.getInt(4) == 1),
                                        "calendarName" to (cursor.getString(5) ?: if (isEn) "Calendar" else "Kalender"),
                                        "description" to (cursor.getString(6) ?: "")
                                    )
                                )
                            }
                        }

                        result.success(
                            mapOf(
                                "calendarsCount" to calendarsCount,
                                "events" to eventsList
                            )
                        )
                    } catch (e: Exception) {
                        result.success(mapOf("error" to (e.message ?: if (isEn) "Error reading events" else "Fehler beim Lesen der Termine")))
                    }
                }

                "insertEvent" -> {
                    if (!hasCalendarPermissions()) {
                        requestCalendarPermissions(102)
                        result.success(
                            mapOf(
                                "error" to if (isEn)
                                    "WRITE_CALENDAR permission requested – please allow."
                                else
                                    "WRITE_CALENDAR Berechtigung angefragt – bitte erlauben."
                            )
                        )
                        return@setMethodCallHandler
                    }
                    try {
                        val title = call.argument<String>("title") ?: if (isEn) "Family Event" else "Familientermin"
                        val description = call.argument<String>("description") ?: ""
                        val beginMillis = call.argument<Number>("beginMillis")?.toLong() ?: System.currentTimeMillis()
                        val endMillis = call.argument<Number>("endMillis")?.toLong() ?: (beginMillis + 3600_000L)
                        val allDay = call.argument<Boolean>("allDay") ?: false
                        var calendarId = call.argument<Number>("calendarId")?.toLong() ?: -1L

                        if (calendarId <= 0L) {
                            contentResolver.query(
                                CalendarContract.Calendars.CONTENT_URI,
                                arrayOf(
                                    CalendarContract.Calendars._ID,
                                    CalendarContract.Calendars.IS_PRIMARY,
                                    CalendarContract.Calendars.ACCOUNT_TYPE
                                ),
                                "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ?",
                                arrayOf(CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString()),
                                null
                            )?.use { c ->
                                while (c.moveToNext()) {
                                    val id = c.getLong(0)
                                    val isPrimary = c.getInt(1) == 1
                                    val accType = c.getString(2) ?: ""
                                    if (calendarId <= 0L || isPrimary || accType == "com.google") {
                                        calendarId = id
                                        if (isPrimary && accType == "com.google") break
                                    }
                                }
                            }
                        }

                        if (calendarId <= 0L) {
                            result.success(
                                mapOf(
                                    "error" to if (isEn)
                                        "No writable calendar found."
                                    else
                                        "Kein schreibbarer Unterkalender gefunden."
                                )
                            )
                            return@setMethodCallHandler
                        }

                        val values = ContentValues().apply {
                            put(CalendarContract.Events.DTSTART, beginMillis)
                            put(CalendarContract.Events.DTEND, endMillis)
                            put(CalendarContract.Events.TITLE, title)
                            put(CalendarContract.Events.DESCRIPTION, description)
                            put(CalendarContract.Events.CALENDAR_ID, calendarId)
                            put(
                                CalendarContract.Events.EVENT_TIMEZONE,
                                if (allDay) "UTC" else TimeZone.getDefault().id
                            )
                            put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
                        }

                        val uri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)
                        val eventId = uri?.lastPathSegment?.toLongOrNull()
                        if (eventId != null && eventId > 0) {
                            result.success(mapOf("eventId" to eventId))
                        } else {
                            result.success(
                                mapOf(
                                    "error" to if (isEn)
                                        "Android did not save the event."
                                    else
                                        "Android hat den Termin nicht gespeichert (eventId leer)."
                                )
                            )
                        }
                    } catch (e: Exception) {
                        result.success(mapOf("error" to (e.message ?: if (isEn) "Unknown insert error" else "Unbekannter Fehler beim Einfügen")))
                    }
                }

                "deleteEvent" -> {
                    if (!hasCalendarPermissions()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val eventId = call.argument<Number>("eventId")?.toLong() ?: -1L
                        if (eventId > 0) {
                            val deleteUri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId)
                            val rows = contentResolver.delete(deleteUri, null, null)
                            result.success(rows > 0)
                        } else {
                            result.success(false)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }

        // ==================== 2. NATIVER SPRACHERKENNUNGS-KANAL (DE + EN) ====================
        speechChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, speechChannelName)
        speechChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    val requestedLocale = call.argument<String>("locale")
                    if (!requestedLocale.isNullOrBlank()) {
                        currentSpeechLocale = requestedLocale
                    }
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), 200)
                        result.success(mapOf("status" to "permission_requested"))
                        return@setMethodCallHandler
                    }
                    startNativeSpeech(currentSpeechLocale)
                    result.success(mapOf("status" to "started"))
                }

                "stopListening" -> {
                    stopNativeSpeech()
                    result.success(mapOf("status" to "stopped"))
                }

                else -> result.notImplemented()
            }
        }

        // ==================== 3. PUSH-BENACHRICHTIGUNGEN & SYSTEM-WECKER ====================
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, remindersChannelName).setMethodCallHandler { call, result ->
            val isEn = (call.argument<String>("lang") ?: "de") == "en"

            when (call.method) {
                "scheduleNotification" -> {
                    val id = call.argument<Number>("id")?.toInt() ?: 1001
                    val title = call.argument<String>("title") ?: if (isEn) "Reminder" else "Erinnerung"
                    val body = call.argument<String>("body") ?: ""
                    val triggerMillis = call.argument<Number>("triggerMillis")?.toLong() ?: 0L

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                        ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                        != PackageManager.PERMISSION_GRANTED
                    ) {
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            301
                        )
                    }

                    try {
                        val intent = Intent(this, ReminderAlarmReceiver::class.java).apply {
                            putExtra("id", id)
                            putExtra("title", title)
                            putExtra("body", body)
                        }
                        val pendingIntent = PendingIntent.getBroadcast(
                            this,
                            id,
                            intent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )
                        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager

                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
                            alarmManager.setAndAllowWhileIdle(
                                AlarmManager.RTC_WAKEUP,
                                triggerMillis,
                                pendingIntent
                            )
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            alarmManager.setExactAndAllowWhileIdle(
                                AlarmManager.RTC_WAKEUP,
                                triggerMillis,
                                pendingIntent
                            )
                        } else {
                            alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerMillis, pendingIntent)
                        }
                        result.success(mapOf("ok" to true))
                    } catch (e: Exception) {
                        result.success(
                            mapOf(
                                "error" to (e.message ?: if (isEn) "Notification error" else "Fehler bei Benachrichtigung")
                            )
                        )
                    }
                }

                "cancelNotification" -> {
                    val id = call.argument<Number>("id")?.toInt() ?: 1001
                    try {
                        val intent = Intent(this, ReminderAlarmReceiver::class.java)
                        val pendingIntent = PendingIntent.getBroadcast(
                            this,
                            id,
                            intent,
                            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
                        )
                        if (pendingIntent != null) {
                            val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                            alarmManager.cancel(pendingIntent)
                            pendingIntent.cancel()
                        }
                        NotificationManagerCompat.from(this).cancel(id)
                        result.success(mapOf("ok" to true))
                    } catch (e: Exception) {
                        result.success(mapOf("error" to (e.message ?: "Cancel error")))
                    }
                }

                "setSystemAlarm" -> {
                    val hour = call.argument<Number>("hour")?.toInt() ?: 8
                    val minute = call.argument<Number>("minute")?.toInt() ?: 0
                    val message = call.argument<String>("message") ?: if (isEn) "Reminder" else "Erinnerung"
                    val dartWeekday = call.argument<Number>("weekday")?.toInt() // 1=Mo .. 7=So

                    try {
                        val alarmIntent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                            putExtra(AlarmClock.EXTRA_HOUR, hour)
                            putExtra(AlarmClock.EXTRA_MINUTES, minute)
                            putExtra(AlarmClock.EXTRA_MESSAGE, message)
                            putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                            if (dartWeekday != null) {
                                val calDay = when (dartWeekday) {
                                    1 -> Calendar.MONDAY
                                    2 -> Calendar.TUESDAY
                                    3 -> Calendar.WEDNESDAY
                                    4 -> Calendar.THURSDAY
                                    5 -> Calendar.FRIDAY
                                    6 -> Calendar.SATURDAY
                                    7 -> Calendar.SUNDAY
                                    else -> Calendar.MONDAY
                                }
                                putExtra(AlarmClock.EXTRA_DAYS, arrayListOf(calDay))
                            }
                        }
                        startActivity(alarmIntent)
                        result.success(mapOf("ok" to true))
                    } catch (e: Exception) {
                        result.success(
                            mapOf(
                                "error" to (e.message ?: if (isEn) "Clock app unavailable" else "Uhr-App nicht verfügbar")
                            )
                        )
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun hasCalendarPermissions(): Boolean {
        val readOk = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED
        val writeOk = ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED
        return readOk && writeOk
    }

    private fun requestCalendarPermissions(requestCode: Int) {
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
            requestCode
        )
    }

    private fun startNativeSpeech(localeTag: String) {
        val isEn = localeTag.startsWith("en", ignoreCase = true)
        runOnUiThread {
            try {
                speechRecognizer?.destroy()
                if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                    speechChannel?.invokeMethod(
                        "onSpeechError",
                        if (isEn) "Speech recognition is not available on this device."
                        else "Spracherkennung auf diesem Gerät nicht verfügbar."
                    )
                    return@runOnUiThread
                }

                speechRecognizer = SpeechRecognizer.createSpeechRecognizer(this).apply {
                    setRecognitionListener(object : RecognitionListener {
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
                            val msg = if (isEn) {
                                when (error) {
                                    SpeechRecognizer.ERROR_NO_MATCH -> "Didn't catch that – please try again."
                                    SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech detected."
                                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Microphone permission missing."
                                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Network error during speech recognition."
                                    else -> "Speech error (code $error)"
                                }
                            } else {
                                when (error) {
                                    SpeechRecognizer.ERROR_NO_MATCH -> "Nichts verstanden – bitte nochmal versuchen."
                                    SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Keine Sprache erkannt."
                                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Mikrofon-Berechtigung fehlt."
                                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Netzwerkfehler bei Spracherkennung."
                                    else -> "Sprachfehler (Code $error)"
                                }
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
                }

                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, localeTag)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                }
                speechRecognizer?.startListening(intent)
            } catch (e: Exception) {
                speechChannel?.invokeMethod(
                    "onSpeechError",
                    e.message ?: if (isEn) "Error starting microphone" else "Fehler beim Starten des Mikrofons"
                )
            }
        }
    }

    private fun stopNativeSpeech() {
        runOnUiThread {
            try {
                speechRecognizer?.stopListening()
            } catch (_: Exception) {
            }
        }
    }

    override fun onDestroy() {
        speechRecognizer?.destroy()
        speechRecognizer = null
        super.onDestroy()
    }
}

// ==================== BROADCAST RECEIVER FÜR PUSH-ERINNERUNGEN ====================
class ReminderAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra("id", 1001)
        val title = intent.getStringExtra("title") ?: "Erinnerung"
        val body = intent.getStringExtra("body") ?: ""
        val channelId = "family_planner_reminders"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Familien-Erinnerungen",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Benachrichtigungen für Aufgaben und Erinnerungen"
                enableVibration(true)
            }
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }

        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val contentIntent = PendingIntent.getActivity(
            context,
            id,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS)
            == PackageManager.PERMISSION_GRANTED
        ) {
            NotificationManagerCompat.from(context).notify(id, notification)
        }
    }
}
