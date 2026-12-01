dofile("tests/smoke.lua")

local function eq(expected, actual)
  assert(vim.deep_equal(expected, actual), ("Expected %s, got %s"):format(vim.inspect(expected), vim.inspect(actual)))
end

local function wait_for(condition)
  assert(vim.wait(1000, condition), "Timed out waiting for the LSP client")
end

local function start_server(name, capabilities, reply)
  vim.lsp.config(name, {
    cmd = function(dispatchers)
      local id = 0
      local closing = false
      local function terminate()
        closing = true
        vim.schedule(function()
          dispatchers.on_exit(0, 0)
        end)
      end
      return {
        request = function(method, params, callback, complete)
          id = id + 1
          local request_id = id
          vim.schedule(function()
            if complete then
              complete(request_id)
            end
            if method == "initialize" then
              eq(
                { "string", "enum", "file", "lazyEnum", "bool", "number" },
                params.capabilities.experimental.interactiveResolve.inputTypes
              )
              callback(nil, { capabilities = capabilities }, request_id)
            elseif method == "shutdown" then
              callback(nil, nil, request_id)
            else
              callback(nil, reply(method, params), request_id)
            end
          end)
          return true, request_id
        end,
        notify = function(method)
          if method == "exit" then
            terminate()
          end
          return true
        end,
        is_closing = function()
          return closing
        end,
        terminate = terminate,
      }
    end,
  })
  local config = assert(vim.lsp.config[name], "Missing test server configuration")
  local client_id = assert(vim.lsp.start(config), "Could not start the test server")
  local client = assert(vim.lsp.get_client_by_id(client_id), "Missing test client")
  wait_for(function()
    return client.initialized and client.attached_buffers[vim.api.nvim_get_current_buf()] ~= nil
  end)
  return client
end

local command = { command = "test.annotate", arguments = { "original" } }
local invalid = { { id = "label", value = "" }, { id = "style", value = "second" } }
local valid = { { id = "label", value = "good" }, { id = "style", value = "second" } }
local resolves, executions = 0, 0
local client = start_server("interactive-test", {
  codeActionProvider = true,
  executeCommandProvider = { commands = { "test.annotate", "test.plain" } },
  experimental = { interactiveResolveProvider = { kinds = { "command" } } },
}, function(method, params)
  if method == "textDocument/codeAction" then
    return {
      { title = "Annotate", kind = "refactor", command = vim.tbl_extend("force", { title = "Annotate" }, command) },
    }
  elseif method == "command/resolve" then
    resolves = resolves + 1
    assert(params.formFields == nil, "Client sent server-only fields")
    if params.command == "test.plain" then
      return params
    end
    eq(command.arguments, params.arguments)
    if vim.deep_equal(valid, params.formAnswers) then
      return vim.tbl_extend("force", params, { formFields = {} })
    end
    local error_message
    if params.formAnswers then
      eq(invalid, params.formAnswers)
      error_message = "invalid label"
    end
    return vim.tbl_extend("force", command, {
      formFields = {
        {
          id = "label",
          description = "Label",
          type = { kind = "string" },
          required = true,
          default = "initial",
          error = error_message,
        },
        {
          id = "style",
          description = "Style",
          type = {
            kind = "enum",
            entries = { { value = "first", description = "First" }, { value = "second", description = "Second" } },
          },
          required = true,
          default = "first",
        },
      },
    })
  end
  eq("workspace/executeCommand", method)
  executions = executions + 1
  if params.command == "test.annotate" then
    eq(vim.tbl_extend("force", command, { formAnswers = valid }), params)
  else
    eq({ command = "test.plain" }, params)
  end
  return "executed"
end)

local input_count = 0
local cancel_prompt, cancelled = false, false
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  if cancel_prompt then
    callback(nil)
    cancelled = true
    return
  end
  input_count = input_count + 1
  if input_count == 1 then
    eq("initial", opts.default)
    callback("")
  else
    eq("", opts.default)
    assert(opts.prompt:find("invalid label", 1, true), "Prompt did not show the validation error")
    callback("good")
  end
end

