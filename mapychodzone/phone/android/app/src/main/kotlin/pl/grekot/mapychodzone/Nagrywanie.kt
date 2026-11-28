package pl.grekot.mapychodzone

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.IBinder
import android.os.Looper
import java.io.File
import java.io.FileWriter

/**
 * Nagrywanie wędrówki w tle: usługa pierwszoplanowa z powiadomieniem (wymóg Androida dla GPS przy
 * wygaszonym ekranie). Pozycje z GPS co sekundę trafiają do pliku `slad_biezacy.csv` w katalogu
 * aplikacji (wiersz: `ms;lat;lon;wysokość;dokładność`), więc nic nie ginie, gdy system zamknie
 * aplikację, a usługa żyje dalej. Gdy aplikacja jest otwarta, każda pozycja idzie też do Darta
 * ([sluchacz], kanał zdarzeń „pozycje” w MainActivity) – na niej działa nawigacja.
 */
class Nagrywanie : Service(), LocationListener {
    companion object {
        const val STOP = "pl.grekot.mapychodzone.STOP"
        private const val KANAL = "nagrywanie"
        private const val POWIADOMIENIE = 7

        @Volatile
        var trwa = false
            private set

        /** Odbiorca pozycji w Darcie (ustawia MainActivity, gdy aplikacja słucha). */
        @Volatile
        var sluchacz: ((String) -> Unit)? = null

        fun plik(kontekst: Context) = File(kontekst.filesDir, "slad_biezacy.csv")
    }

    private var lokalizacja: LocationManager? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!trwa) zacznij()
        // system może usługę zamknąć i uruchomić ponownie (bez intencji): nagrywa dalej do tego samego pliku
        return START_STICKY
    }

    private fun zacznij() {
        val menedzer = getSystemService(NotificationManager::class.java)
        menedzer.createNotificationChannel(
            NotificationChannel(KANAL, "Nagrywanie wędrówki", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Widoczne, gdy aplikacja zapisuje ślad wędrówki z GPS"
            },
        )
        val otworz = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val powiadomienie = Notification.Builder(this, KANAL)
            .setContentTitle("MapyChodzone nagrywa wędrówkę")
            .setContentText("GPS zapisuje ślad także przy wygaszonym ekranie")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true)
            .setContentIntent(otworz)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(POWIADOMIENIE, powiadomienie, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(POWIADOMIENIE, powiadomienie)
        }
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            stopSelf()
            return
        }
        val lm = getSystemService(LocationManager::class.java)
        lokalizacja = lm
        lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, this, Looper.getMainLooper())
        trwa = true
    }

    override fun onLocationChanged(l: Location) {
        val wiersz = buildString {
            append(l.time).append(';').append(l.latitude).append(';').append(l.longitude).append(';')
            if (l.hasAltitude()) append(l.altitude)
            append(';')
            if (l.hasAccuracy()) append(l.accuracy)
        }
        try {
            FileWriter(plik(this), true).use { it.write(wiersz + "\n") }
        } catch (_: Exception) {
            // pełna pamięć: pozycja przepada, nagrywanie trwa
        }
        sluchacz?.invoke(wiersz)
    }

    override fun onDestroy() {
        lokalizacja?.removeUpdates(this)
        trwa = false
        super.onDestroy()
    }
}
