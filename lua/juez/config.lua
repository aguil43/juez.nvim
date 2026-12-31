local M = {}

-- $source: el código; $program: el ejecutable, en la caché de Neovim; $dir: la carpeta del código.
M.defaults = {
  time_limit = 2000, -- ms por caso, si el problema no tiene otro
  compile_timeout = 120000, -- ms
  output_limit = 16 * 1024 * 1024, -- bytes; al pasarlos se detiene el programa
  stack_mb = 256, -- pila del programa, para recursiones profundas; false: la del sistema
  compare = 'lines', -- 'lines', 'tokens' o 'exact'
  folder = '.juez', -- junto al código; una ruta absoluta los guarda todos en ella
  panel = { width = 48, height = 15, max_lines = 20 },
  languages = {
    cpp = {
      compile = { 'g++', '-std=gnu++20', '-O2', '-Wall', '-Wextra', '-o', '$program', '$source' },
      run = { '$program' },
    },
    c = {
      compile = { 'gcc', '-std=gnu17', '-O2', '-Wall', '-Wextra', '-o', '$program', '$source', '-lm' },
      run = { '$program' },
    },
    python = { run = { 'python3', '$source' } },
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(options)
  options = options or {}
  M.options = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), options)
  -- Las órdenes son listas: se sustituyen enteras.
  for name, language in pairs(options.languages or {}) do
    for _, key in ipairs({ 'compile', 'run' }) do
      if language[key] ~= nil then
        M.options.languages[name][key] = language[key]
      end
    end
  end
end

return M
