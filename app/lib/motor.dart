// Arayüz ile Rust çekirdeği arasındaki sözleşme. Testler SahteMotor kullanır.
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;

import 'src/rust/api/afudesk.dart' as rust;
import 'oyun_kolu.dart';
import 'guncelleme.dart';

/// Host tarafı olayı.
class HostOlay {
  final String tur, kod, parola, erisim, ad, metin, yol;
  final bool kontrol, pano, dosya, oyunKolu;

  /// istek: kayıtlı cihaz (kod olmadan) bağlanmak istiyor.
  final bool kayitli;
  const HostOlay(
    this.tur, {
    this.kod = '',
    this.parola = '',
    this.erisim = '',
    this.ad = '',
    this.metin = '',
    this.kontrol = false,
    this.pano = false,
    this.dosya = false,
    this.yol = '',
    this.oyunKolu = false,
    this.kayitli = false,
  });
}

/// Kayıtlı (birbirini hatırlayan) cihaz. Ekranda yalnız ad ve son görülme gösterilir;
/// `kimlik` yalnız Bağlan/Unut/Kaldır için kullanılır.
class KayitliCihaz {
  final String kimlik, ad, asilAd;
  final bool acik;
  final DateTime sonGorulme;
  const KayitliCihaz(
    this.kimlik,
    this.ad,
    this.sonGorulme, {
    String? asilAd,
    this.acik = false,
  }) : asilAd = asilAd ?? ad;
}

/// "az önce", "5 dk önce", "3 saat önce", "2 gün önce", ya da tarih.
String goreliZaman(DateTime t, {DateTime? simdi}) {
  final f = (simdi ?? DateTime.now()).difference(t);
  if (f.inMinutes < 1) return 'az önce';
  if (f.inHours < 1) return '${f.inMinutes} dk önce';
  if (f.inDays < 1) return '${f.inHours} saat önce';
  if (f.inDays < 30) return '${f.inDays} gün önce';
  String iki(int n) => n.toString().padLeft(2, '0');
  return '${iki(t.day)}.${iki(t.month)}.${t.year}';
}

class IzleyiciOlay {
  final String
  tur; // bekliyor | kabul | kare | istatistik | koptu | hata | pano | dosya
  final int rttMs;
  final int gecikmeMs;
  final int fps;
  final String ad;
  final String metin;
  final bool kontrol;
  final bool pano;
  final int genislik;
  final int yukseklik;
  final Uint8List rgba;

  /// kabul: karşı taraf dosya almaya izin verdi mi.
  final bool dosya;
  final bool oyunKolu;

  /// dosya: ilerleme (bayt). `bitti` ise `metin` boşsa başarılı, doluysa hata.
  final int gonderilen;
  final int toplam;
  final bool bitti;
  final int slot, buyuk, kucuk;
  IzleyiciOlay(
    this.tur, {
    this.rttMs = 0,
    this.gecikmeMs = 0,
    this.fps = 0,
    this.ad = '',
    this.metin = '',
    this.kontrol = false,
    this.pano = false,
    this.genislik = 0,
    this.yukseklik = 0,
    this.dosya = false,
    this.oyunKolu = false,
    this.gonderilen = 0,
    this.toplam = 0,
    this.bitti = false,
    this.slot = 0,
    this.buyuk = 0,
    this.kucuk = 0,
    Uint8List? rgba,
  }) : rgba = rgba ?? Uint8List(0);
}

/// Karşı tarafa gönderilen girdi.
class Girdi {
  final String tur; // konum | fare | kaydir | tus | metin
  final double x, y;
  final String ad;
  final int hid;
  final bool basili;
  final int dx, dy;
  final String metin;
  final Uint8List? veri;
  const Girdi(
    this.tur, {
    this.x = 0,
    this.y = 0,
    this.ad = '',
    this.hid = 0,
    this.basili = false,
    this.dx = 0,
    this.dy = 0,
    this.metin = '',
    this.veri,
  });
  @override
  String toString() =>
      'Girdi($tur, x=$x, y=$y, hid=$hid, ad=$ad, basili=$basili, dx=$dx, dy=$dy)';
}

