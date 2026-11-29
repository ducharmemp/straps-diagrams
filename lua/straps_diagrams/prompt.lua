local M = {}

M.LAYER = [[# Diagrams

When an answer explains how control or data moves through code (a request path,
a call chain, a state machine, module dependencies), call show_diagram instead of
drawing ASCII art in the reply. Use kind = "flow" for a directed graph of steps,
states or modules, and kind = "sequence" for messages exchanged over time between
participants. Give each node, edge, participant or message a ref = {path, line}
for the code it stands for, so the user can step through the code with ]e.
Refs are not checked when the diagram is drawn; a wrong line opens the wrong code.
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
(24 cells by default) to at most 3 lines by default; a longer label refuses the call. Tabs and control characters are
refused. Edge labels take space in the layout, so label only the edges whose meaning is not obvious.

Refs: ref = {path, line}. A relative path resolves against Neovim's working directory; ~/ means the home
directory. The tool does not open the file when drawing, so read the code first and give the line where the named
function, type or block starts. A ref to a missing file draws; the user sees the error when opening it. A line
past the end opens the file at its last line without an error.

Size: keep a flow under about 30 nodes. Layers with many edges between them (every node of one layer connected to every
node of the next, 7 by 7 or more) exceed the routing budget and refuse; split such a diagram or summarise the
dense part as one node.

What goes in the reply next to the diagram: the conclusion and the one or two steps it rests on. Do not
describe the diagram edge by edge. Pair a diagram with set_findings when the user should also get a list of
locations outside the diagram's refs.]]

return M
