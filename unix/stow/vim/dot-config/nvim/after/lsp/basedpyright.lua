local python_lsp = require("python_lsp")

---@type vim.lsp.Config
return {
	root_dir = function(bufnr, on_dir)
		if not python_lsp.prefer_ty(bufnr) then
			on_dir(python_lsp.root(bufnr))
		end
	end,
	settings = {
		basedpyright = {
			analysis = {
				typeCheckingMode = "standard",
				diagnosticSeverityOverrides = {
					reportImplicitStringConcatenation = false,
					-- Let linter handle unused stuff, or will have double up with essentially same message
					reportUnusedImport = false,
					reportUnusedVariable = false,
				},
			},
		},
	},
}
