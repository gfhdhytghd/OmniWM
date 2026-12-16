# OmniWM HyprV

This branch builds on OmniWM v0.9.5. HyprV Input runs inside the window manager on its main run loop. There is no second mouse tap process. The optional integration is enabled by the presence of `~/.config/hyprv/integrated` at launch. It stays off while the standalone helper is running.

## Build and switch

Use the upstream pinned Swift toolchain and verified GhosttyKit framework. Run `HyprV/build.sh --install` on an Apple silicon Mac. Installation checks the existing designated requirement before replacing the app in ~/Applications. A mismatch stops installation with exit code 78. The build reads a signing certificate SHA-1 fingerprint from `~/.config/hyprv/signing-identity` unless `SIGN_IDENTITY` is set. Without either setting it uses ad-hoc signing. With the fingerprint file present, upgrades also check the staged app’s permissions before replacing an existing installation.

This is an upgrade for an existing HyprV laptop profile. Keep the panel, mode and firefox scripts in ~/.config/hyprv. They expect local Kitty, Firefox, AIHub and Chrome installations. The panel scripts do not ship browser profiles. Grant OmniWM HyprV Accessibility for window management and Screen Recording for workspace slides. Run `HyprV/activate.sh` to back up the old Luau profile, reload command and login agent, and switch. Use `HyprV/activate.sh restore` to return to the previous installation.

## Input

- Option-drag moves a float or carries a tiled window interactively. Option-Shift-drag resizes. Tiled changes use the selected window token and the native layout engine.
- Three fingers toggle the terminal vertically and AI Hub horizontally. Option changes those actions to Calendar and column movement.
- Option with a vertical four-finger swipe opens native Mission Control. Unmodified four-finger scrolling and workspace slides use OmniWM's gesture settings. With overscroll disabled, horizontal travel stops at the end columns. The settling spring limits forward velocity to avoid overshooting its target. A confirmed workspace handoff blends into the live desktop for 95 ms.
- A focus change can reorder floating windows behind the focused tile. The helper skips modal windows, attached sheets and same-app targets. This is best-effort ordering. The dropdown uses a regular titlebar-free Kitty window for reliable hiding and border tracking.
- The bundled CLI supports `omniwmctl hyprv term|hub|calendar|overview|battery`.

Window preview and motion ideas were evaluated against [tinywm](https://github.com/bbodi/tinywm) and [scrollwm](https://github.com/BUKOWSKIREAL/scrollwm). The implementation uses OmniWM's own preview surfaces and spring solver.
