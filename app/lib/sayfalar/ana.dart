import 'dart:async';

import 'package:flutter/material.dart';

import '../bilesenler/afu_uygulamalar.dart';
import '../bilesenler/guncelle_karti.dart';
import '../motor.dart';
import '../pencere.dart';
import '../tema.dart';
import 'baglan.dart';
import 'baglanti_ver.dart';
import 'oturum.dart';
import 'oyun_modu.dart';

/// Ana ekran: iki büyük seçenek, kayıtlı cihazlar ve Afu uygulamaları.
class AnaSayfa extends StatefulWidget {
  final Motor motor;
  const AnaSayfa({super.key, required this.motor});

  @override
  State<AnaSayfa> createState() => _AnaSayfaDurum();
}

class _AnaSayfaDurum extends State<AnaSayfa> {
  Timer? _tazeleme;
  Motor get motor => widget.motor;
  List<KayitliCihaz> _kayitli = const [];

  @override
  void initState() {
    super.initState();
    _kayitli = motor.kayitliCihazlar();
    _tazele();
    _tazeleme = Timer.periodic(const Duration(seconds: 15), (_) => _tazele());
  }

  @override
  void dispose() {
    _tazeleme?.cancel();
    super.dispose();
  }

  /// Başka ekrandan dönünce liste yenilenir (yeni kayıt / kaldırılan cihaz).
  Future<void> _git(Widget sayfa) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => sayfa));
    if (mounted) setState(() => _kayitli = motor.kayitliCihazlar());
  }

  void _unut(KayitliCihaz c) {
    motor.kayitliUnut(c.kimlik);
    setState(() => _kayitli = motor.kayitliCihazlar());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '${c.ad} unutuldu. Yeniden bağlanmak için kod gerekecek.',
          ),
        ),
      );
  }

  bool _sorgulaniyor = false;
  Set<String> _acik = {};
  Future<void> _tazele() async {
    if (_sorgulaniyor) return;
    _sorgulaniyor = true;
    try {
      final acik = await motor.cevrimiciKimlikler();
      if (mounted) {
        setState(() {
          _acik = acik;
          _kayitli = motor.kayitliCihazlar();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _acik = {};
          _kayitli = motor.kayitliCihazlar();
        });
      }
    } finally {
      _sorgulaniyor = false;
    }
  }

  Future<void> _adla(KayitliCihaz c) async {
    final kontrol = TextEditingController(text: c.ad);
    final ad = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Adını değiştir'),
        content: TextField(controller: kontrol, maxLength: 40, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kontrol.text),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 350), kontrol.dispose);
    if (ad == null || !mounted) return;
    motor.kayitliYenidenAdla(c.kimlik, ad);
    setState(() => _kayitli = motor.kayitliCihazlar());
  }

  void _oyunSayfasi(KayitliCihaz c) => _git(
    OyunModuSayfasi(
      hedef: c.kimlik,
      ad: c.ad,
      cevrimici: _acik.contains(c.kimlik),
    ),
  );

  /// Ana ekran kartı: tek cihaz varsa doğrudan açar, birden çoksa seçtirir.
  Future<void> _oyunModu() async {
    if (_kayitli.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Önce bir bilgisayara bağlan, sonra Oyun Modu açılır.'),
          ),
        );
      return;
    }
    if (_kayitli.length == 1) return _oyunSayfasi(_kayitli.first);
    final secilen = await showModalBottomSheet<KayitliCihaz>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: CamKatman.arka(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  'Hangi bilgisayarda oynayacaksın?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final c in _kayitli)
                        ListTile(
                          minTileHeight: 48,
                          leading: const Icon(Icons.computer_rounded),
                          title: Text(c.ad),
                          onTap: () => Navigator.pop(context, c),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (secilen != null && mounted) _oyunSayfasi(secilen);
  }

  Widget _kayitliCihazlar() {
    if (_kayitli.isEmpty) return const SizedBox.shrink();
    final cam = GloryCamTemasi.of(context);
    return Column(
      key: const Key('kayitli_liste'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Kayıtlı cihazlar',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              key: const Key('kayitli_yenile'),
              tooltip: 'Yenile',
              onPressed: _tazele,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          'Kod ve parola olmadan bağlan. Karşı taraf yine onay verir.',
          style: TextStyle(color: cam.ikincilMetin, fontSize: 13),
        ),
        const SizedBox(height: 10),
        for (final (i, c) in _kayitli.indexed)
          CamKatman.arka(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.computer_rounded, color: cam.vurguMetin),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                c.ad,
                                key: Key('kayitli_ad_$i'),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (_acik.contains(c.kimlik))
                                CamKatman.yuzen(
                                  key: Key('kayitli_acik_$i'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(
                                        Icons.circle,
                                        color: Renk.basari,
                                        size: 8,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'Açık',
                                        style: TextStyle(
                                          color: Renk.basari,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Son bağlanma: ${goreliZaman(c.sonGorulme)}${c.ad != c.asilAd ? ' · ${c.asilAd}' : ''}',
                            style: TextStyle(
                              color: cam.ikincilMetin,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: Key('kayitli_adla_$i'),
                      tooltip: 'Adını değiştir',
                      onPressed: () => _adla(c),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      key: Key('kayitli_unut_$i'),
                      onPressed: () => _unut(c),
                      child: const Text('Unut'),
                    ),
                    OutlinedButton(
                      key: Key('kayitli_terminal_$i'),
                      onPressed: () => _git(
                        OturumSayfasi(
                          motor: motor,
                          kayitliKimlik: c.kimlik,
                          terminalleBasla: true,
                        ),
                      ),
                      child: const Text('Terminal'),
                    ),
                    OutlinedButton(
                      key: Key('kayitli_oyun_$i'),
                      onPressed: () => _oyunSayfasi(c),
                      child: const Text('Oyun Modu'),
                    ),
                    FilledButton(
                      key: Key('kayitli_baglan_$i'),
                      onPressed: () => _git(
                        OturumSayfasi(motor: motor, kayitliKimlik: c.kimlik),
                      ),
                      child: const Text('Bağlan'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    return Scaffold(
      appBar: GloryCamAppBar(
        title: PencereKontrol.etkin
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AfuLogo(boyut: 26),
                  SizedBox(width: 10),
                  Flexible(
                    child: Text('AfuDesk', overflow: TextOverflow.ellipsis),
                  ),
                ],
              )
            : null,
        actions: [
          const SunshineDugmesi(),
          IconButton(
            tooltip: 'Ayarlar',
            onPressed: () => Navigator.pushNamed(context, '/ayarlar'),
            icon: const Icon(Icons.settings_outlined),
          ),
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
                  const GuncelleKarti(),
                  Row(
                    children: [
                      const AfuLogo(key: Key('ana_logo'), boyut: 38),
                      const SizedBox(width: 12),
                      Text(
                        'AfuDesk',
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tek kodla uzak masaüstü — hesap ve modem ayarı gerekmez.',
                    style: TextStyle(color: cam.ikincilMetin),
                  ),
                  const SizedBox(height: 22),
                  LayoutBuilder(
                    builder: (context, c) {
                      final dar = c.maxWidth < 560;
                      final kartlar = [
                        _SecenekKarti(
                          anahtar: const Key('secenek_ver'),
                          simge: Icons.screen_share_rounded,
                          baslik: 'Bağlantı ver',
                          aciklama: motor.baglantiVerilebilir
                              ? 'Ekranını paylaş. Sana bir kod ve parola verilir, bunları karşı tarafa gönder.'
                              : 'Bu cihazdan ekran paylaşımı yakında. Şimdilik bir bilgisayara bağlanabilirsin.',
                          onTap: motor.baglantiVerilebilir
                              ? () => _git(BaglantiVerSayfasi(motor: motor))
                              : null,
                        ),
                        _SecenekKarti(
                          anahtar: const Key('secenek_baglan'),
                          simge: Icons.cast_connected_rounded,
                          baslik: 'Bağlan',
                          aciklama:
                              'Sana gönderilen kodu ve parolayı gir, karşı tarafın ekranına bağlan.',
                          onTap: () => _git(BaglanSayfasi(motor: motor)),
                        ),
                      ];
                      if (!motor.baglantiVerilebilir) {
                        kartlar.setAll(0, [kartlar[1], kartlar[0]]);
                      }
                      return dar
                          ? Column(
                              children: [
                                kartlar[0],
                                const SizedBox(height: 14),
                                kartlar[1],
                              ],
                            )
                          // Yan yana kartlar aynı yükseklikte.
                          : IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: kartlar[0]),
                                  const SizedBox(width: 14),
                                  Expanded(child: kartlar[1]),
                                ],
                              ),
                            );
                    },
                  ),
                  const SizedBox(height: 14),
                  _SecenekKarti(
                    anahtar: const Key('secenek_oyun'),
                    simge: Icons.sports_esports_rounded,
                    baslik: 'Oyun Modu',
                    aciklama:
                        'Bilgisayarındaki oyunu akıcı ve yüksek kalitede oyna.',
                    onTap: _oyunModu,
                  ),
                  _kayitliCihazlar(),
                  const SizedBox(height: 28),
                  const AfuUygulamalar(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SecenekKarti extends StatelessWidget {
  final Key anahtar;
  final IconData simge;
  final String baslik;
  final String aciklama;

  /// null: devre dışı (ör. telefonda ekran paylaşımı henüz yok).
  final VoidCallback? onTap;
  const _SecenekKarti({
    required this.anahtar,
    required this.simge,
    required this.baslik,
    required this.aciklama,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final kapali = onTap == null;
    final cam = GloryCamTemasi.of(context);
    return Opacity(
      opacity: kapali ? 0.55 : 1,
      child: GloryCamKart(
        dokunmaAnahtari: anahtar,
        onTap: onTap,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CamKatman.yuzen(
              yaricap: 12,
              padding: const EdgeInsets.all(10),
              child: Icon(simge, color: cam.vurguMetin, size: 28),
            ),
            const SizedBox(height: 14),
            Text(
              baslik,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              aciklama,
              style: TextStyle(color: cam.ikincilMetin, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}
