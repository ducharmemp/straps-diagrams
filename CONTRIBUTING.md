# Contributing to straps-diagrams

## Run the tests

Run every spec in the development shell, one busted process per file, because the specs assume a fresh Neovim:

```sh
nix develop --no-write-lock-file -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
```

Each spec prints `N successes / 0 failures` when it passes. `nix flake check --no-write-lock-file` runs the packaged checks; see the known issue below.

`STRAPS_ROOT` names the Straps checkout the specs load. The development shell sets it to the flake's Straps input unless it is already set, and `tests/helpers.lua` falls back to `.ref/straps`, then `../straps`.

Known issue: the flake's locked Straps input has no `straps.tabular` module, so the edge-list tests in `tests/sources_spec.lua` fail with the development shell's default `STRAPS_ROOT`. The loop stops at that first failing spec, so `tests/tool_spec.lua` and `tests/view_spec.lua` do not run. Run every spec against a current Straps checkout with `STRAPS_ROOT=/path/to/straps`. `nix flake check --no-write-lock-file` uses the locked input, so it fails for the same reason until `flake.lock` moves to a Straps revision that has `straps.tabular`.

## Live call-hierarchy check

`tests/live/calls.lua` runs the call-hierarchy source against a real pyright and prints the graph for `main` (outgoing) and `lex` (incoming):

```sh
nix shell nixpkgs#pyright -c nvim --headless -u NONE -l tests/live/calls.lua
```

Check that the outgoing graph is `main → parse → lex` with `×2` on the second edge.

## Documentation

Behavior changes go in `doc/straps-diagrams.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases.
