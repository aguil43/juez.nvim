-- Una pestaña con dos ventanas para escribir o pegar la entrada y la salida esperada de un caso.
local M = {}

local count = 0

local function text_of(buffer)
  local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
  local text = table.concat(lines, '\n'):gsub('\r', '')
  if text == '' then
    return ''
  end
  return text .. '\n'
end

local function fill(buffer, text)
  local lines = vim.split((text:gsub('\n$', '')), '\n', { plain = true })
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
  vim.bo[buffer].modified = false
end

--- options: title, case { input, expected }, focus ('input' o 'expected') y save(case), que devuelve si se guardó.
function M.open(options)
  count = count + 1
  local origin = vim.api.nvim_get_current_tabpage()
  local buffers, windows = {}, {}
  vim.cmd('tabnew')
  local tab = vim.api.nvim_get_current_tabpage()
  local empty = vim.api.nvim_get_current_buf()
  vim.bo[empty].bufhidden = 'wipe'

  local function save()
    local ok = options.save({ input = text_of(buffers.input), expected = text_of(buffers.expected) })
    if ok then
      for _, buffer in pairs(buffers) do
        vim.bo[buffer].modified = false
      end
    end
    return ok
  end

  local function close()
    -- Borrar los búferes cierra sus ventanas y, con ellas, la pestaña.
    if vim.api.nvim_tabpage_is_valid(origin) and #vim.api.nvim_list_tabpages() > 1 then
      vim.api.nvim_set_current_tabpage(origin)
    end
    for _, buffer in pairs(buffers) do
      if vim.api.nvim_buf_is_valid(buffer) then
        vim.api.nvim_buf_delete(buffer, { force = true })
      end
    end
  end

  for i, part in ipairs({ { 'input', 'Entrada' }, { 'expected', 'Salida esperada' } }) do
    local key, label = part[1], part[2]
    local buffer = vim.api.nvim_create_buf(false, false)
    buffers[key] = buffer
    vim.api.nvim_buf_set_name(buffer, ('juez://%d/%s'):format(count, label))
    vim.bo[buffer].buftype = 'acwrite'
    vim.bo[buffer].bufhidden = 'hide'
    vim.bo[buffer].swapfile = false
    -- Los datos se guardan tal cual: sin sangrar ni cortar líneas.
    vim.bo[buffer].expandtab = false
    vim.bo[buffer].autoindent = false
    vim.bo[buffer].textwidth = 0
    fill(buffer, options.case[key])
    if i == 1 then
      vim.api.nvim_win_set_buf(0, buffer)
      windows[key] = vim.api.nvim_get_current_win()
    else
      windows[key] = vim.api.nvim_open_win(buffer, false, { split = 'below', win = windows.input })
    end
    vim.wo[windows[key]].winbar = ('%s · Tab: la otra · q: guardar · Q: descartar%%<  (%s)'):format(label, (options.title:gsub('%%', '%%%%')))
    vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = buffer, callback = save })
    -- «:q» o «:wq» en una de las dos cierra el caso; Neovim ya avisa si queda algo sin guardar en ella.
    vim.api.nvim_create_autocmd('WinClosed', {
      buffer = buffer,
      once = true,
      callback = function()
        vim.schedule(function()
          for _, other in pairs(buffers) do
            if vim.api.nvim_buf_is_valid(other) and vim.bo[other].modified then
              return
            end
          end
          close()
        end)
      end,
    })
  end

  local other = { [buffers.input] = windows.expected, [buffers.expected] = windows.input }
  for _, buffer in pairs(buffers) do
    local function map(key, action, desc)
      vim.keymap.set('n', key, action, { buffer = buffer, nowait = true, desc = 'Juez: ' .. desc })
    end
    map('<Tab>', function()
      if vim.api.nvim_win_is_valid(other[buffer]) then
        vim.api.nvim_set_current_win(other[buffer])
      end
    end, 'ir a la otra ventana')
    map('q', function()
      if save() then
        close()
      end
    end, 'guardar y cerrar')
    map('Q', close, 'cerrar sin guardar')
  end
  if vim.api.nvim_buf_is_valid(empty) and vim.api.nvim_buf_get_name(empty) == '' and #vim.fn.win_findbuf(empty) == 0 then
    vim.api.nvim_buf_delete(empty, { force = true })
  end
  vim.api.nvim_set_current_win(windows[options.focus or 'input'])
  return { tab = tab, buffers = buffers, windows = windows, save = save, close = close }
end

return M
