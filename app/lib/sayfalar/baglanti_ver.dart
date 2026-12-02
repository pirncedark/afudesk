import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../motor.dart';
import '../tema.dart';

/// Kodun geçerlilik süresi (Rust tarafıyla aynı: 10 dk).
const kodSuresi = Duration(minutes: 10);

class BaglantiVerSayfasi extends StatefulWidget {
  final Motor motor;
  const BaglantiVerSayfasi({super.key, required this.motor});

  static int _acikSayisi = 0;

  /// Ekran açık mı (arka planda gelen bağlantıda ikinci kez açılmasın).
  static bool get acik => _acikSayisi > 0;

  @override
  State<BaglantiVerSayfasi> createState() => _BaglantiVerDurum();
}

enum _Asama { hazirlaniyor, bekliyor, bagli, durdu, hata }

class _BaglantiVerDurum extends State<BaglantiVerSayfasi> {
  StreamSubscription<HostOlay>? _abonelik;
  _Asama _asama = _Asama.hazirlaniyor;
  String _kod = '';
  String _parola = '';
  String _erisim = '';
  String _hata = '';
  String _bagliAd = '';
  bool _bagliKontrol = false;
  bool _bagliPano = false;
  bool _bagliDosya = false;
  final _alinanlar = <(String, String)>[];
  bool _bagliOyunKolu = false;
  bool _kolSurucusuYok = false;

  DateTime _bitis = DateTime.now();
  Timer? _sayac;
  List<KayitliCihaz> _guvenilen = const [];
  bool _otomatikPort = true;
  final _ozelParola = TextEditingController();

  @override
  void initState() {
    super.initState();
    BaglantiVerSayfasi._acikSayisi++;
    _guvenilen = widget.motor.guvenilenCihazlar();
    _baslat();
    _tazele();
    _sayac = Timer.periodic(const Duration(seconds: 1), (t) {
      if (t.tick % 15 == 0 && _asama != _Asama.durdu) _tazele();
      if (mounted && _asama == _Asama.bekliyor) setState(() {});
    });
  }

  void _baslat({bool sessiz = false, bool yeniKod = false}) {
    _abonelik?.cancel();
    setState(() {
      if (!sessiz || _kod.isEmpty) {
        _asama = _Asama.hazirlaniyor;
      }
      _hata = '';
    });
    _abonelik = widget.motor
        .hostBaslat(
          ad: widget.motor.cihazAdi(),
          parola: _ozelParola.text.trim(),
          upnp: _otomatikPort,
          yeniKod: yeniKod,
        )
        .listen(
          _olay,
          onError: (Object e) {
            if (!mounted) return;
            setState(() {
              _asama = _Asama.hata;
              _hata = hataMetni(e);
            });
          },
        );
  }

  Future<void> _kolSurucusuKur() async {
    try {
      final acildi = await launchUrl(
        Uri.parse('https://github.com/nefarius/ViGEmBus/releases/latest'),
        mode: LaunchMode.externalApplication,
      );
      if (!acildi && mounted) {
        _mesaj('Sürücü sayfası açılamadı. Yeniden dokun.');
      }
    } catch (_) {
      if (mounted) _mesaj('Sürücü sayfası açılamadı. Yeniden dokun.');
    }
  }

  Future<void> _dosyaAc(String yol) async {
    try {
      final acildi = await launchUrl(Uri.file(yol));
      if (!acildi && mounted) {
        _mesaj('Dosya açılamadı. İndirilenler klasörüne bak.');
      }
    } catch (_) {
      if (mounted) _mesaj('Dosya açılamadı. İndirilenler klasörüne bak.');
    }
  }

  Future<void> _klasorAc(String dosyaYolu) async {
    try {
      final klasor = File(dosyaYolu).parent;
      final acildi = await launchUrl(Uri.directory(klasor.path));
      if (!acildi && mounted) {
        _mesaj('Klasör açılamadı. İndirilenler klasörüne bak.');
      }
    } catch (_) {
      if (mounted) _mesaj('Klasör açılamadı. İndirilenler klasörüne bak.');
    }
  }

