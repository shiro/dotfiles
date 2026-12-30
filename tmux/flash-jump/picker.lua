-- nvim side of flash-jump.sh: shows $FLASH_JUMP_DIR/screen, runs flash.nvim on
-- it and writes "first row col" to $FLASH_JUMP_DIR/match (nothing when
-- cancelled): the first row with text, and the position of the chosen match.
-- All are 0-based, columns count characters.
--
-- Theme and flash options come from the regular nvim config.

local dir = vim.env.FLASH_JUMP_DIR

local function signal(name) vim.system({ "tmux", "wait-for", "-S", vim.env.FLASH_JUMP_CHANNEL .. "-" .. name }):wait() end

local function setup()
  vim.loader.enable()

  for _, plugin in ipairs({ "catppuccin", "flash.nvim" }) do
    vim.opt.rtp:prepend(vim.fn.stdpath("data") .. "/lazy/" .. plugin)
  end

  -- the text has to cover the whole pane, exactly like the original
  vim.o.laststatus = 0
  vim.o.cmdheight = 0
  vim.o.showmode = false
  vim.o.ruler = false
  vim.o.termguicolors = true

  -- cancel right away on escape
  vim.o.ttimeoutlen = 5

  require("plugins.theme")[1].init()
  require("flash").setup(require("plugins.jumping")[1].opts)
end

-- render the captured text, including its colors
local function show_screen()
  local file = assert(io.open(dir .. "/screen", "rb"))
  local text = file:read("*a"):gsub("\n$", ""):gsub("\n", "\r\n")
  file:close()

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_chan_send(vim.api.nvim_open_term(buf, {}), text)

  -- terminal buffers are filled asynchronously
  vim.wait(50, function() return vim.fn.search("\\S", "nw") > 0 end, 1)
  vim.cmd("normal! G0")
end

local function pick()
  -- fires while flash waits for the first key, so when everything is drawn
  vim.defer_fn(function() signal("ready") end, 15)

  require("flash").jump({
    search = { forward = false },
    -- the prompt would cover the last line
    prompt = { enabled = false },
    action = function(match)
      local row, byte = match.pos[1], match.pos[2]
      local col = vim.fn.charidx(vim.fn.getline(row), byte)
      local first = vim.fn.nextnonblank(1)
      vim.fn.writefile({ ("%d %d %d"):format(first - 1, row - 1, col) }, dir .. "/match")
    end,
  })

  -- flash-jump.sh swaps this pane out and kills it, exiting here would flicker
  signal("done")
end

local function try(fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then return end
  vim.fn.writefile(vim.split(err, "\n"), dir .. "/error")
  vim.cmd("cquit")
end

try(setup)
vim.api.nvim_create_autocmd("VimEnter", {
  callback = vim.schedule_wrap(function()
    try(function()
      show_screen()
      pick()
    end)
  end),
})
