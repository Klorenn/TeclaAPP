# El puente: cómo se hablan el núcleo y la ventana

La app de Windows y Linux son dos procesos. El **núcleo** (`tecla-core`, Swift: el mismo código
que la app del Mac) es el único que toca el teclado. La **carcasa** (Tauri) muestra la ventana y la
bandeja. Se hablan con un objeto JSON por línea (UTF-8, `\n` al final): la carcasa escribe en la
entrada estándar del núcleo y lee de su salida estándar. La salida de error del núcleo es registro
para personas, nunca datos.

La ventana no decide nada sobre el teclado: manda lo que la persona hizo y dibuja el estado que
recibe. Todos los textos visibles que dependen del teclado llegan ya traducidos.

## Del núcleo a la ventana

### `strings`

Al contestar `hello` y cada vez que cambia el idioma. `table` tiene todos los textos en ese idioma,
con el texto en español como clave. En español la tabla va vacía: el texto es la clave.

```json
{"type":"strings","language":"en","table":{"Iluminación":"Lighting","Guardar en el teclado":"Save to keyboard"}}
```

### `state`

Foto completa del estado. Se manda tras `hello` y cada vez que algo cambia (como mucho una cada
50 ms). Un campo que no aplica vale `null`; ningún campo se omite.

```json
{"type":"state","state":{
  "app": {"version":"1.2.0","build":"4","platform":"linux","demo":false,
          "language":"es","languages":[{"id":"es","name":"Español"},{"id":"en","name":"English"}],
          "appearance":"system","focusNote":null},
  "tray": {"tooltip":"Tecla · AULA F99 Pro · 87 %","open":"Abrir Tecla","quit":"Salir"},
  "keyboards": [{"id":"aula","name":"AULA F99 Pro","detail":"Cable USB","selected":true}],
  "connection": {"kind":"cable","title":"AULA F99 Pro","detail":"Cable USB","message":null,
                 "help":null},
  "keyboard": {"name":"AULA F99 Pro","code":"0x0158","approximate":false,"hasBattery":true,
               "layout":{"columns":19.5,"rows":6,
                 "keys":[{"id":0,"index":0,"label":"Esc","x":0,"row":0,"width":1,"tall":false}]}},
  "battery": {"level":87,"charging":false,"title":"87 %","detail":"Quedan unas 30 h"},
  "lighting": {
    "available": true,
    "notes": [],
    "effects":[{"id":277,"name":"Personalizado"},{"id":1,"name":"Estático"}],
    "maxBrightness":9,"maxSpeed":4,
    "draft":{"effect":11,"brightness":9,"speed":3,"color":"#ff0000","multicolor":false,
             "usesBrightness":true,"usesSpeed":true,"showsColor":true,"showsMulticolor":true,
             "colorNote":"Todo el teclado del color elegido.","custom":false,
             "perKey":["#000000"],"perKeyEditable":true,"perKeyNote":null,"changed":false},
    "saved":"A la deriva, brillo 9, velocidad 3",
    "save":{"link":"cable","linkText":"Por cable","enabled":false,"note":null,"busy":false,
            "result":null}
  },
  "confirm": null,
  "others": [{"name":"Logitech MX Keys","detail":"Cable USB · reconocido · Tecla aún no puede configurarlo"}],
  "backups": {"folder":"/home/ana/.local/share/Tecla/Copias","canBackupNow":true,"busy":false,
              "items":[{"title":"12 dic 2026, 13:10","detail":"AULA F99 Pro · receptor","path":"/home/ana/.local/share/Tecla/Copias/2026-12-12 13.10.52"}],
              "note":null,"result":null},
  "diagnostics": "Tecla 1.2.0 (4)\nConectado por cable · AULA F99 Pro · 100 %\n…"
}}
```

Detalle de los campos:

- `app.platform`: `"linux"`, `"windows"` o `"macos"`. `app.appearance`: `"system"`, `"light"`,
  `"dark"`. `app.demo`: `true` con el teclado simulado; la ventana muestra una etiqueta «Demostración».
  `app.language` y los `id` de `app.languages` son `es`, `en`, `pt-BR`, `zh-Hans` y `ja`.
- `app.focusNote`: `null`, o un renglón que la ventana deja siempre a la vista bajo la cabecera.
  El núcleo lo manda donde solo puede hablar con el teclado mientras la ventana de Tecla está
  delante (Linux con Wayland; ver `windowFocus`).
