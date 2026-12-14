-- Disable netrw (built-in file browser); nvim-tree replaces it. Must run first.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

-- Make sure Go and Go tools are found even when Neovim starts from a minimal PATH
-- (e.g. a Herdr popup / Yazi on vbm). Only adds dirs that exist.
for _, dir in ipairs({ "/usr/local/go/bin", "/opt/homebrew/bin", vim.fn.expand("~/go/bin") }) do
  if vim.fn.isdirectory(dir) == 1 and not vim.env.PATH:find(dir, 1, true) then
    vim.env.PATH = dir .. ":" .. vim.env.PATH
  end
end

-- Clipboard: use the system tool when there is one (pbcopy on macOS). Over SSH
-- (e.g. vbm) there is none, so copy through the terminal with OSC 52 instead.
-- Paste comes from Neovim's own register: OSC 52 paste is often unsupported.
if vim.fn.executable("pbcopy") == 0 and vim.fn.executable("xclip") == 0
    and vim.fn.executable("xsel") == 0 and vim.fn.executable("wl-copy") == 0 then
  local osc52 = require("vim.ui.clipboard.osc52")
  local function paste()
    return { vim.split(vim.fn.getreg('"'), "\n"), vim.fn.getregtype('"') }
  end
  vim.g.clipboard = {
    name = "OSC 52",
    copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end

-- Line numbers on by default; \tn toggles them
vim.o.number = true
vim.keymap.set("n", "<leader>tn", function() vim.wo.number = not vim.wo.number end, { desc = "Toggle line numbers" })

-- Option+Left/Right moves by word, like in the terminal.
vim.keymap.set("i", "<M-Left>", "<S-Left>", { desc = "Word back" })
vim.keymap.set("i", "<M-Right>", "<S-Right>", { desc = "Word forward" })
vim.keymap.set({ "n", "v" }, "<M-Left>", "b", { desc = "Word back" })
vim.keymap.set({ "n", "v" }, "<M-Right>", "w", { desc = "Word forward" })

-- Use exact hex colors (truecolor)
vim.o.termguicolors = true
-- Built-in "evening" colorscheme (dark blue-grey background)
vim.cmd.colorscheme("evening")

-- Build telescope-fzf-native after install/update (vim.pack has no build step).
-- Must be defined before vim.pack.add().
vim.api.nvim_create_autocmd("PackChanged", {
  callback = function(ev)
    local name, kind = ev.data.spec.name, ev.data.kind
    if name == "telescope-fzf-native.nvim" and (kind == "install" or kind == "update") then
      vim.system({ "make" }, { cwd = ev.data.path }):wait()
    end
  end,
})

-- Plugins (Neovim 0.12 built-in manager; update with :lua vim.pack.update())
vim.pack.add({
  -- VSCode-style diff review: :CodeDiff, :CodeDiff history, :CodeDiff file HEAD ...
  { src = "https://github.com/esmuellert/codediff.nvim", version = vim.version.range("4") },
  -- Git change markers in the gutter + hunk navigation in normal buffers
  { src = "https://github.com/lewis6991/gitsigns.nvim", version = vim.version.range("2") },
  -- Go support (gopls, :GoRun/:GoTest/:GoDef ...). Pinned to the latest stable tag:
  -- vim-go tags like "v1.29" are not picked correctly by vim.version.range().
  { src = "https://github.com/fatih/vim-go", version = "v1.29" },
  -- File explorer sidebar: <leader>e toggle
  { src = "https://github.com/nvim-tree/nvim-web-devicons" },
  { src = "https://github.com/nvim-tree/nvim-tree.lua", version = vim.version.range("1") },
  -- Fuzzy finder: \ff files, \fg grep, \fb buffers, \fr recent (see bottom of file)
  { src = "https://github.com/nvim-lua/plenary.nvim" },
  { src = "https://github.com/nvim-telescope/telescope.nvim", version = vim.version.range("0.2") },
  { src = "https://github.com/nvim-telescope/telescope-fzf-native.nvim" },
})

-- vim-go: richer Go syntax colors
vim.g.go_highlight_types = 1
vim.g.go_highlight_fields = 1
vim.g.go_highlight_functions = 1
vim.g.go_highlight_function_calls = 1
vim.g.go_highlight_operators = 1
vim.g.go_highlight_extra_types = 1
vim.g.go_highlight_build_constraints = 1
vim.g.go_highlight_generate_tags = 1

require("gitsigns").setup({
  on_attach = function(bufnr)
    local gs = require("gitsigns")
    local map = function(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
    end

    -- Jump between changes (keeps Vim's own ]c/[c inside :diff windows)
    map("n", "]c", function()
      if vim.wo.diff then vim.cmd.normal({ "]c", bang = true }) else gs.nav_hunk("next") end
    end, "Next git change")
    map("n", "[c", function()
      if vim.wo.diff then vim.cmd.normal({ "[c", bang = true }) else gs.nav_hunk("prev") end
    end, "Previous git change")

    -- Inspect / act on the change under the cursor (<leader> is \ by default)
    map("n", "<leader>hp", gs.preview_hunk, "Preview change (popup)")
    map("n", "<leader>hi", gs.preview_hunk_inline, "Preview change (inline)")
    map("n", "<leader>hs", gs.stage_hunk, "Stage/unstage change")
    map("n", "<leader>hr", gs.reset_hunk, "Reset (discard) change")
    map("v", "<leader>hs", function() gs.stage_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Stage selected lines")
    map("v", "<leader>hr", function() gs.reset_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Reset selected lines")
    map("n", "<leader>hb", function() gs.blame_line({ full = true }) end, "Blame this line")
    map("n", "<leader>tb", gs.toggle_current_line_blame, "Toggle current-line blame")
  end,
})

require("codediff").setup({
  diff = {
    -- Tab at the last change of a file continues into the next file's first change
    cycle_hunks_across_files = true,
  },
  keymaps = {
    view = {
      quit = { "q", "<Esc>" },            -- Esc also closes (and returns to Yazi when opened with g d)
      next_hunk = { "]c", "<Tab>" },      -- one key: next change
      prev_hunk = { "[c", "<S-Tab>" },    -- one key: previous change
    },
  },
  highlights = {
    -- Plain red-tinted background so deleted code keeps syntax colors.
    line_delete = "#3E2C2C",
  },
})

require("nvim-tree").setup({
  view = { width = 32 },
  renderer = { group_empty = true },       -- show a/b/c as one line when folders only contain one folder
  filters = {
    dotfiles = false,                      -- toggle with H inside the tree
    git_ignored = false,                   -- show .gitignore'd files too; toggle with I
  },
  update_focused_file = { enable = true }, -- highlight the current file in the tree
})
-- Keep \e a complete key: any other <leader>e... mapping makes \e wait for more
-- keys, and pressing Enter to confirm opens the file under the cursor.
vim.keymap.set("n", "<leader>e", "<cmd>NvimTreeToggle<cr>", { desc = "Toggle file tree" })

-- Telescope fuzzy finder. In the picker: Enter open, Ctrl-v/Ctrl-x split, Esc Esc close.
require("telescope").setup({
  -- Include dotfiles and .gitignore'd files everywhere; only .git/ itself stays hidden.
  pickers = {
    find_files = { hidden = true, no_ignore = true, file_ignore_patterns = { "^.git/" } },
    live_grep = { additional_args = { "--hidden", "--no-ignore", "--glob", "!.git/" } },
    grep_string = { additional_args = { "--hidden", "--no-ignore", "--glob", "!.git/" } },
  },
})
pcall(require("telescope").load_extension, "fzf") -- skip quietly if not built yet

local tb = require("telescope.builtin")
vim.keymap.set("n", "<leader>ff", tb.find_files,  { desc = "Find file" })
vim.keymap.set("n", "<leader>fg", tb.live_grep,   { desc = "Grep in project" })
vim.keymap.set("n", "<leader>fb", tb.buffers,     { desc = "Open buffers" })
vim.keymap.set("n", "<leader>fr", tb.oldfiles,    { desc = "Recent files" })
vim.keymap.set("n", "<leader>fw", tb.grep_string, { desc = "Grep word under cursor" })
vim.keymap.set("n", "<leader>f.", tb.resume,      { desc = "Resume last picker" })
