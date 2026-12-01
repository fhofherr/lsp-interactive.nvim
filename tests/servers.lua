dofile("tests/smoke.lua")

local server, executable, scenario = arg[1], arg[2], arg[3] or arg[1]
assert(executable and vim.fn.executable(executable) == 1, "Expected a mise-managed server executable")

local cases = {
  gopls = {
    cmd = { executable },
    filetype = "go",
    files = { "go.mod", "tags.go" },
    source = "tags.go",
    cursor = { 4, 1 },
    action = "Add struct tags",
    inputs = {
      { default = "json", answer = "bad key" },
      { default = "bad key", error = "cannot contain", answer = "json,xml" },
    },
    choices = { "snakecase" },
  },
  gopls_interface = {
    filetype = "go",
    files = { "go.mod", "task.go" },
    source = "task.go",
    cursor = { 7, 5 },
    action = "Add methods to Task to implement an interface...",
    inputs = { { default = "error", answer = "Runner" } },
    choices = { "example.test/tasks.Runner" },
  },
  dart = {
    cmd = { executable, "language-server", "--protocol=lsp" },
    -- Start analyzing the project on didOpen instead of scanning the workspace first.
    init_options = { onlyAnalyzeProjectsWithOpenFiles = true },
    filetype = "dart",
    files = { "pubspec.yaml", "user.dart" },
    source = "user.dart",
    cursor = { 2, 6 },
    action = "Add a name to the constructor",
    inputs = { { default = "name", answer = "create" } },
  },
  dart_move = {
    filetype = "dart",
    files = { "pubspec.yaml", "main.dart", "model.dart" },
    source = "main.dart",
    destination = "model.dart",
    cursor = { 2, 6 },
    action = "Move 'User' to file",
    inputs = { { default = "user.dart", answer = "model.dart", completion = "file" } },
  },
}
local case = assert(cases[scenario], "Unknown integration test scenario: " .. tostring(scenario))
local server_options = assert(cases[server], "Unknown integration test server: " .. tostring(server))

local fixtures = "tests/fixtures/" .. scenario
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
-- Neovim resolves symlinks in buffer paths. Use the same path for the LSP root.
root = assert(vim.uv.fs_realpath(root))
for _, path in ipairs(case.files) do
  assert(vim.uv.fs_copyfile(fixtures .. "/" .. path, root .. "/" .. path))
end

local command_finished, command_error = false, nil
vim.lsp.config(server, {
  cmd = server_options.cmd,
  filetypes = { case.filetype },
  root_dir = root,
  init_options = server_options.init_options,
  handlers = {
    ["workspace/executeCommand"] = function(err)
      command_error = err
      command_finished = true
    end,
  },
})
vim.lsp.enable(server)
local function open(path)
  vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. path))
  vim.bo.filetype = case.filetype
  return vim.api.nvim_get_current_buf()
end
-- Dart's open-file analysis mode omits edits to destinations that are not open.
local destination_bufnr = case.destination and open(case.destination)
local bufnr = open(case.source)
local timeout = 30000
assert(
  vim.wait(timeout, function()
    return #vim.lsp.get_clients({ bufnr = bufnr, name = server, method = "textDocument/codeAction" }) == 1
  end),
  server .. " did not attach with code action support"
)

local choices = case.choices or {}
local input_count, choice_count = 0, 0
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.input = function(opts, callback)
  input_count = input_count + 1
  local input = assert(case.inputs[input_count], "Unexpected input: " .. vim.inspect(opts))
  assert(opts.completion == input.completion, "Unexpected completion: " .. vim.inspect(opts))
  local prefix = input.completion == "file" and root .. "/" or ""
  assert(opts.default == prefix .. input.default, "Unexpected default: " .. vim.inspect(opts))
  if input.error then
    assert(opts.prompt:find(input.error, 1, true), "Missing validation error: " .. vim.inspect(opts))
  end
  callback(prefix .. input.answer)
end

---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, _, callback)
  for index, item in ipairs(items) do
    if item.action and item.action.title == case.action then
      callback(item, index)
      return
    end
    local choice = choices[choice_count + 1]
    if choice and item.value == choice then
      choice_count = choice_count + 1
      callback(item, index)
      return
    end
  end
  error("Missing code action or form choice: " .. vim.inspect(items))
end

local function read_bytes(path)
  local file = assert(io.open(path, "rb"))
  local bytes = assert(file:read("*a"))
  file:close()
  return bytes
end

local function check_snapshot(buf, path)
  vim.api.nvim_buf_call(buf, function()
    vim.cmd.write({ mods = { silent = true, noautocmd = true } })
  end)
  local snapshot = fixtures .. "/" .. path .. ".golden"
  local expected, actual = read_bytes(snapshot), read_bytes(root .. "/" .. path)
  if actual ~= expected then
    local diff = vim.text.diff(expected, actual, { ctxlen = 3 })
    error(("Snapshot mismatch:\n--- %s\n+++ actual/%s\n%s"):format(snapshot, path, diff))
  end
end

vim.api.nvim_win_set_cursor(0, case.cursor)
vim.lsp.buf.code_action()
assert(
  vim.wait(timeout, function()
    return command_finished
  end),
  server .. " did not finish " .. case.action
)
assert(not command_error, vim.inspect(command_error))
assert(input_count == #case.inputs, "Unexpected number of input prompts")
assert(choice_count == #choices, "Unexpected number of choice prompts")
check_snapshot(bufnr, case.source)
if destination_bufnr then
  check_snapshot(destination_bufnr, case.destination)
end
print(server .. ": " .. case.action .. " matched the snapshots")
