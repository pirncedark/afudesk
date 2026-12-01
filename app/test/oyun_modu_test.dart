import 'dart:async';

import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/ana.dart';
import 'package:afudesk/sayfalar/oyun_modu.dart';
import 'package:afudesk/sayfalar/oyun_olcum.dart';
import 'package:afudesk/src/rust/api/oyun.dart';
import 'package:afudesk/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sahte_motor.dart';

class _OyunKoprusu implements RustLibApi {
  String? baslayan;
  @override
  Future<bool> crateApiOyunMoonlightKurulu() async => true;

  bool? servisCalisiyor;
  int baslatma = 0;
  @override
  Future<OyunBilgi> crateApiOyunOyunDurum() async => OyunBilgi(
    moonlightKurulu: true,
    sunshineKurulu: servisCalisiyor != null,
    sunshineYerel: false,
    servisCalisiyor: servisCalisiyor,
    kodlayicilar: const [],
  );
  @override
  Future<void> crateApiOyunSunshineBaslat() async {
    baslatma++;
    servisCalisiyor = true;
  }
  @override
  Future<String?> crateApiOyunOyunBaslat({
    required String hedef,
    required int genislik,
    required int yukseklik,
    required int fps,
    required String codec,
    int? bitrateKbps,
    required bool surround,
    required bool performansKatmani,
  }) async {
    baslayan = '$hedef/$genislik/$yukseklik/$fps/$codec/$bitrateKbps/$surround';
    katman = performansKatmani;
    return null;
  }

