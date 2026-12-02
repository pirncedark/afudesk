import 'dart:async';
import 'package:afudesk/hesap/gercek_hesap_servisi.dart';
import 'package:afudesk/hesap/hesap_servisi.dart';
import 'package:afudesk/hesap/oturum_kasasi.dart';
import 'package:afudesk/motor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Kasa implements OturumKasasi {
  String? veri = 'kayitli';
  @override
  Future<String?> oku() async => veri;
  @override
  Future<void> yaz(String value) async {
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

  testWidgets('Windows geriYukle kilitte tamamlanirken girisYap duraklat ile G9 kilidini onler', (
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
          case 'duraklat':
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
    expect(ops, ['geriYukle', 'duraklat', 'baslat', 'tamamla']);
    servis.dispose();
  });
}
