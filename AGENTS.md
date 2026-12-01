# Agent Development Guide

A file for [guiding coding agents](https://agents.md/).

## About

`lsp-interactive.nvim` is a plugin that makes LSP interactive refactoring available
in [Neovim](https://github.com/neovim/neovim) today.

Target Neovim 0.13 or later. Do not add compatibility code for earlier versions.

Use native Neovim primitives for prompts. Do not add custom input logic or UI frameworks.

Important documentation:

- [Interactive Refactoring Proposal](https://github.com/microsoft/language-server-protocol/issues/1164)
- [Integrating Interactive Refactoring](https://go.googlesource.com/tools.git/+/master/gopls/doc/design/integrating-interactive-refactoring.md)

## Issue and PR Guidelines

- Never create an issue.
- Never create a PR.
