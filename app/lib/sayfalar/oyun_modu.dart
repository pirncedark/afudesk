import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../guncelleme.dart';
import '../src/rust/api/oyun.dart' as oyun;
import '../tema.dart';
import 'oyun_olcum.dart';
import 'sunshine.dart';
export 'sunshine.dart' show SunshineDugmesi;

const _kanal = MethodChannel('afudesk/oyun');
const _cozunurlukler = {
  '720p': (1280, 720),
  '1080p': (1920, 1080),
  '1440p': (2560, 1440),
  '4K': (3840, 2160),
};
const _codecAdlari = {
  'auto': 'Otomatik',
  'h264': 'H.264',
  'hevc': 'HEVC',
  'av1': 'AV1',
};

class OyunModuSayfasi extends StatefulWidget {
  final String hedef, ad;
  final bool cevrimici;

  /// Testler için: gerçek ölçüm akışı ve yerel ayar okuma/yazma yerine konur.
  final Stream<int?>? olcum;
  final Future<String?> Function(String)? ayarOku;
  final Future<void> Function(String, String)? ayarYaz;
  const OyunModuSayfasi({
    super.key,
    required this.hedef,
    required this.ad,
    required this.cevrimici,
    this.olcum,
    this.ayarOku,
    this.ayarYaz,
  });

  @override
  State<OyunModuSayfasi> createState() => _OyunModuDurum();
}

