# lsp-interactive.nvim

Interactive LSP refactoring for Neovim without patching Neovim. The plugin
prompts for inputs to code actions. The language server defines the prompts,
validates the answers, and computes the edits.

> [!NOTE]
> This plugin is 100% vibe-coded. We will likely archive it as soon as upstream
> Neovim supports interactive LSP refactoring natively.

## Requirements

Neovim 0.13 or later. Earlier versions are not supported.

## Installation

Add this to your `init.lua` to install with Neovim's built-in package manager:

```lua
vim.pack.add({ "https://github.com/fhofherr/lsp-interactive.nvim" })
```

To use a local checkout instead, add the checkout to your runtime path:

```lua
vim.opt.runtimepath:prepend("/absolute/path/to/lsp-interactive.nvim")
```

No setup call or plugin dependencies are required.

## Add Go struct tags

Install `gopls` v0.24.0 and make sure `gopls` is on your `PATH`. If you do not
already have a `gopls` configuration, add this to your `init.lua`:

```lua
vim.lsp.config("gopls", {
  cmd = { "gopls" },
  filetypes = { "go" },
  root_markers = { "go.work", "go.mod", ".git" },
})
vim.lsp.enable("gopls")
```

Start or restart the language server after loading the plugin.

1. Place the cursor on a struct field or select multiple fields.
2. Run `vim.lsp.buf.code_action()` and choose **Add struct tags**.
3. Enter tag keys such as `json,xml`, then choose a naming style.

The plugin uses `vim.ui.input` and `vim.ui.select`. If validation fails, the
plugin shows the server error on the rejected field and keeps answers for
unchanged fields without errors. Cancel a prompt to stop without applying
edits.

## Language server support

The plugin advertises text (`string`), static choice (`enum`), path (`file`),
searchable choice (`lazyEnum`), boolean (`bool`), and number (`number`) prompts
for clients started through `vim.lsp.enable()`. It uses the experimental LSP
capability and does not require `gopls`. Servers without interactive command
resolution keep Neovim's normal command behavior.

For boolean fields, choose **Yes** or **No**. For number fields, enter a finite
number, such as `0` or `-2.5`. For an optional field, choose **Answer** to enter
a value or **Skip** to leave the field unanswered. Canceling a prompt stops the
entire action.

For Go's **Add methods to implement an interface** action, place the cursor on
a type declaration and select the action from the code-action menu. Enter an
interface name or part of one, then choose from the server's matches. Choose
**Search again…** to change the query. If the server finds no matches, the
plugin opens the search prompt again. Cancel either prompt to stop the action.

For actions such as Dart's **Move to file**, use Tab in Neovim's default prompt
to complete a file or directory path. Relative paths use Neovim's current
working directory. The plugin sends the path as a file URI for the server to
validate. Cancel the prompt or submit an empty path to stop the action.

If you start a client directly with `vim.lsp.start()`, merge
`require("lsp-interactive").capabilities()` into the client configuration's
`capabilities` table before starting the client.

## Development checks

Run these commands from the repository root with [mise](https://mise.jdx.dev/):

```sh
mise trust
mise install
mise run lint
mise run test
```

Mise installs Neovim nightly, the lint tools, Go, gopls, and the Dart SDK. The
test task uses the mise-managed servers in headless Neovim. It checks command
resolution with a mock server. It uses gopls to add struct tags after a validation
retry and generate a method for an interface found by search. It uses the Dart
analysis server to name a constructor and move a class to another open file.

The real-server tests copy inputs from `tests/fixtures/<scenario>/` into a
temporary workspace. After the refactor, the tests save the edited buffers and
compare each file byte for byte with its adjacent `.golden` file. A mismatch
prints a unified diff.

## References

- [LSP interactive refactoring proposal](https://github.com/microsoft/language-server-protocol/issues/1164)
- [gopls client integration guide](https://go.googlesource.com/tools.git/+/master/gopls/doc/design/integrating-interactive-refactoring.md)
- [Neovim interactive refactoring prototype](https://github.com/h9jiang/neovim/tree/interactive-refactoring)

## License

[Apache License 2.0](LICENSE), matching the license for the Neovim prototype's
Lua LSP code.
