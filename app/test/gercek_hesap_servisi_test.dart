import 'dart:async';
import 'package:afudesk/hesap/gercek_hesap_servisi.dart';
import 'package:afudesk/hesap/oturum_kasasi.dart';
import 'package:afudesk/motor.dart';
import 'package:flutter_test/flutter_test.dart';

class _SahteKasa implements OturumKasasi {
  String? sifreli;
  @override
  Future<String?> oku() async => sifreli;
  @override
  Future<void> yaz(String veri) async {
    sifreli = veri;
  }

  @override
  Future<void> sil() async {
    sifreli = null;
  }
}

void main() {
  late StreamController<HostOlay> host;
  late StreamController<IzleyiciOlay> viewer;
  late GercekHesapServisi servis;
  late List<String> islemler;
  late int kesildi;
  late int izleyiciKesildi;
  Completer<void>? listeKapisi;

  setUp(() {
    host = StreamController<HostOlay>.broadcast(sync: true);
    viewer = StreamController<IzleyiciOlay>();
    islemler = [];
    kesildi = 0;
    izleyiciKesildi = 0;
    listeKapisi = null;
    servis = GercekHesapServisi(
      islem: (op, data) async {
        islemler.add(op);
        return switch (op) {
          'baslat' => '{"url":"https://accounts.google.com/"}',
          'tamamla' => '{"ad":"Google hesabın"}',
          'liste' => await () async {
            await listeKapisi?.future;
            return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
          }(),
          _ => '{}',
        };
      },
      googleBaglan: (id) {
        expect(id, 'ev');
        return viewer.stream;
      },
      kes: () async {
        kesildi++;
      },
      izleyiciKes: () async {
        izleyiciKesildi++;
      },
      hostOlaylari: host.stream,
      platformGirisi: (nonce, {bool sessiz = false}) async =>
          throw StateError('Masaüstü tarayıcı kullanır'),
      tarayiciAc: (_) async => true,
    );
  });

  tearDown(() async {
    servis.dispose();
    await host.close();
  });

  test('gerçek adaptör giriş ve Drive listesini köprüden alır', () async {
    await servis.girisYap();
    expect(servis.hesap, isNotNull);
    expect((await servis.bilgisayarlarim()).single.ad, 'Ev');
    expect(islemler, ['baslat', 'tamamla', 'liste']);
  });

  test('Android sessiz yenileme gerekirse liste bir kez yenilenip tekrarlanır', () async {
    final ops = <String>[];
    var listeDenemesi = 0;
    final s = GercekHesapServisi(
      islem: (op, data) async {
        ops.add(op);
        switch (op) {
          case 'baslat' || 'androidYenile':
            return '{"nonce":"n"}';
          case 'tamamla':
            return '{"ad":"Google hesabın"}';
          case 'liste':
            if (listeDenemesi++ == 0) throw StateError('android_sessiz');
            return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
          default:
            return '{}';
        }
      },
      googleBaglan: (_) => const Stream.empty(),
      kes: () async {},
      hostOlaylari: const Stream.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async => {'idToken': 'x'},
      tarayiciAc: (_) async => true,
    );
    addTearDown(s.dispose);
    await s.girisYap();
    expect((await s.bilgisayarlarim()).single.ad, 'Ev');
    expect(ops, ['baslat', 'tamamla', 'liste', 'androidYenile', 'tamamla', 'liste']);
  });

  GercekHesapServisi sessizServis(
    List<String> ops,
    Stream<IzleyiciOlay> Function(String) baglanti, {
    Completer<void>? yenilemeKapisi,
  }) => GercekHesapServisi(
    islem: (op, data) async {
      ops.add(op);
      switch (op) {
        case 'baslat' || 'androidYenile':
          if (op == 'androidYenile') await yenilemeKapisi?.future;
          if (op == 'androidYenile' &&
              ops.where((o) => o == 'androidYenile').length > 1 &&
              yenilemeKapisi != null) {
            throw StateError('sign-in pending');
          }
          return '{"nonce":"n"}';
        case 'tamamla':
          return '{"ad":"Google hesabın"}';
        case 'liste':
          if (yenilemeKapisi != null &&
              ops.where((o) => o == 'liste').length <= 2) {
            throw StateError('android_sessiz');
          }
          return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
        default:
          return '{}';
      }
    },
    googleBaglan: baglanti,
    kes: () async {},
    hostOlaylari: const Stream.empty(),
    platformGirisi: (nonce, {bool sessiz = false}) async => {'idToken': 'x'},
    tarayiciAc: (_) async => true,
  );

  test('eşzamanlı sessiz yenilemeler tek androidYenile çağrısında birleşir', () async {
    final ops = <String>[];
    final kapi = Completer<void>();
    final s = sessizServis(ops, (_) => const Stream.empty(), yenilemeKapisi: kapi);
    addTearDown(s.dispose);
    await s.girisYap();
    final a = s.bilgisayarlarim();
    final b = s.bilgisayarlarim();
    await Future<void>.delayed(Duration.zero);
    kapi.complete();
    expect((await a).single.ad, 'Ev');
    expect((await b).single.ad, 'Ev');
    expect(ops.where((o) => o == 'androidYenile').length, 1);
  });

  test('bağlanırken android_sessiz hatası sessiz yenilenip bir kez tekrarlanır', () async {
    final ops = <String>[];
    var deneme = 0;
    final s = sessizServis(ops, (_) {
      deneme++;
      return deneme == 1
          ? Stream.value(IzleyiciOlay('hata', metin: 'android_sessiz'))
          : Stream.value(IzleyiciOlay('kabul'));
    });
    addTearDown(s.dispose);
    await s.girisYap();
    // liste ilk iki cagrida sessiz ister; bir kez isinmasi icin onceden cagir.
    await s.bilgisayarlarim();
    final olaylar = <String>[];
    StreamSubscription<IzleyiciOlay>? abone;
    s.oturumAc = (cihaz, ac, {required terminalleBasla}) {
      abone = ac().listen((o) => olaylar.add(o.tur));
    };
    await s.baglan('ev');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(deneme, 2);
    expect(olaylar, ['kabul']);
    expect(ops.where((o) => o == 'androidYenile').length, 1);
    await abone!.cancel();
  });

  test('host durunca gelen cihaz listeden ve yayindan kalkar', () async {
    host.add(const HostOlay('baglandi', ad: 'Telefon'));
    final yayin = servis.aktifBaglantilar.first;
    host.add(const HostOlay('durdu'));
    expect(servis.baglantilar, isEmpty);
    expect(await yayin, isEmpty);
  });

  test('duraklat siradaki kasa silmeyi iptal etmez', () async {
    final kasa = _SahteKasa()..sifreli = 'eski';
    final s = GercekHesapServisi(
      kasa: kasa,
      islem: servis.islem,
      kes: servis.kes,
      googleBaglan: servis.googleBaglan,
      hostOlaylari: host.stream,
      platformGirisi: servis.platformGirisi,
      tarayiciAc: servis.tarayiciAc,
    );
    addTearDown(s.dispose);
    await Future.wait([s.cikisYap(), s.duraklat()]);
    expect(await kasa.oku(), isNull);
    expect(islemler, contains('cikis'));
  });

  test('platform silme hatasi bildirilir ve cikis yeniden denenebilir', () async {
    var deneme = 0;
    final hata = StateError('depo');
    final s = GercekHesapServisi(
      islem: servis.islem,
      kes: servis.kes,
      googleBaglan: servis.googleBaglan,
      hostOlaylari: host.stream,
      platformGirisi: servis.platformGirisi,
      platformCikis: () async {
        if (++deneme == 1) throw hata;
      },
      tarayiciAc: servis.tarayiciAc,
    );
    addTearDown(s.dispose);
    await s.girisYap();
    await expectLater(s.cikisYap(), throwsA(same(hata)));
    expect(kesildi, 1);
    expect(islemler.last, 'cikis');
    expect(s.hesap, isNotNull);
    expect(s.uzaktanErisim, isFalse);
    await s.cikisYap();
    expect(deneme, 2);
    expect(s.hesap, isNull);
  });

  test('gelen bağlantı şeridi gerçek kopma olayına kadar kalır', () async {
    host.add(const HostOlay('baglandi', ad: 'Telefon'));
    expect(servis.baglantilar.single.ad, 'Telefon');
    await servis.baglantiyiKes();
    expect(kesildi, 1);
    expect(servis.baglantilar.single.ad, 'Telefon');
    host.add(const HostOlay('koptu'));
    expect(servis.baglantilar, isEmpty);
  });

  test(
    'giden bağlantı yalnız kabulden sonra görünür ve akış bitince temizlenir',
    () async {
      await servis.girisYap();
      StreamSubscription<IzleyiciOlay>? subscription;
      servis.oturumAc = (cihaz, ac, {required terminalleBasla}) {
        expect(terminalleBasla, isFalse);
        subscription = ac().listen((_) {});
      };
      await servis.baglan('ev');
      expect(servis.baglantilar, isEmpty);
      viewer.add(IzleyiciOlay('kabul'));
      await Future<void>.delayed(Duration.zero);
      expect(servis.baglantilar.single.id, 'ev');
      await viewer.close();
      await Future<void>.delayed(Duration.zero);
      expect(servis.baglantilar, isEmpty);
      await subscription!.cancel();
    },
  );

  test('otomatik yeniden denemede yalnız giden izleyici kapatılır', () async {
    await servis.girisYap();
    StreamSubscription<IzleyiciOlay>? subscription;
    servis.oturumAc = (cihaz, ac, {required terminalleBasla}) {
      subscription = ac().listen((_) {});
    };
    await servis.baglan('ev');
    viewer.add(IzleyiciOlay('yeniden'));
    await Future<void>.delayed(Duration.zero);
    expect(izleyiciKesildi, 1);
    expect(kesildi, 0, reason: 'gelen bağlantı (host) düşürülmemeli');
    await subscription!.cancel();
  });

  test('bilgisayar listesi beklenirken çıkış yapılırsa bağlantı kurulmaz', () async {
    await servis.girisYap();
    var acildi = false;
    servis.oturumAc = (cihaz, ac, {required terminalleBasla}) => acildi = true;
    listeKapisi = Completer<void>();
    final baglanma = servis.baglan('ev');
    await servis.cikisYap();
    listeKapisi!.complete();
    await baglanma;
    expect(acildi, isFalse);
  });

  test('çıkış çekirdek yetkisini kaldırır ve bağlantıyı keser', () async {
    await servis.girisYap();
    await servis.cikisYap();
    expect(servis.hesap, isNull);
    expect(islemler.last, 'cikis');
    expect(kesildi, 1);
  });

  test('yenileme uçuştayken çıkış yapılırsa oturum dirilmez', () async {
    final ops = <String>[];
    final kapi = Completer<void>();
    final s = sessizServis(ops, (_) => const Stream.empty(), yenilemeKapisi: kapi);
    addTearDown(s.dispose);
    await s.girisYap();
    final liste = s.bilgisayarlarim().then<Object?>((_) => null, onError: (Object e) => e);
    await Future<void>.delayed(Duration.zero);
    await s.cikisYap();
    kapi.complete();
    await liste;
    expect(s.hesap, isNull);
    expect(ops.where((o) => o == 'liste').length, 1);
  });

  test('kurtarılamayan android_sessiz kullanıcıya Türkçe mesaj olarak gider', () async {
    final s = GercekHesapServisi(
      islem: (op, data) async {
        if (op == 'androidYenile') throw StateError('yenilenemedi');
        if (op == 'liste') return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
        return op == 'baslat' ? '{"nonce":"n"}' : '{"ad":"Google hesabın"}';
      },
      googleBaglan: (_) =>
          Stream.value(IzleyiciOlay('hata', metin: 'android_sessiz')),
      kes: () async {},
      hostOlaylari: const Stream.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async => {'idToken': 'x'},
      tarayiciAc: (_) async => true,
    );
    addTearDown(s.dispose);
    await s.girisYap();
    final metinler = <String>[];
    StreamSubscription<IzleyiciOlay>? abone;
    s.oturumAc = (cihaz, ac, {required terminalleBasla}) {
      abone = ac().listen((o) => metinler.add(o.metin));
    };
    await s.baglan('ev');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(metinler, [GercekHesapServisi.sessizYenilemeHatasi]);
    await abone!.cancel();
  });

  test('kanit_yenile olayı arayüze sızmadan kanıt penceresiyle yenilemeyi tetikler', () async {
    final yenileVerileri = <String>[];
    final akis = StreamController<IzleyiciOlay>();
    final s = GercekHesapServisi(
      islem: (op, data) async {
        if (op == 'liste') return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
        if (op == 'yenile') {
          yenileVerileri.add(data);
          return '{}';
        }
        return op == 'baslat' ? '{"url":"https://accounts.google.com"}' : '{"ad":"Google hesabın"}';
      },
      googleBaglan: (_) => akis.stream,
      kes: () async {},
      hostOlaylari: const Stream.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async => {'idToken': 'x'},
      tarayiciAc: (_) async => true,
    );
    addTearDown(s.dispose);
    await s.girisYap();
    final turler = <String>[];
    StreamSubscription<IzleyiciOlay>? abone;
    s.oturumAc = (cihaz, ac, {required terminalleBasla}) {
      abone = ac().listen((o) => turler.add(o.tur));
    };
    await s.baglan('ev');
    akis.add(IzleyiciOlay('kabul', kontrol: true));
    akis.add(IzleyiciOlay('kanit_yenile'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(yenileVerileri, ['kanit']);
    expect(turler, ['kabul']);
    await akis.close();
    await abone!.cancel();
  });

  test(
    'G6 cikisinda Drive kaldir surerken yeni girisYap baslarsa eski finally yeni oturumu kesmez ve tokeni silmez',
    () async {
      final kasa = _SahteKasa();
      final h = StreamController<HostOlay>.broadcast(sync: true);
      final v = StreamController<IzleyiciOlay>();
      final cikisKapisi = Completer<void>();
      var kesSayisi = 0;
      var platformCikisSayisi = 0;
      var girisNo = 0;
      var yenileHata = true;
      final s = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          switch (op) {
            case 'baslat':
              return '{"url":"https://accounts.google.com/"}';
            case 'tamamla':
              girisNo++;
              return '{"ad":"Google hesabın","oturum":"token-$girisNo"}';
            case 'liste':
              return '[{"id":"ev","ad":"Ev","cevrimici":true}]';
            case 'yenile':
              if (yenileHata) throw StateError('Google izni sona erdi (G6)');
              return '{}';
            case 'cikis':
              await cikisKapisi.future;
              return '{}';
            default:
              return '{}';
          }
        },
        googleBaglan: (_) => v.stream,
        kes: () async {
          kesSayisi++;
        },
        platformCikis: () async {
          platformCikisSayisi++;
        },
        hostOlaylari: h.stream,
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(() async {
        s.dispose();
        await v.close();
        await h.close();
      });

      await s.girisYap();
      expect(kasa.sifreli, 'token-1');

      // Drive kaldir (cikis) beklemedeyken yeni giris + aktif baglanti tamamlanir.
      h.add(const HostOlay('hazir'));
      await Future<void>.delayed(Duration.zero);
      expect(s.hesap, isNull);
      expect(kasa.sifreli, isNull);
      expect(kesSayisi, 1);
      expect(platformCikisSayisi, 1);

      yenileHata = false;
      await s.girisYap();
      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-2');
      StreamSubscription<IzleyiciOlay>? abone;
      s.oturumAc = (_, ac, {required terminalleBasla}) {
        abone = ac().listen((_) {});
      };
      await s.baglan('ev');
      v.add(IzleyiciOlay('kabul'));
      await Future<void>.delayed(Duration.zero);
      expect(s.baglantilar.single.id, 'ev');

      // Eski cikis islemi tamamlaninca yeni oturum, baglanti, kasa ve durum korunur.
      cikisKapisi.complete();
      await Future<void>.delayed(Duration.zero);
      expect(kesSayisi, 1);
      expect(platformCikisSayisi, 1);
      expect(kasa.sifreli, 'token-2');
      expect(s.hesap, isNotNull);
      expect(s.durum, isNull);
      expect(s.baglantilar.single.id, 'ev');
      await v.close();
      await abone!.cancel();
    },
  );

  test(
    'G7 cikisinda Drive kaldir hata ile biterken girisYap ucustaysa durum uzerine yazilmaz ve normal G7 mesaji calisir',
    () async {
      final kasa = _SahteKasa();
      final h = StreamController<HostOlay>.broadcast(sync: true);
      final cikisKapisi = Completer<void>();
      final tamamlaKapisi = Completer<void>();
      var kesSayisi = 0;
      var platformCikisSayisi = 0;
      var girisNo = 0;
      final s = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          switch (op) {
            case 'baslat':
              return '{"url":"https://accounts.google.com/"}';
            case 'tamamla':
              girisNo++;
              if (girisNo == 2) await tamamlaKapisi.future;
              return '{"ad":"Google hesabın","oturum":"token-$girisNo"}';
            case 'yenile':
              throw StateError('Kayit yok (G7)');
            case 'cikis':
              await cikisKapisi.future;
              throw StateError('Drive offline');
            default:
              return '{}';
          }
        },
        googleBaglan: (_) => const Stream.empty(),
        kes: () async {
          kesSayisi++;
        },
        platformCikis: () async {
          platformCikisSayisi++;
        },
        hostOlaylari: h.stream,
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(() async {
        s.dispose();
        await h.close();
      });

      await s.girisYap();
      h.add(const HostOlay('hazir'));
      await Future<void>.delayed(Duration.zero);

      final yeniGiris = s.girisYap();
      await Future<void>.delayed(Duration.zero);
      cikisKapisi.complete();
      await Future<void>.delayed(Duration.zero);

      expect(kesSayisi, 1);
      expect(platformCikisSayisi, 1);
      expect(s.durum, isNull);

      tamamlaKapisi.complete();
      await yeniGiris;
      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-2');
      expect(s.durum, isNull);

      // Yalniz normal (yaris olmayan) G7 cikisinda yeniden giris mesaji atanir.
      final h2 = StreamController<HostOlay>.broadcast(sync: true);
      final s2 = GercekHesapServisi(
        kasa: _SahteKasa(),
        islem: (op, _) async {
          if (op == 'baslat') return '{"url":"https://accounts.google.com/"}';
          if (op == 'tamamla') return '{"ad":"Google hesabın","oturum":"t"}';
          if (op == 'yenile') throw StateError('Kayit yok (G7)');
          return '{}';
        },
        googleBaglan: (_) => const Stream.empty(),
        kes: () async {},
        hostOlaylari: h2.stream,
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(() async {
        s2.dispose();
        await h2.close();
      });
      await s2.girisYap();
      h2.add(const HostOlay('hazir'));
      await Future<void>.delayed(Duration.zero);
      expect(s2.hesap, isNull);
      expect(
        s2.durum,
        'Kaydedilmiş giriş bulunamadı. Yeniden bağlanmak için dokun.',
      );
    },
  );
  test(
    'yerel cikis temizligi beklenirken girisYap baslatilirsa cikis atlanmaz ve G9 olmaz',
    () async {
      final kasa = _SahteKasa();
      final platformKapisi = Completer<void>();
      final kesKapisi = Completer<void>();
      var rustHesapAcik = false;
      var girisNo = 0;
      final ops = <String>[];
      final s = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          ops.add(op);
          switch (op) {
            case 'baslat':
              if (rustHesapAcik) {
                throw StateError('Google işlemi tamamlanamadı (G9), yeniden giriş yap.');
              }
              return '{"url":"https://accounts.google.com/"}';
            case 'tamamla':
              girisNo++;
              rustHesapAcik = true;
              return '{"ad":"Google hesabın","oturum":"token-$girisNo"}';
            case 'cikis':
              rustHesapAcik = false;
              return '{}';
            default:
              return '{}';
          }
        },
        googleBaglan: (_) => const Stream.empty(),
        kes: () async {
          if (girisNo == 1 && !kesKapisi.isCompleted) {
            await kesKapisi.future;
          }
        },
        platformCikis: () async {
          if (girisNo == 1 && !platformKapisi.isCompleted) {
            await platformKapisi.future;
          }
        },
        hostOlaylari: const Stream.empty(),
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(s.dispose);

      await s.girisYap();
      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-1');

      final cikis = s.cikisYap();
      await Future<void>.delayed(Duration.zero);
      expect(s.hesap, isNull);
      expect(ops.where((o) => o == 'cikis'), isEmpty);

      final giris = s.girisYap();
      await Future<void>.delayed(Duration.zero);
      expect(ops.where((o) => o == 'baslat').length, 1);

      platformKapisi.complete();
      await Future<void>.delayed(Duration.zero);
      expect(ops.where((o) => o == 'baslat').length, 1);

      kesKapisi.complete();
      await Future.wait([cikis, giris]);

      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-2');
      expect(ops, ['baslat', 'tamamla', 'cikis', 'baslat', 'tamamla']);
    },
  );

  test(
    'G6 cikisinda yerel kes beklenirken girisYap baslarsa cikis yine cagrilir ve G9 vermez',
    () async {
      final kasa = _SahteKasa();
      final h = StreamController<HostOlay>.broadcast(sync: true);
      final kesKapisi = Completer<void>();
      final cikisKapisi = Completer<void>();
      var rustHesapAcik = false;
      var girisNo = 0;
      var yenileHata = true;
      final ops = <String>[];
      final s = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          ops.add(op);
          switch (op) {
            case 'baslat':
              if (rustHesapAcik) {
                throw StateError('Google işlemi tamamlanamadı (G9), yeniden giriş yap.');
              }
              return '{"url":"https://accounts.google.com/"}';
            case 'tamamla':
              girisNo++;
              rustHesapAcik = true;
              return '{"ad":"Google hesabın","oturum":"token-$girisNo"}';
            case 'yenile':
              if (yenileHata) throw StateError('Google izni sona erdi (G6)');
              return '{}';
            case 'cikis':
              rustHesapAcik = false;
              await cikisKapisi.future;
              return '{}';
            default:
              return '{}';
          }
        },
        googleBaglan: (_) => const Stream.empty(),
        kes: () async {
          if (!kesKapisi.isCompleted) await kesKapisi.future;
        },
        hostOlaylari: h.stream,
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(() async {
        s.dispose();
        await h.close();
      });

      await s.girisYap();
      h.add(const HostOlay('hazir'));
      await Future<void>.delayed(Duration.zero);
      expect(s.hesap, isNull);

      yenileHata = false;
      final giris = s.girisYap();
      await Future<void>.delayed(Duration.zero);
      kesKapisi.complete();
      await giris;

      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-2');
      expect(ops.indexOf('cikis'), lessThan(ops.lastIndexOf('baslat')));

      cikisKapisi.complete();
      await Future<void>.delayed(Duration.zero);
      expect(s.hesap, isNotNull);
      expect(kasa.sifreli, 'token-2');
      expect(s.durum, isNull);
    },
  );

  test(
    'yerel cikis temizligi beklenirken araya duraklat girerse girisYap acilmaz ama cikis cagrilir',
    () async {
      final kasa = _SahteKasa();
      final kesKapisi = Completer<void>();
      var hostBaslatSayisi = 0;
      final ops = <String>[];
      final s = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          ops.add(op);
          if (op == 'baslat') return '{"url":"https://accounts.google.com/"}';
          if (op == 'tamamla') return '{"ad":"Google hesabın","oturum":"token-1"}';
          return '{}';
        },
        googleBaglan: (_) => const Stream.empty(),
        kes: () async {
          if (!kesKapisi.isCompleted) await kesKapisi.future;
        },
        hostBaslat: () => hostBaslatSayisi++,
        hostOlaylari: const Stream.empty(),
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );
      addTearDown(s.dispose);

      await s.girisYap();
      expect(hostBaslatSayisi, 1);

      final cikis = s.cikisYap();
      await Future<void>.delayed(Duration.zero);
      final giris = s.girisYap();
      await Future<void>.delayed(Duration.zero);

      final duraklat = s.duraklat();
      kesKapisi.complete();
      await Future.wait([cikis, giris, duraklat]);

      expect(s.hesap, isNull);
      expect(hostBaslatSayisi, 1);
      expect(ops, contains('cikis'));
      expect(
        s.durum,
        'Bağlantılar durduruldu; devam etmek için uygulamayı yeniden aç.',
      );
    },
  );
}
