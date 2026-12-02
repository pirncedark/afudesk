package com.afu.afudesk

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.accounts.Account
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import com.google.android.gms.common.api.ApiException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection

/** Yalnız platform sınırı. Dönen ID token Rust/JWKS doğrulamasından geçmeden
 * hesap veya onaysız bağlantı sayılmaz; yalnızca Android refresh_token
 * GoogleGuvenliDepo (AndroidKeyStore AES-GCM) içinde saklanır ve tokenlar loglanmaz. */
class GoogleHesap(private val activity: FlutterActivity) {
    private class SilentResolutionRequired : Exception()

    private data class PendingAuth(
        val generation: Long,
        val clientId: String,
        val redirectScheme: String,
        val redirectUri: String,
        val codeVerifier: String,
        val state: String,
        val startedAtMs: Long,
        val result: MethodChannel.Result,
        var browserOpened: Boolean = false
    )

    private companion object {
        // Accessed on the main thread, retained across Activity recreation.
        var pendingRotation: String? = null
    }

    private val depo = GoogleGuvenliDepo(activity)
    private val manager = CredentialManager.create(activity)
    private val mainExecutor = ContextCompat.getMainExecutor(activity)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool()
    private val secureRandom = SecureRandom()

    private var generation = 0L
    private var pending: PendingAuth? = null
    private var inFlightResult: MethodChannel.Result? = null
    private var inFlightSilent = false
    private var resumeCancelRunnable: Runnable? = null

