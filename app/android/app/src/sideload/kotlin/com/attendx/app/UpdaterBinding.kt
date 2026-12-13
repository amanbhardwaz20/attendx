package com.attendx.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal fun FlutterActivity.attachAttendXUpdater(messenger: BinaryMessenger): (() -> Unit) {
    val updates = AppUpdates(this, MethodChannel(messenger, "com.attendx.app/updates"))
    updates.attach()
    return updates::close
}
