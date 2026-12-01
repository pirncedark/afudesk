import 'package:flutter/material.dart';

import '../tema.dart';

/// Ağ gecikmesine göre renk: <30 ms yeşil-sarı, 30-80 sarı, >80 kırmızı.
Color gecikmeRengi(int ms) {
  if (ms < 30) return Color.lerp(Renk.basari, Renk.vurgu, .35)!;
  if (ms <= 80) return Renk.vurgu;
  return Renk.tehlike;
}

/// Gerçek ölçümü gösteren cam kart. Ölçülemeyen değer "—" kalır.
/// FPS Moonlight'in kendi katmanından okunur (dışarıdan okunamaz); burada yalnız hedef yazılır.
class OyunOlcumKarti extends StatelessWidget {
  final Stream<int?> rtt;
  final int hedefFps;
  const OyunOlcumKarti({super.key, required this.rtt, required this.hedefFps});

  @override
  Widget build(BuildContext context) {
    final sure = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    return CamKatman.yuzen(
      yaricap: 14,
      padding: const EdgeInsets.all(12),
      child: StreamBuilder<int?>(
        stream: rtt,
        builder: (context, anlik) {
          final ms = anlik.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Ağ gecikmesi: '),
                  TweenAnimationBuilder<Color?>(
                    tween: ColorTween(
                      end: ms == null ? Renk.soluk : gecikmeRengi(ms),
                    ),
                    duration: sure,
                    builder: (_, renk, _) => Text(
                      ms == null ? '—' : '$ms ms',
                      key: const Key('olcum_rtt'),
                      style: TextStyle(color: renk),
                    ),
                  ),
                ],
              ),
              Text(
                'FPS: oyun ekranında gösteriliyor / hedef $hedefFps',
                key: const Key('olcum_fps'),
              ),
              const Text(
                'Oyun içinde: Ctrl+Alt+Shift+S',
                style: TextStyle(color: Renk.soluk),
              ),
            ],
          );
        },
      ),
    );
  }
}
