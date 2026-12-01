import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../aktif_sayac.dart';
import '../arka_plan/arka_plan.dart';
import '../guncelleme.dart';
import '../hesap/hesap_servisi.dart';
import '../motor.dart';
import '../tema.dart';

class AyarlarSayfasi extends StatefulWidget {
  const AyarlarSayfasi({
    super.key,
    this.servis,
    this.hesapServisi,
    this.motor,
  });
  final Guncelleyici? servis;
  final HesapServisi? hesapServisi;
  final Motor? motor;

  @override
  State<AyarlarSayfasi> createState() => _AyarlarSayfasiDurum();
}

class _AyarlarSayfasiDurum extends State<AyarlarSayfasi> {
  static const _paylasKanali = MethodChannel('afudesk/paylas');
  static const _paylasimMetni =
      'AfuDesk ile telefondan bilgisayarını kullan: https://github.com/pirncedark/afudesk/releases/latest';
  late final Guncelleyici _servis;
  String _surum = 'Okunuyor…';
  String? _hata, _bilgi, _hesapHatasi, _hesapBilgi;
  bool _mesgul = false, _cikiliyor = false;
  double? _ilerleme;
  bool _arkaPlan = false, _arkaPlanMesgul = true;
  bool _acilistaDenetle = true, _sayacaKatil = true;
  bool _sayacYukleniyor = true;
  Map<String, dynamic>? _sayac;

  @override
  void initState() {
    super.initState();
    _servis = widget.servis ?? guncelleyici;
    _servis.addListener(_degisti);
    widget.hesapServisi?.addListener(_degisti);
    _surumuOku();
    _tercihleriOku();
    if (Platform.isWindows) _arkaPlanOku();
  }