  void _olay(HostOlay o) {
    if (!mounted) return;
    switch (o.tur) {
      case 'hazir':
        setState(() {
          _guvenilen = widget.motor.guvenilenCihazlar();
          _asama = _Asama.bekliyor;
          _kod = o.kod;
          _parola = o.parola;
          _erisim = o.erisim;
          _bitis = DateTime.now().add(kodSuresi);
        });
      // 'istek': onay penceresini uygulama kökü gösterir (bu ekran kapalıyken de).
      case 'baglandi':
        _kolSurucusuYok = false;
        setState(() {
          _asama = _Asama.bagli;
          _bagliAd = o.ad;
          _bagliKontrol = o.kontrol;
          _bagliPano = o.pano;
          _bagliDosya = o.dosya;
          _alinanlar.clear();
          _bagliOyunKolu = o.oyunKolu;
        });
      case 'dosya':
        setState(() => _alinanlar.insert(0, (o.ad, o.yol)));
        _mesaj('Dosya alındı: ${o.ad}');
      case 'koptu':
        _mesaj(o.metin);
        // Host yeni kod üretecek ('hazir' gelecek).
        setState(() => _asama = _Asama.hazirlaniyor);
      case 'durdu':
        setState(() {
          _asama = _Asama.durdu;
          _kod = '';
          _parola = '';
          _erisim = '';
          _hata = '';
          _bagliAd = '';
          _bagliKontrol = false;
          _bagliPano = false;
          _bagliDosya = false;
          _alinanlar.clear();
          _bagliOyunKolu = false;
          _kolSurucusuYok = false;
        });
        _mesaj(o.metin);
      case 'hata':
        setState(() {
          _asama = _Asama.hata;
          _hata = o.metin;
        });
      case 'uyari':
        if (o.metin.contains('ViGEmBus') || o.metin.contains('Oyun kolu sürücüsü')) {
          setState(() => _kolSurucusuYok = true);
        }
        _mesaj(o.metin);
      case 'yeniden':
        // Oturum sürüyor sayılır; izleyici dönünce 'baglandi' yeniden gelir.
        _mesaj(o.metin);
    }
  }

