-- Project-local editor settings for /etc/nixos, loaded by nvim-config's
-- init.lua through vim.secure.read('.nvim.lua').
--
-- The repo keeps its lint and format configs under tooling/ and every CLI
-- caller passes them by path (just lint, nix fmt). The editor has to pass the
-- same paths, otherwise nvim-lint and conform resolve their defaults and
-- disagree with the gates.

local root = vim.g.project_dir or vim.fn.getcwd()
local pyproject = root .. "/tooling/config/pyproject.toml"
local selene = root .. "/tooling/config/selene.toml"

local ok_lint, lint = pcall(require, "lint")
if ok_lint then
  if vim.fn.filereadable(pyproject) == 1 then
    -- nvim-lint's built-in ruff linter, with the repo config added.
    lint.linters.ruff.args = {
      "check",
      "--force-exclude",
      "--quiet",
      "--config",
      pyproject,
      "--stdin-filename",
      function()
        return vim.api.nvim_buf_get_name(0)
      end,
      "--no-fix",
      "--output-format",
      "json",
      "-",
    }
  end
  if vim.fn.filereadable(selene) == 1 then
    lint.linters.selene.args = {
      "--display-style",
      "json",
      "--config",
      selene,
      "-",
    }
  end
end

local ok_conform, conform = pcall(require, "conform")
if ok_conform and vim.fn.filereadable(pyproject) == 1 then
  -- Set the overrides directly instead of calling conform.setup() again: a
  -- second setup clears and recreates the Conform augroup, which would drop
  -- the format-on-save autocmd configured by nvim-config.
  for _, name in ipairs({ "ruff_fix", "ruff_format" }) do
    conform.formatters[name] = {
      prepend_args = { "--config", pyproject },
      -- The built-in ruff formatters root themselves at the nearest
      -- pyproject.toml; it now sits one directory down, so keep the repo root
      -- to preserve relative excludes and the file list.
      cwd = root,
    }
  end
end
