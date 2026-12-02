import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../motor.dart';
import '../src/rust/api/google.dart' as rust;
import 'hesap_servisi.dart';
import 'google_hatasi.dart';
import 'oturum_kasasi.dart';
import '../arka_plan/arka_plan.dart';

typedef GoogleOturumAc =
    void Function(
      Cihaz cihaz,
      Stream<IzleyiciOlay> Function() ac, {
      required bool terminalleBasla,
    });

class GercekHesapServisi extends HesapServisi with WidgetsBindingObserver {
  GercekHesapServisi({
    required this.islem,
    required this.googleBaglan,
    required this.kes,
    this.izleyiciKes,
    this.hostDuraklat,
    this.hostBaslat,
    required Stream<HostOlay> hostOlaylari,
    required this.platformGirisi,
    this.platformIptal,
    this.platformCikis,
    required this.tarayiciAc,
    this.taniYaz = googleTaniYaz,
    this.kasa,
    this.bekle = Future<void>.delayed,
  }) {
    _host = hostOlaylari.listen((o) {
      if (o.tur == 'baglandi') {
        _gelen = Cihaz(id: 'gelen', ad: o.ad, cevrimici: true);
        _yayinla();
      } else if (o.tur == 'koptu' || o.tur == 'hata') {
        final hazirdi = _hostHazir;
        if (o.tur == 'hata') _hostHazir = false;
        _gelen = null;
        _yayinla();
        if (o.tur == 'hata' && hazirdi) _hostDurumuYenile();
      } else if (o.tur == 'hazir') {
        _hostHazir = true;
        _hostDurumuYenile();
      } else if (o.tur == 'durdu') {
        _hostHazir = false;
        _gelen = null;
        _yayinla();
        _hostDurumuYenile();
      }
    });
  }

