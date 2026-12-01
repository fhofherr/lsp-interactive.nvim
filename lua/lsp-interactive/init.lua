local M = {}
-- Wrap each client once. Weak keys let Neovim release stopped clients.
local attached = setmetatable({}, { __mode = "k" })

--- Return the capabilities to merge into a manually started LSP client.
---@return lsp.ClientCapabilities
function M.capabilities()
  return {
    experimental = { interactiveResolve = { inputTypes = { "string", "enum", "file", "lazyEnum", "bool", "number" } } },
  }
end

---@class LspInteractive.FieldType
---@field kind string
---@field entries? LspInteractive.Entry[]
---@field type? integer
---@field source? string
---@field config? any

---@class LspInteractive.Field
---@field id string
---@field description string
---@field type LspInteractive.FieldType
---@field required? boolean
---@field default? string|boolean|number
---@field error? string

---@class LspInteractive.Entry
---@field value string
---@field description string

---@class LspInteractive.Answer
---@field id string
---@field value string|boolean|number

---@param client vim.lsp.Client
---@param bufnr integer
local function is_active(client, bufnr)
  return vim.api.nvim_buf_is_valid(bufnr) and not client:is_stopped()
end

---@param client vim.lsp.Client
---@param bufnr integer
---@param field_type LspInteractive.FieldType
---@param prompt string
---@param value string?
---@param done fun(value: string?)
local function prompt_search(client, bufnr, field_type, prompt, value, done)
  local function search(default, no_matches)
    if not is_active(client, bufnr) then
      return
    end
    local label = no_matches and "No matches. " .. prompt or prompt
    vim.ui.input({ prompt = label .. " (search): ", default = default }, function(query)
      if query == nil or not is_active(client, bufnr) then
        done(nil)
        return
      end
      local params = { source = field_type.source, config = field_type.config, query = query }
      -- The experimental request is not in Neovim's LSP method types.
      ---@diagnostic disable-next-line: param-type-mismatch
      client:request("interactive/listEnum", params, function(err, result)
        if not is_active(client, bufnr) then
          return
        end
        if err or (result ~= nil and result ~= vim.NIL and not vim.islist(result)) then
          local message = err and err.message or "invalid response"
          vim.notify("LSP choice search failed: " .. message, vim.log.levels.ERROR)
          done(nil)
        elseif result == nil or result == vim.NIL or #result == 0 then
          search(query, true)
        else
          local search_again = { description = "Search again…" }
          local items = vim.list_extend({}, result)
          items[#items + 1] = search_again
          vim.ui.select(items, {
            prompt = prompt,
            format_item = function(entry)
              return entry.description
            end,
          }, function(choice)
            if choice == search_again then
              search(query, false)
            else
              done(choice and choice.value)
            end
          end)
        end
      end, bufnr)
    end)
  end
  search(value, false)
end

---@param client vim.lsp.Client
---@param bufnr integer
---@param field_type LspInteractive.FieldType
---@param prompt string
---@param value string|boolean|number|nil
---@param done fun(value: string|boolean|number|nil) A nil value cancels the command.
local function prompt_value(client, bufnr, field_type, prompt, value, done)
  local text = type(value) == "string" and value or nil
  if field_type.kind == "string" then
    vim.ui.input({ prompt = prompt .. ": ", default = text }, done)
  elseif field_type.kind == "file" then
    if text and text:match("^file:") then
      text = vim.uri.to_fname(text)
    end
    -- FileType.Directory is bit 2. A field that also allows files uses file completion.
    local completion = field_type.type == 2 and "dir" or "file"
    vim.ui.input({ prompt = prompt .. ": ", default = text, completion = completion }, function(path)
      if not path or path == "" then
        done(nil)
        return
      end
      done(vim.uri.from_fname(vim.fn.fnamemodify(path, ":p")))
    end)
  elseif field_type.kind == "enum" then
    vim.ui.select(field_type.entries or {}, {
      prompt = prompt,
      format_item = function(entry)
        return entry.description
      end,
    }, function(choice)
      done(choice and choice.value)
    end)
  elseif field_type.kind == "lazyEnum" then
    prompt_search(client, bufnr, field_type, prompt, text, done)
  elseif field_type.kind == "bool" then
    vim.ui.select({ "Yes", "No" }, {
      prompt = prompt,
      format_item = function(choice)
        return value == (choice == "Yes") and choice .. " (default)" or choice
      end,
    }, function(choice)
      if choice == nil then
        done(nil)
      else
        done(choice == "Yes")
      end
    end)
  elseif field_type.kind == "number" then
    local function ask(default, label)
      vim.ui.input({ prompt = label .. ": ", default = default }, function(input)
        if input == nil or not is_active(client, bufnr) then
          done(nil)
          return
        end
        local number = tonumber(input)
        if number and number > -math.huge and number < math.huge then
          done(number)
        else
          ask(input, "Enter a finite number. " .. prompt)
        end
      end)
    end
    ask(type(value) == "number" and tostring(value) or nil, prompt)
  else
    vim.notify("Unsupported interactive LSP field: " .. field_type.kind, vim.log.levels.ERROR)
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

---@param client vim.lsp.Client
---@param bufnr integer
---@param fields LspInteractive.Field[]
---@param previous_fields LspInteractive.Field[]
---@param previous_answers LspInteractive.Answer[]
---@param suggestions LspInteractive.Answer[]
---@param done fun(answers: LspInteractive.Answer[])
local function prompt_form(client, bufnr, fields, previous_fields, previous_answers, suggestions, done)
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
  local retained = 0
  for index, field in ipairs(fields) do
    local unchanged = same_field(field, old_fields[field.id])
    local value
    if unchanged then
      value = submitted[field.id]
    end
    local default = suggested[field.id]
    if default == nil then
      default = value
    end
    if default == nil then
      default = field.default
    end
    defaults[index] = default

    if unchanged and (not field.error or field.error == "") and (value ~= nil or field.required == false) then
      -- An unchanged optional field without an answer was skipped.
      if value ~= nil then
        answers[index] = { id = field.id, value = value }
        retained = retained + 1
      end
    else
      pending[#pending + 1] = index
    end
  end
  -- A server can return the same form without marking errors. Do not resend identical answers in a loop.
  if #pending == 0 and retained == #previous_answers then
    for index in ipairs(fields) do
      pending[index] = index
    end
  end

  local function next_prompt(position)
    local index = pending[position]
    if not index then
      local submitted_answers = {}
      for i in ipairs(fields) do
        if answers[i] then
          submitted_answers[#submitted_answers + 1] = answers[i]
        end
      end
      done(submitted_answers)
      return
    end
    local field = fields[index]
    local prompt = field.description
    if field.error and field.error ~= "" then
      prompt = prompt .. " (" .. field.error .. ")"
    end
    local function answer()
      prompt_value(client, bufnr, field.type, prompt, defaults[index], function(value)
        if value == nil then
          return
        end
        answers[index] = { id = field.id, value = value }
        next_prompt(position + 1)
      end)
    end
    if field.required == false then
      vim.ui.select({ "Answer", "Skip" }, { prompt = prompt }, function(choice)
        if choice == "Answer" then
          answer()
        elseif choice == "Skip" then
          answers[index] = nil
          next_prompt(position + 1)
        end
      end)
    else
      answer()
    end
  end
  next_prompt(1)
end

---@param client vim.lsp.Client
---@param command lsp.Command
---@param bufnr integer
---@param handler? lsp.Handler
local function resolve_command(client, command, bufnr, handler)
  local function resolve(params, previous_fields)
    if not is_active(client, bufnr) then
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
      if not is_active(client, bufnr) then
        return
      end

      local fields = result.formFields
      result.formFields = nil
      if fields and #fields > 0 then
        local function submit(answers)
          result.formAnswers = answers
          resolve(result, fields)
        end
        prompt_form(client, bufnr, fields, previous_fields, params.formAnswers or {}, result.formAnswers or {}, submit)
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
