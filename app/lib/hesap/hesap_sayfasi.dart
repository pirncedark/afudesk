import 'dart:async';

import 'package:flutter/material.dart';

import '../tema.dart';
import '../pencere.dart';
import '../sayfalar/oyun_modu.dart';
import '../bilesenler/guncelle_karti.dart';
import 'hesap_servisi.dart';
import 'google_hatasi.dart';
import 'gercek_hesap_servisi.dart';

/// Eski kodla bağlantı akışı [kodlaBaglan] üzerinden aynen erişilebilir.
class HesapSayfasi extends StatefulWidget {
  final HesapServisi servis;
  final VoidCallback kodlaBaglan;
  const HesapSayfasi({
    super.key,
    required this.servis,
    required this.kodlaBaglan,
  });
  @override
  State<HesapSayfasi> createState() => _HesapSayfasiDurum();
}

class _HesapSayfasiDurum extends State<HesapSayfasi> {
  List<Cihaz> _cihazlar = [];
  bool _mesgul = false;
  bool _ayarlar = false;
  String? _hata;
  String? _ayrinti;
  Timer? _tazeleme;
  int _istek = 0;
  HesapServisi get servis => widget.servis;

  @override
  void initState() {
    super.initState();
    servis.addListener(_degisti);
    _yenile();
    _tazeleme = Timer.periodic(const Duration(seconds: 15), (_) => _yenile());
  }

  @override
  void dispose() {
    _tazeleme?.cancel();
    servis.removeListener(_degisti);
    super.dispose();
  }

  void _degisti() {
    if (!mounted) return;
    setState(() {});
    _yenile();
  }

  bool _yenileniyor = false, _yenilemeBekliyor = false;

  // Aynı anda tek istek; bekleyen yenilemeler tek bir sonraki turda birleşir.
  Future<void> _yenile() async {
    if (_yenileniyor) {
      _yenilemeBekliyor = true;
      return;
    }
    _yenileniyor = true;
    try {
      do {
        _yenilemeBekliyor = false;
        await _yenileTek();
      } while (_yenilemeBekliyor && mounted);
    } finally {
      _yenileniyor = false;
    }
  }

  Future<void> _yenileTek() async {
    final istek = ++_istek;
    if (servis.hesap == null) {
      if (mounted) {
        setState(() {
          _cihazlar = [];
          _ayarlar = false;
        });
      }
      return;
    }
    try {
      final liste = await servis.bilgisayarlarim();
      if (mounted && istek == _istek) {
        setState(() {
          _cihazlar = liste;
          _hata = null;
        });
      }
    } catch (_) {
      if (mounted && istek == _istek) {
        setState(() => _hata = 'Bilgisayarlar alınamadı, yenilemeyi dene.');
      }
    }
  }

  Future<void> _yap(Future<void> Function() islem) async {
    if (_mesgul) return;
    setState(() {
      _mesgul = true;
      _hata = null;
      _ayrinti = null;
    });
    try {
      await islem();
    } catch (hata) {
      if (mounted) {
        setState(() {
          _hata = hesapHataMesaji(hata);
          _ayrinti = hata is GoogleHatasi ? hata.ayrinti : null;
        });
      }
    } finally {
      if (mounted) setState(() => _mesgul = false);
    }
  }

  Future<void> _baglan(Cihaz cihaz, {bool terminalleBasla = false}) =>
      servis.baglan(cihaz.id, terminalleBasla: terminalleBasla);
  Future<void> _erisim(bool acik) => servis.uzaktanErisimAyarla(acik);

