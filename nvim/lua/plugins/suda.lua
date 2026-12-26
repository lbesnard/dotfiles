return {
  -- edit files owned by another user: opened as suda://<path>, sudo password asked on write
  -- (and on open if the file isn't readable). Manual: :SudaRead / :SudaWrite
  {
    "lambdalisue/vim-suda",
    lazy = false, -- must be loaded before the first buffer for smart edit
    cond = vim.fn.executable("sudo") == 1, -- e.g. not on Termux
    init = function()
      vim.g.suda_smart_edit = 1
    end,
  },
}
