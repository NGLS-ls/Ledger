package dev.sierror.ledger.autobk

/**
 * Normalized capture input from AccessibilityService, NotificationListenerService, or OCR.
 */
class CaptureEvent(
    packageName: String?,
    className: String?,
    texts: List<String>?,
    channel: String?,
    val timestampMs: Long,
) {
    val packageName: String = packageName ?: ""
    val className: String = className ?: ""
    val texts: List<String> = texts?.mapNotNull { it.trim().takeIf(String::isNotEmpty) } ?: emptyList()
    val channel: String = channel ?: ParsedRecord.CH_ACCESSIBILITY
}
