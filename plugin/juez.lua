if vim.g.loaded_juez then
  return
end
vim.g.loaded_juez = true

vim.api.nvim_create_user_command('Juez', function(args)
  require('juez').command(args.fargs)
end, {
  nargs = '*',
  desc = 'Prueba la solución con sus casos',
  complete = function(lead, line)
    return require('juez').complete(lead, line)
  end,
})
