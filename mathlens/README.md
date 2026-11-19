# mathlens

A local "Google Lens for homework". Press **Super+Shift+S**, drag a box around a math or
physics problem, and a popup shows what it read plus a worked solution. Local models
come first, with Claude Code on your subscription as the fallback. No paid APIs, and no API keys.

## Keys

| Key | Does |
|---|---|
| **Super+Shift+S** | Drag a box and solve it. Esc cancels the selection. |
| **Super+Ctrl+S** | Switch the default model (a notification names it) |
| Esc | Close the popup and stop the current run |
| Ctrl+1 to Ctrl+3, Ctrl+M | Pick a model, or cycle to the next |
| Ctrl+R | Re-run with the selected model (Stop, while one is running) |
| Ctrl+Shift+A / Ctrl+Shift+C | Copy the final answer / the full solution (Markdown + LaTeX) |
| Ctrl+Shift+O | Second opinion from another model |
| Ctrl+L, then Enter | Ask a follow-up (Shift+Enter for a new line) |

The popup's keys can be changed in `[keys]` in the config. The two Super binds live in
`dotfiles/niri/mathlens.kdl`, which is only included while mathlens is on.

## Switching models

| Name | Model | Runs |
|---|---|---|
| `accurate` (default) | Qwen3.8-27B | this PC |
| `alt` | Gemma 4 26B A4B | this PC |
| `claude` | Claude Code, on your subscription | Anthropic's cloud |

Click one in the popup, press the keys above, or use the command line:

```
mathlens --model accurate       # this one problem only
mathlens --cycle-model          # change the default
mathlens --image problem.png    # solve a file instead of capturing
mathlens solve --image problem.png --model alt     # no popup, prints the answer
```

Turn on **Verify** in the popup to solve twice and get a warning if the answers disagree.
`verify_with` in the config picks a second model; by default it re-solves with the same one.

If a local model's server is down or errors, mathlens tries Claude, and the popup says
so. Change the order or turn it off in `[fallback]`.

## Logging in to Claude Code

Run `claude`, then `/login`, and choose your subscription. `claude auth status` checks it.

mathlens runs `claude -p` with paid-API variables such as `ANTHROPIC_API_KEY` removed, so
it uses your subscription. If Claude Code still reports API credentials, mathlens stops it
as soon as it says so. It can only read the screenshot, in a temporary folder.

## Changing the theme source

Set `source` under `[theme]` in the config, then close and reopen the popup process
(`pkill -f 'bin/mathlens --serve'`):

| `source` | Colours come from |
|---|---|
| `rice` (default) | `~/.config/rice/colors`, updated live as `rice-theme` and your wallpaper change |
| `wal` | `~/.cache/wal/colors.json` |
| `static` | The `static` colours in the config |

## Files

| Path | What |
|---|---|
| `~/.local/share/mathlens` | Link to `mathlens/` in the sanganak repo: code, tests, tools |
| `~/.config/mathlens/config.toml` | Models, prompt, fallback order, TTL, keys. Run `mathlens backend render` after changing `[local]` or `[models.*]` |
| `~/.local/share/models` | Model files (about 25 GiB). `tools/fetch-models.sh` downloads them again |
| `~/.cache/mathlens/captures` | Your last 30 screenshots |
| `~/.cache/mathlens/popup.log` | Popup errors |

`mathlens backend status` shows whether the model server is up and what's loaded. Models
unload after 10 idle minutes (`ttl_seconds`) to free the VRAM.

## Turning it on and off

mathlens is optional, because its models take about 25 GiB. Finish setup asks, and
`sanganak-mathlens` (or "mathlens on / off" in the sanganak menu) changes it any time.

```
sanganak-mathlens            # shows the state and lets you choose
sanganak-mathlens status
sanganak-mathlens enable     # packages, links, models, server, binds. Re-run to resume a download
sanganak-mathlens disable    # stops it and deletes the models
```

Off stops the model server and removes the binds, links, models and saved screenshots.
Your settings in `~/.config/mathlens` stay, and so do the packages (about 0.4 GiB);
`disable` prints the command that removes them.
