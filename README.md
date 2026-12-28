# n4-touchstudio

Air guitar that makes sound. A camera watches your hands: touch your fingertips together, pull your hands apart, and an electric guitar appears between them. One hand presses the frets, the other hits the strings.

**[Play it in the browser](https://afimeth.github.io/n4-touchstudio/)** · [Download the Mac app](https://github.com/afimeth/n4-touchstudio/releases/latest) · [Türkçe](#türkçe)

![The guitar in the browser demo, played by computed hands](docs/preview.png)

## How to play

| Do this | What happens |
|---|---|
| Touch your fingertips together, pull apart diagonally | The guitar appears. The upper hand is on the neck, so it works left- and right-handed |
| Rest a fingertip on a string | That string sounds the note of that fret, as far up as the board goes (22 at most). A string without a finger is open |
| Slide it along the string, or lift it | Slide and pull-off |
| Move the other hand across the strings | Each string sounds as you cross it. Faster is louder |
| Push a held string sideways, towards the middle of the neck | A bend, as far as a real string of that gauge would go up. The palm has to stay where it is |
| Lay the edge of the picking hand on the strings at the bridge | Palm mute, only for the strings under it |
| Flick your thumb | One string |
| Touch your fingertips together again | The guitar is put away |

`d` switches between distortion and clean. Every fingertip on the neck holds its own string at its own fret, in standard tuning (E A D G B E, A4 = 440 Hz), and the chord it makes is named. `p` switches to one chord for the whole hand. `h` shows your hands in 3D, coloured by depth, with a view from above. `g` switches between the solid guitar and the flat drawing. The guitar grows and shrinks with your distance from the camera and follows you when you move.

### The violin

Press `2` in the Mac app (`1` is the guitar). The same gesture brings it, held between your collar bone and your upper hand. It needs macOS 15.

| Do this | What happens |
|---|---|
| Move the lower hand as if it held a bow | The string sounds as long as the bow moves. Faster is louder, a still bow is silent |
| Raise or lower the bow hand | Hand high is the G string, then D, A, and hand low the E string. In between two strings sound together |
| Rest a fingertip on the fingerboard | The note is exactly where the finger is: there are no frets, so it can be out of tune. The name shows how far off, in cents |
| Rock the finger, or slide it | Vibrato and glide |

Tuning G3 D4 A4 E5 (A4 = 440 Hz), 328 mm strings. The four pale lines are where the fingers go in first position: 2, 4, 5 and 7 semitones above the open string. The Violin menu has an aid that slides the finger to the nearest semitone; it is off.

### The keyboard

Press `3`. The same gesture brings a 61-key keyboard with keys of real size (fewer if they do not fit into the picture). Hold both hands at one height and it lies down under them, then it stays still. It needs macOS 15.

| Do this | What happens |
|---|---|
| Hold a finger over a key | It is lit faintly: this is the key you will strike |
| Strike down | The key sounds until the finger goes up. Faster is louder |
| Hold the space bar | Sustain pedal |
| `←` `→` | One octave down or up |
| Fingertips together above the keys | It is put away |

The Keyboard menu has a piano, an electric piano and an organ, all calculated, no samples.

**MIDI**: every MIDI keyboard you plug in plays here, with its velocity and pedal, and its keys move on the screen. What you play in the air goes out as the MIDI source `n4-touchstudio`, which GarageBand, Logic and others can record.

## The Mac app

macOS 14 or later, Apple silicon. The solid guitar needs macOS 15; before that it is drawn flat. An iPhone as Continuity Camera gives 60 pictures a second and is clearly better than the built-in camera.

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

Nothing is sent anywhere. Pictures are only saved, on your Mac, if you start a recording with `--record file.mp4` or `scripts/n4-touchstudio measure`.

## How it works

1. **Detector**: Apple Vision finds 21 joints per hand on the Neural Engine, and the face a few times a second for distance.
2. **Watchers**: two independent programs check the detector. `MotionWatcher` knows how a hand moves, `ShapeWatcher` knows how a hand is built. A joint the detector lost is filled in; one that both contradict in the same way is corrected. A repaired joint can never play a note by itself.
3. **GuitarEngine**: turns joints into a guitar and into notes. No clock, no camera, no sound inside, so tests can play it.
4. **Pose and Scene3D**: the guitar is a solid object drawn by RealityKit between the camera picture and your cut-out hands. The colour and side of the light come from the room the camera sees. A hand farther from the camera turns the neck, slowly and by 14 degrees at most, and the frets are worked out in the same perspective, so what you see is what sounds. A string moves only between the finger and the bridge.
5. **Synth**: six plucked strings (Karplus-Strong), an amplifier, a speaker, echo and room. No samples.
6. **KeyboardEngine, Keys and Midi**: the layout of a real keyboard, notes made of up to 32 slightly stretched partials, and CoreMIDI in both directions.
7. **ViolinEngine and Bowed**: the bow and the fingers, and a string that sticks to the bow and slips again once in every turn. No samples here either.

`watch-judge` breaks joints of a recording on purpose and measures the repair. On two recordings, errors in thousandths of the picture height (the gap between two strings is 20), median / 95%:

| | lost thumb | other lost joint | jumped joint | delay |
|---|---|---|---|---|
| hold the last place | 5.8 / 83.5 | 6.0 / 63.3 | 60 / 60 | 0 ms |
| both watchers | 4.4 / 25.4 | 3.3 / 26.1 | 16 / 60 | 0.4 ms |

`scripts/n4-touchstudio measure` asks you for 24 presses and 12 plucks in under two minutes and shows how many were seen right. `--score folder` repeats that from the recording with a changed build.

`--hands3d clip.mp4 out.jsonl` writes every joint in 3D. The 3D hand model is MediaPipe's hand landmark model (Google, Apache-2.0), converted by `scripts/convert-hand-model.py` to run on the Neural Engine.

Tests: `swift test`. Replay a video without camera or speaker: `n4-touchstudio --replay in.mp4 out`. The guitar alone as a picture: `n4-touchstudio --guitar out.png`.

![The solid guitar](docs/guitar-3d.png)

## The browser demo

`docs/` is the same engine, sound and guitar in plain JavaScript, without a build step. Hands come from [MediaPipe](https://ai.google.dev/edge/mediapipe) (Apache-2.0), loaded from its public servers; your camera picture stays in the page. It has no watchers and no motion meter, and its hand model is weaker than Apple's, so the Mac app plays better.

## Limits

- The depth of a hand is rough. The neck turns with it, but by less than you do. The browser demo is still flat.
- The hands are cut out along their joints, not along their exact outline.
- Very fast strokes blur the hand, and some are missed.
- A bend has to follow a stroke: a string that is silent is not bent beforehand. The camera cannot see a finger lifted, so a slow move to the next string with a still palm is taken for a bend.
- The violin was only tried on computed hands and on guitar recordings, not by a violinist. How firmly the bow presses, plucking and high positions near the bridge are not read from the picture.
- The keyboard was tried on computed hands and with MIDI inside one Mac, not by a pianist or with a real MIDI keyboard. From the front, a finger that comes forward looks like one that goes down.
- It was tuned on one player.

## Licence

[AGPL-3.0-only](LICENSE).

## Türkçe

Ses çıkaran hava gitarı. Parmak uçlarını birleştir, ellerini çapraz aç: arada bir elektro gitar belirir. Bir elin perdede, diğeri tellerde. Solak da sağlak da çalar, üstteki el sapı tutar. Mac uygulamasında `2` kemanı getirir (`1` gitar): alttaki el yayı çeker, elin yüksekliği teli seçer, perde yoktur, nota parmağın durduğu yerdir. `3` klavyeyi getirir: parmağın üstünde durduğu tuşa vur, boşluk tuşu pedaldır. Takılan MIDI klavyeler de çalar, havada çaldıkların MIDI olarak GarageBand ve Logic'e gider.

- Tarayıcıda dene: https://afimeth.github.io/n4-touchstudio/
- Mac uygulaması: [Releases](https://github.com/afimeth/n4-touchstudio/releases/latest). İlk açılışta macOS engeller: Sistem Ayarları → Gizlilik ve Güvenlik → **Yine de Aç**.
- Kaynaktan kurmak için: `scripts/build-app.sh`

Görüntü hiçbir yere gönderilmez.