  bool? katman;
  @override
  Stream<OyunOlcum> crateApiOyunOyunOlcum({required String hedef}) =>
      const Stream.empty();
  @override
  Future<void> crateApiOyunOyunOlcumDurdur() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final kopru = _OyunKoprusu();
  setUpAll(() => RustLib.initMock(api: kopru));
  testWidgets('Oyun modu seçili cihazı açar, masaüstünü başlatmaz', (t) async {
    t.view.physicalSize = const Size(1100, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final motor = SahteMotor()
      ..kayitli.add(
        KayitliCihaz('ev-id', 'Oyun Bilgisayarı', DateTime.now(), acik: true),
      );
    await t.pumpWidget(MaterialApp(home: AnaSayfa(motor: motor)));
    await t.pump();
    expect(find.text('Oyun Modu'), findsWidgets);
    await t.tap(find.byKey(const Key('kayitli_oyun_0')));
    await t.pumpAndSettle();
    final ekran = t.widget<OyunModuSayfasi>(find.byType(OyunModuSayfasi));
    expect(ekran.hedef, 'ev-id');
    expect(ekran.cevrimici, isTrue);
    expect(
      motor.cagrilar.where((a) => a.startsWith('kayitliBaglan:')),
      isEmpty,
    );
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('kayitli_baglan_0')));
    await t.pump();
    expect(motor.cagrilar, contains('kayitliBaglan:ev-id'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Ana ekran Oyun Modu kartı tek cihazda doğrudan açar', (t) async {
    t.view.physicalSize = const Size(1100, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final motor = SahteMotor()
      ..kayitli.add(
        KayitliCihaz('ev-id', 'Oyun Bilgisayarı', DateTime.now(), acik: true),
      );
    await t.pumpWidget(MaterialApp(home: AnaSayfa(motor: motor)));
    await t.pump();
    await t.tap(find.byKey(const Key('secenek_oyun')));
    await t.pumpAndSettle();
    expect(t.widget<OyunModuSayfasi>(find.byType(OyunModuSayfasi)).hedef, 'ev-id');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Ana ekran Oyun Modu kartı cihaz yokken yönlendirir', (t) async {
    t.view.physicalSize = const Size(1100, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: AnaSayfa(motor: SahteMotor())));
    await t.pump();
    await t.tap(find.byKey(const Key('secenek_oyun')));
    await t.pump();
    expect(find.textContaining('Önce bir bilgisayara bağlan'), findsOneWidget);
    expect(find.byType(OyunModuSayfasi), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer',
    (t) async {
      t.view.physicalSize = const Size(1000, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        const MaterialApp(
          home: OyunModuSayfasi(
            hedef: 'ev-id',
            ad: 'Oyun Bilgisayarı',
            cevrimici: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('1920×1080'), findsOneWidget);
      expect(
        t.getBottomLeft(find.text('1920×1080')).dy,
        lessThan(t.getTopLeft(find.text('Başlat')).dy),
      );
      await t.tap(find.text('Gelişmiş'));
      await t.pumpAndSettle();
      await t.tap(find.text('Bitrate değerini seç'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField), '900');
      await t.tap(find.text('Başlat'));
      await t.pump();
      expect(find.text('0,5 ile 500 Mbps arasında gir.'), findsOneWidget);
      expect(kopru.baslayan, isNull);
      await t.enterText(find.byType(TextFormField), '50');
      await t.tap(find.text('Başlat'));
      await t.pump();
      expect(kopru.baslayan, 'ev-id/1920/1080/60/auto/50000/false');
      expect(kopru.katman, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine düğmesi yerel kurulum ekranını açar',
    (t) async {
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda Sunshine'));
      await t.pumpAndSettle();
      expect(find.text('Sunshine indir'), findsOneWidget);
      expect(find.text('Eşleştir'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine servisi durmuşken başlat düğmesi görünür ve servisi başlatır',
    (t) async {
      addTearDown(() => kopru.servisCalisiyor = null);
      kopru.servisCalisiyor = false;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda Sunshine'));
      await t.pumpAndSettle();
      expect(find.text('Sunshine’ı başlat'), findsOneWidget);
      await t.tap(find.text('Sunshine’ı başlat'));
      await t.pumpAndSettle();
      expect(kopru.baslatma, 1);
      expect(find.text('Servis çalışıyor'), findsOneWidget);
      expect(find.text('Sunshine’ı başlat'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine servisi çalışırken başlat düğmesi görünmez',
    (t) async {
      addTearDown(() => kopru.servisCalisiyor = null);
      kopru.servisCalisiyor = true;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda Sunshine'));
      await t.pumpAndSettle();
      expect(find.text('Servis çalışıyor'), findsOneWidget);
      expect(find.text('Sunshine’ı başlat'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Android kurulu Moonlight uygulamasını açar',
    (t) async {
      const kanal = MethodChannel('afudesk/oyun');
      final metotlar = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (
        c,
      ) async {
        metotlar.add(c.method);
        return true;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          kanal,
          null,
        ),
      );
      await t.pumpWidget(
        const MaterialApp(
          home: OyunModuSayfasi(hedef: 'ev', ad: 'Ev', cevrimici: true),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Başlat'));
      await t.pump();
      expect(metotlar, ['kurulu', 'baslat']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Ölçüm kartı gerçek akıştan değer gösterir; Ctrl+F gizler/gösterir',
    (t) async {
      t.view.physicalSize = const Size(1000, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final akis = StreamController<int?>();
      addTearDown(akis.close);
      final ayar = <String, String>{};
      await t.pumpWidget(
        MaterialApp(
          home: OyunModuSayfasi(
            hedef: 'ev-id',
            ad: 'Oyun Bilgisayarı',
            cevrimici: true,
            olcum: akis.stream,
            ayarOku: (a) async => ayar[a],
            ayarYaz: (a, d) async => ayar[a] = d,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('—'), findsOneWidget);
      expect(find.textContaining('hedef 60'), findsOneWidget);
      expect(find.textContaining('Ctrl+Alt+Shift+S'), findsOneWidget);
      akis.add(12);
      await t.pumpAndSettle();
      expect(find.text('12 ms'), findsOneWidget);
      expect(gecikmeRengi(12), isNot(gecikmeRengi(50)));
      expect(gecikmeRengi(50), isNot(gecikmeRengi(120)));

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(find.byType(OyunOlcumKarti), findsNothing);
      expect(ayar['oyunOlcumGorunur'], '0');

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(find.byType(OyunOlcumKarti), findsOneWidget);
      expect(ayar['oyunOlcumGorunur'], '1');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
