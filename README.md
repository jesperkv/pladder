<p align="center"><img src="docs/icon.png" width="160" alt="Pladder: a crayon fish saying bla bla"></p>

<h1 align="center">Pladder</h1>

**Free, fully local dictation for macOS, in Danish and English.** Hold a key, talk, let go: your words are typed where your cursor is. Nothing leaves your Mac. There's no account, no subscription, no cloud and no LLM.

Pladder ("chatter" in Danish) is a Wispr Flow–style dictation app built on Whisper running on Apple Silicon. It handles the way many Danes actually talk: Danish sentences full of English words.

<p align="center"><img src="docs/pill.png" width="220" alt="The Pladder pill while listening"></p>

![Dictations](docs/hub.png)

## What it does

- **Hold to talk.** Hold right ⌥ (or Fn) in any text field, talk, release. A small smoked-glass pill at the bottom of the screen shows you're being heard.
- **Hands-free.** Double-tap the key to keep listening. Click ■ or tap the key again to finish, or press Esc to cancel.
- **Types directly.** Text is inserted as keystrokes at your cursor. Your clipboard is never touched.
- **Danish + English in one sentence.** You can say "Kan du lige tjekke om deployet gik igennem og så merge PR'en til master?" and the English words survive.
- **Your words.** A personal dictionary biases recognition toward names and jargon, and fixed replacements correct anything it still gets wrong.
- **History and stats.** See every dictation, words per minute and time saved versus typing.
- **Two engines:**
  - **Præcis** (default): Whisper large-v3-turbo, best accuracy.
  - **Hurtig** (optional): svale-600M, a Danish Parakeet model that is roughly 10× faster but less accurate on English words.

![Dictionary](docs/dictionary.png)

## Requirements

- Apple Silicon Mac (M1 or newer)
- macOS 26 Tahoe or newer (the UI uses Liquid Glass)
- Command Line Tools for Swift: `xcode-select --install`. Full Xcode is not needed.
- [uv](https://docs.astral.sh/uv/) for the Python engine: `brew install uv`
- About 3 GB free disk (5 GB with the Hurtig engine)

## Install

```bash
git clone https://github.com/jesperkv/pladder.git
cd pladder
./install.sh            # or ./install.sh --fast to add the Hurtig engine
open Pladder.app
```

On first start, allow the microphone. Then turn Pladder on under **System Settings → Privacy & Security → Accessibility**, which it needs to type for you. The Settings page has a button that takes you there.

> **Tip:** If you pick Fn as the key, set **System Settings → Keyboard → Press 🌐 key to → Do Nothing**. Otherwise Fn also starts Apple's own dictation.

### Keeping permissions across rebuilds

Pladder is built and signed locally. Ad-hoc signing changes the app's identity on every build, so macOS asks for the microphone and Accessibility again each time you rebuild. To avoid that, create a self-signed code-signing certificate named **Pladder Local Signing**: open Keychain Access → Certificate Assistant → Create a Certificate, and choose type *Code Signing*. `app/build.sh` will use it automatically. You can also point it at any identity with `PLADDER_SIGN="<name>"`.

## How it works

```
Pladder.app (SwiftUI)                      engine/server.py (Python, MLX)
 ├─ global hotkey (NSEvent monitors)        ├─ Whisper large-v3-turbo  (Præcis)
 ├─ AVAudioEngine → 16 kHz PCM  ──HTTP──▶   ├─ svale-600M / Parakeet   (Hurtig)
 ├─ pill + hub (Liquid Glass)    127.0.0.1  ├─ word-list prompt, replacements,
 └─ types text via CGEvent       :47811     │  filler removal, silence guards
                                            └─ dictionary.json (hot-reloaded)
```

- The app starts the engine as a child process and talks to it over localhost only.
- Your words are passed to Whisper as an `initial_prompt` ("Ordliste: …"). That alone cut the word error rate from 16% to 12.5% on our test set.
- Short or silent recordings are dropped before they reach the model, and repeated sentences are collapsed, so Whisper can't hallucinate text out of silence.
- Data lives in `~/Library/Application Support/Pladder/`: history, dictionary and logs.

### Measured

Measured on an M1 Pro on 11 mixed Danish/English sentences from one speaker. It's a small test, so read these numbers as directional.

| Engine | Word error rate | Time per sentence |
| --- | --- | --- |
| Whisper large-v3-turbo + word list (Præcis) | 12.5% | ~1.5–2 s |
| Whisper large-v3-turbo, no word list | 16% | ~1.5–2 s |
| svale-600M (Hurtig) | ~25% | ~0.2 s |
| whisper.cpp large-v3-turbo, Metal | 13.9% | ~2.5 s |

## Development

```bash
app/build.sh                         # build Pladder.app
open Pladder.app --args --debug      # debug hooks: no permission window on launch
```

With `--debug`, the app listens for the distributed notification `local.pladder.debug`, whose object is a command. The commands are:

- `phase:listening`, `phase:handsfree`, `phase:transcribing`, `phase:done`, `phase:idle`
- `hub`, `hub:dictionary`, `hub:settings`, `hub:close`
- `seed`, `unseed`: add or remove demo history
- `feed:/path/to.wav`: run a WAV file through the real engine and typing path

## Uninstall

```bash
rm -rf Pladder.app ~/Library/Application\ Support/Pladder
defaults delete local.pladder.app
```

Also remove Pladder from System Settings → Privacy & Security → Accessibility.

## Logo

The talking crayon fish is drawn in code: `app/logo/make_logo.py` writes the SVGs and `app/logo/render.sh` rasterises them with headless Chrome.

## License

The code is MIT; see [LICENSE](LICENSE). The models are downloaded separately and come with their own licenses:

- Whisper is from OpenAI and is MIT.
- svale-600M is from 3dio-ai. Check [its model card](https://huggingface.co/3dio-ai/svale-600M) before you use it.

Pladder is not affiliated with Wispr or OpenAI.
