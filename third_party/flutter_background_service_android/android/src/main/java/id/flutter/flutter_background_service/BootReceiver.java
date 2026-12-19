package id.flutter.flutter_background_service;

import android.annotation.SuppressLint;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

import androidx.core.content.ContextCompat;


public class BootReceiver extends BroadcastReceiver {
    @SuppressLint("WakelockTimeout")
    @Override
    public void onReceive(Context context, Intent intent) {
        final String action = intent.getAction();
        if (!Intent.ACTION_BOOT_COMPLETED.equals(action) && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(action) && !"android.intent.action.QUICKBOOT_POWERON".equals(action)) return;
        // SafeNetic requires a visible, explicit opt-in before starting.
        // A stale boot/package-replacement configuration must not start the
        // microphone or acquire a CPU wake lock without the user's UI.
        final Config config = new Config(context);
        config.setAutoStartOnBoot(false);
        config.setManuallyStopped(true);
        WatchdogReceiver.remove(context);
    }
}