- `keyboards`: los teclados presentes que Tecla sabe configurar, se puedan usar ya o no. `id` es
  `"aula"` (el teclado AULA, por cable o por receptor) o `"builtIn"` (el teclado integrado de un
  laptop Razer Blade de 2020). `name` y `detail` son sus dos renglones; `selected` marca el
  elegido (uno solo). Lista vacía si no hay ninguno. La ventana muestra un selector solo cuando
  hay más de uno. Ver «Qué sigue al teclado elegido».
- `connection.kind`: `"connected"` (por receptor), `"cable"`, `"builtIn"` (el teclado integrado
  del laptop), `"connecting"`, `"asleep"`, `"noReceiver"`, `"noPermission"`, `"unknownModel"`,
  `"recognized"`. `title` y `detail` son los dos renglones de cabecera. `message` es un aviso (o
  `null`): pasajero en los AULA; en el integrado, también el motivo por el que no se puede usar.
- `connection.help`: `null`, o `{"text":"…","command":"sudo cp …"}` cuando la persona tiene que
  hacer algo fuera de la app (Linux sin la regla udev). `command` puede ser `null`.
- `keyboard`: `null` mientras no se sabe el modelo. `hasBattery`: con `false` (el teclado
  integrado) la ventana no muestra nada de batería y `battery` es `null`. `code`: el código de
  modelo en los AULA; en el integrado, su id USB (`"1532:0253"`). `layout.keys[]`: `id` es la
  posición de la tecla en el dibujo (estable, para elegirla); `index` es su posición entre los
  colores por tecla de ese teclado (`draft.perKey`), o `null` si esa tecla no tiene luz propia o
  aún no se sabe; `x` y `width` van en unidades
  de tecla, `row` de 0 a `rows-1`; `tall` ocupa dos filas (la parte baja mide como mucho 1,25).
  `approximate`: el dibujo no corresponde exactamente a ese modelo.
- `battery`: `null` sin lectura. `title` es el número con su signo; `detail` el renglón de tiempo
  restante o de carga, o `null`.
- `lighting.available`: `false` cuando no hay nada que editar (sin teclado, modelo desconocido);
  entonces `draft` es `null`.
- `keyboard.firmware`: versión leída del Blade o `null`. Se omite en el AULA.
- `lighting.notes`: renglones que la ventana muestra siempre arriba de los controles de
  iluminación, en ese orden. Lista vacía en los AULA. En el teclado integrado dicen que no se
  pueden leer sus luces y qué otro programa puede cambiarlas.
- `lighting.effects`, `maxBrightness` y `maxSpeed` son los de ese teclado (en un AULA, brillo de 0
  a 9 y velocidad de 0 a 4; en el integrado, brillo de 0 a 100 y velocidad de 0 a 2).
- `lighting.draft`: lo que la persona está editando; lo guarda el núcleo. `color` puede ser `null`.
  `usesBrightness`, `usesSpeed`: qué controles tiene sentido mostrar para ese efecto. `showsColor`:
  el color se guarda con ese efecto, así que se muestra el control de color. `showsMulticolor`: se
  muestra el interruptor «Multicolor». `colorNote`: el renglón de ayuda bajo el color, o `null`.
  El efecto con `id` 0 es «Apagado».
  `custom`: el efecto es «Personalizado» y se editan los colores por tecla. `perKey`: tantos
  colores `#rrggbb` como luces por tecla tenga ese teclado (126 en los AULA, 96 en un Razer Blade
  con luces por tecla; negro = apagada), o `null` si no se han leído o el teclado no las tiene. `perKeyEditable`: se pueden pintar;
  si no, `perKeyNote` dice por qué. `changed`: hay cambios sin guardar.
- `lighting.save.link`: `"cable"`, `"receiver"`, `"builtIn"` o `null`. `enabled`: el botón de guardar se puede
  pulsar. `note`: por qué no, o un aviso junto al botón. `busy`: guardando. `result`:
  `{"text":"…","error":false}` tras el último guardado, o `null`.
- `confirm`: `null`, o una pregunta que la ventana debe mostrar como diálogo:
  `{"title":"¿Guardar en el teclado?","message":"…","accept":"Guardar","cancel":"Cancelar"}`.
