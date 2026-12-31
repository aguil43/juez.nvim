-- La ventana con los casos y sus veredictos.
local config = require('juez.config')

local M = {}

local ns = vim.api.nvim_create_namespace('juez')
local state = { buffer = nil, window = nil, rows = {}, help = false }

local GROUPS = {
  AC = 'JuezAccepted',
  WA = 'JuezWrong',
  RE = 'JuezError',
  CE = 'JuezError',
  OLE = 'JuezError',
  TLE = 'JuezTime',
  OK = 'JuezNeutral',
}

local HELP = {
  '  r  compilar y probar todos los casos',
  '  R  probar solo este caso',
  '  s  detener',
  '  a  agregar un caso',
  '  p  agregar un caso con la entrada del portapapeles',
  '  e  editar este caso',
  '  d  borrar este caso',
  '  D  comparar lo esperado con la salida',
  '  t  cambiar el límite de tiempo',
  '  Tab, Intro  abrir o cerrar el caso',
  '  q  cerrar el panel',
}

local function define_highlights()
  local links = {
    JuezAccepted = 'DiagnosticOk',
    JuezWrong = 'DiagnosticError',
    JuezError = 'DiagnosticError',
    JuezTime = 'DiagnosticWarn',
    JuezNeutral = 'DiagnosticInfo',
    JuezTitle = 'Title',
    JuezLabel = 'Comment',
  }
  for name, link in pairs(links) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
end

function M.is_open()
  return state.window ~= nil and vim.api.nvim_win_is_valid(state.window) and vim.api.nvim_win_get_buf(state.window) == state.buffer
end

function M.buffer()
  return state.buffer
end

function M.window()
  return M.is_open() and state.window or nil
end

--- Caso bajo el cursor del panel, o nil.
function M.case_at_cursor()
  if not M.is_open() then
    return nil
  end
  return state.rows[vim.api.nvim_win_get_cursor(state.window)[1]]
end

