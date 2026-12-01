import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:afudesk/pencere.dart';
import 'package:afudesk/tema.dart';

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
}
