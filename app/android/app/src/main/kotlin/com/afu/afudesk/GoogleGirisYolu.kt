package com.afu.afudesk

/** Android auth routing: visible sign-in always uses Credential Manager's local account picker. */
internal enum class GoogleGirisYolu { YEREL_HESAP_SECICI, YEREL_SESSIZ }

internal fun googleGirisYolu(sessiz: Boolean): GoogleGirisYolu =
    if (sessiz) GoogleGirisYolu.YEREL_SESSIZ else GoogleGirisYolu.YEREL_HESAP_SECICI