class _OyunModuDurum extends State<OyunModuSayfasi>
    with WidgetsBindingObserver {
  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _windows => defaultTargetPlatform == TargetPlatform.windows;
  bool? _kurulu;
  bool _denetleniyor = true, _mesgul = false, _ipucu = false;
  String? _hata;
  String _profil = '1080p', _codec = 'auto';
  int _fps = 60;
  bool _manuel = false, _surround = false;
  final _en = TextEditingController(text: '1920');
  final _boy = TextEditingController(text: '1080');
  final _mbps = TextEditingController(text: '50');
  final _form = GlobalKey<FormState>();
  bool _gorunur = true;
  Stream<int?>? _rtt;
  Stream<int?>? _verilenOlcum;
  // Ölçüm oturumu: dispose yalnız kendi başlattığı ölçümü durdurur.
  static int _olcumSayaci = 0;
  int _olcumOturumu = 0;

  Future<String?> _oku(String a) => (widget.ayarOku ?? yerelAyarOku)(a);
  Future<void> _yaz(String a, String d) => (widget.ayarYaz ?? yerelAyarYaz)(a, d);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _denetle();
    _ilkAcilis();
    _olcumuBaslat();
  }

  Future<void> _olcumuBaslat() async {
    try {
      _gorunur = await _oku('oyunOlcumGorunur') != '0';
    } catch (_) {
      // Ayar okunamazsa gösterge açık kalır.
    }
    if (!mounted) return;
    if (_gorunur) _olcumuAc();
    setState(() {});
  }

  /// Ölçüm yalnız gösterge görünürken çalışır.
  void _olcumuAc() {
    if (_rtt != null) return;
    if (widget.olcum != null) {
      _rtt = _verilenOlcum ??= widget.olcum!.asBroadcastStream();
    } else if (_windows) {
      _olcumOturumu = ++_olcumSayaci;
      _rtt = oyun
          .oyunOlcum(hedef: widget.hedef, oturumNo: _olcumOturumu)
          .map<int?>((o) => o.rttMs)
          .asBroadcastStream();
    }
  }

  void _olcumuKapat() {
    if (widget.olcum == null && _windows && _olcumOturumu != 0) {
      oyun.oyunOlcumDurdur(oturumNo: _olcumOturumu).catchError((_) {});
    }
    _olcumOturumu = 0;
    _rtt = null;
  }

  /// Ctrl+F: metin alanı odaktayken çalışmaz.
  bool get _gostergeDugmesiAcik =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() ==
      null;

  void _gostergeyiDegistir() {
    setState(() {
      _gorunur = !_gorunur;
      if (_gorunur) {
        _olcumuAc();
      } else {
        _olcumuKapat();
      }
    });
    _yaz('oyunOlcumGorunur', _gorunur ? '1' : '0').catchError((_) {});
  }

  Future<void> _ilkAcilis() async {
    try {
      if (await _oku('oyunIpucu') != '1' && mounted) {
        setState(() => _ipucu = true);
        await _yaz('oyunIpucu', '1');
      }
    } catch (_) {
      // Depolama erişilemezse oyun yine açılabilir.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _kurulu != true) _denetle();
  }

  Future<void> _denetle() async {
    try {
      final kurulu = _android
          ? await _kanal.invokeMethod<bool>('kurulu')
          : _windows
          ? await oyun.moonlightKurulu()
          : null;
      if (mounted) {
        setState(() {
          _kurulu = kurulu;
          _denetleniyor = false;
          _hata = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _denetleniyor = false;
          _hata = 'Moonlight denetlenemedi, yeniden dene.';
        });
      }
    }
  }

  Future<void> _calistir(Future<String?> Function() islem) async {
    if (_mesgul) return;
    setState(() {
      _mesgul = true;
      _hata = null;
    });
    String? hata;
    try {
      hata = await islem();
    } catch (_) {
      hata = 'Moonlight açılamadı, yeniden dene.';
    } finally {
      if (mounted) {
        setState(() {
          _mesgul = false;
          _hata = hata;
        });
      }
    }
  }

  Future<String?> _baslat() async {
    if (_kurulu == null) {
      await _denetle();
      return _kurulu == null ? 'Moonlight denetlenemedi, yeniden dene.' : null;
    }
    if (_kurulu == false) {
      final url = _android
          ? 'https://play.google.com/store/apps/details?id=com.limelight'
          : 'https://moonlight-stream.org/';
      return await launchUrl(
            Uri.parse(url),
            mode: LaunchMode.externalApplication,
          )
          ? null
          : 'İndirme sayfası açılamadı, yeniden dene.';
    }
    if (_android) {
      return await _kanal.invokeMethod<bool>('baslat') == true
          ? null
          : 'Moonlight açılamadı, kurulumu kontrol et.';
    }
    final (en, boy) =
        _cozunurlukler[_profil] ??
        (int.tryParse(_en.text) ?? 0, int.tryParse(_boy.text) ?? 0);
    final mbps = double.tryParse(_mbps.text.replaceAll(',', '.'));
    if (en < 320 || en > 15360 || boy < 240 || boy > 8640) {
      return 'Çözünürlük geçersiz, Gelişmiş bölümünde boyutları düzelt.';
    }
    if (_manuel &&
        (mbps == null || !mbps.isFinite || mbps < 0.5 || mbps > 500)) {
      return 'Bitrate geçersiz, 0,5 ile 500 Mbps arasında bir değer gir.';
    }
    return oyun.oyunBaslat(
      hedef: widget.hedef,
      genislik: en,
      yukseklik: boy,
      fps: _fps,
      codec: _codec,
      bitrateKbps: _manuel ? (mbps! * 1000).round() : null,
      surround: _surround,
      performansKatmani: _gorunur,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _olcumuKapat();
    _en.dispose();
    _boy.dispose();
    _mbps.dispose();
    super.dispose();
  }

  Widget _secim<T>(
    String ad,
    T deger,
    Map<T, String> secimler,
    ValueChanged<T> sec,
  ) => DropdownButtonFormField<T>(
    initialValue: deger,
    decoration: InputDecoration(labelText: ad),
    items: [
      for (final e in secimler.entries)
        DropdownMenuItem(value: e.key, child: Text(e.value)),
    ],
    onChanged: (v) {
      if (v != null) setState(() => sec(v));
    },
  );

  Widget _sayi(String ad, TextEditingController kontrol, int min, int max) =>
      TextFormField(
        controller: kontrol,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: ad),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (s) {
          final v = int.tryParse(s ?? '');
          return v == null || v < min || v > max
              ? '$min–$max arasında gir.'
              : null;
        },
      );

  Widget _hedefKartlari() {
    final boyut = _cozunurlukler[_profil];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: Text('Hedef ayarlar'),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (ad, deger) in [
              (
                'Çözünürlük',
                boyut == null ? 'Özel' : '${boyut.$1}×${boyut.$2}',
              ),
              ('FPS', '$_fps'),
              ('Codec', _codecAdlari[_codec]!),
              ('Bitrate', _manuel ? '${_mbps.text} Mbps' : 'Otomatik'),
            ])
              CamKatman.yuzen(
                yaricap: 14,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Column(children: [Text(ad), Text(deger)]),
              ),
          ],
        ),
        if (_gorunur && _rtt != null) ...[
          const SizedBox(height: 6),
          OyunOlcumKarti(rtt: _rtt!, hedefFps: _fps),
        ],
      ],
    );
  }

  Widget _ayarlar() {
    return CamKatman.arka(
      margin: const EdgeInsets.only(top: 14),
      child: ExpansionTile(
      expansionAnimationStyle: gloryAnimasyonStili(context),
      title: const Text('Gelişmiş'),
      childrenPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      children: [
        const SizedBox(height: 12),
        _secim('Çözünürlük', _profil, {
          for (final v in [..._cozunurlukler.keys, 'Özel']) v: v,
        }, (v) => _profil = v),
        if (_profil == 'Özel')
          Row(
            children: [
              Expanded(child: _sayi('Genişlik', _en, 320, 15360)),
              const SizedBox(width: 8),
              Expanded(child: _sayi('Yükseklik', _boy, 240, 8640)),
            ],
          ),
        const SizedBox(height: 8),
        _secim('FPS', _fps, {
          for (final v in [30, 60, 90, 120, 144]) v: '$v FPS',
        }, (v) => _fps = v),
        const SizedBox(height: 8),
        _secim('Codec', _codec, _codecAdlari, (v) => _codec = v),
        SwitchListTile(
          title: const Text('Bitrate değerini seç'),
          value: _manuel,
          onChanged: (v) => setState(() => _manuel = v),
        ),
        if (_manuel)
          TextFormField(
            controller: _mbps,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Bitrate (Mbps)'),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            onChanged: (_) => setState(() {}),
            validator: (s) {
              final v = double.tryParse((s ?? '').replaceAll(',', '.'));
              return v == null || !v.isFinite || v < 0.5 || v > 500
                  ? '0,5 ile 500 Mbps arasında gir.'
                  : null;
            },
          ),
        SwitchListTile(
          title: const Text('Çevresel ses'),
          subtitle: Text(_surround ? 'Surround' : 'Stereo'),
          value: _surround,
          onChanged: (v) => setState(() => _surround = v),
        ),
        if (_kurulu == true)
          OutlinedButton(
            onPressed: _mesgul ? null : () => _calistir(oyun.oyunEslesmeAc),
            child: const Text('Moonlight ile eşleştir'),
          ),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.keyF, control: true):
          _GostergeNiyeti(),
    },
    child: Actions(
      actions: {
        _GostergeNiyeti: CallbackAction<_GostergeNiyeti>(
          onInvoke: (_) {
            if (_gostergeDugmesiAcik) _gostergeyiDegistir();
            return null;
          },
        ),
      },
      child: Focus(autofocus: true, child: _iskelet(context)),
    ),
  );

  Widget _iskelet(BuildContext context) => Scaffold(
    appBar: const GloryCamAppBar(title: Text('Oyun Modu')),
    body: GloryZemin(child: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  widget.ad,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: widget.cevrimici ? Renk.basari : Renk.soluk,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      widget.cevrimici ? 'Çevrimiçi' : 'Çevrimiçi görünmüyor',
                    ),
                  ],
                ),
                if (_windows) _hedefKartlari(),
                if (_ipucu)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      _android
                          ? 'Başlat’a dokun, ardından Moonlight’ta ${widget.ad} adlı bilgisayarı seç.'
                          : 'İlk bağlantı için Moonlight’ta bilgisayarını eşleştir, ardından Başlat’a dokun.',
                    ),
                  ),
                const SizedBox(height: 16),
                if (_windows || _android)
                  FilledButton.icon(
                    onPressed: _denetleniyor || _mesgul
                        ? null
                        : () {
                            if (_kurulu == true &&
                                !(_form.currentState?.validate() ?? true)) {
                              return;
                            }
                            _calistir(_baslat);
                          },
                    icon: Icon(
                      _kurulu == false ? Icons.download : Icons.sports_esports,
                    ),
                    label: Text(
                      _denetleniyor
                          ? 'Kontrol ediliyor…'
                          : _kurulu == true
                          ? 'Başlat'
                          : _kurulu == false
                          ? 'Moonlight indir'
                          : 'Yeniden dene',
                    ),
                  )
                else
                  const Text('Oyun modunu Windows veya Android cihazında aç.'),
                if (_hata != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _hata!,
                      style: const TextStyle(color: Renk.tehlike),
                    ),
                  ),
                if (_windows) _ayarlar(),
                if (_android)
                  const CamKatman(
                    margin: EdgeInsets.only(top: 14),
                    child: ListTile(
                      title: Text('Oyun ayarları'),
                      subtitle: Text(
                        'Görüntü ve ses ayarlarını Moonlight’ta seçebilirsin.',
                      ),
                    ),
                  ),
                if (_windows)
                  OutlinedButton(
                    onPressed: () => sunshineAc(context),
                    child: const Text('Bu bilgisayarda Sunshine'),
                  ),
              ],
            ),
          ),
        ),
      ),
    )),
  );
}

class _GostergeNiyeti extends Intent {
  const _GostergeNiyeti();
}
