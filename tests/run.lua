-- nvim --clean --headless -l tests/run.lua
local root = vim.fs.dirname(vim.fs.dirname(vim.uv.fs_realpath(arg[0])))
vim.opt.runtimepath:prepend(root)
vim.cmd('filetype on')
vim.cmd('runtime plugin/juez.lua')
vim.o.columns, vim.o.lines = 160, 45
vim.o.swapfile = false

local dir = vim.fn.tempname() .. ' con espacios'
vim.fn.mkdir(dir, 'p')
dir = vim.uv.fs_realpath(dir)
vim.env.XDG_CACHE_HOME = dir .. '/cache'

local juez = require('juez')
local compare = require('juez.compare')
local panel = require('juez.panel')
local runner = require('juez.runner')
local store = require('juez.store')

local notices = {}
vim.notify = function(message)
  table.insert(notices, message)
end

local failures, total = 0, 0
local function check(name, ok, detail)
  total = total + 1
  if not ok then
    failures = failures + 1
    io.write('MAL   ', name, detail ~= nil and ('\n      ' .. vim.inspect(detail)) or '', '\n')
  end
end
local function equal(name, expected, actual)
  check(name, vim.deep_equal(expected, actual), { expected = expected, actual = actual })
end
local function group(name, body)
  local before = failures
  local ok, err = xpcall(body, debug.traceback)
  check(name, ok, err)
  io.write(failures == before and 'bien  ' or 'MAL   ', name, '\n')
  vim.cmd('silent! tabonly | silent! only')
end

local function write(name, text)
  local path = dir .. '/' .. name
  vim.fn.writefile(vim.split(text, '\n'), path)
  return path
end
local function open(name, text)
  vim.cmd.edit(vim.fn.fnameescape(write(name, text)))
end
local function set_cases(name, cases, extra)
  local problem = vim.tbl_extend('force', { cases = {} }, extra or {})
  for i, case in ipairs(cases) do
    problem.cases[i] = { input = case[1], expected = case[2] }
  end
  assert(store.save(dir .. '/' .. name, problem))
end
local function run(number)
  local session
  juez.run(number, function(done)
    session = done
  end)
  assert(vim.wait(60000, function()
    return session ~= nil
  end, 5), 'no terminó')
  return session
end
local function verdicts(session)
  local list = {}
  for i in ipairs(session.problem.cases) do
    list[i] = session.results[i] and session.results[i].verdict or '-'
  end
  return table.concat(list, ' ')
end
local function panel_text()
  return table.concat(vim.api.nvim_buf_get_lines(panel.buffer(), 0, -1, false), '\n')
end
local function keys(text)
  vim.api.nvim_feedkeys(vim.keycode(text), 'xt', false)
end

group('comparación', function()
  local function same(a, b, ...)
    return (compare.check(a, b, ...))
  end
  check('espacios al final', same('1 2\n3\n', '1 2  \r\n3\n\n', 'lines'))
  check('espacios en medio', not same('1 2', '1  2', 'lines'))
  check('línea de más', not same('1', '1\n2', 'lines'))
  check('línea en blanco en medio', not same('1\n2', '1\n\n2', 'lines'))
  check('palabras', same('1 2\n3', '1\n2   3\n', 'tokens'))
  check('exacta', not same('1\n', '1', 'exact') and same('1\n', '1\n', 'exact'))
  check('exacta con CR', not same('1\n', '1\r\n', 'exact'))
  check('sin tolerancia', not same('0.5', '0.50', 'tokens'))
  check('tolerancia', same('0.3333333', '0.33333334', 'tokens', 1e-6) and not same('0.33', '0.34', 'tokens', 1e-6))
  check('tolerancia relativa', same('1000000000', '1000000001', 'tokens', 1e-6))
  check('nan', not same('1', 'nan', 'tokens', 1e-6))
  check('palabras con tolerancia', not same('YES', 'NO', 'tokens', 1e-6))
  local _, why = compare.check('a\nb', 'a\nc', 'lines')
  equal('dónde difiere', 'Línea 2: esperaba «b» y salió «c»', why)
  _, why = compare.check('a\nb', 'a', 'lines')
  equal('qué falta', 'Línea 2: esperaba «b» y salió nada', why)
end)

