# lsp-interactive.nvim

Interactive LSP refactoring for Neovim without patching Neovim. The plugin
will prompt for inputs to code actions, such as a destination file or a
struct tag format. The language server defines the prompts, validates the
answers, and computes the edits.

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

## Status

The plugin loads but does not yet register commands or change Neovim's LSP
behavior.

The planned integration does not depend on a specific language server. A server
must advertise interactive command resolution in addition to supporting
`workspace/executeCommand` to provide prompts. Ordinary commands do not need
interactive resolution. **Add struct tags** in `gopls` is a test case, not a
plugin dependency.

## Development checks

Run these commands from the repository root with [mise](https://mise.jdx.dev/):

```sh
mise trust
mise install
mise run lint
mise run test
```

Mise installs Neovim nightly, StyLua, Selene, and LuaLS. The lint task checks
formatting, globals, and types. The test task loads the plugin as a native
package in headless Neovim 0.13 or later.

## References

- [LSP interactive refactoring proposal](https://github.com/microsoft/language-server-protocol/issues/1164)
- [gopls client integration guide](https://go.googlesource.com/tools.git/+/master/gopls/doc/design/integrating-interactive-refactoring.md)
- [Neovim interactive refactoring prototype](https://github.com/h9jiang/neovim/tree/interactive-refactoring)

## License

[Apache License 2.0](LICENSE), matching the license for the Neovim prototype's
Lua LSP code. This scaffold does not include code from the prototype.
