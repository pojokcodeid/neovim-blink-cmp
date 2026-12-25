-- ~/.config/nvim/after/plugin/cfml_script_sql_hl.lua
-- Pewarnaan SQL di dalam string CFScript, mis.
--   qTextQuery = "UPDATE tabel SET kolom = :param ...";
--   LOCAL.sqlq &= "WHERE EC.company_id = :company_id";   (potongan SQL)
-- Memakai extmark, jadi tidak terpengaruh node ERROR dari parser SQL.
-- Group warna CfmlSql* sama dengan cfml_query_hl.lua.

local ns = vim.api.nvim_create_namespace("cfml_script_sql")

-- ─── Warna (default = true: tidak menimpa definisi di file lain) ────────
local SQL_LINKS = {
	CfmlSqlText = "@punctuation.delimiter",
	CfmlSqlKeyword = "@keyword",
	CfmlSqlFunction = "@function.call",
	CfmlSqlNumber = "@number",
	CfmlSqlString = "@string",
	CfmlSqlComment = "@comment",
	CfmlSqlTable = "@type",
	CfmlSqlColumn = "@variable.member",
	CfmlSqlOperator = "@operator",
}
local function sql_colors()
	for group, target in pairs(SQL_LINKS) do
		vim.api.nvim_set_hl(0, group, { link = target, default = true })
	end
end
sql_colors()
vim.api.nvim_create_autocmd("ColorScheme", { callback = sql_colors })

-- ─── Keyword SQL ────────────────────────────────────────────────────────
local KW = {}
for w in
	([[select from where and or not in is null as join left right inner
  outer full cross on group by order having case when then else end insert
  into values update set delete union all distinct top like between exists
  asc desc limit with over partition offset fetch next rows only create
  table alter drop index primary key default cast convert]]):gmatch("%a+")
do
	KW[w] = true
end
local TABLE_KW = { from = true, join = true, into = true, update = true, table = true }

-- string dianggap SQL kalau diawali salah satu kata ini + spasi
local SQL_START = { "select", "insert", "update", "delete", "with" }

-- potongan SQL (fragment) yang biasanya di-append ke query utama,
-- mis. "AND x = :x", "WHERE a.id = :id", "ORDER BY ...".
-- Perlu "sinyal SQL" tambahan supaya string biasa seperti "and then" tidak ikut terwarnai.
local FRAG_START = {
	"and",
	"or",
	"where",
	"on",
	"join",
	"left",
	"right",
	"inner",
	"outer",
	"full",
	"cross",
	"group",
	"order",
	"having",
	"set",
	"from",
	"union",
	"values",
	"limit",
	"offset",
}

local function looks_like_sql(s)
	local first = s:match("^%s*(%a+)%s")
	if not first then
		return false
	end
	first = first:lower()

	for _, k in ipairs(SQL_START) do
		if first == k then
			return true
		end
	end

	for _, k in ipairs(FRAG_START) do
		if first == k then
			-- sinyal: :param, alias.kolom, operator pembanding, atau "by"
			return s:find(":[%a_]") ~= nil
				or s:find("[%a_][%w_]*%.[%a_][%w_]*") ~= nil
				or s:find("[=<>]") ~= nil
				or s:find("%f[%a]by%f[%A]") ~= nil -- group by / order by
		end
	end
	return false
end

-- prefix = teks di baris yang sama sebelum tanda kutip pembuka
local function is_sql(prefix, s)
	if looks_like_sql(s) then
		return true
	end
	-- string yang di-assign / di-append ke variabel bernama *query* atau *sql*
	local lhs = prefix:match("([%w_%.]+)%s*&?=[^=({]*$")
	if lhs then
		lhs = lhs:lower()
		if lhs:find("query") or lhs:find("sql") then
			return true
		end
	end
	-- daftar kolom: "tabel.kolom ..." atau ", tabel.kolom, ..."
	return s:find("^%s*,?%s*[%a_][%w_]*%.[%a_][%w_]*[%s,]") ~= nil
end

