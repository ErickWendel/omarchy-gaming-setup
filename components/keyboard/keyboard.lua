-- Keyboard layout managed by omarchy-gaming-setup (components/keyboard).
-- US International with dead keys. ~/.XCompose includes accents.XCompose,
-- which limits the dead keys to Portuguese, Spanish and English accents:
--   'a á  'c ç  `a à  ^e ê  ~a ã  ~n ñ  "u ü
-- and types every other combination as is (it's, "abc", `code`), no Space needed.
hl.config({
  input = {
    kb_layout = "us",
    kb_variant = "intl",
    kb_options = "omarchy:shift_caps_compose",
  },
})
