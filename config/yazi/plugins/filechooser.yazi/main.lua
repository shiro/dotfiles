--- @since 26.9.1
--- @sync entry

-- Makes yazi usable as an open/save dialog, see nixos/shared/file-chooser.nix.
-- Outside of a dialog (FILECHOOSER_MODE is unset) the keys work as usual.
--
-- plugin filechooser enter:   enter the directory, or pick the file
-- plugin filechooser confirm: save here / pick this folder / open

local MODE = os.getenv("FILECHOOSER_MODE")
local OUT = os.getenv("FILECHOOSER_OUT")
local NAME = os.getenv("FILECHOOSER_NAME") or ""

local HINTS = {
	save = "Save: " .. ui.truncate(NAME, { max = 25 }) .. "  [Enter] save here  [q] cancel ",
	directory = "Pick a folder  [Enter] use this folder  [q] cancel ",
	open = "Open a file  [Enter] open  [q] cancel ",
	["open-multiple"] = "Open files  [Space] select  [Enter] open  [q] cancel ",
}

local function fail(content)
	ya.notify { title = "File chooser", content = content, timeout = 5, level = "error" }
end

-- async
local function finish(path)
	local ok, err = fs.write(Url(OUT), path .. "\n")
	if not ok then
		return fail("Failed to write the result: " .. tostring(err))
	end
	ya.emit("quit", {})
end

-- async
local function save(cwd, name)
	local value, event = ya.input {
		pos = { "center", w = 70 },
		title = "Save as:",
		value = name,
	}
	if event ~= 1 or not value or value == "" then
		return
	end

	local home = os.getenv("HOME")
	if value:sub(1, 2) == "~/" and home then
		value = home .. value:sub(2)
	end
	local path = value:sub(1, 1) == "/" and value or (cwd == "/" and "" or cwd) .. "/" .. value
	if path:sub(-1) == "/" then
		return fail("The file name is missing")
	end

	local url = Url(path)
	local cha = fs.cha(url, true)
	if cha and cha.is_dir then
		return fail("A folder with this name already exists")
	elseif cha then
		local overwrite = ya.confirm {
			pos = { "center", w = 70, h = 10 },
			title = "Overwrite?",
			body = path .. "\nalready exists. Overwrite it?",
		}
		if not overwrite then
			return
		end
	else
		local ok, err = fs.create("dir_all", url.parent)
		if not ok then
			return fail("Failed to create the folder: " .. tostring(err))
		end
	end

	finish(path)
end

local function setup()
	if not MODE then
		return
	end
	Header:children_add(function()
		return ui.Line(HINTS[MODE] or ""):fg("yellow")
	end, 100, Header.RIGHT)

	-- hide the preview, the dialog is too narrow for it
	local old_layout = Tab.layout
	Tab.layout = function(self, ...)
		old_layout(self, ...)
		self._chunks = ui.Layout()
			:direction(ui.Layout.HORIZONTAL)
			:constraints({
				ui.Constraint.Ratio(1, 4),
				ui.Constraint.Ratio(3, 4),
				ui.Constraint.Length(0),
			})
			:split(self._area)
	end
end

local function entry(_, job)
	local action = job.args[1]
	local hovered = cx.active.current.hovered
	local on_dir = hovered and hovered.cha.is_dir
	local cwd = tostring(cx.active.current.cwd)

	if action == "enter" and on_dir then
		ya.emit("enter", {})
	elseif MODE == "save" then
		-- picking an existing file suggests its name
		local name = action == "enter" and hovered and hovered.name or NAME
		ya.async(function() save(cwd, name) end)
	elseif MODE == "directory" then
		if action == "confirm" then
			ya.async(function() finish(cwd) end)
		end
	elseif MODE == "open" and on_dir then
		ya.emit("enter", {})
	else
		ya.emit("open", { hovered = action == "enter" or MODE == "open" })
	end
end

return { setup = setup, entry = entry }
