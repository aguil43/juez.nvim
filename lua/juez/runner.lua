-- Compila y ejecuta, sin bloquear Neovim.
local config = require('juez.config')
local compare = require('juez.compare')

local M = {}

local LINKER = '/system/bin/linker64'
local ERROR_LIMIT = 64 * 1024
local CORE_TIMEOUT = 5000

-- Último código compilado bien de cada archivo, para no repetirlo.
local compiled = {}

function M.is_android()
  return vim.fn.has('android') == 1 or vim.uv.fs_stat(LINKER) ~= nil
end

local function dumping_core(pid)
  local file = io.open('/proc/' .. pid .. '/status', 'r')
  if not file then
    return false
  end
  local text = file:read('*a')
  file:close()
  return text ~= nil and text:find('CoreDumping:%s*1') ~= nil
end

local function expand(command, values)
  return vim.tbl_map(function(word)
    return (word:gsub('%$(%l+)', values))
  end, command)
end

--- Ejecuta una orden y llama a done(result) en el bucle principal.
--- result: { code, signal, time (ms), stdout, stderr, timed_out, overflow }, o { failed = mensaje }.
function M.execute(command, options, done)
  local out, err = {}, {}
  local out_size, err_size = 0, 0
  local timed_out, overflow = false, false
  local process
  local timer = assert(vim.uv.new_timer())

  local function kill()
    if process then
      -- Al grupo entero: también lo que haya lanzado, como cc1plus.
      vim.uv.kill(-process.pid, 'sigkill')
    end
  end

  local start = vim.uv.hrtime()
  local ok, value = pcall(vim.system, command, {
    cwd = options.cwd,
    env = options.env,
    detach = true, -- con su propio grupo de procesos
    stdin = options.stdin or '',
    stdout = function(_, data)
      if data and not overflow then
        out_size = out_size + #data
        table.insert(out, data)
        if out_size > options.output_limit then
          overflow = true
          kill()
        end
      end
    end,
    stderr = function(_, data)
      if data and err_size < ERROR_LIMIT then
        err_size = err_size + #data
        table.insert(err, data)
      end
    end,
  }, function(exit)
    local time = (vim.uv.hrtime() - start) / 1e6
    timer:stop()
    if timed_out then
      time = math.max(time, options.timeout) -- el reloj del bucle puede ir un poco adelantado
    end
    timer:close()
    vim.schedule(function()
      done({
        code = exit.code,
        signal = exit.signal,
        time = time,
        stdout = table.concat(out),
        stderr = table.concat(err),
        timed_out = timed_out,
        overflow = overflow,
      })
    end)
  end)
  if not ok then
    timer:close()
    vim.schedule(function()
      done({ failed = tostring(value) })
    end)
    return function() end
  end
  process = value
  timer:start(options.timeout, 0, function()
    if dumping_core(process.pid) then
      -- Ya se rompió; Linux está guardando el volcado, y puede tardar más que el límite.
      timer:start(CORE_TIMEOUT, 0, kill)
      return
    end
    timed_out = true
    kill()
  end)
  return kill
end

local function missing(program)
  local message = 'No encuentro «' .. program .. '».'
  if M.is_android() then
    local package = ({ ['g++'] = 'gcc', gcc = 'gcc', python3 = 'python' })[program]
    if package then
      message = message .. ' Instálalo con: aurx install ' .. package
    end
  end
  return message
end

--- Órdenes para un código: { compile?, run, cwd, program }, o nil y el error.
function M.commands_for(source, filetype)
  local language = config.options.languages[filetype]
  if not language or not language.run then
    return nil, 'No sé ejecutar archivos de tipo «' .. filetype .. '»'
  end
  local folder = vim.fs.joinpath(vim.fn.stdpath('cache'), 'juez', vim.fn.sha256(source):sub(1, 12))
  local program = vim.fs.joinpath(folder, vim.fn.fnamemodify(source, ':t:r'))
  local values = { source = source, program = program, dir = vim.fs.dirname(source) }
  local run = expand(language.run, values)
  if run[1] == program and M.is_android() then
    -- Android no deja ejecutar programas de la carpeta personal, pero sí abrirlos con su cargador.
    table.insert(run, 1, LINKER)
  end
  local result = { cwd = values.dir, program = program }
  local first = run[1]
  if first ~= program and first ~= LINKER and vim.fn.executable(first) ~= 1 then
    return nil, missing(first)
  end
  if config.options.stack_mb then
    local limit = ('ulimit -s %d 2>/dev/null; exec "$@"'):format(config.options.stack_mb * 1024)
    run = vim.list_extend({ 'sh', '-c', limit, 'sh' }, run)
  end
  result.run = run
  if language.compile then
    result.compile = expand(language.compile, values)
    if vim.fn.executable(result.compile[1]) ~= 1 then
      return nil, missing(result.compile[1])
    end
    vim.fn.mkdir(folder, 'p')
  end
  return result
end

--- Compila si hace falta. done({ ok, output, cached })
function M.compile(source, commands, done)
  if not commands.compile then
    vim.schedule(function()
      done({ ok = true, output = '', cached = true })
    end)
    return function() end
  end
  local file = io.open(source, 'rb')
  local text = file and file:read('*a') or ''
  if file then
    file:close()
  end
  local key = vim.fn.sha256(table.concat(commands.compile, '\0') .. '\0' .. text)
  -- Con cabeceras propias, el código puede ser igual y el programa no.
  local own_headers = text:find('#%s*include%s*"') ~= nil
  local before = compiled[source]
  if before and before.key == key and not own_headers and vim.uv.fs_stat(commands.program) then
    vim.schedule(function()
      done({ ok = true, output = before.output, cached = true })
    end)
    return function() end
  end
  compiled[source] = nil
  return M.execute(commands.compile, {
    cwd = commands.cwd,
    env = { LC_ALL = 'C.UTF-8', LANGUAGE = 'C' },
    timeout = config.options.compile_timeout,
    output_limit = config.options.output_limit,
  }, function(result)
    local output = result.failed or (result.stderr .. result.stdout)
    if result.timed_out then
      output = 'El compilador tardó demasiado.\n' .. output
    end
    local ok = result.code == 0 and not result.timed_out
    if ok then
      compiled[source] = { key = key, output = output }
    end
    done({ ok = ok, output = output, time = result.time })
  end)
end

local SIGNALS = {
  [4] = 'instrucción no válida',
  [6] = 'abort: assert o excepción sin capturar',
  [7] = 'acceso a memoria no válido',
  [8] = 'operación aritmética, como dividir entre 0',
  [9] = 'el sistema lo detuvo, quizá por memoria',
  [11] = 'segmentation fault: índice fuera de rango, puntero nulo o recursión infinita',
}

--- Decide el veredicto de un caso: AC, WA, TLE, RE, OLE u OK (sin salida esperada).
function M.judge(case, result, problem)
  if result.failed then
    return 'RE', result.failed
  end
  if result.timed_out then
    return 'TLE'
  end
  if result.overflow then
    return 'OLE', 'Escribió demasiado y se detuvo'
  end
  if result.signal ~= 0 then
    return 'RE', ('Señal %d: %s'):format(result.signal, SIGNALS[result.signal] or 'el sistema lo detuvo')
  end
  if result.code ~= 0 then
    return 'RE', ('Terminó con el código %d'):format(result.code)
  end
  if vim.trim(case.expected) == '' then
    return 'OK', 'Sin salida esperada'
  end
  local ok, why = compare.check(case.expected, result.stdout, problem.compare or config.options.compare, problem.tolerance)
  return ok and 'AC' or 'WA', why
end

return M
