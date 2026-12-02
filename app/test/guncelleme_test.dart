import 'dart:convert';
import 'dart:io';

import 'package:afudesk/guncelleme.dart';
import 'package:afudesk/bilesenler/guncelle_karti.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:afudesk/sayfalar/ayarlar.dart';

class SahteGuncelleyici extends Guncelleyici {
  Guncelleme? sonuc;
  int kontroller = 0;
  Object? hata;
  Object? kontrolHatasi;
  @override
  Future<String> surum() async => '1.6.0';
  @override
  Future<Guncelleme?> kontrol() async {
    kontroller++;
    if (kontrolHatasi != null) throw kontrolHatasi!;
    return sonuc;
  }

  @override
  Future<void> kur(Guncelleme g, void Function(double) ilerleme) async {
    if (hata != null) throw hata!;
  }
}

void main() {
  final yeni = Guncelleme(
    'v1.7.0',
    Uri.parse('https://github.com/paket'),
    Uri.parse('https://github.com/ozet'),
    100,
  );
  testWidgets('Acilista ve gunde bir kontrol eder, geri donuste tekrarlamaz', (
    tester,
  ) async {
    final servis = SahteGuncelleyici();
    await tester.pumpWidget(
      MaterialApp(home: GuncelleKarti(servis: servis, automaticCheck: true)),
    );
    await tester.pumpAndSettle();
    expect(servis.kontroller, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(servis.kontroller, 1);
    await tester.pump(const Duration(hours: 23));
    expect(servis.kontroller, 1);
    await tester.pump(const Duration(hours: 1));
    await tester.pumpAndSettle();
    expect(servis.kontroller, 2);
    guncellemeKontrolIstegi.value++;
    await tester.pumpAndSettle();
    expect(servis.kontroller, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(days: 1));
    expect(servis.kontroller, 3);
  });
  testWidgets('Açılışta kontrol kapalıysa otomatik denetim yapılmaz', (
    tester,
  ) async {
    final servis = SahteGuncelleyici();
    await tester.pumpWidget(
      MaterialApp(home: GuncelleKarti(servis: servis, automaticCheck: false)),
    );
    await tester.pumpAndSettle();
    expect(servis.kontroller, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Bes dakika sonra donuste yeni yayin karti gorunur', (
    tester,
  ) async {
    final servis = SahteGuncelleyici();
    await tester.pumpWidget(MaterialApp(home: GuncelleKarti(servis: servis)));
    await tester.pumpAndSettle();
    servis.sonuc = yeni;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(minutes: 4, seconds: 59));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(servis.kontroller, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(servis.kontroller, 2);
    expect(find.byKey(const Key('guncelle_karti')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(minutes: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(servis.kontroller, 2);
  });
  testWidgets('Ag hatasi sonraki donuste yeniden denenir ve Guncelle gorunur', (
    tester,
  ) async {
    final servis = SahteGuncelleyici()..kontrolHatasi = Exception('ag yok');
    await tester.pumpWidget(
      MaterialApp(home: GuncelleKarti(servis: servis, ayarDugmesi: true)),
    );
    await tester.pumpAndSettle();
    expect(servis.kontroller, 1);
    servis.kontrolHatasi = null;
    servis.sonuc = yeni;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(servis.kontroller, 2);
    expect(find.widgetWithText(TextButton, 'Güncelle'), findsOneWidget);
    expect(find.byIcon(Icons.system_update), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Hesap ekranindaki Guncelle dugmesi Ayarlar acar', (
    tester,
  ) async {
    final servis = SahteGuncelleyici()..sonuc = yeni;
    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/ayarlar': (_) => const Scaffold(body: Text('Guncelleme ayarlari')),
        },
        home: Scaffold(
          appBar: AppBar(
            actions: [GuncelleKarti(servis: servis, ayarDugmesi: true)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Güncelle'));
    await tester.pumpAndSettle();
    expect(find.text('Guncelleme ayarlari'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('1.8.0 surumu yalniz daha eski surumlere onerilir', () {
    expect(yeniSurum('v1.8.0', '1.7.0+8'), isTrue);
    expect(yeniSurum('v1.8.0', '1.8.0+9'), isFalse);
    expect(yeniSurum('v1.8.0', '1.9.0'), isFalse);
    expect(yeniSurum('v1.8.0-rc.1', '1.7.0'), isFalse);
  });
  test('releases/latest JSON Android paketini ve ozetini ayristirir', () {
    final json =
        jsonDecode('''{
      "tag_name": "v1.8.0", "draft": false, "prerelease": false,
      "assets": [
        {"name": "AfuDesk-windows-x64.zip", "size": 200,
         "browser_download_url": "https://github.com/pirncedark/afudesk/releases/download/v1.8.0/AfuDesk-windows-x64.zip"},
        {"name": "AfuDesk-android.apk", "size": 123456,
         "browser_download_url": "https://github.com/pirncedark/afudesk/releases/download/v1.8.0/AfuDesk-android.apk"},
        {"name": "AfuDesk-android.apk.sha256", "size": 86,
         "browser_download_url": "https://github.com/pirncedark/afudesk/releases/download/v1.8.0/AfuDesk-android.apk.sha256"}
      ]
    }''')
            as Map<String, dynamic>;
    final g = Guncelleme.yayindan(json, '1.7.0+8', 'AfuDesk-android.apk')!;
    expect(g.surum, 'v1.8.0');
    expect(g.boyut, 123456);
    expect(g.paket.path, endsWith('/v1.8.0/AfuDesk-android.apk'));
    expect(g.ozet.toString(), '${g.paket}.sha256');
  });
  test('releases/latest JSON nested uploader ile Windows paketini ayristirir', () {
    final json =
        jsonDecode('''{
      "tag_name": "v1.10.23", "draft": false, "prerelease": false,
      "assets": [
        {"name": "AfuDesk-windows-x64.zip", "size": 20636244,
         "uploader": {"login": "github-actions[bot]", "id": 41898282},
         "browser_download_url": "https://github.com/pirncedark/afudesk/releases/download/v1.10.23/AfuDesk-windows-x64.zip"},
        {"name": "AfuDesk-windows-x64.zip.sha256", "size": 91,
         "uploader": {"login": "github-actions[bot]", "id": 41898282},
         "browser_download_url": "https://github.com/pirncedark/afudesk/releases/download/v1.10.23/AfuDesk-windows-x64.zip.sha256"}
      ]
    }''')
            as Map<String, dynamic>;
    final g = Guncelleme.yayindan(json, '1.10.16+30', 'AfuDesk-windows-x64.zip')!;
    expect(g.surum, 'v1.10.23');
    expect(g.boyut, 20636244);
    expect(g.paket.path, endsWith('/v1.10.23/AfuDesk-windows-x64.zip'));
    expect(g.ozet.toString(), '${g.paket}.sha256');
  });
  test(
    'windowsKurulum PowerShell soz dizimi gecerlidir',
    () async {
      final tmp = await Directory.systemTemp.createTemp('afudesk_ps_parse_');
      try {
        final ps1 = File('${tmp.path}${Platform.pathSeparator}kur.ps1');
        await ps1.writeAsString('\ufeff$windowsKurulum');
        final r = await Process.run(
          'powershell.exe',
          [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            r'$t=$null;$e=$null;$null=[System.Management.Automation.Language.Parser]::ParseFile($env:AFUDESK_PS1,[ref]$t,[ref]$e);if($e.Count){$e|Out-String|Write-Error;exit 1}',
          ],
          environment: {'AFUDESK_PS1': ps1.path},
        );
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      } finally {
        await tmp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
  test('Windows kaynak secimi her iki asamada yapilir', () {
    expect(windowsKurulum, contains("Join-Path \$stage 'afudesk.exe'"));
    expect(windowsKurulum, contains("Join-Path \$stage 'AfuDesk'"));
    expect(windowsKurulum, contains(r'return $stage'));
    expect(windowsKurulum, contains("Join-Path \$nested 'afudesk.exe'"));
    expect(windowsKurulum, contains(r'return $nested'));
    expect(windowsKurulum, contains("throw 'Paket eksik'"));
    expect(
      RegExp(r'\$source = Paket-Kaynagi').allMatches(windowsKurulum).length,
      2,
    );
    expect(windowsKurulum, contains('UnauthorizedAccessException'));
    expect(windowsKurulum, contains('exit 3'));
  });
  test('Windows kurucu launcher ile ayni guncelleme kilidini kullanir', () {
    expect(windowsKurulum, contains(r"'Local\AfuDesk.Launcher.Update.'"));
    expect(windowsKurulum, contains('System.Threading.Mutex'));
    expect(windowsKurulum, contains('WaitOne(120000)'));
    expect(windowsKurulum, contains('ReleaseMutex'));
    // Kilit yedekleme-kurulum-geri yukleme boyunca (try/catch/finally) tutulur.
    expect(
      windowsKurulum.indexOf('WaitOne(120000)'),
      lessThan(windowsKurulum.indexOf('New-Item -ItemType Directory -Path \$backup')),
    );
    expect(
      windowsKurulum.indexOf('ReleaseMutex'),
      greaterThan(windowsKurulum.indexOf('.afu-restore')),
    );
  });
  test('Windows kurucu geri yuklemede dosya basina dener ve uygulamayi acar', () {
    expect(windowsKurulum, contains(r'foreach ($b in (Get-ChildItem -LiteralPath $backup'));
    expect(windowsKurulum, contains(r'$restoreFailed = $true'));
    expect(windowsKurulum, contains('.afu-restore'));
    expect(windowsKurulum, contains('--skip-startup-check'));
  });
  test('Windows kurucu uygulama acildiktan sonra gecici dizini temizler', () {
    expect(windowsKurulum, contains(r"Get-Process -Name 'afudesk'"));
    expect(
      windowsKurulum,
      contains(r'Remove-Item -LiteralPath $PSScriptRoot -Recurse -Force'),
    );
    expect(windowsKurulum, contains(r'if (-not $restoreFailed)'));
  });
  test(
    'Windows kurucu yedekleme hatasinda kurulum dizinine dokunmaz',
    () async {
      final tmp = await Directory.systemTemp.createTemp('afudesk_backup_fail_');
      RandomAccessFile? kilitli;
      try {
        final target = Directory('${tmp.path}\\target')..createSync();
        final work = Directory('${tmp.path}\\work')..createSync();
        final stage = Directory('${work.path}\\stage')..createSync();
        await File('${target.path}\\afudesk.exe').writeAsString('SAGLAM_EXE');
        await File('${target.path}\\z_kopru.dll').writeAsString('SAGLAM_DLL');
        await File('${stage.path}\\afudesk.exe').writeAsString('YENI_EXE');
        await File('${stage.path}\\z_kopru.dll').writeAsString('YENI_DLL');
        await File('${work.path}\\config.json').writeAsString(
          jsonEncode({
            'zip': '${work.path}\\paket.zip',
            'target': target.path,
            'exe': '${target.path}\\afudesk.exe',
            'pid': 999999,
          }),
        );
        // İkinci dosyanın yedeğe okunmasını engelle: ilk dosya yedeğe yazılmışken
        // yedekleme döngüsü hata fırlatır; hedef dizine hiç dokunulmamalı.
        kilitli = await File(
          '${target.path}\\z_kopru.dll',
        ).open(mode: FileMode.append);
        await kilitli.lock(FileLock.blockingExclusive);
        final govde = windowsKurulum.substring(
          0,
          windowsKurulum.indexOf(r'if ($installFailed)'),
        );
        final ps1 = File('${work.path}\\kur_parca.ps1');
        await ps1.writeAsString(
          '\ufeff$govde\nif (-not \$installFailed -or \$updated) { exit 2 }\nexit 0\n',
        );
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          ps1.path,
        ]);
        await kilitli.unlock();
        await kilitli.close();
        kilitli = null;
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        expect(await File('${target.path}\\afudesk.exe').readAsString(), 'SAGLAM_EXE');
        expect(await File('${target.path}\\z_kopru.dll').readAsString(), 'SAGLAM_DLL');
        expect(Directory('${work.path}\\backup').existsSync(), isFalse);
        expect(Directory('${target.path}\\.afu-restore').existsSync(), isFalse);
      } finally {
        try {
          await kilitli?.unlock();
          await kilitli?.close();
        } catch (_) {}
        await tmp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
  test(
    'Windows kurucu .afu-restore-v2 varken baslatici yoksa cikis yapar ve exeyi acmaz',
    () async {
      final tmp = await Directory.systemTemp.createTemp('afudesk_ps_rec_nolauncher_');
      try {
        final target = Directory('${tmp.path}\\target')..createSync();
        final work = Directory('${tmp.path}\\work')..createSync();
        final stage = Directory('${work.path}\\stage')..createSync();
        Directory('${target.path}\\.afu-restore-v2').createSync();
        await File('${target.path}\\afudesk.exe').writeAsString('ESKI');
        await File('${stage.path}\\afudesk.exe').writeAsString('YENI');
        await File('${work.path}\\config.json').writeAsString(
          jsonEncode({
            'zip': '${work.path}\\paket.zip',
            'target': target.path,
            'exe': '${target.path}\\afudesk.exe',
            'pid': 999999,
          }),
        );
        final govde = windowsKurulum.substring(
          0,
          windowsKurulum.indexOf(r'if ($installFailed)'),
        );
        final secimBas = windowsKurulum.indexOf(r'$recovery =');
        final secimSon = windowsKurulum.indexOf('# Yeni');
        final secim = windowsKurulum.substring(secimBas, secimSon);
        final logYol = '${work.path}\\started.txt';
        final ps1 = File('${work.path}\\kur_rec.ps1');
        await ps1.writeAsString(
          '\ufeff$govde\n'
          'function Start-Process { param(\$FilePath, \$ArgumentList, \$WorkingDirectory)\n'
          '  Set-Content -LiteralPath "$logYol" -Value "\$FilePath|\$ArgumentList"\n'
          '}\n'
          '$secim\n',
        );
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          ps1.path,
        ]);
        expect(r.exitCode, 1, reason: '${r.stdout}\n${r.stderr}');
        expect(File(logYol).existsSync(), isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
  test(
    'Windows kurucu .afu-restore-v2 varken baslaticiyi skip-startup-check ile acar',
    () async {
      final tmp = await Directory.systemTemp.createTemp('afudesk_ps_rec_launcher_');
      try {
        final target = Directory('${tmp.path}\\target')..createSync();
        final work = Directory('${tmp.path}\\work')..createSync();
        final stage = Directory('${work.path}\\stage')..createSync();
        Directory('${target.path}\\.afu-restore-v2').createSync();
        await File('${target.path}\\afudesk.exe').writeAsString('ESKI');
        await File('${target.path}\\AfuDeskLauncher.exe').writeAsString('LAUNCHER');
        await File('${stage.path}\\afudesk.exe').writeAsString('YENI');
        await File('${work.path}\\config.json').writeAsString(
          jsonEncode({
            'zip': '${work.path}\\paket.zip',
            'target': target.path,
            'exe': '${target.path}\\afudesk.exe',
            'pid': 999999,
          }),
        );
        final govde = windowsKurulum.substring(
          0,
          windowsKurulum.indexOf(r'if ($installFailed)'),
        );
        final secimBas = windowsKurulum.indexOf(r'$recovery =');
        final secimSon = windowsKurulum.indexOf('# Yeni');
        final secim = windowsKurulum.substring(secimBas, secimSon);
        final logYol = '${work.path}\\started.txt';
        final ps1 = File('${work.path}\\kur_rec.ps1');
        await ps1.writeAsString(
          '\ufeff$govde\n'
          'function Start-Process { param(\$FilePath, \$ArgumentList, \$WorkingDirectory)\n'
          '  Set-Content -LiteralPath "$logYol" -Value "\$FilePath|\$ArgumentList"\n'
          '}\n'
          '$secim\n',
        );
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          ps1.path,
        ]);
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        final baslatilan = (await File(logYol).readAsString()).trim();
        expect(baslatilan, '${target.path}\\AfuDeskLauncher.exe|--skip-startup-check');
      } finally {
        await tmp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
  test(
    'Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir',
    () async {
      final tmp = await Directory.systemTemp.createTemp('afudesk_ps_atomic_launcher_');
      try {
        final target = Directory('${tmp.path}\\target')..createSync();
        final work = Directory('${tmp.path}\\work')..createSync();
        final stage = Directory('${work.path}\\stage')..createSync();
        final pending = Directory('${target.path}\\.afu-restore')..createSync();
        await File('${target.path}\\afudesk.exe').writeAsString('ESKI_EXE');
        await File('${target.path}\\AfuDeskLauncher.exe').writeAsString('ESKI_LAUNCHER');
        await File('${pending.path}\\AfuDeskLauncher.exe').writeAsString('KURTARILAN_LAUNCHER');
        await File('${stage.path}\\afudesk.exe').writeAsString('YENI_EXE');
        await File('${stage.path}\\AfuDeskLauncher.exe').writeAsString('YENI_LAUNCHER');
        await File('${work.path}\\config.json').writeAsString(
          jsonEncode({
            'zip': '${work.path}\\paket.zip',
            'target': target.path,
            'exe': '${target.path}\\afudesk.exe',
            'pid': 999999,
          }),
        );
        final govde = windowsKurulum.substring(
          0,
          windowsKurulum.indexOf(r'if ($installFailed)'),
        );
        final ps1 = File('${work.path}\\kur_atomic.ps1');
        await ps1.writeAsString(
          '\ufeff$govde\nif (-not \$updated -or \$installFailed) { exit 2 }\nexit 0\n',
        );
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          ps1.path,
        ]);
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        expect(await File('${target.path}\\AfuDeskLauncher.exe').readAsString(), 'YENI_LAUNCHER');
        expect(await File('${target.path}\\afudesk.exe').readAsString(), 'YENI_EXE');
        final kalintilar = target
            .listSync()
            .map((e) => e.uri.pathSegments.last)
            .toList();
        expect(kalintilar.any((n) => n.contains('.new.')), isFalse);
        expect(File('${target.path}\\AfuDeskLauncher.exe.old').existsSync(), isTrue);
        expect(Directory('${target.path}\\.afu-restore').existsSync(), isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
  test('Prepare gizli pencere argumanlarini kullanir', () {
    expect(windowsPrepareArgumanlari('kur.ps1'), [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      'kur.ps1',
      '-Prepare',
    ]);
  });
  testWidgets('Yeni sürüm şeridi Ayarlar açar', (tester) async {
    final servis = SahteGuncelleyici()..sonuc = yeni;
    await tester.pumpWidget(
      MaterialApp(
        routes: {'/ayarlar': (_) => AyarlarSayfasi(servis: servis)},
        home: Scaffold(body: GuncelleKarti(servis: servis)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guncelle_karti')), findsOneWidget);
    expect(find.byKey(const Key('guncelle_dugme')), findsNothing);
    await tester.tap(find.text('Yeni sürüm hazır — dokun'));
    await tester.pumpAndSettle();
    expect(find.byType(AyarlarSayfasi), findsOneWidget);
    expect(find.text('Güncelle'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    final sayi = servis.kontroller;
    guncellemeKontrolIstegi.value++;
    expect(servis.kontroller, sayi);
  });
  testWidgets('Yeni surum yoksa kart yer kaplamaz', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: GuncelleKarti(servis: SahteGuncelleyici())),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guncelle_karti')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Ayarlar denetimi ana ekrandaki şeridi de yeniler', (
    tester,
  ) async {
    final servis = SahteGuncelleyici();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GuncelleKarti(servis: servis)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guncelle_karti')), findsNothing);
    servis.sonuc = yeni;
    await servis.denetle();
    await tester.pumpAndSettle();
    expect(find.text('Yeni sürüm hazır — dokun'), findsOneWidget);
    servis.sonuc = null;
    await servis.denetle();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guncelle_karti')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'Giriş ekranındaki dişli güncelleme olmasa da görünür ve denetler',
    (tester) async {
      final servis = SahteGuncelleyici();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [GuncelleKarti(servis: servis, ayarDugmesi: true)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Ayarlar'), findsOneWidget);
      expect(servis.kontroller, 1);
      await tester.pump(const Duration(days: 1));
      await tester.pumpAndSettle();
      expect(servis.kontroller, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('Izin yonlendirmesi ve genel hata mesaji', (tester) async {
    final servis = SahteGuncelleyici()
      ..sonuc = yeni
      ..hata = const GuncellemeSayfasiAcildi();
    await servis.denetle();
    await tester.pumpWidget(MaterialApp(home: AyarlarSayfasi(servis: servis)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Güncelle'));
    await tester.pumpAndSettle();
    expect(
      find.text('Güncelleme sayfası açıldı, yeni sürümü oradan indir.'),
      findsOneWidget,
    );
    servis.hata = Exception('hata');
    await tester.tap(find.text('Güncelle'));
    await tester.pumpAndSettle();
    expect(
      find.text('Güncelleme tamamlanamadı, yeniden dene.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('sayısal sürüm karşılaştırması ve ön sürüm reddi', () {
    expect(yeniSurum('v1.10.0', '1.9.9+7'), isTrue);
    expect(yeniSurum('v2.0.0', '1.99.99'), isTrue);
    for (final s in ['v1.6.0', 'v1.5.9', 'v1.7.0-beta', 'bozuk']) {
      expect(yeniSurum(s, '1.6.0+7'), isFalse);
    }
  });
  Map<String, dynamic> yayin() => {
    'tag_name': 'v1.7.0',
    'draft': false,
    'prerelease': false,
    'assets': [
      for (final name in ['AfuDesk-android.apk', 'AfuDesk-android.apk.sha256'])
        {
          'name': name,
          'size': 100,
          'browser_download_url':
              'https://github.com/pirncedark/afudesk/releases/download/v1.7.0/$name',
        },
    ],
  };
  test('yalnız platform paketi ve özeti birlikteyse sunulur', () {
    expect(
      Guncelleme.yayindan(yayin(), '1.6.0', 'AfuDesk-android.apk')?.surum,
      'v1.7.0',
    );
    expect(
      Guncelleme.yayindan(yayin(), '1.6.0', 'AfuDesk-windows-x64.zip'),
      isNull,
    );
    final j = yayin();
    (j['assets'] as List).removeLast();
    expect(Guncelleme.yayindan(j, '1.6.0', 'AfuDesk-android.apk'), isNull);
  });
  test('taslak, ön sürüm, eski sürüm ve yabancı adres reddedilir', () {
    for (final key in ['draft', 'prerelease']) {
      final j = yayin()..[key] = true;
      expect(Guncelleme.yayindan(j, '1.6.0', 'AfuDesk-android.apk'), isNull);
    }
    expect(
      Guncelleme.yayindan(yayin(), '1.7.0', 'AfuDesk-android.apk'),
      isNull,
    );
    final j = yayin();
    (j['assets'] as List).first['browser_download_url'] =
        'https://example.com/app.apk';
    expect(
      () => Guncelleme.yayindan(j, '1.6.0', 'AfuDesk-android.apk'),
      throwsFormatException,
    );
  });
}
