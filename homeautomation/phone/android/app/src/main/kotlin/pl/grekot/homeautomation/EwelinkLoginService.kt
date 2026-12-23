package pl.grekot.homeautomation

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/// Logowanie do eWeLink (lib/data/ewelink_login.dart): aplikacja czeka na 127.0.0.1 na odpowiedź z przeglądarki.
/// Bez usługi pierwszoplanowej Android uśpiłby ją albo odciął od sieci, a kod logowania jest ważny 30 s.
/// Usługa żyje tylko na czas logowania.
class EwelinkLoginService : Service() {
    companion object {
        private const val CHANNEL_ID = "ewelink_login"
        private const val NOTIFICATION_ID = 0x45574c4b

        /// Trochę dłużej niż limit logowania w Darcie (5 min) - gdyby aplikacja zniknęła bez `close`.
        private const val MAX_MS = 6 * 60 * 1000L

        /// Strona w karcie przeglądarki nad aplikacją (Custom Tab - sam dodatek, bez biblioteki).
        fun open(activity: Activity, url: String): Boolean {
            val service = Intent(activity, EwelinkLoginService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    activity.startForegroundService(service)
                } else {
                    activity.startService(service)
                }
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW, Uri.parse(url)).putExtras(
                        Bundle().apply { putBinder("android.support.customtabs.extra.SESSION", null) },
                    ),
                )
                true
            } catch (_: Exception) {
                activity.stopService(service)
                false
            }
        }

        /// Koniec logowania. Po udanym aplikacja wraca na wierzch i zamyka kartę (gdy system na to pozwoli).
        fun close(activity: Activity, ok: Boolean) {
            if (ok) {
                try {
                    activity.startActivity(
                        Intent(activity, MainActivity::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                    )
                } catch (_: Exception) {
                    // użytkownik wróci sam - mówi o tym strona
                }
            }
            activity.stopService(Intent(activity, EwelinkLoginService::class.java))
        }
    }

    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        goForeground()
        main.removeCallbacksAndMessages(null)
        main.postDelayed({ stopSelf() }, MAX_MS)
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    private fun goForeground() {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Logowanie do eWeLink", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_widget_bulb)
            .setContentTitle("Czekam na logowanie do eWeLink")
            .setContentIntent(
                PendingIntent.getActivity(
                    this,
                    0,
                    Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                    PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }
}
