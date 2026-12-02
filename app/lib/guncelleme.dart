import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;
import 'guncelleme_yayin.dart';
export 'guncelleme_yayin.dart';

const guncelleKanali = MethodChannel('afudesk/guncelle');

final guncellemeKontrolIstegi = ValueNotifier<int>(0);
final guncelleyici = Guncelleyici();

Future<String?> yerelAyarOku(String anahtar) async {
  if (Platform.isAndroid) {
    return guncelleKanali.invokeMethod<String>('ayarOku', anahtar);
  }
  if (Platform.isWindows) {
    final dizin = Platform.environment['APPDATA'];
    if (dizin == null) return null;
    final dosya = File('$dizin/AfuDesk/ayarlar.json');
    if (!await dosya.exists()) return null;
    final json = jsonDecode(await dosya.readAsString()) as Map<String, dynamic>;
    return json[anahtar] as String?;
  }
  return null;
}

Future<void> yerelAyarYaz(String anahtar, String deger) async {
  if (Platform.isAndroid) {
    await guncelleKanali.invokeMethod<void>('ayarYaz', {'anahtar': anahtar, 'deger': deger});
  } else if (Platform.isWindows) {
    final dizin = Platform.environment['APPDATA'];
    if (dizin == null) return;
    final dosya = File('$dizin/AfuDesk/ayarlar.json');
    await dosya.parent.create(recursive: true);
    final json = await dosya.exists()
        ? jsonDecode(await dosya.readAsString()) as Map<String, dynamic>
        : <String, dynamic>{};
    json[anahtar] = deger;
    await dosya.writeAsString(jsonEncode(json));
  }
}

Future<bool> acilistaDenetleAcik() async =>
    (await yerelAyarOku('acilistaDenetle')) != 'false';
Future<void> acilistaDenetleKaydet(bool acik) =>
    yerelAyarYaz('acilistaDenetle', '$acik');

class GuncellemeSayfasiAcildi implements Exception {
  const GuncellemeSayfasiAcildi();
}

List<String> windowsPrepareArgumanlari(String script) => [
  '-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden',
  '-ExecutionPolicy', 'Bypass', '-File', script, '-Prepare',
];

class Guncelleyici extends ChangeNotifier {
  Guncelleme? yayin;
  DateTime? sonDenetim;
  Future<Guncelleme?>? _denetim;

  Future<String> surum() async {
    final mevcut = await guncelleKanali.invokeMethod<String>('surum');
    if (mevcut == null || mevcut.isEmpty) {
      throw const FormatException('Sürüm alınamadı');
    }
    return mevcut;
  }

  /// Otomatik şerit ve Ayarlar aynı başarılı denetimi paylaşır.
  Future<Guncelleme?> denetle() => _denetim ??= _denetle();

  Future<Guncelleme?> _denetle() async {
    try {
      final sonuc = await kontrol();
      yayin = sonuc;
      sonDenetim = DateTime.now();
      notifyListeners();
      return sonuc;
    } finally {
      _denetim = null;
    }
  }

