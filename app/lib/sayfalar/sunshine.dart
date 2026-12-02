import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart' show AnyhowException;
import 'package:url_launcher/url_launcher.dart';

import '../src/rust/api/oyun.dart' as oyun;
import '../tema.dart';

void sunshineAc(BuildContext context) {
  Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const _SunshineSayfasi()),
  );
}

/// Eşleştirme gelen cihazın ekranındaki PIN ile oyun bilgisayarında yapılır.
class SunshineDugmesi extends StatelessWidget {
  const SunshineDugmesi({super.key});
  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.windows
      ? IconButton(
          tooltip: 'Bu bilgisayarda oyun yayını',
          icon: const Icon(Icons.sports_esports_outlined),
          onPressed: () => sunshineAc(context),
        )
      : const SizedBox.shrink();
}

class _SunshineSayfasi extends StatefulWidget {
  const _SunshineSayfasi();
  @override
  State<_SunshineSayfasi> createState() => _SunshineDurum();
}

class _SunshineDurum extends State<_SunshineSayfasi> {
  oyun.OyunBilgi? _bilgi;
  String? _hata, _sonuc;
  bool _mesgul = true;
  bool _baslatiyor = false;
  final _ad = TextEditingController();
  final _parola = TextEditingController();
  final _cihaz = TextEditingController();
  final _pin = TextEditingController();

  @override
  void initState() {
    super.initState();
    _yenile();
  }

