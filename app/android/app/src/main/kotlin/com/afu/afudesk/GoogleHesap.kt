package com.afu.afudesk

import android.os.CancellationSignal
import android.accounts.Account
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import com.google.android.gms.common.api.ApiException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.core.content.ContextCompat
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.ClearCredentialException
import androidx.credentials.exceptions.GetCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

/** Yalnız platform sınırı. Dönen ID token Rust/JWKS doğrulamasından geçmeden
 * hesap veya onaysız bağlantı sayılmaz; token loglanmaz veya burada saklanmaz. */
class GoogleHesap(private val activity: FlutterActivity) {
    private val manager = CredentialManager.create(activity)
    private val executor = ContextCompat.getMainExecutor(activity)
    private val depo = GoogleGuvenliDepo(activity)
    private var pending: CancellationSignal? = null
    private var generation = 0L
    private var authorizationResult: MethodChannel.Result? = null
    private var authorizationToken: String? = null
    private var authorizationGeneration = 0L
    private var preAuthResult: MethodChannel.Result? = null
    private var preAuthNonce: String? = null
    private var preAuthId: String? = null
    private var preAuthGeneration = 0L

    fun handle(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "ayarlar" -> result.success(mapOf("webClientId" to BuildConfig.GOOGLE_WEB_CLIENT_ID))
                "giris" -> {
                    if (pending != null || authorizationResult != null || preAuthResult != null) { fail(result); return }
                    val requestGeneration = ++generation
                    val nonce = requireNotNull(call.argument<String>("nonce"))
                    val sessiz = call.argument<Boolean>("sessiz") ?: false
                    require(nonce.length in 43..256)
                    val id = BuildConfig.GOOGLE_WEB_CLIENT_ID
                    if (!id.endsWith(".apps.googleusercontent.com")) {
                        fail(result, code = "G2"); return
                    }
                    if (sessiz) kimlikAl(result, nonce, id, true, false, requestGeneration)
                    else onYetkilendir(result, nonce, id, requestGeneration)
                }
                "depoOku" -> result.success(depo.oku())
                "depoYaz" -> {
                    depo.yaz(requireNotNull(call.argument<ByteArray>("veri")))
                    result.success(null)
                }
                "cikis" -> {
                    generation++
                    pending?.cancel()
                    pending = null
                    authorizationFailed()
                    depo.sil()
                    manager.clearCredentialStateAsync(ClearCredentialStateRequest(), null, executor,
                        object : CredentialManagerCallback<Void?, ClearCredentialException> {
                            override fun onResult(value: Void?) { result.success(null) }
                            override fun onError(e: ClearCredentialException) { fail(result, e) }
                        })
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) { pending = null; fail(result, e) }
    }

    /** Tek ekran: önce yetkilendirme (hesap seçimi + Drive izni tek Google ekranında), ardından
     * aynı hesabın nonce'lu ID token'ı SESSİZCE alınır; Rust doğrulaması değişmedi. */
    private fun onYetkilendir(result: MethodChannel.Result, nonce: String, id: String, requestGeneration: Long) {
        preAuthResult = result; preAuthNonce = nonce; preAuthId = id; preAuthGeneration = requestGeneration
        val auth = AuthorizationRequest.builder()
            .setRequestedScopes(listOf(Scope("https://www.googleapis.com/auth/drive.appdata"), Scope("openid"), Scope("email")))
            .build()
        Identity.getAuthorizationClient(activity).authorize(auth)
            .addOnSuccessListener { value ->
                if (generation != requestGeneration) { preAuthTemizle(); fail(result); return@addOnSuccessListener }
                try {
                    if (value.hasResolution()) {
                        activity.startIntentSenderForResult(requireNotNull(value.pendingIntent).intentSender, 806, null, 0, 0, 0)
                    } else preAuthBitti()
                } catch (e: Exception) { preAuthTemizle(); fail(result, e) }
            }
            .addOnFailureListener { e -> preAuthTemizle(); fail(result, e) }
    }

    private fun preAuthBitti() {
        val result = preAuthResult ?: return
        val nonce = preAuthNonce ?: return
        val id = preAuthId ?: return
        val g = preAuthGeneration
        preAuthTemizle()
        kimlikAl(result, nonce, id, false, false, g)
    }

    private fun preAuthTemizle() { preAuthResult = null; preAuthNonce = null; preAuthId = null }

