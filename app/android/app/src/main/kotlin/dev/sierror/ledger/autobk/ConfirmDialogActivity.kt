package dev.sierror.ledger.autobk

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.Toast
import dev.sierror.ledger.AppGate
import dev.sierror.ledger.MainActivity

/**
 * Translucent modal confirmation dialog used when overlay permission is missing or when
 * tapping a pending record / confirmation notification.
 */
class ConfirmDialogActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // If AppGate app lock is enabled, route into MainActivity so biometric verification runs first.
        if (AppGate.enabled(this)) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction("dev.sierror.ledger.AUTOBK")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            )
            finish()
            return
        }

        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.parseColor("#66000000")))
            setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT)
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        }

        val recordId = intent?.getStringExtra(EXTRA_RECORD_ID)
        val store = AutobkStore(this)
        val record = store.findById(recordId)
        if (record == null || record.status == ParsedRecord.STATUS_SAVED ||
            record.status == ParsedRecord.STATUS_APPROVED || record.status == ParsedRecord.STATUS_IGNORED) {
            Toast.makeText(this, "未找到该笔待确认记录", Toast.LENGTH_SHORT).show()
            finish()
            return
        }

        val root = FrameLayout(this).apply {
            setPadding(
                ConfirmUiBuilder.dp(this@ConfirmDialogActivity, 16),
                ConfirmUiBuilder.dp(this@ConfirmDialogActivity, 24),
                ConfirmUiBuilder.dp(this@ConfirmDialogActivity, 16),
                ConfirmUiBuilder.dp(this@ConfirmDialogActivity, 24),
            )
            setOnClickListener { finish() }
        }

        val card = ConfirmUiBuilder.buildCard(this, record, object : ConfirmUiBuilder.Listener {
            override fun onConfirm(edited: ParsedRecord, onFailure: Runnable) {
                val res = store.approveRecord(edited, learn = true)
                ConfirmOverlayManager.markUiInteraction()
                if (res.success) {
                    SharedDedup.INSTANCE.markSettled(edited)
                    Toast.makeText(this@ConfirmDialogActivity, res.message(edited), Toast.LENGTH_SHORT).show()
                    finish()
                } else {
                    onFailure.run()
                    Toast.makeText(this@ConfirmDialogActivity, "记账失败：${res.error}", Toast.LENGTH_LONG).show()
                }
            }

            override fun onIgnore(r: ParsedRecord) {
                if (store.transitionPendingStatus(r.id, ParsedRecord.STATUS_IGNORED)) {
                    SharedDedup.INSTANCE.markSettled(r)
                    store.log("UI")
                }
                finish()
            }

            override fun onDefer(r: ParsedRecord) {
                store.transitionPendingStatus(r.id, ParsedRecord.STATUS_PENDING)
                finish()
            }
        }).apply { isClickable = true }

        root.addView(
            card,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ),
        )
        setContentView(root)
    }

    companion object {
        const val EXTRA_RECORD_ID = "record_id"
    }
}
