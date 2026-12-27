# Keyboard: US International for Portuguese, Spanish and English

The stock US International layout (`us`, variant `intl`) turns the quote,
backtick, tilde and caret keys into dead keys that combine with almost every
letter, so typing English and code goes wrong unless you press Space after
the quote:

| You type | Stock `us intl` | With this component |
| --- | --- | --- |
| `it's` | `itś` | `it's` |
| `"abc"` | `äbc"` | `"abc"` |
| `'c` | `ć` | `ç` |
| `"use"` | `üse"` | `üse"` (Spanish needs ü; type `"`, Space, `u`) |

`accents.XCompose` keeps only the accents Portuguese (Brazil), Spanish and
English use, and makes every other key after a dead key type both characters:

| Dead key | Accents | Example |
| --- | --- | --- |
| `'` | á é í ó ú, ç | `'e` → é, `'c` → ç |
| `` ` `` | à | `` `a `` → à |
| `^` (Shift+6) | â ê ô | `^o` → ô |
| `~` (Shift+`` ` ``) | ã õ ñ | `~n` → ñ |
| `"` (Shift+') | ü | `"u` → ü |

Capitals work the same way (`'E` → É). The quote followed by Space still
types the quote alone, so `'a'` in code needs `'`, Space, `a`. Pressing a dead
key twice types it twice (`''`, ` `` `), so a Markdown code fence is three
backticks as usual.

## Install

```bash
components/keyboard/keyboard.sh install   # also run by ./setup.sh
components/keyboard/keyboard.sh check
```

`install` writes `~/.config/hypr/keyboard.lua` (US International, keeping
Omarchy's Shift+CapsLock compose key) and requires it from `hyprland.lua`,
copies the table to `~/.config/omarchy-gaming-setup/accents.XCompose`, includes
it as the last line of `~/.XCompose` (later definitions win over the locale's
table), then reloads Hyprland and restarts fcitx5, which applies `~/.XCompose`.
The first install backs up `~/.XCompose`. Apps opened before the restart
may need reopening.

`keyboard.lua` is loaded after `input.lua`, so change the layout here rather
than in `input.lua`.

## Change the accents

Edit `DEAD_KEYS` in `generate_accents.py`, then regenerate and reinstall:

```bash
components/keyboard/generate_accents.py > components/keyboard/accents.XCompose
components/keyboard/keyboard.sh install
```

`tests/keyboard-test.sh` fails if `accents.XCompose` is stale.
