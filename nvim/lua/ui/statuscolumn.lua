-- Custom smart statuscolumn.
--
-- Replaces the default signcolumn with a compact 3-cell sign gutter followed by
-- line numbers:
--   [Diagnostics / Automated Signs (2 cells)] [DAP / Marks / Git (1 cell)] [Line#]
--
-- Diagnostics are aggregated across all namespaces per line via a
-- DiagnosticChanged cache so statuscolumn rendering stays an O(1) lookup per
-- visible line.

local M = {}

local STC_EXPR = "%!v:lua.require'ui.statuscolumn'.render()"

local DIAG_ICONS = {
	[vim.diagnostic.severity.ERROR] = "", -- \u{f057}
	[vim.diagnostic.severity.WARN] = "", -- \u{f071}
	[vim.diagnostic.severity.INFO] = "", -- \u{f05a}
	[vim.diagnostic.severity.HINT] = "", -- \u{ea61}
}

local DIAG_HL = {
	[vim.diagnostic.severity.ERROR] = "DiagnosticSignError",
	[vim.diagnostic.severity.WARN] = "DiagnosticSignWarn",
	[vim.diagnostic.severity.INFO] = "DiagnosticSignInfo",
	[vim.diagnostic.severity.HINT] = "DiagnosticSignHint",
}

local SUPERSCRIPTS = {
	[2] = "²",
	[3] = "³",
	[4] = "⁴",
	[5] = "⁵",
	[6] = "⁶",
	[7] = "⁷",
	[8] = "⁸",
	[9] = "⁹",
}

-- --------------------------------------------------------------------------------
-- Configuration & state
-- --------------------------------------------------------------------------------

local defaults = {
	--- Stack indicator rendered in the 2nd cell of Column 1 when count > 1:
	--- "superscript" | "colored_superscript" | "plus" | "dot" | "count" | "none"
	stack_style = "superscript",
	diag_icons = DIAG_ICONS,
	diag_hl = DIAG_HL,
}

M.config = vim.deepcopy(defaults)

---@class DiagLineSummary
---@field worst integer
---@field next_sev integer|nil
---@field count integer

---@type table<integer, table<integer, DiagLineSummary>>
local diag_cache = {}

---@type table<integer, string>
local ns_name_cache = {}

-- --------------------------------------------------------------------------------
-- Helpers
-- --------------------------------------------------------------------------------

--- Escape statusline `%` format characters in dynamic text.
---@param text string
---@return string
local function escape_stl(text)
	return (text:gsub("%%", "%%%%"))
end

--- Wrap text in a statusline highlight group if hl is non-empty.
---@param text string
---@param hl string|nil
---@return string
local function hl_text(text, hl)
	if hl and hl ~= "" then
		return "%#" .. hl .. "#" .. text
	end
	return text
end

--- Extract a single visible glyph (display width 1) from a sign_text string.
---@param text string|nil
---@return string
local function single_glyph(text)
	if not text or text == "" then
		return " "
	end
	local trimmed = vim.trim(text)
	if trimmed == "" then
		return " "
	end
	if vim.fn.strdisplaywidth(trimmed) > 1 then
		trimmed = vim.fn.strcharpart(trimmed, 0, 1)
	end
	return escape_stl(trimmed)
end

--- Resolve an extmark namespace id to its name, caching lookups.
---@param ns_id integer|nil
---@return string
local function get_ns_name(ns_id)
	if not ns_id then
		return ""
	end
	local cached = ns_name_cache[ns_id]
	if cached ~= nil then
		return cached
	end
	for name, id in pairs(vim.api.nvim_get_namespaces()) do
		ns_name_cache[id] = name
	end
	return ns_name_cache[ns_id] or ""
end

--- Trigger a targeted statuscolumn redraw for a buffer when supported.
---@param buf integer
local function redraw_buf(buf)
	if vim.api.nvim__redraw and vim.api.nvim_buf_is_valid(buf) then
		pcall(vim.api.nvim__redraw, { buf = buf, statuscolumn = true })
	end
end

-- --------------------------------------------------------------------------------
-- Diagnostics cache (Column 1)
-- --------------------------------------------------------------------------------

--- Rebuild the per-line diagnostic summary cache for `buf`.
---@param buf integer
---@return table<integer, DiagLineSummary>
local function refresh_diagnostics(buf)
	local by_line = {}
	if not vim.api.nvim_buf_is_valid(buf) then
		diag_cache[buf] = nil
		return by_line
	end
	if vim.diagnostic.is_enabled and not vim.diagnostic.is_enabled({ bufnr = buf }) then
		diag_cache[buf] = by_line
		return by_line
	end

	local diags = vim.diagnostic.get(buf)
	for _, diag in ipairs(diags) do
		local line = (diag.lnum or 0) + 1
		local sev = diag.severity or vim.diagnostic.severity.ERROR
		local entry = by_line[line]
		if not entry then
			by_line[line] = {
				worst = sev,
				next_sev = nil,
				count = 1,
			}
		else
			entry.count = entry.count + 1
			if sev < entry.worst then
				entry.next_sev = entry.worst
				entry.worst = sev
			elseif not entry.next_sev or sev < entry.next_sev then
				entry.next_sev = sev
			end
		end
	end

	diag_cache[buf] = by_line
	return by_line
end

--- Return cached diagnostic summary for `(buf, lnum)`.
---@param buf integer
---@param lnum integer
---@return DiagLineSummary|nil
local function get_line_diag(buf, lnum)
	local by_line = diag_cache[buf]
	if by_line == nil then
		by_line = refresh_diagnostics(buf)
	end
	return by_line[lnum]
end

--- Format a 2-cell icon + stack indicator according to `M.config.stack_style`.
---@param icon string
---@param icon_hl string|nil
---@param count integer
---@param next_hl string|nil
---@return string
local function format_stacked_sign(icon, icon_hl, count, next_hl)
	local style = M.config.stack_style
	if count <= 1 or style == "none" then
		return hl_text(icon .. " ", icon_hl)
	end

	if style == "colored_superscript" then
		local badge = SUPERSCRIPTS[count] or "⁺"
		local badge_hl = next_hl or icon_hl
		if badge_hl == icon_hl then
			return hl_text(icon .. badge, icon_hl)
		end
		return hl_text(icon, icon_hl) .. hl_text(badge, badge_hl)
	end

	local badge
	if style == "superscript" then
		badge = SUPERSCRIPTS[count] or "⁺"
	elseif style == "plus" then
		badge = "+"
	elseif style == "dot" then
		badge = "•"
	elseif style == "count" then
		badge = count <= 9 and tostring(count) or "+"
	else
		badge = SUPERSCRIPTS[count] or "⁺"
	end

	return hl_text(icon .. badge, icon_hl)
end

-- --------------------------------------------------------------------------------
-- Extmark sign inspection
-- --------------------------------------------------------------------------------

---@param ns_name string
---@param sign_name string
---@return boolean
local function is_dap_sign(ns_name, sign_name)
	return sign_name:find("^Dap") ~= nil or ns_name:find("^dap_") ~= nil
end

---@param ns_name string
---@param sign_name string
---@param sign_hl string
---@return boolean
local function is_diagnostic_sign(ns_name, sign_name, sign_hl)
	if ns_name:find("diagnostic%.signs$") then
		return true
	end
	if sign_name:find("^DiagnosticSign") then
		return true
	end
	if sign_hl:find("^DiagnosticSign") and not is_dap_sign(ns_name, sign_name) then
		return true
	end
	return false
end

---@param ns_name string
---@param sign_name string
---@param sign_hl string
---@return boolean
local function is_git_sign(ns_name, sign_name, sign_hl)
	return ns_name:find("^gitsigns") ~= nil or sign_name:find("^GitSigns") ~= nil or sign_hl:find("^GitSigns") ~= nil
end

---@param ns_name string
---@param sign_name string
---@return boolean
local function is_mark_sign(ns_name, sign_name)
	return sign_name:find("^Marks_") ~= nil or sign_name:find("^MarkSign") ~= nil or ns_name:find("^marks") ~= nil
end

--- Collect non-diagnostic automated sign fallback for Column 1 on `(buf, lnum)`.
---@param buf integer
---@param lnum integer
---@return table|nil, integer
local function get_other_automated_sign(buf, lnum)
	local row = lnum - 1
	local extmarks = vim.api.nvim_buf_get_extmarks(buf, -1, { row, 0 }, { row, -1 }, { type = "sign", details = true })

	local best = nil
	local best_prio = -1
	local count = 0

	for _, mark in ipairs(extmarks) do
		local d = mark[4]
		if d and d.sign_text and d.sign_text ~= "" then
			local ns_name = get_ns_name(d.ns_id)
			local sign_name = d.sign_name or ""
			local sign_hl = d.sign_hl_group or ""

			if
				not is_diagnostic_sign(ns_name, sign_name, sign_hl)
				and not is_dap_sign(ns_name, sign_name)
				and not is_mark_sign(ns_name, sign_name)
				and not is_git_sign(ns_name, sign_name, sign_hl)
			then
				count = count + 1
				local prio = d.priority or 0
				if prio > best_prio then
					best_prio = prio
					best = d
				end
			end
		end
	end

	return best, count
end

--- Render Column 1 (2 cells): aggregated diagnostics or fallback automated sign.
---@param buf integer
---@param lnum integer
---@return string
local function render_col1(buf, lnum)
	local diag = get_line_diag(buf, lnum)
	if diag then
		local icon = M.config.diag_icons[diag.worst] or DIAG_ICONS[vim.diagnostic.severity.ERROR]
		local icon_hl = M.config.diag_hl[diag.worst] or DIAG_HL[vim.diagnostic.severity.ERROR]
		local next_hl = diag.next_sev and M.config.diag_hl[diag.next_sev] or nil
		return format_stacked_sign(icon, icon_hl, diag.count, next_hl)
	end

	local other, count = get_other_automated_sign(buf, lnum)
	if other then
		return format_stacked_sign(single_glyph(other.sign_text), other.sign_hl_group, count, nil)
	end

	return "  "
end

-- --------------------------------------------------------------------------------
-- Render & setup
-- --------------------------------------------------------------------------------

--- Evaluate the statuscolumn for the currently drawn window line.
---@return string
function M.render()
	local win = vim.g.statusline_winid
	if not win or win == 0 or not vim.api.nvim_win_is_valid(win) then
		win = vim.api.nvim_get_current_win()
	end
	local buf = vim.api.nvim_win_get_buf(win)
	local has_num = vim.wo[win].number or vim.wo[win].relativenumber

	local lnum = vim.v.lnum
	local col1 = render_col1(buf, lnum)
	local col2 = " "

	if has_num then
		return col1 .. col2 .. "%* %=%l "
	end
	return col1 .. col2 .. "%* "
end

--- Configure and enable the custom statuscolumn.
---@param opts table|nil
function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

	local group = vim.api.nvim_create_augroup("CustomStatuscolumn", { clear = true })

	vim.api.nvim_create_autocmd("DiagnosticChanged", {
		group = group,
		desc = "Update cached diagnostic summaries for statuscolumn",
		callback = function(ev)
			refresh_diagnostics(ev.buf)
			redraw_buf(ev.buf)
		end,
	})

	vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
		group = group,
		desc = "Clean up statuscolumn caches",
		callback = function(ev)
			diag_cache[ev.buf] = nil
		end,
	})

	vim.o.statuscolumn = STC_EXPR
end

return M