abstract class Motor {
  bool get sesDestegi;
  bool get sesSurucuYok;
  bool get sesHostEski;
  String cihazAdi();
  String cekirdekSurumu();
  Future<void> cihazAdiYukle();
  Future<void> cihazAdiAyarla(String ad);

  /// Bu cihaz ekranını paylaşabilir mi (şimdilik yalnız masaüstü).
  bool get baglantiVerilebilir;

  /// Dokunmatik kontrol kipi (telefon/tablet).
  bool get dokunmatik;

  /// Masaüstünde arka planda kayıtlı cihaz bağlantıları dinleniyor mu?
  bool get arkaPlanAcik;

  /// "Gelen bağlantılara hazır ol" kullanıcı tercihi (yeniden deneme beklerken de true).
  bool get arkaPlanTercihi;

  /// Uygulama açıkken arka planda dinle: kayıtlı cihazlar kod olmadan (onayla) bağlanabilir.
  void arkaPlanBaslat();

  /// Arka planda gelen bağlantıları dinlemeyi tamamen durdurur (`rust.hostDurdur`).
  Future<void> arkaPlanDurdur();

  /// "Gelen bağlantılara hazır ol" tercihini kalıcı kaydedip dinleyiciyi açar/kapatır.
  Future<void> gelenBaglantiAyarla(bool acik);

  /// Host olayları (arka plan dahil); onay penceresini uygulama kökü gösterir.
  Stream<HostOlay> get hostOlaylari;

  /// "Bağlantı ver" ekranı: kodla bağlantıyı açar, olayları (son durum dahil) verir.
  Stream<HostOlay> hostBaslat({
    required String ad,
    String parola = '',
    bool upnp = true,
    bool yeniKod = false,
  });
  Future<void> hostKabul({
    required bool kontrol,
    bool pano = false,
    bool dosya = false,
    bool oyunKolu = false,
  });
  Future<void> hostRed();
  Future<void> hostKes();

  /// "Bağlantı ver" ekranı kapandı: kodla bağlantı kapanır, arka plan dinleme sürer.
  Future<void> hostDurdur();
  Stream<IzleyiciOlay> baglan({
    required String kod,
    required String parola,
    required String ad,
  });

  /// Kayıtlı bilgisayara kod ve parola olmadan bağlan (karşı taraf yine onay verir).
  Stream<IzleyiciOlay> kayitliBaglan({
    required String kimlik,
    required String ad,
  });

  /// Bu cihazın kod olmadan bağlanabileceği bilgisayarlar.
  List<KayitliCihaz> kayitliCihazlar();
  void kayitliUnut(String kimlik);
  void kayitliYenidenAdla(String kimlik, String ad);
  void guvenilenYenidenAdla(String kimlik, String ad);
  Future<Set<String>> cevrimiciKimlikler();

  /// Bu bilgisayara kod olmadan bağlanabilen cihazlar.
  List<KayitliCihaz> guvenilenCihazlar();
  void guvenilenKaldir(String kimlik);
  void kareCizildi();
  void izleyiciCanlandir();
  void izleyiciYenidenBaglan();
  void girdi(Girdi g);
  void izleyiciKol(OyunKoluDurumu durum);

  /// Gönderilecek dosyayı kullanıcıya seçtirir; vazgeçilirse null.
  Future<String?> dosyaSec({bool yalnizGorsel = false});

  /// Dosyayı karşı tarafa gönderir; ilerleme `baglan` akışına 'dosya' olayı olarak gelir.
  Future<void> dosyaGonder(String yol);
  Future<void> izleyiciKapat();
}

