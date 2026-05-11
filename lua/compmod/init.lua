local M = {}

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local defaults = {
	split = "botright new",
	prompt_before_kill = true,
	highlight_errors = true,
	commands = true,
	keymaps = false,
	make_command = "make -k",
	grep_command = "rg --vimgrep --smart-case",
	shell = nil,
	shellcmdflag = nil,
	picker = nil,
}

local config = vim.deepcopy(defaults)
local active_process = nil

local function echo(message, hl)
	api.nvim_echo({ { message, hl or "Normal" } }, false, {})
end

local function safe_close_buffer(buf)
	if buf and api.nvim_buf_is_valid(buf) then
		pcall(api.nvim_buf_delete, buf, { force = true })
	end
end

local function close_pipe(pipe)
	if pipe and not pipe:is_closing() then
		pcall(pipe.close, pipe)
	end
end

local function terminate_process(process)
	if not process then
		return
	end

	if process.pid then
		pcall(uv.kill, process.pid, "sigterm")
		vim.defer_fn(function()
			if active_process == process and process.pid then
				pcall(uv.kill, process.pid, "sigkill")
			end
		end, 150)
	end

	close_pipe(process.stdout)
	close_pipe(process.stderr)
end

local function prompt_terminate_process()
	if not config.prompt_before_kill then
		return true
	end
	local choice = fn.confirm("A process is already running. Stop it?", "&Yes\n&No", 1)
	return choice == 1
end

function M.stop()
	if not active_process then
		echo("No active compmod process", "WarningMsg")
		return false
	end

	local process = active_process
	terminate_process(process)
	if process.buffer and api.nvim_buf_is_valid(process.buffer) then
		vim.schedule(function()
			if api.nvim_buf_is_valid(process.buffer) then
				vim.bo[process.buffer].modifiable = true
				api.nvim_buf_set_lines(process.buffer, -1, -1, false, { "Process terminated by user" })
				vim.bo[process.buffer].modifiable = false
				vim.bo[process.buffer].readonly = true
			end
		end)
	end
	active_process = nil
	return true
end

local function unique_buffer_name(command)
	local base = ("Compilation: %s"):format(command)
	local name = base
	local counter = 1
	while fn.bufexists(name) ~= 0 do
		name = ("%s <%d>"):format(base, counter)
		counter = counter + 1
	end
	return name
end

local function create_output_buffer(command)
	vim.cmd(config.split)
	local buf = api.nvim_get_current_buf()
	local win = api.nvim_get_current_win()

	api.nvim_buf_set_name(buf, unique_buffer_name(command))
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].buflisted = false
	vim.bo[buf].swapfile = false
	vim.bo[buf].modifiable = true
	vim.bo[buf].readonly = false

	return buf, win
end

local function define_highlights()
	if not config.highlight_errors then
		return
	end

	api.nvim_set_hl(0, "CompmodErrorFile", { link = "Function", underline = true, default = true })
	api.nvim_set_hl(0, "CompmodErrorLine", { link = "String", underline = true, default = true })
	api.nvim_set_hl(0, "CompmodErrorColumn", { link = "Number", underline = true, default = true })
end

local function extract_error_positions(buf)
	local positions = {}
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

	for i, line in ipairs(lines) do
		local file, lnum, col = line:match("([^:]+):(%d+):(%d+):")
		if file and lnum and col then
			positions[#positions + 1] = {
				line = i - 1,
				file = file,
				lnum = tonumber(lnum),
				col = tonumber(col),
			}
		end
	end

	return positions
end

local function highlight_error_paths(buf, ns)
	if not config.highlight_errors or not api.nvim_buf_is_valid(buf) then
		return
	end

	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

	for i, line in ipairs(lines) do
		local file, lnum, col = line:match("([^:]+):(%d+):(%d+):")
		if file and lnum and col then
			local file_start, file_end = line:find(file, 1, true)
			if file_start and file_end then
				local line_start = file_end + 2
				local line_end = line_start + #lnum - 1
				local col_start = line_end + 2
				local col_end = col_start + #col - 1

				api.nvim_buf_add_highlight(buf, ns, "CompmodErrorFile", i - 1, file_start - 1, file_end)
				api.nvim_buf_add_highlight(buf, ns, "CompmodErrorLine", i - 1, line_start - 1, line_end)
				api.nvim_buf_add_highlight(buf, ns, "CompmodErrorColumn", i - 1, col_start - 1, col_end)
			end
		end
	end
end

