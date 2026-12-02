import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../dokunma.dart';
import '../yakinlastirma.dart';
import '../bilesenler/oyun_kolu_katmani.dart';
import '../klavye.dart';
import '../motor.dart';
import '../gorsel_paylas.dart';
import '../oyun_kolu.dart';
import '../pencere.dart';
import '../tema.dart';
import '../terminal_girdi.dart';
import 'terminal_modu.dart';

// Windows HWND(-1) is reserved; older hosts reject it as an unknown window.
const _yeniTerminal = {
  'id': '18446744073709551615',
  'baslik': 'Yeni terminal aç',
};

/// Uzak ekran oturumu: bağlanır, onayı bekler, kareleri çizer, girdiyi gönderir.
class OturumSayfasi extends StatefulWidget {
  final Motor motor;
  final GorselPaylas? gorselPaylas;
  final String kod;
  final String parola;

  /// Doluysa kod/parola yerine bu kayıtlı bilgisayara bağlanılır.
  final String? kayitliKimlik;
  final Stream<IzleyiciOlay> Function()? baglantiAc;

  /// Google dahil her bağlantı türünde ilk kabulden sonra terminali seçer.
  final bool terminalleBasla;
  const OturumSayfasi({
    super.key,
    required this.motor,
    this.gorselPaylas,
    this.kod = '',
    this.parola = '',
    this.kayitliKimlik,
    this.baglantiAc,
    this.terminalleBasla = false,
  });

  @override
  State<OturumSayfasi> createState() => _OturumDurum();
}

enum _Asama { baglaniyor, onayBekleniyor, bagli, bitti }

class _OturumDurum extends State<OturumSayfasi> with WidgetsBindingObserver {
  StreamSubscription<IzleyiciOlay>? _abonelik;
  _Asama _asama = _Asama.baglaniyor;
  String _karsiAd = '';
  String _mesaj = '';
  bool _kontrol = false;
  bool _terminal = false,
      _terminalBekliyor = false,
      _terminalListeBekliyor = false;
  List<Map<String, dynamic>> _terminaller = [];
  String? _secilenTerminal;
  String? _acilacakTerminal;
  Size _terminalAlani = Size.zero;
  bool _terminalCtrl = false;
  bool _terminalIlkKare = false;
  int _kareNesli = 0;
  Timer? _terminalSaat;
  bool _terminalBaslangiciIstendi = false;
  bool _arkaPlanda = false;
  bool _baglandi = false;
  bool _arkaPlandaKoptu = false;
  Uint8List? _sonRgba;
  int _sonGenislik = 0;
  int _sonYukseklik = 0;
  Timer? _donusSaat;

  void _terminalIste() {
    if (!_kontrol ||
        _yeniden != null ||
        _terminalBekliyor ||
        _terminalListeBekliyor) {
      return;
    }
    setState(() => _terminalListeBekliyor = true);
    widget.motor.girdi(const Girdi('terminal_liste'));
    _terminalZamanAsimi();
  }

  void _terminalZamanAsimi() {
    _terminalSaat?.cancel();
    _terminalSaat = Timer(const Duration(seconds: 10), () {
      if (!mounted) return;
      // A delayed acknowledgement must not leave the host in terminal mode.
      if (_terminalBekliyor) widget.motor.girdi(const Girdi('terminal_kapat'));
      setState(() {
        _terminalBekliyor = false;
        _terminalListeBekliyor = false;
      });
      _terminalBilgi('Pencere açılamadı. Yeniden dene.');
    });
  }