/// Gerçek motor: Rust çekirdeği (flutter_rust_bridge).
class RustMotor implements Motor {
  RustMotor({
    this.ayarOku = yerelAyarOku,
    this.ayarYaz = yerelAyarYaz,
    Stream<HostOlay> Function({
      required String ad,
      required String parola,
      required bool upnp,
    })? hostBaslatAkisi,
    Future<void> Function()? hostDurdurIslemi,
    void Function({required bool acik})? hostKodAcIslemi,
    Future<void> Function()? hostKesIslemi,
    String Function()? varsayilanCihazAdi,
    Duration Function(int deneme)? hostTekrarBeklemesi,
  }) : _hostBaslatAkisi = hostBaslatAkisi ?? _varsayilanHostBaslat,
       _hostDurdurIslemi = hostDurdurIslemi ?? rust.hostDurdur,
       _hostKodAcIslemi = hostKodAcIslemi ?? rust.hostKodAc,
       _hostKesIslemi = hostKesIslemi ?? rust.hostKes,
       _varsayilanCihazAdi = varsayilanCihazAdi ?? rust.cihazAdi,
       _hostTekrarBeklemesi = hostTekrarBeklemesi ?? _varsayilanHostTekrar;

  final Future<String?> Function(String) ayarOku;
  final Future<void> Function(String, String) ayarYaz;
  final Stream<HostOlay> Function({
    required String ad,
    required String parola,
    required bool upnp,
  }) _hostBaslatAkisi;
  final Future<void> Function() _hostDurdurIslemi;
  final void Function({required bool acik}) _hostKodAcIslemi;
  final Future<void> Function() _hostKesIslemi;
  final String Function() _varsayilanCihazAdi;
  final Duration Function(int deneme) _hostTekrarBeklemesi;
  String? _ozelCihazAdi;

  static HostOlay _hostOlayi(rust.HostOlayi o) => HostOlay(
    o.tur,
    kod: o.kod,
    parola: o.parola,
    erisim: o.erisim,
    ad: o.ad,
    metin: o.metin,
    kontrol: o.kontrol,
    pano: o.pano,
    dosya: o.dosya,
    yol: o.yol,
    oyunKolu: o.oyunKolu,
    kayitli: o.kayitli,
  );

  static Stream<HostOlay> _varsayilanHostBaslat({
    required String ad,
    required String parola,
    required bool upnp,
  }) => rust.hostBaslat(ad: ad, parola: parola, upnp: upnp).map(_hostOlayi);

  static Duration _varsayilanHostTekrar(int deneme) {
    final saniye = (5 * (1 << deneme.clamp(0, 6))).clamp(5, 300);
    return Duration(seconds: saniye);
  }

  @override
  bool get sesDestegi => Platform.isAndroid && rust.izleyiciSesDestegi();
  @override
  bool get sesSurucuYok => Platform.isAndroid && rust.izleyiciSesSurucuYok();
  @override
  bool get sesHostEski => Platform.isAndroid && rust.izleyiciSesHostEski();
  @override
  bool get baglantiVerilebilir =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  @override
  bool get dokunmatik => Platform.isAndroid || Platform.isIOS;

  @override
  String cihazAdi() {
    final ozel = _ozelCihazAdi?.trim();
    if (ozel != null && ozel.isNotEmpty) return ozel;
    return _varsayilanCihazAdi();
  }

  @override
  String cekirdekSurumu() => rust.surum();

  @override
  Future<void> cihazAdiYukle() async {
    try {
      final kayit = (await ayarOku('cihazAdi'))?.trim();
      _ozelCihazAdi = (kayit == null || kayit.isEmpty) ? null : kayit;
    } catch (_) {}
    try {
      _arkaPlanTercihi = (await ayarOku('gelenBaglantiHazir')) != 'false';
    } catch (_) {}
  }

  @override
  Future<void> cihazAdiAyarla(String ad) async {
    final temiz = ad.trim();
    _ozelCihazAdi = temiz.isEmpty ? null : temiz;
    try {
      await ayarYaz('cihazAdi', _ozelCihazAdi ?? '');
    } catch (_) {}
    if (_arkaPlan && baglantiVerilebilir && _bagli == null) {
      _yenidenDenemeIptal();
      _hostBaslatIc(
        ad: cihazAdi(),
        parola: _sonHostParola,
        upnp: _sonHostUpnp,
        sifirla: true,
      );
    }
  }

