if vim.g.loaded_compmod_nvim then
	return
end

vim.g.loaded_compmod_nvim = true
require("compmod").setup()
