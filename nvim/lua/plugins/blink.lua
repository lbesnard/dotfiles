return {
  -- completion: Enter accepts (LazyVim default), Tab / Shift-Tab move through the menu
  {
    "saghen/blink.cmp",
    opts = {
      keymap = {
        preset = "enter",
        ["<Tab>"] = { "select_next", "snippet_forward", "fallback" },
        ["<S-Tab>"] = { "select_prev", "snippet_backward", "fallback" },
      },
      -- show function signatures while typing arguments
      signature = { enabled = true },
    },
  },
}
