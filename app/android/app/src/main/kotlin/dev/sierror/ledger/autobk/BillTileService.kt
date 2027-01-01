package dev.sierror.ledger.autobk

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.TileService
import android.widget.Toast
import dev.sierror.ledger.MainActivity

/** One explicit, foreground-only attempt when a shared container has no readable fields. */
class BillTileService : TileService() {
    override fun onClick() {
        super.onClick()
        if (isLocked) {
            Toast.makeText(this, "请解锁后再识别账单", Toast.LENGTH_SHORT).show()
        } else if (!AutobkAccessibilityService.requestBillFromTile()) {
            val fallback = Intent(this, MainActivity::class.java)
                .setAction("dev.sierror.ledger.RECEIPT_PICKER")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(
                    PendingIntent.getActivity(this, 0, fallback, PendingIntent.FLAG_IMMUTABLE)
                )
            } else {
                openPickerBeforeAndroid14(fallback)
            }
        } else if (Build.VERSION.SDK_INT < 31) {
            Toast.makeText(this, "请收起控制中心，停留在原账单页", Toast.LENGTH_SHORT).show()
        }
    }

    @Suppress("DEPRECATION")
    private fun openPickerBeforeAndroid14(fallback: Intent) {
        startActivityAndCollapse(fallback)
    }
}
