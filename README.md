# juez.nvim (beta)

Un juez de programación competitiva dentro de Neovim, al estilo de la extensión CPH de VS Code: guardas los casos de
un problema, y con una tecla compila tu solución, la prueba con todos y te dice el veredicto de cada uno.

```
 a.cpp                          │ a.cpp
 #include <bits/stdc++.h>       │ 1 de 2 bien · 2000 ms
 using namespace std;           │ r probar · a agregar · e editar · ? ayuda
                                │
 int main() {                   │ ▸ Caso 1  AC  4 ms
     int a, b;                  │ ▾ Caso 2  WA  3 ms
     cin >> a >> b;             │   Línea 1: esperaba «-1» y salió «5»
     cout << a + b << "\n";     │   Entrada
 }                              │     2 3
                                │   Esperada
                                │     -1
                                │   Salida
                                │     5
```

Funciona en Linux y en Android con [Terxminator](https://github.com/aguil43/Terxminator), donde abre los programas
compilados con el cargador del sistema, porque Android no deja ejecutarlos directamente. Trae C++, C y Python.

## Instalar

Necesita Neovim 0.13, y `g++`, `gcc` o `python3` según lo que uses. No hace falta configurar nada.

```sh
# En Terxminator
aurx install juez.nvim
aurx install gcc

# En Linux
git clone https://github.com/aguil43/juez.nvim ~/.local/share/nvim/site/pack/juez/start/juez.nvim
nvim --headless -c 'helptags ALL' -c q
```

## Usar

1. Abre tu solución, por ejemplo `nvim a.cpp`, y escribe `:Juez`. Se abre el panel.
2. `:Juez add` abre dos ventanas: pega la entrada en la primera, pulsa `Esc` y `Tab`, y pega la salida esperada en la
   segunda. Con `Esc` y `q` se guarda.
3. `:Juez run` guarda el código, lo compila y prueba todos los casos.

| Orden | Tecla en el panel | Qué hace |
|---|---|---|
| `:Juez` | `q` cierra | Abre o cierra el panel |
| `:Juez run [n]` | `r` todos, `R` este | Compila y prueba |
| `:Juez stop` | `s` | Detiene la prueba |
| `:Juez add` | `a` | Escribe un caso nuevo |
| `:Juez paste` | `p` | Caso nuevo con la entrada del portapapeles |
| `:Juez edit [n]` | `e` | Edita un caso |
| `:Juez delete [n]` | `d` | Borra un caso |
| `:Juez diff [n]` | `D` | Compara lo esperado con la salida, lado a lado |
| `:Juez limit [ms]` | `t` | Límite de tiempo del problema |
| `:Juez compare modo` | | Cómo se compara la salida |
| | `Tab`, `Intro` | Abre o cierra el caso |

Conviene poner un par de atajos en `~/.config/nvim/init.lua`:

```lua
vim.keymap.set('n', '<Leader>r', '<Cmd>Juez run<CR>')
vim.keymap.set('n', '<Leader>a', '<Cmd>Juez add<CR>')
```

## Veredictos

| | |
|---|---|
| **AC** | Correcto |
| **WA** | La salida no es la esperada; el panel dice dónde está la primera diferencia |
| **TLE** | Pasó el límite de tiempo |
| **RE** | Se rompió, o terminó con un código distinto de 0 |
| **CE** | No compila; los errores también van a la lista *quickfix* (`:copen`, `:cnext`) |
| **OLE** | Escribió más de 16 MB |
| **OK** | Terminó bien, y el caso no tiene salida esperada |

La comparación se elige por problema: `lines` (la normal) ignora los espacios al final de cada línea y las líneas
vacías del final; `tokens` compara palabra por palabra, y `:Juez compare tokens 1e-6` acepta ese error absoluto o
relativo en los números; `exact` no ignora nada.

## Límites

- El tiempo es el del reloj, incluye arrancar el programa y depende de tu equipo: es una orientación, no el del juez.
- No mide la memoria. No hay problemas interactivos ni con varias soluciones válidas, ni envía al juez.
- Los casos se escriben o se pegan; no los descarga de la página.

Los casos están en `.juez/<archivo>.json`, junto al código, y los programas compilados en la caché de Neovim. Las
opciones (banderas del compilador, otros lenguajes, dónde guardar los casos…) están en `:help juez`.

## Pruebas

```sh
nvim --clean --headless -l tests/run.lua    # necesita g++, gcc, python3 y pgrep
```

Licencia MIT.
