import 'dart:async';
import 'package:afudesk/hesap/gercek_hesap_servisi.dart';
import 'package:afudesk/hesap/hesap_servisi.dart';
import 'package:afudesk/hesap/oturum_kasasi.dart';
import 'package:afudesk/motor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Kasa implements OturumKasasi {
  String? veri = 'kayitli';
  bool yazHata = false;
  @override
  Future<String?> oku() async => veri;
  @override
  Future<void> yaz(String value) async {
    if (yazHata) throw StateError('kasa yazilamadi');
    veri = value;
  }

  @override
  Future<void> sil() async {
    veri = null;
  }
}

void main() {
  GercekHesapServisi olustur(
    _Kasa kasa,
    Future<String> Function(String, String) islem,
  ) => GercekHesapServisi(
    kasa: kasa,
    islem: islem,
    googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
    kes: () async {},
    hostOlaylari: const Stream<HostOlay>.empty(),
    platformGirisi: (nonce, {bool sessiz = false}) async => throw StateError('Sessiz olmalı'),
    tarayiciAc: (_) async => throw StateError('Sessiz olmalı'),
  );

  testWidgets(
    'yükleme ağ hatasında 5/10 saniye bekler ve sessizce toparlanır',
    (tester) async {
      final kasa = _Kasa();
      var deneme = 0;
      final servis = olustur(kasa, (op, _) async {
        expectSync(op, 'geriYukle');
        if (++deneme < 3) throw StateError('(G5)');
        return '{"ad":"Google hesabın","oturum":"yeni"}';
      });
      await servis.geriYukle();
      expect(servis.durum, 'Bağlanıyor…');
      expect(kasa.veri, 'kayitli');
      await tester.pump(const Duration(seconds: 5));
      await tester.idle();
      expect(deneme, 2);
      await tester.pump(const Duration(seconds: 9));
      expect(deneme, 2);
      await tester.pump(const Duration(seconds: 1));
      await tester.idle();
      expect(deneme, 3);
      expect(servis.hesap, isNotNull);
      expect(servis.durum, isNull);
      expect(kasa.veri, 'yeni');
      servis.dispose();
    },
  );

  testWidgets('elle giriş iptal edilince eski kayıt sessizce geri gelir', (tester) async {
    var deneme = 0;
    final servis = olustur(_Kasa(), (op, _) async {
      if (op == 'geriYukle') {
        if (++deneme == 1) throw StateError('(G5)');
        return '{"ad":"Eski"}';
      }
      if (op == 'baslat') throw StateError('(G1)');
      return '{}';
    });
    await servis.geriYukle();
    await expectLater(servis.girisYap(), throwsA(isA<HesapHatasi>()));
    await tester.pump(const Duration(seconds: 10));
    expect(servis.hesap?.ad, 'Eski');
    servis.dispose();
  });

  testWidgets('liste yenilemesi yeni oturumu yazdıktan sonra onaylar', (tester) async {
    final kasa = _Kasa();
    var onay = false;
    final servis = olustur(kasa, (op, veri) async {
      if (op == 'geriYukle') return '{"ad":"Eski"}';
      if (op == 'liste') return '{"cihazlar":[],"oturum":"yeni","kayitNo":3}';
      expect(op, 'kayitOnay');
      expect(kasa.veri, 'yeni');
      expect(veri, '3');
      onay = true;
      return '{}';
    });
    await servis.geriYukle();
    expect(await servis.bilgisayarlarim(), isEmpty);
    expect(onay, isTrue);
    servis.dispose();
  });

  testWidgets('heartbeat ağ hatasında hesabı korur ve yeniden dener', (
    tester,
  ) async {
    final kasa = _Kasa();
    var yenileme = 0;
    final servis = olustur(kasa, (op, _) async {
      if (op == 'yenile' && ++yenileme == 1) throw StateError('(G5)');
      return '{"ad":"Google hesabın","oturum":"yeni"}';
    });
    await servis.geriYukle();
    await tester.pump(const Duration(seconds: 60));
    expect(servis.hesap, isNotNull);
    expect(servis.durum, 'Bağlanıyor…');
    await tester.pump(const Duration(seconds: 5));
    expect(yenileme, 2);
    expect(servis.durum, isNull);
    servis.dispose();
  });

  testWidgets('yalnız G6 yeniden giriş ister, diğer hatalar kaydı korur', (
    tester,
  ) async {
    for (final kod in ['G2', 'G3', 'G4', 'G5', 'G6', 'G9']) {
      final kasa = _Kasa();
      final servis = olustur(kasa, (_, _) async => throw StateError('($kod)'));
      await servis.geriYukle();
      expect(kasa.veri, kod == 'G6' ? isNull : 'kayitli');
      expect(
        servis.durum,
        kod == 'G6'
            ? 'Google izni sona erdi. Yeniden bağlanmak için dokun.'
            : 'Bağlanıyor…',
      );
      servis.dispose();
    }
  });

  testWidgets('durdurma bekleyen sessiz denemeyi iptal eder', (tester) async {
    final kasa = _Kasa();
    var deneme = 0;
    final servis = olustur(kasa, (op, _) async {
      if (op == 'duraklat') return '{}';
      deneme++;
      throw StateError('(G5)');
    });
    await servis.geriYukle();
    await servis.duraklat();
    await tester.pump(const Duration(minutes: 10));
    expect(deneme, 1);
    expect(kasa.veri, 'kayitli');
    servis.dispose();
  });

  testWidgets('Android sessiz giriş hatasında bekleyen işlem iptal edilir', (
    tester,
  ) async {
    final kasa = _Kasa();
    final ops = <String>[];
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        ops.add(op);
        if (op == 'geriYukle') throw StateError('android_sessiz');
        if (op == 'baslat') return '{"nonce":"n"}';
        return '{}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async =>
          throw StateError('(G5)'),
      tarayiciAc: (_) async => false,
    );
    await servis.geriYukle();
    expect(ops, containsAllInOrder(['geriYukle', 'baslat', 'iptal']));
    servis.dispose();
  });

  testWidgets('Android heartbeat sessiz yenilemeyi androidYenile ile yapar', (
    tester,
  ) async {
    final kasa = _Kasa();
    final ops = <String>[];
    var sessizler = 0;
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        ops.add(op);
        if (op == 'yenile') throw StateError('android_sessiz');
        if (op == 'androidYenile') return '{"nonce":"n"}';
        return '{"ad":"Google hesabın","oturum":"yeni"}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async {
        if (sessiz) sessizler++;
        return {'idToken': 'x', 'accessToken': 'y', 'yenilenmis': true};
      },
      tarayiciAc: (_) async => false,
    );
    await servis.geriYukle();
    await tester.pump(const Duration(seconds: 60));
    await tester.idle();
    expect(sessizler, 1);
    expect(ops, containsAllInOrder(['yenile', 'androidYenile', 'tamamla']));
    expect(servis.hesap, isNotNull);
    servis.dispose();
  });

  test('HesapHatasi toString kullanici mesajini dondurur', () {
    const hata = HesapHatasi(GercekHesapServisi.sessizYenilemeHatasi);
    expect(hataMetni(hata), GercekHesapServisi.sessizYenilemeHatasi);
  });

  testWidgets('sessiz geriYukle surerken girisYap beklemeyi kesip girisi baslatir', (
    tester,
  ) async {
    final kasa = _Kasa();
    final sessizBekleme = Completer<Map<String, dynamic>>();
    final ops = <String>[];
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        ops.add(op);
        if (op == 'geriYukle') throw StateError('android_sessiz');
        if (op == 'baslat') return '{"nonce":"n-${ops.length}"}';
        if (op == 'tamamla') return '{"ad":"Google hesabın","eposta":"a@b.c","oturum":"yeni"}';
        return '{}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async {
        if (sessiz) return sessizBekleme.future;
        return {'idToken': 'tok', 'accessToken': 'acc'};
      },
      tarayiciAc: (_) async => false,
    );
    final arka = servis.geriYukle();
    await tester.pump();
    expect(servis.durum, 'Bağlanıyor…');

    await servis.girisYap();
    expect(servis.hesap?.eposta, 'a@b.c');
    expect(servis.durum, isNull);
    expect(ops, containsAllInOrder(['geriYukle', 'baslat', 'iptal', 'baslat', 'tamamla']));

    final tamamlaSayisi = ops.where((o) => o == 'tamamla').length;
    sessizBekleme.complete({'idToken': 'eski', 'accessToken': 'eski'});
    await arka;
    expect(ops.where((o) => o == 'tamamla').length, tamamlaSayisi);
    servis.dispose();
  });

  testWidgets('Android sessiz yenileme ucustayken girisYap platformIptal ile G9 almadan girer', (
    tester,
  ) async {
    final kasa = _Kasa();
    Completer<Map<String, dynamic>>? aktifSessiz;
    var iptalCagrildi = 0;
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        if (op == 'geriYukle') throw StateError('android_sessiz');
        if (op == 'baslat') return '{"nonce":"n-${DateTime.now().microsecondsSinceEpoch}"}';
        if (op == 'tamamla') return '{"ad":"Google hesabın","eposta":"u@x.y","oturum":"yeni"}';
        return '{}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformIptal: () async {
        iptalCagrildi++;
        final bekleyen = aktifSessiz;
        aktifSessiz = null;
        if (bekleyen != null && !bekleyen.isCompleted) {
          bekleyen.completeError(StateError('Google işlemi tamamlanamadı (G1)'));
        }
      },
      platformGirisi: (nonce, {bool sessiz = false}) async {
        if (aktifSessiz != null) {
          throw StateError('Google işlemi tamamlanamadı (G9), yeniden dene.');
        }
        if (sessiz) {
          aktifSessiz = Completer<Map<String, dynamic>>();
          return aktifSessiz!.future;
        }
        return {'idToken': 'tok', 'accessToken': 'acc'};
      },
      tarayiciAc: (_) async => false,
    );
    final arka = servis.geriYukle();
    await tester.pump();
    expect(aktifSessiz, isNotNull);

    await servis.girisYap();
    await arka;
    expect(iptalCagrildi, 1);
    expect(servis.hesap?.eposta, 'u@x.y');
    servis.dispose();
  });

  testWidgets('Windows geriYukle kilitte tamamlanirken girisYap hostu durdurmadan hesabi devralir', (
    tester,
  ) async {
    final kasa = _Kasa();
    final geriYukleKapisi = Completer<void>();
    var rustHesapAcik = false;
    final ops = <String>[];
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        ops.add(op);
        switch (op) {
          case 'geriYukle':
            await geriYukleKapisi.future;
            rustHesapAcik = true;
            return '{"ad":"Eski","eposta":"eski@x.y","oturum":"eski"}';
          case 'devral':
            rustHesapAcik = false;
            return '{}';
          case 'iptal':
            return '{}';
          case 'baslat':
            if (rustHesapAcik) {
              throw StateError('Google işlemi tamamlanamadı (G9), yeniden giriş yap.');
            }
            return '{"url":"https://accounts.google.com/o/oauth2"}';
          case 'tamamla':
            rustHesapAcik = true;
            return '{"ad":"Yeni","eposta":"yeni@x.y","oturum":"yeni"}';
          default:
            return '{}';
        }
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async =>
          throw StateError('Masaüstü'),
      tarayiciAc: (_) async => true,
    );
    final arka = servis.geriYukle();
    await tester.pump();

    final giris = servis.girisYap();
    await tester.pump();
    geriYukleKapisi.complete();
    await Future.wait([arka, giris]);

    expect(servis.hesap?.eposta, 'yeni@x.y');
    expect(ops, ['geriYukle', 'devral', 'baslat', 'tamamla']);
    servis.dispose();
  });

  testWidgets('surmekte olan geriYukle elle giris tarafindan devralinip iptal edilince sessizce tekrar gelir', (
    tester,
  ) async {
    final kasa = _Kasa();
    final kapi = Completer<void>();
    var deneme = 0;
    final servis = GercekHesapServisi(
      kasa: kasa,
      islem: (op, _) async {
        if (op == 'geriYukle') {
          if (++deneme == 1) {
            await kapi.future;
            return '{"ad":"Eski"}';
          }
          return '{"ad":"Eski","oturum":"yeni"}';
        }
        if (op == 'baslat') throw StateError('(G1)');
        return '{}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: const Stream<HostOlay>.empty(),
      platformGirisi: (nonce, {bool sessiz = false}) async =>
          throw StateError('Masaüstü'),
      tarayiciAc: (_) async => false,
    );
    final arka = servis.geriYukle();
    await tester.pump();
    final giris = expectLater(servis.girisYap(), throwsA(isA<HesapHatasi>()));
    await tester.pump();
    kapi.complete();
    await Future.wait([arka, giris]);
    expect(servis.hesap, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.idle();
    expect(servis.hesap?.ad, 'Eski');
    expect(kasa.veri, 'yeni');
    servis.dispose();
  });

  testWidgets('geriYukle kasa yazma hatasinda hostu durdurmadan devral ile geri alir', (
    tester,
  ) async {
    final kasa = _Kasa()..yazHata = true;
    final ops = <String>[];
    final servis = olustur(kasa, (op, _) async {
      ops.add(op);
      if (op == 'geriYukle') return '{"ad":"Eski","oturum":"yeni"}';
      return '{}';
    });
    await servis.geriYukle();
    expect(ops, ['geriYukle', 'devral']);
    expect(kasa.veri, 'kayitli');
    kasa.yazHata = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.idle();
    expect(servis.hesap?.ad, 'Eski');
    expect(kasa.veri, 'yeni');
    servis.dispose();
  });

  testWidgets('gecici kasa okuma hatasi G9 nabizda hesabi ve kasayi korur, G7 ise cikis yapar', (
    tester,
  ) async {
    final kasa = _Kasa();
    var yenileDeneme = 0;
    var cikisSayisi = 0;
    final servis = olustur(kasa, (op, _) async {
      if (op == 'yenile') {
        if (++yenileDeneme == 1) throw StateError('Google işlemi tamamlanamadı (G9)');
        return '{}';
      }
      if (op == 'cikis') {
        cikisSayisi++;
        return '{}';
      }
      return '{"ad":"Eski","oturum":"yeni"}';
    });
    await servis.geriYukle();
    await tester.pump(const Duration(seconds: 60));
    await tester.idle();
    expect(servis.hesap, isNotNull);
    expect(cikisSayisi, 0);
    expect(kasa.veri, 'yeni');
    await tester.pump(const Duration(seconds: 5));
    await tester.idle();
    expect(yenileDeneme, 2);
    expect(servis.durum, isNull);
    servis.dispose();

    final kasaG7 = _Kasa();
    final opsG7 = <String>[];
    final servisG7 = olustur(kasaG7, (op, _) async {
      opsG7.add(op);
      if (op == 'yenile') throw StateError('Google işlemi tamamlanamadı (G7)');
      return '{"ad":"Eski","oturum":"yeni"}';
    });
    await servisG7.geriYukle();
    await tester.pump(const Duration(seconds: 60));
    await tester.idle();
    expect(servisG7.hesap, isNull);
    expect(kasaG7.veri, isNull);
    expect(opsG7, contains('cikis'));
    expect(
      servisG7.durum,
      'Kaydedilmiş giriş bulunamadı. Yeniden bağlanmak için dokun.',
    );
    servisG7.dispose();
  });

  testWidgets('host hazir ve durdu olaylari ile acilis yarisi aninda nabiz gunceller', (
    tester,
  ) async {
    final host = StreamController<HostOlay>.broadcast(sync: true);
    final ops = <String>[];
    final servis = GercekHesapServisi(
      kasa: _Kasa(),
      islem: (op, _) async {
        ops.add(op);
        if (op == 'geriYukle') return '{"ad":"PC","erisim":false}';
        return '{}';
      },
      googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
      kes: () async {},
      hostOlaylari: host.stream,
      platformGirisi: (nonce, {bool sessiz = false}) async =>
          throw StateError('Masaüstü'),
      tarayiciAc: (_) async => false,
    );
    host.add(const HostOlay('hazir'));
    await servis.geriYukle();
    await tester.pump();
    expect(ops, ['geriYukle', 'yenile']);
    host.add(const HostOlay('durdu'));
    await tester.pump();
    expect(ops, ['geriYukle', 'yenile', 'yenile']);
    servis.dispose();
    await host.close();
  });

  testWidgets('girisYap sirasinda cikis yapilirsa sessiz geri yukleme yeniden planlanmaz', (
    tester,
  ) async {
    final kasa = _Kasa();
    final baslatKapisi = Completer<void>();
    var geriYukleSayisi = 0;
    final servis = olustur(kasa, (op, _) async {
      if (op == 'geriYukle') {
        geriYukleSayisi++;
        throw StateError('(G5)');
      }
      if (op == 'baslat') {
        await baslatKapisi.future;
        throw StateError('(G1)');
      }
      return '{}';
    });
    await servis.geriYukle();
    expect(geriYukleSayisi, 1);
    final giris = expectLater(servis.girisYap(), throwsA(isA<HesapHatasi>()));
    await tester.pump();
    await servis.cikisYap();
    baslatKapisi.complete();
    await giris;
    await tester.pump(const Duration(seconds: 20));
    expect(geriYukleSayisi, 1);
    expect(kasa.veri, isNull);
    servis.dispose();
  });

  testWidgets(
    'geriYukle yeniden deneme beklerken girisYap tarayici acamazsa kilit birakilip tekrar ve nabiz surer',
    (tester) async {
      final kasa = _Kasa();
      var geriYukleDeneme = 0;
      var yenileSayisi = 0;
      final servis = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          if (op == 'geriYukle') {
            if (++geriYukleDeneme == 1) throw StateError('(G5)');
            return '{"ad":"Eski","oturum":"yeni"}';
          }
          if (op == 'yenile') {
            yenileSayisi++;
            return '{}';
          }
          if (op == 'baslat') {
            return '{"url":"https://accounts.google.com/o/oauth2"}';
          }
          return '{}';
        },
        googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
        kes: () async {},
        hostOlaylari: const Stream<HostOlay>.empty(),
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => false,
      );

      // PC ağ yokken açılır → 5 sn yeniden deneme zamanlayıcısı kurulur.
      await servis.geriYukle();
      expect(geriYukleDeneme, 1);
      expect(servis.durum, 'Bağlanıyor…');

      // Dinleyici tam bildirim anında işlem kilidinin serbest olduğunu ve kilitlenmediğini doğrular.
      var bildirimAnindaYenidenDenenebilir = false;
      servis.addListener(() {
        if (servis.durum == 'Bağlanıyor…' && servis.hesap == null) {
          bildirimAnindaYenidenDenenebilir = true;
        }
      });

      // Kullanıcı bekleme sırasında elle Google girişine dokunur; tarayıcı açılamaz.
      await expectLater(
        servis.girisYap(),
        throwsA(
          isA<HesapHatasi>().having(
            (h) => h.mesaj,
            'mesaj',
            'Tarayıcı açılamadı, yeniden dene.',
          ),
        ),
      );
      expect(bildirimAnindaYenidenDenenebilir, isTrue);
      expect(kasa.veri, 'kayitli');

      // İkinci kez doğrudan giriş de işlem kilidinde takılı kalmamalı.
      await expectLater(servis.girisYap(), throwsA(isA<HesapHatasi>()));

      // Ağ geri geldiğinde kayıtlı oturum zamanlayıcıyla kurtarılır ve 60 sn nabzı çalışır.
      await tester.pump(const Duration(seconds: 20));
      await tester.idle();
      expect(geriYukleDeneme, 2);
      expect(servis.hesap?.ad, 'Eski');
      expect(servis.durum, isNull);
      expect(kasa.veri, 'yeni');

      await tester.pump(const Duration(seconds: 60));
      await tester.idle();
      expect(yenileSayisi, 1);
      servis.dispose();
    },
  );

  testWidgets(
    'dinleyici bildirim aninda geriYukle cagirsa bile girisYap kilidi onceden birakmis olur',
    (tester) async {
      final kasa = _Kasa();
      var geriYukleDeneme = 0;
      var iceridenGeriYuklendi = false;
      late GercekHesapServisi servis;
      servis = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          if (op == 'geriYukle') {
            if (++geriYukleDeneme == 1) throw StateError('(G5)');
            return '{"ad":"Kurtuldu","oturum":"yeni"}';
          }
          if (op == 'baslat') {
            return '{"url":"https://accounts.google.com/o/oauth2"}';
          }
          return '{}';
        },
        googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
        kes: () async {},
        hostOlaylari: const Stream<HostOlay>.empty(),
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => false,
      );

      await servis.geriYukle();
      servis.addListener(() {
        if (!iceridenGeriYuklendi &&
            servis.hesap == null &&
            servis.durum == 'Bağlanıyor…') {
          iceridenGeriYuklendi = true;
          unawaited(servis.geriYukle());
        }
      });

      await expectLater(servis.girisYap(), throwsA(isA<HesapHatasi>()));
      await tester.idle();
      expect(geriYukleDeneme, 2);
      expect(servis.hesap?.ad, 'Kurtuldu');
      servis.dispose();
    },
  );

  testWidgets(
    'duraklat sonrasinda yeniden giriste host baslatilir ve Drive nabzi erisimi acar',
    (tester) async {
      final kasa = _Kasa();
      final ops = <String>[];
      var baslatSayisi = 0;
      var durdurSayisi = 0;
      final kodAcilan = <bool>[];
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (k) async => null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) => kodAcilan.add(acik),
        hostDurdurIslemi: () async {
          durdurSayisi++;
        },
        hostKesIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          baslatSayisi++;
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );
      final servis = GercekHesapServisi(
        kasa: kasa,
        islem: (op, _) async {
          ops.add(op);
          if (op == 'geriYukle') return '{"ad":"PC","erisim":true,"oturum":"yeni"}';
          if (op == 'baslat') return '{"url":"https://accounts.google.com/o/oauth2"}';
          if (op == 'tamamla') {
            return '{"ad":"PC","erisim":false,"oturum":"yeni2"}';
          }
          return '{}';
        },
        googleBaglan: (_) => const Stream<IzleyiciOlay>.empty(),
        kes: () async {
          await motor.hostKes();
        },
        hostDuraklat: motor.arkaPlanDuraklat,
        hostBaslat: motor.arkaPlanBaslat,
        hostOlaylari: motor.hostOlaylari,
        platformGirisi: (nonce, {bool sessiz = false}) async =>
            throw StateError('Masaüstü'),
        tarayiciAc: (_) async => true,
      );

      motor.arkaPlanBaslat();
      akislar[0].add(const HostOlay('hazir', kod: 'eski-kod', parola: '1', erisim: 'x'));
      await servis.geriYukle();
      await tester.pump();
      expect(motor.arkaPlanAcik, isTrue);
      expect(baslatSayisi, 1);

      // Duraklat host'u durdurur ve motor durumunu sıfırlar, tercihi korur.
      await servis.duraklat();
      await tester.pump();
      expect(servis.hesap, isNull);
      expect(motor.arkaPlanAcik, isFalse);
      expect(durdurSayisi, 1);

      // Uygulamayı kapatmadan yeniden giriş: tercih açıksa arka plan host'u tekrar başlar.
      ops.clear();
      await servis.girisYap();
      expect(servis.hesap, isNotNull);
      expect(baslatSayisi, 2);
      expect(motor.arkaPlanAcik, isTrue);

      // Host hazır olunca tamamla sırasında erisim=false olsa da Drive nabzı hemen yenilenir.
      akislar[1].add(const HostOlay('hazir', kod: 'yeni-kod', parola: '2', erisim: 'x'));
      await tester.pump();
      expect(ops, contains('yenile'));

      // Tekrar duraklatılıp Kodla bağlantı açıldığında ölü _sonHazir dönmez, yeni host başlar.
      await servis.duraklat();
      await tester.pump();
      expect(motor.arkaPlanAcik, isFalse);
      expect(durdurSayisi, 2);

      final kodlar = <String>[];
      final ekranAbonelik = motor.hostBaslat(ad: 'TEST-PC').listen((o) {
        if (o.tur == 'hazir') kodlar.add(o.kod);
      });
      await tester.pump();
      expect(baslatSayisi, 3);
      expect(kodlar, isEmpty);
      akislar[2].add(const HostOlay('hazir', kod: 'kod-3', parola: '3', erisim: 'x'));
      await tester.pump();
      expect(kodlar, ['kod-3']);
      unawaited(ekranAbonelik.cancel());
      await motor.hostDurdur();
      // Gelen bağlantı tercihi kapalıysa duraklat sonrası girişte host başlatılmaz.
      await motor.gelenBaglantiAyarla(false);
      await servis.girisYap();
      expect(baslatSayisi, 3);
      expect(motor.arkaPlanAcik, isFalse);

      servis.dispose();
      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(motor.dispose());
      await tester.pump();
    },
  );
}
