import 'dart:async';

import 'package:afudesk/motor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('RustMotor dispose olay akışını kapatır ve yinelemeye dayanıklıdır', () async {
    final motor = RustMotor();
    var kapandi = false;
    final abonelik = motor.hostOlaylari.listen(
      (_) {},
      onDone: () => kapandi = true,
    );

    await motor.dispose();
    await motor.dispose();
    motor.arkaPlanBaslat();

    expect(kapandi, isTrue);
    await abonelik.cancel();
  });

  test('RustMotor gelenBaglantiHazir kapali kaydini yukleyince arka plani acmaz', () async {
    final depo = <String, String>{};
    final ilk = RustMotor(
      ayarOku: (k) async => depo[k],
      ayarYaz: (k, v) async => depo[k] = v,
    );
    await ilk.gelenBaglantiAyarla(false);
    expect(depo['gelenBaglantiHazir'], 'false');
    expect(ilk.arkaPlanAcik, isFalse);
    await ilk.dispose();

    final ikinci = RustMotor(
      ayarOku: (k) async => depo[k],
      ayarYaz: (k, v) async => depo[k] = v,
    );
    await ikinci.cihazAdiYukle();
    ikinci.arkaPlanBaslat();
    expect(ikinci.arkaPlanAcik, isFalse);
    await ikinci.dispose();
  });

  testWidgets(
    'RustMotor acilis hata olayindan sonra geri cekilmeli olarak yeniden baslatir ve durdurunca iptal eder',
    (tester) async {
      var baslatSayisi = 0;
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        hostKodAcIslemi: ({required acik}) {},
        hostDurdurIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          baslatSayisi++;
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );
      final olaylar = <HostOlay>[];
      final abonelik = motor.hostOlaylari.listen(olaylar.add);

      motor.arkaPlanBaslat();
      expect(baslatSayisi, 1);
      expect(motor.arkaPlanAcik, isTrue);

      // 1. deneme hata ile biter -> 5 sn bekleme kurulur.
      akislar[0].add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      unawaited(akislar[0].close());
      await tester.pump();
      expect(motor.arkaPlanAcik, isFalse);

      await tester.pump(const Duration(seconds: 4));
      expect(baslatSayisi, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(baslatSayisi, 2);

      // 2. deneme de hata -> 10 sn geri cekilme.
      akislar[1].add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      unawaited(akislar[1].close());
      await tester.pump();
      expect(motor.arkaPlanAcik, isFalse);

      await tester.pump(const Duration(seconds: 9));
      expect(baslatSayisi, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(baslatSayisi, 3);

      // 3. deneme hazir olur -> arka plan yeniden acik.
      akislar[2].add(const HostOlay('hazir', kod: 'kod-3', parola: 'p', erisim: 'x'));
      await tester.pump();
      expect(motor.arkaPlanAcik, isTrue);
      expect(olaylar.last.tur, 'hazir');

      // Tekrar hata olursa ve duraklatilirsa bekleyen zamanlayici iptal edilir.
      akislar[2].add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      unawaited(akislar[2].close());
      await tester.pump();
      expect(motor.arkaPlanAcik, isFalse);
      await motor.arkaPlanDuraklat();
      await tester.pump(const Duration(minutes: 10));
      expect(baslatSayisi, 3);

      unawaited(abonelik.cancel());
      unawaited(motor.dispose());
      await tester.pump();
    },
  );

  testWidgets(
    'RustMotor hostDurdur tamamlanmadan acilan ikinci hostBaslat cagrisini siraya alir',
    (tester) async {
      final durdurKapisi = Completer<void>();
      final adimlar = <String>[];
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (k) async => k == 'gelenBaglantiHazir' ? 'false' : null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) => adimlar.add('kod:$acik'),
        hostDurdurIslemi: () async {
          adimlar.add('durdur:basladi');
          await durdurKapisi.future;
          adimlar.add('durdur:bitti');
        },
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          adimlar.add('baslat:$ad');
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          c.onListen = () => c.add(const HostOlay('hazir', kod: 'k', parola: 'p'));
          return c.stream;
        },
      );
      await motor.cihazAdiYukle();
      expect(motor.arkaPlanAcik, isFalse);

      final s1 = motor.hostBaslat(ad: 'TEST-PC').listen((_) {});
      await tester.pump();
      unawaited(motor.hostDurdur());
      await tester.pump();
      expect(adimlar, contains('durdur:basladi'));

      final baslatOncesi = adimlar.where((a) => a.startsWith('baslat:')).length;
      final s2 = motor.hostBaslat(ad: 'TEST-PC').listen((_) {});
      await tester.pump();
      expect(
        adimlar.where((a) => a.startsWith('baslat:')).length,
        baslatOncesi,
        reason: 'Onceki hostDurdur bitmeden yeni hostBaslat gonderilmemeli',
      );

      durdurKapisi.complete();
      await tester.pumpAndSettle();
      expect(adimlar.indexOf('durdur:bitti'), lessThan(adimlar.lastIndexOf('baslat:TEST-PC')));
      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(s1.cancel());
      unawaited(s2.cancel());
      unawaited(motor.dispose());
      await tester.pump();
    },
  );

  testWidgets(
    'RustMotor arkaPlanDuraklat tercihi korur ve hizli kapat-ac tercihini bozmaz',
    (tester) async {
      final yazKapisi = Completer<void>();
      final depo = <String, String>{};
      var baslatSayisi = 0;
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (k) async => depo[k],
        ayarYaz: (k, v) async {
          if (k == 'gelenBaglantiHazir' && v == 'false' && !yazKapisi.isCompleted) {
            await yazKapisi.future;
          }
          depo[k] = v;
        },
        hostKodAcIslemi: ({required acik}) {},
        hostDurdurIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          baslatSayisi++;
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          c.onListen = () => c.add(HostOlay('hazir', kod: 'kod-$baslatSayisi', parola: 'p'));
          return c.stream;
        },
      );

      motor.arkaPlanBaslat();
      await tester.pump();
      expect(motor.arkaPlanAcik, isTrue);
      expect(baslatSayisi, 1);

      await motor.arkaPlanDuraklat();
      expect(motor.arkaPlanAcik, isFalse);
      // Tercih korundugu icin arkaPlanBaslat yeniden baslatabilir.
      motor.arkaPlanBaslat();
      await tester.pump();
      expect(motor.arkaPlanAcik, isTrue);
      expect(baslatSayisi, 2);

      // Hizli kapat-ac: false yazisi gecikse de son secim true kazanir.
      final kapatma = motor.gelenBaglantiAyarla(false);
      final acma = motor.gelenBaglantiAyarla(true);
      yazKapisi.complete();
      await Future.wait([kapatma, acma]);
      await tester.pump();
      expect(motor.arkaPlanAcik, isTrue);
      expect(depo['gelenBaglantiHazir'], 'true');

      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(motor.dispose());
      await tester.pump();
    },
  );

  testWidgets(
    'RustMotor gelen baglanti kapaliyken hata sonrasi hostDurdur KOD_ACIK bayragini sifirlar',
    (tester) async {
      final kodAcilan = <bool>[];
      var durdurSayisi = 0;
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (k) async => k == 'gelenBaglantiHazir' ? 'false' : null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) => kodAcilan.add(acik),
        hostDurdurIslemi: () async {
          durdurSayisi++;
        },
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );
      await motor.cihazAdiYukle();
      expect(motor.arkaPlanTercihi, isFalse);

      final abonelik = motor.hostBaslat(ad: 'TEST-PC').listen((_) {});
      await tester.pump();
      expect(kodAcilan, [true]);

      akislar.single.add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      await tester.pump();
      expect(motor.arkaPlanAcik, isFalse);

      await motor.hostDurdur();
      expect(kodAcilan.last, isFalse);
      expect(durdurSayisi, 1);

      unawaited(abonelik.cancel());
      unawaited(akislar.single.close());
      unawaited(motor.dispose());
      await tester.pump();
    },
  );

  testWidgets(
    'RustMotor Baglanti ver acikken arkaPlanDuraklat sonrasi hostDurdur yeniden deneme kurmaz',
    (tester) async {
      var baslatSayisi = 0;
      final kodAcilan = <bool>[];
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (_) async => null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) => kodAcilan.add(acik),
        hostDurdurIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          baslatSayisi++;
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );

      final abonelik = motor.hostBaslat(ad: 'TEST-PC').listen((_) {});
      await tester.pump();
      expect(baslatSayisi, 1);
      akislar[0].add(const HostOlay('hazir', kod: 'kod-1', parola: 'p', erisim: 'x'));
      await tester.pump();

      await motor.arkaPlanDuraklat();
      expect(motor.arkaPlanAcik, isFalse);
      expect(motor.arkaPlanTercihi, isTrue);

      unawaited(abonelik.cancel());
      await motor.hostDurdur();
      expect(kodAcilan.last, isFalse);

      await tester.pump(const Duration(minutes: 10));
      expect(baslatSayisi, 1);
      expect(motor.arkaPlanAcik, isFalse);

      // Duraklatma arkaPlanBaslat ile kalkinca hata sonrasi tekrar planlanabilir.
      motor.arkaPlanBaslat();
      await tester.pump();
      expect(baslatSayisi, 2);
      akislar[1].add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(baslatSayisi, 3);

      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(motor.dispose());
      await tester.pump();
    },
  );

  testWidgets(
    'RustMotor yeniden deneme beklerken arkaPlanTercihi true kalir, gelenBaglantiAyarla(false) ile iptal olur',
    (tester) async {
      var baslatSayisi = 0;
      final depo = <String, String>{};
      final akislar = <StreamController<HostOlay>>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (k) async => depo[k],
        ayarYaz: (k, v) async => depo[k] = v,
        hostKodAcIslemi: ({required acik}) {},
        hostDurdurIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          baslatSayisi++;
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );

      motor.arkaPlanBaslat();
      await tester.pump();
      akislar[0].add(const HostOlay('hata', metin: 'Ağ bağlantısı bulunamadı.'));
      await tester.pump();

      expect(motor.arkaPlanAcik, isFalse);
      expect(motor.arkaPlanTercihi, isTrue);

      await motor.gelenBaglantiAyarla(false);
      expect(motor.arkaPlanTercihi, isFalse);
      expect(depo['gelenBaglantiHazir'], 'false');
      await tester.pump(const Duration(minutes: 10));
      expect(baslatSayisi, 1);

      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(motor.dispose());
      await tester.pump();
    },
  );
  testWidgets(
    'RustMotor arkaPlanDuraklat bitmeden hostBaslat acilirsa gecikmis durdu olayi yayinlanmaz',
    (tester) async {
      final durdurKapisi = Completer<void>();
      final akislar = <StreamController<HostOlay>>[];
      final olaylar = <String>[];
      final motor = RustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (_) async => null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) {},
        hostDurdurIslemi: () => durdurKapisi.future,
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );
      final abonelik = motor.hostOlaylari.listen((o) => olaylar.add(o.tur));

      motor.arkaPlanBaslat();
      await tester.pump();
      final durdur = motor.arkaPlanDuraklat();
      await tester.pump();
      final ekran = motor.hostBaslat(ad: 'TEST-PC').listen((_) {});
      await tester.pump();

      durdurKapisi.complete();
      await durdur;
      await tester.pump();
      expect(olaylar, isNot(contains('durdu')));

      akislar.last.add(const HostOlay('hazir', kod: 'k2', parola: 'p'));
      await tester.pump();
      expect(olaylar, contains('hazir'));

      for (final c in akislar) {
        unawaited(c.close());
      }
      unawaited(abonelik.cancel());
      unawaited(ekran.cancel());
      unawaited(motor.dispose());
      await tester.pump();
    },
  );
}
