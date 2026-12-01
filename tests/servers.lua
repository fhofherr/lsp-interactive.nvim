dofile("tests/smoke.lua")

local server, executable = arg[1], arg[2]
assert(executable and vim.fn.executable(executable) == 1, "Expected a mise-managed server executable")

local cases = {
  gopls = {
    cmd = { executable },
    filetype = "go",
    files = {
      ["go.mod"] = { "module example.test/tags", "", "go 1.27" },
      ["tags.go"] = { "package tags", "", "type User struct {", "\tFirstName string", "}" },
    },
    source = "tags.go",
    cursor = { 4, 1 },
    action = "Add struct tags",
    inputs = {
      { default = "json", answer = "bad key" },
      { default = "bad key", error = "cannot contain", answer = "json,xml" },
    },
    choices = { "snakecase", "snakecase" },
    expected = {
      "package tags",
      "",
      "type User struct {",
      '\tFirstName string `json:"first_name" xml:"first_name"`',
      "}",
    },
  },
  dart = {
    cmd = { executable, "language-server", "--protocol=lsp" },
    -- Start analyzing the project on didOpen instead of scanning the workspace first.
    init_options = { onlyAnalyzeProjectsWithOpenFiles = true },
    filetype = "dart",
    files = {
      ["pubspec.yaml"] = { "name: constructor_test", "environment:", "  sdk: ^3.14.0" },
      ["user.dart"] = { "class User {", "  User();", "}", "", "final user = User();" },
    },
    source = "user.dart",
    cursor = { 2, 6 },
    action = "Add a name to the constructor",
    inputs = { { default = "name", answer = "create" } },
    expected = { "class User {", "  User.create();", "}", "", "final user = User.create();" },
  },
}
local case = assert(cases[server], "Unknown integration test server: " .. tostring(server))

local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
-- Neovim resolves symlinks in buffer paths. Use the same path for the LSP root.
root = assert(vim.uv.fs_realpath(root))
for path, lines in pairs(case.files) do
  assert(vim.fn.writefile(lines, root .. "/" .. path) == 0, "Could not write " .. path)
end

vim.lsp.config(server, {
  cmd = case.cmd,
  filetypes = { case.filetype },
  root_dir = root,
  init_options = case.init_options,
})
vim.lsp.enable(server)
vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. case.source))
vim.bo.filetype = case.filetype
local bufnr = vim.api.nvim_get_current_buf()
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
  assert(opts.default == input.default, "Unexpected default: " .. vim.inspect(opts))
  if input.error then
    assert(opts.prompt:find(input.error, 1, true), "Missing validation error: " .. vim.inspect(opts))
  end
  callback(input.answer)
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

local function lines()
  return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end
vim.api.nvim_win_set_cursor(0, case.cursor)
vim.lsp.buf.code_action()
local edited = vim.wait(timeout, function()
  return vim.deep_equal(case.expected, lines())
end)
assert(edited, ("%s did not apply %s. Buffer: %s"):format(server, case.action, vim.inspect(lines())))
assert(input_count == #case.inputs, "Unexpected number of text prompts")
assert(choice_count == #choices, "Unexpected number of choice prompts")
print(server .. ": " .. case.action .. " applied the expected edits")
