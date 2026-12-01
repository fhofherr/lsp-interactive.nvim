local M = {}
local attached = setmetatable({}, { __mode = "k" })

--- Return the capabilities to merge into a manually started LSP client.
---@return lsp.ClientCapabilities
function M.capabilities()
  return { experimental = { interactiveResolve = { inputTypes = { "string", "enum" } } } }
end

---@class LspInteractive.Field
---@field id string
---@field description string
---@field type {kind: string, entries?: LspInteractive.Entry[]}
---@field required boolean
---@field default? string
---@field error? string

---@class LspInteractive.Entry
---@field value string|false
---@field description string

---@class LspInteractive.Answer
---@field id string
---@field value string

---@param field LspInteractive.Field
---@param value string?
---@param done fun(value: string|false|nil) A nil value cancels the command. False skips the field.
local function prompt_field(field, value, done)
  local prompt = field.description
  if field.error and field.error ~= "" then
    prompt = prompt .. " (" .. field.error .. ")"
  end

  if field.type.kind == "string" then
    if not field.required then
      prompt = prompt .. " (leave empty to skip)"
    end
    vim.ui.input({ prompt = prompt .. ": ", default = value }, function(input)
      if input == "" and not field.required then
        done(false)
      else
        done(input)
      end
    end)
  elseif field.type.kind == "enum" then
    local entries = {}
    for _, entry in ipairs(field.type.entries or {}) do
      if entry.value == value then
        table.insert(entries, 1, entry)
      else
        entries[#entries + 1] = entry
      end
    end
    if not field.required then
      entries[#entries + 1] = { value = false, description = "Skip" }
    end
    vim.ui.select(entries, {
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

---@param fields LspInteractive.Field[]
---@param previous LspInteractive.Answer[]
---@param done fun(answers: LspInteractive.Answer[])
local function prompt_form(fields, previous, done)
  local values, answers = {}, {}
  for _, answer in ipairs(previous) do
    values[answer.id] = answer.value
  end

  local function next_field(index)
    local field = fields[index]
    if not field then
      done(answers)
      return
    end
    prompt_field(field, values[field.id] or field.default, function(value)
      if value == nil then
        return
      end
      if value ~= false then
        answers[#answers + 1] = { id = field.id, value = value }
      end
      next_field(index + 1)
    end)
  end
  next_field(1)
end

---@param client vim.lsp.Client
---@param command lsp.Command
---@param bufnr integer
---@param handler? lsp.Handler
local function resolve_command(client, command, bufnr, handler)
  local function resolve(params)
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
        prompt_form(fields, result.formAnswers or params.formAnswers or {}, function(answers)
          result.formAnswers = answers
          resolve(result)
        end)
      else
        -- Neovim's exec_cmd does not forward formAnswers.
        client:request("workspace/executeCommand", result, handler, bufnr)
      end
    end, bufnr)
  end
  resolve({ command = command.command, arguments = command.arguments })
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
