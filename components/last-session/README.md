# Session restore

Hyprland has no session restore: after a reboot, a logout or a crash, every
window is gone. This component installs the
[omarchy-last-session](https://github.com/asmyshlyaev177/omarchy-last-session)
shell plugin (`io.github.asmyshlyaev177.last-session`). It saves a snapshot
on every window change and, two seconds after the shell starts at the next
login, reopens each window on the workspace and monitor it was on.

```bash
components/last-session/last-session.sh install   # add, pin and enable
components/last-session/last-session.sh check     # pin, enabled, snapshot
components/last-session/last-session.sh dry-run
```

`install` adds the plugin with `omarchy plugin add`, checks it out at a
reviewed commit (v0.4.7, `b4f1b0a`), and enables it. The plugin runs
unsandboxed inside `omarchy-shell`, so it does not follow its main branch.
`omarchy plugin update` moves it off the pin, and `check` then fails until
`install` puts the pinned commit back. To upgrade, review the plugin's diff and
change `commit` in `last-session.sh`.

Snapshots are kept in `~/.local/state/omarchy-last-session/`. Settings live in
the plugin's own config; see its README.

## What comes back

- Windows on their workspace and monitor, with floating position and size,
  pinned, fullscreen and grouped state. On Scrolling workspaces, column
  widths too.
- Terminals (foot, Ghostty, kitty, Alacritty) in their working directory, or
  back in nvim, yazi, btop and the other TUIs it knows.
- Chromium browsers with their tabs. The plugin sets the clean-exit flag they
  need.

## Limits

- Unsaved edits and terminal scrollback are lost.
- Exact tiling is rebuilt only on Scrolling workspaces.
- Two windows of the same app can come back swapped.
- Restore is skipped if more than three windows are already open at login.
- Not yet tested: a game window left open at reboot. The plugin relaunches
  Steam windows through `.desktop` entries, so a game could start again at
  login. Close games before you reboot. To leave a window out, add its class
  (`hyprctl clients -j | jq '.[].class'`) to `exclude` in
  `~/.config/omarchy/last-session.ini`. Only exact names match, and Proton
  games each have their own `steam_app_<id>` class.
