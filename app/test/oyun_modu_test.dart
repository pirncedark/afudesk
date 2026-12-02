import 'dart:async';

import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/ana.dart';
import 'package:afudesk/sayfalar/oyun_modu.dart';
import 'package:afudesk/sayfalar/oyun_olcum.dart';
import 'package:afudesk/src/rust/api/oyun.dart';
import 'package:afudesk/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart' show AnyhowException;
import 'package:flutter_test/flutter_test.dart';

import 'sahte_motor.dart';

class _OyunKoprusu implements RustLibApi {
  String? baslayan;
  @override
  Future<bool> crateApiOyunMoonlightKurulu() async => true;

  bool? servisCalisiyor;
  bool sunshineYerel = false;
  bool kimlikHazir = true;
  String? pinHatasi;
  @override
  Future<String?> crateApiOyunSunshinePin({required String pin, required String cihaz}) async => pinHatasi;
  int kurulum = 0;
  Completer<void>? indirme;
  @override
  Future<void> crateApiOyunSunshineKur() async {
    kurulum++;
    await indirme?.future;
    servisCalisiyor = true;
    sunshineYerel = true;
    kimlikHazir = true;
  }

  int baslatma = 0;
  // >0: servis sunshineBaslat'tan sonra bu kadar durum sorgusu sonra ayağa kalkar.
  int gecKalkis = 0;
  int _beklenen = 0;
  Object? baslatHatasi;
  @override
  Future<OyunBilgi> crateApiOyunOyunDurum() async {
    if (_beklenen > 0 && --_beklenen == 0) servisCalisiyor = true;
    return _bilgi();
  }