  @override
  void dispose() {
    for (final c in [_ad, _parola, _cihaz, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _yenile() async {
    if (!mounted) return;
    setState(() {
      _mesgul = true;
      _hata = null;
      _sonuc = null;
    });
    try {
      final bilgi = await oyun.oyunDurum();
      if (mounted) setState(() => _bilgi = bilgi);
    } catch (_) {
      if (mounted) {
        setState(() => _hata = 'Sunshine denetlenemedi, yenilemeyi dene.');
      }
    } finally {
      if (mounted) setState(() => _mesgul = false);
    }
  }

  Future<void> _kur() async {
    if (_mesgul || _baslatiyor) return;
    setState(() {
      _baslatiyor = true;
      _hata = null;
      _sonuc = null;
    });
    String? hata;
    try {
      await oyun.sunshineKur();
    } catch (e) {
      final mesaj = e is AnyhowException
          ? e.message.split('\n').first.trim()
          : '';
      hata = mesaj.isNotEmpty
          ? mesaj
          : 'Oyun yayını hazırlanamadı, yeniden dene.';
    }
    if (!mounted) return;
    try {
      await _yenile();
    } finally {
      if (mounted) setState(() => _baslatiyor = false);
    }
    if (mounted && hata != null) setState(() => _hata = hata);
  }

  Future<void> _servisiBaslat() async {
    if (_baslatiyor || _mesgul) return;
    setState(() {
      _baslatiyor = true;
      _hata = null;
      _sonuc = null;
    });
    String? hata;
    try {
      await oyun.sunshineBaslat();
    } catch (e) {
      final metin = e.toString();
      hata = metin.contains('Başlatma iptal edildi.')
          ? 'Başlatma iptal edildi.'
          : 'Sunshine başlatılamadı.';
    }
    if (!mounted) return;
    // `sc start` servis START_PENDING iken dönebilir; çalışana dek en fazla 5 kez yenile.
    // Düğme tüm bekleme boyunca kapalı kalır (ikinci UAC/yenileme döngüsü açılmasın).
    try {
      for (var i = 0; i < 5; i++) {
        await _yenile();
        if (!mounted) return;
        if (hata != null || _bilgi?.servisCalisiyor == true) break;
        if (i < 4) await Future<void>.delayed(const Duration(seconds: 1));
        if (!mounted) return;
      }
    } finally {
      if (mounted) setState(() => _baslatiyor = false);
    }
    if (mounted && hata != null) setState(() => _hata = hata);
  }

  Future<void> _eslestir() async {
    setState(() {
      _mesgul = true;
      _hata = null;
      _sonuc = null;
    });
    String? hata;
    try {
      if (!RegExp(r'^[0-9]{4}$').hasMatch(_pin.text)) {
        hata = 'Moonlight ekranındaki dört haneli PIN’i gir.';
      } else if (_ad.text.trim().isEmpty ||
          _parola.text.isEmpty ||
          _cihaz.text.trim().isEmpty) {
        hata =
            'Eşleştirmek için cihaz adını ve Sunshine giriş bilgilerini gir.';
      } else {
        hata = await oyun.sunshinePin(
          kullanici: _ad.text.trim(),
          parola: _parola.text,
          pin: _pin.text,
          cihaz: _cihaz.text.trim(),
        );
        if (mounted && hata == null) {
          _pin.clear();
          _parola.clear();
        }
      }
    } catch (_) {
      hata = 'Eşleştirme yapılamadı, PIN’i kontrol edip yeniden dene.';
    } finally {
      if (mounted) {
        setState(() {
          _mesgul = false;
          _hata = hata;
          if (hata == null) _sonuc = 'PIN gönderildi, Moonlight’tan devam et.';
        });
      }
    }
  }

  Future<void> _sayfaAc(String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      /* Sayfa açılamazsa ekranda tekrar deneme olanağı kalır. */
    }
    if (mounted) {
      setState(() => _hata = 'Sunshine sayfası açılamadı, yeniden dene.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bilgi = _bilgi;
    return Scaffold(
      appBar: GloryCamAppBar(
        title: const Text('Bu bilgisayarda oyun yayını'),
        actions: [
          IconButton(
            tooltip: 'Yenile',
            onPressed: _mesgul || _baslatiyor ? null : _yenile,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: GloryZemin(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_mesgul || _baslatiyor) const LinearProgressIndicator(),
                  if (bilgi != null &&
                      (!bilgi.sunshineKurulu || !bilgi.sunshineYerel)) ...[
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _baslatiyor || _mesgul ? null : _kur,
                      child: Text(
                        _baslatiyor
                            ? 'Oyun yayını hazırlanıyor…'
                            : 'Oyun yayınını hazırla',
                      ),
                    ),
                  ],
                  if (bilgi != null &&
                      bilgi.sunshineKurulu &&
                      bilgi.sunshineYerel) ...[
                    if (bilgi.servisCalisiyor == false) ...[
                      const Text('Oyun yayını durdu.'),
                      const SizedBox(height: 12),
                      Semantics(
                        button: true,
                        label: 'Sunshine’ı başlat',
                        excludeSemantics: true,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _baslatiyor || _mesgul
                              ? null
                              : _servisiBaslat,
                          child: _baslatiyor
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('Sunshine’ı başlat'),
                        ),
                      ),
                    ],
                    if (bilgi.servisCalisiyor != false) ...[
                      if (bilgi.servisCalisiyor == true) const Text('Hazır'),
                      const SizedBox(height: 16),
                      const Text(
                        'Diğer cihazda Moonlight’ı açıp bu bilgisayarı seç, ardından ekrandaki PIN’i buraya gir.',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _pin,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Moonlight PIN’i',
                        ),
                      ),
                      TextField(
                        controller: _cihaz,
                        decoration: const InputDecoration(
                          labelText: 'Eşleştirilen cihazın adı',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _ad,
                        decoration: const InputDecoration(
                          labelText: 'Sunshine kullanıcı adı',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _parola,
                        obscureText: true,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Sunshine parolası',
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _mesgul ? null : _eslestir,
                        child: const Text('Eşleştir'),
                      ),
                    ],
                  ],
                  if (bilgi != null)
                    CamKatman.arka(
                      margin: const EdgeInsets.only(top: 12),
                      child: ExpansionTile(
                        expansionAnimationStyle: gloryAnimasyonStili(context),
                        title: const Text('Gelişmiş'),
                        children: [
                          ListTile(
                            title: const Text('Sunshine kurulum sürümü'),
                            subtitle: Text(bilgi.kurulumSurumu),
                            trailing: TextButton(
                              onPressed: () => _sayfaAc(
                                'https://github.com/LizardByte/Sunshine/releases/tag/${bilgi.kurulumSurumu}',
                              ),
                              child: const Text('Elle indir'),
                            ),
                          ),
                          if (bilgi.sunshineSurum != null)
                            ListTile(
                              title: const Text('Kurulu sürüm'),
                              subtitle: Text(bilgi.sunshineSurum!),
                            ),
                          if (bilgi.sunshineKurulu)
                            ListTile(
                              title: const Text('Servis durumu'),
                              subtitle: Text(switch (bilgi.servisCalisiyor) {
                                true => 'Çalışıyor',
                                false => 'Durdu',
                                null => '—',
                              }),
                            ),
                          if (bilgi.yonetimPortu != null)
                            ListTile(
                              title: const Text('Sunshine ayarlarını aç'),
                              subtitle: Text(
                                'Yerel yönetim portu ${bilgi.yonetimPortu}',
                              ),
                              onTap: () => _sayfaAc(
                                'https://localhost:${bilgi.yonetimPortu}/config',
                              ),
                            ),
                          if (bilgi.sunshineKurulu && !bilgi.sunshineYerel)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Text(
                                bilgi.yonetimPortu == null
                                    ? 'Ayar dosyasını oluşturmak için Sunshine’ı bir kez aç.'
                                    : 'Yönetim erişimini yalnız bu bilgisayarla sınırla.',
                              ),
                            ),
                          if (bilgi.kodlayicilar.isNotEmpty)
                            ListTile(
                              title: const Text(
                                'Ekran kartı üreticisine göre olası kodlayıcı',
                              ),
                              subtitle: Text(bilgi.kodlayicilar.join(', ')),
                            ),
                        ],
                      ),
                    ),
                  if (_hata != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _hata!,
                        style: const TextStyle(color: Renk.tehlike),
                      ),
                    ),
                  if (_sonuc != null)
                    Semantics(liveRegion: true, child: Text(_sonuc!)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
