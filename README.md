# straps-diagrams

A `show_diagram` tool for [straps.nvim](https://github.com/ducharmemp/straps) agents. It draws a flow diagram (a directed graph laid out top-down) or a sequence diagram (participants and the messages between them) as box-drawing text in a scratch split beside the transcript. The plugin also adds a `# Diagrams` system-prompt section and a `skill.diagramming` entry that send the agent to the tool when an answer explains how control or data moves through code. Every node, edge, participant and message can carry a reference to a file and line. The tool does not open those files when drawing; `gf` and `]e` open them in a preview window.

This drawing is the output for nodes `normalize`, `lay out`, `route` and `open split`, and edges `normalize → lay out` (label `valid`), `lay out → route`, `route → lay out` (label `grow h`) and `route → open split`:

```
┌───────────┐
│ normalize │
└─────┬─────┘
      │
      │
      │ valid
      │
      ▼
 ┌─────────┐
 │ lay out │
 └──┬──────┘
    │   ▲
    └┐  │
     │  │
     │  │ grow h
     │  │
     │  └┐
     ▼   │
   ┌─────┴─┐
   │ route │
   └───┬───┘
       │
       ▼
┌────────────┐
│ open split │
└────────────┘
```

## Input

| Field | Meaning |
| --- | --- |
| `kind` | `"flow"` or `"sequence"`. Required. |
| `title` | Winbar text: one line, at most 200 cells, not made only of spaces. |
| `split` | `"vertical"` or `"horizontal"`; overrides the configured default when the tab has no diagram split yet. An existing diagram split is reused as it is. |
| `flow` | `{ nodes = [{ id, label?, ref? }], edges = [{ from, to, label?, ref? }] }`. Required for a flow diagram and refused for a sequence diagram. |
| `sequence` | `{ participants = [{ id, label?, ref? }], messages = [{ from, to, text, ref?, reply? }] }`. Required for a sequence diagram and refused for a flow diagram. |

A `ref` is `{ path, line }`, with `line` from 1 to 2147483647. The tool stores the path absolute: `~` and a leading `~/` expand to the home directory, a relative path joins Neovim's working directory, `.` and `..` collapse, and `$VAR` stays literal. A path that starts with `~` followed by a character other than `/` is refused. A label defaults to the id. Ids, labels, edge labels and message text wrap at `label_width` cells to at most `label_lines` lines; longer text is refused, and an id is checked even when a label is given. Widths are measured with `nvim_strwidth`, so the window does not affect them. In ids, labels, edge labels, message text and `title`, a character whose width is not 1 or 2 cells and a word that starts with a combining mark are refused. `ref.path` must be valid UTF-8. Those fields and `ref.path` refuse Unicode format characters, C0 and C1 controls and DEL, overlong UTF-8 encodings of any character, lead bytes F5 to FD, UTF-16 surrogates, and code points above U+10FFFF. The tool refuses an empty or duplicate id (text made only of spaces, including no-break and ideographic spaces, Hangul fillers and the blank braille pattern, counts as empty; the same rule applies to `title`), a tab or control character in any text, an unknown `from` or `to`, unknown keys (including `match` in a ref), and any count over its limit. A refusal returns `show_diagram: <reason>` and opens nothing.

A successful call returns `opened a flow diagram — <title> (N nodes, M edges, W×H cells; K references)` or the sequence equivalent with participants and messages. The title part is absent without a title. Notes follow after `; `: the number of edges drawn upward to close cycles, and a warning when the diagram is wider than its window.

## Flow layout

The layout is a layered (Sugiyama) layout written in Lua:

1. A depth-first search reverses each back edge it finds, which breaks every cycle; one reversed edge can break several cycles. Reversed edges draw upward, with `▲` under the original target's box. An edge from a node to itself draws as a `↻ label` row inside the node's box.
2. Each node takes the layer of its longest incoming path; a node with no incoming edges then moves down as far as its out-edges allow: one layer above its nearest target, or two above when that edge is labelled. A labelled edge spans at least two layers, and its label sits in the layer below the source, beside the edge's vertical line.
3. Barycenter sweeps and adjacent swaps reduce crossings. Median passes set the horizontal positions with a 2-cell gap between neighbours.
4. Each channel between two layers is routed by A* search over a grid, one edge segment at a time: a step costs 1, a bend 6, and a perpendicular crossing 30. When a segment finds no path, the channel reroutes with that segment first, up to twice per height, and then adds a row. A channel taller than 2 + 3 × its segment count is refused with `show_diagram: internal layout error: channel routing failed`. When a routed channel has more crossings than its port order forces, it is routed once more with rightward segments in ascending start column and leftward segments in descending start column, and the route with fewer crossings is kept; when that second routing exhausts `max_route_steps`, the first routing is kept.

Disconnected parts of the graph draw left to right in input order, top-aligned, 4 cells apart. The output is deterministic for a given input. A pair of layers where every node of 7 connects to every node of the next 7 exceeds the default `max_route_steps` and is refused with `show_diagram: max_route_steps (N) exceeded`. Split such a diagram or draw the dense part as one node.

Layout and routing run on Neovim's main thread, so Neovim stops responding until the call returns. A refused 10-by-10 complete bipartite flow held the main thread for 2.1 s at the default `max_route_steps` and for 6.1 s at the 3000000 upper bound (measured under `nvim -l` on one machine).

## Sequence layout

Participants draw as boxes in input order with a lifeline under each. Each message takes one lifeline row, its text rows, and one arrow row: `├──▶` rightward, `◀──┤` leftward, dashed (`┄`) when `reply = true`. A message whose `from` equals its `to` draws as a loop to the right of the lifeline on the three rows under its text. The gaps between lifelines widen so each message's text fits beside its sender. From 21 messages the participant boxes repeat at the bottom.

## Keys

| Key | Action |
| --- | --- |
| `gf`, `<CR>` | Open the reference at the cursor in a preview window. |
| `]e`, `[e` | Move to the next or previous element with a reference and open it in the preview window. |
| `g?` | Show the key reference. |

Moving the cursor over label text or an arrowhead shows the element's description and reference below the row. Focus stays in the diagram. The preview window is the first of these that exists: a window in the current tab that already shows the target file, the window that last showed a reference in the current tab, a new split below another editable window, or a new split below the diagram. A floating window, a window holding a Straps session, a special buffer, a `w:straps_view` view, `winfixbuf`, or a modified buffer that cannot be hidden is never used.

A new diagram reuses the diagram split in the current tab or opens one. The plugin keeps up to 20 diagram buffers, named `straps://diagram/<bufnr>` (with a `-N` suffix when that name is taken); find them with `:ls`. At the limit, a new diagram evicts the oldest diagram not shown in any window, else the diagram shown only in the window it reuses. When neither exists, the call is refused with `show_diagram: diagram history is full; close a diagram window before opening a new diagram`.

## References and file access

`show_diagram` opens no file. A ref is checked only for its shape, stored, and drawn; a ref to a missing file or to a line past the end draws like any other. The call result reports the number of refs and nothing about the files.

The file is opened when you press `gf`, `<CR>`, `]e` or `[e`. These checks run then, in order, and a refusal shows as a `straps_diagrams:` warning:

1. `.` and `..` collapse lexically, then the path resolves through symlinks; a path that does not resolve is refused with `no such file: <path>`.
2. A loaded buffer for the file is shown as it is, including unsaved edits.
3. Otherwise the target must be a regular file of at most 4 MiB that Neovim can read, and not one read through an autocommand (a `.gz` file under the gzip plugin, or a `.zip` or `.tar` file). Directories, FIFOs and devices are refused.
4. The file loads into a buffer and the cursor goes to the ref's line, clamped to the file's length.

Refusals from these checks, and a failed load, name the stored absolute path. Moving the cursor over an element shows that path relative to the working directory or home directory, with symlinks unresolved.

A file replaced between those checks and the load is loaded as it is at load time. A FIFO swapped in during that interval blocks Neovim. `straps/DESIGN.md:346` states the same limit for Straps: it cannot prevent filesystem races after its check.

What this means for an agent session:

- A call tells the agent nothing about the filesystem: not whether a path exists, its length, or its contents.
- The plugin refuses no path for its location: a ref to a Straps key file, or any other file that passes the checks above, opens in the preview window when the user presses `]e`. The jump returns nothing to the agent, but afterwards Straps tools can report the file: `context` lists the preview window's file path, and `diagnostics` called without a path returns the buffer's name and diagnostic messages when it has diagnostics. Straps' `read_file` reads key files without any jump.
- The plugin declares the tool with `capability = "read"`, which the ordinary Straps gate allows without asking outside contextual mode.

## Contextual mode

Straps contextual mode denies `show_diagram` before it draws. Straps also refuses to construct a contextual session while an extension prompt layer that Straps does not attest is registered, which includes `fn.system_prompt_layer.diagrams`. To use contextual mode, call `setup({ prompt_layer = false })`. That call removes the entry the plugin registered at load. A layer you redefined yourself under that name stays and still blocks contextual sessions.

## Install

With nixvim, import the module next to straps':

```nix
imports = [ straps.nixvimModules.default straps-diagrams.nixvimModules.default ];
plugins.straps.enable = true;
plugins.straps-diagrams.enable = true;
plugins.straps-diagrams.settings.label_width = 30;
```

With any other plugin manager, put this repository on the runtimepath after straps and call, after `require("straps").setup()`:

```lua
require("straps_diagrams").setup({})
```

Straps composes the system prompt from `fn.system_prompt_layer.*` entries in registration order, so `register()` defines the layer only once straps' own layers exist. The plugin file registers at load and again on `VimEnter`. A straps loaded later needs the explicit `setup()` call, which warns with `straps_diagrams: <reason>` when the layer cannot register. `require("straps_diagrams").status().prompt_layer` reports `registered`, `disabled by config.prompt_layer`, or `not registered: straps setup() has not run`.

## Configuration

`:help straps-diagrams` documents setup and the tool. `:checkhealth straps_diagrams` reports registration and warns when `ambiwidth=double` or `setcellwidths()` makes a diagram glyph wider than one cell, which misaligns diagrams. Setup rejects unknown keys, wrong types, integers outside the bounds below, and a `split` other than `"vertical"` or `"horizontal"`.

| Key | Default | Bounds | Meaning |
| --- | --- | --- | --- |
| `max_nodes` | `60` | 1–200 | Nodes per flow diagram. |
| `max_edges` | `150` | 0–400 | Edges per flow diagram. |
| `max_dummies` | `600` | 0–2000 | Dummy nodes for edges that span several layers plus one label node per labelled edge, summed over the diagram. |
| `max_cells` | `200000` | 1000–2000000 | Width × height of the drawn diagram. |
| `max_participants` | `12` | 1–40 | Participants per sequence diagram. |
| `max_messages` | `100` | 1–400 | Messages per sequence diagram. |
| `label_width` | `24` | 8–60 | Wrap width for labels and message text, in cells. |
| `label_lines` | `3` | 1–6 | Lines a label may wrap to. |
| `max_route_steps` | `1000000` | 10000–3000000 | A* expansions per diagram, summed over all channels. |
| `highlight` | `true` | | Place highlight extmarks. |
| `prompt_layer` | `true` | | Register the `# Diagrams` prompt section. |
| `split` | `"vertical"` | | Default split direction. |

Highlight groups, defined with `default = true`: `StrapsDiagramBox` (links to `Function`), `StrapsDiagramEdge` (`Comment`), `StrapsDiagramArrow` (`Special`), `StrapsDiagramRef` (`Underlined`, on text whose element has a reference). Each cell takes one group, in the order Ref, Arrow, Box, Edge.

## Registry entries

| Entry | Signature | Default |
| --- | --- | --- |
| `tool.show_diagram` | `(input, ctx) -> string` | Normalize the input, draw through `fn.diagrams_render`, open the split; capability `read`. |
| `fn.diagrams_render` | `(spec) -> { lines, spans, regions, notes }` or `nil, reason` | `lua/straps_diagrams/render.lua`. `spans` are `{ row, col_start, col_end, group }`; `regions` are `{ row, col_start, col_end, text, element, ref? }`. Rows and byte columns are 0-based with an exclusive end. `:StrapsEdit fn.diagrams_render` replaces the renderer. |
| `fn.system_prompt_layer.diagrams` | `(opts) -> string` | `lua/straps_diagrams/prompt.lua` `LAYER`. |
| `skill.diagramming` | prose | `lua/straps_diagrams/prompt.lua` `SKILL`: choosing a kind, ids and labels, refs, and what the reply says beside a diagram. |

## Tests

```sh
nix develop -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
nix flake check
```

`STRAPS_ROOT` names the straps checkout the specs load; the devShell sets it to the flake input unless it is already set, and `tests/helpers.lua` falls back to `.ref/straps` then `../straps`. Run one busted process per spec file: the specs assume a fresh Neovim.