    private fun kimlikAl(result: MethodChannel.Result, nonce: String, id: String, sessiz: Boolean, ui: Boolean, requestGeneration: Long) {
        val option = if (sessiz || !ui) {
            GetGoogleIdOption.Builder()
                .setFilterByAuthorizedAccounts(true)
                .setServerClientId(id)
                .setAutoSelectEnabled(true)
                .setNonce(nonce)
                .build()
        } else {
            GetSignInWithGoogleOption.Builder(id).setNonce(nonce).build()
        }
        val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
        val signal = CancellationSignal()
        pending = signal
        manager.getCredentialAsync(activity, request, signal, executor,
            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(response: GetCredentialResponse) {
                    if (generation != requestGeneration) { fail(result); return }
                    pending = null
                    try {
                        val credential = response.credential
                        check(credential is CustomCredential && credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL)
                        val google = GoogleIdTokenCredential.createFrom(credential.data)
                        authorizationResult = result
                        authorizationToken = google.idToken
                        authorizationGeneration = requestGeneration
                        val auth = AuthorizationRequest.builder()
                            .setAccount(Account(google.id, "com.google"))
                            .setRequestedScopes(listOf(Scope("https://www.googleapis.com/auth/drive.appdata"), Scope("openid")))
                            .build()
                        Identity.getAuthorizationClient(activity).authorize(auth)
                            .addOnSuccessListener { value ->
                                if (generation != requestGeneration) return@addOnSuccessListener
                                try {
                                    if (value.hasResolution()) {
                                        if (sessiz) {
                                            authorizationFailed(Exception("Silent resolution required"))
                                        } else {
                                            activity.startIntentSenderForResult(requireNotNull(value.pendingIntent).intentSender,
                                                805, null, 0, 0, 0)
                                        }
                                    } else authorized(value)
                                } catch (e: Exception) { authorizationFailed(e) }
                            }
                            .addOnFailureListener { e -> if (generation == requestGeneration) authorizationFailed(e) }
                    } catch (e: Exception) {
                        if (authorizationResult != null) authorizationFailed(e)
                        else fail(result, e)
                    }
                }
                override fun onError(e: GetCredentialException) {
                    if (generation == requestGeneration) pending = null
                    // Önceden yetkilendirilmiş hesap bulunamazsa (çoklu hesap vb.) görünür Google girişine düş.
                    if (!sessiz && !ui && e is NoCredentialException) kimlikAl(result, nonce, id, false, true, requestGeneration)
                    else fail(result, e, if (sessiz) "G6" else "G9")
                }
            })
    }

    fun onActivityResult(requestCode: Int, data: Intent?) {
        if (requestCode == 806 && preAuthResult != null) {
            val r = preAuthResult!!
            try {
                check(generation == preAuthGeneration)
                Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(data)
                preAuthBitti()
            } catch (e: Exception) { preAuthTemizle(); fail(r, e, "G3") }
            return
        }
        if (requestCode != 805 || authorizationResult == null) return
        try {
            check(generation == authorizationGeneration)
            authorized(Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(data))
        } catch (e: Exception) { authorizationFailed(e) }
    }

    private fun authorized(value: AuthorizationResult) {
        val result = authorizationResult ?: return
        try {
            check(generation == authorizationGeneration)
            check(value.grantedScopes.any { it == "https://www.googleapis.com/auth/drive.appdata" })
            val access = requireNotNull(value.accessToken).also { check(it.isNotEmpty()) }
            val id = requireNotNull(authorizationToken)
            authorizationResult = null; authorizationToken = null
            result.success(mapOf("idToken" to id, "accessToken" to access))
        } catch (e: Exception) { authorizationFailed(e) }
    }

    private fun authorizationFailed(e: Exception? = null) {
        val result = authorizationResult
        authorizationResult = null; authorizationToken = null
        if (result != null) fail(result, e, "G3")
    }

    fun close() { generation++; pending?.cancel(); pending = null; preAuthTemizle(); authorizationFailed() }

    private fun fail(result: MethodChannel.Result, e: Exception? = null, code: String = "G9") {
        val status = (e as? ApiException)?.statusCode
        val mapped = when {
            e is GetCredentialCancellationException || e is NoCredentialException || status == 16 || status == 12501 -> "G1"
            status == 10 || status == 12500 || e is GetCredentialProviderConfigurationException ||
                e is GetCredentialUnsupportedException || e?.message?.contains("DEVELOPER_ERROR") == true ||
                e?.message?.contains("Developer console", ignoreCase = true) == true -> "G2"
            status == 7 || e is java.io.IOException -> "G5"
            else -> code
        }
        // Never pass a token, raw Intent, account, or response to Dart/logcat.
        val message = (e?.message ?: "")
            .replace(Regex("(?:id_token|access_token|refresh_token|client_secret|token|secret|nonce|authorization)\\s*[:=]\\s*\\S+", RegexOption.IGNORE_CASE), "[gizli]")
            .replace(Regex("https?://\\S+|\\S+@\\S+"), "[gizli]")
            .replace(Regex("[A-Za-z0-9_./+=-]{24,}"), "[gizli]")
            .replace(Regex("[\\r\\n\\t]"), " ").take(400)
        result.error(mapped, "Google işlemi tamamlanamadı ($mapped), yeniden dene.",
            mapOf("exception" to (e?.javaClass?.simpleName ?: "GoogleError"),
                "message" to message, "status" to status))
    }
}
