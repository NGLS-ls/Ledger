package dev.sierror.ledger.autobk

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.widget.Toast

/** Handles quick action buttons on confirmation notifications (Confirm / Ignore). */
class ConfirmActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        val recordId = intent.getStringExtra(EXTRA_RECORD_ID)
        val notifyId = intent.getIntExtra(EXTRA_NOTIFY_ID, 0)

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        if (nm != null && notifyId != 0) nm.cancel(notifyId)

        val store = AutobkStore(context)
        val record = store.findById(recordId) ?: return
        if (record.status == ParsedRecord.STATUS_SAVED ||
            record.status == ParsedRecord.STATUS_APPROVED ||
            record.status == ParsedRecord.STATUS_IGNORED) return

        when (action) {
            ACTION_CONFIRM -> {
                context.startActivity(
                    Intent(context, ConfirmDialogActivity::class.java)
                        .putExtra(ConfirmDialogActivity.EXTRA_RECORD_ID, record.id)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }
            ACTION_IGNORE -> {
                if (store.transitionPendingStatus(record.id, ParsedRecord.STATUS_IGNORED)) {
                    SharedDedup.INSTANCE.markSettled(record)
                    store.log("UI")
                    Toast.makeText(context, "已忽略该笔记录", Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    companion object {
        const val ACTION_CONFIRM = "dev.sierror.ledger.autobk.ACTION_CONFIRM"
        const val ACTION_IGNORE = "dev.sierror.ledger.autobk.ACTION_IGNORE"
        const val EXTRA_RECORD_ID = "record_id"
        const val EXTRA_NOTIFY_ID = "notify_id"
    }
}