  final _hostOlay = StreamController<HostOlay>.broadcast();
  StreamSubscription<HostOlay>? _hostAbonelik;
  HostOlay? _sonHazir, _bagli;
  bool _arkaPlan = false;
  bool _arkaPlanTercihi = true;
  bool _kodEkraniAcik = false;
  bool _duraklatildi = false;
  int _hostNesli = 0;
  String _sonHostParola = '';
  bool _sonHostUpnp = true;
  Timer? _hostTekrar;
  int _hostDeneme = 0;
  Future<void>? _hostDurdurUcus;
  Future<void> _tercihSirasi = Future<void>.value();

  @override
  bool get arkaPlanAcik => _arkaPlan && _arkaPlanTercihi;

  @override
  bool get arkaPlanTercihi => _arkaPlanTercihi;

  void _yenidenDenemeIptal() {
    _hostTekrar?.cancel();
    _hostTekrar = null;
    _hostDeneme = 0;
  }

  void _hostTekrarPlanla() {
    if (!_arkaPlanTercihi ||
        _arkaPlan ||
        _duraklatildi ||
        _hostOlay.isClosed ||
        !baglantiVerilebilir) {
      return;
    }
    _hostTekrar?.cancel();
    final sure = _hostTekrarBeklemesi(_hostDeneme);
    if (_hostDeneme < 6) _hostDeneme++;
    _hostTekrar = Timer(sure, () {
      _hostTekrar = null;
      if (!_arkaPlanTercihi ||
          _arkaPlan ||
          _duraklatildi ||
          _hostOlay.isClosed) {
        return;
      }
      _hostBaslatIc(tekrar: true);
    });
  }

  /// Host akışı aboneliğini iptal eder ve olay denetleyicisini kapatır.
  Future<void> dispose() async {
    _yenidenDenemeIptal();
    final hostCalisiyordu = _arkaPlan;
    final kodAcikti = _kodEkraniAcik;
    _arkaPlan = false;
    _kodEkraniAcik = false;
    _duraklatildi = false;
    _sonHazir = null;
    _bagli = null;
    final abonelik = _hostAbonelik;
    _hostAbonelik = null;
    _hostNesli++;
    final kapandi = _hostOlay.close();
    await abonelik?.cancel();
    await kapandi;
    if (_hostDurdurUcus != null) {
      try {
        await _hostDurdurUcus;
      } catch (_) {}
    }
    // Yalnız bu motor host veya kod ekranını başlattıysa: Rust host + KOD_ACIK açık kalmasın.
    if (kodAcikti) _hostKodAcIslemi(acik: false);
    if (hostCalisiyordu || kodAcikti) await _hostDurdurIslemi();
  }

  @override
  Stream<HostOlay> get hostOlaylari => _hostOlay.stream;

