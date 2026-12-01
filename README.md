# lsp-interactive.nvim

Interactive LSP refactoring for Neovim without patching Neovim. The plugin
will prompt for inputs to code actions, such as a destination file or a
struct tag format. The language server defines the prompts, validates the
answers, and computes the edits.

## Requirements

Neovim 0.13 or later. Earlier versions are not supported.

## Status

The plugin is an empty scaffold. It does not register commands or change
Neovim's LSP behavior. The first target is **Add struct tags** in `gopls`,
using its experimental `command/resolve` protocol.

## Development checks

Run these commands from the repository root with Neovim 0.13 or later:

```sh
stylua --check lua
selene lua
VIMRUNTIME="$(nvim --headless -u NONE -i NONE +'lua io.write(vim.env.VIMRUNTIME)' +qa)" \
  lua-language-server --check=.
```

StyLua checks formatting. Selene checks Lua and recognizes the `vim` global.
LuaLS reads Neovim's runtime annotations to check the API and types.

## References

- [LSP interactive refactoring proposal](https://github.com/microsoft/language-server-protocol/issues/1164)
- [gopls client integration guide](https://go.googlesource.com/tools.git/+/master/gopls/doc/design/integrating-interactive-refactoring.md)
- [Neovim interactive refactoring prototype](https://github.com/h9jiang/neovim/tree/interactive-refactoring)

## License

[Apache License 2.0](LICENSE), matching the license for the Neovim prototype's
Lua LSP code. This scaffold does not include code from the prototype.
