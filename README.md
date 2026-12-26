# n4-touchstudio

Air guitar that makes sound. A camera watches your hands: touch your fingertips together, pull your hands apart, and an electric guitar appears between them. One hand presses the frets, the other hits the strings.

**[Play it in the browser](https://afimeth.github.io/n4-touchstudio/)** · [Download the Mac app](https://github.com/afimeth/n4-touchstudio/releases/latest) · [Türkçe](#türkçe)

![The guitar in the browser demo, played by computed hands](docs/preview.png)

## How to play

| Do this | What happens |
|---|---|
| Touch your fingertips together, pull apart diagonally | The guitar appears. The upper hand is on the neck, so it works left- and right-handed |
| Move the hand on the neck | Every fret, 0 to 12, has its own chord |
| Lift the index finger | The chord changes to the one two frets lower |
| Move the other hand across the strings | Each string sounds as you cross it. Faster is louder |
| Flick your thumb | One string |
| Touch your fingertips together again | The guitar is put away |

`d` switches between distortion and clean. The guitar grows and shrinks with your distance from the camera and follows you when you move.

## The Mac app

macOS 14 or later, Apple silicon. An iPhone as Continuity Camera gives 60 pictures a second and is clearly better than the built-in camera.

The download is signed ad hoc and not notarized by Apple, so macOS blocks the first start. Open it once, then go to System Settings → Privacy & Security and choose **Open Anyway**. To avoid that, build it yourself:

```bash
git clone https://github.com/afimeth/n4-touchstudio && cd n4-touchstudio
scripts/build-app.sh
```

This installs `~/Applications/n4-touchstudio.app` and registers a launchd service. The service does not open at login unless you ask for it, because an open app keeps the camera on.

```bash
scripts/n4-touchstudio                 # start | stop | status
scripts/n4-touchstudio autostart on    # open at every login
scripts/n4-touchstudio uninstall       # remove the service
```

Nothing is sent anywhere. Pictures are only saved if you start a recording with `--record file.mp4`.

## How it works

1. **Detector**: Apple Vision finds 21 joints per hand on the Neural Engine, and the face a few times a second for distance.
2. **Watchers**: two independent programs check the detector. `MotionWatcher` knows how a hand moves, `ShapeWatcher` knows how a hand is built. A joint the detector lost is filled in; one that both contradict in the same way is corrected. A repaired joint can never play a note by itself.
3. **GuitarEngine**: turns joints into a guitar and into notes. No clock, no camera, no sound inside, so tests can play it.
4. **Synth**: six plucked strings (Karplus-Strong), an amplifier, a speaker, echo and room. No samples.

`watch-judge` breaks joints of a recording on purpose and measures the repair. On two recordings, errors in thousandths of the picture height (the gap between two strings is 20), median / 95%:

| | lost thumb | other lost joint | jumped joint | delay |
|---|---|---|---|---|
| hold the last place | 5.8 / 83.5 | 6.0 / 63.3 | 60 / 60 | 0 ms |
| both watchers | 4.4 / 25.4 | 3.3 / 26.1 | 16 / 60 | 0.4 ms |

Tests: `swift test`. Replay a video without camera or speaker: `n4-touchstudio --replay in.mp4 out`.

## The browser demo

`docs/` is the same engine, sound and guitar in plain JavaScript, without a build step. Hands come from [MediaPipe](https://ai.google.dev/edge/mediapipe) (Apache-2.0), loaded from its public servers; your camera picture stays in the page. It has no watchers and no motion meter, and its hand model is weaker than Apple's, so the Mac app plays better.

## Limits

- The guitar is drawn flat. It scales with distance but does not turn in depth.
- Very fast strokes blur the hand, and some are missed.
- It was tuned on one player.

## Licence

[AGPL-3.0-only](LICENSE).

## Türkçe

Ses çıkaran hava gitarı. Parmak uçlarını birleştir, ellerini çapraz aç: arada bir elektro gitar belirir. Bir elin perdede, diğeri tellerde. Solak da sağlak da çalar, üstteki el sapı tutar.

- Tarayıcıda dene: https://afimeth.github.io/n4-touchstudio/
- Mac uygulaması: [Releases](https://github.com/afimeth/n4-touchstudio/releases/latest). İlk açılışta macOS engeller: Sistem Ayarları → Gizlilik ve Güvenlik → **Yine de Aç**.
- Kaynaktan kurmak için: `scripts/build-app.sh`

Görüntü hiçbir yere gönderilmez.
