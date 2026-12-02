package com.afu.afudesk

import android.os.Build
import android.os.Bundle
import android.content.ClipboardManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.Process
import android.system.Os
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private val pressed = mutableSetOf<String>()
    private var axes = floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f)
    private var kolVibrator: Vibrator? = null
    private var pendingApk: File? = null
    private var googleHesap: GoogleHesap? = null
    private var mikrofonIzni: MethodChannel.Result? = null
    private var sesAkisi: EventChannel.EventSink? = null
    private var kayit: AudioRecord? = null
    private var sesIsci: Thread? = null
    @Volatile private var sesCalisiyor = false
    @Volatile private var sesNesli = 0
    private var gorselKanal: MethodChannel? = null
    private var gorselHazir = false
    private val bekleyenGorseller = mutableListOf<String>()
    private val gorselIsci = Executors.newSingleThreadExecutor()
    // Mikrofon aç/kapat sırası: eski kayıt bırakılmadan yenisi açılmaz, UI thread beklemez.
    private val sesIsleri = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!paylasimKlasoruTemizlendi) {
            paylasimKlasoruTemizlendi = true
            // Önceki süreçten kalan paylaşım kopyaları; tek iş parçacığı yeni kopyadan önce siler.
            gorselIsci.execute {
                File(cacheDir, "paylasilan_gorseller").listFiles()?.forEach { it.delete() }
            }
        }
        paylasilanGorseliAl(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (googleHesap?.onNewIntent(intent) == true) return
        paylasilanGorseliAl(intent)
    }

    private fun paylasilanGorseliAl(gelen: Intent?) {
        if (gelen?.action != Intent.ACTION_SEND || gelen.type?.startsWith("image/") != true) return
        val uri = try {
            if (Build.VERSION.SDK_INT >= 33) {
                gelen.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                gelen.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
        } catch (_: RuntimeException) {
            gorselUyarisi("Görsel açılamadı. Galeriden yeniden paylaş.")
            return
        }
        // Aynı Activity yeniden oluşursa eski paylaşımı tekrar gönderme.
        gelen.removeExtra(Intent.EXTRA_STREAM)
        if (uri?.scheme != "content") {
            gorselUyarisi("Görsel açılamadı. Galeriden yeniden paylaş.")
            return
        }
        gorselIsci.execute {
            var hedef: File? = null
            try {
                val klasor = File(cacheDir, "paylasilan_gorseller").apply { mkdirs() }
                // Adı/uzantıyı dışarıdan alma; dosya imzasından belirle.
                val gecici = File.createTempFile("gorsel_", ".tmp", klasor)
                hedef = gecici
                contentResolver.openInputStream(uri).use { kaynak ->
                    requireNotNull(kaynak)
                    gecici.outputStream().use { cikti ->
                        val tampon = ByteArray(64 * 1024)
                        var toplam = 0L
                        while (true) {
                            val n = kaynak.read(tampon)
                            if (n < 0) break
                            toplam += n
                            require(toplam <= 20L * 1024 * 1024) { "boyut" }
                            cikti.write(tampon, 0, n)
                        }
                    }
                }
                val baslik = ByteArray(12)
                val n = gecici.inputStream().use { it.read(baslik) }
                val uzanti = when {
                    n >= 8 && baslik.take(8).toByteArray().contentEquals(
                        byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)) -> "png"
                    n >= 3 && baslik[0] == 0xff.toByte() && baslik[1] == 0xd8.toByte() && baslik[2] == 0xff.toByte() -> "jpg"
                    n >= 12 && String(baslik, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                        String(baslik, 8, 4, Charsets.US_ASCII) == "WEBP" -> "webp"
                    else -> throw IllegalArgumentException("bicim")
                }
                val dosya = File(klasor, gecici.nameWithoutExtension + "." + uzanti)
                check(gecici.renameTo(dosya))
                hedef = dosya
                runOnUiThread {
                    if (gorselHazir) gorselKanal?.invokeMethod("gorsel", dosya.absolutePath)
                    else bekleyenGorseller.add(dosya.absolutePath)
                }
            } catch (e: Exception) {
                hedef?.delete()
                val mesaj = when (e.message) {
                    "boyut" -> "Görsel çok büyük. 20 MB'den küçük bir görsel seç."
                    "bicim" -> "Görsel desteklenmiyor. PNG, JPG veya WebP seç."
                    else -> "Görsel açılamadı. Galeriden yeniden paylaş."
                }
                runOnUiThread { gorselUyarisi(mesaj) }
            }
        }
    }

    private fun gorselUyarisi(mesaj: String) {
        android.widget.Toast.makeText(this, mesaj, android.widget.Toast.LENGTH_LONG).show()
    }

    private fun eskiKaydiDurdur() {
        val eski = kayit
        val isci = sesIsci
        kayit = null
        sesIsci = null
        // stop() bekleyen read'i bitirir; işçi kendi kaydını bırakır.
        try { eski?.stop() } catch (_: Exception) { }
        try { isci?.join(500) } catch (_: InterruptedException) { }
    }

    private fun mikrofonDurdur() {
        sesNesli++
        sesCalisiyor = false
        try {
            sesIsleri.execute { eskiKaydiDurdur() }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            // onDestroy sonrası çağrıda executor kapanmış olabilir.
        }
    }

    private fun mikrofonBaslat(result: MethodChannel.Result) {
        if (sesCalisiyor) { result.success(null); return }
        check(sesAkisi != null)
        sesCalisiyor = true
        val nesil = ++sesNesli
        try {
            sesIsleri.execute {
                eskiKaydiDurdur()
                if (sesNesli != nesil) { runOnUiThread { result.success(null) }; return@execute }
                val yeni: AudioRecord
                try {
                    val tampon = maxOf(2560, AudioRecord.getMinBufferSize(16000,
                        AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT))
                    yeni = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                        16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, tampon)
                    try {
                        check(yeni.state == AudioRecord.STATE_INITIALIZED)
                        yeni.startRecording()
                        check(yeni.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                    } catch (e: Exception) { yeni.release(); throw e }
                } catch (_: Exception) {
                    runOnUiThread {
                        if (sesNesli == nesil) sesCalisiyor = false
                        result.error("mikrofon", "Mikrofon açılamadı. Yeniden basılı tut.", null)
                    }
                    return@execute
                }
                if (sesNesli != nesil) {
                    // Açılırken durduruldu: işçi başlatmadan kaydı bırak.
                    try { yeni.stop() } catch (_: Exception) { }
                    yeni.release()
                    runOnUiThread { result.success(null) }
                    return@execute
                }
                val isci = Thread({
                    try {
                        var parca = ByteArray(640)
                        var dolu = 0
                        while (sesCalisiyor && sesNesli == nesil) {
                            val n = yeni.read(parca, dolu, 640 - dolu)
                            if (n <= 0) break
                            dolu += n
                            if (dolu == 640) {
                                val hazir = parca
                                runOnUiThread {
                                    if (sesNesli == nesil && sesCalisiyor) sesAkisi?.success(hazir)
                                }
                                parca = ByteArray(640)
                                dolu = 0
                            }
                        }
                    } catch (_: Exception) {
                        // Report on the platform thread below, never crash the audio worker.
                    } finally {
                        yeni.release()
                        runOnUiThread {
                            if (sesNesli == nesil && sesCalisiyor) {
                                sesCalisiyor = false
                                sesAkisi?.error("mikrofon", "Mikrofon durdu. Yeniden basılı tut.", null)
                            }
                        }
                    }
                }, "AfuDesk-mikrofon").also { it.start() }
                kayit = yeni
                sesIsci = isci
                runOnUiThread { result.success(null) }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            if (sesNesli == nesil) sesCalisiyor = false
            result.error("mikrofon", "Mikrofon açılamadı. Yeniden basılı tut.", null)
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 805) {
            mikrofonIzni?.success(grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED)
            mikrofonIzni = null
        }
    }

    override fun onPause() {
        mikrofonDurdur()
        googleHesap?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        googleHesap?.onResume()
    }

    private fun moonlightIntent(): Intent? =
        packageManager.getLaunchIntentForPackage("com.limelight")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/oyun")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "kurulu" -> result.success(moonlightIntent() != null)
                    "baslat" -> {
                        val baslat = moonlightIntent()
                        val acildi = if (baslat == null) false else try {
                            startActivity(baslat)
                            true
                        } catch (_: ActivityNotFoundException) {
                            false
                        } catch (_: SecurityException) {
                            false
                        }
                        result.success(acildi)
                    }
                    else -> result.notImplemented()
                }
            }
        gorselKanal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/gorsel").also { kanal ->
            kanal.setMethodCallHandler { call, result ->
                if (call.method == "bekleyenleriAl") {
                    gorselHazir = true
                    result.success(bekleyenGorseller.toList())
                    bekleyenGorseller.clear()
                } else result.notImplemented()
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/mikrofon/ses")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink) { sesAkisi = sink }
                override fun onCancel(args: Any?) { mikrofonDurdur(); sesAkisi = null }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/mikrofon")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "izin" -> {
                            if (Build.VERSION.SDK_INT < 23 || checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else if (mikrofonIzni != null) result.success(false)
                            else {
                                mikrofonIzni = result
                                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 805)
                            }
                        }
                        "baslat" -> mikrofonBaslat(result)
                        "durdur" -> { mikrofonDurdur(); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("mikrofon", "Mikrofon açılamadı. Yeniden basılı tut.", null)
                }
            }
        googleHesap = GoogleHesap(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/google")
            .setMethodCallHandler { call, result -> googleHesap!!.handle(call, result) }
        GoogleSecureStorage(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/guncelle").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "surum" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "ayarOku" -> result.success(getSharedPreferences("afudesk_ayarlar", MODE_PRIVATE).getString(call.arguments as String, null))
                    "ayarYaz" -> {
                        val args = call.arguments as Map<*, *>
                        getSharedPreferences("afudesk_ayarlar", MODE_PRIVATE).edit()
                            .putString(args["anahtar"] as String, args["deger"] as String).apply()
                        result.success(null)
                    }
                    "klasor" -> result.success(File(cacheDir, "updates").apply { mkdirs() }.absolutePath)
                    "kur" -> {
                        val apk = File(call.arguments as String).canonicalFile
                        require(apk.parentFile == File(cacheDir, "updates").canonicalFile && apk.name == "AfuDesk.apk" && apk.exists())
                        pendingApk = apk
                        bekleyenApkKaydet(apk)
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")), 804)
                        } else installUpdate(apk)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) { result.error("update", "Güncelleme kurulamadı. Yeniden dene.", null) }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/paylas")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "metin" -> {
                            val intent = Intent(Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                            startActivity(Intent.createChooser(intent, "AfuDesk'i paylaş"))
                            result.success(null)
                        }
                        "apk" -> {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val version = info.versionName ?: "bilinmiyor"
                            val folder = File(cacheDir, "paylas").apply { mkdirs() }
                            val apk = File(folder, "AfuDesk-$version.apk")
                            File(applicationInfo.sourceDir).copyTo(apk, overwrite = true)
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                            val intent = Intent(Intent.ACTION_SEND).setType("application/vnd.android.package-archive")
                                .putExtra(Intent.EXTRA_STREAM, uri)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            startActivity(Intent.createChooser(intent, "AfuDesk APK'sını paylaş"))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) { result.error("paylas", "Paylaşım açılamadı. Yeniden dene.", null) }
            }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/kol")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "vibrate") {
                val duration = (call.argument<Int>("duration") ?: 35).toLong().coerceIn(1L, 500L)
                val vibrator = if (Build.VERSION.SDK_INT >= 31) getSystemService(android.os.VibratorManager::class.java).defaultVibrator else getSystemService(Vibrator::class.java)
                if (Build.VERSION.SDK_INT >= 26) vibrator.vibrate(VibrationEffect.createOneShot(duration, VibrationEffect.DEFAULT_AMPLITUDE)) else vibrator.vibrate(duration)
                kolVibrator?.takeIf { it.hasVibrator() }?.let {
                    if (Build.VERSION.SDK_INT >= 26) it.vibrate(VibrationEffect.createOneShot(duration, VibrationEffect.DEFAULT_AMPLITUDE)) else it.vibrate(duration)
                }
                result.success(null)
            } else if (call.method == "veriKlasoru") {
                // Kalıcı cihaz kimliği ve kayıtlı cihazlar (uygulamaya özel klasör).
                result.success(filesDir.absolutePath)
            } else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "afudesk/pano")
            .setMethodCallHandler { call, result ->
                if (call.method == "gorselAl") {
                    // Pano UI thread'de okunur; çözme/sıkıştırma arka planda.
                    val uri: Uri? = try {
                        (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                            .primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
                    } catch (_: Exception) { null }
                    val yetki = uri?.authority
                    if (uri == null ||
                        uri.scheme != "content" ||
                        yetki.isNullOrEmpty() ||
                        yetki == packageName ||
                        yetki.startsWith("$packageName.")
                    ) {
                        result.success(null); return@setMethodCallHandler
                    }
                    try {
                        gorselIsci.execute {
                            val veri = try {
                                panoGorselOku(uri)
                            } catch (_: OutOfMemoryError) {
                                null
                            } catch (_: Exception) {
                                null
                            }
                            runOnUiThread { result.success(veri) }
                        }
                    } catch (_: java.util.concurrent.RejectedExecutionException) {
                        result.success(null)
                    }
                } else result.notImplemented()
            }
    }

    private fun ozelDizinIciMi(yol: String): Boolean {
        val ozelKokler = listOfNotNull(
            applicationInfo.dataDir,
            filesDir?.absolutePath,
            cacheDir?.absolutePath,
            externalCacheDir?.absolutePath,
            getExternalFilesDir(null)?.absolutePath
        )
        val temiz = try { File(yol).canonicalPath } catch (_: Exception) { yol }
        return ozelKokler.any { kok ->
            val temizKok = try { File(kok).canonicalPath } catch (_: Exception) { kok }
            temiz == temizKok || temiz.startsWith("$temizKok${File.separator}")
        }
    }

    private fun panoKaynaginiOku(uri: Uri, ustSinirBayt: Int): ByteArray? {
        return contentResolver.openAssetFileDescriptor(uri, "r")?.use { afd ->
            val pfd = afd.parcelFileDescriptor ?: return null
            if (Os.fstat(pfd.fileDescriptor).st_uid == Process.myUid()) return null
            val gercekYol = try { Os.readlink("/proc/self/fd/${pfd.fd}") } catch (_: Exception) { null }
            if (gercekYol != null && gercekYol.startsWith("/") && ozelDizinIciMi(gercekYol)) {
                return null
            }
            if (afd.declaredLength > ustSinirBayt) return null
            afd.createInputStream().use { kaynak ->
                val cikti = ByteArrayOutputStream()
                val tampon = ByteArray(64 * 1024)
                var toplam = 0
                while (true) {
                    val n = kaynak.read(tampon)
                    if (n < 0) break
                    toplam += n
                    require(toplam <= ustSinirBayt)
                    cikti.write(tampon, 0, n)
                }
                cikti.toByteArray().takeIf { it.isNotEmpty() }
            }
        }
    }

    private fun panoGorselOku(uri: Uri): ByteArray? {
        val ustSinirBayt = 20 * 1024 * 1024
        val ustSinirKenar = 4096
        val kaynakVeri = panoKaynaginiOku(uri, ustSinirBayt) ?: return null
        val bitmap: Bitmap = if (Build.VERSION.SDK_INT >= 28) {
            ImageDecoder.decodeBitmap(
                ImageDecoder.createSource(ByteBuffer.wrap(kaynakVeri))
            ) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val g = info.size.width
                val y = info.size.height
                require(g > 0 && y > 0)
                if (g > ustSinirKenar || y > ustSinirKenar) {
                    val oran = minOf(
                        ustSinirKenar.toDouble() / g,
                        ustSinirKenar.toDouble() / y
                    )
                    decoder.setTargetSize(
                        (g * oran).toInt().coerceAtLeast(1),
                        (y * oran).toInt().coerceAtLeast(1)
                    )
                }
            }
        } else {
            val olcu = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(kaynakVeri, 0, kaynakVeri.size, olcu)
            val g = olcu.outWidth
            val y = olcu.outHeight
            if (g <= 0 || y <= 0) return null
            var ornek = 1
            while (g / ornek > ustSinirKenar * 2 || y / ornek > ustSinirKenar * 2) {
                ornek *= 2
            }
            val ham = BitmapFactory.decodeByteArray(
                kaynakVeri,
                0,
                kaynakVeri.size,
                BitmapFactory.Options().apply { inSampleSize = ornek }
            ) ?: return null
            if (ham.width > ustSinirKenar || ham.height > ustSinirKenar) {
                val oran = minOf(
                    ustSinirKenar.toDouble() / ham.width,
                    ustSinirKenar.toDouble() / ham.height
                )
                val kucuk = Bitmap.createScaledBitmap(
                    ham,
                    (ham.width * oran).toInt().coerceAtLeast(1),
                    (ham.height * oran).toInt().coerceAtLeast(1),
                    true
                )
                if (kucuk !== ham) ham.recycle()
                kucuk
            } else {
                ham
            }
        }
        try {
            val cikti = ByteArrayOutputStream()
            val sinirli = object : OutputStream() {
                override fun write(b: Int) {
                    require(cikti.size() + 1 <= ustSinirBayt)
                    cikti.write(b)
                }
                override fun write(b: ByteArray, off: Int, len: Int) {
                    require(len >= 0 && cikti.size().toLong() + len <= ustSinirBayt)
                    cikti.write(b, off, len)
                }
            }
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, sinirli)) return null
            return cikti.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    override fun onDestroy() {
        gorselIsci.shutdown()
        mikrofonDurdur()
        sesIsleri.shutdown()
        mikrofonIzni?.success(false)
        mikrofonIzni = null
        googleHesap?.close()
        super.onDestroy()
    }

    private fun installUpdate(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        pendingApk = null
        bekleyenApkKaydet(null)
    }

    // Kurulum izni ekranındayken Activity yeniden oluşturulabilir; yol + SHA kalıcı saklanır.
    private fun apkSha256(f: File): String {
        val md = java.security.MessageDigest.getInstance("SHA-256")
        f.inputStream().use { girdi ->
            val tampon = ByteArray(8192)
            while (true) {
                val n = girdi.read(tampon)
                if (n < 0) break
                md.update(tampon, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun bekleyenApkKaydet(apk: File?) {
        val duzenle = getSharedPreferences("afudesk_kurulum", MODE_PRIVATE).edit()
        if (apk == null) duzenle.remove("apkYol").remove("apkSha")
        else duzenle.putString("apkYol", apk.absolutePath).putString("apkSha", apkSha256(apk))
        duzenle.apply()
    }

    private fun bekleyenApkOku(): File? {
        val kayit = getSharedPreferences("afudesk_kurulum", MODE_PRIVATE)
        val yol = kayit.getString("apkYol", null) ?: return null
        val sha = kayit.getString("apkSha", null) ?: return null
        return try {
            val apk = File(yol).canonicalFile
            if (apk.parentFile == File(cacheDir, "updates").canonicalFile && apk.name == "AfuDesk.apk" &&
                apk.exists() && apkSha256(apk) == sha) apk else null
        } catch (_: Exception) { null }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        googleHesap?.onActivityResult(requestCode, data)
        if (requestCode == 804) {
            val apk = pendingApk ?: bekleyenApkOku()
            pendingApk = null
            bekleyenApkKaydet(null)
            if (apk != null && Build.VERSION.SDK_INT >= 26 && packageManager.canRequestPackageInstalls()) {
                try { installUpdate(apk) } catch (_: Exception) {
                    android.widget.Toast.makeText(this, "Güncelleme kurulamadı. Yeniden dene.", android.widget.Toast.LENGTH_LONG).show()
                }
            } else android.widget.Toast.makeText(this, "Kurulum izni verilmedi. Güncelle düğmesine yeniden dokun.", android.widget.Toast.LENGTH_LONG).show()
        }
    }

    private fun taninanTusu(code: Int): String? = when (code) {
        KeyEvent.KEYCODE_DPAD_UP -> "up"; KeyEvent.KEYCODE_DPAD_DOWN -> "down"
        KeyEvent.KEYCODE_DPAD_LEFT -> "left"; KeyEvent.KEYCODE_DPAD_RIGHT -> "right"
        KeyEvent.KEYCODE_BUTTON_A -> "a"; KeyEvent.KEYCODE_BUTTON_B -> "b"
        KeyEvent.KEYCODE_BUTTON_X -> "x"; KeyEvent.KEYCODE_BUTTON_Y -> "y"
        KeyEvent.KEYCODE_BUTTON_L1 -> "lb"; KeyEvent.KEYCODE_BUTTON_R1 -> "rb"
        KeyEvent.KEYCODE_BUTTON_L2 -> "lt"; KeyEvent.KEYCODE_BUTTON_R2 -> "rt"
        KeyEvent.KEYCODE_BUTTON_START -> "start"; KeyEvent.KEYCODE_BUTTON_SELECT -> "back"
        KeyEvent.KEYCODE_BUTTON_THUMBL -> "leftStick"; KeyEvent.KEYCODE_BUTTON_THUMBR -> "rightStick"
        else -> null
    }

    private fun gonderKol(e: MotionEvent) {
        axes = floatArrayOf(
            e.getAxisValue(MotionEvent.AXIS_X), e.getAxisValue(MotionEvent.AXIS_Y),
            e.getAxisValue(MotionEvent.AXIS_Z).takeIf { it != 0f } ?: e.getAxisValue(MotionEvent.AXIS_RX),
            e.getAxisValue(MotionEvent.AXIS_RZ).takeIf { it != 0f } ?: e.getAxisValue(MotionEvent.AXIS_RY),
            maxOf(e.getAxisValue(MotionEvent.AXIS_LTRIGGER), e.getAxisValue(MotionEvent.AXIS_BRAKE)).coerceIn(0f, 1f),
            maxOf(e.getAxisValue(MotionEvent.AXIS_RTRIGGER), e.getAxisValue(MotionEvent.AXIS_GAS)).coerceIn(0f, 1f)
        )
        val hatX = e.getAxisValue(MotionEvent.AXIS_HAT_X)
        val hatY = e.getAxisValue(MotionEvent.AXIS_HAT_Y)
        for (d in listOf("up", "down", "left", "right")) pressed.remove("axis:$d")
        if (hatY < -0.5f) pressed.add("axis:up"); if (hatY > 0.5f) pressed.add("axis:down")
        if (hatX < -0.5f) pressed.add("axis:left"); if (hatX > 0.5f) pressed.add("axis:right")
        bildirKol()
    }

    private fun bildirKol() {
        if (!::channel.isInitialized) return
        val names = pressed.map { it.removePrefix("axis:") }.distinct()
        channel.invokeMethod("kol", mapOf("keys" to names, "lx" to axes[0], "ly" to axes[1], "rx" to axes[2], "ry" to axes[3], "lt" to axes[4], "rt" to axes[5]))
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val tus = taninanTusu(event.keyCode)
        val oyunKolu = event.isFromSource(InputDevice.SOURCE_GAMEPAD) || event.isFromSource(InputDevice.SOURCE_JOYSTICK)
        if (tus != null && oyunKolu) {
            kolVibrator = event.device?.vibrator
            if (event.action == KeyEvent.ACTION_DOWN) pressed.add(tus) else if (event.action == KeyEvent.ACTION_UP) pressed.remove(tus)
            bildirKol()
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (event.action == MotionEvent.ACTION_MOVE && ((event.device?.sources ?: 0) and InputDevice.SOURCE_JOYSTICK) != 0) {
            kolVibrator = event.device?.vibrator
            gonderKol(event)
            return true
        }
        return super.dispatchGenericMotionEvent(event)
    }

    companion object {
        // Süreç başına bir kez: Activity yeniden oluşunca bekleyen paylaşımlar silinmesin.
        private var paylasimKlasoruTemizlendi = false
    }
}
