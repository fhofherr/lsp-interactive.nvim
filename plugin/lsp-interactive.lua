local interactive = require("lsp-interactive")

vim.lsp.config("*", { capabilities = interactive.capabilities() })

vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("LspInteractive", { clear = true }),
  callback = function(event)
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client then
      interactive.attach(client)
    end
  end,
})