  void _hostBaslatIc({
    String? ad,
    String parola = '',
    bool upnp = true,
    bool sifirla = false,
    bool tekrar = false,
  }) {
    if (sifirla) {
      _arkaPlan = false;
      _sonHazir = null;
      _bagli = null;
    }
    if (_arkaPlan || !baglantiVerilebilir || _hostOlay.isClosed) return;
    if (!tekrar) {
      _yenidenDenemeIptal();
    } else {
      _hostTekrar?.cancel();
      _hostTekrar = null;
    }
    _arkaPlan = true;
    _sonHostParola = parola;
    _sonHostUpnp = upnp;
    final nesil = ++_hostNesli;
    unawaited(_hostAbonelik?.cancel());
    final hostAd = ad ?? cihazAdi();
    final durdur = _hostDurdurUcus;
    final akis = durdur == null
        ? _hostBaslatAkisi(ad: hostAd, parola: parola, upnp: upnp)
        : Stream<void>.fromFuture(
            durdur.then<void>((_) {}, onError: (Object _) {}),
          ).asyncExpand((_) {
            if (nesil != _hostNesli || _hostOlay.isClosed) {
              return const Stream<HostOlay>.empty();
            }
            if (_kodEkraniAcik) _hostKodAcIslemi(acik: true);
            return _hostBaslatAkisi(ad: hostAd, parola: parola, upnp: upnp);
          });
    _hostAbonelik = akis.listen(
      (h) {
        if (nesil != _hostNesli) return;
        switch (h.tur) {
          case 'hazir':
            _yenidenDenemeIptal();
            _sonHazir = h;
            if (_kodEkraniAcik) _hostKodAcIslemi(acik: true);
          case 'baglandi':
            _bagli = h;
          case 'koptu':
            _bagli = null;
          case 'hata':
            // Başlatılamadı: "Tekrar dene" veya arka plan geri çekilmesi yeniden başlatabilsin.
            _bagli = null;
            _sonHazir = null;
            _arkaPlan = false;
        }
        if (!_hostOlay.isClosed) _hostOlay.add(h);
        if (h.tur == 'hata' && _arkaPlanTercihi && !_kodEkraniAcik) {
          _hostTekrarPlanla();
        }
      },
      onError: (Object e) {
        if (nesil != _hostNesli) return;
        _bagli = null;
        _sonHazir = null;
        _arkaPlan = false;
        if (!_hostOlay.isClosed) {
          _hostOlay.add(HostOlay('hata', metin: hataMetni(e)));
        }
        if (_arkaPlanTercihi && !_kodEkraniAcik) _hostTekrarPlanla();
      },
      onDone: () {
        if (nesil != _hostNesli || !_arkaPlan) return;
        _bagli = null;
        _sonHazir = null;
        _arkaPlan = false;
        if (_arkaPlanTercihi && !_kodEkraniAcik) _hostTekrarPlanla();
      },
    );
  }

  @override
  void arkaPlanBaslat() {
    if (!_arkaPlanTercihi || _arkaPlan) return;
    _duraklatildi = false;
    _yenidenDenemeIptal();
    _hostBaslatIc();
  }

  Future<void> _hostDurdurIc({required bool tercihiKoru}) async {
    _yenidenDenemeIptal();
    final calisiyordu = _arkaPlan || _kodEkraniAcik;
    if (!tercihiKoru) _arkaPlanTercihi = false;
    _duraklatildi = tercihiKoru;
    _arkaPlan = false;
    _sonHazir = null;
    _bagli = null;
    _hostNesli++;
    _kodEkraniAcik = false;
    final abonelik = _hostAbonelik;
    _hostAbonelik = null;
    if (abonelik != null) unawaited(abonelik.cancel());
    if (calisiyordu) {
      final onceki = _hostDurdurUcus;
      Future<void> calistir() async {
        _hostKodAcIslemi(acik: false);
        await _hostDurdurIslemi();
      }

      final islem = onceki == null
          ? calistir()
          : onceki.then((_) => calistir(), onError: (Object _) => calistir());
      _hostDurdurUcus = islem;
      try {
        await islem;
      } finally {
        if (identical(_hostDurdurUcus, islem)) _hostDurdurUcus = null;
      }
      if (!_arkaPlan && !_kodEkraniAcik && !_hostOlay.isClosed) {
        _hostOlay.add(const HostOlay('durdu'));
      }
    }
  }

  @override
  Future<void> arkaPlanDurdur() => _hostDurdurIc(tercihiKoru: false);

  /// Oturum/bağlantılar duraklatıldığında host'u durdurur; kullanıcının
  /// "Gelen bağlantılara hazır ol" tercihini korur.
  Future<void> arkaPlanDuraklat() => _hostDurdurIc(tercihiKoru: true);

  @override
  Future<void> gelenBaglantiAyarla(bool acik) {
    _arkaPlanTercihi = acik;
    if (acik) _duraklatildi = false;
    final sonuc = _tercihSirasi.then((_) async {
      if (_arkaPlanTercihi != acik) return;
      try {
        await ayarYaz('gelenBaglantiHazir', '$acik');
      } catch (_) {}
      if (_arkaPlanTercihi != acik) return;
      if (acik) {
        if (_duraklatildi) return;
        _yenidenDenemeIptal();
        _hostBaslatIc();
      } else {
        await _hostDurdurIc(tercihiKoru: false);
      }
    });
    _tercihSirasi = sonuc.then<void>((_) {}, onError: (Object _) {});
    return sonuc;
  }

