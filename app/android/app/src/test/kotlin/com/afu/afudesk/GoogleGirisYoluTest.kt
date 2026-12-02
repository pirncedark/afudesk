package com.afu.afudesk

import org.junit.Assert.assertEquals
import org.junit.Test

class GoogleGirisYoluTest {
    @Test
    fun androidEtkilesimliGirisYerelHesapSeciciyiKullanir() {
        assertEquals(GoogleGirisYolu.YEREL_HESAP_SECICI, googleGirisYolu(sessiz = false))
    }

    @Test
    fun androidOturumYenilemesiSessizYerelKimlikYolunuKullanir() {
        assertEquals(GoogleGirisYolu.YEREL_SESSIZ, googleGirisYolu(sessiz = true))
    }
}
