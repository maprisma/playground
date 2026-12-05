# Maprisma Playground

Try out the AI agents on your computer, one test per tab:
- **Analyze** (the test-tube symbol in the header): see at a glance what an agent and its model can
  do.
- **Chess:** play against Claude Code, Codex, Hermes or Pi, or let two of them play each other.
  An agent that runs on a local LLM plays with that model.
- **Automaton:** watch a cellular automaton.
- **Speed and cost:** compare how fast the agents answer and what it costs.
- **Head to head:** judge two answers blind.
- **Vision:** test what they see in a picture.
- **Generate:** make pictures from a text on your own graphics card with stable-diffusion.cpp.
- **Model servers:** ask models on LLM servers at 127.0.0.1 and see their tokens per second.

It is the Flutter port of [AI Playground](https://github.com/uBruckhaus/omarchy-ai-playground), the
Omarchy plugin, for **KDE Plasma** and **COSMIC**. It goes with
[Maprisma](https://github.com/maprisma/maprisma), which shows and changes how the agents are set up;
Maprisma Playground asks them. The exceptions are Analyze and a chess video read by a local
model, which may set up that model for pictures (see "Shared settings Analyze and Chess may change"
below).

**It works with every installed coding agent Maprisma knows:** Claude Code, Codex, Hermes and Pi with
their own settings (pictures, thinking time, chess), the others of Maprisma's helpers list (Gemini CLI,
Antigravity, Cursor, Copilot, Grok, Oh My Pi, OpenClaw …) for questions, as that list runs them; one
nobody has tried yet is marked "(untested)". After a newer Maprisma list: copy its
`data/helpers.json` to `packages/maprisma_playground_core/data/` and run `tools/gen-helpers.py`.

**The AI helper chosen for every Maprisma app** (Maprisma Settings → AI, stored in
`~/.config/maprisma-ai/settings.json`) is where a test of one agent starts: Analyze, the chess
opponent and the agent that reads a chess video. Choosing another one on a tab is for that tab
only; Maprisma Playground never changes the shared choice. "Automatic" means the first llama.cpp or
LM Studio model server that is ready, else an Ollama model, else the first agent that is (an agent
such as Pi or Hermes counts as an agent even when it runs a local model). That is an order of
preference, not a promise about where a question ends up (see Privacy). The choice is read and
resolved with maprisma-kit's `readSharedHelper` / `resolveSharedHelper`.
A chosen helper that is not set up here, or cannot do what a tab needs (play chess, see the
pictures of a video), is **never replaced by another one**: the tab says so and nothing is chosen
until you pick one yourself. When the agent reading a chess video finds no game in its text and
cannot see pictures, the import stops and asks you to choose one that sees, rather than handing the
video to another agent.

![Maprisma Playground](preview.png)

## Install

With [Maprisma Settings](https://github.com/maprisma/manager): **Install** on Maprisma Playground.

As an AppImage (x86_64, no install): download `Maprisma-Playground-<version>-x86_64.AppImage` and its
`.sha256` from [Releases](https://github.com/maprisma/playground/releases), then

```sh
sha256sum -c Maprisma-Playground-*-x86_64.AppImage.sha256
chmod +x Maprisma-Playground-*-x86_64.AppImage
./Maprisma-Playground-*-x86_64.AppImage
```

The AppImage is the app window only: the bar icons (COSMIC applet, KDE tray) come with the
installed version. The release also has `maprisma-playground-<version>-x86_64.tar.gz` (the built
bundle with the core CLI and bar icons, desktop entries and icons). Releases are built with
`tools/build-release.py` and `packaging/build-appimage.py`.

From the source (Flutter, Dart, cargo; no root needed):

```sh
git clone https://github.com/maprisma/playground.git maprisma-playground
cd maprisma-playground
FLUTTER=/path/to/flutter/bin tools/install-local
```

This installs into `~/.local/lib/maprisma-playground`, with links in `~/.local/bin`, a desktop
entry and icons.
- **KDE Plasma:** a tray icon (a gamepad, green while work runs) is started and starts again at login. The Maprisma Icons
  panel widget shows it with the other Maprisma apps.
- **COSMIC:** add "Maprisma Playground" in Settings › Desktop › Panel › Applets.

A click on the icon opens Maprisma Playground; when the window is shown (focused or not) it hides
it while something runs (a game, a generation, an agent, a download) and closes it otherwise
(`maprisma-playground --toggle`). Esc on a tab does the same. `maprisma-playground --test chess`
opens a tab (or `--test analyze` the Analyze page), including in a window that is already open.

Optional tools, each only for the feature named:
- `yt-dlp`, `ffmpeg` and `ffprobe`: reading a chess game from a video, and video frames on Vision.
- `spectacle` (KDE), `cosmic-screenshot` (COSMIC) or `grim`: Screenshot on Vision.

## The tabs

The tabs fill the header's width and wrap onto more lines in a narrow window; the symbols at the
right stay in view: the test tube (Analyze), ⓘ (Information) and the gear (Settings). Each opens a
page with a Back button, lit while it is open.

- **Analyze** (the test-tube symbol in the header, beside ⓘ and the gear): pick an agent and one of
  its models. There is one card per capability (text,
  pictures, chess videos, thinking time, chess, context, making pictures), with a mark: green ✓
  can, red ✗ cannot, yellow ! only slowly, ? not stated. A few short test questions are asked; the
  rest is read from the agent's own settings and model lists.
- **Chess:** play against an agent, or let two agents play each other (also agents that run on local
  models), each with its own strength.
  - The board checks every move. An agent that answers with an illegal move is asked again.
  - You can set up a position by hand.
  - Games are saved, replayed move by move, renamed and saved as PGN.
  - A game can be read from a chess video (a file or a YouTube link).
- **Automaton:** a cellular automaton you draw on. It has Life-like rules in B/S notation (Conway's
  Life, HighLife, Seeds, Day & Night, Brian's Brain …, or your own), patterns such as the glider
  and the Gosper glider gun, random fill, step, speed, and wrapping edges. Nothing is asked of any
  agent.
  - The text under the heading tells what the chosen scenario does.
  - The ⓘ beside the rule explains the scenario; the ⓘ beside Draw cells explains drawing in it
    (or the pattern, with a note when it is made for Conway's Life but another rule is chosen).
    Read more is one drop-down with all their links, opened in the browser.
- **Speed and cost:** one question to several agents and local models; their answers side by side,
  with time, tokens and cost where the agent reports them.
- **Head to head:** one question to two agents or local models. You pick the better answer. In
  **Blind** mode you see who wrote which only afterwards. The score is kept.
- **Vision:** a picture, a screenshot or four frames of a video, for the agents that can see and
  run without tools (Claude Code, Pi). Pictures are scaled down and saved again first, so no photo
  metadata goes out.
- **Generate:** a picture from a text, made on your graphics card with
  [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp) and the
  [Z-Image-Turbo](https://huggingface.co/leejet/Z-Image-Turbo-GGUF) model. The first time, **Set
  up** downloads the program (about 40 MB) and the model with its text encoder (about 11 GB), each
  file checked against its SHA-256.
- **Model servers:** one question to a model of an LLM server that answers at 127.0.0.1 (llama.cpp,
  LM Studio, Ollama, vLLM, Jan, KoboldCpp), with its time and tokens per second, optionally
  compared with a second model. When two models might not fit in the graphics card's memory
  together, you are asked first.

Keys:
- Ctrl+1 … Ctrl+7 switch tabs.
- Ctrl+, opens the settings.
- Esc or Backspace goes back from Analyze, Information, Settings and the saved games.
- F12 saves a picture of the window to `~/Pictures/Maprisma Playground/` and asks for an optional
  note about what is wrong (a `.txt` next to it). Settings › F12 saves a screenshot turns it off.

**Dictation** (Omarchy): the microphone in the lower right corner of a question field (Speed and
cost, Head to head, Vision, Generate, Model servers) works like Omarchy's dictation key: it starts
dictation with the cursor at the end of the field, or stops it when it runs.

**Corners** (Settings): like the desktop's windows, slightly rounded (6 px), rounded (12 px) or
square. Every control follows it in three sizes: cards, dialogs, pop-ups, the chess board and the
automaton grid take the full radius; buttons, choice boxes and fields at most 8 px; check boxes,
slider tracks, progress bars and colour swatches at most 4 px. Square squares all of them.

**Languages:** English, Deutsch, Français, Español, Italiano, Português, Nederlands and Polski, as
AI Playground has them. The language follows the system unless Settings › Language picks one.

## How the agents are asked

Each agent is started once per question, the way its own command line offers for one prompt and one
answer:
- `claude -p --tools ""`: no tools.
- `hermes -z`: only its in-memory task list.
- `pi -p --no-tools --no-mcp --no-skills --no-context-files`: no tools.
- `codex exec --sandbox read-only`: Codex keeps its tools, inside its read-only sandbox. That is why
  it is never given anything from outside (see below).

The rules for each run:
- It runs in an empty private folder (created 0700, deleted afterwards).
- It has a time limit, and its answer is read with a size limit.
- Its whole process group is stopped when the time is up, when you cancel, or when the app closes.
- Claude Code, Codex and Pi get the question on stdin. Hermes takes it only as an argument.
- Every program is started as an argument list, never through a shell.
- Nothing an agent answers is run.
- What comes from the web (a video's captions, pictures) goes only to agents without any tools.
  Codex's read-only sandbox can still read files, so it never gets it.

## Shared settings Analyze and Chess may change

When Analyze tests pictures with a local model, or a chess video is read with one, the model is
first set up to see pictures where it can be. That happens by itself, without a click:
- A llama.cpp model whose vision file (`mmproj*.gguf`) lies next to its model file gets it added
  to `~/.config/llama.cpp/models.ini`; llama.cpp is then restarted with
  `systemctl --user restart llama-server.service` if it runs and nothing else is using it.
- A Pi model entry in `~/.pi/agent/models.json` gets pictures switched on (and its thinking switch
  where the model has one).
- Before either file is changed, the old one is backed up to
  `~/.local/state/ai-playground/backups/<time>/` (the AI Playground plugin's place, shared with it),
  and the new one is written in one step.

A llama.cpp model without its vision file is never looked up by itself. The Pictures card then
offers **Look up on Hugging Face…**: you type the model's repository (`publisher/name`), and only
that name is sent to `huggingface.co`, never the names of your folders. If a vision file is found
there, **Download the vision file** puts it next to the model (checked by size and SHA-256) and adds
it to `models.ini` as above.

Model servers are never started or stopped automatically for a test (`llama-server`, `vllm`,
`jan`, `koboldcpp`, `ollama`, `lmstudio`): when the server a test needs is not running, the test
reports `<server> is not running` (for example `llama.cpp is not running` or `Ollama is not
running`).

These settings belong to the local LLM and Pi, so removing Maprisma Playground leaves them in place.
Nothing else outside `~/.config/maprisma-playground`, `~/.local/share/maprisma-playground` and the
backups above is changed.

## Privacy

**Every page names who gets the question before you send it**, right above its Ask (Speed and
cost, Head to head, Vision, Model servers, Analyze, the chess opponent, the agent that reads a chess
video): the agent, or the model server with its address and model, e.g. "llama.cpp at
127.0.0.1:8080 (gemma)". The warning beside it is always shown: it may pass your question on to
other services (for example a cloud model); Maprisma Playground cannot check this. That holds for a
model server at 127.0.0.1 too (Ollama may run a cloud model, and any server there could be a proxy
that forwards the question), so Maprisma Playground makes no promise about where a question ends
up. The core's command line (`ask <agent> <question>`) prints the same note on stderr first.

The agents send the question to their own providers, as they always do; Maprisma Playground adds
nothing. LLM servers at 127.0.0.1 are asked only when they run under your own account, and without
a proxy setting: after connecting and before the first byte, Maprisma Playground looks up the socket
that accepted that very connection and refuses (sending nothing) unless it is yours. Generate downloads only from GitHub (stable-diffusion.cpp's release, checked by its
published digest) and Hugging Face (files pinned by size and SHA-256). Hugging Face's API is asked
for a vision file only when you click **Look up on Hugging Face…** on the Analyze page, with the
repository name you type; the file it offers is downloaded only when you click **Download the vision
file**, checked against the size and SHA-256 that API reported. Settings and saved games stay in
`~/.config/maprisma-playground`.

**Screenshots** (F12) are saved only when you press it, in `~/Pictures/Maprisma Playground/` (the
pictures folder of `user-dirs.dirs`), as new files readable only by you (folder 0700, files 0600,
never over an existing file or through a link), and only into a real folder of yours that others
cannot write to; a file is written completely or not at all. A note you type goes next to it as a
`.txt`. The
window draws itself into the picture: no screenshot program is started, and the picture is only
saved as that file.

**Dictation**: when Maprisma's voice service (`maprisma-voice`) is installed and ready, the
microphone beside a question field uses it on any desktop: it runs `maprisma-voice dictate` (an
argument list, never a shell), the words go in at the cursor and what it hears so far shows greyed
under the field; where speech is recognised (it may be a cloud service) is that service's
setting. Without it, on Omarchy, the microphone works like Omarchy's dictation key: it puts
the cursor at the end of the field and runs `omarchy-dictation toggle` (the backend set in Setup ›
Defaults › Dictation, e.g. Superwhisper), which starts dictation or stops it when it runs; that
program writes what you say at the cursor and shows its own recording indicator. Maprisma
Playground keeps no recording state and records nothing itself; where the words are recognised (it
may be a cloud service) is the backend's setting. No backend set up yet: a click on the
microphone explains how (Setup › Defaults › Dictation) and can open that menu. Away from Omarchy
and without `maprisma-voice` there is no microphone. The programs are started as argument lists, never through a shell, and the
backend's name is read bounded (64 KiB, 3 s).

**Automaton**: the ⓘ windows' "All links" list opens fixed `https://en.wikipedia.org/wiki/…` addresses
(listed in `automaton_info.dart`) in your browser, only when you choose one.

## Building and testing

```sh
cd packages/maprisma_playground_core && dart test     # the core: rules, runner, agents, chess, automaton
cd flutter_app && flutter test                        # the window
cd bar && cargo test                                  # the tray's menu
```

Live checks of the real app with your agents and local LLMs (they ask Claude Code a few short
questions, which costs a little of its plan, and the small Gemma model on Ollama when it is there):

```sh
cd flutter_app
MAPRISMA_PLAYGROUND_NON_UNIQUE=1 XDG_CONFIG_HOME=$(mktemp -d) flutter test integration_test/live_test.dart -d linux
```

The plan and the reviews are in `docs/`. The core speaks the protocol in `docs/protocol.md`.

## License

MIT, like AI Playground.