  @override
  Widget build(BuildContext context) {
    final hesap = servis.hesap;
    final cam = GloryCamTemasi.of(context);
    return Scaffold(
      appBar: GloryCamAppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AfuLogo(boyut: 26),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                hesap == null
                    ? 'AfuDesk'
                    : _ayarlar
                    ? 'Ayarlar'
                    : 'Bilgisayarlarım',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          const SunshineDugmesi(),
          if (hesap != null)
            IconButton(
              tooltip: _ayarlar ? 'Bilgisayarlarım' : 'Hesap cihazları',
              onPressed: _mesgul
                  ? null
                  : () => setState(() => _ayarlar = !_ayarlar),
              icon: Icon(
                _ayarlar ? Icons.computer : Icons.manage_accounts_outlined,
              ),
            ),
          const GuncelleKarti(ayarDugmesi: true),
        ],
      ),
      body: GloryZemin(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  if (servis is GercekHesapServisi &&
                      (servis as GercekHesapServisi).durum != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          (servis as GercekHesapServisi).durum!,
                          style: TextStyle(color: cam.ikincilMetin),
                        ),
                      ),
                    ),
                  if (_hata != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _hata!,
                          style: const TextStyle(color: Renk.tehlike),
                        ),
                      ),
                    ),
                  if (_ayrinti != null)
                    CamKatman.arka(
                      margin: const EdgeInsets.only(bottom: 16),
                      child: ExpansionTile(
                        expansionAnimationStyle: gloryAnimasyonStili(context),
                        title: const Text('Ayrıntı'),
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: SelectableText(_ayrinti!),
                          ),
                        ],
                      ),
                    ),
                  if (hesap == null) ...[
                    CamKatman.arka(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(
                            child: AfuLogo(key: Key('hesap_logo'), boyut: 76),
                          ),
                          const SizedBox(height: 18),
                          const Text(
                            'Kendi bilgisayarlarına her yerden ulaş.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _mesgul
                                ? null
                                : () => _yap(servis.girisYap),
                            child: const Text('Google ile giriş yap'),
                          ),
                        ],
                      ),
                    ),
                  ] else if (_ayarlar) ...[
                    CamKatman.arka(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hesap.ad,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hesap.eposta,
                            style: TextStyle(color: cam.ikincilMetin),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Bu hesaptaki cihazlar',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: cam.ikincilMetin,
                        ),
                      ),
                    ),
                    for (final cihaz in _cihazlar)
                      CamKatman.arka(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          title: Text(cihaz.ad),
                          trailing: TextButton(
                            onPressed: _mesgul
                                ? null
                                : () => _yap(() => servis.cihazCikar(cihaz.id)),
                            child: const Text('Çıkar'),
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _mesgul ? null : () => _yap(servis.cikisYap),
                        child: const Text('Hesaptan çık'),
                      ),
                    ),
                  ] else ...[
                    CamKatman.arka(
                      child: SwitchListTile(
                        title: const Text('Uzaktan erişime izin ver'),
                        subtitle: const Text('Bu cihaz'),
                        value: servis.uzaktanErisim,
                        onChanged: _mesgul
                            ? null
                            : (acik) => _yap(() => _erisim(acik)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_cihazlar.isEmpty)
                      CamKatman.arka(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'Diğer bilgisayarında da aynı Google hesabıyla giriş yap.',
                          style: TextStyle(color: cam.ikincilMetin),
                        ),
                      ),
                    for (final cihaz in _cihazlar)
                      CamKatman.arka(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: CamKatman.yuzen(
                            daire: true,
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              Icons.circle,
                              size: 10,
                              color: cihaz.cevrimici
                                  ? Renk.basari
                                  : cam.ikincilMetin,
                            ),
                          ),
                          title: Text(cihaz.ad),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(cihaz.cevrimici ? 'Çevrimiçi' : 'Çevrimdışı'),
                              // Wrap keeps both actions usable on narrow screens
                              // and with enlarged fonts.
                              Wrap(
                                children: [
                                  TextButton(
                                    onPressed: cihaz.cevrimici && !_mesgul
                                        ? () => Navigator.push(
                                            context,
                                            MaterialPageRoute<void>(
                                              builder: (_) => OyunModuSayfasi(
                                                hedef: cihaz.id,
                                                ad: cihaz.ad,
                                                cevrimici: cihaz.cevrimici,
                                              ),
                                            ),
                                          )
                                        : null,
                                    child: const Text('Oyun Modu'),
                                  ),
                                  TextButton(
                                    onPressed: cihaz.cevrimici && !_mesgul
                                        ? () => _yap(
                                            () => _baglan(
                                              cihaz,
                                              terminalleBasla: true,
                                            ),
                                          )
                                        : null,
                                    child: const Text('Terminal'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          enabled: cihaz.cevrimici && !_mesgul,
                          onTap: cihaz.cevrimici && !_mesgul
                              ? () => _yap(() => _baglan(cihaz))
                              : null,
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _mesgul ? null : () => _yap(_yenile),
                        child: const Text('Yenile'),
                      ),
                    ),
                  ],
                  if (_mesgul) const LinearProgressIndicator(),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _mesgul ? null : widget.kodlaBaglan,
                      child: const Text('Kodla bağlantı'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String hesapHataMesaji(Object hata) =>
    hata is HesapHatasi ? hata.mesaj : GoogleHatasi.cevir(hata).mesaj;

/// Navigator'ın üstünde kalır; başka sayfaya geçiş göstergeleri gizlemez.
class HesapBaglantiSeridi extends StatelessWidget {
  final HesapServisi servis;
  final Widget child;
  const HesapBaglantiSeridi({
    super.key,
    required this.servis,
    required this.child,
  });
  @override
  Widget build(BuildContext context) => StreamBuilder<List<Cihaz>>(
    stream: servis.aktifBaglantilar,
    initialData: servis.baglantilar,
    builder: (context, snapshot) {
      final bagli = snapshot.data ?? const <Cihaz>[];
      final altta = PencereKontrol.etkin;
      final serit = bagli.isEmpty
          ? null
          : CamKatman.yuzen(
              kenarCubugu: true,
              ustKenar: altta,
              altKenar: !altta,
              child: SafeArea(
                top: !altta,
                bottom: altta,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Uzaktan bağlı: ${bagli.map((c) => c.ad).join(', ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      _KesDugmesi(servis: servis),
                    ],
                  ),
                ),
              ),
            );
      return Column(
        children: [
          if (!altta && serit != null) serit,
          Expanded(child: child),
          if (altta && serit != null) serit,
        ],
      );
    },
  );
}

class _KesDugmesi extends StatefulWidget {
  final HesapServisi servis;
  const _KesDugmesi({required this.servis});
  @override
  State<_KesDugmesi> createState() => _KesDugmesiDurum();
}

class _KesDugmesiDurum extends State<_KesDugmesi> {
  bool _mesgul = false;
  String? _hata;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton(
        onPressed: _mesgul
            ? null
            : () async {
                setState(() {
                  _mesgul = true;
                  _hata = null;
                });
                try {
                  await widget.servis.baglantiyiKes();
                } catch (_) {
                  if (mounted) {
                    setState(
                      () => _hata = 'Bağlantı kesilemedi, yeniden dene.',
                    );
                  }
                } finally {
                  if (mounted) setState(() => _mesgul = false);
                }
              },
        child: const Text('Kes'),
      ),
      if (_hata != null) Text(_hata!),
    ],
  );
}