  OyunBilgi _bilgi() => OyunBilgi(
    kurulumSurumu: 'v-test',
    moonlightKurulu: true,
    sunshineKurulu: servisCalisiyor != null,
    sunshineYerel: sunshineYerel,
    sunshineKimlikHazir: kimlikHazir,
    servisCalisiyor: servisCalisiyor,
    kodlayicilar: const [],
  );
  @override
  Future<void> crateApiOyunSunshineBaslat() async {
    baslatma++;
    if (baslatHatasi != null) throw baslatHatasi!;
    if (gecKalkis > 0) {
      _beklenen = gecKalkis;
    } else {
      servisCalisiyor = true;
    }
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
  Stream<OyunOlcum> crateApiOyunOyunOlcum({
    required String hedef,
    required int oturumNo,
  }) {
    acilanOturumlar.add(oturumNo);
    return const Stream.empty();
  }

  final acilanOturumlar = <int>[];
  final durdurulanOturumlar = <int>[];
  @override
  Future<void> crateApiOyunOyunOlcumDurdur({required int oturumNo}) async {
    durdurulanOturumlar.add(oturumNo);
  }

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
    'Kurulum sürümü Gelişmiş bölümünde görünür ve ana düğme yayını hazırlar',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
      });
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SunshineDugmesi())));
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      expect(find.text('Elle indir'), findsNothing);
      await t.tap(find.text('Gelişmiş'));
      await t.pumpAndSettle();
      expect(find.text('v-test'), findsOneWidget);
      expect(find.text('Elle indir'), findsOneWidget);
      final once = kopru.kurulum;
      await t.tap(find.text('Oyun yayınını hazırla'));
      await t.pumpAndSettle();
      expect(kopru.kurulum, once + 1);
      expect(find.text('Hazır'), findsOneWidget);
      expect(find.text('Eşleştir'), findsOneWidget);
      expect(find.text('Servis çalışıyor'), findsNothing);
      expect(find.textContaining('Gelişmiş bölümündeki'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Kurulum beklerken düğme kilitlenir ve hata sonrası açılır',
    (t) async {
      final bekleme = Completer<void>();
      kopru.indirme = bekleme;
      addTearDown(() {
        kopru.indirme = null;
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
      });
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SunshineDugmesi())));
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      await t.tap(find.text('Oyun yayınını hazırla'));
      await t.pump();
      expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      bekleme.completeError(Exception('MSI'));
      await t.pumpAndSettle();
      expect(find.text('Oyun yayını hazırlanamadı, yeniden dene.'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
      final iptal = Completer<void>();
      kopru.indirme = iptal;
      await t.tap(find.text('Oyun yayınını hazırla'));
      await t.pump();
      iptal.completeError(
        AnyhowException('Kurulum iptal edildi, hazır olduğunda yeniden dene.'),
      );
      await t.pumpAndSettle();
      expect(
        find.text('Kurulum iptal edildi, hazır olduğunda yeniden dene.'),
        findsOneWidget,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine servisi durmuşken başlat düğmesi görünür ve servisi başlatır',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
      });
      kopru.servisCalisiyor = false;
      kopru.sunshineYerel = true;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      expect(find.text('Sunshine’ı başlat'), findsOneWidget);
      await t.tap(find.text('Sunshine’ı başlat'));
      await t.pumpAndSettle();
      expect(kopru.baslatma, 1);
      expect(find.text('Hazır'), findsOneWidget);
      expect(find.text('Sunshine’ı başlat'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine servisi geç ayağa kalkarsa bekleme boyunca düğme kapalı kalır',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
        kopru.gecKalkis = 0;
      });
      kopru.servisCalisiyor = false;
      kopru.sunshineYerel = true;
      kopru.gecKalkis = 3;
      final onceki = kopru.baslatma;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      await t.tap(find.text('Sunshine’ı başlat'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      // Bekleme turlarında düğme devre dışı: ikinci UAC/yenileme döngüsü açılamaz.
      final dugme = find.ancestor(
        of: find.byType(CircularProgressIndicator),
        matching: find.byType(FilledButton),
      );
      expect(dugme, findsOneWidget);
      expect(t.widget<FilledButton>(dugme).onPressed, isNull);
      await t.pumpAndSettle();
      expect(kopru.baslatma, onceki + 1);
      expect(find.text('Hazır'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Sunshine başlatma UAC iptali hata metnini gösterir',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
        kopru.baslatHatasi = null;
      });
      kopru.servisCalisiyor = false;
      kopru.sunshineYerel = true;
      kopru.baslatHatasi = Exception('Başlatma iptal edildi.');
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      await t.tap(find.text('Sunshine’ı başlat'));
      await t.pumpAndSettle();
      expect(find.text('Başlatma iptal edildi.'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Gösterge gizliyken ölçüm açılmaz; açılınca oturum no ile açılır, kapanınca durur',
    (t) async {
      final ayar = <String, String>{'oyunOlcumGorunur': '0'};
      final acilan = kopru.acilanOturumlar.length;
      final durdurulan = kopru.durdurulanOturumlar.length;
      await t.pumpWidget(
        MaterialApp(
          home: OyunModuSayfasi(
            hedef: 'ev-id',
            ad: 'Oyun Bilgisayarı',
            cevrimici: true,
            ayarOku: (a) async => ayar[a],
            ayarYaz: (a, d) async => ayar[a] = d,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(kopru.acilanOturumlar.length, acilan);

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(kopru.acilanOturumlar.length, acilan + 1);
      final no = kopru.acilanOturumlar.last;

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(kopru.durdurulanOturumlar.length, durdurulan + 1);
      expect(kopru.durdurulanOturumlar.last, no);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Çok cihazda Oyun Modu alt sayfası kaydırılır ve cihaz seçilir',
    (t) async {
      t.view.physicalSize = const Size(1100, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final motor = SahteMotor();
      for (var i = 0; i < 9; i++) {
        motor.kayitli.add(
          KayitliCihaz('id$i', 'Bilgisayar $i', DateTime.now(), acik: true),
        );
      }
      await t.pumpWidget(MaterialApp(home: AnaSayfa(motor: motor)));
      await t.pump();
      await t.tap(find.byKey(const Key('secenek_oyun')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Hangi bilgisayarda oynayacaksın?'), findsOneWidget);
      final son = find.text('Bilgisayar 8').last;
      await t.ensureVisible(son);
      await t.pumpAndSettle();
      await t.tap(son);
      await t.pumpAndSettle();
      expect(t.widget<OyunModuSayfasi>(find.byType(OyunModuSayfasi)).hedef, 'id8');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'Sunshine servisi çalışırken başlat düğmesi görünmez',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
      });
      kopru.servisCalisiyor = true;
      kopru.sunshineYerel = true;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      expect(find.text('Hazır'), findsOneWidget);
      expect(find.text('Servis çalışıyor'), findsNothing);
      expect(find.text('Sunshine’ı başlat'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Kimlik yoksa hazırlatır, PIN reddedilirse tekrar hazırlatır', (t) async {
    kopru.servisCalisiyor = true;
    kopru.sunshineYerel = true;
    kopru.kimlikHazir = false;
    addTearDown(() {
      kopru.servisCalisiyor = null;
      kopru.sunshineYerel = false;
      kopru.kimlikHazir = true;
      kopru.pinHatasi = null;
    });
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SunshineDugmesi())));
    await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
    await t.pumpAndSettle();
    expect(find.text('Oyun yayınını hazırla'), findsOneWidget);
    expect(find.text('Eşleştir'), findsNothing);
    await t.tap(find.text('Oyun yayınını hazırla'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('Moonlight PIN’i'), findsOneWidget);
    expect(find.text('Cihaz adı (isteğe bağlı)'), findsOneWidget);
    expect(find.text('Sunshine kullanıcı adı'), findsNothing);
    expect(find.text('Sunshine parolası'), findsNothing);

    await t.enterText(find.byType(TextField).first, '1234');
    await t.ensureVisible(find.text('Eşleştir'));
    await t.tap(find.text('Eşleştir'));
    await t.pumpAndSettle();
    expect(find.text('PIN gönderildi, Moonlight’tan devam et.'), findsOneWidget);

    await t.enterText(find.byType(TextField).first, '1234');
    kopru.pinHatasi = 'Oyun yayınını yeniden hazırla.';
    await t.ensureVisible(find.text('Eşleştir'));
    await t.tap(find.text('Eşleştir'));
    await t.pumpAndSettle();
    expect(find.text('Oyun yayınını yeniden hazırla.'), findsOneWidget);
    expect(find.text('Oyun yayınını hazırla'), findsOneWidget);
    expect(find.text('Eşleştir'), findsNothing);

    kopru.pinHatasi = null;
    await t.tap(find.text('Oyun yayınını hazırla'));
    await t.pumpAndSettle();
    expect(find.text('Hazır'), findsOneWidget);
    expect(find.text('Eşleştir'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'Kurulu ama yerel olmayan Sunshine için hazırla düğmesi görünür, teknik yönlendirme çıkmaz',
    (t) async {
      addTearDown(() {
        kopru.servisCalisiyor = null;
        kopru.sunshineYerel = false;
      });
      kopru.servisCalisiyor = true;
      kopru.sunshineYerel = false;
      final once = kopru.kurulum;
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SunshineDugmesi())),
      );
      await t.tap(find.byTooltip('Bu bilgisayarda oyun yayını'));
      await t.pumpAndSettle();
      expect(find.text('Oyun yayınını hazırla'), findsOneWidget);
      expect(find.text('Servis çalışıyor'), findsNothing);
      expect(find.text('Hazır'), findsNothing);
      expect(find.text('Eşleştir'), findsNothing);
      expect(find.textContaining('Gelişmiş bölümündeki'), findsNothing);
      await t.tap(find.text('Oyun yayınını hazırla'));
      await t.pumpAndSettle();
      expect(kopru.kurulum, once + 1);
      expect(find.text('Oyun yayınını hazırla'), findsNothing);
      expect(find.text('Hazır'), findsOneWidget);
      expect(find.text('Eşleştir'), findsOneWidget);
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
