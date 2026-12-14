# straps-diagrams

The agent draws flow and sequence diagrams as text; press `gf` on a node to open the file it references. An extension for [Straps](https://github.com/ducharmemp/straps).

When an answer explains how control or data moves through code, the agent calls the `show_diagram` tool and the diagram opens in a split window beside the transcript. Each node, edge, participant and message can point at a file and line: press `gf` to open it, or `]e` and `[e` to step through every reference in a preview window. The agent can also build a call graph from your language server's call hierarchy (which functions call a function, or which functions it calls), or draw an edge list (one row per arrow) from a CSV or JSON file.

straps-diagrams makes no network requests of its own. Straps sends this extension's tool definition, tool results and prompt text to your session's provider with the rest of the session; the extension sends nothing else and costs nothing on its own. See `:help straps-diagrams-data`.

## Requirements

Neovim 0.11 or newer and Straps. Edge-list files need a Straps revision from 2026-12-13 or later; straps-suite installs one (`:help straps-diagrams-requirements` names the commit). Call graphs need a language server that supports call hierarchy.

## Install

Included in [straps-suite](https://github.com/ducharmemp/straps-suite) as `extensions.diagrams`.

Try it: `nix run github:ducharmemp/straps-diagrams#trynix`. `trynix` is a flake package that starts Neovim with Straps and this extension configured. The repo's `trynix` pins an older Straps that cannot read edge-list files; for those, use the suite's `trynix`. Without a key for TypeSafe, a third-party rating service, the suite's classifier denies every tool call it assesses; with a key it sends agent tool calls to TypeSafe, and some of them to Anthropic or OpenAI under your login. Enter the key with `read -rs TYPESAFE_API_KEY && export TYPESAFE_API_KEY` first. Then run `nix run github:ducharmemp/straps-suite#trynix`.

## Quick start

In a Straps session, ask "How does a request reach the database? Draw it." A flow diagram like this one opens in a split window:

```
 ┌────────┐
 │ router │
 └────┬───┘
      │
      ▼
 ┌─────────┐
 │ handler │
 └────┬────┘
      │
      ▼
┌──────────┐
│ database │
└──────────┘
```

Move the cursor over a box to see its reference, and press `g?` for the keys.

## Standalone install

The plugin file registers the extension when Neovim starts, so call `setup()` only to change options or when Straps loads after startup.

lazy.nvim:

```lua
{
  'ducharmemp/straps-diagrams',
  lazy = false,
  dependencies = { 'ducharmemp/straps' },
  main = 'straps_diagrams',
  opts = {},
}
```

Keep your Straps spec with its `setup()` call; lazy.nvim runs it before this extension's setup.

vim.pack (requires Neovim 0.12):

```lua
vim.pack.add({
  'https://github.com/ducharmemp/straps',
  'https://github.com/ducharmemp/straps-diagrams',
})
require('straps').setup()
require('straps_diagrams').setup()
```

Nixvim flake inputs:

```nix
{
  inputs.straps.url = "github:ducharmemp/straps";
  inputs.straps-diagrams.url = "github:ducharmemp/straps-diagrams";
}
```

Nixvim configuration:

```nix
{
  imports = [
    inputs.straps.nixvimModules.default
    inputs.straps-diagrams.nixvimModules.default
  ];
  plugins.straps.enable = true;
  plugins.straps-diagrams.enable = true;
  plugins.straps-diagrams.settings = { label_width = 30; };
}
```

## Configuration

Pass options to `setup()` or to the Nixvim `settings` attribute:

| Option | Default | Meaning |
| --- | --- | --- |
| `split` | `"vertical"` | Direction of the diagram split. |
| `label_width` | `24` | Wrap width for labels, in cells. |
| `max_nodes` | `60` | Nodes per flow diagram (1 to 200). |

See `:help straps-diagrams` for every option.

## File access

A guard is a policy function you install in Straps that can block tool calls. The tool reads an edge-list file or loaded buffer itself, so a guard you attach to `read_file` does not see or block that read. `gf`, `]e` and `[e` open any referenced file that passes the size and type checks, including the files where Straps stores API keys. If you use a guard to limit what the agent reads, see `:help straps-diagrams-refs`.

## Documentation

`:help straps-diagrams` covers the tool input, sources, layout rules, keys, file access and registry entries. `:checkhealth straps_diagrams` checks registration and whether your `ambiwidth` or `setcellwidths()` settings misalign diagrams.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the test commands.

## License

MIT. See [LICENSE](LICENSE).
