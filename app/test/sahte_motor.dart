import 'dart:async';

import 'package:afudesk/motor.dart';
import 'package:afudesk/oyun_kolu.dart';

/// Testler için motor: olayları testin kendisi basar, çağrıları kaydeder.
class SahteMotor implements Motor {
  @override
  bool sesDestegi = false;
  @override
  bool sesSurucuYok = false;
  @override
  bool sesHostEski = false;
  final host = StreamController<HostOlay>.broadcast(sync: true);
  final izleyici = StreamController<IzleyiciOlay>.broadcast(sync: true);
  final cagrilar = <String>[];
  final girdiler = <Girdi>[];
  final oyunKoluDurumlari = <OyunKoluDurumu>[];
  Object? baglanHatasi;
  String? sonKod, sonParola;
  String? sonHostParola;
  bool? sonHostUpnp;
  bool yeniKodIstendi = false;
  bool? sonPano;
  bool? sonDosyaIzni;
  bool? sonOyunKolu;
  String? secilecekDosya;
  bool yalnizGorselSecildi = false;
  final gonderilenDosyalar = <String>[];
  int kareOnayi = 0;
  @override
  bool baglantiVerilebilir = true;
  @override
  bool dokunmatik = false;

  final kayitli = <KayitliCihaz>[];
  final guvenilen = <KayitliCihaz>[];
  String _cihazAdi = 'TEST-PC';
  bool _arkaPlanAcik = false;
  bool _arkaPlanTercihi = true;

  @override
  String cihazAdi() => _cihazAdi;

  @override
  String cekirdekSurumu() => '1.10.23';

  @override
  Future<void> cihazAdiYukle() async {}

  @override
  Future<void> cihazAdiAyarla(String ad) async {
    final temiz = ad.trim();
    _cihazAdi = temiz.isEmpty ? 'TEST-PC' : temiz;
    cagrilar.add('cihazAdi:$_cihazAdi');
  }

  @override
  bool get arkaPlanAcik => _arkaPlanAcik && _arkaPlanTercihi;

  @override
  bool get arkaPlanTercihi => _arkaPlanTercihi;

  @override
  void arkaPlanBaslat() {
    if (!_arkaPlanTercihi) return;
    _arkaPlanAcik = true;
    cagrilar.add('arkaPlan');
    _durumuIzle();
  }

  @override
  Future<void> arkaPlanDurdur() async {
    _arkaPlanTercihi = false;
    _arkaPlanAcik = false;
    cagrilar.add('arkaPlanDurdur');
  }

  @override
  Future<void> gelenBaglantiAyarla(bool acik) async {
    _arkaPlanTercihi = acik;
    cagrilar.add('gelenBaglanti:$acik');
    if (acik) {
      arkaPlanBaslat();
    } else {
      await arkaPlanDurdur();
    }
  }

  @override
  Stream<HostOlay> get hostOlaylari => host.stream;
  @override
  Stream<IzleyiciOlay> kayitliBaglan({
    required String kimlik,
    required String ad,
  }) {
    cagrilar.add('kayitliBaglan:$kimlik');
    return izleyici.stream;
  }

  @override
  List<KayitliCihaz> kayitliCihazlar() => List.of(kayitli);
  @override
  void kayitliUnut(String kimlik) {
    cagrilar.add('unut:$kimlik');
    kayitli.removeWhere((k) => k.kimlik == kimlik);
  }

  @override
  List<KayitliCihaz> guvenilenCihazlar() => List.of(guvenilen);
  @override
  void guvenilenKaldir(String kimlik) {
    cagrilar.add('kaldir:$kimlik');
    guvenilen.removeWhere((k) => k.kimlik == kimlik);
  }

