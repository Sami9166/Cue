package com.cue.cue

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/** Device-local 08:00 reminders. Alarms are inexact: Android may delay them in idle mode. */
class CueReminders(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pendingPermission: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "requestAccess" -> requestAccess(result)
                "sync" -> {
                    val events = call.argument<List<Map<String, Any?>>>("events") ?: error("Missing events")
                    val snapshot = JSONArray()
                    for (row in events) {
                        val event = ReminderEvent(
                            id = row["id"] as String,
                            title = row["title"] as String,
                            day = row["day"] as String,
                            createdAt = (row["createdAt"] as Number).toLong(),
                        )
                        event.trigger(1) // Validate the complete input before replacing the snapshot.
                        require(event.id.isNotEmpty())
                        snapshot.put(event.json())
                    }
                    replace(activity, snapshot)
                    result.success(allowed(activity))
                }
                "takeOpenedDay" -> {
                    val day = activity.intent?.getStringExtra(OPENED_DAY)
                    activity.intent?.removeExtra(OPENED_DAY)
                    result.success(day)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("reminders", e.message ?: e.toString(), null)
        }
    }

    private fun requestAccess(result: MethodChannel.Result) {
        ensureChannel(activity)
        if (Build.VERSION.SDK_INT < 33 || activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(allowed(activity))
            return
        }
        if (pendingPermission != null) {
            result.error("reminders", "알림 권한을 묻는 중이에요.", null)
            return
        }
        val prefs = prefs(activity)
        if (prefs.getBoolean("asked", false)) {
            result.success(false)
            return
        }
        prefs.edit().putBoolean("asked", true).apply()
        pendingPermission = result
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSION_REQUEST)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        val result = pendingPermission
        pendingPermission = null
        result?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED && allowed(activity))
        return true
    }

    companion object {
        const val CHANNEL = "cue/reminders"
        const val PERMISSION_REQUEST = 4109
        const val OPENED_DAY = "cue_reminder_day"
        private const val SILENT_CHANNEL = "cue_dday_silent_v1"
        private const val SNAPSHOT = "events"
        private const val FIRED = "fired"
        private const val REGISTERED = "registered"
        private val leads = listOf(7, 1)
        private val lock = Any()

        private fun prefs(context: Context) = context.getSharedPreferences("cue_reminders", Context.MODE_PRIVATE)
        private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java)
        private fun alarms(context: Context) = context.getSystemService(AlarmManager::class.java)

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = NotificationChannel(SILENT_CHANNEL, "D-day 알림", NotificationManager.IMPORTANCE_LOW).apply {
                    setSound(null, null)
                    enableVibration(false)
                    enableLights(false)
                }
                // Android preserves the user's channel choices after initial creation.
                manager(context).createNotificationChannel(channel)
            }
        }

        private fun allowed(context: Context): Boolean {
            if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
            if (!manager(context).areNotificationsEnabled()) return false
            return Build.VERSION.SDK_INT < 26 || manager(context).getNotificationChannel(SILENT_CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        private fun read(context: Context): List<ReminderEvent> {
            val rows = JSONArray(prefs(context).getString(SNAPSHOT, "[]"))
            return (0 until rows.length()).map { index ->
                val row = rows.getJSONObject(index)
                ReminderEvent(row.getString("id"), row.getString("title"), row.getString("day"), row.getLong("createdAt"))
            }
        }

        private fun alarmIntent(context: Context, event: ReminderEvent, lead: Int) = Intent(context, CueReminderReceiver::class.java).apply {
            data = event.uri("alarm", lead)
            putExtra("id", event.id)
            putExtra("day", event.day)
            putExtra("lead", lead)
        }

        private fun pending(context: Context, event: ReminderEvent, lead: Int, flags: Int): PendingIntent? = PendingIntent.getBroadcast(
            context, 0, alarmIntent(context, event, lead), flags or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun cancel(context: Context, event: ReminderEvent, lead: Int) {
            pending(context, event, lead, PendingIntent.FLAG_NO_CREATE)?.let {
                alarms(context).cancel(it)
                it.cancel()
            }
        }

        private fun replace(context: Context, snapshot: JSONArray) = synchronized(lock) {
            val old = read(context)
            val next = (0 until snapshot.length()).associate { index ->
                val row = snapshot.getJSONObject(index)
                row.getString("id") to row
            }
            val prefs = prefs(context)
            val registered = (prefs.getStringSet(REGISTERED, emptySet()) ?: emptySet()).toMutableSet()
            val fired = (prefs.getStringSet(FIRED, emptySet()) ?: emptySet()).toMutableSet()
            val changed = old.filter { event ->
                val replacement = next[event.id]
                replacement == null || replacement.getString("day") != event.day || replacement.getLong("createdAt") != event.createdAt
            }
            for (event in changed) {
                for (lead in leads) {
                    registered.remove(event.key(lead))
                    fired.remove(event.key(lead))
                }
            }
            check(prefs.edit().putString(SNAPSHOT, snapshot.toString()).putStringSet(REGISTERED, registered).putStringSet(FIRED, fired).commit()) { "Could not save reminders" }
            for (event in old) {
                for (lead in leads) {
                    if (event in changed) cancel(context, event, lead)
                    val replacement = next[event.id]
                    if (event in changed || replacement?.getString("title") != event.title) manager(context).cancel(event.key(lead), 0)
                }
            }
            reschedule(context)
        }

        private fun sameDay(a: Calendar, b: Calendar) = a.get(Calendar.YEAR) == b.get(Calendar.YEAR) && a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR)

        /** Reboot, time changes and app updates all recompute the local wall-clock time. */
        fun reschedule(context: Context, forceRearmDue: Boolean = false) = synchronized(lock) {
            ensureChannel(context)
            val events = read(context)
            val validKeys = events.flatMap { event -> leads.map(event::key) }.toSet()
            val prefs = prefs(context)
            val fired = (prefs.getStringSet(FIRED, emptySet()) ?: emptySet()).intersect(validKeys)
            val registered = (prefs.getStringSet(REGISTERED, emptySet()) ?: emptySet()).intersect(validKeys).subtract(fired).toMutableSet()
            val now = Calendar.getInstance()
            val canPost = allowed(context)
            try {
                for (event in events) {
                    for (lead in leads) {
                        val target = event.calendar(lead)
                        val trigger = target.timeInMillis
                        val key = event.key(lead)
                        if (trigger < event.createdAt || key in fired) {
                            cancel(context, event, lead)
                            registered.remove(key)
                            continue
                        }
                        if (!canPost) {
                            cancel(context, event, lead)
                            continue
                        }
                        if (trigger <= now.timeInMillis) {
                            // Preserve a previously eligible inexact alarm delayed past 08:00.
                            // A newly registered/moved event never gains an elapsed reminder.
                            if (key in registered && sameDay(target, now)) {
                                if (forceRearmDue || pending(context, event, lead, PendingIntent.FLAG_NO_CREATE) == null) {
                                    // Restore a lost registration or recompute a due alarm after a clock/zone change.
                                    alarms(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, now.timeInMillis, pending(context, event, lead, PendingIntent.FLAG_UPDATE_CURRENT)!!)
                                }
                            } else {
                                cancel(context, event, lead)
                                registered.remove(key)
                            }
                            continue
                        }
                        // An identical PendingIntent replaces its future alarm without creating duplicates.
                        // No exact-alarm special permission: these gentle reminders can be delayed by Doze.
                        alarms(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, trigger, pending(context, event, lead, PendingIntent.FLAG_UPDATE_CURRENT)!!)
                        registered.add(key)
                    }
                }
            } finally {
                // Keep successful registrations even if scheduling a later event fails.
                check(prefs.edit().putStringSet(FIRED, fired).putStringSet(REGISTERED, registered).commit()) { "Could not save reminder state" }
            }
        }

        fun deliver(context: Context, intent: Intent) = synchronized(lock) {
            val id = intent.getStringExtra("id") ?: return@synchronized
            val day = intent.getStringExtra("day") ?: return@synchronized
            val lead = intent.getIntExtra("lead", 0)
            if (lead !in leads) return@synchronized
            val event = read(context).firstOrNull { it.id == id && it.day == day } ?: return@synchronized
            val target = event.calendar(lead)
            val now = Calendar.getInstance()
            // A stale delivery after a date change must not describe an incorrect D-day.
            if (!sameDay(target, now)) return@synchronized
            if (now.timeInMillis < target.timeInMillis || target.timeInMillis < event.createdAt) return@synchronized
            val prefs = prefs(context)
            val fired = (prefs.getStringSet(FIRED, emptySet()) ?: emptySet()).toMutableSet()
            val key = event.key(lead)
            if (key in fired || key !in (prefs.getStringSet(REGISTERED, emptySet()) ?: emptySet())) return@synchronized
            ensureChannel(context)
            if (!allowed(context)) return@synchronized
            val open = Intent(context, MainActivity::class.java).apply {
                data = event.uri("open", lead)
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(OPENED_DAY, event.day)
            }
            val content = PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            @Suppress("DEPRECATION")
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, SILENT_CHANNEL) else Notification.Builder(context)
            @Suppress("DEPRECATION")
            val notification = builder
                .setSmallIcon(R.drawable.ic_notification_cue)
                .setLargeIcon(BitmapFactory.decodeResource(context.resources, R.mipmap.ic_launcher))
                .setContentTitle(event.title)
                .setContentText(if (lead == 1) "내일 예정된 일정이에요." else "7일 뒤 예정된 일정이에요.")
                .setContentIntent(content)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_EVENT)
                .setPriority(Notification.PRIORITY_LOW)
                .setDefaults(0)
                .setSound(null)
                .setVibrate(longArrayOf())
                .build()
            manager(context).notify(key, 0, notification)
            // Persist only after posting succeeds; denied permission must not consume a reminder.
            fired.add(key)
            check(prefs.edit().putStringSet(FIRED, fired).commit()) { "Could not save delivered reminder" }
        }
    }
}

