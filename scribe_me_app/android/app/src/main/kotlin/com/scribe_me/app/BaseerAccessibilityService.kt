package com.scribe_me.app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Baseer's phone-control accessibility service.
 *
 * This is the piece that turns spoken requests into actions inside *other*
 * apps: it reads the active window's node tree (the same tree TalkBack
 * explores), finds elements by their spoken label, taps them, types into the
 * focused field, and performs Android global actions (back/home/recents/...).
 *
 * Deliberately separate from any screen-reader duty: TalkBack may be running
 * at the same time (Android allows several accessibility services), and this
 * service never speaks — the Flutter side owns all speech, so the two never
 * talk over each other.
 *
 * Safety rules baked in here:
 *  - text is only ever typed from the `typeIntoFocused` call the user dictated;
 *  - nothing is tapped on the model's say-so alone beyond the label the user
 *    named — the Dart layer is the only caller, and it only ever passes user
 *    words.
 */
class BaseerAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: BaseerAccessibilityService? = null
            private set
    }

    /** Package of the most recently active window (for honest reporting). */
    @Volatile
    var currentPackage: String = ""
        private set

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        event?.packageName?.toString()?.let { currentPackage = it }
    }

    override fun onInterrupt() = Unit

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    // ------------------------------------------------------------ node reading

    /**
     * Visible, labelled elements of the active window, in tree order.
     * Each entry: text/description/className/clickable/enabled/viewId/
     * packageName/centerX/centerY. Capped at [limit] so a pathological tree
     * cannot flood the channel.
     */
    fun dumpNodes(limit: Int): List<Map<String, Any?>> {
        val root = rootInActiveWindow ?: return emptyList()
        val out = mutableListOf<Map<String, Any?>>()
        collect(root, out, limit, depth = 0)
        return out
    }

    private fun collect(
        node: AccessibilityNodeInfo,
        out: MutableList<Map<String, Any?>>,
        limit: Int,
        depth: Int,
    ) {
        if (out.size >= limit || depth > 24) return
        val text = node.text?.toString()?.trim().orEmpty()
        val description = node.contentDescription?.toString()?.trim().orEmpty()
        if (text.isNotEmpty() || description.isNotEmpty()) {
            val bounds = Rect()
            node.getBoundsInScreen(bounds)
            out.add(
                mapOf(
                    "text" to text,
                    "description" to description,
                    "className" to (node.className?.toString() ?: ""),
                    "clickable" to node.isClickable,
                    "enabled" to node.isEnabled,
                    "viewId" to (node.viewIdResourceName ?: ""),
                    "packageName" to (node.packageName?.toString() ?: ""),
                    "centerX" to bounds.centerX(),
                    "centerY" to bounds.centerY(),
                ),
            )
        }
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { collect(it, out, limit, depth + 1) }
        }
    }

    // --------------------------------------------------------------- actions

    /** backs/home/recents/notifications/lockScreen — proxied to the system. */
    fun performNamedGlobalAction(name: String): Boolean = when (name) {
        "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
        "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
        "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
        "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
        "lockScreen" ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
            } else {
                false
            }
        else -> false
    }

    /**
     * Finds the best node matching [query] (spoken label) and taps it.
     * Prefers exact clickable matches, then clickable partial matches, then
     * any partial match — tapping climbs to a clickable ancestor or falls
     * back to a coordinate gesture at the node's centre.
     */
    fun clickByText(query: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val needle = normalizeArabicText(query)
        if (needle.isEmpty()) return false
        val matches = mutableListOf<AccessibilityNodeInfo>()
        collectMatches(root, needle, matches, depth = 0)
        if (matches.isEmpty()) return false
        val best = matches.firstOrNull {
            it.isClickable && labelOf(it) == needle
        } ?: matches.firstOrNull {
            it.isClickable
        } ?: matches.first()
        return tapNode(best)
    }

    private fun collectMatches(
        node: AccessibilityNodeInfo,
        needle: String,
        out: MutableList<AccessibilityNodeInfo>,
        depth: Int,
    ) {
        if (depth > 24) return
        val label = labelOf(node)
        val viewId = normalizeArabicText(node.viewIdResourceName ?: "")
        if ((label.isNotEmpty() && label.contains(needle)) ||
            (needle.isNotEmpty() && viewId.contains(needle))
        ) {
            out.add(node)
        }
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { collectMatches(it, needle, out, depth + 1) }
        }
    }

    private fun labelOf(node: AccessibilityNodeInfo): String {
        val text = normalizeArabicText(node.text?.toString() ?: "")
        if (text.isNotEmpty()) return text
        return normalizeArabicText(node.contentDescription?.toString() ?: "")
    }

    private fun tapNode(node: AccessibilityNodeInfo): Boolean {
        var current: AccessibilityNodeInfo? = node
        var hops = 0
        while (current != null && hops < 12) {
            if (current.isClickable && current.isEnabled &&
                current.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            ) {
                return true
            }
            current = current.parent
            hops++
        }
        // No clickable ancestor: tap the node's centre with a gesture.
        val bounds = Rect()
        node.getBoundsInScreen(bounds)
        if (bounds.isEmpty) return false
        val path = Path().apply {
            moveTo(bounds.centerX().toFloat(), bounds.centerY().toFloat())
        }
        val stroke = GestureDescription.StrokeDescription(path, 0, 90)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        return dispatchGesture(gesture, null, null)
    }

    /**
     * Types [text] into the focused editable field (or the first editable
     * field when nothing is focused). Only ever called with text the user
     * dictated in their own command.
     */
    fun typeIntoFocused(text: String): Boolean {
        val target = findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            ?: findEditable(rootInActiveWindow ?: return false, depth = 0)
            ?: return false
        val args = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                text,
            )
        }
        return target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun findEditable(node: AccessibilityNodeInfo, depth: Int): AccessibilityNodeInfo? {
        if (depth > 24) return null
        val className = node.className?.toString() ?: ""
        if (node.isEditable || className.contains("EditText")) return node
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { child ->
                findEditable(child, depth + 1)?.let { return it }
            }
        }
        return null
    }
}

/**
 * Folds the spelling variants Arabic recognisers return inconsistently
 * (أ/إ/آ→ا, ة→ه, ى→ي, ؤ→و, ئ→ي, harakat/tatweel dropped) so a spoken label
 * matches the node's label. Mirrors `VoiceIntentParser.normalize` in Dart —
 * keep the two in step.
 */
internal fun normalizeArabicText(input: String): String {
    val stripped = input
        .lowercase()
        .replace(Regex("[\\u064B-\\u065F\\u0670\\u0640]"), "")
    return stripped
        .replace('أ', 'ا').replace('إ', 'ا').replace('آ', 'ا').replace('ٱ', 'ا')
        .replace('ة', 'ه').replace('ى', 'ي').replace('ؤ', 'و').replace('ئ', 'ي')
        .trim()
        .replace(Regex("\\s+"), " ")
}
