import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../dokunma.dart';
import '../yakinlastirma.dart';
import '../bilesenler/oyun_kolu_katmani.dart';
import '../klavye.dart';
import '../motor.dart';
import '../oyun_kolu.dart';
import '../tema.dart';
import '../terminal_girdi.dart';
import 'terminal_modu.dart';

/// Uzak ekran oturumu: bağlanır, onayı bekler, kareleri çizer, girdiyi gönderir.
class OturumSayfasi extends StatefulWidget {
  final Motor motor;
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
  bool _terminalCtrl = false;
  bool _terminalIlkKare = false;
  int _kareNesli = 0;
  Timer? _terminalSaat;
  static bool _terminalIpucuGosterildi = false;
  bool _terminalBaslangiciIstendi = false;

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
      if (liste.isEmpty) {
        _terminalBilgi(
          'Açık pencere bulunamadı. Bilgisayarda bir uygulama aç.',
        );
        return;
      }
      final terminaller = liste.where(_isTerminal).toList();
      final pencereler = liste.where((t) => !_isTerminal(t)).toList();

      final Map<String, dynamic>? secilen;
      if (terminaller.length == 1 && pencereler.isEmpty) {
        secilen = terminaller.single;
      } else if (terminaller.isEmpty && pencereler.length == 1) {
        secilen = pencereler.single;
      } else {
        secilen = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          isScrollControlled: true,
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
      final boyut = MediaQuery.sizeOf(context);
      final en = boyut.width;
      final boy = boyut.height;
      _tuslariBirak();
      setState(() => _terminalBekliyor = true);
      widget.motor.girdi(
        Girdi(
          'terminal_ac',
          metin: '${secilen['id']}',
          dx: en.round(),
          dy: boy.round(),
        ),
      );
      _terminalZamanAsimi();
    } catch (_) {
      if (mounted) _terminalBilgi('Pencereler listelenemedi. Yeniden dene.');
    }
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
      if (widget.motor.dokunmatik) {
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
      _odak.requestFocus();
      if (!_terminalIpucuGosterildi) {
        _terminalIpucuGosterildi = true;
        _terminalBilgi(
          'Klavye mikrofonuyla yaz veya Bas-konuş düğmesini basılı tut.',
        );
      }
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

  void _kareyiTemizle() {
    _kareNesli++;
    final eski = _kare;
    _kare = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => eski?.dispose());
  }

  void _terminalCtrlDegistir() {
    setState(() => _terminalCtrl = !_terminalCtrl);
    widget.motor.girdi(Girdi('tus', ad: 'Ctrl', basili: _terminalCtrl));
  }

