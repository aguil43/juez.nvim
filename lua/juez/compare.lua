local M = {}

M.modes = { 'lines', 'tokens', 'exact' }

local function clean_lines(text)
  local lines = vim.split((text:gsub('\r\n', '\n')), '\n', { plain = true })
  for i, line in ipairs(lines) do
    lines[i] = line:gsub('%s+$', '')
  end
  while #lines > 0 and lines[#lines] == '' do
    lines[#lines] = nil
  end
  return lines
end

local function same_token(expected, actual, tolerance)
  if expected == actual then
    return true
  end
  if not tolerance then
    return false
  end
  local a, b = tonumber(expected), tonumber(actual)
  -- Error absoluto o relativo, como en los jueces. «nan» nunca es igual a nada.
  return a ~= nil and b ~= nil and math.abs(a - b) <= tolerance * math.max(1, math.abs(a))
end

local function quote(text)
  if text == nil then
    return 'nada'
  end
  if vim.fn.strchars(text) > 60 then
    text = vim.fn.strcharpart(text, 0, 60) .. '…'
  end
  return '«' .. text .. '»'
end

local function first_difference(kind, expected, actual, same)
  for i = 1, math.max(#expected, #actual) do
    local a, b = expected[i], actual[i]
    if a == nil or b == nil or not same(a, b) then
      return false, ('%s %d: esperaba %s y salió %s'):format(kind, i, quote(a), quote(b))
    end
  end
  return true
end

--- Compara la salida. Devuelve si es correcta y, si no, dónde está la primera diferencia.
function M.check(expected, actual, mode, tolerance)
  if mode == 'exact' then
    if expected == actual then
      return true
    end
    local ok, why = first_difference('Línea', vim.split(expected, '\n'), vim.split(actual, '\n'), rawequal)
    return ok, why
  end
  if mode == 'tokens' then
    return first_difference('Palabra', vim.split(vim.trim(expected), '%s+'), vim.split(vim.trim(actual), '%s+'), function(a, b)
      return same_token(a, b, tolerance)
    end)
  end
  return first_difference('Línea', clean_lines(expected), clean_lines(actual), rawequal)
end

return M