  void _terminalBilgi(String metin) {
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(content: Text(metin)));
  }

  bool _isTerminal(Map<String, dynamic> oge) {
    final tur = oge['tur'] as String? ?? '';
    if (tur == 'terminal') return true;
    if (tur == 'pencere') return false;
    final uyg = (oge['uygulama'] as String? ?? '').toLowerCase();
    return uyg.contains('terminal') ||
        uyg == 'powershell' ||
        uyg.contains('komut') ||
        uyg.contains('cmd') ||
        uyg == 'wezterm' ||
        uyg == 'alacritty';
  }

  Future<void> _terminalListesi(String metin) async {
    if (!_terminalListeBekliyor || !_kontrol) return;
    _terminalSaat?.cancel();
    setState(() => _terminalListeBekliyor = false);
    try {
      final liste = (jsonDecode(metin) as List).cast<Map<String, dynamic>>();
      setState(() => _terminaller = [...liste, _yeniTerminal]);
      final terminaller = liste.where(_isTerminal).toList();
      final pencereler = liste.where((t) => !_isTerminal(t)).toList();

      final Map<String, dynamic>? secilen;
      if (widget.terminalleBasla && liste.length == 1) {
        secilen = liste.single;
      } else {
        secilen = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          isScrollControlled: true,
          sheetAnimationStyle: gloryAnimasyonStili(context),
          builder: (context) => _PencereSecimDiyalogu(
            terminaller: terminaller,
            pencereler: pencereler,
          ),
        );
      }
      if (secilen == null ||
          !mounted ||
          _asama != _Asama.bagli ||
          !_kontrol ||
          _yeniden != null) {
        return;
      }
      _terminalSec(secilen);
    } catch (_) {
      if (mounted) _terminalBilgi('Pencereler listelenemedi. Yeniden dene.');
    }
  }

  void _terminalSec(Map<String, dynamic> secilen) {
    if (!_kontrol ||
        _asama != _Asama.bagli ||
        _yeniden != null ||
        _terminalBekliyor) {
      return;
    }
    _tuslariBirak();
    setState(() {
      _terminalBekliyor = true;
      _secilenTerminal = '${secilen['id']}';
    });
    _acilacakTerminal = _secilenTerminal;
  }

  void _terminalOlculdu(Size boyut) {
    final id = _acilacakTerminal;
    if (!mounted ||
        !_terminalBekliyor ||
        !_kontrol ||
        _yeniden != null ||
        _asama != _Asama.bagli ||
        id == null ||
        boyut.isEmpty) {
      return;
    }
    _acilacakTerminal = null;
    _terminalAlani = boyut;
    widget.motor.girdi(
      Girdi(
        'terminal_ac',
        metin: id,
        dx: boyut.width.round(),
        dy: boyut.height.round(),
      ),
    );
    _terminalZamanAsimi();
  }

  void _terminalDurumu(String metin) {
    _terminalSaat?.cancel();
    if (metin == 'acik' && !_terminalBekliyor) {
      widget.motor.girdi(const Girdi('terminal_kapat'));
      return;
    }
    if (metin == 'acik' && _kontrol && _yeniden == null) {
      _kareyiTemizle();
      setState(() {
        _terminal = true;
        _terminalIlkKare = true;
        _terminalBekliyor = false;
      });
      // Yatay masaüstü kareleri yalnız kısa süre elenir; terminal gerçekten yataysa takılmasın.
      _terminalSaat = Timer(const Duration(seconds: 2), () {
        _terminalIlkKare = false;
      });
      if (widget.motor.dokunmatik) {
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
      _odak.requestFocus();
    } else {
      _terminalKapat(gonder: false);
      if (metin != 'kapali') {
        _terminalBilgi('Pencere açılamadı. Yeniden dene.');
      }
    }
  }

  void _terminalKapat({bool gonder = true}) {
    _terminalSaat?.cancel();
    _tuslariBirak();
    if (gonder && (_terminal || _terminalBekliyor)) {
      widget.motor.girdi(const Girdi('terminal_kapat'));
    }
    _yaziOdak.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    final degisti = _terminal || _terminalBekliyor;
    if (degisti) _kareyiTemizle();
    setState(() {
      _terminal = false;
      _terminalIlkKare = false;
      _terminalBekliyor = false;
      _terminalListeBekliyor = false;
      _klavyeAcik = false;
    });
    if (degisti && widget.motor.dokunmatik) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    _odak.requestFocus();
  }

  ui.Image? get _gecerliKare {
    final k = _kare;
    if (k == null || !goruntuCanli(k) || k.width <= 0 || k.height <= 0) {
      return null;
    }
    return k;
  }

  void _kareyiSerbestBirak({bool temizleOnbellek = true, bool yenile = false}) {
    _kareNesli++;
    if (temizleOnbellek) {
      _sonRgba = null;
      _sonGenislik = 0;
      _sonYukseklik = 0;
    }
    final eski = _kare;
    _kare = null;
    if (yenile && mounted) {
      setState(() {});
    }
    if (eski != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => eski.dispose());
    }
  }

  void _kareyiTemizle() => _kareyiSerbestBirak(temizleOnbellek: true);

  void _kareCoz(Uint8List rgba, int genislik, int yukseklik) {
    if (genislik <= 0 ||
        yukseklik <= 0 ||
        rgba.length < genislik * yukseklik * 4) {
      if (mounted && !_arkaPlanda) widget.motor.kareCizildi();
      return;
    }
    final nesil = _kareNesli;
    try {
      ui.decodeImageFromPixels(
        rgba,
        genislik,
        yukseklik,
        ui.PixelFormat.rgba8888,
        (img) {
          if (!mounted || _arkaPlanda || nesil != _kareNesli) {
            img.dispose();
            if (mounted && !_arkaPlanda) widget.motor.kareCizildi();
            return;
          }
          _donusSaat?.cancel();
          final eski = _kare;
          setState(() => _kare = img);
          // Eski görüntü bu karede hâlâ çizim katmanında olabilir: kare çizildikten sonra bırak.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            eski?.dispose();
            if (!mounted || _arkaPlanda || nesil != _kareNesli) return;
            widget.motor.kareCizildi();
          });
        },
      );
    } catch (_) {
      if (mounted && !_arkaPlanda) widget.motor.kareCizildi();
    }
  }

  void _terminalCtrlDegistir() {
    setState(() => _terminalCtrl = !_terminalCtrl);
    widget.motor.girdi(Girdi('tus', ad: 'Ctrl', basili: _terminalCtrl));
  }

  void _terminalCtrlKisayol(String harf) {
    if (!_terminalCtrl) {
      widget.motor.girdi(const Girdi('tus', ad: 'Ctrl', basili: true));
    }
    _ozelTus(harf);
    widget.motor.girdi(const Girdi('tus', ad: 'Ctrl', basili: false));
    setState(() => _terminalCtrl = false);
  }

  Future<void> _terminalYapistir() async {
    final veri = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || !_terminal || !_kontrol || _yeniden != null) return;
    if (_terminalCtrl) _terminalCtrlDegistir();
    if (veri?.text?.isNotEmpty ?? false) {
      _yaziSifirla();
      _gonder([Girdi('metin', metin: veri!.text!)]);
    }
  }

  Future<void> _terminalGorselYapistir() async {
    if (!_dosyaIzni || _aktarim != null || _panoMesgul) return;
    _panoMesgul = true;
    try {
      await _terminalGorselYapistirIc();
    } finally {
      _panoMesgul = false;
    }
  }

  bool _panoMesgul = false;

  Future<void> _terminalGorselYapistirIc() async {
    final veri = await Clipboard.getData(Clipboard.kTextPlain);
    // Önce metin varsa metin yapıştır.
    if (veri?.text?.isNotEmpty ?? false) {
      if (!mounted || !_terminal || !_kontrol || _yeniden != null) return;
      if (_terminalCtrl) _terminalCtrlDegistir();
      _yaziSifirla();
      _gonder([Girdi('metin', metin: veri!.text!)]);
      return;
    }
    // Görsel varsa panodaki görseli dosya olarak gönder.
    final Uint8List? gorsel = await _panoGorselAl();
    if (gorsel == null || gorsel.isEmpty) return;
    if (!mounted ||
        !_terminal ||
        !_kontrol ||
        _yeniden != null ||
        !_dosyaIzni ||
        _aktarim != null) {
      return;
    }
    final gecici = File(
      '${Directory.systemTemp.path}/afudesk_pano_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    var aktarimBasladi = false;
    try {
      await gecici.writeAsBytes(gorsel);
      if (!mounted ||
          !_terminal ||
          !_kontrol ||
          _yeniden != null ||
          !_dosyaIzni ||
          _aktarim != null) {
        return;
      }
      _geciciGorseliSil();
      _geciciGorsel = gecici;
      _gorselAktarimi = true;
      setState(() => _aktarim = _Aktarim(gecici.uri.pathSegments.last));
      await widget.motor.dosyaGonder(gecici.path);
      aktarimBasladi = true;
    } catch (_) {
      _geciciGorseliSil(gecici);
      if (mounted) {
        setState(() => _aktarim = null);
        _gorselAktarimi = false;
        _terminalBilgi('Görsel gönderilemedi. Yeniden dene.');
      }
    } finally {
      if (!aktarimBasladi) {
        _geciciGorseliSil(gecici);
      }
    }
  }

  Future<Uint8List?> _panoGorselAl() async {
    try {
      final sonuc = await const MethodChannel('afudesk/pano')
          .invokeMethod<Uint8List>('gorselAl');
      return sonuc;
    } catch (_) {
      return null;
    }
  }

  bool _dosyaIzni = false;
  GorselPaylas get _paylas => widget.gorselPaylas ?? GorselPaylas.ortak;
  bool _gorselAktarimi = false;
  _Aktarim? _aktarim;
  File? _geciciGorsel;

  void _geciciGorseliSil([File? dosya]) {
    final hedef = dosya ?? _geciciGorsel;
    if (hedef == null) return;
    if (identical(hedef, _geciciGorsel)) _geciciGorsel = null;
    try {
      if (hedef.existsSync()) hedef.deleteSync();
    } catch (_) {}
  }

  void _aktarimiSifirla() {
    _aktarim = null;
    _gorselAktarimi = false;
    _geciciGorseliSil();
  }
  bool _p2 = false;
  int _rtt = -1, _fps = 0, _gecikme = 0;
  // Veri relay üzerinden mi geçiyor (doğrudan yol kurulamadı)?
  bool _aktarmali = false;
  // Bağlantı koptu, kendiliğinden yeniden bağlanılıyor: gösterilecek metin.
  String? _yeniden;
  ui.Image? _kare;
  final _odak = FocusNode();
  // Dokunmatik kip
  final _dokunma = DokunmaCevirici();
  final _zoom = Yakinlastirma();
  final _zoomParmaklar = <int, Offset>{};
  Timer? _dokunmaSaat;
  final _saat = Stopwatch()..start();
  late final _yaziOdak = FocusNode(onKeyEvent: _klavye);
  final Set<int> _basiliTuslar = {};
  final Map<int, String> _tusAdlari = {};
  final Map<int, Duration> _sonTekrar = {};
  final Set<String> _basiliFare = {};
  final _yazi = TextEditingController(text: _gozcu);
  String _oncekiYazi = _gozcu;
  late final _basKonus = BasKonusGirdisi(
    _gonder,
    sesDestegi: () => widget.motor.sesDestegi,
    sesSurucuYok: () => widget.motor.sesSurucuYok,
    surucuUyarisi: _mikrofonSurucuUyarisi,
    sesHostEski: () => widget.motor.sesHostEski,
    hostEskiUyarisi: _mikrofonHostEskiUyarisi,
  );

  void _mikrofonHostEskiUyarisi() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          "PC'deki AfuDesk eski. Güncellemek için PC'de AfuDesk'i aç.",
        ),
      ),
    );
  }

  void _mikrofonSurucuUyarisi() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: InkWell(
          onTap: () async {
            try {
              final acildi = await launchUrl(
                Uri.parse('https://vb-audio.com/Cable/'),
                mode: LaunchMode.externalApplication,
              );
              if (!acildi && mounted) {
                _terminalBilgi('Bağlantı açılamadı. Yeniden dokun.');
              }
            } catch (_) {
              if (mounted) _terminalBilgi('Bağlantı açılamadı. Yeniden dokun.');
            }
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                "Telefon mikrofonu için PC'ye VB-CABLE kur. Kurmak için dokun.",
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _konusmaModu = false;
  bool _klavyeAcik = false;
  bool _oyunKoluIzni = false, _kolAcik = false;
  OyunKoluDurumu? _sonKol, _bekleyenKol;
  DateTime _kolSonGonderim = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _kolGonderimBekle;
  static const _kolKanal = MethodChannel('afudesk/kol');
  static bool _kolIpucuGosterildi = false;
  static bool _zoomIpucuGosterildi = false;
  static const _gozcu = '\u200b';

  void _konusmaModuDegistir() {
    setState(() => _konusmaModu = !_konusmaModu);
    if (!_konusmaModu) {
      _basKonus.iptal();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _paylas.addListener(_bekleyenGorseliGonder);
    unawaited(_paylas.baslat());
    _yaziOdak.addListener(_yaziOdakDegisti);
    _yazi.addListener(_imeDegisti);
    _kolKanal.setMethodCallHandler(_androidKol);
    if (widget.motor.dokunmatik) {
      // Pencere seçerken alınan ölçü, telefonun kullandığı yönü korumalı.
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    _baglantiyiBaslat();
  }

  void _baglantiyiBaslat() {
    _aktarimiSifirla();
    _abonelik?.cancel();
    final akis = widget.baglantiAc != null
        ? widget.baglantiAc!()
        : widget.kayitliKimlik != null
        ? widget.motor.kayitliBaglan(
            kimlik: widget.kayitliKimlik!,
            ad: widget.motor.cihazAdi(),
          )
        : widget.motor.baglan(
            kod: widget.kod,
            parola: widget.parola,
            ad: widget.motor.cihazAdi(),
          );
    _abonelik = akis.listen(
      _olay,
      onError: (Object e) => _bitir(hataMetni(e)),
      onDone: () {
        if (_asama != _Asama.bitti) _bitir('Bağlantı kapandı.');
      },
    );
  }

  void _tekrarBaglan() {
    setState(() {
      _asama = _Asama.baglaniyor;
      _mesaj = '';
      _yeniden = null;
      _kontrol = false;
    });
    _baglantiyiBaslat();
  }

  Future<void> _androidKol(MethodCall call) async {
    if (call.method == 'kol' && call.arguments is Map) {
      _kolDurumuDegisti(
        OyunKoluDurumu.android(
          Map<Object?, Object?>.from(call.arguments as Map),
        ),
      );
    }
  }

  void _kolDurumuDegisti(OyunKoluDurumu durum) {
    if (!_oyunKoluIzni || !mounted) return;
    _bekleyenKol = durum;
    if (durum == const OyunKoluDurumu()) {
      _kolGonderimBekle?.cancel();
      _kolGonderimBekle = null;
      _kolGonder();
      return;
    }
    final kalan =
        const Duration(milliseconds: 4) -
        DateTime.now().difference(_kolSonGonderim);
    if (kalan <= Duration.zero) {
      _kolGonderimBekle?.cancel();
      _kolGonderimBekle = null;
      _kolGonder();
    } else {
      _kolGonderimBekle ??= Timer(kalan, _kolGonder);
    }
  }

  void _kolGonder() {
    _kolGonderimBekle = null;
    final durum = _bekleyenKol;
    if (durum == null || !_oyunKoluIzni || durum == _sonKol) return;
    _sonKol = durum;
    _kolSonGonderim = DateTime.now();
    widget.motor.izleyiciKol(durum);
  }

  void _koluSifirla() {
    _kolGonderimBekle?.cancel();
    _kolGonderimBekle = null;
    const notr = OyunKoluDurumu();
    final aktif =
        (_sonKol != null && _sonKol != notr) ||
        (_bekleyenKol != null && _bekleyenKol != notr);
    _bekleyenKol = null;
    if (_oyunKoluIzni && aktif) {
      _sonKol = notr;
      _kolSonGonderim = DateTime.now();
      widget.motor.izleyiciKol(notr);
    } else if (!_oyunKoluIzni) {
      _sonKol = null;
    }
  }

  bool _kaliciHataMi(String m) {
    final k = m.toLowerCase();
    return k.contains('kaldırdı') ||
        k.contains('geçersiz') ||
        k.contains('sona erdi') ||
        k.contains('sürümleri uyuşmuyor') ||
        k.contains('reddedildi') ||
        k.contains('reddetti') ||
        k.contains('yanlış');
  }

  void _bitir(String m) {
    if (!mounted) return;
    if (_arkaPlanda && _baglandi && !_kaliciHataMi(m)) {
      _arkaPlandaKoptu = true;
      _tuslariBirak();
      _terminalKapat(gonder: false);
      setState(() {
        _aktarimiSifirla();
        _kontrol = false;
        _yeniden = 'Yeniden bağlanılıyor…';
      });
      return;
    }
    _tuslariBirak();
    _terminalKapat();
    _kontrol = false;
    setState(() {
      _aktarimiSifirla();
      _asama = _Asama.bitti;
      _mesaj = m;
    });
  }

  void _olay(IzleyiciOlay o) {
    if (!mounted) return;
    switch (o.tur) {
      case 'terminal_liste':
        _terminalListesi(o.metin);
      case 'terminal_durum':
        _terminalDurumu(o.metin);
      case 'terminal_uyari':
        if (_terminal) _terminalBilgi(o.metin);
      case 'bekliyor':
        setState(() {
          _asama = _Asama.onayBekleniyor;
          _karsiAd = o.ad;
        });
      case 'kabul':
        if (_kontrol && !o.kontrol) {
          _terminalKapat();
          _tuslariBirak();
        }
        _baglandi = true;
        _arkaPlandaKoptu = false;
        _donusSaat?.cancel();
        if (!o.oyunKolu) {
          _oyunKoluIzni = false;
          _koluSifirla();
        }
        setState(() {
          _yeniden = null;
          _asama = _Asama.bagli;
          _kontrol = o.kontrol;
          _dosyaIzni = o.dosya;
          _oyunKoluIzni = o.oyunKolu;
          if (!o.dosya) _aktarimiSifirla();
          if (!o.oyunKolu) _kolAcik = false;
        });
        _bekleyenGorseliGonder();
        _odak.requestFocus();
        if (widget.terminalleBasla &&
            !_terminalBaslangiciIstendi &&
            o.kontrol) {
          _terminalBaslangiciIstendi = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _asama == _Asama.bagli) _terminalIste();
          });
        }
        if (widget.motor.dokunmatik && o.kontrol) {
          // Uzun basışı zamanında yakalamak için düzenli yokla.
          _dokunmaSaat?.cancel();
          _dokunmaSaat = Timer.periodic(
            const Duration(milliseconds: 100),
            (_) => _gonder(_dokunma.zaman(_ms)),
          );
        }
        if (widget.motor.dokunmatik && !_zoomIpucuGosterildi) {
          _zoomIpucuGosterildi = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                // Alt çubuğun (klavye, bas-konuş) üstünde dursun, düğmeleri kapatmasın.
                const SnackBar(
                  content: Text('İki parmakla yakınlaştır.'),
                  behavior: SnackBarBehavior.floating,
                  margin: EdgeInsets.fromLTRB(16, 0, 16, 88),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          });
        }
        if (widget.motor.dokunmatik && o.oyunKolu && !_kolIpucuGosterildi) {
          _kolIpucuGosterildi = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Kolu telefona Bluetooth ile bağla ya da ekrandaki kolu kullan.',
                  ),
                ),
              );
            }
          });
        }
      case 'kol':
        setState(() => _p2 = true);
      case 'kare':
        // Desktop frames already in flight must not flash inside terminal mode.
        if (_terminalIlkKare &&
            _terminalAlani.height > _terminalAlani.width &&
            o.genislik > o.yukseklik) {
          widget.motor.kareCizildi();
          break;
        }
        if (o.genislik <= 0 ||
            o.yukseklik <= 0 ||
            o.rgba.length < o.genislik * o.yukseklik * 4) {
          widget.motor.kareCizildi();
          break;
        }
        _terminalIlkKare = false;
        _sonRgba = o.rgba;
        _sonGenislik = o.genislik;
        _sonYukseklik = o.yukseklik;
        if (_arkaPlanda) {
          break;
        }
        _kareCoz(o.rgba, o.genislik, o.yukseklik);
      case 'istatistik':
        setState(() {
          _rtt = o.rttMs;
          _fps = o.fps;
          _gecikme = o.gecikmeMs;
          _aktarmali = o.metin == 'relay';
          _yeniden = null;
        });
        _bekleyenGorseliGonder();
      case 'yeniden':
        _terminalKapat();
        _tuslariBirak();
        setState(() {
          _aktarimiSifirla();
          _yeniden = o.metin;
        });
      case 'kaydedildi':
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              key: const Key('oturum_kaydedildi'),
              content: Text(
                '${o.ad} kaydedildi. Bir dahaki sefere kod ve parola gerekmez.',
              ),
              duration: const Duration(seconds: 3),
            ),
          );
      case 'pano':
        // Masaüstünde çekirdek panoya zaten yazdı; dokunmatik cihazda (Android) çekirdeğin
        // pano erişimi yok, metni arayüz yazar.
        if (widget.motor.dokunmatik) {
          Clipboard.setData(ClipboardData(text: o.metin));
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Pano güncellendi'),
              duration: Duration(seconds: 1),
            ),
          );
      case 'dosya':
        _dosyaOlayi(o);

      case 'koptu':
      case 'hata':
        _bitir(o.metin);
      case 'titresim':
        _titresim(o.buyuk, o.kucuk);
    }
  }

  // --- dosya gönderme ---

  Future<void> _dosyaGonder() async {
    final yol = await widget.motor.dosyaSec();
    if (yol == null || !mounted || !_gonderebilir) return;
    await _yoluGonder(yol, gorsel: false);
  }

  bool get _gonderebilir =>
      mounted &&
      _asama == _Asama.bagli &&
      _yeniden == null &&
      _dosyaIzni &&
      _aktarim == null;

  Future<void> _gorselSec() async {
    try {
      final yol = await widget.motor.dosyaSec(yalnizGorsel: true);
      if (yol != null && mounted) _paylas.ekle(yol);
    } catch (e) {
      if (mounted) {
        _terminalBilgi(
          e is StateError && e.message.startsWith('Görsel çok büyük.')
              ? e.message
              : 'Görsel seçilemedi. Yeniden dene.',
        );
      }
    }
  }

  void _bekleyenGorseliGonder() {
    final yol = _paylas.ilk;
    if (yol == null || !_gonderebilir) return;
    _paylas.al(yol);
    unawaited(_yoluGonder(yol, gorsel: true));
  }

  Future<void> _yoluGonder(String yol, {required bool gorsel}) async {
    _gorselAktarimi = gorsel;
    setState(() => _aktarim = _Aktarim(dosyaAdi(yol)));
    try {
      await widget.motor.dosyaGonder(yol);
    } catch (_) {
      if (!mounted) return;
      setState(() => _aktarim = null);
      _gorselAktarimi = false;
      _terminalBilgi(
        gorsel
            ? 'Görsel gönderilemedi. Yeniden dene.'
            : 'Dosya gönderilemedi. Yeniden dene.',
      );
      _bekleyenGorseliGonder();
    }
  }

  void _dosyaOlayi(IzleyiciOlay o) {
    if (!o.bitti) {
      setState(
        () => _aktarim = _Aktarim(
          o.ad,
          gonderilen: o.gonderilen,
          toplam: o.toplam,
        ),
      );
      return;
    }
    _geciciGorseliSil();
    setState(() => _aktarim = null);
    final basarili = o.metin.isEmpty;
    final gorseldi = _gorselAktarimi;
    _gorselAktarimi = false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('oturum_dosya_sonuc'),
          content: Text(
            basarili
                ? (gorseldi
                      ? (_terminal
                            ? 'Görsel yapıştırıldı.'
                            : "Görsel PC'ye gönderildi; PC'de Ctrl+V (terminalde Alt+V) ile yapıştırabilirsin.")
                      : '${o.ad} gönderildi.')
                : (gorseldi
                      ? 'Görsel gönderilemedi. Yeniden dene.'
                      : '${o.ad} gönderilemedi: ${o.metin}'),
          ),
          backgroundColor: basarili ? null : Renk.tehlike,
          duration: Duration(seconds: basarili ? 3 : 6),
        ),
      );
    _bekleyenGorseliGonder();
  }

  Widget _dosyaCubugu(_Aktarim a) {
    final cam = GloryCamTemasi.of(context);
    final oran = a.toplam > 0
        ? (a.gonderilen / a.toplam).clamp(0.0, 1.0)
        : null;
    final metin = oran == null
        ? '${a.ad} hazırlanıyor…'
        : '${a.ad} — %${(oran * 100).floor()} (${boyutMetni(a.gonderilen)} / ${boyutMetni(a.toplam)})';
    return CamKatman.yuzen(
      bulaniksiz: true,
      kenarCubugu: true,
      ustKenar: true,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.upload_file_rounded,
                    size: 18,
                    color: cam.ikincilMetin,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      metin,
                      key: const Key('oturum_dosya_metin'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                key: const Key('oturum_dosya_ilerleme'),
                value: oran,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _donusSaat?.cancel();
    _sonRgba = null;
    _paylas.removeListener(_bekleyenGorseliGonder);
    _geciciGorseliSil();
    _terminalSaat?.cancel();
    _tuslariBirak();
    if (_terminal || _terminalBekliyor) {
      widget.motor.girdi(const Girdi('terminal_kapat'));
    }
    WidgetsBinding.instance.removeObserver(this);
    _yaziOdak.removeListener(_yaziOdakDegisti);
    _kolGonderimBekle?.cancel();
    _kolKanal.setMethodCallHandler(null);
    if (widget.motor.dokunmatik) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _dokunmaSaat?.cancel();
    _yaziOdak.dispose();
    _yazi.removeListener(_imeDegisti);
    _yazi.dispose();
    _abonelik?.cancel();
    widget.motor.izleyiciKapat();
    final son = _kare;
    _kare = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => son?.dispose());
    _odak.dispose();
    super.dispose();
  }

  // --- girdi ---

  Offset? _normalize(Offset yerel, Size alan) {
    final k = _gecerliKare;
    if (k == null ||
        alan.isEmpty ||
        !alan.width.isFinite ||
        !alan.height.isFinite) {
      return null;
    }
    if (_terminal) {
      return Offset(
        (yerel.dx / alan.width).clamp(0, 1),
        (yerel.dy / alan.height).clamp(0, 1),
      );
    }
    // Görüntü alanın ortasına en-boy oranı korunarak yerleşir (BoxFit.contain).
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, y = k.height * olcek;
    if (g <= 0 || y <= 0) return null;
    final sol = (alan.width - g) / 2, ust = (alan.height - y) / 2;
    final nx = (yerel.dx - sol) / g, ny = (yerel.dy - ust) / y;
    if (nx < 0 || nx > 1 || ny < 0 || ny > 1) return null;
    return Offset(nx, ny);
  }

  void _konum(Offset yerel, Size alan) {
    if (!_kontrol) return;
    final n = _normalize(yerel, alan);
    if (n != null) widget.motor.girdi(Girdi('konum', x: n.dx, y: n.dy));
  }

  int get _ms => _saat.elapsedMilliseconds;

  /// Dokunmatik: ekran dışına taşan parmak kenara kırpılır.
  Offset? _normalizeKirp(Offset yerel, Size alan) {
    final k = _gecerliKare;
    if (k == null ||
        alan.isEmpty ||
        !alan.width.isFinite ||
        !alan.height.isFinite) {
      return null;
    }
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, y = k.height * olcek;
    if (g <= 0 || y <= 0) return null;
    final sol = (alan.width - g) / 2, ust = (alan.height - y) / 2;
    return Offset(
      ((yerel.dx - sol) / g).clamp(0.0, 1.0),
      ((yerel.dy - ust) / y).clamp(0.0, 1.0),
    );
  }

  void _gonder(List<Girdi> g) {
    if (g.isEmpty) return;
    for (final x in g) {
      if (x.tur == 'fare') {
        if (x.basili) {
          _basiliFare.add(x.ad);
        } else {
          _basiliFare.remove(x.ad);
        }
      }
      widget.motor.girdi(x);
    }
    // İmleç işaretini güncelle.
    if (g.any((x) => x.tur == 'konum') && mounted) setState(() {});
  }

  Future<void> _titresim(int buyuk, int kucuk) async {
    await HapticFeedback.mediumImpact();
    try {
      await _kolKanal.invokeMethod<void>('vibrate', {
        'duration': 25 + (buyuk + kucuk) ~/ 12,
      });
    } on PlatformException {
      // Sistem dokunsal geri bildirimi kullanılmaya devam eder.
    } on MissingPluginException {
      // Donanım köprüsü olmayan platformlarda telefonun dokunsal geri bildirimi yeterlidir.
    }
  }

  void _imeDegisti() => _yaziDegisti(_yazi.text);

  void _yaziSifirla() {
    _oncekiYazi = _gozcu;
    _yazi.value = const TextEditingValue(
      text: _gozcu,
      selection: TextSelection.collapsed(offset: 1),
    );
  }

  /// Composing ve commit aynı metni taşıyabilir; yalnız metin farkını gönder.
  void _yaziDegisti(String v) {
    if (v == _oncekiYazi) return;
    final onceki = _oncekiYazi;
    _oncekiYazi = v;
    if (!_kontrol || _yeniden != null) {
      _yaziSifirla();
      return;
    }
    if (_terminalCtrl) {
      final yeni = v.replaceAll(_gozcu, '');
      if (v.isEmpty) _ozelTus('Backspace');
      for (final harf in yeni.runes) {
        final c = String.fromCharCode(harf).toUpperCase();
        if (RegExp(r'^[A-Z]$').hasMatch(c)) _ozelTus(c.toLowerCase());
      }
      _yaziSifirla();
    } else if (!_terminal) {
      if (v.isEmpty) {
        _ozelTus('Backspace');
      } else {
        final yeni = v.replaceAll(_gozcu, '');
        if (yeni.isNotEmpty) _gonder([Girdi('metin', metin: yeni)]);
      }
      _yaziSifirla();
    } else if (v.isEmpty && onceki == _gozcu) {
      _ozelTus('Backspace');
      _yaziSifirla();
    } else {
      _gonder(
        imeGirdileri(onceki.replaceAll(_gozcu, ''), v.replaceAll(_gozcu, '')),
      );
      if (v.isEmpty) _yaziSifirla();
    }
  }

  void _ozelTus(String ad) {
    _yaziSifirla();
    _gonder([
      Girdi('tus', ad: ad, basili: true),
      Girdi('tus', ad: ad, basili: false),
    ]);
  }

  void _goruntuyuYenile() {
    widget.motor.kareCizildi();
    widget.motor.izleyiciCanlandir();
  }

  Widget _dokunmatikCubuk() {
    final dar = MediaQuery.sizeOf(context).width < 520;
    Widget t(String etiket, String ad, {IconData? simge}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: OutlinedButton(
        key: Key('ozel_$ad'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: () => _ozelTus(ad),
        child: simge != null ? Icon(simge, size: 18) : Text(etiket),
      ),
    );
    return CamKatman.yuzen(
      bulaniksiz: true,
      kenarCubugu: true,
      ustKenar: true,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          FilledButton.icon(
            key: const Key('oturum_klavye'),
            style: FilledButton.styleFrom(
              minimumSize: Size(dar ? 56 : 0, 56),
              padding: EdgeInsets.symmetric(horizontal: dar ? 8 : 16),
            ),
            onPressed: () {
              setState(() => _klavyeAcik = !_klavyeAcik);
              if (_klavyeAcik) {
                _yaziOdak.requestFocus();
                SystemChannels.textInput.invokeMethod<void>('TextInput.show');
              } else {
                _yaziOdak.unfocus();
                _odak.requestFocus();
              }
            },
            icon: Icon(_klavyeAcik ? Icons.keyboard_hide : Icons.keyboard),
            label: dar ? const SizedBox.shrink() : const Text('Klavye'),
          ),
          const SizedBox(width: 8),
          Tooltip(
            key: const Key('oturum_oyun_kolu_ipucu'),
            message: _oyunKoluIzni
                ? 'Dokunmatik kolu aç'
                : 'Karşı taraf oyun kolu izni vermedi',
            child: FilledButton(
              key: const Key('oturum_oyun_kolu'),
              style: FilledButton.styleFrom(
                minimumSize: Size(dar ? 56 : 0, 56),
                padding: EdgeInsets.symmetric(horizontal: dar ? 8 : 16),
                backgroundColor: _kolAcik ? Renk.vurgu : null,
                foregroundColor: _kolAcik ? Renk.vurguUstu : null,
              ),
              onPressed: _oyunKoluIzni
                  ? () => setState(() => _kolAcik = !_kolAcik)
                  : null,
              child: dar
                  ? const Icon(Icons.sports_esports)
                  : const Text('🎮 Oyun kolu'),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('oturum_konusma_modu'),
            style: FilledButton.styleFrom(
              minimumSize: Size(dar ? 56 : 0, 56),
              padding: EdgeInsets.symmetric(horizontal: dar ? 8 : 16),
              backgroundColor: _konusmaModu ? Renk.vurgu : null,
              foregroundColor: _konusmaModu ? Renk.vurguUstu : null,
            ),
            onPressed: _konusmaModuDegistir,
            child: dar
                ? Icon(_konusmaModu ? Icons.mic : Icons.mic_none)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_konusmaModu ? Icons.mic : Icons.mic_none, size: 18),
                      const SizedBox(width: 4),
                      const Text('Bas-konuş'),
                    ],
                  ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  t('Esc', 'Escape'),
                  t('Tab', 'Tab'),
                  t('', 'Enter', simge: Icons.keyboard_return),
                  t('', 'Backspace', simge: Icons.backspace_outlined),
                  t('', 'ArrowLeft', simge: Icons.arrow_back),
                  t('', 'ArrowUp', simge: Icons.arrow_upward),
                  t('', 'ArrowDown', simge: Icons.arrow_downward),
                  t('', 'ArrowRight', simge: Icons.arrow_forward),
                  t('Win', 'Meta'),
                  if (_yeniden == null)
                    IconButton(
                      key: const Key('oturum_goruntu_yenile'),
                      tooltip: 'Görüntüyü yenile',
                      onPressed: _goruntuyuYenile,
                      icon: const Icon(Icons.sync_rounded, size: 20),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 1,
            height: 1,
            child: Opacity(
              opacity: 0,
              child: TextField(
                key: const Key('oturum_yazi'),
                focusNode: _yaziOdak,
                controller: _yazi,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) {
                  _ozelTus('Enter');
                  _yaziOdak.requestFocus();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dokunmatikEkran(ui.Image? k) {
    return _klavyeOdak(
      Stack(
        children: [
          Positioned.fill(
            child: Container(
              color: Colors.black,
              child: LayoutBuilder(
                builder: (context, c) {
                  final alan = Size(c.maxWidth, c.maxHeight);
                  final gecerliAlan =
                      !alan.isEmpty &&
                      alan.width.isFinite &&
                      alan.height.isFinite;
                  final goruntuOlcek = k == null || !gecerliAlan
                      ? 1.0
                      : (alan.width / k.width).clamp(
                          0.0,
                          alan.height / k.height,
                        );
                  final goruntu = k == null || !gecerliAlan
                      ? (gecerliAlan ? (Offset.zero & alan) : Rect.zero)
                      : Rect.fromCenter(
                          center: Offset(alan.width / 2, alan.height / 2),
                          width: k.width * goruntuOlcek,
                          height: k.height * goruntuOlcek,
                        );
                  final imlec = _imlecKonumu(alan);
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: Listener(
                          key: const Key('oturum_ekran'),
                          onPointerDown: (e) {
                            if (_kolAcik && _oyunKoluIzni) return;
                            if (k == null) return;
                            _zoomParmaklar[e.pointer] = e.localPosition;
                            if (_zoomParmaklar.length == 2) {
                              final p = _zoomParmaklar.values.toList();
                              _zoom.basla(p[0], p[1]);
                            }
                            if (!_kontrol) return;
                            final n = _normalizeKirp(
                              _zoom.tersine(e.localPosition),
                              alan,
                            );
                            if (n != null) {
                              _gonder(_dokunma.bas(e.pointer, n.dx, n.dy, _ms));
                            }
                            if (_zoom.yakinlastiriyor) {
                              _dokunma.yakinlastirmaBasladi();
                            }
                          },
                          onPointerMove: (e) {
                            if (_kolAcik && _oyunKoluIzni) return;
                            if (!_zoomParmaklar.containsKey(e.pointer)) return;
                            _zoomParmaklar[e.pointer] = e.localPosition;
                            if (_zoomParmaklar.length == 2) {
                              final p = _zoomParmaklar.values.toList();
                              _zoom.guncelle(
                                p[0],
                                p[1],
                                alan,
                                goruntu: goruntu,
                              );
                              if (_zoom.yakinlastiriyor) {
                                _dokunma.yakinlastirmaBasladi();
                                setState(() {});
                              }
                            }
                            if (!_kontrol) return;
                            final n = _normalizeKirp(
                              _zoom.tersine(e.localPosition),
                              alan,
                            );
                            if (n != null) {
                              _gonder(
                                _dokunma.hareket(e.pointer, n.dx, n.dy, _ms),
                              );
                            }
                          },
                          onPointerUp: (e) {
                            if (_kolAcik && _oyunKoluIzni) return;
                            if (_kontrol) {
                              _gonder(_dokunma.birak(e.pointer, _ms));
                            }
                            _zoomBirak(e.pointer);
                          },
                          onPointerCancel: (e) {
                            if (_kolAcik && _oyunKoluIzni) return;
                            if (_kontrol) _gonder(_dokunma.iptal(e.pointer));
                            _zoomBirak(e.pointer);
                          },
                          child: ClipRect(
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: k == null
                                      ? const Center(
                                          child: CircularProgressIndicator(),
                                        )
                                      : Transform(
                                          transform: _zoom.matris,
                                          transformHitTests: false,
                                          child: RawImage(
                                            key: const Key('oturum_kare'),
                                            image: k,
                                            fit: BoxFit.contain,
                                            filterQuality: FilterQuality.medium,
                                          ),
                                        ),
                                ),
                                if (imlec != null)
                                  Positioned(
                                    key: const Key('oturum_imlec'),
                                    left: imlec.dx - 9,
                                    top: imlec.dy - 9,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: 18,
                                        height: 18,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 2,
                                          ),
                                          color: Renk.vurgu.withValues(
                                            alpha: 0.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (_kolAcik && _oyunKoluIzni)
                                  Positioned.fill(
                                    child: OyunKoluKatmani(
                                      key: const Key(
                                        'dokunmatik_oyun_kolu_katmani',
                                      ),
                                      onChanged: _kolDurumuDegisti,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_zoom.olcek > 1)
                        Positioned(
                          top: widget.motor.dokunmatik ? 56 : 8,
                          right: 10,
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            child: CamKatman.yuzen(
                              bulaniksiz: true,
                              dokunmaAnahtari: const Key('oturum_zoom_sifirla'),
                              onTap: () => setState(_zoom.sifirla),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: const Center(
                                child: Text(
                                  '1x',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (_kontrol)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(top: false, child: _dokunmatikCubuk()),
            ),
        ],
      ),
    );
  }

  Offset? _imlecKonumu(Size alan) {
    final k = _gecerliKare, x = _dokunma.imlecX, y = _dokunma.imlecY;
    if (k == null ||
        x == null ||
        y == null ||
        alan.isEmpty ||
        !alan.width.isFinite ||
        !alan.height.isFinite) {
      return null;
    }
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, yy = k.height * olcek;
    if (g <= 0 || yy <= 0) return null;
    return _zoom.uygula(
      Offset((alan.width - g) / 2 + x * g, (alan.height - yy) / 2 + y * yy),
    );
  }

  void _zoomBirak(int id) {
    final onceki = _zoomParmaklar.length;
    _zoomParmaklar.remove(id);
    if (onceki == 2) setState(_zoom.bitir);
  }

  int _sonDugme = 0;

  void _fareDugmeleri(int simdi) {
    final once = _sonDugme;
    _sonDugme = simdi;
    for (final (bit, ad) in [
      (kPrimaryMouseButton, 'sol'),
      (kSecondaryMouseButton, 'sag'),
      (kMiddleMouseButton, 'orta'),
    ]) {
      if ((once & bit) == (simdi & bit)) continue;
      _gonder([Girdi('fare', ad: ad, basili: simdi & bit != 0)]);
    }
  }

  void _tuslariBirak() {
    _basKonus.iptal();
    if (_terminalCtrl) {
      widget.motor.girdi(const Girdi('tus', ad: 'Ctrl', basili: false));
      _terminalCtrl = false;
    }
    for (final hid in _basiliTuslar) {
      widget.motor.girdi(
        Girdi('tus', hid: hid, ad: _tusAdlari[hid] ?? '', basili: false),
      );
    }
    _basiliTuslar.clear();
    _tusAdlari.clear();
    _sonTekrar.clear();
    for (final ad in _basiliFare) {
      widget.motor.girdi(Girdi('fare', ad: ad, basili: false));
    }
    _basiliFare.clear();
    _sonDugme = 0;
    _koluSifirla();
  }

  void _yaziOdakDegisti() {
    if (!_yaziOdak.hasFocus && !_odak.hasFocus) _tuslariBirak();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.inactive) {
      _tuslariBirak();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _arkaPlanda = true;
      _donusSaat?.cancel();
      _tuslariBirak();
      _kareyiSerbestBirak(temizleOnbellek: false, yenile: true);
    } else if (state == AppLifecycleState.resumed) {
      final arkaPlandaydi = _arkaPlanda;
      _arkaPlanda = false;
      if (_asama == _Asama.bitti) return;
      if (_arkaPlandaKoptu) {
        _arkaPlandaKoptu = false;
        _kareyiSerbestBirak(temizleOnbellek: true);
        setState(() {
          _asama = _Asama.baglaniyor;
          _yeniden = null;
          _kontrol = false;
        });
        _baglantiyiBaslat();
        return;
      }
      if (_asama == _Asama.bagli) {
        if (_gecerliKare == null && _sonRgba != null && !_terminalBekliyor) {
          _kareCoz(_sonRgba!, _sonGenislik, _sonYukseklik);
        }
        widget.motor.kareCizildi();
        if (_yeniden != null) {
          widget.motor.izleyiciYenidenBaglan();
        } else {
          widget.motor.izleyiciCanlandir();
        }
        if (arkaPlandaydi && _gecerliKare == null && _sonRgba == null) {
          _donusSaat?.cancel();
          _donusSaat = Timer(const Duration(milliseconds: 1500), () {
            if (!mounted ||
                _arkaPlanda ||
                _asama != _Asama.bagli ||
                _gecerliKare != null) {
              return;
            }
            widget.motor.kareCizildi();
            widget.motor.izleyiciYenidenBaglan();
          });
        }
      }
    }
  }

  Widget _klavyeOdak(Widget child) => Focus(
    focusNode: _odak,
    autofocus: true,
    onKeyEvent: _klavye,
    onFocusChange: (odakli) {
      if (!odakli && !_yaziOdak.hasFocus) _tuslariBirak();
    },
    child: child,
  );

  KeyEventResult _klavye(FocusNode _, KeyEvent e) {
    if (!_kontrol || _yeniden != null) return KeyEventResult.ignored;
    final hid = e.physicalKey.usbHidUsage;
    final ad = tusAdi(e.logicalKey) ?? '';

    if (hid == 0 && ad.isEmpty) return KeyEventResult.ignored;

    if (ad == 'Space' && _konusmaModu) {
      if (e is KeyRepeatEvent) return KeyEventResult.handled;
      if (e is KeyDownEvent) {
        _basKonus.spaceBas(aninda: true);
      } else if (e is KeyUpEvent) {
        _basKonus.spaceBirak();
      }
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) {
      if (!_basiliTuslar.contains(hid)) return KeyEventResult.handled;
      final once = _sonTekrar[hid];
      if (once != null &&
          e.timeStamp - once < const Duration(milliseconds: 34)) {
        return KeyEventResult.handled;
      }
    }
    final basili = e is KeyDownEvent || e is KeyRepeatEvent;
    if (basili) {
      _basiliTuslar.add(hid);
      _tusAdlari[hid] = ad;
      if (e is KeyRepeatEvent) _sonTekrar[hid] = e.timeStamp;
    } else {
      _basiliTuslar.remove(hid);
      _tusAdlari.remove(hid);
      _sonTekrar.remove(hid);
    }
    _yaziSifirla();
    widget.motor.girdi(Girdi('tus', hid: hid, ad: ad, basili: basili));
    // Fiziksel tuşu TextField tüketmez; IME metni controller üzerinden gider.
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if ((_terminal || _terminalBekliyor) && _asama == _Asama.bagli) {
      final sayfa = TerminalModu(
        terminaller: _terminaller,
        secilenTerminal: _secilenTerminal,
        terminalSec: _kontrol && _yeniden == null && !_terminalBekliyor
            ? _terminalSec
            : null,
        alanOlculdu: _terminalBekliyor ? _terminalOlculdu : null,
        kare: _terminalBekliyor ? null : _gecerliKare,
        ctrl: _terminalCtrl,
        klavyeAcik: _klavyeAcik,
        kapat: _terminalKapat,
        ctrlDegistir: _terminalCtrlDegistir,
        kopyayiKes: () => _terminalCtrlKisayol('c'),
        ctrlP: () => _terminalCtrlKisayol('p'),
        yapistir: _terminalYapistir,
        gorselGonder: _gonderebilir ? _gorselSec : null,
        gorselYapistir: _gonderebilir ? _terminalGorselYapistir : null,
        basKonus: (basili) {
          if (!_kontrol || _yeniden != null) return;
          _yaziSifirla();
          _basKonus.dugme(basili);
        },
        tus: _ozelTus,
        konum: _konum,
        fare: _fareDugmeleri,
        kaydir: (e) => _gonder([
          Girdi(
            'kaydir',
            dx: e.scrollDelta.dx.sign.toInt(),
            dy: e.scrollDelta.dy.sign.toInt(),
          ),
        ]),
        klavye: () {
          setState(() => _klavyeAcik = !_klavyeAcik);
          if (_klavyeAcik) {
            _yaziOdak.requestFocus();
            SystemChannels.textInput.invokeMethod<void>('TextInput.show');
          } else {
            _yaziOdak.unfocus();
            _odak.requestFocus();
            SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
          }
        },
        yaziAlani: SizedBox(
          width: 1,
          height: 1,
          child: Opacity(
            opacity: 0,
            child: TextField(
              key: const Key('terminal_yazi'),
              focusNode: _yaziOdak,
              controller: _yazi,
              autocorrect: true,
              enableSuggestions: true,
              onSubmitted: (_) {
                _ozelTus('Enter');
                _yaziOdak.requestFocus();
              },
            ),
          ),
        ),
      );
      if (_terminalBekliyor) {
        return IgnorePointer(child: ExcludeFocus(child: sayfa));
      }
      return _klavyeOdak(sayfa);
    }
    // Dar ekranda (telefon dikey veya dar Windows penceresi) çip ve düğme yalnız simge;
    // çok dar Windows pencerelerinde ikincil eylemler taşma menüsüne toplanır ki pencere düğmeleri kesilmesin.
    final genislik = MediaQuery.sizeOf(context).width;
    final pencere = PencereKontrol.etkin;
    final dar = genislik < (pencere ? 1100 : 520);
    final cokDar = genislik < (pencere ? 760 : 480);
    final kontrolGoster = genislik >= (pencere ? 400 : 340);
    final izinMetni = _kontrol ? 'Kontrol açık' : 'Yalnız izleme';
    final izinSimge = Icon(_kontrol ? Icons.mouse : Icons.visibility, size: 16);
    return Scaffold(
      extendBodyBehindAppBar: widget.motor.dokunmatik && _asama == _Asama.bagli,
      appBar: GloryCamAppBar(
        yuzen: _asama == _Asama.bagli,
        toolbarHeight: widget.motor.dokunmatik ? 48 : null,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _karsiAd.isEmpty ? 'Uzak ekran' : _karsiAd,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_asama == _Asama.bagli && _p2 && (!cokDar || genislik >= 480))
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: CamKatman.yuzen(
                    bulaniksiz: true,
                    key: const Key('oturum_p2'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: const Text(
                      '🎮 P2',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          if (_asama == _Asama.bagli && cokDar)
            PopupMenuButton<String>(
              key: const Key('oturum_daha_fazla'),
              tooltip: 'Diğer işlemler',
              icon: const Icon(Icons.more_vert),
              onSelected: (secim) {
                switch (secim) {
                  case 'terminal':
                    _terminalIste();
                  case 'yenile':
                    _goruntuyuYenile();
                  case 'dosya':
                    _dosyaGonder();
                  case 'gorsel':
                    _gorselSec();
                  case 'baglan':
                    widget.motor.izleyiciYenidenBaglan();
                }
              },
              itemBuilder: (_) => [
                if (pencere)
                  PopupMenuItem(
                    value: 'terminal',
                    enabled:
                        _kontrol &&
                        _yeniden == null &&
                        !_terminalBekliyor &&
                        !_terminalListeBekliyor,
                    child: const Text('Terminal / Pencere'),
                  ),
                if (_yeniden == null && !(widget.motor.dokunmatik && _kontrol))
                  const PopupMenuItem(
                    value: 'yenile',
                    child: Text('Görüntüyü yenile'),
                  ),
                if (_yeniden != null)
                  const PopupMenuItem(
                    value: 'baglan',
                    child: Text('Yeniden bağlan'),
                  ),
                if (!widget.motor.dokunmatik)
                  PopupMenuItem(
                    value: 'dosya',
                    enabled: _dosyaIzni && _aktarim == null,
                    child: const Text('Dosya gönder'),
                  ),
                PopupMenuItem(
                  value: 'gorsel',
                  enabled: _gonderebilir,
                  child: const Text('Görsel gönder'),
                ),
              ],
            ),
          if (_asama == _Asama.bagli &&
              !cokDar &&
              (widget.motor.dokunmatik || !dar))
            IconButton(
              key: const Key('oturum_gorsel_gonder'),
              tooltip: 'Görsel gönder',
              onPressed: _gonderebilir ? _gorselSec : null,
              icon: const Icon(Icons.add_photo_alternate_outlined),
            ),
          if (_asama == _Asama.bagli && (!cokDar || !pencere))
            IconButton(
              key: const Key('oturum_terminal'),
              tooltip: _terminalBekliyor || _terminalListeBekliyor
                  ? 'Pencere açılıyor…'
                  : 'Terminal / Pencere',
              onPressed:
                  _kontrol &&
                      _yeniden == null &&
                      !_terminalBekliyor &&
                      !_terminalListeBekliyor
                  ? _terminalIste
                  : null,
              icon: const Icon(Icons.terminal),
            ),
          if (_asama == _Asama.bagli &&
              !cokDar &&
              _yeniden == null &&
              !(widget.motor.dokunmatik && _kontrol))
            IconButton(
              key: const Key('oturum_goruntu_yenile'),
              tooltip: 'Görüntüyü yenile',
              onPressed: _goruntuyuYenile,
              icon: const Icon(Icons.sync_rounded),
            ),
          if (_asama == _Asama.bagli && !cokDar && _yeniden != null) ...[
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (dar || genislik < 960) ? 72 : 220,
                  ),
                  child: Text(
                    _yeniden!,
                    key: const Key('oturum_yeniden'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Renk.tehlike),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('oturum_simdi_baglan'),
              tooltip: 'Yeniden bağlan',
              onPressed: widget.motor.izleyiciYenidenBaglan,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
          ] else if (_asama == _Asama.bagli && !cokDar && _rtt >= 0)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tooltip(
                message: _aktarmali
                    ? 'Doğrudan bağlantı kurulamadı; görüntü aktarma sunucusu üzerinden geliyor'
                    : 'Ekran yakalamadan sende görünene kadar geçen süre',
                child: Text(
                  '${_gecikme > 0 ? _gecikme : _rtt} ms · $_fps fps${_aktarmali ? ' · aktarmalı' : ''}',
                  key: const Key('oturum_istatistik'),
                  style: TextStyle(
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: _gecikme > 0
                        ? (_gecikme < 100
                              ? Renk.basari
                              : (_gecikme < 250 ? Renk.soluk : Renk.tehlike))
                        : (_rtt < 80
                              ? Renk.basari
                              : (_rtt < 200 ? Renk.soluk : Renk.tehlike)),
                  ),
                ),
              ),
            ),
          if (_asama == _Asama.bagli && !cokDar && !widget.motor.dokunmatik)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tooltip(
                message: _dosyaIzni
                    ? (_aktarim == null
                          ? 'Karşı tarafa dosya gönder'
                          : 'Bir dosya gönderiliyor')
                    : 'Karşı taraf dosya almaya izin vermedi',
                child: dar
                    ? IconButton(
                        key: const Key('oturum_dosya_gonder'),
                        onPressed: _dosyaIzni && _aktarim == null
                            ? _dosyaGonder
                            : null,
                        icon: const Icon(Icons.upload_file_rounded),
                      )
                    : OutlinedButton.icon(
                        key: const Key('oturum_dosya_gonder'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _dosyaIzni && _aktarim == null
                            ? _dosyaGonder
                            : null,
                        icon: const Icon(Icons.upload_file_rounded, size: 18),
                        label: const Text('Dosya gönder'),
                      ),
              ),
            ),
          if (_asama == _Asama.bagli && kontrolGoster)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: (dar || genislik < 960)
                  ? Tooltip(
                      message: izinMetni,
                      child: CamKatman.yuzen(
                        bulaniksiz: true,
                        key: const Key('oturum_kontrol'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: izinSimge,
                      ),
                    )
                  : CamKatman.yuzen(
                      bulaniksiz: true,
                      key: const Key('oturum_kontrol'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          izinSimge,
                          const SizedBox(width: 6),
                          Text(izinMetni, style: const TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
            ),
          if (_asama != _Asama.bitti)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: dar
                  ? IconButton(
                      key: const Key('oturum_kes'),
                      tooltip: 'Bağlantıyı kes',
                      style: IconButton.styleFrom(
                        backgroundColor: Renk.tehlike.withValues(alpha: 0.14),
                        foregroundColor: Renk.tehlike,
                        side: BorderSide(
                          color: Renk.tehlike.withValues(alpha: 0.55),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.link_off, size: 18),
                    )
                  : OutlinedButton.icon(
                      key: const Key('oturum_kes'),
                      // Yıkıcı eylem: cam zemin + kırmızı metin/ikon (Apple HIG).
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Renk.tehlike.withValues(alpha: 0.14),
                        foregroundColor: Renk.tehlike,
                        side: BorderSide(
                          color: Renk.tehlike.withValues(alpha: 0.55),
                        ),
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.link_off, size: 18),
                      label: const Text('Kes'),
                    ),
            ),
        ],
      ),
      body: _govde(),
      bottomNavigationBar: _asama == _Asama.bagli && _aktarim != null
          ? _dosyaCubugu(_aktarim!)
          : null,
    );
  }

  Widget _govde() {
    final cam = GloryCamTemasi.of(context);
    switch (_asama) {
      case _Asama.baglaniyor:
        return const GloryZemin(
          child: _Bilgi(
            anahtar: Key('oturum_baglaniyor'),
            yukleniyor: true,
            metin: 'Bağlanılıyor…',
          ),
        );
      case _Asama.onayBekleniyor:
        return GloryZemin(
          child: _Bilgi(
            anahtar: const Key('oturum_onay'),
            yukleniyor: true,
            metin:
                '$_karsiAd onayı bekleniyor…\nKarşı tarafın ekranında “Kabul et”e basması gerekiyor.',
          ),
        );
      case _Asama.bitti:
        final tekrar = !_kaliciHataMi(_mesaj);
        return GloryZemin(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: CamKatman.arka(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_off, size: 40, color: cam.ikincilMetin),
                    const SizedBox(height: 12),
                    Text(
                      _mesaj,
                      key: const Key('oturum_mesaj'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        if (tekrar)
                          FilledButton.icon(
                            key: const Key('oturum_tekrar_baglan'),
                            onPressed: _tekrarBaglan,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Yeniden bağlan'),
                          ),
                        if (tekrar)
                          OutlinedButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Geri dön'),
                          )
                        else
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Geri dön'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      case _Asama.bagli:
        final k = _gecerliKare;
        if (widget.motor.dokunmatik) return _dokunmatikEkran(k);
        return Container(
          color: Colors.black,
          child: LayoutBuilder(
            builder: (context, c) {
              final alan = Size(c.maxWidth, c.maxHeight);
              return _klavyeOdak(
                MouseRegion(
                  cursor: _kontrol
                      ? SystemMouseCursors.precise
                      : SystemMouseCursors.basic,
                  child: Listener(
                    key: const Key('oturum_ekran'),
                    onPointerHover: (e) => _konum(e.localPosition, alan),
                    onPointerMove: (e) {
                      if (!_kontrol) return;
                      _fareDugmeleri(e.buttons);
                      _konum(e.localPosition, alan);
                    },
                    onPointerDown: (e) {
                      _odak.requestFocus();
                      if (!_kontrol) return;
                      _konum(e.localPosition, alan);
                      _fareDugmeleri(e.buttons);
                    },
                    onPointerUp: (e) {
                      if (!_kontrol) return;
                      _fareDugmeleri(e.buttons);
                    },
                    onPointerCancel: (_) => _fareDugmeleri(0),
                    onPointerSignal: (e) {
                      if (!_kontrol || e is! PointerScrollEvent) return;
                      final dy = e.scrollDelta.dy.sign.toInt(),
                          dx = e.scrollDelta.dx.sign.toInt();
                      if (dx != 0 || dy != 0) {
                        widget.motor.girdi(Girdi('kaydir', dx: dx, dy: dy));
                      }
                    },
                    child: SizedBox.expand(
                      child: k == null
                          ? const Center(child: CircularProgressIndicator())
                          : RawImage(
                              key: const Key('oturum_kare'),
                              image: k,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                            ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
    }
  }
}

class _Aktarim {
  final String ad;
  final int gonderilen;
  final int toplam;
  const _Aktarim(this.ad, {this.gonderilen = 0, this.toplam = 0});
}

class _Bilgi extends StatelessWidget {
  final Key anahtar;
  final bool yukleniyor;
  final String metin;
  const _Bilgi({
    required this.anahtar,
    required this.yukleniyor,
    required this.metin,
  });

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    return Center(
      key: anahtar,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: CamKatman.arka(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (yukleniyor) const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                metin,
                textAlign: TextAlign.center,
                style: TextStyle(color: cam.ikincilMetin),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PencereSecimDiyalogu extends StatefulWidget {
  final List<Map<String, dynamic>> terminaller;
  final List<Map<String, dynamic>> pencereler;

  const _PencereSecimDiyalogu({
    required this.terminaller,
    required this.pencereler,
  });

  @override
  State<_PencereSecimDiyalogu> createState() => _PencereSecimDiyaloguState();
}

class _PencereSecimDiyaloguState extends State<_PencereSecimDiyalogu> {
  late bool _tumPencereler;

  @override
  void initState() {
    super.initState();
    _tumPencereler = widget.terminaller.isEmpty;
  }

  IconData _uygulamaSimgesi(Map<String, dynamic> oge) {
    final uyg = (oge['uygulama'] as String? ?? '').toLowerCase();
    final tur = oge['tur'] as String? ?? '';
    if (tur == 'terminal' ||
        uyg.contains('terminal') ||
        uyg.contains('istemi') ||
        uyg.contains('cmd')) {
      return Icons.terminal;
    }
    if (uyg == 'powershell' ||
        uyg.contains('code') ||
        uyg.contains('cursor') ||
        uyg.contains('visual studio')) {
      return Icons.code;
    }
    if (uyg.contains('chrome') ||
        uyg.contains('edge') ||
        uyg.contains('firefox') ||
        uyg.contains('brave') ||
        uyg.contains('opera')) {
      return Icons.language;
    }
    if (uyg.contains('not defteri') || uyg.contains('notepad')) {
      return Icons.edit_note;
    }
    if (uyg.contains('gezgini') || uyg.contains('explorer')) {
      return Icons.folder_open;
    }
    if (uyg.contains('spotify')) {
      return Icons.music_note;
    }
    if (uyg.contains('discord') ||
        uyg.contains('telegram') ||
        uyg.contains('slack')) {
      return Icons.chat;
    }
    return Icons.window_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final sadecePencereler = widget.terminaller.isEmpty;
    final gosterilenler = _tumPencereler
        ? widget.pencereler
        : widget.terminaller;

    return CamKatman.arka(
      yaricap: 24,
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        sadecePencereler
                            ? 'Pencere seç'
                            : (_tumPencereler
                                  ? 'Açık pencereler'
                                  : 'Terminal seç'),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (!sadecePencereler && widget.pencereler.isNotEmpty)
                      TextButton.icon(
                        key: const Key('pencere_gecis_dugmesi'),
                        onPressed: () {
                          setState(() {
                            _tumPencereler = !_tumPencereler;
                          });
                        },
                        icon: Icon(
                          _tumPencereler ? Icons.terminal : Icons.window,
                          size: 18,
                        ),
                        label: Text(
                          _tumPencereler
                              ? 'Terminaller (${widget.terminaller.length})'
                              : 'Diğer pencereler (${widget.pencereler.length})',
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.terminal),
                title: const Text('Yeni terminal aç'),
                onTap: () => Navigator.pop(context, _yeniTerminal),
              ),
              const Divider(height: 1),
              Expanded(
                child: gosterilenler.isEmpty
                    ? Center(
                        child: Text(
                          _tumPencereler
                              ? 'Açık pencere bulunamadı.'
                              : 'Açık terminal bulunamadı.',
                          style: TextStyle(
                            color: GloryCamTemasi.of(context).ikincilMetin,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: gosterilenler.length,
                        itemBuilder: (context, i) {
                          final oge = gosterilenler[i];
                          return ListTile(
                            leading: Icon(_uygulamaSimgesi(oge)),
                            title: Text(
                              oge['baslik'] as String? ?? 'Pencere',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              oge['uygulama'] as String? ?? 'Uygulama',
                            ),
                            onTap: () => Navigator.pop(context, oge),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