  @override
  Stream<HostOlay> hostBaslat({
    required String ad,
    String parola = '',
    bool upnp = true,
    bool yeniKod = false,
  }) async* {
    _duraklatildi = false;
    _kodEkraniAcik = true;
    final yeniden = yeniKod || parola != _sonHostParola || upnp != _sonHostUpnp;
    _hostBaslatIc(ad: ad, parola: parola, upnp: upnp, sifirla: yeniden);
    _hostKodAcIslemi(acik: true);
    // Sayfa sonradan açıldı: son durumu (bağlı oturum ya da geçerli kod) hemen göster.
    final son = _bagli ?? _sonHazir;
    if (son != null) yield son;
    yield* _hostOlay.stream;
  }

  @override
  Future<void> hostKabul({
    required bool kontrol,
    bool pano = false,
    bool dosya = false,
    bool oyunKolu = false,
  }) => rust.hostKabul(
    kontrol: kontrol,
    pano: pano,
    dosya: dosya,
    oyunKolu: oyunKolu,
  );
  @override
  Future<void> hostRed() => rust.hostRed();
  @override
  Future<void> hostKes() => _hostKesIslemi();
  @override
  Future<void> hostDurdur() async {
    if (!_arkaPlanTercihi) {
      await arkaPlanDurdur();
      return;
    }
    _kodEkraniAcik = false;
    _hostKodAcIslemi(acik: false);
    if (!_arkaPlan &&
        !_duraklatildi &&
        _hostTekrar == null &&
        !_hostOlay.isClosed) {
      _hostTekrarPlanla();
    }
  }
  @override
  Stream<IzleyiciOlay> baglan({
    required String kod,
    required String parola,
    required String ad,
  }) =>
      rust.izleyiciBaglan(kod: kod, parola: parola, ad: ad).map(_izleyiciOlayi);

  @override
  Stream<IzleyiciOlay> kayitliBaglan({
    required String kimlik,
    required String ad,
  }) => rust.izleyiciKayitliBaglan(kimlik: kimlik, ad: ad).map(_izleyiciOlayi);

  Stream<IzleyiciOlay> googleBaglan(String kimlik) => rust
      .izleyiciGoogleBaglan(kimlik: kimlik, ad: cihazAdi())
      .map(_izleyiciOlayi);

  static KayitliCihaz _kayitli(rust.KayitliCihaz k) => KayitliCihaz(
    k.kimlik,
    k.ad,
    DateTime.fromMillisecondsSinceEpoch(k.sonGorulme.toInt() * 1000),
    asilAd: k.asilAd,
    acik: k.acik,
  );

  @override
  List<KayitliCihaz> kayitliCihazlar() =>
      rust.kayitliCihazlar().map(_kayitli).toList();
  @override
  void kayitliUnut(String kimlik) => rust.kayitliUnut(kimlik: kimlik);
  @override
  List<KayitliCihaz> guvenilenCihazlar() =>
      rust.guvenilenCihazlar().map(_kayitli).toList();
  @override
  void guvenilenKaldir(String kimlik) => rust.guvenilenKaldir(kimlik: kimlik);

  @override
  void kayitliYenidenAdla(String kimlik, String ad) =>
      rust.kayitliYenidenAdla(kimlik: kimlik, ad: ad);
  @override
  void guvenilenYenidenAdla(String kimlik, String ad) =>
      rust.guvenilenYenidenAdla(kimlik: kimlik, ad: ad);
  @override
  Future<Set<String>> cevrimiciKimlikler() async =>
      (await rust.cevrimiciKimlikler()).toSet();

  static IzleyiciOlay _izleyiciOlayi(rust.IzleyiciOlayi o) {
    if (o.tur == 'hata' &&
        (o.metin.contains('sürümleri uyuşmuyor') ||
            o.metin.contains("versions don't match"))) {
      guncellemeKontrolIstegi.value += 1;
    }
    return IzleyiciOlay(
      o.tur,
      ad: o.ad,
      metin: o.metin,
      kontrol: o.kontrol,
      pano: o.pano,
      genislik: o.genislik,
      yukseklik: o.yukseklik,
      rttMs: o.rttMs,
      fps: o.fps,
      gecikmeMs: o.gecikmeMs,
      dosya: o.dosya,
      oyunKolu: o.oyunKolu,
      gonderilen: o.gonderilen.toInt(),
      toplam: o.toplam.toInt(),
      bitti: o.bitti,
      slot: o.slot,
      buyuk: o.buyuk,
      kucuk: o.kucuk,
      rgba: o.rgba,
    );
  }