    private fun activeClientId(): String = BuildConfig.GOOGLE_ANDROID_CLIENT_ID

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "ayarlar" -> result.success(
                    mapOf(
                        "webClientId" to BuildConfig.GOOGLE_WEB_CLIENT_ID,
                        "androidClientId" to activeClientId()
                    )
                )
                "giris" -> {
                    val sessiz = call.argument<Boolean>("sessiz") ?: false
                    if (!sessiz && pending == null && inFlightResult != null && inFlightSilent) {
                        cancelActive("G1")
                    }
                    if (pending != null || inFlightResult != null) {
                        fail(result)
                        return
                    }
                    val requestGeneration = ++generation
                    val nonce = requireNotNull(call.argument<String>("nonce"))
                    require(nonce.length in 43..256)
                    val clientId = activeClientId()
                    if (!clientId.endsWith(".apps.googleusercontent.com") || clientId.any { it.isWhitespace() }) {
                        fail(result, code = "G2")
                        return
                    }
                    when (googleGirisYolu(sessiz)) {
                        GoogleGirisYolu.YEREL_SESSIZ -> {
                            inFlightResult = result
                            inFlightSilent = true
                            yerelGiris(requestGeneration, nonce, true, result)
                            return
                        }
                        GoogleGirisYolu.YEREL_HESAP_SECICI -> {
                            inFlightResult = result
                            inFlightSilent = false
                            yerelGiris(requestGeneration, nonce, false, result)
                        }
                    }
                }
                "iptal" -> {
                    cancelActive("G1")
                    result.success(null)
                }
                "cikis" -> {
                    cancelActive("G1")
                    pendingRotation = null
                    depo.sil()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            // Bekleyen giriş sonucu askıda kalmasın; bu çağrının sonucu zaten aktifse iki kez yanıtlama.
            val ayniSonuc = result === pending?.result || result === inFlightResult
            cancelActive("G9")
            if (!ayniSonuc) fail(result, e)
        }
    }

    /** Android login stays in Google Play services: Credential Manager shows the device accounts. */
    private fun yerelGiris(requestGeneration: Long, nonce: String, sessiz: Boolean, result: MethodChannel.Result) {
        try {
            val webClientId = BuildConfig.GOOGLE_WEB_CLIENT_ID
            require(webClientId.endsWith(".apps.googleusercontent.com"))
            val option = if (sessiz) GetGoogleIdOption.Builder()
                .setFilterByAuthorizedAccounts(true)
                .setServerClientId(webClientId)
                .setAutoSelectEnabled(true)
                .setNonce(nonce)
                .build()
            else GetSignInWithGoogleOption.Builder(webClientId).setNonce(nonce).build()
            val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
            val signal = CancellationSignal()
            pendingSignal = signal
            manager.getCredentialAsync(activity, request, signal, mainExecutor,
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(response: GetCredentialResponse) {
                        if (generation != requestGeneration) return
                        pendingSignal = null
                        try {
                            val credential = response.credential
                            check(credential is CustomCredential && credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL)
                            val google = GoogleIdTokenCredential.createFrom(credential.data)
                            pendingNativeResult = result
                            pendingNativeToken = google.idToken
                            pendingNativeGeneration = requestGeneration
                            val auth = AuthorizationRequest.builder()
                                .setAccount(Account(google.id, "com.google"))
                                .setRequestedScopes(listOf(Scope("https://www.googleapis.com/auth/drive.appdata"), Scope("openid")))
                                .build()
                            Identity.getAuthorizationClient(activity).authorize(auth)
                                .addOnSuccessListener { value ->
                                    if (generation != requestGeneration) return@addOnSuccessListener
                                    try {
                                        if (value.hasResolution()) {
                                            if (sessiz) nativeFailed(SilentResolutionRequired())
                                            else activity.startIntentSenderForResult(requireNotNull(value.pendingIntent).intentSender, 805, null, 0, 0, 0)
                                        } else nativeAuthorized(value)
                                    } catch (e: Exception) { nativeFailed(e) }
                                }
                                .addOnFailureListener { e -> if (generation == requestGeneration) nativeFailed(e) }
                        } catch (e: Exception) { nativeFailed(e) }
                    }
                    override fun onError(e: GetCredentialException) {
                        if (generation == requestGeneration) {
                            pendingSignal = null
                            inFlightResult = null
                            inFlightSilent = false
                            fail(result, e, if (sessiz) "G6" else "G9")
                        }
                    }
                })
        } catch (e: Exception) { nativeFailed(e) }
    }

    private var pendingSignal: CancellationSignal? = null
    private var pendingNativeResult: MethodChannel.Result? = null
    private var pendingNativeToken: String? = null
    private var pendingNativeGeneration = 0L

    fun onActivityResult(requestCode: Int, data: Intent?) {
        if (requestCode != 805 || pendingNativeResult == null) return
        try {
            check(generation == pendingNativeGeneration)
            nativeAuthorized(Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(data))
        } catch (e: Exception) { nativeFailed(e) }
    }

    private fun nativeAuthorized(value: AuthorizationResult) {
        val result = pendingNativeResult ?: return
        try {
            check(generation == pendingNativeGeneration)
            check(value.grantedScopes.any { it == "https://www.googleapis.com/auth/drive.appdata" })
            val access = requireNotNull(value.accessToken).also { check(it.isNotEmpty()) }
            val id = requireNotNull(pendingNativeToken)
            pendingNativeResult = null; pendingNativeToken = null
            inFlightResult = null; inFlightSilent = false
            result.success(mapOf("idToken" to id, "accessToken" to access))
        } catch (e: Exception) { nativeFailed(e) }
    }

    private fun nativeFailed(e: Exception? = null) {
        val result = pendingNativeResult ?: inFlightResult ?: return
        val silent = inFlightSilent
        pendingNativeResult = null; pendingNativeToken = null
        pendingSignal = null
        inFlightResult = null; inFlightSilent = false
        fail(result, e, when {
            e is GetCredentialCancellationException -> "G1"
            e is SilentResolutionRequired || e is NoCredentialException && silent -> "G6"
            e is IllegalArgumentException -> "G2"
            else -> "G3"
        })
    }

    fun onNewIntent(intent: Intent?): Boolean {
        if (intent?.action != Intent.ACTION_VIEW) return false
        val uri = intent.data ?: return false
        val auth = pending ?: return false
        if (uri.scheme != auth.redirectScheme) return false

        intent.data = null
        pending = null
        cancelResumeCheck()

        if (SystemClock.elapsedRealtime() - auth.startedAtMs > 300_000L) {
            fail(auth.result, code = "G1")
            return true
        }
        if (!uri.host.isNullOrEmpty() || uri.path != "/oauth2redirect" || uri.fragment != null) {
            fail(auth.result, code = "G9")
            return true
        }

        val errors = uri.getQueryParameters("error")
        val states = uri.getQueryParameters("state")
        val codes = uri.getQueryParameters("code")
        if (errors.size > 1 || states.size > 1 || codes.size > 1) {
            fail(auth.result, code = "G9")
            return true
        }
        if (errors.isNotEmpty()) {
            val mapped = if (errors[0] == "access_denied") "G1" else "G3"
            fail(auth.result, code = mapped)
            return true
        }

        val returnedState = states.firstOrNull()
        val expectedBytes = auth.state.toByteArray(Charsets.UTF_8)
        val actualBytes = returnedState?.toByteArray(Charsets.UTF_8)
        if (actualBytes == null || !MessageDigest.isEqual(expectedBytes, actualBytes)) {
            fail(auth.result, code = "G4")
            return true
        }

        val code = codes.firstOrNull()
        if (code.isNullOrEmpty() || code.length > 4096) {
            fail(auth.result, code = "G9")
            return true
        }

        inFlightResult = auth.result
        inFlightSilent = false
        executor.execute { exchangeCode(auth, code) }
        return true
    }

    fun onPause() {
        pending?.let { it.browserOpened = true }
    }

    fun onResume() {
        val auth = pending ?: return
        if (!auth.browserOpened) return
        cancelResumeCheck()
        val runnable = Runnable {
            resumeCancelRunnable = null
            if (pending === auth && generation == auth.generation) {
                pending = null
                fail(auth.result, code = "G1")
            }
        }
        resumeCancelRunnable = runnable
        mainHandler.postDelayed(runnable, 350L)
    }

    fun close() {
        cancelActive("G1")
        executor.shutdownNow()
    }

    private fun postTokenRequest(form: List<Pair<String, String>>): Pair<Int, String> {
        var conn: HttpsURLConnection? = null
        try {
            val formBytes = form.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }.toByteArray(Charsets.UTF_8)

            conn = (URL("https://oauth2.googleapis.com/token").openConnection() as HttpsURLConnection).apply {
                instanceFollowRedirects = false
                requestMethod = "POST"
                connectTimeout = 15_000
                readTimeout = 20_000
                doOutput = true
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
                setRequestProperty("Accept", "application/json")
                setFixedLengthStreamingMode(formBytes.size)
            }
            conn.outputStream.use { it.write(formBytes) }

            val status = conn.responseCode
            val stream = if (status in 200..299) conn.inputStream else conn.errorStream
            val bodyBytes = stream?.use { readCapped(it, 64 * 1024) } ?: ByteArray(0)
            return status to String(bodyBytes, Charsets.UTF_8)
        } finally {
            conn?.disconnect()
        }
    }

    private fun exchangeCode(auth: PendingAuth, code: String) {
        try {
            val (status, bodyText) = postTokenRequest(
                listOf(
                    "client_id" to auth.clientId,
                    "redirect_uri" to auth.redirectUri,
                    "code_verifier" to auth.codeVerifier,
                    "grant_type" to "authorization_code",
                    "code" to code
                )
            )

            if (status !in 200..299) {
                val errName = try {
                    JSONObject(bodyText).optString("error", "")
                } catch (_: Exception) {
                    ""
                }
                val mapped = when (errName) {
                    "invalid_client", "unauthorized_client", "redirect_uri_mismatch" -> "G2"
                    "access_denied", "invalid_grant" -> "G3"
                    else -> "G3"
                }
                postFailure(auth.generation, auth.result, null, mapped, status)
                return
            }

            val json = JSONObject(bodyText)
            val idToken = json.optString("id_token", "")
            val accessToken = json.optString("access_token", "")
            val tokenType = json.optString("token_type", "")
            val scope = json.optString("scope", "")
            val refreshToken = json.optString("refresh_token", "")

            if (idToken.isEmpty() || idToken.length > 16_384 ||
                accessToken.isEmpty() || accessToken.length > 16_384 ||
                !tokenType.equals("Bearer", ignoreCase = true)
            ) {
                postFailure(auth.generation, auth.result, null, "G3", status)
                return
            }
            if (scope.isNotEmpty() && !scope.split(Regex("\\s+")).contains("https://www.googleapis.com/auth/drive.appdata")) {
                postFailure(auth.generation, auth.result, null, "G3", status)
                return
            }

            mainHandler.post {
                if (generation == auth.generation && inFlightResult === auth.result) {
                    // A session without a stored refresh token would drop silently
                    // an hour later; fail the sign-in instead.
                    if (refreshToken.isEmpty() || refreshToken.length > 16_384) {
                        inFlightResult = null
                        inFlightSilent = false
                        fail(auth.result, null, "G3", status)
                        return@post
                    }
                    try {
                        saveRefreshTokenWithRetry(refreshToken)
                        pendingRotation = null
                    } catch (e: Exception) {
                        inFlightResult = null
                        inFlightSilent = false
                        fail(auth.result, e, "G9", status)
                        return@post
                    }
                    inFlightResult = null
                    inFlightSilent = false
                    auth.result.success(mapOf("idToken" to idToken, "accessToken" to accessToken))
                }
            }
        } catch (e: IOException) {
            postFailure(auth.generation, auth.result, e, "G5", null)
        } catch (e: Exception) {
            postFailure(auth.generation, auth.result, e, "G9", null)
        }
    }

    private fun refreshSession(
        requestGeneration: Long,
        clientId: String,
        refreshToken: String,
        result: MethodChannel.Result
    ) {
        try {
            val (status, bodyText) = postTokenRequest(
                listOf(
                    "client_id" to clientId,
                    "refresh_token" to refreshToken,
                    "grant_type" to "refresh_token"
                )
            )

            if (status !in 200..299) {
                val errName = try {
                    JSONObject(bodyText).optString("error", "")
                } catch (_: Exception) {
                    ""
                }
                when (errName) {
                    "invalid_grant" -> {
                        mainHandler.post {
                            if (generation == requestGeneration && inFlightResult === result) {
                                try {
                                    pendingRotation = null
                                    depo.sil()
                                } catch (_: Exception) {}
                                inFlightResult = null
                                inFlightSilent = false
                                fail(result, null, "G6", status)
                            }
                        }
                    }
                    "invalid_client", "unauthorized_client" ->
                        postFailure(requestGeneration, result, null, "G2", status)
                    else ->
                        postFailure(requestGeneration, result, null, "G5", status)
                }
                return
            }

            val json = JSONObject(bodyText)
            val idToken = json.optString("id_token", "")
            val accessToken = json.optString("access_token", "")
            val tokenType = json.optString("token_type", "")
            val scope = json.optString("scope", "")
            val rotatedRefreshToken = json.optString("refresh_token", "")

            if (idToken.isEmpty() || idToken.length > 16_384 ||
                accessToken.isEmpty() || accessToken.length > 16_384 ||
                !tokenType.equals("Bearer", ignoreCase = true)
            ) {
                postFailure(requestGeneration, result, null, "G3", status)
                return
            }
            if (scope.isNotEmpty() && !scope.split(Regex("\\s+")).contains("https://www.googleapis.com/auth/drive.appdata")) {
                postFailure(requestGeneration, result, null, "G3", status)
                return
            }

            mainHandler.post {
                if (generation == requestGeneration && inFlightResult === result) {
                    if (rotatedRefreshToken.isNotEmpty()) {
                        try {
                            require(rotatedRefreshToken.length <= 16_384)
                            pendingRotation = rotatedRefreshToken
                            saveRefreshTokenWithRetry(rotatedRefreshToken)
                            pendingRotation = null
                        } catch (e: Exception) {
                            inFlightResult = null
                            inFlightSilent = false
                            fail(result, e, "G9", status)
                            return@post
                        }
                    }
                    inFlightResult = null
                    inFlightSilent = false
                    result.success(
                        mapOf(
                            "idToken" to idToken,
                            "accessToken" to accessToken,
                            "yenilenmis" to true
                        )
                    )
                }
            }
        } catch (e: IOException) {
            postFailure(requestGeneration, result, e, "G5", null)
        } catch (e: Exception) {
            postFailure(requestGeneration, result, e, "G9", null)
        }
    }

    private fun readRefreshToken(): String? {
        pendingRotation?.let {
            saveRefreshTokenWithRetry(it)
            pendingRotation = null
            return it
        }
        var bytes: ByteArray? = null
        return try {
            bytes = depo.oku() ?: return null
            val token = JSONObject(String(bytes, Charsets.UTF_8)).optString("refresh_token", "")
            require(token.isNotEmpty() && token.length <= 16_384)
            token
        } finally {
            bytes?.fill(0)
        }
    }

    private fun saveRefreshToken(refreshToken: String) {
        val bytes = JSONObject().put("refresh_token", refreshToken).toString().toByteArray(Charsets.UTF_8)
        try {
            depo.yaz(bytes)
        } finally {
            bytes.fill(0)
        }
    }

    private fun saveRefreshTokenWithRetry(refreshToken: String) {
        try {
            saveRefreshToken(refreshToken)
        } catch (_: Exception) {
            saveRefreshToken(refreshToken)
        }
    }

    private fun postFailure(
        requestGeneration: Long,
        result: MethodChannel.Result,
        e: Exception?,
        code: String,
        status: Int?
    ) {
        mainHandler.post {
            if (generation == requestGeneration && inFlightResult === result) {
                inFlightResult = null
                inFlightSilent = false
                fail(result, e, code, status)
            }
        }
    }

    private fun readCapped(input: java.io.InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(4096)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            require(out.size() + n <= maxBytes)
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private fun randomBase64Url(numBytes: Int): String {
        val bytes = ByteArray(numBytes)
        secureRandom.nextBytes(bytes)
        return Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }

    private fun cancelResumeCheck() {
        resumeCancelRunnable?.let { mainHandler.removeCallbacks(it) }
        resumeCancelRunnable = null
    }

    private fun cancelActive(code: String) {
        generation++
        cancelResumeCheck()
        pendingSignal?.cancel()
        pendingSignal = null
        pendingNativeResult = null
        pendingNativeToken = null
        val activePending = pending
        pending = null
        val activeInFlight = inFlightResult
        inFlightResult = null
        inFlightSilent = false
        if (activePending != null) fail(activePending.result, code = code)
        if (activeInFlight != null && activeInFlight !== activePending?.result) {
            fail(activeInFlight, code = code)
        }
    }

    private fun fail(
        result: MethodChannel.Result,
        e: Exception? = null,
        code: String = "G9",
        status: Int? = null
    ) {
        val apiStatus = (e as? ApiException)?.statusCode
        val mapped = when {
            e is GetCredentialCancellationException || apiStatus == 16 || apiStatus == 12501 -> "G1"
            e is NoCredentialException && code == "G9" -> "G6"
            apiStatus == 10 || apiStatus == 12500 -> "G2"
            apiStatus == 7 || e is IOException -> "G5"
            else -> code
        }
        // Never pass a token, raw Intent, account, or response to Dart/logcat.
        val message = (e?.message ?: "")
            .replace(Regex("(?:id_token|access_token|refresh_token|client_secret|token|secret|nonce|authorization|code_verifier|code)\\s*[:=]\\s*\\S+", RegexOption.IGNORE_CASE), "[gizli]")
            .replace(Regex("https?://\\S+|\\S+@\\S+"), "[gizli]")
            .replace(Regex("[A-Za-z0-9_./+=-]{24,}"), "[gizli]")
            .replace(Regex("[\\r\\n\\t]"), " ").take(400)
        result.error(
            mapped,
            "Google işlemi tamamlanamadı ($mapped), yeniden dene.",
            mapOf(
                "exception" to (e?.javaClass?.simpleName ?: "GoogleError"),
                "message" to message,
                "status" to (status ?: apiStatus)
            )
        )
    }
}