local select_count = 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, _, callback)
  assert(not cancel_prompt, "Cancellation must not open another prompt")
  select_count = select_count + 1
  eq(2, #items)
  eq({ "first", "second" }, { items[1].value, items[2].value })
  callback(items[2], 2)
end

vim.lsp.buf.code_action({ apply = true })
wait_for(function()
  return executions == 1
end)
eq(3, resolves)
eq(2, input_count)
eq(1, select_count)

cancel_prompt = true
client:exec_cmd(vim.tbl_extend("force", { title = "Annotate" }, command))
wait_for(function()
  return cancelled
end)
eq(4, resolves)

local plain_done = false
client:exec_cmd({ command = "test.plain", title = "Plain" }, nil, function(err, result)
  eq(nil, err)
  eq("executed", result)
  plain_done = true
end)
wait_for(function()
  return plain_done
end)
eq(5, resolves)
eq(2, executions)

local handled_locally = false
client.commands["test.plain"] = function()
  handled_locally = true
end
client:exec_cmd({ command = "test.plain", title = "Plain" })
assert(handled_locally, "Client command handler did not run")

local plain_client = start_server("plain-test", {
  executeCommandProvider = { commands = { "test.plain" } },
}, function(method, params)
  eq("workspace/executeCommand", method)
  eq({ command = "test.plain" }, params)
  return "executed"
end)
plain_done = false
plain_client:exec_cmd({ command = "test.plain", title = "Plain" }, nil, function(err, result)
  eq(nil, err)
  eq("executed", result)
  plain_done = true
end)
wait_for(function()
  return plain_done
end)

local function text_field(id, description, default)
  return { id = id, description = description, type = { kind = "string" }, default = default }
end

local keep = text_field("keep", "Keep", "default")
local next_fields = { text_field("new", "New"), keep, text_field("change", "Changed", "updated default") }
local first_answers = {
  { id = "keep", value = "chosen" },
  { id = "change", value = "stale" },
  { id = "remove", value = "obsolete" },
}
local next_answers = {
  { id = "new", value = "added" },
  { id = "keep", value = "chosen" },
  { id = "change", value = "updated" },
}
local final_answers = vim.deepcopy(next_answers)
final_answers[2].value = "revised"
local rounds = {
  { fields = { keep, text_field("change", "Original"), text_field("remove", "Remove") } },
  {
    submitted = first_answers,
    fields = next_fields,
    suggestions = { { id = "keep", value = "default" }, { id = "new", value = "suggested" } },
  },
  -- If the server repeats a form without errors, let the user edit all the answers.
  { submitted = next_answers, fields = next_fields },
  { submitted = final_answers },
}
local round = 0
local changing_client = start_server("changing-test", {
  executeCommandProvider = { commands = { "test.changing" } },
  experimental = { interactiveResolveProvider = { kinds = { "command" } } },
}, function(method, params)
  eq(nil, params.formFields)
  if method == "command/resolve" then
    round = round + 1
    local current = assert(rounds[round], "Unexpected resolve request")
    eq(current.submitted, params.formAnswers)
    if current.fields then
      return { command = params.command, formFields = current.fields, formAnswers = current.suggestions }
    end
    return params
  end
  eq("workspace/executeCommand", method)
  eq(final_answers, params.formAnswers)
  return "executed"
end)

local prompts = {
  { prompt = "Keep: ", default = "default", answer = "chosen" },
  { prompt = "Original: ", answer = "stale" },
  { prompt = "Remove: ", answer = "obsolete" },
  { prompt = "New: ", default = "suggested", answer = "added" },
  { prompt = "Changed: ", default = "updated default", answer = "updated" },
  { prompt = "New: ", default = "added", answer = "added" },
  { prompt = "Keep: ", default = "chosen", answer = "revised" },
  { prompt = "Changed: ", default = "updated", answer = "updated" },
}
local prompt_count, changing_done = 0, false
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  prompt_count = prompt_count + 1
  local expected = assert(prompts[prompt_count], "Unexpected prompt")
  eq(expected.prompt, opts.prompt)
  eq(expected.default, opts.default)
  callback(expected.answer)
end
changing_client:exec_cmd({ command = "test.changing", title = "Change" }, nil, function(err, result)
  eq(nil, err)
  eq("executed", result)
  changing_done = true
end)
wait_for(function()
  return changing_done
end)
eq(#prompts, prompt_count)
eq(#rounds, round)

local cwd = vim.fs.abspath(vim.fn.getcwd())
local cwd_uri = vim.uri.from_fname(cwd)
local draft = { { id = "path", value = cwd_uri .. "/draft%20%23.dart" } }
local destination = { { id = "path", value = cwd_uri .. "/final.dart" } }
local file_client = start_server("file-test", {
  executeCommandProvider = { commands = { "test.move", "test.directory" } },
  experimental = { interactiveResolveProvider = { kinds = { "command" } } },
}, function(method, params)
  if method == "command/resolve" then
    if params.command == "test.directory" then
      assert(not params.formAnswers, "Cancelled input sent an answer")
      params.formFields = { { id = "dir", description = "Directory", type = { kind = "file", type = 2 } } }
    elseif not vim.deep_equal(destination, params.formAnswers) then
      if params.formAnswers then
        eq(draft, params.formAnswers)
      end
      params.formFields = {
        {
          id = "path",
          description = "Destination",
          type = { kind = "file", type = 1 },
          default = cwd_uri .. "/default%20file.dart",
          error = params.formAnswers and "Choose another path" or nil,
        },
      }
    end
    return params
  end
  eq("workspace/executeCommand", method)
  eq({ command = "test.move", formAnswers = destination }, params)
  return "moved"
end)

local file_inputs, moved = 0, false
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  file_inputs = file_inputs + 1
  eq("file", opts.completion)
  if file_inputs == 1 then
    eq(cwd .. "/default file.dart", opts.default)
    callback("draft #.dart")
  else
    eq(cwd .. "/draft #.dart", opts.default)
    assert(opts.prompt:find("Choose another path", 1, true), "Prompt did not show the file error")
    callback(cwd .. "/final.dart")
  end
end
file_client:exec_cmd({ command = "test.move", title = "Move" }, nil, function(err, result)
  eq(nil, err)
  eq("moved", result)
  moved = true
end)
wait_for(function()
  return moved
end)
eq(2, file_inputs)

for _, answer in ipairs({ false, "" }) do
  local directory_prompted = false
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.input = function(opts, callback)
    eq("dir", opts.completion)
    eq(nil, opts.default)
    callback(answer or nil)
    directory_prompted = true
  end
  file_client:exec_cmd({ command = "test.directory", title = "Choose directory" })
  wait_for(function()
    return directory_prompted
  end)
end

local config = { kinds = { 11 } }
local queries = {}
local chosen = { { id = "symbol", value = "example.test.Reader" } }
local matches = {
  draft = { value = "example.test.ReadOnly", description = "Read-only interface" },
  Reader = { value = chosen[1].value, description = "Reader interface" },
}
local search_resolves, search_executions = 0, 0
local search_client = start_server("search-test", {
  executeCommandProvider = { commands = { "test.search" } },
  experimental = { interactiveResolveProvider = { kinds = { "command" } } },
}, function(method, params)
  if method == "command/resolve" then
    search_resolves = search_resolves + 1
    eq(nil, params.formFields)
    if params.formAnswers then
      eq(chosen, params.formAnswers)
      return params
    end
    return {
      command = params.command,
      formFields = {
        { id = "symbol", description = "Symbol", type = { kind = "lazyEnum", source = "symbols", config = config } },
      },
    }
  elseif method == "interactive/listEnum" then
    eq({ source = "symbols", config = config, query = params.query }, params)
    queries[#queries + 1] = params.query
    return { matches[params.query] }
  end
  eq("workspace/executeCommand", method)
  eq({ command = "test.search", formAnswers = chosen }, params)
  search_executions = search_executions + 1
end)

local searches = {
  { prompt = "Symbol (search): ", query = "" },
  { prompt = "No matches. Symbol (search): ", default = "", query = "draft" },
  { prompt = "Symbol (search): ", default = "draft", query = "Reader" },
  { prompt = "Symbol (search): " }, -- Cancel the search prompt.
  { prompt = "Symbol (search): ", query = "Reader" }, -- Cancel the picker.
}
local search_inputs, search_choices = 0, 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  search_inputs = search_inputs + 1
  local expected = assert(searches[search_inputs], "Unexpected search prompt")
  eq(expected.prompt, opts.prompt)
  eq(expected.default, opts.default)
  callback(expected.query)
end

---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, opts, callback)
  search_choices = search_choices + 1
  eq("Symbol", opts.prompt)
  eq(2, #items)
  eq(matches[queries[#queries]], items[1])
  eq(items[1].description, opts.format_item(items[1]))
  eq("Search again…", opts.format_item(items[2]))
  local index = ({ 2, 1 })[search_choices]
  callback(items[index], index)
end

for attempt = 1, 3 do
  search_client:exec_cmd({ command = "test.search", title = "Search" })
  wait_for(function()
    return ({ search_executions == 1, search_inputs == 4, search_choices == 3 })[attempt]
  end)
end
eq({ "", "draft", "Reader", "Reader" }, queries)
eq(4, search_resolves)
eq(1, search_executions)

local typed_fields = {
  { id = "enabled", description = "Enabled", type = { kind = "bool" }, required = true, default = false },
  { id = "label", description = "Label", type = { kind = "string" }, required = false, default = "untouched" },
  { id = "visible", description = "Visible", type = { kind = "bool" }, required = false, default = true },
  { id = "offset", description = "Offset", type = { kind = "number" }, required = true, default = 5 },
}
local typed_answers = {
  { id = "enabled", value = false },
  { id = "visible", value = true },
  { id = "offset", value = 0 },
}
local typed_final = vim.deepcopy(typed_answers)
typed_final[3].value = -2.5
local typed_resolves, typed_executions = 0, 0
local typed_client = start_server("typed-test", {
  executeCommandProvider = { commands = { "test.typed", "test.optional" } },
  experimental = { interactiveResolveProvider = { kinds = { "command" } } },
}, function(method, params)
  eq(nil, params.formFields)
  if method == "command/resolve" then
    typed_resolves = typed_resolves + 1
    if params.command == "test.optional" then
      if params.formAnswers then
        eq({}, params.formAnswers)
        return params
      end
      return { command = params.command, formFields = { typed_fields[2] } }
    end
    if vim.deep_equal(typed_final, params.formAnswers) then
      return params
    end
    local fields = vim.deepcopy(typed_fields)
    local suggestions = { { id = "visible", value = false } }
    if params.formAnswers then
      eq(typed_answers, params.formAnswers)
      fields[4].error = "Must not be zero"
      suggestions = { { id = "enabled", value = true } }
    end
    return { command = params.command, formFields = fields, formAnswers = suggestions }
  end
  eq("workspace/executeCommand", method)
  eq(params.command == "test.optional" and {} or typed_final, params.formAnswers)
  typed_executions = typed_executions + 1
end)

local selections = {
  { "Enabled", { "Yes", "No" }, 2, "No (default)" },
  { "Label", { "Answer", "Skip" }, 2 },
  { "Visible", { "Answer", "Skip" }, 1 },
  { "Visible", { "Yes", "No" }, 1, "No (default)" },
  { "Label", { "Answer", "Skip" }, 2 }, -- Submit a form with no answers.
  { "Label", { "Answer", "Skip" } }, -- Cancel an optional field instead of skipping.
  { "Enabled", { "Yes", "No" } }, -- Cancel a boolean instead of answering No.
}
local selections_seen = 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, opts, callback)
  selections_seen = selections_seen + 1
  local expected = assert(selections[selections_seen], "Unexpected selection prompt")
  eq(expected[1], opts.prompt)
  eq(expected[2], items)
  if expected[4] then
    eq("Yes", opts.format_item(items[1]))
    eq(expected[4], opts.format_item(items[2]))
  end
  local index = expected[3]
  callback(items[index], index)
end

local numbers = {
  { "Offset: ", "5", "not a number" },
  { "Enter a finite number. Offset: ", "not a number", "1e9999" },
  { "Enter a finite number. Offset: ", "1e9999", "0" },
  { "Offset (Must not be zero): ", "0", "-2.5" },
}
local numbers_seen = 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  numbers_seen = numbers_seen + 1
  local expected = assert(numbers[numbers_seen], "Unexpected number prompt")
  eq(expected[1], opts.prompt)
  eq(expected[2], opts.default)
  callback(expected[3])
end

for attempt, name in ipairs({ "typed", "optional", "optional", "typed" }) do
  typed_client:exec_cmd({ command = "test." .. name, title = "Typed fields" })
  wait_for(function()
    return selections_seen == attempt + 3 and typed_executions == math.min(attempt, 2)
  end)
end
eq(#numbers, numbers_seen)
eq(#selections, selections_seen)
eq(7, typed_resolves)
eq(2, typed_executions)