  final acikKimlikler = <String>{};
  @override
  Future<Set<String>> cevrimiciKimlikler() async => {
    ...acikKimlikler,
    ...kayitli.where((c) => c.acik).map((c) => c.kimlik),
    ...guvenilen.where((c) => c.acik).map((c) => c.kimlik),
  };
  void _adla(List<KayitliCihaz> liste, String kimlik, String ad) {
    final i = liste.indexWhere((c) => c.kimlik == kimlik);
    if (i < 0) return;
    final c = liste[i];
    liste[i] = KayitliCihaz(
      c.kimlik,
      ad.trim().isEmpty ? c.asilAd : ad.trim(),
      c.sonGorulme,
      asilAd: c.asilAd,
      acik: c.acik,
    );
  }

  @override
  void kayitliYenidenAdla(String kimlik, String ad) =>
      _adla(kayitli, kimlik, ad);
  @override
  void guvenilenYenidenAdla(String kimlik, String ad) =>
      _adla(guvenilen, kimlik, ad);

  HostOlay? _sonHazir, _bagli;
  bool _izleniyor = false;

  /// Gerçek motor gibi: sayfa sonradan açılırsa son durumu (bağlı oturum / geçerli kod) görür.
  void _durumuIzle() {
    if (_izleniyor) return;
    _izleniyor = true;
    host.stream.listen((o) {
      if (o.tur == 'hazir') _sonHazir = o;
      if (o.tur == 'baglandi') _bagli = o;
      if (o.tur == 'koptu') _bagli = null;
      if (o.tur == 'durdu') {
        _sonHazir = null;
        _bagli = null;
        _arkaPlanAcik = false;
      }
    }, onError: (Object _) {});
  }

  @override
  Stream<HostOlay> hostBaslat({
    required String ad,
    String parola = '',
    bool upnp = true,
    bool yeniKod = false,
  }) async* {
    _durumuIzle();
    _arkaPlanAcik = true;
    sonHostParola = parola;
    sonHostUpnp = upnp;
    yeniKodIstendi = yeniKod;
    cagrilar.add('hostBaslat:$ad');
    final son = _bagli ?? _sonHazir;
    if (son != null) yield son;
    yield* host.stream;
  }

  @override
  Future<void> hostKabul({
    required bool kontrol,
    bool pano = false,
    bool dosya = false,
    bool oyunKolu = false,
  }) async {
    sonPano = pano;
    sonDosyaIzni = dosya;
    sonOyunKolu = oyunKolu;
    cagrilar.add('kabul:$kontrol:$oyunKolu');
  }

  @override
  Future<void> hostRed() async => cagrilar.add('red');
  @override
  Future<void> hostKes() async => cagrilar.add('kes');
  @override
  Future<void> hostDurdur() async {
    cagrilar.add('durdur');
    if (!_arkaPlanTercihi) {
      await arkaPlanDurdur();
    }
  }

  @override
  Stream<IzleyiciOlay> baglan({
    required String kod,
    required String parola,
    required String ad,
  }) {
    sonKod = kod;
    sonParola = parola;
    cagrilar.add('baglan');
    // Gerçek motor gibi: hata akışa 'hata' olayı olarak gelir.
    if (baglanHatasi != null) {
      return Stream.value(
        IzleyiciOlay('hata', metin: hataMetni(baglanHatasi!)),
      );
    }
    return izleyici.stream;
  }

  @override
  void kareCizildi() => kareOnayi++;
  @override
  void izleyiciCanlandir() => cagrilar.add('izleyiciCanlandir');
  @override
  void izleyiciYenidenBaglan() => cagrilar.add('izleyiciYenidenBaglan');
  @override
  void girdi(Girdi g) => girdiler.add(g);
  @override
  void izleyiciKol(OyunKoluDurumu durum) => oyunKoluDurumlari.add(durum);
  @override
  Future<String?> dosyaSec({bool yalnizGorsel = false}) async {
    yalnizGorselSecildi = yalnizGorsel;
    return secilecekDosya;
  }

  @override
  Future<void> dosyaGonder(String yol) async => gonderilenDosyalar.add(yol);
  @override
  Future<void> izleyiciKapat() async => cagrilar.add('izleyiciKapat');
}
