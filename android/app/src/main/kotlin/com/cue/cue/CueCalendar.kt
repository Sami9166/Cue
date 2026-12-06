package com.cue.cue

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone
import java.util.concurrent.Executors

/**
 * The phone calendar for the 일정 tab. Channel "cue/calendar".
 * 받기 needs READ_CALENDAR only; 보내기 also needs WRITE_CALENDAR.
 * Events are plain maps: title, start (epoch ms), allDay, place.
 * All-day events start at UTC midnight, as the calendar provider expects.
 */
class CueCalendar(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "cue/calendar"
        const val PERMISSION_REQUEST = 4108
        private const val HOUR = 3_600_000L
        private const val DAY = 86_400_000L
    }

    private var pendingPermission: MethodChannel.Result? = null
    private val resolver get() = activity.contentResolver
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private fun background(result: MethodChannel.Result, work: () -> Any?) = io.execute {
        try {
            val value = work()
            main.post { result.success(value) }
        } catch (e: Exception) {
            main.post { result.error("calendar", e.message ?: e.toString(), null) }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "requestAccess" -> requestAccess(call.argument<Boolean>("write") == true, result)
                "calendars" -> background(result) { calendars() }
                "read" -> {
                    val from = call.argument<Number>("from")!!.toLong()
                    val to = call.argument<Number>("to")!!.toLong()
                    background(result) { read(from, to) }
                }
                "insert" -> {
                    val calendarId = call.argument<String>("calendarId")!!.toLong()
                    val values = eventValues(call)
                    background(result) { insert(calendarId, values) }
                }
                "update" -> {
                    val id = call.argument<String>("id")!!.toLong()
                    val values = eventValues(call)
                    background(result) { resolver.update(ContentUris.withAppendedId(Events.CONTENT_URI, id), values, null, null) > 0 }
                }
                "exists" -> {
                    val id = call.argument<String>("id")!!.toLong()
                    background(result) { exists(id) }
                }
                "delete" -> {
                    val id = call.argument<String>("id")!!.toLong()
                    background(result) { resolver.delete(ContentUris.withAppendedId(Events.CONTENT_URI, id), null, null) > 0 }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("calendar", e.message ?: e.toString(), null)
        }
    }

    // ── Permissions ────────────────────────────────────────────────────────

    private fun granted(p: String) = activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun requestAccess(write: Boolean, result: MethodChannel.Result) {
        val wanted = if (write) arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR) else arrayOf(Manifest.permission.READ_CALENDAR)
        val missing = wanted.filterNot(::granted)
        if (missing.isEmpty()) return result.success(true)
        if (pendingPermission != null) return result.error("calendar", "권한을 묻는 중이에요.", null)
        pendingPermission = result
        activity.requestPermissions(missing.toTypedArray(), PERMISSION_REQUEST)
    }

    /** Called from MainActivity. True when the request was ours. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        val result = pendingPermission ?: return true
        pendingPermission = null
        result.success(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
        return true
    }

    // ── Reading ────────────────────────────────────────────────────────────

    /** Calendars the user can add events to. */
    private fun calendars(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        resolver.query(
            Calendars.CONTENT_URI,
            arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME, Calendars.IS_PRIMARY),
            "${Calendars.VISIBLE} = 1 AND ${Calendars.CALENDAR_ACCESS_LEVEL} >= ${Calendars.CAL_ACCESS_CONTRIBUTOR}",
            null,
            "${Calendars.IS_PRIMARY} DESC, ${Calendars.CALENDAR_DISPLAY_NAME}",
        )?.use { cur ->
            while (cur.moveToNext()) {
                out += mapOf("id" to cur.getLong(0).toString(), "name" to (cur.getString(1) ?: ""), "account" to (cur.getString(2) ?: ""))
            }
        }
        return out
    }

    /** Every instance between [from] and [to], recurring events expanded. */
    private fun read(from: Long, to: Long): List<Map<String, Any?>> {
        val uri = Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, from)
            ContentUris.appendId(it, to)
        }.build()
        val out = mutableListOf<Map<String, Any?>>()
        resolver.query(
            uri,
            arrayOf(Instances.EVENT_ID, Instances.BEGIN, Instances.ALL_DAY, Instances.TITLE, Instances.EVENT_LOCATION),
            "${Instances.VISIBLE} = 1",
            null,
            "${Instances.BEGIN} ASC",
        )?.use { cur ->
            while (cur.moveToNext()) {
                out += mapOf(
                    "eventId" to cur.getLong(0).toString(),
                    "start" to cur.getLong(1),
                    "allDay" to (cur.getInt(2) == 1),
                    "title" to (cur.getString(3) ?: ""),
                    "place" to cur.getString(4)?.takeIf { it.isNotBlank() },
                )
            }
        }
        return out
    }

    private fun exists(id: Long): Boolean {
        resolver.query(ContentUris.withAppendedId(Events.CONTENT_URI, id), arrayOf(Events._ID), "${Events.DELETED} = 0", null, null)?.use { return it.count > 0 }
        return false
    }

    // ── Writing ────────────────────────────────────────────────────────────

    /** Title, time and place. Timed events last an hour. */
    private fun eventValues(call: MethodCall): ContentValues {
        val start = call.argument<Number>("start")!!.toLong()
        val allDay = call.argument<Boolean>("allDay") == true
        return ContentValues().apply {
            put(Events.TITLE, call.argument<String>("title")!!)
            put(Events.EVENT_LOCATION, call.argument<String>("place") ?: "")
            put(Events.DTSTART, start)
            put(Events.DTEND, start + if (allDay) DAY else HOUR)
            put(Events.ALL_DAY, if (allDay) 1 else 0)
            put(Events.EVENT_TIMEZONE, if (allDay) "UTC" else TimeZone.getDefault().id)
        }
    }

    private fun insert(calendarId: Long, values: ContentValues): String {
        values.put(Events.CALENDAR_ID, calendarId)
        val uri = resolver.insert(Events.CONTENT_URI, values) ?: throw IllegalStateException("일정을 넣지 못했어요.")
        return ContentUris.parseId(uri).toString()
    }
}