  factory GercekHesapServisi.rust(RustMotor motor) => GercekHesapServisi(
    kasa: (Platform.isWindows || Platform.isAndroid) ? PlatformOturumKasasi() : null,
    islem: (islem, veri) async => rust.googleIslem(
      islem: islem,
      veri: islem == 'baslat' && Platform.isWindows
          ? jsonEncode({
              'desktopClientId': const String.fromEnvironment(
                'AFUDESK_GOOGLE_DESKTOP_CLIENT_ID',
              ),
              // Android PKCE tokens carry this audience; the host must accept it.
              'androidClientId': const String.fromEnvironment(
                'AFUDESK_GOOGLE_ANDROID_CLIENT_ID',
              ),
            })
          : islem == 'baslat' && Platform.isAndroid
          ? jsonEncode(
              await const MethodChannel(
                'afudesk/google',
              ).invokeMapMethod<String, dynamic>('ayarlar'),
            )
          : veri,
    ),
    googleBaglan: motor.googleBaglan,
    kes: () async {
      await motor.hostKes();
      await motor.izleyiciKapat();
    },
    izleyiciKes: motor.izleyiciKapat,
    hostDuraklat: motor.arkaPlanDuraklat,
    hostBaslat: motor.arkaPlanBaslat,
    hostOlaylari: motor.hostOlaylari,
    platformGirisi: (nonce, {bool sessiz = false}) async => Map<String, dynamic>.from(
      (await const MethodChannel(
        'afudesk/google',
      ).invokeMapMethod<String, dynamic>('giris', {'nonce': nonce, 'sessiz': sessiz}))!,
    ),
    platformIptal: Platform.isAndroid
        ? () => const MethodChannel('afudesk/google').invokeMethod<void>('iptal')
        : null,
    platformCikis: Platform.isAndroid
        ? () => const MethodChannel('afudesk/google').invokeMethod<void>('cikis')
        : null,
    tarayiciAc: (url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
  );

  final Future<String> Function(String, String) islem;
  final Stream<IzleyiciOlay> Function(String) googleBaglan;
  final Future<void> Function() kes;

  /// Otomatik yeniden denemede yalnız giden izleyiciyi kapatır; bu PC'ye bağlı
  /// başkasının (gelen) oturumu düşmesin. Verilmezse [kes] kullanılır.
  final Future<void> Function()? izleyiciKes;
  final Future<void> Function()? hostDuraklat;
  final void Function()? hostBaslat;
  final Future<Map<String, dynamic>> Function(String nonce, {bool sessiz}) platformGirisi;
  final Future<void> Function()? platformIptal;
  final Future<void> Function()? platformCikis;
  final Future<bool> Function(String) tarayiciAc;
  final Future<void> Function(GoogleHatasi) taniYaz;
  final OturumKasasi? kasa;
  final Future<void> Function(Duration) bekle;
  Duration? sonBaglanmaSuresi;
  Future<void> _kasaSirasi = Future<void>.value();
  Future<void>? _cikisOnTemizlik;
  String? durum;
  bool _kapali = false, _duraklatildi = false;
  int _oturumNesli = 0;
  int _baglantiNesli = 0;
  Timer? _geriYukleme;
  int _yenidenDeneme = 0;
  static const _yenidenGiris =
      'Google izni sona erdi. Yeniden bağlanmak için dokun.';
  GoogleOturumAc? oturumAc;
  late final StreamSubscription<HostOlay> _host;
  final _akis = StreamController<List<Cihaz>>.broadcast();
  Timer? _heartbeat;
  Hesap? _hesap;
  Hesap? _silinemeyenHesap;
  Cihaz? _gelen, _giden;
  bool _mesgul = false, _yeniliyor = false, _geriYukleniyor = false;
  bool _geriYukleEtkinlesti = false;
  bool _hostHazir = false, _yenileTekrar = false;
  Future<void>? _geriYukleAdimi;
  int _etkinIslem = 0;
  int _yenileSirasi = 0;

  @override
  Hesap? get hesap => _hesap ?? _silinemeyenHesap;
  @override
  bool get uzaktanErisim => _hesap != null;
  @override
  List<Cihaz> get baglantilar => [?_gelen, ?_giden];
  @override
  Stream<List<Cihaz>> get aktifBaglantilar => _akis.stream;
  void _yayinla() {
    if (_kapali) return;
    _akis.add(baglantilar);
    notifyListeners();
  }
  void _hostDurumuYenile() {
    if (_kapali || _duraklatildi || _hesap == null) return;
    if (_yeniliyor || _mesgul) {
      _yenileTekrar = true;
      return;
    }
    unawaited(_yenile());
  }

  Future<dynamic> _cagir(String op, [String data = '']) async =>
      jsonDecode(await islem(op, data));

  Future<dynamic> _geriYukleCagir(
    String op, [
    String data = '',
    bool yetkili = false,
  ]) {
    final ucus = _cagir(op, data).then((v) {
      if (yetkili) _geriYukleEtkinlesti = true;
      return v;
    });
    late final Future<void> gozlem;
    gozlem = ucus.then<void>(
      (_) {
        if (identical(_geriYukleAdimi, gozlem)) _geriYukleAdimi = null;
      },
      onError: (Object _) {
        if (identical(_geriYukleAdimi, gozlem)) _geriYukleAdimi = null;
      },
    );
    _geriYukleAdimi = gozlem;
    return ucus;
  }

  bool _gozlemci = false;

  /// Android suspends the 60 s timer in the background; renew on return too.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_yenile());
  }