group('casos en disco', function()
  local source = dir .. '/x.cpp'
  equal('sin archivo', { cases = {} }, store.load(source))
  local problem = { time_limit = 500, compare = 'tokens', tolerance = 1e-6, cases = { { input = 'ñ "1"\n', expected = '' } } }
  assert(store.save(source, problem))
  equal('ida y vuelta', problem, store.load(source))
  equal('ruta', dir .. '/.juez/x.cpp.json', store.path_for(source))
  assert(store.save(source, { cases = {} }))
  equal('vacío', { cases = {} }, store.load(source))
  vim.fn.writefile({ '{roto' }, store.path_for(source))
  local none, err = store.load(source)
  check('archivo roto', none == nil and err:find('corrígelo'), err)
  juez.setup({ folder = dir .. '/todos' })
  check('carpeta común', store.path_for('/a/x.cpp') ~= store.path_for('/b/x.cpp'))
  juez.setup()
end)

group('C++: veredictos', function()
  open('v.cpp', [[
#include <bits/stdc++.h>
using namespace std;
int hondo(int n) { volatile char x[256]; x[0] = n; return n ? hondo(n - 1) + x[0] * 0 + 1 : 0; }
int main() {
  string s; cin >> s;
  if (s == "suma") { int a, b; cin >> a >> b; cout << a + b << "\n"; }
  if (s == "bucle") for (volatile int i = 0;; i = i + 1);
  if (s == "nulo") { volatile int *p = nullptr; *p = 1; }
  if (s == "codigo") return 3;
  if (s == "lanza") throw runtime_error("ay");
  if (s == "mucho") for (;;) puts("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
  if (s == "hondo") cout << hondo(400000) << endl;
  if (s == "error") { cerr << "depurando" << endl; cout << 1; }
}]])
  set_cases('v.cpp', {
    { 'suma 1 2\n', '3\n' },
    { 'suma 1 2\n', '4\n' },
    { 'bucle', '1' },
    { 'nulo', '1' },
    { 'codigo', '1' },
    { 'lanza', '1' },
    { 'mucho', '1' },
    { 'hondo', '400000' },
    { 'error', '1' },
    { 'suma 5 5', '' },
  }, { time_limit = 1000 })
  local session = run()
  equal('veredictos', 'AC WA TLE RE RE RE OLE AC AC OK', verdicts(session))
  check('el tiempo del TLE', session.results[3].time >= 1000 and session.results[3].time < 1500, session.results[3].time)
  check('señal', session.results[4].why:find('Señal 11'), session.results[4].why)
  check('código', session.results[5].why:find('código 3'))
  check('stderr', session.results[9].stderr == 'depurando\n')
  local text = panel_text()
  check('panel', text:find('3 de 10 bien · 1000 ms', 1, true) and text:find('▸ Caso 1  AC', 1, true)
    and text:find('▾ Caso 2  WA', 1, true) and text:find('esperaba «4» y salió «3»', 1, true), text)

  equal('uno solo', 'WA', run(2).results[2].verdict)
  equal('los demás siguen', 'AC WA TLE RE RE RE OLE AC AC OK', verdicts(session))
end)

group('entradas grandes y programas que no las leen', function()
  local numbers = {}
  for i = 1, 300000 do
    numbers[i] = tostring(i)
  end
  local big = table.concat(numbers, '\n') .. '\n'
  open('eco.cpp', '#include <iostream>\nint main(){std::string s;while(std::getline(std::cin,s))std::cout<<s<<"\\n";}')
  set_cases('eco.cpp', { { big, big } })
  equal('2 MB de ida y vuelta', 'AC', verdicts(run()))
  open('sordo.cpp', '#include <cstdio>\nint main(){puts("1");}')
  set_cases('sordo.cpp', { { big, '1' } })
  equal('no lee la entrada', 'AC', verdicts(run()))
end)

group('errores de compilación', function()
  open('mal.cpp', 'int main() {\n  return x;\n}')
  set_cases('mal.cpp', { { '', '1' } })
  local session = run()
  equal('sin veredicto', '-', verdicts(session))
  check('en el panel', panel_text():find('CE  No compila', 1, true) and panel_text():find("‘x’ was not declared", 1, true), panel_text())
  local list = vim.fn.getqflist()
  check('quickfix', #list == 1 and list[1].lnum == 2 and list[1].type:lower() == 'e' and vim.fn.bufname(list[1].bufnr):find('mal.cpp'), list)
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { '  __builtin_puts("1");' })
  equal('al corregirlo se guarda y compila', 'AC', verdicts(run()))
  equal('quickfix limpio', 0, #vim.fn.getqflist())
end)

group('no compila dos veces lo mismo', function()
  open('v2.cpp', '#include <cstdio>\nint main(){puts("1");}')
  set_cases('v2.cpp', { { '', '1' } })
  check('primera', not run().compile.cached)
  check('segunda', run().compile.cached)
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { 'int main(){puts("2");}' })
  local session = run()
  check('cambiado', not session.compile.cached)
  equal('es el nuevo', 'WA', verdicts(session))
  write('mia.h', '#define N "1"')
  open('con.cpp', '#include <cstdio>\n#include "mia.h"\nint main(){puts(N);}')
  set_cases('con.cpp', { { '', '1' } })
  equal('cabecera', 'AC', verdicts(run()))
  write('mia.h', '#define N "2"')
  equal('cabecera cambiada', 'WA', verdicts(run()))
end)

group('C y Python', function()
  open('c.c', '#include <stdio.h>\n#include <math.h>\nint main(void){double x;scanf("%lf",&x);printf("%.3f\\n",sqrt(x));}')
  set_cases('c.c', { { '2', '1.4142' } }, { compare = 'tokens', tolerance = 1e-3 })
  equal('C con tolerancia', 'AC', verdicts(run()))
  open('p.py', 'import sys\nn = int(input())\nif n < 0: sys.exit("no")\nprint(n * 2)')
  set_cases('p.py', { { '4\n', '8' }, { '-1\n', '8' }, { '', '8' } })
  local session = run()
  equal('Python', 'AC RE RE', verdicts(session))
  check('traza', session.results[3].stderr:find('EOFError'))
end)

group('escribir, pegar, editar y borrar', function()
  open('e.py', 'print(sum(map(int, input().split())))')
  local source = dir .. '/e.py'
  vim.cmd('Juez')
  check('panel abierto', panel.is_open())
  equal('el cursor no se mueve', source, vim.api.nvim_buf_get_name(0))
  check('sin casos', panel_text():find('Sin casos', 1, true))

  vim.cmd('Juez add')
  equal('pestaña del caso', 2, #vim.api.nvim_list_tabpages())
  equal('solo sus dos ventanas', 2, #vim.api.nvim_tabpage_list_wins(0))
  vim.api.nvim_paste('1 2\n', false, -1)
  keys('<Tab>')
  vim.api.nvim_paste('3\n\n', false, -1)
  keys('q')
  equal('pestaña cerrada', 1, #vim.api.nvim_list_tabpages())
  equal('guardado', '1 2', vim.trim(store.load(source).cases[1].input))
  equal('correcto', 'AC', verdicts(run()))

  vim.fn.setreg('+', '5 5\n')
  if vim.fn.getreg('+') ~= '5 5\n' then
    vim.fn.setreg('"', '5 5\n')
  end
  vim.cmd('Juez paste')
  vim.api.nvim_paste('11', false, -1)
  vim.cmd('wq')
  vim.wait(200, function()
    return #vim.api.nvim_list_tabpages() == 1
  end)
  equal(':wq cierra todo', 1, #vim.api.nvim_list_tabpages())
  equal('pegado', { input = '5 5\n', expected = '11\n' }, store.load(source).cases[2])
  equal('dos casos', 'AC WA', verdicts(run()))

  vim.cmd('Juez edit 2')
  keys('<Tab>')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { '10' })
  vim.cmd('write')
  equal('el veredicto viejo se quita', 'AC -', verdicts(juez.session()))
  keys('Q')
  equal('editado', 'AC AC', verdicts(run()))

  vim.cmd('Juez edit 2')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'nada' })
  keys('Q')
  equal('descartado', '5 5\n', store.load(source).cases[2].input)

  vim.cmd('Juez add')
  keys('q')
  equal('vacío no se guarda', 2, #store.load(source).cases)

  vim.fn.confirm = function() return 2 end
  vim.cmd('Juez delete 1')
  equal('no confirmado', 2, #store.load(source).cases)
  vim.fn.confirm = function() return 1 end
  vim.cmd('Juez delete 1')
  equal('borrado', { { input = '5 5\n', expected = '10\n' } }, store.load(source).cases)
  equal('su veredicto lo acompaña', 'AC', verdicts(juez.session()))

  vim.cmd('Juez limit 750')
  vim.cmd('Juez compare tokens 1e-6')
  local saved = store.load(source)
  equal('límite y comparación', { 750, 'tokens', 1e-6 }, { saved.time_limit, saved.compare, saved.tolerance })
  notices = {}
  vim.cmd('Juez limit x')
  vim.cmd('Juez compare lines 3')
  vim.cmd('Juez edit 9')
  vim.cmd('Juez nada')
  equal('avisos', 4, #notices)
end)

group('teclas del panel', function()
  open('k.py', 'print(int(input()) + 1)')
  set_cases('k.py', { { '1', '2' }, { '1', '3' } })
  vim.cmd('Juez open')
  vim.api.nvim_set_current_win(panel.window())
  keys('r')
  vim.wait(10000, function()
    return verdicts(juez.session()) == 'AC WA' and not juez.session().status
  end)
  equal('r', 'AC WA', verdicts(juez.session()))
  vim.fn.search('Caso 1')
  keys('<Tab>')
  check('Tab abre', panel_text():find('▾ Caso 1', 1, true))
  keys('<CR>')
  check('Intro cierra', panel_text():find('▸ Caso 1', 1, true))
  keys('?')
  check('ayuda', panel_text():find('cambiar el límite de tiempo', 1, true))
  keys('?')
  vim.fn.search('Caso 2')
  keys('D')
  equal('diff', 2, #vim.api.nvim_tabpage_list_wins(0))
  check('en modo diff', vim.wo.diff)
  keys('q')
  equal('diff cerrado', 1, #vim.api.nvim_list_tabpages())
  keys('q')
  check('panel cerrado', not panel.is_open())
end)

group('detener', function()
  open('b.cpp', 'int main(){for(volatile int i=0;;i=i+1);}')
  set_cases('b.cpp', { { '', '1' }, { '', '1' } }, { time_limit = 30000 })
  local finished
  juez.run(nil, function(session) finished = session end)
  vim.wait(20000, function() return juez.session().status == 'Probando…' end, 5)
  vim.wait(100)
  local start = vim.uv.hrtime()
  vim.cmd('Juez stop')
  check('termina ya', finished and finished.status == 'Detenido' and (vim.uv.hrtime() - start) < 1e9)
  local program = runner.commands_for(dir .. '/b.cpp', 'cpp').program
  local gone = vim.wait(2000, function()
    return vim.trim(vim.system({ 'pgrep', '-f', program }):wait().stdout) == ''
  end, 50)
  check('no queda el proceso', gone)
  -- Probar otra vez mientras corre detiene lo anterior.
  local first
  juez.run(nil, function(session) first = session.status end)
  juez.session().problem.time_limit = 200
  equal('el segundo intento', 'TLE TLE', verdicts(run()))
  equal('el primero', 'Detenido', first)
end)

group('el panel sigue al código', function()
  open('k.py', 'print(int(input()) + 1)')
  vim.cmd('Juez open')
  check('k.py', panel_text():find('^k.py'))
  vim.cmd.edit(vim.fn.fnameescape(dir .. '/p.py'))
  check('p.py', panel_text():find('^p.py'))
  vim.cmd.edit(vim.fn.fnameescape(write('nota.txt', 'x')))
  check('otro tipo no lo cambia', panel_text():find('^p.py'))
end)

group('panel en pantalla estrecha y al cerrar el código', function()
  vim.o.columns = 80
  vim.cmd.edit(vim.fn.fnameescape(dir .. '/k.py'))
  vim.cmd('Juez open')
  equal('abajo y a todo el ancho', 80, vim.api.nvim_win_get_width(panel.window()))
  vim.api.nvim_set_current_win(panel.window())
  vim.cmd('only')
  vim.cmd('Juez close')
  check('siendo la única ventana', not panel.is_open())
  vim.o.columns = 160
end)

group('sin compilador, y Android', function()
  juez.setup({ languages = { cpp = { compile = { 'no-existe', '$source' } } } })
  equal('la lista se sustituye', 2, #require('juez.config').options.languages.cpp.compile)
  local none, err = runner.commands_for(dir .. '/v.cpp', 'cpp')
  check('avisa', none == nil and err:find('no%-existe'), err)
  juez.setup()
  local is_android = runner.is_android
  runner.is_android = function() return true end
  local commands = runner.commands_for(dir .. '/v.cpp', 'cpp')
  equal('con linker64', '/system/bin/linker64', commands.run[5])
  equal('y luego el programa', commands.program, commands.run[6])
  check('Python, no', not vim.list_contains(runner.commands_for(dir .. '/p.py', 'python').run, '/system/bin/linker64'))
  juez.setup({ languages = { cpp = { compile = { 'g++', '$source' } } } })
  local path = vim.env.PATH
  vim.env.PATH = '/nada'
  none, err = runner.commands_for(dir .. '/v.cpp', 'cpp')
  vim.env.PATH = path
  check('dice cómo instalarlo', none == nil and err:find('aurx install gcc'), err)
  runner.is_android = is_android
  juez.setup()
end)

group('completar', function()
  equal('órdenes', { 'delete', 'diff' }, juez.complete('d', 'Juez d'))
  equal('modos', { 'tokens' }, juez.complete('t', 'Juez compare t'))
end)

vim.fn.delete(dir, 'rf')
io.write(('%d comprobaciones, %d mal\n'):format(total, failures))
os.exit(failures == 0 and 0 or 1)
