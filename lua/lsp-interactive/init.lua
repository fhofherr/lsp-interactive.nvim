local M = {}
-- Wrap each client once. Weak keys let Neovim release stopped clients.
local attached = setmetatable({}, { __mode = "k" })

--- Return the capabilities to merge into a manually started LSP client.
---@return lsp.ClientCapabilities
function M.capabilities()
  return { experimental = { interactiveResolve = { inputTypes = { "string", "enum", "file" } } } }
end

---@class LspInteractive.Field
---@field id string
---@field description string
---@field type {kind: string, entries?: LspInteractive.Entry[], type?: integer}
---@field required? boolean
---@field default? string
---@field error? string

---@class LspInteractive.Entry
---@field value string
---@field description string

---@class LspInteractive.Answer
---@field id string
---@field value string

---@param field LspInteractive.Field
---@param value string?
---@param done fun(value: string?) A nil value cancels the command.
local function prompt_field(field, value, done)
  local prompt = field.description
  if field.error and field.error ~= "" then
    prompt = prompt .. " (" .. field.error .. ")"
  end

  if field.type.kind == "string" then
    vim.ui.input({ prompt = prompt .. ": ", default = value }, done)
  elseif field.type.kind == "file" then
    if value and value:match("^file:") then
      value = vim.uri.to_fname(value)
    end
    -- FileType.Directory is bit 2. A field that also allows files uses file completion.
    local completion = field.type.type == 2 and "dir" or "file"
    vim.ui.input({ prompt = prompt .. ": ", default = value, completion = completion }, function(path)
      if not path or path == "" then
        done(nil)
        return
      end
      done(vim.uri.from_fname(vim.fn.fnamemodify(path, ":p")))
    end)
  elseif field.type.kind == "enum" then
    vim.ui.select(field.type.entries or {}, {
      prompt = prompt,
      format_item = function(entry)
        return entry.description
      end,
    }, function(choice)
      done(choice and choice.value)
    end)
  else
    vim.notify("Unsupported interactive LSP field: " .. field.type.kind, vim.log.levels.ERROR)
    done(nil)
  end
end

---@param field LspInteractive.Field
---@param previous LspInteractive.Field?
local function same_field(field, previous)
  return previous ~= nil
    and field.description == previous.description
    and field.required == previous.required
    and field.default == previous.default
    and vim.deep_equal(field.type, previous.type)
end

---@param fields LspInteractive.Field[]
---@param previous_fields LspInteractive.Field[]
---@param previous_answers LspInteractive.Answer[]
---@param suggestions LspInteractive.Answer[]
---@param done fun(answers: LspInteractive.Answer[])
local function prompt_form(fields, previous_fields, previous_answers, suggestions, done)
  local old_fields, submitted, suggested = {}, {}, {}
  for _, field in ipairs(previous_fields) do
    old_fields[field.id] = field
  end
  for _, answer in ipairs(previous_answers) do
    submitted[answer.id] = answer.value
  end
  for _, answer in ipairs(suggestions) do
    suggested[answer.id] = answer.value
  end

  local answers, defaults, pending = {}, {}, {}
  for index, field in ipairs(fields) do
    local value = same_field(field, old_fields[field.id]) and submitted[field.id] or nil
    defaults[index] = suggested[field.id] or value or field.default
    if value ~= nil and (not field.error or field.error == "") then
      answers[index] = { id = field.id, value = value }
    else
      pending[#pending + 1] = index
    end
  end
  -- A server can return the same form without marking errors. Do not resend identical answers in a loop.
  if #pending == 0 and #fields == #previous_answers then
    for index in ipairs(fields) do
      pending[index] = index
    end
  end

  local function next_prompt(position)
    local index = pending[position]
    if not index then
      done(answers)
      return
    end
    local field = fields[index]
    prompt_field(field, defaults[index], function(value)
      if value == nil then
        return
      end
      answers[index] = { id = field.id, value = value }
      next_prompt(position + 1)
    end)
  end
  next_prompt(1)
end

---@param client vim.lsp.Client
---@param command lsp.Command
---@param bufnr integer
---@param handler? lsp.Handler
local function resolve_command(client, command, bufnr, handler)
  local function resolve(params, previous_fields)
    if not vim.api.nvim_buf_is_valid(bufnr) or client:is_stopped() then
      return
    end
    -- The experimental request is not in Neovim's LSP method types.
    ---@diagnostic disable-next-line: param-type-mismatch
    client:request("command/resolve", params, function(err, result)
      if err or type(result) ~= "table" or type(result.command) ~= "string" then
        local message = err and err.message or "invalid response"
        vim.notify("LSP command resolution failed: " .. message, vim.log.levels.ERROR)
        return
      end
      if not vim.api.nvim_buf_is_valid(bufnr) or client:is_stopped() then
        return
      end

      local fields = result.formFields
      result.formFields = nil
      if fields and #fields > 0 then
        prompt_form(fields, previous_fields, params.formAnswers or {}, result.formAnswers or {}, function(answers)
          result.formAnswers = answers
          resolve(result, fields)
        end)
      else
        -- Neovim's exec_cmd does not forward formAnswers.
        client:request("workspace/executeCommand", result, handler, bufnr)
      end
    end, bufnr)
  end
  resolve({ command = command.command, arguments = command.arguments }, {})
end

---@nodoc
---@param client vim.lsp.Client
function M.attach(client)
  local advertised = client.capabilities.experimental
  local experimental = client.server_capabilities.experimental
  local provider = type(experimental) == "table" and experimental.interactiveResolveProvider
  if
    attached[client]
    or type(advertised) ~= "table"
    or type(advertised.interactiveResolve) ~= "table"
    or type(provider) ~= "table"
    or type(provider.kinds) ~= "table"
    or not vim.list_contains(provider.kinds, "command")
  then
    return
  end

  attached[client] = true
  local exec_cmd = client.exec_cmd
  function client:exec_cmd(cmd, context, handler)
    local commands = self.server_capabilities.executeCommandProvider
    if
      self.commands[cmd.command]
      or vim.lsp.commands[cmd.command]
      or type(commands) ~= "table"
      or not vim.list_contains(commands.commands or {}, cmd.command)
    then
      return exec_cmd(self, cmd, context, handler)
    end
    local bufnr = context and context.bufnr or 0
    resolve_command(self, cmd, bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr, handler)
  end
end

return M