  void _mesaj(String m) {
    if (m.isEmpty) return;
    // Yeni bildirim eskisinin yerini alsın (üst üste sıraya girmesin).
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(m), duration: const Duration(seconds: 2)),
      );
  }

  void _kopyala(String metin, String ne) {
    Clipboard.setData(ClipboardData(text: metin));
    _mesaj('$ne kopyalandı');
  }

  @override
  void dispose() {
    BaglantiVerSayfasi._acikSayisi--;
    _ozelParola.dispose();
    _sayac?.cancel();
    _abonelik?.cancel();
    // Ekrandan çıkınca bağlantı da biter (arka planda gizli oturum kalmasın).
    if (_asama == _Asama.bagli) widget.motor.hostKes();
    widget.motor.hostDurdur();
    super.dispose();
  }

  void _guvenileniKaldir(KayitliCihaz c) {
    widget.motor.guvenilenKaldir(c.kimlik);
    setState(() => _guvenilen = widget.motor.guvenilenCihazlar());
    _mesaj('${c.ad} kaldırıldı. Bir dahaki sefere kod gerekecek.');
  }

  bool _sorgulaniyor = false;
  Set<String> _acik = {};
  Future<void> _tazele() async {
    if (_sorgulaniyor) return;
    _sorgulaniyor = true;
    try {
      final acik = await widget.motor.cevrimiciKimlikler();
      if (mounted) {
        setState(() {
          _acik = acik;
          _guvenilen = widget.motor.guvenilenCihazlar();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _acik = {};
          _guvenilen = widget.motor.guvenilenCihazlar();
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
    widget.motor.guvenilenYenidenAdla(c.kimlik, ad);
    setState(() => _guvenilen = widget.motor.guvenilenCihazlar());
  }

  Widget _guvenilenler() {
    if (_guvenilen.isEmpty) return const SizedBox.shrink();
    final cam = GloryCamTemasi.of(context);
    return Column(
      key: const Key('guvenilen_liste'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Güvenilen cihazlar',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            IconButton(
              key: const Key('guvenilen_yenile'),
              tooltip: 'Yenile',
              onPressed: _tazele,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          'Bu cihazlar kod olmadan bağlanabilir. Her seferinde yine senden onay istenir.',
          style: TextStyle(color: cam.ikincilMetin, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (final (i, c) in _guvenilen.indexed)
          CamKatman.arka(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: Icon(
                Icons.verified_user_outlined,
                color: cam.vurguMetin,
              ),
              title: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(c.ad),
                  if (_acik.contains(c.kimlik))
                    CamKatman.yuzen(
                      key: Key('guvenilen_acik_$i'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.circle, color: Renk.basari, size: 8),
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
              subtitle: Text(
                'Son bağlanma: ${goreliZaman(c.sonGorulme)}${c.ad != c.asilAd ? ' · ${c.asilAd}' : ''}',
              ),
              trailing: Wrap(
                children: [
                  IconButton(
                    key: Key('guvenilen_adla_$i'),
                    tooltip: 'Adını değiştir',
                    onPressed: () => _adla(c),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  TextButton(
                    key: Key('guvenilen_kaldir_$i'),
                    onPressed: () => _guvenileniKaldir(c),
                    child: const Text('Kaldır'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const GloryCamAppBar(title: Text('Bağlantı ver')),
      body: GloryZemin(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [_icerik()],
            ),
          ),
        ),
      ),
    );
  }

  Widget _icerik() {
    final cam = GloryCamTemasi.of(context);
    switch (_asama) {
      case _Asama.hazirlaniyor:
        return Padding(
          padding: const EdgeInsets.only(top: 60),
          child: CamKatman.arka(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(
                  'Bağlantı hazırlanıyor…',
                  style: TextStyle(color: cam.ikincilMetin),
                ),
              ],
            ),
          ),
        );
      case _Asama.durdu:
        return CamKatman.arka(
          key: const Key('ver_durdu'),
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(
                Icons.pause_circle_outline_rounded,
                color: cam.ikincilMetin,
                size: 40,
              ),
              const SizedBox(height: 12),
              const Text(
                'Bağlantı durduruldu',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'Yeni bağlantılar şu anda kapalı.',
                textAlign: TextAlign.center,
                style: TextStyle(color: cam.ikincilMetin),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('ver_yeniden_baslat'),
                onPressed: _baslat,
                child: const Text('Yeniden başlat'),
              ),
            ],
          ),
        );
      case _Asama.hata:
        return CamKatman.arka(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Icon(Icons.error_outline, color: Renk.tehlike, size: 40),
              const SizedBox(height: 12),
              Text(
                _hata,
                key: const Key('ver_hata'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _baslat,
                child: const Text('Tekrar dene'),
              ),
            ],
          ),
        );
      case _Asama.bagli:
        return CamKatman.arka(
          padding: const EdgeInsets.all(22),
          child: Column(
            children: [
              const Icon(
                Icons.visibility_rounded,
                color: Renk.basari,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text(
                '$_bagliAd ekranını görüyor',
                key: const Key('ver_bagli'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _bagliKontrol
                    ? 'Fare ve klavyeyi kullanabiliyor.'
                    : 'Yalnız izliyor; kontrol edemez.',
                style: TextStyle(color: cam.ikincilMetin),
              ),
              if (_bagliPano)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Pano paylaşılıyor.',
                    key: const Key('ver_pano'),
                    style: TextStyle(color: cam.ikincilMetin),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                _bagliDosya
                    ? 'Sana dosya gönderebilir (İndirilenler\\AfuDesk).'
                    : 'Dosya gönderemez.',
                key: const Key('ver_dosya_izni'),
                style: TextStyle(color: cam.ikincilMetin),
              ),
              if (_alinanlar.isNotEmpty) ...[
                const SizedBox(height: 14),
                CamKatman.yuzen(
                  key: const Key('ver_alinanlar'),
                  yaricap: 14,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Alınan dosyalar',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('ver_klasor_ac'),
                            onPressed: () => _klasorAc(_alinanlar.first.$2),
                            icon: const Icon(Icons.folder_open, size: 18),
                            label: const Text('Klasörü aç'),
                          ),
                        ],
                      ),
                      for (final (i, (ad, yol)) in _alinanlar.indexed)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.download_done_rounded,
                                size: 18,
                                color: Renk.basari,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Tooltip(
                                  message: yol,
                                  child: Text(
                                    ad,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              TextButton(
                                key: Key('ver_alinan_ac_$i'),
                                onPressed: () => _dosyaAc(yol),
                                child: const Text('Aç'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                'Oyun kolu: ${_kolSurucusuYok ? 'sürücü yok' : (_bagliOyunKolu ? 'açık' : 'kapalı')}',
                key: const Key('ver_oyun_kolu'),
              ),
              if (_kolSurucusuYok) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('ver_kol_surucu_kur'),
                  onPressed: _kolSurucusuKur,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Gamepad sürücüsünü kur'),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                key: const Key('ver_kes'),
                style: FilledButton.styleFrom(
                  backgroundColor: cam.katman1,
                  foregroundColor: cam.vurguMetin,
                  side: BorderSide(color: cam.parlakKenar),
                ),
                onPressed: () => widget.motor.hostKes(),
                icon: const Icon(Icons.link_off),
                label: const Text('Bağlantıyı kes'),
              ),
            ],
          ),
        );
      case _Asama.bekliyor:
        final kalan = _bitis.difference(DateTime.now());
        final dk = kalan.inMinutes.clamp(0, 99);
        final sn = (kalan.inSeconds % 60)
            .clamp(0, 59)
            .toString()
            .padLeft(2, '0');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Bu iki bilgiyi bağlanacak kişiye gönder:',
              style: TextStyle(color: cam.ikincilMetin),
            ),
            const SizedBox(height: 14),
            CamKatman.arka(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '1. Bağlantı kodu',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cam.girdiZemin,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(
                      _kod,
                      key: const Key('ver_kod'),
                      maxLines: 4,
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                        color: cam.ikincilMetin,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('ver_kod_kopyala'),
                    onPressed: () => _kopyala(_kod, 'Kod'),
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Kodu kopyala'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            CamKatman.arka(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '2. Parola',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          _parola,
                          key: const Key('ver_parola'),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 6,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('ver_parola_kopyala'),
                    onPressed: () => _kopyala(_parola, 'Parola'),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Kopyala'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                CamKatman.yuzen(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 16,
                        color: cam.vurguMetin,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Kod $dk:$sn içinde yenilenecek',
                        key: const Key('ver_sure'),
                        style: TextStyle(color: cam.ikincilMetin, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                CamKatman.yuzen(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _erisim.startsWith('İnternet')
                            ? Icons.public
                            : Icons.lan_outlined,
                        size: 16,
                        color: cam.vurguMetin,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _erisim,
                          key: const Key('ver_erisim'),
                          style: TextStyle(
                            color: cam.ikincilMetin,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_erisim.contains('Yalnız aynı ağdan'))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'İnternet bağlantını kontrol et. Kod birkaç dakikada bir kendiliğinden yenilenir.',
                  key: const Key('ver_ag_onerisi'),
                  style: TextStyle(color: cam.ikincilMetin),
                ),
              ),
            const SizedBox(height: 18),
            Text(
              'Biri bağlanmak istediğinde sana sorulacak. Onay vermeden kimse ekranını göremez.',
              style: TextStyle(color: cam.ikincilMetin, fontSize: 13),
            ),
            _guvenilenler(),
            CamKatman.arka(
              margin: const EdgeInsets.only(top: 18),
              child: ExpansionTile(
                key: const Key('ver_gelismis'),
                expansionAnimationStyle: gloryAnimasyonStili(context),
                title: const Text('Gelişmiş'),
                children: [
                  SwitchListTile(
                    key: const Key('ver_otomatik_port'),
                    title: const Text('Modemde otomatik bağlantı noktası aç'),
                    subtitle: const Text(
                      'Desteklenen modemlerde doğrudan bağlanmayı kolaylaştırır.',
                    ),
                    value: _otomatikPort,
                    onChanged: (v) {
                      setState(() => _otomatikPort = v);
                      _baslat(sessiz: true);
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('ver_ozel_parola'),
                          controller: _ozelParola,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Kendi parolanı belirle (isteğe bağlı)',
                            hintText: 'Boş bırakılırsa otomatik oluşur',
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              key: const Key('ver_ozel_uygula'),
                              onPressed: () => _baslat(sessiz: true),
                              child: const Text('Parolayı uygula'),
                            ),
                            TextButton.icon(
                              key: const Key('ver_kod_yenile'),
                              onPressed: () => _baslat(yeniKod: true),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Yeni kod oluştur'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }
}

class IstekKarari {
  final bool kontrol;
  final bool pano;
  final bool dosya;
  final bool oyunKolu;
  const IstekKarari({
    required this.kontrol,
    required this.pano,
    required this.dosya,
    required this.oyunKolu,
  });
}

/// Gelen bağlantı isteği. Sonuç: null = reddet, [IstekKarari] = kabul (+izinler).
class IstekPenceresi extends StatefulWidget {
  final String ad;
  final Duration sure;

  /// Kayıtlı cihaz: kod olmadan bağlanıyor (rozetle belirtilir, onay yine gerekir).
  final bool kayitli;
  const IstekPenceresi({
    super.key,
    required this.ad,
    this.sure = const Duration(seconds: 60),
    this.kayitli = false,
  });

  @override
  State<IstekPenceresi> createState() => _IstekPenceresiDurum();
}

class _IstekPenceresiDurum extends State<IstekPenceresi> {
  bool _kontrol = true;
  bool _pano = false;
  bool _dosya = false;
  bool _oyunKolu = true;
  late int _kalan = widget.sure.inSeconds;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _kalan--);
      if (_kalan <= 0) {
        _t?.cancel();
        Navigator.of(context).pop(null);
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    return AlertDialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      contentPadding: EdgeInsets.zero,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: CamKatman.arka(
          yaricap: 22,
          padding: const EdgeInsets.all(22),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${widget.ad} bağlanmak istiyor',
                  key: const Key('istek_baslik'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (widget.kayitli)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: CamKatman.yuzen(
                      key: const Key('istek_kayitli'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.verified_user_outlined,
                            size: 16,
                            color: cam.vurguMetin,
                          ),
                          const SizedBox(width: 6),
                          const Flexible(
                            child: Text('Kayıtlı cihaz — kod gerekmedi'),
                          ),
                        ],
                      ),
                    ),
                  ),
                const Text('Kabul edersen ekranını görebilecek.'),
                const SizedBox(height: 10),
                CheckboxListTile(
                  key: const Key('istek_kontrol'),
                  contentPadding: EdgeInsets.zero,
                  value: _kontrol,
                  onChanged: (v) => setState(() => _kontrol = v ?? false),
                  title: const Text('Fare ve klavye kontrolüne izin ver'),
                ),
                CheckboxListTile(
                  key: const Key('istek_pano'),
                  contentPadding: EdgeInsets.zero,
                  value: _pano,
                  onChanged: (v) => setState(() => _pano = v ?? false),
                  title: const Text('Pano paylaşımı'),
                  subtitle: const Text(
                    'Kopyalanan metinler iki yönde paylaşılır.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                CheckboxListTile(
                  key: const Key('istek_dosya'),
                  contentPadding: EdgeInsets.zero,
                  value: _dosya,
                  onChanged: (v) => setState(() => _dosya = v ?? false),
                  title: const Text('Dosya almaya izin ver'),
                  subtitle: Text(
                    'Gelen dosyalar İndirilenler\\AfuDesk klasörüne kaydedilir.',
                    style: TextStyle(color: cam.ikincilMetin, fontSize: 12),
                  ),
                ),
                CheckboxListTile(
                  key: const Key('istek_oyun_kolu'),
                  contentPadding: EdgeInsets.zero,
                  value: _oyunKolu,
                  onChanged: (v) => setState(() => _oyunKolu = v ?? false),
                  title: const Text('Oyun kolu'),
                ),
                Text(
                  '$_kalan sn içinde yanıt vermezsen reddedilir.',
                  style: TextStyle(color: cam.ikincilMetin, fontSize: 12),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const Key('istek_red'),
                      onPressed: () => Navigator.pop(context, null),
                      child: const Text('Reddet'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('istek_kabul'),
                      onPressed: () => Navigator.pop(
                        context,
                        IstekKarari(
                          kontrol: _kontrol,
                          pano: _pano,
                          dosya: _dosya,
                          oyunKolu: _oyunKolu,
                        ),
                      ),
                      child: const Text('Kabul et'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
