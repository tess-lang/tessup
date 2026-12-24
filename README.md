# tessup

Self-hosted Rustup-style toolchain installer and manager for the **Tess** programming language (`https://tess-lang.dev/`).

## Quick Install

```bash
# Linux & macOS
curl -fsSL https://tess-lang.dev/install.sh | sh

# Windows (PowerShell)
irm https://tess-lang.dev/install.ps1 | iex
```

## Usage

```bash
tessup install latest        # Install latest Tess release (bin/tess + base/)
tessup install edge          # Install rolling main-branch pre-release build
tessup update edge           # Refresh the rolling edge build in place
tessup install 0.6.0         # Install a specific release version
tessup default 0.6.0         # Switch default active toolchain
tessup list --remote         # List available releases
tessup show                  # Show active toolchain and home directory
tessup link dev ./dist       # Link a local Tess dist directory or source checkout
tess +dev version            # Run a one-off command with a specific toolchain
tessup self-update           # Update tessup itself
```

## Environment Variables

- `TESSUP_HOME` — Toolchain installation root (default `~/.tess` on Unix, `%USERPROFILE%\.tess` on Windows)
- `TESSUP_TOOLCHAIN` — Override active toolchain for the current shell
- `TESSUP_REPO` — Compiler release GitHub repository (default `tess-lang/tess`)
- `TESSUP_SELF_REPO` — `tessup` release GitHub repository (default `tess-lang/tessup`)
- `TESSUP_DIST_SERVER` — Custom release mirror base URL (supports `file://` for offline/local testing)

## Building & Testing from Source

```bash
tess build --target=native
tess test --target=native
./test/e2e_local.sh
```

## License

Licensed under the **zlib License** — see [LICENSE](LICENSE).