-- ─── Pemindai string CFML ───────────────────────────────────────────────
-- Membaca string mulai dari kutip pembuka di posisi `open`, termasuk ekspresi
-- #...# (boleh multi-baris) yang berisi string lagi, mis. #x ? "AND ..." : ""#
local function scan_string(text, open)
	local quote = text:sub(open, open)
	local str = { open = open, holes = {}, children = {} }
	local i, n = open + 1, #text
	while i <= n do
		local c = text:sub(i, i)
		if c == quote then
			if text:sub(i + 1, i + 1) ~= quote then
				str.close = i
				return str
			end
			i = i + 2 -- kutip ganda = escape
		elseif c == "#" then
			if text:sub(i + 1, i + 1) == "#" then
				i = i + 2 -- ## = tanda pagar biasa
			else
				local j = i + 1
				while j <= n do
					local d = text:sub(j, j)
					if d == "#" then
						break
					elseif d == '"' or d == "'" then
						local child = scan_string(text, j)
						if not child then
							return nil
						end
						str.children[#str.children + 1] = child
						j = child.close
					end
					j = j + 1
				end
				if j > n then
					return nil
				end
				str.holes[#str.holes + 1] = { i, j }
				i = j + 1
			end
		else
			i = i + 1
		end
	end
	return nil
end

-- isi string tanpa bagian #...#
local function literal_text(text, str)
	local parts, cur = {}, str.open + 1
	for _, h in ipairs(str.holes) do
		parts[#parts + 1] = text:sub(cur, h[1] - 1)
		cur = h[2] + 1
	end
	parts[#parts + 1] = text:sub(cur, str.close - 1)
	return table.concat(parts, " ")
end

-- string di dalam #...# milik query SQL: cukup dilihat kata/tanda awalnya
local function is_nested_sql(s)
	if s:match("^%s*,") then
		return true
	end
	local first = (s:match("^%s*(%a+)%s") or ""):lower()
	return vim.tbl_contains(SQL_START, first) or vim.tbl_contains(FRAG_START, first)
end

-- true kalau file bergaya script (isi pertama setelah komentar bukan tag)
local function is_script(text)
	local t = text:gsub("<!%-%-%-.-%-%-%->", ""):gsub("/%*.-%*/", ""):gsub("//[^\n]*", "")
	return t:match("^%s*([^%s])") ~= "<"
end

-- semua string tingkat teratas, komentar dilewati (tidak bergantung parser)
local function lex_strings(text)
	local list, i, n = {}, 1, #text
	while i <= n do
		local c = text:sub(i, i)
		local stop
		if text:sub(i, i + 1) == "//" then
			stop = text:find("\n", i, true) or n
		elseif text:sub(i, i + 1) == "/*" then
			local _, e = text:find("*/", i + 2, true)
			stop = e or n
		elseif text:sub(i, i + 4) == "<!---" then
			local _, e = text:find("--->", i + 5, true)
			stop = e or n
		elseif c == '"' or c == "'" then
			local str = scan_string(text, i)
			if str then
				list[#list + 1] = str
				stop = str.close
			end
		end
		i = (stop or i) + 1
	end
	return list
end

local P = { base = 240, sql = 250, ident = 253, str = 260, comment = 265, hash = 330 }

local query_cache
local function get_query()
	if query_cache == nil then
		local ok, q = pcall(vim.treesitter.query.parse, "cfscript", "(string) @s")
		query_cache = ok and q or false
	end
	return query_cache
end

local function apply(buf)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

	local q = get_query()
	if not q then
		return
	end
	local ok, parser = pcall(vim.treesitter.get_parser, buf)
	if not ok or not parser then
		return
	end
	pcall(function()
		parser:parse(true)
	end)

	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local text = table.concat(lines, "\n")

	local starts, o = {}, 0
	for i, l in ipairs(lines) do
		starts[i] = o
		o = o + #l + 1
	end

	local function pos(byte)
		local lo, hi = 1, #starts
		while lo < hi do
			local mid = math.ceil((lo + hi) / 2)
			if starts[mid] <= byte then
				lo = mid
			else
				hi = mid - 1
			end
		end
		return lo - 1, byte - starts[lo]
	end

	local function mark(s, e, hl, prio)
		local r1, c1 = pos(s - 1)
		local r2, c2 = pos(e)
		vim.api.nvim_buf_set_extmark(buf, ns, r1, c1, {
			end_row = r2,
			end_col = c2,
			hl_group = hl,
			priority = prio,
		})
	end

	-- 1-based offset byte dari (row, col) 0-based
	local function off(row, col)
		return starts[row + 1] + col + 1
	end

	local raw_mark = mark

	-- hashes = rentang #...# (ekspresi CFML) yang tidak boleh diwarnai sebagai SQL
	local function color_sql(r1, r2, hashes)
		-- mark khusus SQL: lewati bagian yang berada di dalam #...#
		local function mark(s, e, hl, prio)
			local cur = s
			for _, h in ipairs(hashes) do
				if h[2] >= cur and h[1] <= e then
					if h[1] > cur then
						raw_mark(cur, h[1] - 1, hl, prio)
					end
					cur = math.max(cur, h[2] + 1)
					if cur > e then
						return
					end
				end
			end
			if cur <= e then
				raw_mark(cur, e, hl, prio)
			end
		end

		-- warna dasar seluruh isi query (menimpa hijau string)
		mark(r1, r2, "CfmlSqlText", P.base)

		-- :parameter
		local p = r1
		while true do
			local s, e = text:find(":[%a_][%w_]*", p)
			if not s or s > r2 then
				break
			end
			mark(s, s, "CfmlSqlOperator", P.ident + 1)
			mark(s + 1, e, "CfmlSqlColumn", P.ident + 1)
			p = e + 1
		end

		-- qualifier.kolom
		p = r1
		while true do
			local s, e, qn, cn = text:find("([%a_][%w_]*)%.([%a_][%w_]*)", p)
			if not s or s > r2 then
				break
			end
			mark(s, s + #qn - 1, "CfmlSqlTable", P.ident)
			mark(e - #cn + 1, e, "CfmlSqlColumn", P.ident)
			p = e + 1
		end

		-- kata: keyword, fungsi, tabel, alias, kolom polos
		local state, pe, prevw = 0, r1 - 1, ""
		p = r1
		while true do
			local s, e = text:find("[%a_][%w_]*", p)
			if not s or s > r2 then
				break
			end
			local w = text:sub(s, e):lower()
			local isfn = text:sub(e + 1, e + 1) == "("
			local is_table = false

			if state == 1 then
				if KW[w] then
					state = 0
				else
					mark(s, e, "CfmlSqlTable", P.ident)
					is_table = true
					state = 2
				end
			elseif state == 2 then
				local gap = text:sub(pe + 1, s - 1)
				if gap == "." then
					mark(s, e, "CfmlSqlTable", P.ident)
					is_table = true
				else
					state = 0
					if not KW[w] and not isfn and gap:match("^%s+$") then
						mark(s, e, "CfmlSqlTable", P.ident)
						is_table = true
					end
				end
			end

			-- kata setelah ":" adalah parameter, sudah diwarnai di atas
			local after_colon = text:sub(s - 1, s - 1) == ":"

			if KW[w] and not after_colon then
				mark(s, e, "CfmlSqlKeyword", P.sql)
				if TABLE_KW[w] then
					state = 1
				end
			elseif isfn then
				mark(s, e, "CfmlSqlFunction", P.sql)
			elseif not is_table and not after_colon and prevw ~= "as" then
				mark(s, e, "CfmlSqlColumn", P.sql + 1)
			end

			prevw = w
			pe = e
			p = e + 1
		end

		-- angka
		p = r1
		while true do
			local s, e = text:find("%f[%w_]%d+%.?%d*%f[^%w_]", p)
			if not s or s > r2 then
				break
			end
			mark(s, e, "CfmlSqlNumber", P.sql)
			p = e + 1
		end

		-- operator
		p = r1
		while true do
			local s, e = text:find("[=<>!+*/%%]+", p)
			if not s or s > r2 then
				break
			end
			mark(s, e, "CfmlSqlOperator", P.ident)
			p = e + 1
		end

		-- string '...'
		p = r1
		while true do
			local s, e = text:find("'[^'\n]*'", p)
			if not s or s > r2 then
				break
			end
			mark(s, e, "CfmlSqlString", P.str)
			p = e + 1
		end

		-- komentar SQL --
		p = r1
		while true do
			local s, e = text:find("%-%-[^\n]*", p)
			if not s or s > r2 then
				break
			end
			mark(s, e, "CfmlSqlComment", P.comment)
			p = e + 1
		end
	end

	local function color_string(str, parent_is_sql, prefix)
		local body = literal_text(text, str)
		local sql
		if parent_is_sql then
			sql = is_nested_sql(body) or looks_like_sql(body)
		else
			sql = is_sql(prefix, body)
		end
		if sql and str.close - str.open > 1 then
			color_sql(str.open + 1, str.close - 1, str.holes)
		end
		for _, child in ipairs(str.children) do
			-- "yyyy-mm-dd" dsb. tetap string biasa
			color_string(child, sql or parent_is_sql, "")
		end
	end

	if is_script(text) then
		for _, str in ipairs(lex_strings(text)) do
			local row, col = pos(str.open - 1)
			color_string(str, false, lines[row + 1]:sub(1, col))
		end
		return
	end

	-- kumpulkan posisi awal semua string, lalu proses berurutan dari atas
	local found = {}
	parser:for_each_tree(function(tree, ltree)
		if ltree:lang() ~= "cfscript" then
			return
		end
		for _, node in q:iter_captures(tree:root(), buf) do
			local sr, sc = node:range()
			found[#found + 1] = { open = off(sr, sc), prefix = (lines[sr + 1] or ""):sub(1, sc) }
		end
	end)
	table.sort(found, function(x, y)
		return x.open < y.open
	end)

	local done = 0
	for _, f in ipairs(found) do
		local c = text:sub(f.open, f.open)
		-- string di dalam string yang sudah diproses dilewati
		if f.open > done and (c == '"' or c == "'") then
			local str = scan_string(text, f.open)
			if str then
				done = str.close
				color_string(str, false, f.prefix)
			end
		end
	end
end

local group = vim.api.nvim_create_augroup("CfmlScriptSql", { clear = true })
vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost", "TextChanged", "InsertLeave" }, {
	group = group,
	pattern = { "*.cfc", "*.cfm" },
	callback = function(a)
		apply(a.buf)
	end,
})

for _, b in ipairs(vim.api.nvim_list_bufs()) do
	local name = vim.api.nvim_buf_get_name(b)
	if name:match("%.cfc$") or name:match("%.cfm$") then
		apply(b)
	end
end