local function add_block(lines, marks, label, text)
  table.insert(lines, '  ' .. label)
  table.insert(marks, { #lines, 0, -1, 'JuezLabel' })
  local content = vim.split((text:gsub('\r', '')), '\n', { plain = true })
  if content[#content] == '' then
    table.remove(content)
  end
  local limit = config.options.panel.max_lines
  for i, line in ipairs(content) do
    if i > limit then
      table.insert(lines, ('    … %d líneas más'):format(#content - limit))
      table.insert(marks, { #lines, 0, -1, 'JuezLabel' })
      break
    end
    -- Una línea enorme hace lento el dibujo.
    if #line > 500 then
      line = vim.fn.strcharpart(line, 0, 200) .. '…'
    end
    -- Un byte NUL no cabe en una línea del búfer.
    table.insert(lines, '    ' .. line:gsub('%z', '^@'))
  end
  if #content == 0 then
    table.insert(lines, '    (nada)')
    table.insert(marks, { #lines, 0, -1, 'JuezLabel' })
  end
end

--- Dibuja la sesión: { source, problem, results, expanded, status, compile }.
function M.render(session)
  if not state.buffer or not vim.api.nvim_buf_is_valid(state.buffer) then
    return
  end
  local lines, marks, rows = {}, {}, {}
  local function add(text, group)
    table.insert(lines, text)
    if group then
      table.insert(marks, { #lines, 0, -1, group })
    end
  end

  if not session then
    add('Abre una solución y usa :Juez', 'JuezLabel')
  else
    local passed, judged = 0, 0
    for i in ipairs(session.problem.cases) do
      local result = session.results[i]
      if result and result.verdict then
        judged = judged + 1
        if result.verdict == 'AC' then
          passed = passed + 1
        end
      end
    end
    add(vim.fs.basename(session.source), 'JuezTitle')
    local limit = session.problem.time_limit or config.options.time_limit
    local summary = ('%d ms'):format(limit)
    if judged > 0 then
      summary = ('%d de %d bien · %s'):format(passed, #session.problem.cases, summary)
    end
    add(summary, 'JuezLabel')
    if session.status then
      add(session.status, 'JuezNeutral')
    end
    if state.help then
      for _, line in ipairs(HELP) do
        add(line, 'JuezLabel')
      end
    else
      add('r probar · a agregar · e editar · ? ayuda', 'JuezLabel')
    end
    add('')

    if session.compile and not session.compile.ok then
      add('CE  No compila', 'JuezError')
      local all = vim.split(vim.trim(session.compile.output), '\n', { plain = true })
      for i, line in ipairs(all) do
        if i > config.options.panel.max_lines then
          add(('  … %d líneas más; todos los errores, con :copen'):format(#all - i + 1), 'JuezLabel')
          break
        end
        add('  ' .. line)
      end
      add('')
    end

    if #session.problem.cases == 0 then
      add('Sin casos. Pulsa «a» para escribir uno.', 'JuezLabel')
    end
    for i, case in ipairs(session.problem.cases) do
      local result = session.results[i] or {}
      local open = session.expanded[i]
      if open == nil then
        open = result.verdict ~= nil and result.verdict ~= 'AC'
      end
      local head = ('%s Caso %d'):format(open and '▾' or '▸', i)
      local first = #lines + 1
      if result.running then
        add(head .. '  …', 'JuezNeutral')
      elseif result.verdict then
        local text = head .. '  ' .. result.verdict
        if result.time then
          text = text .. ('  %d ms'):format(math.floor(result.time + 0.5))
        end
        add(text)
        table.insert(marks, { #lines, #head + 2, #head + 2 + #result.verdict, GROUPS[result.verdict] })
      else
        add(head)
      end
      if open then
        if result.why then
          add('  ' .. result.why, GROUPS[result.verdict])
        end
        add_block(lines, marks, 'Entrada', case.input)
        add_block(lines, marks, 'Esperada', case.expected)
        if result.verdict then
          add_block(lines, marks, 'Salida', result.stdout or '')
          if (result.stderr or '') ~= '' then
            add_block(lines, marks, 'Errores (stderr)', result.stderr)
          end
        end
      end
      for row = first, #lines do
        rows[row] = i
      end
    end
  end

  state.rows = rows
  -- El texto de un programa puede traer un salto dentro de lo que aquí es una línea.
  for i, line in ipairs(lines) do
    lines[i] = line:gsub('\n', ' ')
  end
  vim.bo[state.buffer].modifiable = true
  vim.api.nvim_buf_set_lines(state.buffer, 0, -1, false, lines)
  vim.bo[state.buffer].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.buffer, ns, 0, -1)
  for _, mark in ipairs(marks) do
    local row, from, to, group = unpack(mark)
    vim.api.nvim_buf_set_extmark(state.buffer, ns, row - 1, from, {
      end_col = to == -1 and #lines[row] or to,
      hl_group = group,
    })
  end
end

function M.toggle_help()
  state.help = not state.help
end

--- Abre la ventana sin quitar el cursor de donde está.
function M.open(actions)
  if M.is_open() then
    return
  end
  define_highlights()
  if not state.buffer or not vim.api.nvim_buf_is_valid(state.buffer) then
    state.buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(state.buffer, 'juez://panel')
    vim.bo[state.buffer].bufhidden = 'hide'
    vim.bo[state.buffer].filetype = 'juez'
    vim.bo[state.buffer].modifiable = false
    for key, action in pairs(actions) do
      vim.keymap.set('n', key, action[1], { buffer = state.buffer, nowait = true, desc = 'Juez: ' .. action[2] })
    end
  end
  -- En una pantalla estrecha, como la tablet en vertical, va abajo.
  local options = config.options.panel
  local side = vim.o.columns >= options.width + 72
  state.window = vim.api.nvim_open_win(state.buffer, false, side and { split = 'right', win = -1, width = options.width }
    or { split = 'below', win = -1, height = math.min(options.height, math.floor(vim.o.lines / 2)) })
  local window = vim.wo[state.window]
  window.number = false
  window.relativenumber = false
  window.signcolumn = 'no'
  window.foldcolumn = '0'
  window.list = false
  window.spell = false
  window.wrap = true
  window.winfixwidth = side
  window.winfixheight = not side
end

function M.close()
  if not M.is_open() then
    return
  end
  if #vim.api.nvim_list_wins() == 1 then
    vim.cmd('enew')
  else
    vim.api.nvim_win_close(state.window, true)
  end
  state.window = nil
end

return M
