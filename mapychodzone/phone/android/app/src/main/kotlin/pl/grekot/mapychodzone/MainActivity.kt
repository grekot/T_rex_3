package pl.grekot.mapychodzone

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Kanały do Androida bez dodatkowych wtyczek:
 *  - „pl.grekot.mapychodzone/urzadzenie”: prywatny katalog aplikacji, zgoda na lokalizację,
 *    ekran nie gaśnie, wibracja (nawigacja), nagrywanie wędrówki (usługa [Nagrywanie]),
 *  - „pl.grekot.mapychodzone/pozycje”: pozycje z usługi nagrywania na żywo (zdarzenia),
 *  - „pl.grekot.mapychodzone/trasy”: wyznaczanie tras przez BRouter (Trasy.kt) w osobnym wątku,
 *  - „pl.grekot.mapychodzone/pliki”: wczytywanie plików GPX (Pliki.kt).
 */
class MainActivity : FlutterActivity() {
    private var czekaNaZgode: MethodChannel.Result? = null
    private val watekTras = Executors.newSingleThreadExecutor()
    private val glowny = Handler(Looper.getMainLooper())
    private var pliki: Pliki? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val komunikator = flutterEngine.dartExecutor.binaryMessenger
        pliki = Pliki(this, komunikator)

        MethodChannel(komunikator, "pl.grekot.mapychodzone/urzadzenie").setMethodCallHandler { call, result ->
            when (call.method) {
                "katalog" -> result.success(filesDir.absolutePath)
                "maZgodeLokalizacji" -> result.success(maZgodeLokalizacji())
                "poprosOLokalizacje" -> {
                    if (maZgodeLokalizacji()) {
                        result.success(true)
                    } else {
                        czekaNaZgode?.success(false)
                        czekaNaZgode = result
                        requestPermissions(
                            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                            KOD_LOKALIZACJA,
                        )
                    }
                }
                "bateriaBezOgraniczen" -> {
                    val pm = getSystemService(POWER_SERVICE) as PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "poprosOBaterie" -> {
                    // systemowe okno „Zezwolić na działanie w tle bez ograniczeń?”
                    try {
                        startActivity(
                            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        // telefon bez tego okna: lista aplikacji w ustawieniach baterii
                        try {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            result.success(true)
                        } catch (e2: Exception) {
                            result.success(false)
                        }
                    }
                }
                "ekranWlaczony" -> {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                "nagrywanieStart" -> {
                    if (!maZgodeLokalizacji()) {
                        result.success(false)
                    } else {
                        // Android 13+: bez zgody na powiadomienia usługa działa, tylko nie widać powiadomienia
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), KOD_POWIADOMIENIA)
                        }
                        startForegroundService(Intent(this, Nagrywanie::class.java))
                        result.success(true)
                    }
                }
                "nagrywanieStop" -> {
                    startService(Intent(this, Nagrywanie::class.java).setAction(Nagrywanie.STOP))
                    result.success(null)
                }
                "nagrywanieTrwa" -> result.success(Nagrywanie.trwa)
                "sladBiezacy" -> {
                    val plik = Nagrywanie.plik(this)
                    result.success(if (plik.exists()) plik.readText() else "")
                }
                "sladWyczysc" -> {
                    Nagrywanie.plik(this).delete()
                    result.success(null)
                }
                "wibruj" -> {
                    // wzór: [przerwa, drganie, przerwa, drganie, …] w milisekundach
                    val wzor = call.argument<List<Int>>("wzor")?.map { it.toLong() }?.toLongArray()
                    if (wzor != null && wzor.isNotEmpty()) wibrator().vibrate(VibrationEffect.createWaveform(wzor, -1))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(komunikator, "pl.grekot.mapychodzone/pozycje").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    Nagrywanie.sluchacz = { wiersz -> glowny.post { sink.success(wiersz) } }
                }

                override fun onCancel(arguments: Any?) {
                    Nagrywanie.sluchacz = null
                }
            },
        )

        MethodChannel(komunikator, "pl.grekot.mapychodzone/trasy").setMethodCallHandler { call, result ->
            when (call.method) {
                "oblicz" -> {
                    val segmenty = call.argument<String>("segmenty")
                    val profil = call.argument<String>("profil")
                    val punkty = call.argument<List<List<Double>>>("punkty")
                    val parametry = call.argument<Map<String, String>>("parametry") ?: emptyMap()
                    val czasMs = (call.argument<Int>("czasMs") ?: 60_000).toLong()
                    val nogos = call.argument<String>("nogos") ?: ""
                    if (segmenty == null || profil == null || punkty == null) {
                        result.error("argumenty", "Brak segmentów, profilu albo punktów", null)
                        return@setMethodCallHandler
                    }
                    watekTras.execute {
                        try {
                            val geojson = Trasy.oblicz(segmenty, profil, punkty, parametry, czasMs, nogos)
                            glowny.post { result.success(geojson) }
                        } catch (e: Throwable) {
                            glowny.post { result.error("brouter", e.message ?: e.javaClass.simpleName, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun wibrator(): Vibrator =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(VIBRATOR_SERVICE) as Vibrator
        }

    private fun maZgodeLokalizacji(): Boolean =
        checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == KOD_LOKALIZACJA) {
            czekaNaZgode?.success(maZgodeLokalizacji())
            czekaNaZgode = null
        }
    }

    // plik GPX otwarty z innej aplikacji, gdy MapyChodzone już działa (launchMode singleTop)
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (pliki?.przyjmij(intent) == true) setIntent(intent)
    }

    @Deprecated("startActivityForResult: okno wyboru pliku (Pliki.kt)")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (pliki?.wynikWyboru(requestCode, resultCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        pliki?.zamknij()
        Nagrywanie.sluchacz = null
        watekTras.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val KOD_LOKALIZACJA = 41
        const val KOD_POWIADOMIENIA = 42
    }
}