  void _yasamDongusunuIzle() {
    if (_gozlemci || !Platform.isAndroid) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _gozlemci = true;
    } catch (_) {
      /* No Flutter binding (headless): the timer alone applies. */
    }
  }

  /// Runs a Drive/Google call; if Rust needs the Android silent grant first,
  /// renews through Kotlin once and repeats the call.
  Future<T> _taze<T>(Future<T> Function() cagri) async {
    final nesil = _oturumNesli;
    try {
      return await cagri();
    } catch (err) {
      if (!'$err'.contains('android_sessiz') || _hesap == null) rethrow;
      final identity = await _androidYenile();
      await _kimligiAl(identity, nesil);
      if (!_oturumGecerli(nesil)) {
        throw const HesapHatasi('Oturum kapandı.');
      }
      return await cagri();
    }
  }

  void _saatBaslat() {
    _yasamDongusunuIzle();
    _geriYukleme?.cancel();
    _yenidenDeneme = 0;
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) => _yenile());
  }

  void _sessizTekrar() {
    _heartbeat?.cancel();
    _geriYukleme?.cancel();
    // One retry owner for both startup and heartbeat; cap the exponential wait.
    final saniye = (5 * (1 << _yenidenDeneme)).clamp(5, 300);
    if (_yenidenDeneme < 6) _yenidenDeneme++;
    durum = 'Bağlanıyor…';
    _geriYukleme = Timer(Duration(seconds: saniye), () {
      if (_kapali || _duraklatildi) return;
      if (_hesap == null) {
        unawaited(geriYukle());
      } else {
        unawaited(_yenile());
      }
    });
  }

  Future<void> _kasada(Future<void> Function() islem) {
    final sonuc = _kasaSirasi.then((_) => islem());
    _kasaSirasi = sonuc.then<void>((_) {}, onError: (Object _) {});
    return sonuc;
  }

  static const sessizYenilemeHatasi =
      'Google oturumu yenilenemedi. Hesap sayfasından yeniden giriş yap.';

  bool _oturumGecerli(int nesil) =>
      nesil == _oturumNesli && !_duraklatildi && !_kapali;

  /// [nesil] must be captured before the renewal started: a sign-out during the
  /// flight must not let the late result revive the session.
  Future<void> _kimligiAl(Map identity, int nesil) async {
    if (!_oturumGecerli(nesil)) return;
    final oturum = identity['oturum'];
    if (oturum is String && kasa != null) {
      await _kasada(() async {
        if (_oturumGecerli(nesil)) {
          await kasa!.yaz(oturum);
          if (identity['kayitNo'] case final int no) {
            await _cagir('kayitOnay', no.toString());
          }
        }
      });
    }
    if (!_oturumGecerli(nesil)) return;
    _silinemeyenHesap = null;
    _hesap = Hesap(
      eposta: identity['eposta'] as String? ?? '',
      ad: identity['ad'] as String? ?? 'Google hesabın',
    );
    durum = null;
    _saatBaslat();
    _yayinla();
    if (identity['erisim'] == false && _hostHazir) {
      _hostDurumuYenile();
    }
  }

  Future<void> geriYukle() async {
    if (kasa == null || _mesgul || _hesap != null || _kapali || _duraklatildi) {
      return;
    }
    _mesgul = true;
    _geriYukleniyor = true;
    _geriYukleEtkinlesti = false;
    final islem = ++_etkinIslem;
    final nesil = _oturumNesli;
    var etkinlesti = false, beklemede = false;
    var yenidenKur = false, durumDegisti = false;
    try {
      final kayit = await kasa!.oku();
      if (_kapali || nesil != _oturumNesli) return;
      if (kayit == null) {
        if (durum == 'Bağlanıyor…') {
          durum = null;
          durumDegisti = true;
        }
        return;
      }
      durum = 'Bağlanıyor…';
      _yayinla();
      Map identity;
      try {
        identity = await _geriYukleCagir('geriYukle', kayit, true) as Map;
      } catch (err) {
        if ('$err'.contains('android_sessiz')) {
          if (nesil != _oturumNesli || _kapali) return;
          final start = await _geriYukleCagir('baslat') as Map;
          beklemede = true;
          if (nesil != _oturumNesli || _kapali) {
            if (_etkinIslem == islem) {
              try {
                await _cagir('iptal');
              } catch (_) {}
            }
            return;
          }
          final nonce = start['nonce'] as String;
          final data = jsonEncode(await platformGirisi(nonce, sessiz: true));
          if (nesil != _oturumNesli || _kapali) {
            if (_etkinIslem == islem) {
              try {
                await _cagir('iptal');
              } catch (_) {}
            }
            return;
          }
          identity = await _geriYukleCagir('tamamla', data, true) as Map;
        } else {
          rethrow;
        }
      }
      etkinlesti = true;
      if (!_oturumGecerli(nesil)) {
        if (_etkinIslem == islem) {
          try {
            await _cagir('devral');
          } catch (_) {}
        }
        return;
      }
      await _kimligiAl(identity, nesil);
    } catch (e) {
      if (_kapali || nesil != _oturumNesli) {
        if (_etkinIslem == islem) {
          if (beklemede && !etkinlesti) {
            try {
              await _cagir('iptal');
            } catch (_) {}
          } else if (etkinlesti) {
            try {
              await _cagir('devral');
            } catch (_) {}
          }
        }
        return;
      }
      // A failed silent sign-in must not leave the pending transaction locked.
      if (beklemede && !etkinlesti) {
        try {
          await _cagir('iptal');
        } catch (_) {}
      }
      // Persistence can fail after native authorisation succeeded. Revoke that
      // invisible identity before retrying, but retain the encrypted grant.
      if (etkinlesti) {
        try {
          await _cagir('devral');
        } catch (_) {}
      }
      if ('$e'.contains('(G6)') || '$e'.contains('(G7)')) {
        await _kasada(() => kasa!.sil());
        durum = '$e'.contains('(G7)') ? 'Kaydedilmiş giriş bulunamadı. Yeniden bağlanmak için dokun.' : _yenidenGiris;
      } else {
        yenidenKur = true;
      }
      durumDegisti = true;
    } finally {
      if (_etkinIslem == islem) {
        _geriYukleniyor = false;
        _geriYukleEtkinlesti = false;
        _mesgul = false;
        if (yenidenKur && _oturumGecerli(nesil)) {
          _sessizTekrar();
        }
        if (durumDegisti && _oturumGecerli(nesil)) {
          _yayinla();
        }
        if (_yenileTekrar) {
          _yenileTekrar = false;
          _hostDurumuYenile();
        }
      }
    }
  }

  @override
  Future<void> duraklat() async {
    _oturumNesli++;
    _duraklatildi = true;
    _baglantiNesli++;
    _yenileTekrar = false;
    _heartbeat?.cancel();
    _geriYukleme?.cancel();
    try {
      await platformIptal?.call();
    } catch (_) {}
    try {
      await hostDuraklat?.call();
    } catch (_) {}
    try {
      await _cagir('duraklat');
    } finally {
      try {
        await kes();
      } finally {
        _hesap = null;
        _gelen = null;
        _giden = null;
        durum =
            'Bağlantılar durduruldu; devam etmek için uygulamayı yeniden aç.';
        _yayinla();
      }
    }
  }

  @override
  Future<void> girisYap() async {
    if (_hesap != null || (_mesgul && !_geriYukleniyor)) return;
    final oncekiTemizlik = _cikisOnTemizlik;
    final kesilenGeriYukleme = _geriYukleniyor;
    final yenidenYukle = kesilenGeriYukleme || (_geriYukleme?.isActive ?? false);
    final bekleyenAdim = _geriYukleAdimi;
    if (kesilenGeriYukleme) {
      _geriYukleniyor = false;
    }
    _mesgul = true;
    final islem = ++_etkinIslem;
    var basladi = false;
    var asama = 'baslat';
    var yenidenKur = false;
    var nesil = _oturumNesli;
    try {
      // Yerel cikis temizligi surerken baslat gonderilirse Rust HESAP kilidi G9 verir;
      // once temizlik bitip 'cikis' cagrisinin baslatilmasini bekle.
      if (oncekiTemizlik != null) {
        final beklemeNesli = _oturumNesli;
        try {
          await oncekiTemizlik;
        } catch (_) {}
        if (_kapali || _oturumNesli != beklemeNesli || _hesap != null) {
          return;
        }
      }
      basladi = true;
      nesil = ++_oturumNesli;
      _yenileSirasi++;
      _yeniliyor = false;
      _yenileTekrar = false;
      _duraklatildi = false;
      hostBaslat?.call();
      _geriYukleme?.cancel();
      if (durum != null) {
        durum = null;
        _yayinla();
      }
      if (kesilenGeriYukleme) {
        try {
          await platformIptal?.call();
        } catch (_) {}
        if (bekleyenAdim != null) {
          try {
            await bekleyenAdim;
          } catch (_) {}
        }
        final temizlik = _geriYukleEtkinlesti ? 'devral' : 'iptal';
        _geriYukleEtkinlesti = false;
        try {
          await _cagir(temizlik);
        } catch (_) {}
      }
      if (nesil != _oturumNesli || _kapali) return;
      final start = await _cagir('baslat') as Map;
      String data = '';
      if (start['nonce'] is String) {
        asama = 'android';
        data = jsonEncode(await platformGirisi(start['nonce'] as String));
      } else if (!await tarayiciAc(start['url'] as String)) {
        throw const HesapHatasi('Tarayıcı açılamadı, yeniden dene.');
      }
      asama = 'tamamla';
      final identity = await _cagir('tamamla', data) as Map;
      if (nesil != _oturumNesli || _kapali) return;
      await _kimligiAl(identity, nesil);
    } catch (hata) {
      if (!basladi) rethrow;
      final tani = GoogleHatasi.cevir(hata, asama: asama);
      // Diagnostics must not delay cancellation or keep the UI busy on failure.
      unawaited(_taniKaydet(tani));
      try {
        // A failure to persist the completed grant must not leave an invisible
        // host authorised while the UI reports failed sign-in.
        await _cagir(asama == 'tamamla' ? (yenidenYukle ? 'devral' : 'cikis') : 'iptal');
      } catch (_) {
        /* Keep the original failure. */
      }
      yenidenKur = yenidenYukle && _oturumGecerli(nesil);
      if (hata is HesapHatasi && hata is! GoogleHatasi) rethrow;
      throw tani;
    } finally {
      if (_etkinIslem == islem) {
        _mesgul = false;
        if (basladi && yenidenKur && _oturumGecerli(nesil)) {
          _sessizTekrar();
          _yayinla();
        }
        if (_yenileTekrar) {
          _yenileTekrar = false;
          _hostDurumuYenile();
        }
      }
    }
  }

  Future<void> _taniKaydet(GoogleHatasi tani) async {
    try {
      await taniYaz(tani);
    } catch (_) {
      /* Storage cannot hide sign-in failure. */
    }
  }

  Future<void> _yenile({bool kanitIcin = false}) async {
    if (_kapali || _duraklatildi || _yeniliyor || _mesgul || _hesap == null) {
      return;
    }
    _yeniliyor = true;
    final sira = ++_yenileSirasi;
    final nesil = _oturumNesli;
    try {
      Object? identity;
      try {
        identity = await _cagir('yenile', kanitIcin ? 'kanit' : '');
      } catch (err) {
        if (!'$err'.contains('android_sessiz')) rethrow;
        identity = await _androidYenile();
      }
      if (!_oturumGecerli(nesil)) return;
      if (identity is Map && identity['ad'] is String) {
        await _kimligiAl(identity, nesil);
      } else {
        durum = null;
        _saatBaslat();
        _yayinla();
      }
    } catch (e) {
      if (!_oturumGecerli(nesil)) return;
      if ('$e'.contains('(G6)') || '$e'.contains('(G7)')) {
        final cikis = cikisYap();
        final cikisNesli = _oturumNesli;
        try {
          await cikis;
        } catch (_) {
          // Revocation has already happened locally, even if Drive is offline.
        }
        if (!_kapali &&
            !_duraklatildi &&
            _hesap == null &&
            !_mesgul &&
            _oturumNesli == cikisNesli) {
          durum = '$e'.contains('(G7)')
              ? 'Kaydedilmiş giriş bulunamadı. Yeniden bağlanmak için dokun.'
              : _yenidenGiris;
          _yayinla();
        }
      } else {
        _sessizTekrar();
        if (!_kapali) _yayinla();
      }
    } finally {
      if (_yenileSirasi == sira) {
        _yeniliyor = false;
        if (_yenileTekrar) {
          _yenileTekrar = false;
          _hostDurumuYenile();
        }
      }
    }
  }

  Future<Map>? _androidUcus;

  /// Concurrent callers (resume, heartbeat, page refresh, connect) share one
  /// in-flight renewal; a second grant would hit Rust's "sign-in pending".
  Future<Map> _androidYenile() => _androidUcus ??= _androidYenileGercek()
      .whenComplete(() => _androidUcus = null);

  /// Silent renewal for a dropped connect stream; false when it could not run.
  Future<bool> _sessizTazele() async {
    if (_hesap == null) return false;
    final nesil = _oturumNesli;
    try {
      final identity = await _androidYenile();
      await _kimligiAl(identity, nesil);
      return _oturumGecerli(nesil);
    } catch (_) {
      return false;
    }
  }

  /// Android has no desktop secret: renew through the platform's silent grant.
  Future<Map> _androidYenileGercek() async {
    final start = await _cagir('androidYenile') as Map;
    try {
      final data = jsonEncode(
        await platformGirisi(start['nonce'] as String, sessiz: true),
      );
      return await _cagir('tamamla', data) as Map;
    } catch (_) {
      try {
        await _cagir('iptal');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<List<Cihaz>> bilgisayarlarim() async {
    final nesil = _oturumNesli;
    final sonuc = await _taze(() => _cagir('liste'));
    if (sonuc is Map) {
      final oturum = sonuc['oturum'];
      if (oturum is String && kasa != null) {
        // A list refresh must not reset the heartbeat timer.
        await _kasada(() async {
          if (!_oturumGecerli(nesil) || kasa == null) return;
          await kasa!.yaz(oturum);
          if (sonuc['kayitNo'] case final int no) {
            await _cagir('kayitOnay', no.toString());
          }
        });
      }
    }
    return ((sonuc is Map ? sonuc['cihazlar'] : sonuc) as List)
      .map(
        (v) => Cihaz(
          id: v['id'] as String,
          ad: v['ad'] as String,
          cevrimici: v['cevrimici'] as bool,
        ),
      )
      .toList();
  }

  @override
  Future<void> baglan(String cihazId, {bool terminalleBasla = false}) async {
    // Çıkış/duraklatma/kesme nesli artırır; await sırasında olduysa bu bağlantı kurulmaz.
    final onceki = _baglantiNesli;
    final cihaz = (await bilgisayarlarim())
        .where((c) => c.id == cihazId && c.cevrimici)
        .firstOrNull;
    if (cihaz == null || oturumAc == null) {
      throw const HesapHatasi(
        'Bilgisayara ulaşılamadı, açık olduğunu kontrol et.',
      );
    }
    if (onceki != _baglantiNesli || _kapali) return;
    final nesil = ++_baglantiNesli;
    oturumAc!(cihaz, () async* {
      var deneme = 0;
      var sessizDenendi = false;
      final saat = Stopwatch()..start();
      sonBaglanmaSuresi = null;
      try {
        while (nesil == _baglantiNesli && !_kapali) {
          var tekrar = false, sessizTekrar = false;
          try {
            await for (var o in googleBaglan(cihaz.id)) {
              if (nesil != _baglantiNesli || _kapali) {
                if (_giden == null) yield o;
                return;
              }
              if (o.tur == 'kanit_yenile') {
                unawaited(_yenile(kanitIcin: true));
                continue;
              }
              if (o.tur == 'hata' &&
                  o.metin.contains('android_sessiz') &&
                  !sessizDenendi) {
                // Token window is closing: renew silently, repeat once.
                sessizDenendi = true;
                if (await _sessizTazele()) {
                  sessizTekrar = true;
                  break;
                }
              }
              if (o.tur == 'hata' && o.metin.contains('android_sessiz')) {
                o = IzleyiciOlay('hata', metin: sessizYenilemeHatasi);
              }
              if (o.tur == 'yeniden') {
                // Stop the core's longer resume loop; this account stream owns
                // exactly three fresh connection attempts with 1/2/4s waits.
                tekrar = true;
                await (izleyiciKes ?? kes)();
                break;
              }
              if (o.tur == 'hata' && deneme > 0) {
                tekrar = true;
                break;
              }
              if (o.tur == 'istatistik') {
                deneme = 0;
                sessizDenendi = false;
              }
              if (o.tur == 'kabul') {
                sessizDenendi = false;
                sonBaglanmaSuresi ??= saat.elapsed;
                _giden = cihaz;
                _yayinla();
              }
              if (o.tur == 'koptu' || o.tur == 'hata') {
                _giden = null;
                _yayinla();
              }
              yield o;
            }
          } catch (err) {
            if ('$err'.contains('android_sessiz') &&
                !sessizDenendi &&
                nesil == _baglantiNesli) {
              sessizDenendi = true;
              if (await _sessizTazele()) sessizTekrar = true;
            }
            if (!sessizTekrar) {
              if (deneme == 0) {
                if ('$err'.contains('android_sessiz')) {
                  throw const HesapHatasi(sessizYenilemeHatasi);
                }
                rethrow;
              }
              tekrar = true;
            }
          }
          if (sessizTekrar && nesil == _baglantiNesli && !_kapali) continue;
          if (!tekrar || nesil != _baglantiNesli || _kapali) return;
          _giden = null;
          _yayinla();
          final gecikme = yenidenBaglanmaBeklemesi(deneme++);
          if (gecikme == null) {
            yield IzleyiciOlay(
              'koptu',
              metin:
                  'Bağlantı kurulamadı, bilgisayarın açık olduğunu kontrol et.',
            );
            return;
          }
          yield IzleyiciOlay(
            'yeniden',
            metin: 'Bağlantı koptu, yeniden bağlanılıyor… ($deneme/3)',
          );
          await bekle(gecikme);
        }
      } finally {
        if (nesil == _baglantiNesli) {
          _giden = null;
          _yayinla();
        }
      }
    }, terminalleBasla: terminalleBasla);
  }

  @override
  Future<void> baglantiyiKes() async {
    _baglantiNesli++;
    _giden = null;
    _yayinla();
    await kes();
  }

  Future<void> _platformCikis() async {
    if (platformCikis != null) {
      await platformCikis!();
    } else if (Platform.isAndroid) {
      await const MethodChannel('afudesk/google').invokeMethod<void>('cikis');
    }
  }

  @override
  Future<void> cikisYap() async {
    final oncekiTemizlik = _cikisOnTemizlik;
    final hazir = Completer<void>();
    _cikisOnTemizlik = hazir.future;
    final nesil = ++_oturumNesli;
    _baglantiNesli++;
    _geriYukleme?.cancel();
    _heartbeat?.cancel();
    _heartbeat = null;
    final silinecekHesap = hesap;
    _hesap = null;
    durum = null;
    _giden = null;
    _yayinla();
    try {
      if (oncekiTemizlik != null) {
        try {
          await oncekiTemizlik;
        } catch (_) {}
      }
      try {
        await _kasada(() async {
          await kasa?.sil();
        });
      } finally {
        try {
          await _platformCikis();
          _silinemeyenHesap = null;
        } catch (_) {
          _silinemeyenHesap = silinecekHesap ?? _silinemeyenHesap;
          rethrow;
        } finally {
          if (nesil == _oturumNesli) {
            await kes();
          }
        }
      }
    } finally {
      late final Future<dynamic> cikisUcusu;
      try {
        try {
          // Nesil degisse de Rust HESAP kilidi temizlenmeli; UI yan etkileri nesille korunur.
          cikisUcusu = _cagir('cikis');
        } finally {
          if (!hazir.isCompleted) hazir.complete();
          if (identical(_cikisOnTemizlik, hazir.future)) {
            _cikisOnTemizlik = null;
          }
        }
        await cikisUcusu;
      } finally {
        if (nesil == _oturumNesli) {
          _giden = null;
          _yayinla();
        }
      }
    }
  }

  @override
  Future<void> uzaktanErisimAyarla(bool acik) => acik ? girisYap() : cikisYap();
  @override
  Future<void> cihazCikar(String cihazId) async {
    await _taze(() => _cagir('cikar', cihazId));
  }

  @override
  void dispose() {
    if (_kapali) return;
    _oturumNesli++;
    _kapali = true;
    _baglantiNesli++;
    _geriYukleme?.cancel();
    _heartbeat?.cancel();
    if (_gozlemci) WidgetsBinding.instance.removeObserver(this);
    _host.cancel();
    _akis.close();
    super.dispose();
  }
}
