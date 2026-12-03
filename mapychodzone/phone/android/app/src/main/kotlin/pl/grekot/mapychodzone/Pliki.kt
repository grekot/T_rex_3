package pl.grekot.mapychodzone

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Kanał „pl.grekot.mapychodzone/pliki”: wczytywanie plików (GPX) bez dodatkowych wtyczek.
 *  - „wybierz”: systemowe okno wyboru pliku (ACTION_OPEN_DOCUMENT); wynik {nazwa, bajty} albo null,
 *  - „otwarty”: plik otwarty z innej aplikacji („Otwórz za pomocą” = ACTION_VIEW, „Udostępnij” =
 *    ACTION_SEND), czekający na odbiór; null, gdy nie ma. Gdy aplikacja już działa, Android woła
 *    po stronie Darta „nowyPlik”, a Dart odbiera plik przez „otwarty”.
 */
class Pliki(private val activity: Activity, komunikator: BinaryMessenger) {
    private val kanal = MethodChannel(komunikator, "pl.grekot.mapychodzone/pliki")
    private val watek = Executors.newSingleThreadExecutor()
    private val glowny = Handler(Looper.getMainLooper())
    private var czekaNaWybor: MethodChannel.Result? = null
    private var otwarty: Uri? = null

    init {
        kanal.setMethodCallHandler { call, result ->
            when (call.method) {
                "wybierz" -> {
                    czekaNaWybor?.success(null)
                    czekaNaWybor = result
                    // GPX nie ma jednego typu MIME (application/gpx+xml, application/octet-stream, text/xml…)
                    val wybor = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*")
                    try {
                        activity.startActivityForResult(wybor, KOD_WYBORU)
                    } catch (e: ActivityNotFoundException) {
                        czekaNaWybor = null
                        result.error("brak", "Telefon nie ma okna wyboru plików", null)
                    }
                }
                "otwarty" -> {
                    val uri = otwarty
                    otwarty = null
                    if (uri == null) result.success(null) else wczytaj(uri, result)
                }
                else -> result.notImplemented()
            }
        }
        przyjmij(activity.intent)
    }

    /** Plik z intencji VIEW/SEND czeka na odbiór przez Darta. Zwraca true, gdy intencja niosła plik. */
    fun przyjmij(intent: Intent?): Boolean {
        if (intent == null) return false
        // ponowne otwarcie z listy ostatnich aplikacji powtarza starą intencję: plik był już wczytany
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> strumien(intent)
            else -> null
        } ?: return false
        otwarty = uri
        kanal.invokeMethod("nowyPlik", null)
        return true
    }

    @Suppress("DEPRECATION")
    private fun strumien(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }

    /** Wynik okna wyboru pliku; true, gdy to nasze okno. */
    fun wynikWyboru(kod: Int, wynik: Int, dane: Intent?): Boolean {
        if (kod != KOD_WYBORU) return false
        val result = czekaNaWybor ?: return true
        czekaNaWybor = null
        val uri = dane?.data
        if (wynik != Activity.RESULT_OK || uri == null) result.success(null) else wczytaj(uri, result)
        return true
    }

    private fun wczytaj(uri: Uri, result: MethodChannel.Result) {
        watek.execute {
            try {
                val nazwa = nazwa(uri)
                val bajty = activity.contentResolver.openInputStream(uri)?.use { we ->
                    val wy = ByteArrayOutputStream()
                    val bufor = ByteArray(64 * 1024)
                    while (true) {
                        val n = we.read(bufor)
                        if (n < 0) break
                        wy.write(bufor, 0, n)
                        if (wy.size() > MAKS_ROZMIAR) throw IllegalStateException("Plik jest za duży (ponad 30 MB)")
                    }
                    wy.toByteArray()
                } ?: throw IllegalStateException("Nie da się otworzyć pliku")
                glowny.post { result.success(mapOf("nazwa" to nazwa, "bajty" to bajty)) }
            } catch (e: Throwable) {
                glowny.post { result.error("odczyt", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun nazwa(uri: Uri): String? {
        try {
            activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { k ->
                if (k.moveToFirst() && !k.isNull(0)) return k.getString(0)
            }
        } catch (e: Exception) {
            // np. file:// albo dostawca bez nazw: nazwa z adresu
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    fun zamknij() {
        kanal.setMethodCallHandler(null)
        watek.shutdown()
    }

    private companion object {
        const val KOD_WYBORU = 43
        const val MAKS_ROZMIAR = 30 * 1024 * 1024
    }
}
