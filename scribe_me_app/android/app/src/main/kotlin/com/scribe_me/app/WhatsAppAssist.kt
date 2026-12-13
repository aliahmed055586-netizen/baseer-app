package com.scribe_me.app

import android.Manifest
import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.telephony.PhoneNumberUtils
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/** Exact contact resolution only. Never return the address book to Dart. */
object LocalRecipients {
    fun key(value: String) = value.lowercase(Locale.ROOT)
        .replace(Regex("[ً-ْـ]"), "").replace(Regex("[أإآ]"), "ا")
        .replace('ة','ه').replace('ى','ي').trim().replace(Regex("\\s+"), " ")
    fun digits(value: String): String? {
        val raw = PhoneNumberUtils.normalizeNumber(value)
        val number = when {
            raw.startsWith("+") -> raw.drop(1)
            raw.startsWith("00") -> raw.drop(2)
            raw.matches(Regex("01[0125]\\d{8}")) -> "2$raw"
            else -> return null
        }
        return number.takeIf { it.matches(Regex("[1-9][0-9]{7,14}")) }
    }
    fun find(context: Context, query: String): List<Map<String, String>> {
        if (context.checkSelfPermission(Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) return emptyList()
        val name = key(query)
        if (name.length !in 2..60) return emptyList()
        val candidates = linkedMapOf<String, String>()
        context.contentResolver.query(Phone.CONTENT_URI, arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER), null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val label = c.getString(0) ?: continue
                if (label.length !in 2..60) continue
                val normalized = key(label)
                if (normalized != name && !normalized.startsWith("$name ")) continue
                val number = digits(c.getString(1) ?: continue) ?: continue
                candidates[number] = label
                if (candidates.size > 5) break
            }
        }
        return candidates.map { mapOf("name" to it.value, "phone" to it.key) }
    }
}

/** A single, expiring action for the official WhatsApp app. No coordinates,
 * no chat history, no text insertion, and never re-click after an attempt. */
class WhatsAppAssist : AccessibilityService() {
    companion object {
        const val APP = "com.whatsapp"
        var connected: WhatsAppAssist? = null
            private set
    }
    private class Request(val name: String, val phone: String, val text: String,
        val unique: Boolean, val result: MethodChannel.Result,
        val deadline: Long = SystemClock.elapsedRealtime() + 8500)
    private var pending: Request? = null
    private val handler = Handler(Looper.getMainLooper())
    override fun onServiceConnected() { connected = this }
    override fun onInterrupt() = cancel()
    override fun onDestroy() {
        if (connected === this) connected = null
        cancel()
        super.onDestroy()
    }
    fun cancel() = finish(false)
    private fun finish(clicked: Boolean) {
        val job = pending ?: return
        pending = null
        handler.removeCallbacksAndMessages(null)
        job.result.success(clicked)
    }
    private fun permitted(): Boolean = AudioRecordingService.isRunning &&
        !ScreenCaptureService.isRunning && !getSystemService(KeyguardManager::class.java)!!.isDeviceLocked

    fun send(name: String, phone: String, text: String, unique: Boolean, result: MethodChannel.Result) {
        if (!permitted() || pending != null || !phone.matches(Regex("[1-9][0-9]{7,14}")) ||
            name.isBlank() || text.isBlank() || text.length > 400) { result.success(false); return }
        val uri = Uri.Builder().scheme("whatsapp").authority("send")
            .appendQueryParameter("phone", phone).appendQueryParameter("text", text).build()
        pending = Request(name, phone, text, unique, result)
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage(APP).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            handler.postDelayed({ cancel() }, 8500)
            handler.postDelayed({ inspect() }, 900)
        } catch (_: Exception) { cancel() }
    }
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (pending == null || event?.packageName?.toString() != APP) return
        inspect()
    }
    private fun inspect() {
        val job = pending ?: return
        if (!permitted() || SystemClock.elapsedRealtime() > job.deadline) { cancel(); return }
        try {
            val root = rootInActiveWindow ?: return
            if (root.packageName?.toString() != APP) return
            fun node(id: String): AccessibilityNodeInfo? = root.findAccessibilityNodeInfosByViewId("$APP:id/$id")
                .singleOrNull()?.takeIf { it.packageName?.toString() == APP && it.isVisibleToUser && it.windowId == root.windowId }
            val title = node("conversation_contact_name")?.text?.toString()?.trim() ?: return
            val matchesNumber = title.matches(Regex("[+0-9 ()-]+")) && LocalRecipients.digits(title) == job.phone
            if (!matchesNumber && !(job.unique && title == job.name)) return
            if (node("quoted_message_frame") != null || node("group_participants") != null) return
            val entry = node("entry") ?: return
            if (!entry.isEditable || entry.text?.toString() != job.text) return
            val send = node("send") ?: return
            if (!send.isEnabled || !send.isClickable || !permitted()) return
            pending = null
            handler.removeCallbacksAndMessages(null)
            val clicked = runCatching { send.performAction(AccessibilityNodeInfo.ACTION_CLICK) }.getOrDefault(false)
            job.result.success(clicked)
        } catch (_: Exception) { cancel() }
    }
}