private data class ReminderEvent(val id: String, val title: String, val day: String, val createdAt: Long) {
    fun calendar(lead: Int): Calendar {
        require(day.matches(Regex("\\d{4}-\\d{2}-\\d{2}"))) { "Invalid reminder day" }
        val parts = day.split('-').map(String::toInt)
        return Calendar.getInstance().apply {
            isLenient = false
            clear()
            set(parts[0], parts[1] - 1, parts[2], 8, 0, 0)
            timeInMillis // Validate the event date before subtracting the lead.
            add(Calendar.DAY_OF_MONTH, -lead)
        }
    }
    fun trigger(lead: Int) = calendar(lead).timeInMillis
    fun uri(kind: String, lead: Int): Uri = Uri.Builder().scheme("cue").authority("dday").appendPath(kind).appendPath(id).appendPath(day).appendPath(lead.toString()).build()
    fun key(lead: Int) = uri("alarm", lead).toString()
    fun json() = JSONObject().put("id", id).put("title", title).put("day", day).put("createdAt", createdAt)
}

class CueReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            CueReminders.deliver(context, intent)
        } catch (e: Exception) {
            android.util.Log.e("CueReminders", "Could not deliver reminder", e)
        }
    }
}

class CueReminderRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_MY_PACKAGE_REPLACED)) return
        try {
            CueReminders.reschedule(context, forceRearmDue = intent.action == Intent.ACTION_TIME_CHANGED || intent.action == Intent.ACTION_TIMEZONE_CHANGED)
        } catch (e: Exception) {
            android.util.Log.e("CueReminders", "Could not restore reminders", e)
        }
    }
}
