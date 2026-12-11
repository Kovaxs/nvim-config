local M = {}

function M.setup()
	local ok, ui2 = pcall(require, "vim._core.ui2")
	if not ok then
		return
	end

	ui2.enable({
		enable = true,
		msg = {
			targets = { default = "cmd", progress = "msg" },
			dialog = {
				height = 0.5,
			},
			msg = {
				height = 8,
			},
			pager = {
				height = 1,
			},
		},
	})
end

return M
