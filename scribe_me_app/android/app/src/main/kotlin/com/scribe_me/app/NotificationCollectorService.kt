package com.scribe_me.app

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Captures incoming notifications so Baseer can read them aloud on request
 * ("اقرأ إشعاراتي") — the single most asked-for phone feature for blind users
 * who cannot glance at the shade.
 *
 * Stores only the latest [MAX_ITEMS] (title/text/package/time) in memory;
 * nothing is persisted, uploaded, or written to disk. Ongoing notifications
 * (media players, foreground services) are skipped — they are noise here.
 *
 * Requires the user to grant notification access in system settings; without
 * it this service simply never binds and every read returns empty.
 */
class NotificationCollectorService : NotificationListenerService() {

    companion object {
        private const val MAX_ITEMS = 30

        private val items = mutableListOf<Map<String, Any?>>()

        /** Newest first. */
        @Synchronized
        fun snapshot(): List<Map<String, Any?>> = items.toList()

        @Synchronized
        private fun push(item: Map<String, Any?>) {
            items.add(0, item)
            while (items.size > MAX_ITEMS) items.removeAt(items.size - 1)
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val notification = sbn?.notification ?: return
        if (notification.flags and Notification.FLAG_ONGOING_EVENT != 0) return
        val extras = notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?: ""
        push(
            mapOf(
                "title" to title,
                "text" to text,
                "packageName" to (sbn?.packageName ?: ""),
                "postTime" to (sbn?.postTime ?: 0L),
            ),
        )
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) = Unit
}
