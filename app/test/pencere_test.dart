import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:afudesk/pencere.dart';
import 'package:afudesk/tema.dart';
import 'package:afudesk/hesap/hesap_sayfasi.dart';
import 'package:afudesk/hesap/hesap_servisi.dart';
import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/oturum.dart';
import 'package:afudesk/sayfalar/terminal_modu.dart';
import 'sahte_hesap_servisi.dart';
import 'sahte_motor.dart';

void main() {
  final cagrilar = <String>[];

  setUp(() {
    cagrilar.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('afudesk/pencere'), (
          c,
        ) async {
          cagrilar.add(c.method);
          return c.method == 'durum' ? false : null;
        });
  });

  tearDown(() {
    PencereKontrol.etkinMi = () => false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('afudesk/pencere'), null);
  });

  Widget uygulama() => MaterialApp(
    home: Scaffold(
      appBar: const GloryCamAppBar(title: Text('Ayarlar')),
      body: const SizedBox(),
    ),
  );

  testWidgets('Windows: bantta uc pencere dugmesi cizilir ve kanala gider', (
    tester,
  ) async {
    PencereKontrol.etkinMi = () => true;
    await tester.pumpWidget(uygulama());
    expect(find.byKey(const Key('pencere_kucult')), findsOneWidget);
    expect(find.byKey(const Key('pencere_buyut')), findsOneWidget);
    expect(find.byKey(const Key('pencere_kapat')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pencere_kucult')));
    await tester.tap(find.byKey(const Key('pencere_buyut')));
    await tester.tap(find.byKey(const Key('pencere_kapat')));
    await tester.pump();
    expect(cagrilar, containsAll(['kucult', 'buyut', 'kapat']));
  });

  testWidgets('Windows: bant bosluguna cift tik pencereyi buyutur', (
    tester,
  ) async {
    PencereKontrol.etkinMi = () => true;
    await tester.pumpWidget(uygulama());
    final nokta = tester.getCenter(find.byType(AppBar)) + const Offset(40, 0);
    await tester.tapAt(nokta);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(nokta);
    await tester.pump(const Duration(milliseconds: 400));
    expect(cagrilar, contains('buyut'));
  });

  testWidgets('Windows disinda pencere dugmesi yok', (tester) async {
    PencereKontrol.etkinMi = () => false;
    await tester.pumpWidget(uygulama());
    expect(find.byKey(const Key('pencere_kapat')), findsNothing);
    expect(cagrilar, isEmpty);
  });

  testWidgets('Windows terminal modunda pencere dugmeleri surukleme sarmali degil', (
    tester,
  ) async {
    PencereKontrol.etkinMi = () => true;
    void bos() {}
    await tester.pumpWidget(
      MaterialApp(
        home: TerminalModu(
          kare: null,
          yaziAlani: const SizedBox(height: 1),
          ctrl: false,
          klavyeAcik: false,
          kapat: bos,
          klavye: bos,
          ctrlDegistir: bos,
          kopyayiKes: bos,
          ctrlP: bos,
          yapistir: bos,
          tus: (_) {},
          basKonus: (_) {},
          konum: (_, _) {},
          fare: (_) {},
          kaydir: (_) {},
        ),
      ),
    );
    expect(
      find.ancestor(
        of: find.byType(PencereDugmeleri),
        matching: find.byType(PencereSurukle),
      ),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('pencere_kucult')));
    await tester.pump();
    expect(cagrilar, contains('kucult'));
  });

  testWidgets('Windows dar oturum penceresinde tasmasiz pencere dugmeleri gorunur', (
    tester,
  ) async {
    PencereKontrol.etkinMi = () => true;
    for (final genislik in [683.0, 420.0]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(genislik, 600);
      addTearDown(tester.view.reset);
      final m = SahteMotor();
      await tester.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true, ad: 'Masaustu-PC'));
      m.izleyici.add(IzleyiciOlay('istatistik', rttMs: 22, fps: 60));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final kapat = tester.getRect(find.byKey(const Key('pencere_kapat')));
      expect(kapat.right, lessThanOrEqualTo(genislik + 0.5));
      if (genislik < 640) {
        expect(find.byKey(const Key('oturum_daha_fazla')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Windows aktif baglanti seridi icerigi asagi itmez', (
    tester,
  ) async {
    PencereKontrol.etkinMi = () => true;
    final servis = SahteHesapServisi(
      cihazlar: const [Cihaz(id: 'ev', ad: 'Ev-PC', cevrimici: true)],
    );
    await servis.girisYap();
    await servis.baglan('ev');
    await tester.pumpWidget(
      MaterialApp(
        home: HesapBaglantiSeridi(
          servis: servis,
          child: const SizedBox.expand(key: Key('icerik')),
        ),
      ),
    );
    expect(tester.getTopLeft(find.byKey(const Key('icerik'))).dy, 0);
    expect(find.textContaining('Ev-PC'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('Ev-PC')).dy,
      greaterThan(tester.getTopLeft(find.byKey(const Key('icerik'))).dy),
    );
  });
}