  Future<void> _tercihleriOku() async {
    try {
      _acilistaDenetle = await acilistaDenetleAcik();
      _sayacaKatil = (await yerelAyarOku('sayacaKatil')) != 'false';
      if (_sayacaKatil && (Platform.isAndroid || Platform.isWindows)) {
        await _sayaciYukle();
      } else {
        _sayacYukleniyor = false;
      }
    } catch (_) {
      _sayac = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _sayaciYukle() async {
    try {
      final ver = await _servis.surum();
      final sonuc = await AktifSayac().yukle(katil: _sayacaKatil, surum: ver);
      if (mounted) {
        setState(() {
          _sayac = sonuc.containsKey('aktif7') ? sonuc : null;
          _sayacYukleniyor = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _sayac = null;
          _sayacYukleniyor = false;
        });
      }
    }
  }

  Future<void> _sayacTercihi(bool acik) async {
    setState(() {
      _sayacaKatil = acik;
      _sayacYukleniyor = acik;
      if (!acik) _sayac = null;
    });
    try {
      await yerelAyarYaz('sayacaKatil', '$acik');
      if (acik) await _sayaciYukle();
    } catch (_) {
      if (mounted) setState(() => _sayac = null);
    }
  }

  Future<void> _linkPaylas() async {
    try {
      if (Platform.isAndroid) {
        await _paylasKanali.invokeMethod<void>('metin', _paylasimMetni);
      } else {
        await Clipboard.setData(const ClipboardData(text: _paylasimMetni));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Bağlantı kopyalandı.')),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paylaşım açılamadı. Yeniden dene.')),
        );
      }
    }
  }

  Future<void> _apkPaylas() async {
    try {
      await _paylasKanali.invokeMethod<void>('apk');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paylaşım açılamadı. Yeniden dene.')),
        );
      }
    }
  }

  Future<void> _arkaPlanOku() async {
    try {
      final acik = await ArkaPlan.oku();
      if (mounted) setState(() => _arkaPlan = acik);
    } catch (_) {
      if (mounted) {
        setState(
          () => _hata = 'Başlangıç ayarı okunamadı, Ayarlar’ı yeniden aç.',
        );
      }
    } finally {
      if (mounted) setState(() => _arkaPlanMesgul = false);
    }
  }

  Future<void> _arkaPlanAyarla(bool acik) async {
    setState(() => _arkaPlanMesgul = true);
    try {
      await ArkaPlan.ayarla(acik);
      if (mounted) {
        setState(() {
          _arkaPlan = acik;
          _bilgi = acik
              ? 'AfuDesk arka planda hazır; pencereyi kapatınca tepside kalır.'
              : 'Otomatik başlangıç kapatıldı.';
          _hata = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _hata = 'Başlangıç ayarı değiştirilemedi, yeniden dene.',
        );
      }
    } finally {
      if (mounted) setState(() => _arkaPlanMesgul = false);
    }
  }

  @override
  void dispose() {
    _servis.removeListener(_degisti);
    widget.hesapServisi?.removeListener(_degisti);
    super.dispose();
  }

  void _degisti() {
    if (mounted) setState(() {});
  }

  Future<void> _surumuOku() async {
    try {
      final surum = await _servis.surum();
      if (mounted) setState(() => _surum = surum);
    } catch (_) {
      if (mounted) {
        setState(() => _surum = 'Sürüm alınamadı, Ayarlar’ı yeniden aç.');
      }
    }
  }

  Future<void> _denetle() async {
    if (_mesgul) return;
    setState(() {
      _mesgul = true;
      _hata = null;
      _bilgi = null;
    });
    try {
      await _servis.denetle();
    } catch (_) {
      if (mounted) {
        setState(() => _hata = 'Güncellemeler denetlenemedi, yeniden dene.');
      }
    } finally {
      if (mounted) setState(() => _mesgul = false);
    }
  }

  Future<void> _kur() async {
    final yayin = _servis.yayin;
    if (_mesgul || yayin == null) return;
    setState(() {
      _mesgul = true;
      _hata = null;
      _bilgi = null;
      _ilerleme = 0;
    });
    try {
      await _servis.kur(yayin, (p) {
        if (mounted) setState(() => _ilerleme = p);
      });
      if (mounted) {
        setState(() => _bilgi = 'Kurulum açıldı, tamamlamak için onayla.');
      }
    } on GuncellemeSayfasiAcildi {
      if (mounted) {
        setState(
          () => _bilgi = 'Güncelleme sayfası açıldı, yeni sürümü oradan indir.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hata = 'Güncelleme tamamlanamadı, yeniden dene.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _mesgul = false;
          _ilerleme = null;
        });
      }
    }
  }

  Future<void> _cikis() async {
    if (_cikiliyor) return;
    setState(() {
      _cikiliyor = true;
      _hesapHatasi = null;
      _hesapBilgi = null;
    });
    try {
      await widget.hesapServisi!.cikisYap();
    } catch (_) {
      if (mounted) {
        setState(() => _hesapHatasi = 'Çıkış yapılamadı, yeniden dene.');
      }
    } finally {
      if (mounted) setState(() => _cikiliyor = false);
    }
  }

  Future<void> _duraklat() async {
    if (_cikiliyor) return;
    setState(() {
      _cikiliyor = true;
      _hesapHatasi = null;
      _hesapBilgi = null;
    });
    try {
      await widget.hesapServisi!.duraklat();
      if (mounted) {
        setState(
          () => _hesapBilgi =
              'Bağlantılar durduruldu; devam etmek için uygulamayı yeniden aç.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _hesapHatasi = 'Bağlantılar durdurulamadı, yeniden dene.',
        );
      }
    } finally {
      if (mounted) setState(() => _cikiliyor = false);
    }
  }

  Future<void> _cihazAdiniDegistir() async {
    final motor = widget.motor;
    if (motor == null) return;
    final kontrol = TextEditingController(text: motor.cihazAdi());
    final yeni = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bu cihazın adı'),
        content: TextField(
          key: const Key('ayarlar_cihaz_adi_girdi'),
          controller: kontrol,
          maxLength: 40,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Boş bırakılırsa varsayılan ad kullanılır',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('İptal'),
          ),
          FilledButton(
            key: const Key('ayarlar_cihaz_adi_kaydet'),
            onPressed: () => Navigator.pop(context, kontrol.text),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 350), kontrol.dispose);
    if (yeni == null || !mounted) return;
    await motor.cihazAdiAyarla(yeni);
    if (mounted) setState(() {});
  }

  Future<void> _gelenBaglantiAyarla(bool acik) async {
    final motor = widget.motor;
    if (motor == null) return;
    if (acik) {
      motor.arkaPlanBaslat();
    } else {
      await motor.arkaPlanDurdur();
    }
    if (mounted) setState(() {});
  }

  Future<void> _taniKopyala() async {
    final satirlar = <String>[
      'AfuDesk Sürüm: $_surum',
      if (widget.motor != null) 'Çekirdek: ${widget.motor!.cekirdekSurumu()}',
    ];
    try {
      if (Platform.isWindows) {
        final kok = Platform.environment['LOCALAPPDATA'];
        if (kok != null) {
          final acilis = File('$kok/AfuDesk/acilis.log');
          if (acilis.existsSync()) {
            final parca = acilis.readAsLinesSync();
            satirlar.addAll(
              parca.length > 20 ? parca.sublist(parca.length - 20) : parca,
            );
          }
          final googleHata = File('$kok/AfuDesk/google_son_hata.json');
          if (googleHata.existsSync()) {
            satirlar.add(googleHata.readAsStringSync());
          }
        }
      }
      await Clipboard.setData(ClipboardData(text: satirlar.join('\n')));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sorun giderme bilgisi kopyalandı.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sorun giderme bilgisi kopyalanamadı. Yeniden dene.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final yayin = _servis.yayin;
    final denetim = _servis.sonDenetim;
    final hesap = widget.hesapServisi?.hesap;
    final motor = widget.motor;
    final cam = GloryCamTemasi.of(context);
    final durum =
        _hata ??
        _bilgi ??
        (_mesgul
            ? (_ilerleme == null
                  ? 'Denetleniyor…'
                  : _ilerleme! >= 1
                  ? 'Kurulum hazırlanıyor…'
                  : 'İndiriliyor… %${(_ilerleme! * 100).round()}')
            : yayin != null
            ? 'Yeni sürüm var: ${yayin.surum}'
            : denetim != null
            ? 'Güncelsin'
            : null);
    return PopScope(
      canPop: !_mesgul && !_cikiliyor,
      child: Scaffold(
        appBar: const GloryCamAppBar(title: Text('Ayarlar')),
        body: GloryZemin(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    _kart('Güncelleme', [
                      ListTile(
                        title: Text('Sürüm $_surum'),
                        subtitle: durum == null
                            ? null
                            : Semantics(liveRegion: true, child: Text(durum)),
                      ),
                      if (_mesgul) LinearProgressIndicator(value: _ilerleme),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: FilledButton.icon(
                          onPressed: _mesgul || _cikiliyor
                              ? null
                              : yayin == null
                              ? _denetle
                              : _kur,
                          icon: Icon(
                            yayin == null
                                ? Icons.refresh
                                : Icons.system_update,
                          ),
                          label: Text(
                            yayin == null
                                ? 'Güncellemeleri denetle'
                                : 'Güncelle',
                          ),
                        ),
                      ),
                      SwitchListTile(
                        title: const Text('Açılışta kontrol et'),
                        value: _acilistaDenetle,
                        onChanged: (v) async {
                          setState(() => _acilistaDenetle = v);
                          try {
                            await acilistaDenetleKaydet(v);
                          } catch (_) {
                            if (mounted) {
                              setState(() => _acilistaDenetle = !v);
                            }
                          }
                        },
                      ),
                    ]),
                    _kart('Paylaş', [
                      const ListTile(
                        title: Text("AfuDesk'i arkadaşına gönder"),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _linkPaylas,
                              icon: const Icon(Icons.link),
                              label: const Text('Link gönder'),
                            ),
                            if (Platform.isAndroid)
                              OutlinedButton.icon(
                                onPressed: _apkPaylas,
                                icon: const Icon(Icons.share),
                                label: const Text('APK gönder'),
                              ),
                          ],
                        ),
                      ),
                      if (Platform.isAndroid)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('APK, bu telefondaki sürümdür.'),
                        )
                      else
                        const SizedBox(height: 16),
                    ]),
                    _kart('Topluluk', [
                      if (_sayacYukleniyor && _sayacaKatil)
                        const ListTile(
                          title: Text('Son 7 günde … kişi AfuDesk kullandı'),
                        ),
                      if (_sayac != null)
                        ListTile(
                          title: Text(
                            'Son 7 günde ${_sayac!['aktif7']} kişi AfuDesk kullandı',
                          ),
                          subtitle:
                              (_sayac!['aktif1'] != null ||
                                  _sayac!['toplam'] != null)
                              ? Text(
                                  'Bugün ${_sayac!['aktif1'] ?? 0} · Toplam ${_sayac!['toplam'] ?? 0}',
                                )
                              : null,
                        ),
                      SwitchListTile(
                        title: const Text('Sayaca katıl'),
                        value: _sayacaKatil,
                        onChanged: _sayacTercihi,
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Text(
                          'Yalnız rastgele bir numara gönderilir; ad, konum veya hesap bilgisi gitmez.',
                        ),
                      ),
                    ]),
                    if (Platform.isWindows)
                      CamKatman.arka(
                        margin: const EdgeInsets.only(bottom: 16),
                        child: SwitchListTile(
                          title: const Text('Bilgisayar açılınca hazır olsun'),
                          subtitle: const Text(
                            'Windows oturumun açıldığında arka planda bekler.',
                          ),
                          value: _arkaPlan,
                          onChanged: _arkaPlanMesgul ? null : _arkaPlanAyarla,
                        ),
                      ),
                    if (yayin != null)
                      TextButton(
                        onPressed: _mesgul || _cikiliyor ? null : _denetle,
                        child: const Text('Yeniden denetle'),
                      ),
                    if (denetim != null)
                      CamKatman.arka(
                        margin: const EdgeInsets.only(bottom: 16),
                        child: ListTile(
                          title: const Text('Son denetim'),
                          subtitle: Text(
                            '${denetim.day}.${denetim.month}.${denetim.year} '
                            '${denetim.hour.toString().padLeft(2, '0')}:'
                            '${denetim.minute.toString().padLeft(2, '0')}',
                          ),
                        ),
                      ),
                    if (hesap != null)
                      _kart('Hesap', [
                        ListTile(
                          title: Text(hesap.ad),
                          subtitle: Text(hesap.eposta),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton(
                                key: const Key('ayarlar_duraklat'),
                                onPressed: _mesgul || _cikiliyor
                                    ? null
                                    : _duraklat,
                                child: const Text('Bağlantıları duraklat'),
                              ),
                              TextButton(
                                onPressed: _mesgul || _cikiliyor
                                    ? null
                                    : _cikis,
                                child: const Text('Çıkış yap'),
                              ),
                            ],
                          ),
                        ),
                      ]),
                    if (_hesapBilgi != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _hesapBilgi!,
                            style: TextStyle(color: cam.ikincilMetin),
                          ),
                        ),
                      ),
                    if (_hesapHatasi != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _hesapHatasi!,
                          style: const TextStyle(color: Renk.tehlike),
                        ),
                      ),
                    _kart('Görünüm', [
                      ValueListenableBuilder<ThemeMode>(
                        valueListenable: temaModuBildirici,
                        builder: (context, mod, _) => Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                          child: CamKatman.yuzen(
                            yaricap: 16,
                            padding: const EdgeInsets.all(4),
                            child: SegmentedButton<ThemeMode>(
                              key: const Key('ayarlar_tema_secici'),
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  label: Text('Koyu'),
                                  icon: Icon(Icons.dark_mode_outlined),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  label: Text('Açık'),
                                  icon: Icon(Icons.light_mode_outlined),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  label: Text('Sistem'),
                                  icon: Icon(Icons.brightness_auto_outlined),
                                ),
                              ],
                              selected: {mod},
                              onSelectionChanged: (s) =>
                                  temaModuAyarla(s.first),
                            ),
                          ),
                        ),
                      ),
                    ]),
                    CamKatman.arka(
                      margin: const EdgeInsets.only(bottom: 16),
                      child: ExpansionTile(
                        key: const Key('ayarlar_gelismis'),
                        expansionAnimationStyle: gloryAnimasyonStili(context),
                        title: const Text('Gelişmiş'),
                        children: [
                          if (motor != null)
                            ListTile(
                              title: const Text('Bu cihazın adı'),
                              subtitle: Text(
                                motor.cihazAdi(),
                                key: const Key('ayarlar_cihaz_adi'),
                              ),
                              trailing: TextButton(
                                key: const Key('ayarlar_cihaz_adi_degistir'),
                                onPressed: _cihazAdiniDegistir,
                                child: const Text('Değiştir'),
                              ),
                            ),
                          if (motor != null && motor.baglantiVerilebilir)
                            SwitchListTile(
                              key: const Key('ayarlar_gelen_baglanti'),
                              title: const Text('Gelen bağlantılara hazır ol'),
                              subtitle: const Text(
                                'Kayıtlı cihazların kodsuz bağlanmasına izin verir.',
                              ),
                              value: motor.arkaPlanAcik,
                              onChanged: _gelenBaglantiAyarla,
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                key: const Key('ayarlar_tani_kopyala'),
                                onPressed: _taniKopyala,
                                icon: const Icon(Icons.copy_all_rounded),
                                label: const Text(
                                  'Sorun giderme bilgisini kopyala',
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _kart(String baslik, List<Widget> children) => CamKatman.arka(
    margin: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Text(
            baslik,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: GloryCamTemasi.of(context).ikincilMetin,
            ),
          ),
        ),
        ...children,
      ],
    ),
  );
}
