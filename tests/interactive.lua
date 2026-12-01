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
              eq({ "string", "enum" }, params.capabilities.experimental.interactiveResolve.inputTypes)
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
local invalid = { { id = "label", value = "bad" }, { id = "style", value = "second" } }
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
    callback("bad")
  else
    eq("bad", opts.default)
    assert(opts.prompt:find("invalid label", 1, true), "Prompt did not show the validation error")
    callback("good")
  end
end

local select_count = 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, _, callback)
  assert(not cancel_prompt, "Cancellation must not open another prompt")
  select_count = select_count + 1
  eq(select_count == 1 and "first" or "second", items[1].value)
  local index = select_count == 1 and 2 or 1
  callback(items[index], index)
end

vim.lsp.buf.code_action({ apply = true })
wait_for(function()
  return executions == 1
end)
eq(3, resolves)
eq(2, input_count)
eq(2, select_count)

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
