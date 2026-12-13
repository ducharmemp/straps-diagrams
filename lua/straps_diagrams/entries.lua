local M = {}

local TOOL_DOC = "Draw a flow diagram (directed graph, laid out top-down) or a sequence diagram (participants and messages)"
  .. " as text in a scratch split beside the transcript. Every node, edge, participant and message may carry"
  .. " ref = {path, line}; the tool does not read a ref's file when drawing. The user steps through the refs with ]e/[e and"
  .. " opens them with gf, so give the line where the named code starts. For a call chain, pass"
  .. " source.lsp_calls instead of flow: the language server supplies the nodes, edges and refs. For a graph a"
  .. " command produced, save it as CSV or JSON and pass it as source. Invalid input returns"
  .. " 'show_diagram: <reason>'. See skill.diagramming before the first call."

local function ref_schema()
  return {
    type = "object",
    additionalProperties = false,
    required = { "path", "line" },
    properties = {
      path = {
        type = "string",
        minLength = 1,
        description = "File the element refers to: valid UTF-8 without control or Unicode format characters. A relative path"
          .. " resolves against Neovim's working directory and ~/ means the home directory; ~ followed by any other"
          .. " character is refused.",
      },
      line = { type = "integer", minimum = 1, maximum = 2147483647, description = "1-based line in that file." },
    },
  }
end

function M.tool_schema()
  local function element(extra, required)
    local props = { ref = ref_schema() }
    for k, v in pairs(extra) do props[k] = v end
    return { type = "object", additionalProperties = false, required = required, properties = props }
  end
  local str = function(desc) return { type = "string", minLength = 1, description = desc } end
  return {
    type = "object",
    additionalProperties = false,
    required = { "kind" },
    properties = {
      kind = { type = "string", enum = { "flow", "sequence" }, description = "Diagram kind." },
      title = str("Title shown in the winbar: one line of at most 200 cells, without control or Unicode format characters."),
      split = { type = "string", enum = { "vertical", "horizontal" }, description = "Split direction." },
      flow = {
        type = "object",
        additionalProperties = false,
        required = { "nodes" },
        description = "Required when kind is flow and source is absent; refused when kind is sequence.",
        properties = {
          nodes = { type = "array", minItems = 1, items = element({ id = str("Unique node id."), label = str("Box text; defaults to id.") }, { "id" }) },
          edges = { type = "array", items = element({ from = str("Source node id."), to = str("Target node id."),
            label = str("Edge label.") }, { "from", "to" }) },
        },
      },
      source = {
        type = "object",
        additionalProperties = false,
        description = "Flow only, in place of flow. Either lsp_calls alone, or a CSV/JSON edge list: format, exactly one"
          .. " of path or bufnr, optional start_line/end_line on a loaded buffer, and the from, to and optional label"
          .. " column names. Nodes are the distinct from/to values. show_diagram runs no command.",
        properties = {
          lsp_calls = {
            type = "object",
            additionalProperties = false,
            required = { "path", "line", "col", "direction" },
            description = "Build the graph from the language server's call hierarchy at a position. The file must already"
              .. " be open in a Neovim buffer. Each node gets a ref from the server. Edges point from caller to callee.",
            properties = {
              path = str("File holding the function."),
              line = { type = "integer", minimum = 1, maximum = 2147483647, description = "1-based line of the function name." },
              col = { type = "integer", minimum = 1, maximum = 2147483647, description = "1-based byte column inside the function name." },
              direction = { type = "string", enum = { "incoming", "outgoing" },
                description = "incoming: who calls it; outgoing: what it calls." },
              depth = { type = "integer", minimum = 1, maximum = 6, description = "Call levels to follow; default 2." },
            },
          },
          format = { type = "string", enum = { "csv", "json" }, description = "Edge list format." },
          path = str("Edge list file; a loaded buffer for the file takes precedence."),
          bufnr = { type = "integer", minimum = 1, description = "Loaded buffer holding the edge list." },
          start_line = { type = "integer", minimum = 1, description = "First buffer line, header included." },
          end_line = { type = "integer", minimum = 1, description = "Last buffer line." },
          from = str("Column naming the edge's source node."),
          to = str("Column naming the edge's target node."),
          label = str("Column holding the edge label."),
        },
      },
      sequence = {
        type = "object",
        additionalProperties = false,
        required = { "participants" },
        description = "Required when kind is sequence; refused when kind is flow.",
        properties = {
          participants = { type = "array", minItems = 1, items = element({ id = str("Unique participant id."),
            label = str("Box text; defaults to id.") }, { "id" }) },
          messages = { type = "array", items = element({ from = str("Sender id."), to = str("Receiver id; equal to from for a self-message."),
            text = str("Message text."), reply = { type = "boolean", description = "Draw dashed, as a reply." } },
            { "from", "to", "text" }) },
        },
      },
    },
  }
end

M.TOOL_SRC = [[return function(input, ctx)
  return require("straps_diagrams").show_diagram(input, ctx)
end]]

M.RENDER_SRC = [[return function(spec)
  return require("straps_diagrams.render").render(spec)
end]]

M.LAYER_SRC = [[return function(opts)
  return require("straps_diagrams.prompt").LAYER
end]]

M.LAYER_NAME = "fn.system_prompt_layer.diagrams"

function M.register_tool(define)
  define({
    name = "tool.show_diagram",
    kind = "tool",
    doc = TOOL_DOC,
    input_schema = M.tool_schema(),
    capability = "read",
    source = M.TOOL_SRC,
  })
  define({
    name = "fn.diagrams_render",
    kind = "fn",
    doc = "Draw a normalized diagram spec. (spec) -> { lines, spans, regions, notes } or nil, reason."
      .. " spans are { row, col_start, col_end, group }; regions are { row, col_start, col_end, text, element, ref? };"
      .. " rows and byte columns are 0-based, col_end exclusive.",
    source = M.RENDER_SRC,
  })
  define({
    name = "skill.diagramming",
    kind = "skill",
    doc = "Before calling show_diagram: choosing flow or sequence, ids, labels, refs, and what the reply says beside a diagram.",
    source = require("straps_diagrams.prompt").SKILL,
  })
end

function M.register_layer(define)
  define({
    name = M.LAYER_NAME,
    kind = "fn",
    doc = "Prompt layer: \"# Diagrams\" section sending the agent to show_diagram for structure and flow explanations.",
    source = M.LAYER_SRC,
  })
end

return M
