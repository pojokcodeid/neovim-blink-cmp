-- ~/.config/nvim/lua/config/new_project.lua
-- Butuh Neovim 0.10+

local function notify(msg, level)
	vim.notify(msg, level or vim.log.levels.INFO, { title = "New Project" })
end

-- Tambahkan bahasa lain di tabel ini (java, dll)
local templates = {
	go = {
		executable = "go",
		main_file = "main.go",
		files = {
			["main.go"] = {
				"package main",
				"",
				'import "fmt"',
				"",
				"func main() {",
				'\tfmt.Println("Hello, World!")',
				"}",
			},
		},
		-- command yang dijalankan di root project (membuat go.mod)
		init = function(name)
			return { "go", "mod", "init", name }
		end,
	},
}

local function create_project(template, location, name)
	local base = vim.fn.fnamemodify(vim.fs.normalize(location), ":p")
	local root = vim.fs.normalize(base .. "/" .. name)

	if vim.fn.executable(template.executable) == 0 then
		return notify("'" .. template.executable .. "' tidak ditemukan di PATH", vim.log.levels.ERROR)
	end

	-- Jangan menimpa file atau folder yang sudah berisi
	local stat = vim.uv.fs_stat(root)
	if stat and (stat.type ~= "directory" or vim.fs.dir(root)() ~= nil) then
		return notify("Sudah ada dan tidak kosong: " .. root, vim.log.levels.ERROR)
	end

	vim.fn.mkdir(root, "p")

	for filename, lines in pairs(template.files) do
		vim.fn.writefile(lines, root .. "/" .. filename)
	end

	local result = vim.system(template.init(name), { cwd = root, text = true }):wait()
	if result.code ~= 0 then
		return notify("Gagal inisialisasi:\n" .. result.stderr, vim.log.levels.ERROR)
	end

	vim.cmd("silent! %bd")
	vim.api.nvim_set_current_dir(root)
	vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. template.main_file))
	notify("Project dibuat di " .. root)
	vim.cmd("NvimTreeToggle")
	vim.cmd("e main.go")
end

local function ask_name(template, location)
	vim.ui.input({ prompt = "Nama project: " }, function(name)
		if not name or name == "" then
			return
		end
		if not name:match("^[%w%._%-]+$") or name == "." or name == ".." then
			return notify("Nama hanya boleh huruf, angka, titik, _ dan -", vim.log.levels.ERROR)
		end
		create_project(template, location, name)
	end)
end

local function ask_location(template)
	vim.ui.input({
		prompt = "Lokasi: ",
		default = vim.fn.getcwd(),
		completion = "dir",
	}, function(location)
		if not location then
			return -- dibatalkan (Esc)
		end
		if location == "" then
			location = vim.fn.getcwd()
		end
		vim.schedule(function()
			ask_name(template, location)
		end)
	end)
end

vim.api.nvim_create_user_command("CreateNewProjeck", function()
	local choices = vim.tbl_keys(templates)
	table.sort(choices)

	vim.ui.select(choices, { prompt = "Pilih jenis project:" }, function(choice)
		if not choice then
			return
		end
		vim.schedule(function()
			ask_location(templates[choice])
		end)
	end)
end, { desc = "Buat project baru" })
