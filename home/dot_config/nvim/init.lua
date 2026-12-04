-- No plugins, so it works offline. Must run on Neovim 0.10 and newer.
-- A project's .editorconfig overrides the indentation below.

vim.g.mapleader = " "
vim.g.maplocalleader = " "

local o = vim.opt
o.number = true
o.relativenumber = true
o.mouse = "a"
o.undofile = true
o.ignorecase = true
o.smartcase = true
o.expandtab = true
o.shiftwidth = 4
o.tabstop = 4
o.softtabstop = 4
o.smartindent = true
o.splitright = true
o.splitbelow = true
o.scrolloff = 5
o.signcolumn = "yes"
o.list = true
o.listchars = { tab = "» ", trail = "·", nbsp = "␣" }
o.path:append("**") -- :find searches subfolders
o.wildignore:append({ "*/.git/*", "*/__pycache__/*", "*/build/*", "*.o" })

pcall(vim.cmd.colorscheme, "habamax")

local map = vim.keymap.set
map("n", "<Esc>", "<cmd>nohlsearch<CR>")
map("n", "<leader>w", "<cmd>write<CR>", { desc = "Save" })
map("n", "<leader>q", "<cmd>quit<CR>", { desc = "Quit" })
map("n", "<leader>e", "<cmd>Explore<CR>", { desc = "File browser" })
map("n", "<leader>m", "<cmd>make<CR>", { desc = "Make" })
map({ "n", "v" }, "<leader>y", '"+y', { desc = "Copy to clipboard" })
for _, key in ipairs({ "h", "j", "k", "l" }) do
  map("n", "<C-" .. key .. ">", "<C-w>" .. key)
end

local group = vim.api.nvim_create_augroup("dotfiles", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = { "yaml", "json", "lua", "sh", "bash", "zsh" },
  callback = function(args)
    -- Leave indentation alone where .editorconfig set it.
    local editorconfig = vim.b[args.buf].editorconfig or {}
    if editorconfig.indent_size or editorconfig.indent_style then
      return
    end
    vim.bo[args.buf].shiftwidth = 2
    vim.bo[args.buf].tabstop = 2
    vim.bo[args.buf].softtabstop = 2
  end,
})
vim.api.nvim_create_autocmd("TextYankPost", {
  group = group,
  callback = function()
    (vim.hl or vim.highlight).on_yank()
  end,
})

-- Over SSH, or with no clipboard tool, copy through the terminal (OSC 52).
-- Pasting returns the last yank, since many terminals refuse clipboard reads;
-- use the terminal's own paste for text from outside.
local function has_clipboard_tool()
  for _, tool in ipairs({ "wl-copy", "xclip", "xsel", "pbcopy", "clip.exe" }) do
    if vim.fn.executable(tool) == 1 then
      return true
    end
  end
  return false
end

if vim.env.SSH_TTY or not has_clipboard_tool() then
  local osc52 = require("vim.ui.clipboard.osc52")
  local function paste()
    return { vim.fn.split(vim.fn.getreg('"'), "\n"), vim.fn.getregtype('"') }
  end
  vim.g.clipboard = {
    name = "OSC 52",
    copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end

-- Machine-specific settings (not tracked)
local machine = vim.fn.stdpath("config") .. "/local.lua"
if vim.uv.fs_stat(machine) then
  dofile(machine)
end