local function append_lines(buf, win, ns, data)
	if not data or data == "" then
		return
	end

	vim.schedule(function()
		if not api.nvim_buf_is_valid(buf) then
			return
		end

		local current_win = api.nvim_get_current_win()
		local current_buf = api.nvim_get_current_buf()

		vim.bo[buf].modifiable = true
		for _, line in ipairs(vim.split(data, "\n", { plain = true })) do
			if line ~= "" then
				pcall(api.nvim_buf_set_lines, buf, -1, -1, false, { line })
			end
		end

		local line_count = api.nvim_buf_line_count(buf)
		if api.nvim_win_is_valid(win) then
			pcall(api.nvim_win_set_cursor, win, { line_count, 0 })
		end

		highlight_error_paths(buf, ns)

		if current_buf ~= buf and api.nvim_win_is_valid(current_win) then
			api.nvim_set_current_win(current_win)
		end
	end)
end

local function install_output_keymaps(buf, output_win, original_win)
	local current_error_index = 0

	local function jump_to_error(direction)
		local positions = extract_error_positions(buf)
		if #positions == 0 then
			echo("No error entries found.", "WarningMsg")
			return
		end

		if direction == "next" then
			current_error_index = current_error_index + 1
			if current_error_index > #positions then
				current_error_index = 1
			end
		else
			current_error_index = current_error_index - 1
			if current_error_index < 1 then
				current_error_index = #positions
			end
		end

		local target = positions[current_error_index]
		if api.nvim_win_is_valid(original_win) then
			api.nvim_set_current_win(original_win)
		end
		vim.cmd(("edit +%d %s"):format(target.lnum, fn.fnameescape(target.file)))
		pcall(api.nvim_win_set_cursor, 0, { target.lnum, target.col - 1 })

		if api.nvim_win_is_valid(output_win) then
			api.nvim_set_current_win(output_win)
			pcall(api.nvim_win_set_cursor, output_win, { target.line + 1, 0 })
		end
	end

	vim.keymap.set("n", "ç", function()
		jump_to_error("next")
	end, { buffer = buf, silent = true, desc = "Next compmod error" })

	vim.keymap.set("n", "Ç", function()
		jump_to_error("prev")
	end, { buffer = buf, silent = true, desc = "Previous compmod error" })

	vim.keymap.set({ "n", "i" }, "<C-c>", M.stop, { buffer = buf, silent = true, desc = "Stop compmod process" })

	vim.keymap.set("n", "<CR>", function()
		local line = fn.getline(".")
		local file, lnum, col = line:match("([^:]+):(%d+):(%d+):")
		if not (file and lnum and col) then
			echo("No error entry on this line.", "WarningMsg")
			return
		end

		if api.nvim_win_is_valid(original_win) then
			api.nvim_set_current_win(original_win)
		end
		vim.cmd(("edit +%d %s"):format(tonumber(lnum), fn.fnameescape(file)))
		pcall(api.nvim_win_set_cursor, 0, { tonumber(lnum), tonumber(col) - 1 })

		if api.nvim_win_is_valid(output_win) then
			api.nvim_set_current_win(output_win)
		end
	end, { buffer = buf, silent = true, desc = "Open compmod error" })

	vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, desc = "Close compmod output" })
end

function M.run_command_async(command, opts)
	opts = opts or {}
	if not command or not command:match("%S") then
		return nil
	end

	if active_process then
		if not prompt_terminate_process() then
			return nil
		end
		M.stop()
	end

	define_highlights()

	local original_win = api.nvim_get_current_win()
	local buf, win = create_output_buffer(command)
	local ns = api.nvim_create_namespace("compmod:" .. buf)

	api.nvim_buf_set_lines(buf, 0, -1, false, { "$ " .. command })
	install_output_keymaps(buf, win, original_win)

	local stdout = uv.new_pipe(false)
	local stderr = uv.new_pipe(false)
	local shell = opts.shell or config.shell or vim.o.shell
	local shellcmdflag = opts.shellcmdflag or config.shellcmdflag or vim.o.shellcmdflag

	local handle, pid = uv.spawn(
		shell,
		{
			args = { shellcmdflag, command },
			cwd = opts.cwd,
			stdio = { nil, stdout, stderr },
		},
		vim.schedule_wrap(function(code, signal)
			close_pipe(stdout)
			close_pipe(stderr)
			if handle and not handle:is_closing() then
				pcall(handle.close, handle)
			end

			if api.nvim_buf_is_valid(buf) then
				vim.bo[buf].modifiable = true
				api.nvim_buf_set_lines(buf, -1, -1, false, {
					("Process exited with code %d%s"):format(code or 0, signal and signal > 0 and (" signal " .. signal) or ""),
				})
				highlight_error_paths(buf, ns)
				vim.bo[buf].modifiable = false
				vim.bo[buf].readonly = true
			end

			if active_process and active_process.buffer == buf then
				active_process = nil
			end
		end)
	)

	if not handle then
		close_pipe(stdout)
		close_pipe(stderr)
		api.nvim_buf_set_lines(buf, -1, -1, false, { "Failed to start command: " .. command })
		vim.bo[buf].modifiable = false
		vim.bo[buf].readonly = true
		return buf
	end

	active_process = {
		buffer = buf,
		window = win,
		handle = handle,
		pid = pid,
		stdout = stdout,
		stderr = stderr,
	}

	stdout:read_start(function(err, data)
		if err then
			append_lines(buf, win, ns, tostring(err))
			return
		end
		append_lines(buf, win, ns, data)
	end)

	stderr:read_start(function(err, data)
		if err then
			append_lines(buf, win, ns, tostring(err))
			return
		end
		append_lines(buf, win, ns, data)
	end)

	return buf
