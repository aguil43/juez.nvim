-- Los casos de cada código, en un JSON.
local config = require('juez.config')

local M = {}

local function path_for(source)
  local folder = config.options.folder
  if vim.startswith(folder, '/') or vim.startswith(folder, '~') then
    -- Todos juntos: el nombre lleva la ruta para que no choquen dos «a.cpp».
    return vim.fs.joinpath(vim.fs.normalize(folder), vim.fn.sha256(source):sub(1, 12) .. '-' .. vim.fs.basename(source) .. '.json')
  end
  return vim.fs.joinpath(vim.fs.dirname(source), folder, vim.fs.basename(source) .. '.json')
end

M.path_for = path_for

--- Cambia cuando cambia el archivo de casos.
function M.stamp(source)
  local stat = vim.uv.fs_stat(path_for(source))
  return stat and ('%d.%d.%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size) or ''
end

--- Devuelve { cases = { { input, expected } }, time_limit?, compare?, tolerance? }, o nil y el error.
function M.load(source)
  local path = path_for(source)
  local file = io.open(path, 'r')
  if not file then
    return { cases = {} }
  end
  local text = file:read('*a')
  file:close()
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= 'table' or type(data.cases) ~= 'table' then
    return nil, 'No entiendo ' .. path .. '; corrígelo o bórralo'
  end
  local problem = {
    cases = {},
    time_limit = tonumber(data.time_limit),
    compare = vim.list_contains(require('juez.compare').modes, data.compare) and data.compare or nil,
    tolerance = tonumber(data.tolerance),
  }
  for _, case in ipairs(data.cases) do
    if type(case) == 'table' then
      table.insert(problem.cases, { input = tostring(case.input or ''), expected = tostring(case.expected or '') })
    end
  end
  return problem
end

function M.save(source, problem)
  local path = path_for(source)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local cases = {}
  for i, case in ipairs(problem.cases) do
    cases[i] = { input = case.input, expected = case.expected }
  end
  local text = vim.json.encode({
    version = 1,
    time_limit = problem.time_limit,
    compare = problem.compare,
    tolerance = problem.tolerance,
    cases = cases,
  })
  -- Se escribe aparte y se renombra: si algo falla, no se pierden los casos.
  local temporary = path .. '.tmp'
  local file, err = io.open(temporary, 'w')
  if not file then
    return nil, 'No puedo guardar los casos: ' .. err
  end
  local ok = file:write(text, '\n')
  ok = file:close() and ok
  if not ok then
    os.remove(temporary)
    return nil, 'No puedo guardar los casos en ' .. path
  end
  local renamed, why = os.rename(temporary, path)
  if not renamed then
    return nil, 'No puedo guardar los casos: ' .. why
  end
  return true
end

return M