- `backups.items[]`: de la más nueva a la más vieja. `result`: `{"text":"…","error":false}` o `null`.
  `note`: `null`, o el renglón que explica por qué no se puede hacer una copia del teclado elegido
  (el integrado no deja leer lo que tiene); la ventana lo muestra junto a «Hacer copia ahora».

#### Qué sigue al teclado elegido

- **Siguen al elegido:** `connection`, `keyboard`, `battery`, `lighting`, `confirm`,
  `tray.tooltip`, `backups.canBackupNow` y `backups.note`; y los pedidos `lighting.*`,
  `confirm.*` y `backup.now`.
- **Son de la app:** `app`, `keyboards`, `others`, `backups.folder`, `backups.items` (las copias
  de los AULA se siguen viendo con el integrado elegido), `diagnostics` (trae los dos teclados) y
  los avisos `notify`. `recheck` vuelve a buscar los dos.
- La ventana incluye en esos pedidos de iluminación, confirmación y copia el campo opcional
  `keyboard` con el id que muestra. Si el teclado elegido ha cambiado antes de llegar el
  pedido (por ejemplo, al desenchufar el cable), el núcleo lo rechaza.
- Cada teclado conserva su propio borrador: cambiar de teclado no descarta nada.
- Con uno solo presente, ese es el elegido. Con los dos, el último que la persona eligió (el
  núcleo lo recuerda); la primera vez, el AULA.
- Un teclado integrado que está pero no se puede usar aparece igual en `keyboards`, y su `detail`
  lo dice. Al elegirlo, `connection.kind` es `"noPermission"` con `help` (Linux sin la regla), o
  `"builtIn"` con el motivo en `message`; `lighting.available` es `false`.

### `reply`

Respuesta a un pedido, con su mismo `id`.

```json
{"type":"reply","id":7,"ok":true,"result":null}
{"type":"reply","id":8,"ok":false,"error":"No hay ningún teclado conectado."}
```

### `notify`

Un aviso del sistema que la carcasa debe mostrar (batería baja, carga completa).

```json
{"type":"notify","title":"Batería baja","body":"AULA F99 Pro: queda un 15 %."}
```

## De la ventana al núcleo

Cada pedido lleva `id` (entero, creciente) y `cmd`. Siempre recibe un `reply`. Un `cmd`
desconocido o con datos mal formados recibe `ok:false` y no hace nada.

Tras cada pedido aceptado (`ok:true`), salvo `keyActivity` y `windowFocus`, el núcleo manda un `state` nuevo aunque
nada haya cambiado: la ventana bloquea «Guardar» y «Hacer copia ahora» al pulsarlos y los suelta con
ese `state`.

Los datos de un pedido van en el mismo objeto, junto a `id` y `cmd`:

```json
{"id":12,"cmd":"lighting.set","brightness":7,"color":"#00ff88"}
{"id":13,"cmd":"lighting.paint","keys":[17,18,19],"color":"#000000"}
```

Los `id` de la ventana van de 1 a 999.999.999. La carcasa también hace pedidos propios (`hello`
al arrancar el núcleo, `quit` al salir) con `id` desde 1.000.000.000; sus `reply` no se reenvían a
la ventana. La ventana ignora cualquier `reply` cuyo `id` no esté esperando.

