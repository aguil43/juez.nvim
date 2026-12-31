local config = require('juez.config')
local compare = require('juez.compare')
local editor = require('juez.editor')
local panel = require('juez.panel')
local runner = require('juez.runner')
local store = require('juez.store')

local M = {}

-- Por archivo: { source, problem, results, expanded, status, compile }.
local sessions = {}
local current -- la sesión del panel
local stop -- detiene lo que se está ejecutando
local run_id = 0

local function warn(message)
  vim.notify('Juez: ' .. message, vim.log.levels.WARN)
end

local function filetype_of(source)
  local buffer = vim.fn.bufnr('^' .. vim.fn.fnameescape(source) .. '$')
  local filetype = buffer ~= -1 and vim.bo[buffer].filetype or ''
  return filetype ~= '' and filetype or vim.filetype.match({ filename = source }) or ''
end

--- El código del búfer actual, si se sabe ejecutar.
local function source_of(buffer)
  if vim.bo[buffer].buftype ~= '' or not config.options.languages[vim.bo[buffer].filetype] then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(buffer)
  -- Con la ruta real, abrirlo por un enlace no separa sus casos.
  return name ~= '' and (vim.uv.fs_realpath(name) or vim.fs.normalize(name)) or nil
end

local function session_for(source)
  local stamp = store.stamp(source)
  -- Si los casos cambiaron por fuera, por ejemplo con git, se leen otra vez.
  if not sessions[source] or sessions[source].stamp ~= stamp then
    local problem, err = store.load(source)
    if not problem then
      return nil, err
    end
    sessions[source] = { source = source, problem = problem, results = {}, expanded = {}, stamp = stamp }
  end
  return sessions[source]
end

--- La sesión sobre la que actúa una orden: la del código que se edita o, desde el panel, la suya.
local function active()
  local source = source_of(vim.api.nvim_get_current_buf())
  if source then
    local session, err = session_for(source)
    if not session then
      warn(err)
      return nil
    end
    current = session
  end
  if not current then
    warn('abre y guarda antes una solución (' .. table.concat(vim.fn.sort(vim.tbl_keys(config.options.languages)), ', ') .. ')')
  end
  return current
end

local function redraw(session)
  if session == current then
    panel.render(session)
  end
end

local function save(session)
  local ok, err = store.save(session.source, session.problem)
  if not ok then
    warn(err)
  end
  session.stamp = store.stamp(session.source)
  return ok
end

local function pick_case(session, number)
  local index = tonumber(number) or (vim.api.nvim_get_current_buf() == panel.buffer() and panel.case_at_cursor())
  if not index and #session.problem.cases == 1 then
    index = 1
  end
  if not index or not session.problem.cases[index] then
    warn(index and ('no existe el caso ' .. index) or 'indica el caso, o pon el cursor sobre él en el panel')
    return nil
  end
  return index
end

local actions

local function open_panel()
  panel.open(actions)
  panel.render(current)
end

local function to_quickfix(session, output)
  vim.fn.setqflist({}, ' ', {
    title = 'Juez: ' .. vim.fs.basename(session.source),
    lines = vim.split(output, '\n'),
    efm = '%f:%l:%c: %trror: %m,%f:%l:%c: fatal %trror: %m,%f:%l:%c: %tarning: %m,%-G%.%#',
  })
end

function M.stop()
  if stop then
    stop()
  end
end

