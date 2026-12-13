local M = {}

M.LAYER = [[# Diagrams

When an answer explains how control or data moves through code (a request path,
a call chain, a state machine, module dependencies), call show_diagram instead of
drawing ASCII art in the reply. Use kind = "flow" for a directed graph of steps,
states or modules, and kind = "sequence" for messages exchanged over time between
participants. Give each node, edge, participant or message a ref = {path, line}
for the code it stands for, so the user can step through the code with ]e.
Refs are not checked when the diagram is drawn; a wrong line opens the wrong code.
For a call chain, pass source = { lsp_calls = { path, line, col, direction } } instead of
flow: the language server supplies nodes, edges and refs, so no ref can be wrong.
For a hierarchy where every node has one parent, call show_tree when it is registered.
Keep the reply to the conclusion; the diagram carries the structure.
See skill.diagramming for details. In Straps contextual mode, show_diagram is denied.]]

M.SKILL = [[Diagramming guidance for show_diagram, the long form of the "# Diagrams" prompt section.

Choose the kind:
- flow: a directed graph laid out top-down. Use it for call graphs, pipelines, state machines and module
  dependencies. Nodes are boxes; edges are arrows. Cycles are allowed; an edge that closes a cycle points
  upward. An edge from a node to itself draws as a ↻ row inside the node's box.
- sequence: participants as columns, messages as rows in time order. Use it for request/response exchanges
  between components, processes or agents. Set reply = true for a response; it draws dashed. A message
  whose from equals to is a self-message.

Ids and labels: ids are short and unique; the label defaults to the id. Labels wrap at the configured width
(24 cells by default) to at most 3 lines by default; a longer label refuses the call. Tabs and control
characters in labels you write are refused. A label built from a source is cut to fit and ends in …; its
blank, control and format characters become spaces, and NUL and invalid bytes become ?. Edge labels take space
in the layout, so label only the edges whose meaning is not obvious.

Refs: ref = {path, line}. A relative path resolves against Neovim's working directory; ~/ means the home
directory. The tool does not open the file when drawing, so read the code first and give the line where the named
function, type or block starts. A ref to a missing file draws; the user sees the error when opening it. A line
past the end opens the file at its last line without an error.

Sources: a flow diagram takes source in place of flow.
- source.lsp_calls = { path, line, col, direction, depth? }: the call hierarchy at that position. direction
  "incoming" draws who calls the function, "outgoing" what it calls; depth 1 to 6, default 2. Point line and
  col inside the function's name. The file must already be open in a buffer; the tool refuses otherwise and
  starts no language server. Edges run caller to callee; ×N marks N call sites. The result says when the
  graph was truncated at max_nodes or max_edges; lower depth or start nearer the code in question.
  It needs an attached language server with call hierarchy support; the refusal says which part is missing.
- An edge list: { format = "csv" or "json", path or bufnr, from, to, label? } naming columns of a file
  you wrote, for a graph a command produced (jj log parents, an import graph). show_diagram runs no command.
Prefer lsp_calls over a hand-written flow for anything the language server can see.

Size: keep a flow under about 30 nodes. Layers with many edges between them (every node of one layer connected to every
node of the next, 7 by 7 or more) exceed the routing budget and refuse; split such a diagram or summarise the
dense part as one node.

What goes in the reply next to the diagram: the conclusion and the one or two steps it rests on. Do not
describe the diagram edge by edge. Pair a diagram with set_findings when the user should also get a list of
locations outside the diagram's refs.]]

return M