end

function M.prompt_and_run_command_async()
	vim.ui.input({ prompt = "Enter command: " }, function(command)
		if command and command:match("%S") then
			M.run_command_async(command)
		end
	end)
end

function M.grep_async()
	vim.ui.input({ prompt = "Grep: " }, function(pattern)
		if pattern and pattern:match("%S") then
			M.run_command_async(config.grep_command .. " " .. pattern)
		end
	end)
end

local function find_makefile(cwd)
	for _, file in ipairs({ "Makefile", "makefile", "Makefile.in" }) do
		local path = cwd and (cwd .. "/" .. file) or file
		if fn.filereadable(path) == 1 then
			return path
		end
	end
	return nil
end

function M.parse_make_targets(makefile)
	local seen = {}
	local targets = {}

	for _, line in ipairs(fn.readfile(makefile)) do
		if not line:match("^%s*#") and not line:match("^%s*\t") then
			local lhs = line:match("^([^:#=]+):")
			if lhs then
				for target in lhs:gmatch("%S+") do
					if target ~= ".PHONY" and not seen[target] then
						seen[target] = true
						targets[#targets + 1] = target
					end
				end
			end
		end
	end

	return targets
end

function M.make_targets_async(opts)
	opts = opts or {}
	local cwd = opts.cwd or uv.cwd()
	local makefile = find_makefile(cwd)
	if not makefile then
		echo("No Makefile found in " .. cwd, "WarningMsg")
		return
	end

	local targets = M.parse_make_targets(makefile)
	if #targets == 0 then
		echo("No targets found in " .. makefile, "WarningMsg")
		return
	end

	local function run(selection)
		if selection and selection ~= "" then
			M.run_command_async((opts.make_command or config.make_command) .. " " .. selection, { cwd = cwd })
		end
	end

	local picker = opts.picker or config.picker
	if type(picker) == "function" then
		picker(targets, {
			prompt = opts.prompt or "Make target",
			cwd = cwd,
			makefile = makefile,
		}, run)
		return
	end

	vim.ui.select(targets, { prompt = opts.prompt or "Make target" }, run)
end

local function create_commands()
	api.nvim_create_user_command("CompmodRun", function(command_opts)
		M.run_command_async(command_opts.args)
	end, { nargs = "+", complete = "shellcmd" })

	api.nvim_create_user_command("CompmodCompile", M.prompt_and_run_command_async, {})
	api.nvim_create_user_command("CompmodGrep", M.grep_async, {})
	api.nvim_create_user_command("CompmodMake", function()
		M.make_targets_async()
	end, {})
	api.nvim_create_user_command("CompmodStop", M.stop, {})
end

local function create_keymaps(keymaps)
	if not keymaps then
		return
	end

	local maps = keymaps == true and {
		make = "<leader>m",
		compile = "<leader>M",
		grep = "<leader>r",
	} or keymaps

	if maps.make then
		vim.keymap.set("n", maps.make, M.make_targets_async, { desc = "Compmod make" })
	end
	if maps.compile then
		vim.keymap.set("n", maps.compile, M.prompt_and_run_command_async, { desc = "Compmod compile" })
	end
	if maps.grep then
		vim.keymap.set("n", maps.grep, M.grep_async, { desc = "Compmod grep" })
	end
	if maps.stop then
		vim.keymap.set("n", maps.stop, M.stop, { desc = "Compmod stop" })
	end
end

function M.setup(opts)
	config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), config, opts or {})

	if config.commands then
		create_commands()
	end
	create_keymaps(config.keymaps)
end

function M.get_active_process()
	return active_process
end

return M