| `cmd` | Datos | Qué hace |
|---|---|---|
| `hello` | — | Contesta `{"version":"1.2.0","protocol":1}`; luego manda `strings` y `state`. |
| `setLanguage` | `language`: id | Cambia el idioma; manda `strings` y `state`. |
| `setAppearance` | `appearance` | Lo recuerda y lo devuelve en `state`. |
| `keyboard.select` | `keyboard`: `"aula"` o `"builtIn"` | Elige qué teclado muestra `state` y recibe los pedidos. Se rechaza si ese teclado no está en `keyboards`, mientras se guarda o con una pregunta (`confirm`) abierta. |
| `lighting.select` | `effect`: id | Elige el efecto; brillo, velocidad y color pasan a los guardados para ese efecto. |
| `lighting.set` | cualquiera de `brightness`, `speed`, `color` (`#rrggbb`), `multicolor` | Cambia esos valores del borrador. En el teclado integrado, `multicolor` en «Respiración» la pone con colores al azar. |
| `lighting.paint` | `keys`: lista de `id` de teclas, `color`: `#rrggbb` | Pinta esas teclas (negro las apaga). |
| `lighting.revert` | — | Descarta los cambios sin guardar. |
| `lighting.save` | — | Guarda el borrador en el teclado. Si hace falta confirmar, `state.confirm` deja de ser `null` y no se envía nada hasta `confirm.accept`. |
| `confirm.accept` / `confirm.cancel` | — | Responde a `state.confirm`. |
| `backup.now` | — | Hace una copia ahora. Con el teclado integrado elegido se rechaza. |
| `recheck` | — | Vuelve a buscar teclados (tras arreglar un permiso). |
| `keyActivity` | `down`: bool | La ventana tiene (o ya no tiene) una tecla pulsada. Solo se usa para no enviar nada mientras se escribe. Mientras hay una tecla pulsada la ventana repite `down:true` cada 2 s, porque el núcleo olvida lo que lleva 30 s sin oír; si pasan 20 s sin ningún evento de teclado, deja de repetir y manda `down:false`. Un modificador que la ventana ve pulsado en un evento del puntero cuenta como tecla pulsada, y soltar una tecla que la ventana no vio bajar se avisa con `down:false` si no queda ninguna otra pulsada. |
| `windowFocus` | `focused`: bool | La ventana está delante (o dejó de estarlo). La ventana lo manda al ganar y al perder el foco, cada 2 s mientras lo tiene y, como mucho una vez por segundo, cuando el puntero se mueve o hace clic dentro de ella. El núcleo lo da por caducado a los 5 s sin noticias. Solo cuenta donde el sistema no deja saber si se está escribiendo en otra aplicación (Linux con Wayland): ahí Tecla solo le habla al teclado mientras su ventana está delante. |
| `quit` | — | Solo lo manda la carcasa (a la ventana se le rechaza). Termina lo que esté guardando (hasta 15 s) y sale. El `reply` llega justo antes de salir. |

Si la entrada estándar del núcleo se cierra (la carcasa murió o la sesión termina), el núcleo hace
lo mismo que con `quit`: termina lo que esté guardando y sale. Nunca queda vivo sin carcasa.

## Lo que hace la carcasa sola (sin el núcleo)

Abrir una carpeta (`backups.folder`), abrir un enlace, arrancar con la sesión, mostrar u ocultar la
ventana, salir. Al salir manda `quit` y espera a que el núcleo termine.

Lo que la carcasa le ofrece a la ventana (Tauri, `window.__TAURI__.core.invoke`):

| Orden | Datos | Qué hace |
|---|---|---|
| `core_send` | `line`: el pedido como texto JSON | Se lo pasa al núcleo. Rechaza `quit`, lo que no sea un objeto JSON y los `id` fuera de 1…999.999.999. |
| `core_snapshot` | — | Devuelve las últimas líneas guardadas (ver abajo). |
| `autostart_get` / `autostart_set` | — / `enabled`: bool | Arrancar con la sesión. |
| `open_path` | `path` | Abre una carpeta; solo `backups.folder` o algo dentro de ella. |
| `open_url` | `url` | Abre un enlace; solo los que empiezan por `https://github.com/Klorenn/TeclaAPP`. |

Cada línea del núcleo le llega a la ventana en el evento `core-line`.

La carcasa guarda la última línea `strings` y la última `state` y se las da a la ventana cuando esta
se abre o se recarga. Si el núcleo murió y ya no se va a relanzar, le da además
`{"type":"core-error","text":"…"}`, que es también lo que manda en el momento en que ocurre. Tras un
`core-error` la ventana muestra el error y deja de aceptar cambios hasta que llegue un `state` nuevo.

## Arranque del núcleo

- `tecla-core` sin argumentos: modo puente (en Linux y Windows no hay otro).
- `--demo`, o la variable `TECLA_DEMO=1`: teclado AULA simulado; no abre ningún dispositivo.
- `TECLA_DEMO=blade`: un Razer Blade 15 Base simulado (una sola zona de luz). `TECLA_DEMO=blade-rgb`:
  un Blade 15 Advanced simulado (luces por tecla). `TECLA_DEMO=ambos`: el AULA y el Blade 15
  Advanced, para ver el selector. Tampoco abren ningún dispositivo.
- `--version`: imprime `1.2.0 (4)` y sale.
- En el Mac el mismo ejecutable es la app; el puente se pide con `--puente`.