--- Compila y prueba todos los casos, o uno. on_done(session) es opcional.
function M.run(number, on_done)
  local session = active()
  if not session then
    return
  end
  local only
  if number then
    only = pick_case(session, number)
    if not only then
      return
    end
  end
  local buffer = vim.fn.bufnr('^' .. vim.fn.fnameescape(session.source) .. '$')
  if buffer ~= -1 and vim.bo[buffer].modified then
    local ok, err = pcall(vim.api.nvim_buf_call, buffer, function()
      vim.cmd('silent update')
    end)
    if not ok then
      warn('no puedo guardar el código: ' .. err)
      return
    end
  end
  local commands, err = runner.commands_for(session.source, filetype_of(session.source))
  if not commands then
    warn(err)
    return
  end
  M.stop()
  run_id = run_id + 1
  local id = run_id
  open_panel()

  local kill
  local function finish(status)
    if id == run_id then
      stop = nil
    end
    session.status = status
    for i, result in pairs(session.results) do
      if result.running then
        session.results[i] = nil
      end
    end
    redraw(session)
    if on_done then
      on_done(session)
    end
  end
  local stopped = false
  stop = function()
    if stopped then
      return
    end
    stopped = true
    if kill then
      kill()
    end
    finish('Detenido')
  end

  local pending = {}
  if only then
    pending = { only }
    session.results[only] = { running = true }
  else
    session.results = {}
    for i in ipairs(session.problem.cases) do
      pending[i] = i
      session.results[i] = { running = true }
    end
  end
  session.status = commands.compile and 'Compilando…' or 'Probando…'
  session.compile = nil
  redraw(session)

  local limit = session.problem.time_limit or config.options.time_limit
  local position = 0
  local function next_case()
    position = position + 1
    local index = pending[position]
    if not index then
      finish(nil)
      return
    end
    -- Copia: si se edita mientras corre, el veredicto es del caso que se ejecutó.
    local case = vim.deepcopy(session.problem.cases[index])
    kill = runner.execute(commands.run, {
      cwd = commands.cwd,
      stdin = case.input,
      timeout = limit,
      output_limit = config.options.output_limit,
    }, function(result)
      if stopped then
        return
      end
      local verdict, why = runner.judge(case, result, session.problem)
      session.results[index] = {
        verdict = verdict,
        why = why,
        time = result.time,
        stdout = result.stdout,
        stderr = result.stderr,
      }
      redraw(session)
      next_case()
    end)
  end

  kill = runner.compile(session.source, commands, function(result)
    if stopped then
      return
    end
    session.compile = result
    if commands.compile then
      to_quickfix(session, result.output)
    end
    if not result.ok then
      finish(nil)
      return
    end
    if #pending > 0 then
      session.status = 'Probando…'
      redraw(session)
    end
    next_case()
  end)
end

local function edit_case(session, index, case, focus)
  local title = ('caso %d de %s'):format(index or #session.problem.cases + 1, vim.fs.basename(session.source))
  local target = index and session.problem.cases[index]
  return editor.open({
    title = title,
    case = case,
    focus = focus,
    save = function(new)
      if not target then
        if new.input == '' and new.expected == '' then
          return true -- no se guarda un caso vacío
        end
        target = {}
        table.insert(session.problem.cases, target)
      elseif not vim.list_contains(session.problem.cases, target) then
        warn('ese caso ya se borró')
        return true
      end
      target.input, target.expected = new.input, new.expected
      for i, item in ipairs(session.problem.cases) do
        if item == target then
          session.results[i] = nil -- el veredicto era del caso anterior
          session.expanded[i] = nil
        end
      end
      local ok = save(session)
      redraw(session)
      return ok
    end,
  })
end

function M.add()
  local session = active()
  if session then
    open_panel()
    return edit_case(session, nil, { input = '', expected = '' })
  end
end

function M.paste()
  local session = active()
  if not session then
    return
  end
  local ok, text = pcall(vim.fn.getreg, '+')
  if not ok or text == '' then
    text = vim.fn.getreg('"')
  end
  if text == '' then
    warn('el portapapeles está vacío')
    return
  end
  open_panel()
  local opened = edit_case(session, nil, { input = text, expected = '' }, 'expected')
  vim.bo[opened.buffers.input].modified = true
  return opened
end

function M.edit(number)
  local session = active()
  local index = session and pick_case(session, number)
  if index then
    return edit_case(session, index, session.problem.cases[index])
  end
end

function M.delete(number)
  local session = active()
  local index = session and pick_case(session, number)
  if not index then
    return
  end
  if vim.fn.confirm(('¿Borrar el caso %d?'):format(index), '&Sí\n&No', 2) ~= 1 then
    return
  end
  M.stop() -- los números de los casos cambian
  table.remove(session.problem.cases, index)
  local results, expanded = {}, {}
  for i = 1, #session.problem.cases do
    local old = i >= index and i + 1 or i
    results[i], expanded[i] = session.results[old], session.expanded[old]
  end
  session.results, session.expanded = results, expanded
  save(session)
  redraw(session)
end

function M.limit(value)
  local session = active()
  if not session then
    return
  end
  local function set(text)
    if text == nil then
      return
    end
    local ms = tonumber(text)
    if not ms or ms < 1 or ms > 600000 then
      warn('el límite va en milisegundos, de 1 a 600000')
      return
    end
    session.problem.time_limit = math.floor(ms)
    save(session)
    redraw(session)
  end
  if value then
    set(value)
  else
    vim.ui.input({
      prompt = 'Límite de tiempo en ms: ',
      default = tostring(session.problem.time_limit or config.options.time_limit),
    }, set)
  end
end

function M.compare(mode, tolerance)
  local session = active()
  if not session then
    return
  end
  if not vim.list_contains(compare.modes, mode) or (tolerance and (mode ~= 'tokens' or not tonumber(tolerance))) then
    warn('usa :Juez compare lines, exact o tokens [tolerancia]')
    return
  end
  session.problem.compare = mode
  session.problem.tolerance = tonumber(tolerance)
  save(session)
end

function M.diff(number)
  local session = active()
  local index = session and pick_case(session, number)
  if not index then
    return
  end
  local result = session.results[index]
  if not result or not result.stdout then
    warn('prueba antes el caso ' .. index)
    return
  end
  vim.cmd('tabnew')
  local first = vim.api.nvim_get_current_win()
  local second = vim.api.nvim_open_win(0, false, { split = 'right', win = first })
  for window, part in pairs({ [first] = { 'Esperada', session.problem.cases[index].expected }, [second] = { 'Salida', result.stdout } }) do
    local buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer].bufhidden = 'wipe'
    vim.api.nvim_win_set_buf(window, buffer)
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, vim.split((part[2]:gsub('\n$', '')), '\n', { plain = true }))
    vim.bo[buffer].modifiable = false
    vim.wo[window].winbar = ('%s · caso %d · q: cerrar'):format(part[1], index)
    vim.keymap.set('n', 'q', '<Cmd>tabclose<CR>', { buffer = buffer, nowait = true, desc = 'Juez: cerrar' })
    vim.api.nvim_win_call(window, vim.cmd.diffthis)
  end