  Future<Guncelleme?> kontrol() async {
    if (!Platform.isWindows && !Platform.isAndroid) {
      throw UnsupportedError('Güncelleme bu cihazda desteklenmiyor');
    }
    final mevcut = await surum();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final r = await _yanit(
        client,
        Uri.parse(
          'https://api.github.com/repos/pirncedark/afudesk/releases/latest',
        ),
      );
      final body = await utf8.decoder
          .bind(r)
          .join()
          .timeout(const Duration(seconds: 20));
      return Guncelleme.yayindan(
        jsonDecode(body) as Map<String, dynamic>,
        mevcut,
        Platform.isAndroid ? 'AfuDesk-android.apk' : 'AfuDesk-windows-x64.zip',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _yanit(HttpClient c, Uri u) async {
    final q = await c.getUrl(u).timeout(const Duration(seconds: 20));
    q.headers.set(HttpHeaders.userAgentHeader, 'AfuDesk-updater');
    final r = await q.close().timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw const HttpException('İndirme başarısız');
    return r;
  }

  Future<void> kur(Guncelleme g, void Function(double) ilerleme) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    final Directory klasor;
    if (Platform.isAndroid) {
      klasor = Directory(
        (await guncelleKanali.invokeMethod<String>('klasor'))!,
      );
    } else {
      klasor = await Directory.systemTemp.createTemp('afudesk-update-');
    }
    final dosya = File(
      '${klasor.path}/${Platform.isAndroid ? 'AfuDesk.apk' : 'AfuDesk.zip'}',
    );
    try {
      final h = await _yanit(client, g.ozet);
      final metin = await utf8.decoder
          .bind(h)
          .join()
          .timeout(const Duration(seconds: 20));
      final beklenen = metin.trim().split(RegExp(r'\s+')).first.toLowerCase();
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(beklenen)) {
        throw const FormatException('Özet geçersiz');
      }
      final r = await _yanit(client, g.paket);
      final sink = dosya.openWrite();
      var alinan = 0;
      try {
        await for (final parca in r.timeout(const Duration(seconds: 45))) {
          alinan += parca.length;
          if (alinan > g.boyut) {
            throw const FormatException('Paket boyutu geçersiz');
          }
          sink.add(parca);
          ilerleme(alinan / g.boyut);
        }
      } finally {
        await sink.close();
      }
      if (alinan != g.boyut ||
          (await sha256.bind(dosya.openRead()).first).toString() != beklenen) {
        throw const FormatException('Paket doğrulanamadı');
      }
      if (Platform.isAndroid) {
        await guncelleKanali.invokeMethod<void>('kur', dosya.path);
      } else {
        await _windowsKur(dosya, klasor);
      }
    } catch (_) {
      if (await dosya.exists()) await dosya.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _windowsKur(File zip, Directory klasor) async {
    final config = File('${klasor.path}/config.json');
    await config.writeAsString(
      jsonEncode({
        'zip': zip.path,
        'target': File(Platform.resolvedExecutable).parent.path,
        'exe': Platform.resolvedExecutable,
        'pid': pid,
      }),
    );
    final script = File('${klasor.path}/kur.ps1');
    await script.writeAsString('\ufeff$windowsKurulum');
    final hazir = await Process.run('powershell.exe',
      windowsPrepareArgumanlari(script.path), runInShell: false);
    if (hazir.exitCode == 3) {
      final acildi = await url_launcher.launchUrl(Uri.parse(
        'https://github.com/pirncedark/afudesk/releases/latest'));
      if (acildi) throw const GuncellemeSayfasiAcildi();
      throw const FileSystemException('Güncelleme sayfası açılamadı');
    }
    if (hazir.exitCode != 0) {
      throw const FileSystemException('Kurulum hazırlanamadı');
    }
    await Process.start('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      script.path,
    ], mode: ProcessStartMode.detached);
    exit(0);
  }
}

const windowsKurulum = r'''
param([switch]$Prepare)
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json
$stage = Join-Path $PSScriptRoot 'stage'
function Paket-Kaynagi {
  if (Test-Path -LiteralPath (Join-Path $stage 'afudesk.exe') -PathType Leaf) { return $stage }
  $nested = Join-Path $stage 'AfuDesk'
  if (Test-Path -LiteralPath (Join-Path $nested 'afudesk.exe') -PathType Leaf) { return $nested }
  throw 'Paket eksik'
}
$backup = Join-Path $PSScriptRoot 'backup'
$created = [System.Collections.Generic.List[string]]::new()
if ($Prepare) {
  try {
    Expand-Archive -LiteralPath $c.zip -DestinationPath $stage -Force
    $source = Paket-Kaynagi
    $probe = Join-Path $c.target ('.afu-update-' + [guid]::NewGuid().ToString())
    [IO.File]::WriteAllText($probe, '')
    Remove-Item -LiteralPath $probe
    exit 0
  } catch {
    $errorException = $_.Exception
    while ($null -ne $errorException) {
      if ($errorException -is [System.UnauthorizedAccessException] -or
          $errorException -is [System.Security.SecurityException]) { exit 3 }
      $errorException = $errorException.InnerException
    }
    exit 1
  }
}
function Kilit-Adi {
  $n = [IO.Path]::GetFullPath([string]$c.target).TrimEnd('\', '/').ToLowerInvariant()
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $hex = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($n))).Replace('-', '').Substring(0, 16)
  'Local\AfuDesk.Launcher.Update.' + $hex
}
$updated = $false
$installFailed = $false
$restoreFailed = $false
$gotLock = $false
$launcherMoved = $false
$launcherTarget = Join-Path $c.target 'AfuDeskLauncher.exe'
$oldLauncher = $null
$mutex = New-Object System.Threading.Mutex($false, (Kilit-Adi))
try {
  $files = $null
  try {
    try { $gotLock = $mutex.WaitOne(120000) } catch [System.Threading.AbandonedMutexException] { $gotLock = $true }
    if (-not $gotLock) { throw 'Guncelleme kilidi alinamadi' }
    $source = Paket-Kaynagi
    Wait-Process -Id $c.pid -Timeout 90 -ErrorAction SilentlyContinue
    if (Get-Process -Id $c.pid -ErrorAction SilentlyContinue) { throw 'Uygulama kapanmadı' }
    $pending = Join-Path $c.target '.afu-restore'
    if (Test-Path -LiteralPath $pending) {
      foreach ($p in (Get-ChildItem -LiteralPath $pending -Recurse -File)) {
        $rel = $p.FullName.Substring($pending.Length + 1)
        $dst = Join-Path $c.target $rel
        New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
        if (($rel -ieq 'AfuDeskLauncher.exe') -and (Test-Path -LiteralPath $dst -PathType Leaf)) {
          $tmpOld = $dst + '.old'
          if (Test-Path -LiteralPath $tmpOld) { $tmpOld = "$dst.old.$([guid]::NewGuid().ToString('N'))" }
          Move-Item -LiteralPath $dst -Destination $tmpOld -Force
        }
        Copy-Item -LiteralPath $p.FullName -Destination $dst -Force -ErrorAction Stop
        Remove-Item -LiteralPath $p.FullName -Force -ErrorAction SilentlyContinue
      }
      Remove-Item -LiteralPath $pending -Recurse -Force -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $pending) { throw 'Onceki guncellemenin geri yuklenmesi tamamlanamadi' }
    }
    if (Test-Path -LiteralPath (Join-Path $c.target '.afu-restore-v2')) { throw 'Onceki guncellemenin geri yuklenmesi bekleniyor' }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $files = Get-ChildItem -LiteralPath $source -Recurse -File
    foreach ($f in $files) {
      $relative = $f.FullName.Substring($source.Length + 1)
      $top = ($relative -split '[\\/]')[0]
      if (($top -ieq '.afu-restore') -or ($top -ieq '.afu-restore-v2')) { throw 'Paket geri yukleme dizinini iceriyor' }
      $target = Join-Path $c.target $relative
      if (Test-Path -LiteralPath $target) {
        $save = Join-Path $backup $relative
        New-Item -ItemType Directory -Path (Split-Path $save) -Force | Out-Null
        Copy-Item -LiteralPath $target -Destination $save -Force -ErrorAction Stop
      }
    }
  } catch {
    $installFailed = $true
    if (Test-Path -LiteralPath $backup) {
      Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
  if (-not $installFailed) {
    try {
      foreach ($f in $files) {
        $relative = $f.FullName.Substring($source.Length + 1)
        $target = Join-Path $c.target $relative
        New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
        if (-not (Test-Path -LiteralPath $target)) { $created.Add($target) }
        if ((Test-Path -LiteralPath $target) -and ($relative -ieq 'AfuDeskLauncher.exe')) {
          $oldLauncher = $target + '.old'
          if (Test-Path -LiteralPath $oldLauncher) { Remove-Item -LiteralPath $oldLauncher -Force -ErrorAction SilentlyContinue }
          if (Test-Path -LiteralPath $oldLauncher) { $oldLauncher = "$target.old.$([guid]::NewGuid().ToString('N'))" }
          Move-Item -LiteralPath $target -Destination $oldLauncher -Force
          $launcherMoved = $true
          $created.Add($target)
        }
        Copy-Item -LiteralPath $f.FullName -Destination $target -Force -ErrorAction Stop
      }
      $updated = $true
    } catch {
      $installFailed = $true
      foreach ($target in $created) {
        if (Test-Path -LiteralPath $target -PathType Leaf) { Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue }
      }
      if ($launcherMoved -and $oldLauncher -and (Test-Path -LiteralPath $oldLauncher -PathType Leaf) -and -not (Test-Path -LiteralPath $launcherTarget -PathType Leaf)) {
        Move-Item -LiteralPath $oldLauncher -Destination $launcherTarget -Force -ErrorAction SilentlyContinue
      }
      if (Test-Path -LiteralPath $backup) {
        $pending = Join-Path $c.target '.afu-restore'
        foreach ($b in (Get-ChildItem -LiteralPath $backup -Recurse -File)) {
          $rel = $b.FullName.Substring($backup.Length + 1)
          if ($launcherMoved -and ($rel -ieq 'AfuDeskLauncher.exe') -and (Test-Path -LiteralPath $launcherTarget -PathType Leaf)) { continue }
          $restored = $false
          for ($i = 0; $i -lt 5 -and -not $restored; $i++) {
            try {
              Copy-Item -LiteralPath $b.FullName -Destination (Join-Path $c.target $rel) -Force -ErrorAction Stop
              $restored = $true
            } catch { Start-Sleep -Milliseconds 300 }
          }
          if (-not $restored) {
            $restoreFailed = $true
            try {
              $keep = Join-Path $pending $rel
              New-Item -ItemType Directory -Path (Split-Path $keep) -Force | Out-Null
              Copy-Item -LiteralPath $b.FullName -Destination $keep -Force -ErrorAction Stop
            } catch { }
          }
        }
      }
    }
  }
} finally {
  if ($gotLock) { try { $mutex.ReleaseMutex() } catch { } }
  $mutex.Dispose()
}
if ($installFailed) {
  Add-Type -AssemblyName System.Windows.Forms
  [System.Windows.Forms.MessageBox]::Show('Güncelleme kurulamadı. AfuDesk açılınca yeniden dene.', 'AfuDesk') | Out-Null
}
if (($updated -or $restoreFailed) -and (Test-Path -LiteralPath $launcherTarget -PathType Leaf)) {
  Start-Process -FilePath $launcherTarget -ArgumentList '--skip-startup-check' -WorkingDirectory $c.target
} else {
  Start-Process -FilePath $c.exe -WorkingDirectory $c.target
}
# Yeni (ya da geri yüklenen) uygulama gerçekten açıldıysa geçici zip, paket ve yedeği temizle.
if (-not $restoreFailed) {
  $until = (Get-Date).AddSeconds(30)
  while ((Get-Date) -lt $until) {
    $up = Get-Process -Name 'afudesk' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $c.exe }
    if ($up) {
      Start-Sleep -Seconds 2
      Remove-Item -LiteralPath $PSScriptRoot -Recurse -Force -ErrorAction SilentlyContinue
      break
    }
    Start-Sleep -Milliseconds 500
  }
}
''';
