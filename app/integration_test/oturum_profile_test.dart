// Oturum (uzak ekran) ve terminal ekranını gerçek motorda, `flutter drive --profile`
// ile assert'ler kapalıyken çizer. 1.10.19'daki beyaz ekran yalnız bu koşulda
// görünüyordu (ui.Image.debugDisposed release/profile'da hata fırlatır).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/oturum.dart';
import 'package:afudesk/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/oturum_yasam_dongusu_test.dart' as yasam;
import '../test/sahte_motor.dart';

final _kok = GlobalKey();

Uint8List _desen(int g, int y) {
  final b = Uint8List(g * y * 4);
  for (var i = 0; i < g * y; i++) {
    final x = i % g, s = i ~/ g;
    b[i * 4] = (x * 255 ~/ g);
    b[i * 4 + 1] = (s * 255 ~/ y);
    b[i * 4 + 2] = 140;
    b[i * 4 + 3] = 255;
  }
  return b;
}

Future<void> _bekle(WidgetTester t, Key k) async {
  for (var i = 0; i < 200 && find.byKey(k).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _kaydet(WidgetTester t, String ad) async {
  late Uint8List png;
  late int renkSayisi;
  await t.runAsync(() async {
    final sinir = _kok.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await sinir.toImage(pixelRatio: 1);
    final ham = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    renkSayisi = ham!.buffer.asUint32List().toSet().length;
    png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    img.dispose();
  });
  File('../docs/ekranlar_profile/$ad.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(png);
  debugPrint('EKRAN $ad renk=$renkSayisi');
  expect(renkSayisi, greaterThan(50), reason: '$ad düz/beyaz çizildi');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('profile: oturum ve terminal ekranı çizilir', (t) async {
    await t.binding.setSurfaceSize(const Size(412, 892));
    final m = SahteMotor()..dokunmatik = true;
    await t.pumpWidget(RepaintBoundary(
      key: _kok,
      child: MaterialApp(theme: afuTema(), home: OturumSayfasi(motor: m)),
    ));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
    await t.pump();
    await t.runAsync(() async => m.izleyici.add(
        IzleyiciOlay('kare', genislik: 1280, yukseklik: 720, rgba: _desen(1280, 720))));
    await _bekle(t, const Key('oturum_kare'));
    expect(find.byKey(const Key('oturum_kare')), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    await _kaydet(t, '1_oturum_telefon');

    await t.tap(find.byKey(const Key('oturum_terminal')));
    m.izleyici.add(IzleyiciOlay('terminal_liste',
        metin: '[{"id":42,"baslik":"Kod","uygulama":"PowerShell"}]'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await _kaydet(t, '2_terminal_liste');
    await t.tap(find.text('Kod').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    m.izleyici.add(IzleyiciOlay('terminal_durum', metin: 'acik'));
    await t.pump();
    await t.runAsync(() async => m.izleyici.add(
        IzleyiciOlay('kare', genislik: 400, yukseklik: 800, rgba: _desen(400, 800))));
    await _bekle(t, const Key('terminal_kare'));
    expect(find.byKey(const Key('terminal_kare')), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    await _kaydet(t, '3_terminal');
    await t.pumpWidget(const SizedBox.shrink());
  });

  // Birim testlerindeki yaşam döngüsü senaryoları (arka plan -> ön plan) profile modda.
  yasam.main();
}