  @override
  void kareCizildi() => rust.kareCizildi();

  @override
  void izleyiciCanlandir() => rust.izleyiciCanlandir();

  @override
  void izleyiciYenidenBaglan() => rust.izleyiciYenidenBaglan();
  @override
  void girdi(Girdi g) {
    rust.izleyiciGirdi(
      g: rust.GirdiOlayi(
        tur: g.tur,
        x: g.x,
        y: g.y,
        ad: g.ad,
        hid: g.hid,
        basili: g.basili,
        dx: g.dx,
        dy: g.dy,
        metin: g.metin,
        veri: g.veri ?? Uint8List(0),
      ),
    );
  }

  @override
  void izleyiciKol(OyunKoluDurumu d) => rust.izleyiciKol(
    slot: 0,
    dugmeler: d.dugmeler,
    solX: d.solX,
    solY: d.solY,
    sagX: d.sagX,
    sagY: d.sagY,
    solTetik: d.solTetik,
    sagTetik: d.sagTetik,
  );

  @override
  Future<String?> dosyaSec({bool yalnizGorsel = false}) async {
    final dosya = await fs.openFile(
      confirmButtonText: 'Gönder',
      acceptedTypeGroups: yalnizGorsel
          ? const [
              fs.XTypeGroup(
                label: 'Görseller',
                extensions: ['png', 'jpg', 'jpeg', 'webp'],
                mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
              ),
            ]
          : const [],
    );
    if (yalnizGorsel &&
        dosya != null &&
        await dosya.length() > 20 * 1024 * 1024) {
      throw StateError("Görsel çok büyük. 20 MB'den küçük bir görsel seç.");
    }
    return dosya?.path;
  }

  @override
  Future<void> dosyaGonder(String yol) => rust.izleyiciDosyaGonder(yol: yol);

  @override
  Future<void> izleyiciKapat() => rust.izleyiciKapat();
}

/// Yolun son parçası (Windows ve POSIX ayırıcıları).
String dosyaAdi(String yol) => yol
    .split(RegExp(r'[\\/]'))
    .lastWhere((p) => p.isNotEmpty, orElse: () => yol);

/// İnsan okunur boyut: 512 B, 1,5 KB, 3,0 MB, 1,2 GB.
String boyutMetni(int bayt) {
  if (bayt < 1024) return '$bayt B';
  const birimler = ['KB', 'MB', 'GB', 'TB'];
  var d = bayt / 1024;
  var i = 0;
  while (d >= 1024 && i < birimler.length - 1) {
    d /= 1024;
    i++;
  }
  return '${d.toStringAsFixed(1).replaceAll('.', ',')} ${birimler[i]}';
}

/// Rust hata mesajını kullanıcıya gösterilecek hale getirir.
String hataMetni(Object e) {
  var s = e.toString();
  for (final on in ['AnyhowException(', 'Exception: ']) {
    if (s.startsWith(on)) s = s.substring(on.length);
  }
  if (s.endsWith(')') && e.toString().startsWith('AnyhowException(')) {
    s = s.substring(0, s.length - 1);
  }
  // Bağlantı hatalarının ayrıntısı log'da kalır; ekranda kısa ve ne yapmalı metni gösterilir.
  if (s.contains('Karşı tarafa ulaşılamadı') ||
      s.contains('Karşı bilgisayara ulaşılamadı') ||
      s.toLowerCase().contains('deadline has elapsed')) {
    return "Karşı bilgisayara ulaşılamadı.\nBağlantı veren bilgisayar açık ve internete bağlı mı?";
  }
  return s.split('\n').first.split(' (').first.trim();
}