end

function M.open()
  if active() then
    open_panel()
  end
end

function M.close()
  panel.close()
end

function M.toggle()
  if panel.is_open() then
    panel.close()
  else
    M.open()
  end
end

local function toggle_case()
  local index = current and panel.case_at_cursor()
  if not index then
    return
  end
  local result = current.results[index]
  local open = current.expanded[index]
  if open == nil then
    open = result ~= nil and result.verdict ~= nil and result.verdict ~= 'AC'
  end
  current.expanded[index] = not open
  panel.render(current)
end

actions = {
  r = { function() M.run() end, 'probar todos' },
  R = {
    function()
      local index = current and pick_case(current)
      if index then
        M.run(index)
      end
    end,
    'probar este caso',
  },
  s = { function() M.stop() end, 'detener' },
  a = { function() M.add() end, 'agregar un caso' },
  p = { function() M.paste() end, 'agregar desde el portapapeles' },
  e = { function() M.edit() end, 'editar el caso' },
  d = { function() M.delete() end, 'borrar el caso' },
  D = { function() M.diff() end, 'comparar las salidas' },
  t = { function() M.limit() end, 'límite de tiempo' },
  q = { function() M.close() end, 'cerrar el panel' },
  ['<Tab>'] = { toggle_case, 'abrir o cerrar el caso' },
  ['<CR>'] = { toggle_case, 'abrir o cerrar el caso' },
  ['?'] = {
    function()
      panel.toggle_help()
      panel.render(current)
    end,
    'ayuda',
  },
}

local commands = {
  add = M.add,
  close = M.close,
  compare = M.compare,
  delete = M.delete,
  diff = M.diff,
  edit = M.edit,
  limit = M.limit,
  open = M.open,
  paste = M.paste,
  run = function(number) M.run(number) end,
  stop = M.stop,
  toggle = M.toggle,
}

function M.command(args)
  local name = args[1] or 'toggle'
  if not commands[name] then
    warn('no existe «' .. name .. '»; hay ' .. table.concat(vim.fn.sort(vim.tbl_keys(commands)), ', '))
    return
  end
  commands[name](unpack(args, 2))
end

function M.complete(lead, line)
  local options = vim.fn.sort(vim.tbl_keys(commands))
  if line:match('^%S*Juez!?%s+compare%s') then
    options = compare.modes
  elseif line:match('^%S*Juez!?%s+%S+%s') then
    options = {}
  end
  return vim.tbl_filter(function(option)
    return vim.startswith(option, lead)
  end, options)
end

--- La sesión del código actual, para quien quiera mostrarla en otro sitio.
function M.session()
  return current
end

function M.setup(options)
  config.setup(options)
end

local group = vim.api.nvim_create_augroup('juez', {})
-- El panel sigue al código que se edita.
vim.api.nvim_create_autocmd('BufEnter', {
  group = group,
  callback = function(event)
    if not panel.is_open() then
      return
    end
    local source = source_of(event.buf)
    if source and (not current or current.source ~= source) then
      local session = session_for(source)
      if session then
        current = session
        panel.render(session)
      end
    end
  end,
})
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  callback = function()
    M.stop() -- que no quede un programa en un bucle infinito
  end,
})

return M