  void _terminalKes() {
    if (!_terminalCtrl) {
      widget.motor.girdi(const Girdi('tus', ad: 'Ctrl', basili: true));
    }
    _ozelTus('c');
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

  bool _dosyaIzni = false;
  _Aktarim? _aktarim;
  bool _p2 = false;
  int _rtt = -1, _fps = 0, _gecikme = 0;
  // Veri relay üzerinden mi geçiyor (doğrudan yol kurulamadı)?
  bool _aktarmali = false;
  // Bağlantı koptu, kendiliğinden yeniden bağlanılıyor: gösterilecek metin.
  String? _yeniden;
  UzakGoruntu? _kare;
  ui.Image? _cursor;
  Offset _cursorPosition = Offset.zero, _hotspot = Offset.zero;
  bool _cursorVisible = false;
  int _cursorNesli = 0, _sonGirdiMs = 0, _gecikmeToplam = 0, _gecikmeAdet = 0;

  UzakGoruntu _goruntu(int gen, int yuk, Map<Offset, ui.Image> tiles) =>
      UzakGoruntu(
        gen,
        yuk,
        tiles,
        cursor: _cursor,
        cursorPosition: _cursorPosition,
        hotspot: _hotspot,
        cursorVisible: _cursorVisible,
      );

  void _cizimBitti(int girdiMs) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (girdiMs > _sonGirdiMs && girdiMs > 0) {
        final sure = DateTime.now().millisecondsSinceEpoch - girdiMs;
        if (sure >= 0 && sure < 60000) {
          _sonGirdiMs = girdiMs;
          _gecikmeToplam += sure;
          _gecikmeAdet++;
          BaglantiOlcumu.ortalamaMs.value = (_gecikmeToplam / _gecikmeAdet)
              .round();
        }
      }
      widget.motor.kareCizildi();
    });
  }

  Future<ui.Image> _decode(DosemePaket p) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      p.rgba,
      p.gen,
      p.yuk,
      ui.PixelFormat.rgba8888,
      c.complete,
    );
    return c.future;
  }

  Future<void> _parcalar(IzleyiciOlay o) async {
    final nesil = _kareNesli;
    final decoded = <Offset, ui.Image>{};
    try {
      final tiles = DosemePaket.oku(o.rgba);
      if (o.genislik <= 0 ||
          o.yukseklik <= 0 ||
          tiles.any(
            (p) => p.x + p.gen > o.genislik || p.y + p.yuk > o.yukseklik,
          )) {
        throw const FormatException('Parca ekran disinda');
      }
      await Future.wait(
        tiles.map((p) async {
          decoded[Offset(p.x.toDouble(), p.y.toDouble())] = await _decode(p);
        }),
      );
      if (!mounted || nesil != _kareNesli) {
        for (final image in decoded.values) {
          image.dispose();
        }
        if (mounted) widget.motor.kareCizildi();
        return;
      }
      final old = _kare;
      final reset =
          o.ek['tam'] == true ||
          old?.width != o.genislik ||
          old?.height != o.yukseklik;
      final merged = <Offset, ui.Image>{
        if (!reset && old != null) ...old.tiles,
        ...decoded,
      };
      final retained = merged.values.toSet();
      final retired =
          old?.tiles.values.where((i) => !retained.contains(i)).toList() ??
          <ui.Image>[];
      setState(() => _kare = _goruntu(o.genislik, o.yukseklik, merged));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final i in retired) {
          i.dispose();
        }
      });
      _cizimBitti((o.ek['girdi_ms'] as num?)?.toInt() ?? 0);
    } catch (_) {
      for (final image in decoded.values) {
        image.dispose();
      }
      if (mounted) widget.motor.kareCizildi();
    }
  }

  Future<void> _imlec(IzleyiciOlay o) async {
    final ek = o.ek;
    setState(() {
      _cursorPosition = Offset(
        (ek['x'] as num?)?.toDouble() ?? 0,
        (ek['y'] as num?)?.toDouble() ?? 0,
      );
      // Position-only messages omit shape metadata: retain the previous hotspot.
      if (o.rgba.isNotEmpty) {
        _hotspot = Offset(
          (ek['sicak_x'] as num?)?.toDouble() ?? 0,
          (ek['sicak_y'] as num?)?.toDouble() ?? 0,
        );
      }
      _cursorVisible = ek['gorunur'] == true;
      final k = _kare;
      if (k != null) _kare = _goruntu(k.width, k.height, k.tiles);
    });
    if (o.rgba.isEmpty ||
        o.genislik <= 0 ||
        o.yukseklik <= 0 ||
        o.rgba.length != o.genislik * o.yukseklik * 4) {
      return;
    }
    final seq = ++_cursorNesli;
    final image = await _decode(
      DosemePaket(0, 0, o.genislik, o.yukseklik, o.rgba),
    );
    if (!mounted || seq != _cursorNesli) {
      image.dispose();
      return;
    }
    final old = _cursor;
    setState(() {
      _cursor = image;
      final k = _kare;
      if (k != null) _kare = _goruntu(k.width, k.height, k.tiles);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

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
  late final _basKonus = BasKonusGirdisi(_gonder);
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
    BaglantiOlcumu.ortalamaMs.value = null;
    WidgetsBinding.instance.addObserver(this);
    _yaziOdak.addListener(_yaziOdakDegisti);
    _yazi.addListener(_imeDegisti);
    _kolKanal.setMethodCallHandler(_androidKol);
    if (widget.motor.dokunmatik) {
      // Pencere seçerken alınan ölçü, telefonun kullandığı yönü korumalı.
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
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
    if (!_oyunKoluIzni || durum == _sonKol) return;
    _bekleyenKol = durum;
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

  void _bitir(String m) {
    if (!mounted) return;
    _tuslariBirak();
    _terminalKapat();
    _kontrol = false;
    setState(() {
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
        setState(() {
          _yeniden = null;
          _asama = _Asama.bagli;
          _kontrol = o.kontrol;
          _dosyaIzni = o.dosya;
          _oyunKoluIzni = o.oyunKolu;
        });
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
                const SnackBar(content: Text('İki parmakla yakınlaştır.')),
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
      case 'imlec':
        unawaited(_imlec(o));
      case 'parcalar':
        if (_terminalIlkKare && o.genislik > o.yukseklik) {
          widget.motor.kareCizildi();
          break;
        }
        _terminalIlkKare = false;
        unawaited(_parcalar(o));
      case 'kare':
        // Desktop frames already in flight must not flash inside terminal mode.
        if (_terminalIlkKare && o.genislik > o.yukseklik) {
          widget.motor.kareCizildi();
          break;
        }
        _terminalIlkKare = false;
        final nesil = _kareNesli;
        ui.decodeImageFromPixels(
          o.rgba,
          o.genislik,
          o.yukseklik,
          ui.PixelFormat.rgba8888,
          (img) {
            if (!mounted || nesil != _kareNesli) {
              img.dispose();
              if (mounted) widget.motor.kareCizildi();
              return;
            }
            final eski = _kare;
            setState(
              () => _kare = _goruntu(img.width, img.height, {Offset.zero: img}),
            );
            // Eski görüntü bu karede hâlâ çizim katmanında olabilir: kare çizildikten sonra bırak.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              eski?.dispose();
              widget.motor.kareCizildi();
            });
          },
        );
      case 'istatistik':
        setState(() {
          _rtt = o.rttMs;
          _fps = o.fps;
          _gecikme = o.gecikmeMs;
          _aktarmali = o.metin == 'relay';
          _yeniden = null;
        });
      case 'yeniden':
        _terminalKapat();
        _tuslariBirak();
        setState(() => _yeniden = o.metin);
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
    if (yol == null || !mounted) return;
    setState(() => _aktarim = _Aktarim(dosyaAdi(yol)));
    await widget.motor.dosyaGonder(yol);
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
    setState(() => _aktarim = null);
    final basarili = o.metin.isEmpty;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('oturum_dosya_sonuc'),
          content: Text(
            basarili
                ? '${o.ad} gönderildi.'
                : '${o.ad} gönderilemedi: ${o.metin}',
          ),
          backgroundColor: basarili ? null : Renk.tehlike,
          duration: Duration(seconds: basarili ? 3 : 6),
        ),
      );
  }

  Widget _dosyaCubugu(_Aktarim a) {
    final oran = a.toplam > 0
        ? (a.gonderilen / a.toplam).clamp(0.0, 1.0)
        : null;
    final metin = oran == null
        ? '${a.ad} hazırlanıyor…'
        : '${a.ad} — %${(oran * 100).floor()} (${boyutMetni(a.gonderilen)} / ${boyutMetni(a.toplam)})';
    return Material(
      color: Renk.yuzey,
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
                  const Icon(
                    Icons.upload_file_rounded,
                    size: 18,
                    color: Renk.soluk,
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
    _kareNesli++;
    _cursorNesli++;
    final cursor = _cursor;
    _cursor = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => cursor?.dispose());
    final son = _kare;
    _kare = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => son?.dispose());
    _odak.dispose();
    super.dispose();
  }

  // --- girdi ---

  Offset? _normalize(Offset yerel, Size alan) {
    final k = _kare;
    if (k == null) return null;
    // Görüntü alanın ortasına en-boy oranı korunarak yerleşir (BoxFit.contain).
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, y = k.height * olcek;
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
    final k = _kare;
    if (k == null) return null;
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, y = k.height * olcek;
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

  Widget _dokunmatikCubuk() {
    final dar = MediaQuery.sizeOf(context).width < 520;
    Widget t(String etiket, String ad, {IconData? simge}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: OutlinedButton(
        key: Key('ozel_$ad'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: () => _ozelTus(ad),
        child: simge != null ? Icon(simge, size: 18) : Text(etiket),
      ),
    );
    return Container(
      color: Renk.yuzey,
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

  Widget _dokunmatikEkran(UzakGoruntu? k) {
    return _klavyeOdak(
      Stack(
        children: [
          Positioned.fill(
            child: Container(
              color: Colors.black,
              child: LayoutBuilder(
                builder: (context, c) {
                  final alan = Size(c.maxWidth, c.maxHeight);
                  final goruntuOlcek = k == null
                      ? 1.0
                      : (alan.width / k.width).clamp(
                          0.0,
                          alan.height / k.height,
                        );
                  final goruntu = k == null
                      ? (Offset.zero & alan)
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
                            if (_kolAcik) return;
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
                            if (_kolAcik) return;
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
                            if (_kolAcik) return;
                            if (_kontrol) {
                              _gonder(_dokunma.birak(e.pointer, _ms));
                            }
                            _zoomBirak(e.pointer);
                          },
                          onPointerCancel: (e) {
                            if (_kolAcik) return;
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
                                          child: k.widget(
                                            key: const Key('oturum_kare'),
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
                                if (_kolAcik)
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
                          top: widget.motor.dokunmatik ? 52 : 8,
                          right: 8,
                          child: FilledButton(
                            key: const Key('oturum_zoom_sifirla'),
                            onPressed: () => setState(_zoom.sifirla),
                            child: const Text('1x'),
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
              child: SafeArea(
                top: false,
                child: Container(
                  color: Renk.zemin.withValues(alpha: 0.85),
                  child: _dokunmatikCubuk(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Offset? _imlecKonumu(Size alan) {
    final k = _kare, x = _dokunma.imlecX, y = _dokunma.imlecY;
    if (k == null || x == null || y == null) return null;
    final olcek = (alan.width / k.width).clamp(0.0, alan.height / k.height);
    final g = k.width * olcek, yy = k.height * olcek;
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
  }

  void _yaziOdakDegisti() {
    if (!_yaziOdak.hasFocus && !_odak.hasFocus) _tuslariBirak();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _tuslariBirak();
    } else if (state == AppLifecycleState.resumed) {
      widget.motor.kareCizildi();
      if (_yeniden != null) {
        widget.motor.izleyiciYenidenBaglan();
      } else {
        widget.motor.izleyiciCanlandir();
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
    if (_terminal && _asama == _Asama.bagli) {
      return _klavyeOdak(
        TerminalModu(
          goruntu: _kare,
          ctrl: _terminalCtrl,
          klavyeAcik: _klavyeAcik,
          konusmaModu: _konusmaModu,
          konusmaModuDegistir: _konusmaModuDegistir,
          kapat: _terminalKapat,
          ctrlDegistir: _terminalCtrlDegistir,
          kopyayiKes: _terminalKes,
          yapistir: _terminalYapistir,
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
        ),
      );
    }
    // Dar ekranda (telefon dikey) çip ve düğme yalnız simge: başlık sığsın.
    final dar = MediaQuery.sizeOf(context).width < 520;
    final izinMetni = _kontrol ? 'Kontrol açık' : 'Yalnız izleme';
    final izinSimge = Icon(_kontrol ? Icons.mouse : Icons.visibility, size: 16);
    return Scaffold(
      extendBodyBehindAppBar: widget.motor.dokunmatik && _asama == _Asama.bagli,
      appBar: AppBar(
        backgroundColor: widget.motor.dokunmatik && _asama == _Asama.bagli
            ? Colors.black.withValues(alpha: 0.6)
            : null,
        toolbarHeight: widget.motor.dokunmatik ? 40 : null,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _karsiAd.isEmpty ? 'Uzak ekran' : _karsiAd,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_asama == _Asama.bagli && _p2)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Chip(key: Key('oturum_p2'), label: Text('🎮 P2')),
              ),
          ],
        ),
        actions: [
          if (_asama == _Asama.bagli)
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
          if (_asama == _Asama.bagli && _yeniden != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Center(
                child: Text(
                  _yeniden!,
                  key: const Key('oturum_yeniden'),
                  style: const TextStyle(fontSize: 12, color: Renk.tehlike),
                ),
              ),
            )
          else if (_asama == _Asama.bagli && _rtt >= 0)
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
          if (_asama == _Asama.bagli && !widget.motor.dokunmatik)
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
                          minimumSize: const Size(0, 38),
                        ),
                        onPressed: _dosyaIzni && _aktarim == null
                            ? _dosyaGonder
                            : null,
                        icon: const Icon(Icons.upload_file_rounded, size: 18),
                        label: const Text('Dosya gönder'),
                      ),
              ),
            ),
          if (_asama == _Asama.bagli)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: dar
                  ? Tooltip(
                      message: izinMetni,
                      child: Chip(
                        key: const Key('oturum_kontrol'),
                        label: izinSimge,
                      ),
                    )
                  : Chip(
                      key: const Key('oturum_kontrol'),
                      avatar: izinSimge,
                      label: Text(izinMetni),
                    ),
            ),
          if (_asama != _Asama.bitti)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: dar
                  ? IconButton.filled(
                      key: const Key('oturum_kes'),
                      tooltip: 'Bağlantıyı kes',
                      style: IconButton.styleFrom(
                        backgroundColor: Renk.tehlike,
                      ),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.link_off, size: 18),
                    )
                  : FilledButton.icon(
                      key: const Key('oturum_kes'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Renk.tehlike,
                        minimumSize: const Size(0, 38),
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
    switch (_asama) {
      case _Asama.baglaniyor:
        return const _Bilgi(
          anahtar: Key('oturum_baglaniyor'),
          yukleniyor: true,
          metin: 'Bağlanılıyor…',
        );
      case _Asama.onayBekleniyor:
        return _Bilgi(
          anahtar: const Key('oturum_onay'),
          yukleniyor: true,
          metin:
              '$_karsiAd onayı bekleniyor…\nKarşı tarafın ekranında “Kabul et”e basması gerekiyor.',
        );
      case _Asama.bitti:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.link_off, size: 40, color: Renk.soluk),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _mesaj,
                  key: const Key('oturum_mesaj'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Geri dön'),
              ),
            ],
          ),
        );
      case _Asama.bagli:
        final k = _kare;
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
                          : k.widget(key: const Key('oturum_kare')),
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
  Widget build(BuildContext context) => Center(
    key: anahtar,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (yukleniyor) const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(
          metin,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Renk.soluk),
        ),
      ],
    ),
  );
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

    return SafeArea(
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
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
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
            const Divider(height: 1),
            Expanded(
              child: gosterilenler.isEmpty
                  ? Center(
                      child: Text(
                        _tumPencereler
                            ? 'Açık pencere bulunamadı.'
                            : 'Açık terminal bulunamadı.',
                        style: const TextStyle(color: Colors.grey),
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
    );
  }
}
