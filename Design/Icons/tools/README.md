# Cómo se hizo la iconografía de Amistad SLW, y cómo se hace un icono nuevo

La iconografía propia de Amistad SLW vive en `Design/Icons/`: los SVG, la tabla con lo que significa cada icono y, en esta carpeta, el programa que los dibuja. Aquí se explica cómo se hicieron, qué reglas siguen y cómo se hace uno nuevo. Lo que las apps de iPhone hacen con ellos (el catálogo, el tipo `AmistadIcon`, la revisión) está en el README de `Design/Icons/` y en `docs/ARQUITECTURA.md`, sección «Iconos».

```
Design/Icons/<nombre>.svg          los 121 SVG: <nombre>.svg (contorno) y <nombre>-relleno.svg (relleno)
Design/Icons/icons.json            la tabla del juego, la única: caso en el código, familia, tanda, significado,
                                   relleno, dónde se usa y qué reemplaza cada icono
Design/Icons/tools/geo.py          el motor de geometría (rectas y arcos exactos)
Design/Icons/tools/iconos.py       el programa: dibuja todo el juego, lo compara y lo comprueba
Design/Icons/tools/revisar.js      hojas de revisión y pruebas por píxel con Chromium (opcional)
Design/Icons/tools/revision/       lo que escribe revisar.js (las hojas, la imagen del juego); no se guarda
```

Los SVG solo existen una vez, en `Design/Icons/`: el programa los escribe ahí y los compara con lo que dibuja. Los comandos de abajo se corren desde la raíz del repositorio.

## 1. Qué es

- **91 iconos en 121 archivos.** Todos tienen versión de contorno, y 30 tienen además versión rellena.
- **Formato.** Cada SVG mide 24 × 24 (`viewBox="0 0 24 24"`) y pinta con `currentColor`, así que toma el color del texto donde va.
- **Cuatro familias:**
  - **Áreas y destinos (16):** las secciones del menú y las pestañas (Inicio, Eventos, Grupos, Mensajes…). Todos tienen relleno.
  - **Señales de interfaz (27):** flechas, galones, más, menos, cerrar, buscar, compartir… Nunca llevan relleno.
  - **Estado (14):** hecho, alerta, información, error, en espera… La mayoría tiene relleno.
  - **Objetos y acciones (34):** documento, lugar, teléfono, billete, tarjeta, linterna, libro…
- **Dónde se usa:** en el panel de administración, en las dos apps (Amistad y Servidores, en iPhone y Android) y en el sitio público. La tabla `Design/Icons/icons.json` dice dónde va cada uno (`uses`), qué símbolo del sistema reemplazó en las apps de iPhone (`replaces`) o, si ninguna pantalla lo usa todavía, cuál se propone para cuando se use (`wouldReplace`), y qué dibujo anterior (`replacesDrawings`).
- **Una sola fuente.** Las apps ya no usan los símbolos del sistema (SF Symbols ni Material Symbols). Cada concepto lleva el mismo icono en todas partes.

## 2. Cómo se llegó aquí

**Los primeros intentos.** Se probaron cinco estilos generados con una herramienta de imágenes. Ninguno convenció: «no se ven pro». Cada dibujo traía su propio grosor, sus propias curvas y su propia idea de qué tan grande es un icono. Juntos no parecían una familia.

**Lo que hacen los sistemas profesionales.** Se estudiaron y tienen cuatro cosas en común:

- una rejilla con un área viva fija;
- un solo grosor de trazo, que pesa lo que la letra que va al lado;
- uno o dos radios de esquina, siempre los mismos;
- parejas de contorno y relleno: el relleno es la misma silueta, no otro dibujo.

**La decisión: construirlos por programa sobre una rejilla, no dibujarlos a ojo.** Cada icono se escribe como geometría exacta (rectas y arcos de círculo con coordenadas y radios dados). Un programa calcula los contornos, los rellenos, los recortes y las uniones, y escribe los SVG. Así cada regla se cumple por construcción y se puede comprobar con números. Además, cualquiera puede volver a generar el juego idéntico.

**Las tandas:**

1. **Juego 1 (16 iconos).** Las áreas y destinos: los del menú del panel y las pestañas de las apps, con contorno y relleno. De aquí salieron las reglas.
2. **Mensajes, rehecho.** El primer Mensajes era un libro abierto con el triángulo de reproducir, pero se veía raro: el libro no tenía lomo. Sin lomo, a 20–24 px el contorno se leía como bandera o mapa doblado, y el relleno como cinta. Se probaron 17 variantes y quedaron tres: un libro abierto con lomo, una Biblia con lomo y una Biblia de pie con el canto de las hojas. El dueño eligió la última, **la Biblia de pie con el triángulo**.
3. **Juego 2 (59 iconos).** Lo necesario para cubrir todo lo que usan el panel y las apps: señales de interfaz, estados y objetos. Aquí nacieron la regla de insignia y el trazo por contexto en el panel.
4. **Juego 3 (16 iconos).** Al aplicar el juego a las pantallas, 38 dibujos se quedaron como estaban porque el juego no tenía su concepto. Eran 17 conceptos. Se dibujaron 16; la casa del marcador del mapa de un grupo usa `inicio` (ver la sección 6).

El juego completo (75 aprobados más los 16 nuevos) se dibuja con un solo programa, `Design/Icons/tools/iconos.py`. Ese programa genera, idénticos byte por byte, los SVG que se aprobaron en cada tanda.

## 3. Las reglas

### Rejilla y formas guía

- **Lienzo:** 24 × 24.
- **Área viva:** 20 × 20, de 2 a 22. Se mide con el trazo incluido: nada de lo que se ve sale de ahí.
- **Formas guía** (en las hojas de revisión van dibujadas encima):
  - círculo de Ø 20;
  - cuadrado de 18;
  - vertical de 16 × 20;
  - horizontal de 20 × 16.

  Un icono redondo llena el círculo, uno cuadrado el cuadrado, y así. Las puntas (un techo, la punta de un triángulo) pueden pasar un poco la guía, a propósito: si no, se ven chicas.
- **Rectas en coordenada entera.** Toda recta horizontal o vertical va sobre un número entero. A 24 px su línea media cae en la frontera entre dos píxeles y el trazo de 1.75 los cubre parejo, sin un lado más borroso que el otro.

### Trazo

- **1.75, con remates y uniones redondos.** El trazo es igual en todo el juego y no se escala con el tamaño del icono.
- **Cómo se calibró.** Se midió en Chromium el fuste vertical de la «l» de Inter, la letra de las apps y del panel:
  - Inter 400: 0.088 em (1.31 px a 15 px);
  - Inter 500: 0.107 em (1.60 px);
  - Inter 600: 0.127 em (1.89 px).
- **Lo que da 1.75:**
  - en un icono de 22 px se dibuja a 1.60 px, lo mismo que Inter 500 a 15 px;
  - en el menú del panel (icono de 20 px, letra de 14.5) da 1.46 px;
  - en las apps (24 pt) da 1.75 pt, entre el fuste de Inter 400 y el de 500 a 17 pt (1.49 y 1.82).
- **La fórmula.** El trazo que iguala a una letra es `fuste × 24 ÷ tamaño del icono`.

### Trazo por contexto en el panel

En el panel el icono va junto a letras de distintos pesos, así que el trazo se iguala a la letra de al lado. Se usa el cuarto más cercano, entre 1.75 y 2.25. Las apps usan siempre 1.75.

| Dónde (clase del panel) | Icono | Letra de al lado | Trazo |
|---|---|---|---|
| Menú (`adm-nav__item`) | 20 px | Inter 500 · 14.5 | 1.75 |
| Botón (`adm-btn`) | 17 px | Inter 600 · 14.5 | 2.25 |
| Campo, buscar y fecha (`adm-buscar`, `adm-fechahora`) | 18 px | Inter 400 · 15 | 1.75 |
| Regreso (`adm-regreso`) | 15 px | Inter 500 · 13.5 | 2.25 |
| Aviso (`adm-aviso`) | 20 px | Inter 600 · 14 | 2.0 |
| Error de un campo (`adm-error`) | 15 px | Inter 600 · 13 | 2.25 |
| Cerrar sesión (`adm-nav__salir`) | 18 px | Inter 600 · 14 | 2.25 |
| Guardado (`adm-guardado`) | 20 px | Inter 500 · 14.5 | 1.75 |
| Vacío y mosaicos (`adm-vacio`, `ini-mosaico`) | 24 px | sin letra al lado | 1.75 |

- **No más de 2.25.** Con más trazo, los huecos de las señales se cierran a 15 y 17 px. Por eso el botón, el regreso y el error quedan un poco más finos que su letra.
- **El aviso va a 2.0.** Acompaña al título (que pediría 2.13) sin pesar sobre el párrafo de Inter 400.

### Radios

Los radios se miden en la línea media del trazo.

- **3 en las formas de afuera.** Por fuera el borde queda en 3.875 y por dentro en 2.125.
- **1 en los detalles.**
- **2 en las esquinas agudas** (de 60° o menos), como el triángulo de alerta, el de reproducir o el pie de `guardar`. Con 3, el triángulo se vuelve redondo.
- **Las uniones redondas** dan 0.875 por fuera.
- **Círculos de construcción.** No son esquinas y se declaran aparte:
  - cabezas;
  - hombros de los bustos (5 en la persona grande; 2.75 y 2 en las chicas);
  - punta de un dedo (1.75, medio dedo);
  - muesca del boleto (2);
  - arco del candado (4);
  - extremos del enlace (5);
  - campana (6);
  - píldora del interruptor (6);
  - corazón: un cuadrado a 45° con dos semicírculos.

### Aire

- **Al menos 1.5 de aire** entre piezas sueltas, de borde a borde.
- **3.75 de línea media a línea media** en las señales, en los estados y en todo lo que el panel usa engrosado. Así quedan 1.5 de aire también con el trazo de 2.25.
- **Lo que solo va con 1.75.** Algunos iconos se quedan por debajo de 1.5 con el trazo de 2.25, por ejemplo `billete`, `credencial`, `interruptor`, `sol`, la linterna, las insignias y `caja`. Ninguno se usa engrosado en el panel.

### Puntos y rayas

- **Un punto es un disco lleno de 2.25** de diámetro, el trazo más grueso del panel. Así son el punto de la i, el del signo de alerta, el del wifi, las viñetas de `lista` y las teclas de `terminal`. En `tres-puntos` el disco mide 2.5.
- **No se dibuja un círculo diminuto con trazo:** cuando el trazo es más ancho que el círculo, Chromium lo dibuja como anillo.
- **Una raya que tacha deja aire de un solo lado.** En `sin-conexion`, con aire a los dos lados, la franja se comía el wifi.

### Contorno y relleno

**El contorno.** Lleva en el `<svg>` estos atributos:

```
fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"
```

- Las piezas llenas que van dentro del contorno (un punto, el día marcado del calendario, la insignia) llevan `fill="currentColor" stroke="none"`.
- No lleva `transform`, `style`, `id`, `class` ni grupos.

**El relleno.**

- **La forma.** Es la misma silueta exterior que el contorno. Los detalles quedan abiertos como recortes del mismo grosor que el trazo, para que el icono se reconozca igual. Una excepción: las ranuras entre los dedos de `soy-nuevo` miden 1.0, para que los dedos no queden como palitos.
- **El archivo.** Es un solo `<path fill-rule="evenodd" fill="currentColor">`. Cada hueco va en sentido contrario a la forma que lo contiene, así que se dibuja igual con `evenodd` que con `nonzero`. Android rellena con `nonzero` por omisión.
- **Cuándo va el relleno:** solo cuando dice algo.
  - Elegido: el destino actual en la barra inferior o en el menú del panel.
  - Estado o hecho: `hecho` confirmado, `alerta` y `error` en el resultado del escáner, la lista de espera, la linterna prendida, `guardar` ya guardado.
- **Lo que no tiene relleno:**
  - las señales;
  - `menu` («Más» elegido se distingue por el tinte);
  - los objetos que no cambian de estado;
  - las formas de pago (`billete`, `tarjeta`, `terminal`), porque se eligen en un control que ya marca la opción elegida.
- **Lo dice la versión, no el color.** El color acompaña, pero el estado se tiene que leer también en gris.

### La regla de insignia

Una sola regla para las marcas chicas sobre un icono (`campana-insignia`, `sobre-insignia`, `vencido`, `eventos-hecho`):

- **Disco y lugar.** Es un disco lleno de radio 4 (Ø 8, el 40 % del área viva), arriba a la derecha, con el centro en (18, 6). Toca las orillas del área viva.
- **Aire y corte.** Entre el disco y el icono quedan 1.5 de aire. El trazo de la base se corta, con remate redondo, donde su línea media llega a 6.375 del centro del disco (4 + 1.5 + medio trazo).
- **Piezas que pierden.** Una pieza que pierde más de la mitad se quita entera; nunca quedan trocitos más cortos que el trazo.
- **La marca.** Palomita o equis, se recorta del disco con el grosor del trazo. Sin marca, el disco solo dice «hay algo nuevo».
- **En relleno.** La base va llena y una mordida de 1.5 la separa del disco. Solo `vencido` tiene relleno.
- **Tamaño mínimo.** La marca se lee desde 24 px en pantallas de 1× y desde 20 pt en iPhone. El panel no usa insignias.
- **Nunca sobre una persona,** porque se lleva media cabeza. Por eso invitar a alguien es `persona-mas` y «Tu sesión terminó» es `salir`.
- **Por qué arriba a la derecha.** Abajo a la derecha rompía la campana.

### Excepciones declaradas

Lo que se sale de las reglas, a propósito y medido. El programa lo sabe y la comprobación no lo marca como falla, pero tampoco deja que empeore.

- **Inclinados:**
  - `avisos` (el megáfono) y `soy-nuevo` (la mano), 12°;
  - `telefono`, `mantenimiento` y la linterna, 45°.

  Sus rectas no son horizontales ni verticales.
- **Rectas fuera de coordenada entera:**
  - los hombros de `familia` (y = 12.25 y 15.75) y de `grupos` (15.5), tramos de 0.5 entre dos arcos;
  - la punta de los dedos de `dar` (x = 19.25);
  - el lado recto de `reproducir`, centrado a lo ancho (x = 6.25).
- **Aire por debajo de 1.5** en la tanda 1. Se midió al juntar el programa de las tres tandas; son iconos aprobados y no se cambian:
  - `escanear`, 0.25: los módulos del código, juntos como en un QR;
  - `familia`, 0.90: la cabeza del niño y el hombro de un adulto;
  - `contenido`, 1.25: el marco, el bloque y los renglones, a 3 de distancia;
  - `dar`, 1.25: la mano y el puño de la manga;
  - `grupos`, 1.33: las cabezas y el techo;
  - `formularios`, 1.45: el segundo renglón y la palomita.
- **Fuera del centro, a propósito:**
  - `salir` (+0.5, por el peso de la puerta);
  - la linterna (±0.8: apagada y encendida ocupan el mismo lugar);
  - las insignias, porque el disco va en la esquina;
  - `eventos` (−0.5, por las argollas de arriba);
  - `dar` (−0.54);
  - `inicio` (−0.34, por la punta del techo).

## 4. Las comprobaciones

`python3 Design/Icons/tools/iconos.py --check` corre todas las que no necesitan navegador y sale con error si alguna falla. Hoy pasan todas, y la compilación automática del repositorio lo corre en cada cambio (con Python 3.9): nadie puede cambiar un SVG sin su geometría, ni la geometría sin volver a escribir los SVG. Para ver la tabla por icono (caja, centro, aire, tinta, relleno), usa `--comprobar`.

Antes corre su autoprueba, `python3 Design/Icons/tools/iconos.py --self-test`: en una carpeta temporal (no toca `Design/Icons/`) revisa que `--check` detecte un SVG cambiado a mano, uno de más, uno de menos, una fila de la tabla que no corresponde, y que un argumento que no conoce (un `--chek` mal escrito) sea un error que sale con 2 sin escribir nada. `--help` solo imprime la ayuda.

| Comprobación | Qué mira | Por qué existe |
|---|---|---|
| **SVG idénticos** | Vuelve a dibujar todo en memoria y compara byte por byte con los SVG de `Design/Icons/`. | Los SVG son una salida, no se editan a mano. Si alguien toca un archivo o cambia la geometría sin querer, se nota. |
| **La tabla** | Que `Design/Icons/icons.json` nombre exactamente los iconos que se dibujan, con su familia (`family`), su tanda (`batch`), si llevan relleno (`fill`), su significado y dónde se usan. | Para que la tabla y los archivos no se separen. El resto de la tabla (el caso en el código, `replaces` y `wouldReplace`) lo revisa `scripts/generate_icons.py`. |
| **Área viva y centro** | La caja de lo que se ve, con el trazo incluido, dentro de 2–22, y el desvío del centro. | Un icono que se sale se corta o se ve más grande que sus vecinos en una fila. |
| **Aire con 1.75 y con 2.25** | La distancia de borde a borde entre piezas sueltas, medida exacta sobre la geometría. | Las piezas que se acercan se funden a tamaño chico, y más con el trazo grueso del panel. |
| **Rectas en píxel entero** | Que toda recta horizontal o vertical caiga en coordenada entera. | Nitidez: a 24 px la línea cae pareja sobre los píxeles. |
| **Formato** | XML válido. Sin `transform`, `style`, `id`, `class` ni grupos. Atributos del contorno; el relleno, un solo path `evenodd`. | La plantilla de SF Symbols, el importador de Android y el CSS del panel esperan SVG simples. |
| **Relleno dentro del contorno** | Rasteriza a 8× (192 px) sin suavizado y cuenta los píxeles del relleno que caen fuera de la silueta del contorno. | El elegido no debe crecer ni desbordarse respecto del contorno. |
| **`evenodd` = `nonzero`** | Rasteriza el relleno con las dos reglas y cuenta los píxeles distintos. | Android usa `nonzero`: si hay piezas encimadas o un hueco mal orientado, el hueco se llena. |
| **Tinta** | El área que pinta el contorno a 24 px, en px², y el promedio por familia. Es un dato, no una falla. | Un icono nuevo debe pesar lo que sus vecinos. |

Aparte, con Chromium, `node Design/Icons/tools/revisar.js` hace lo que necesita el suavizado real. Es opcional y requiere Node 18 o más nuevo y Playwright con Chromium (no se instala con el repositorio).

- `hojas [carpeta] [nombres…]`: la hoja **a 8× sobre la rejilla**, con las formas guía, y la hoja **a tamaño real**: 16, 20, 24 y 32 px sobre claro y oscuro, 17 px con trazo 2.25 y 20 px en píxeles reales ampliados. Por omisión quedan en `Design/Icons/tools/revision/`, que no se guarda en el repositorio.
- `pixeles`: cuatro pruebas.
  - El relleno dentro del contorno y `evenodd` = `nonzero`, con suavizado real.
  - La **topología a tamaño chico**: cuenta piezas de tinta y huecos a 15, 17, 18, 20 y 24 px con trazo 1.75, 2 y 2.25, y los compara con los de 8×. Si un hueco se cierra en un uso real, el icono falla en el panel.
  - Los **pares más parecidos a 20 px**: el coseno entre las imágenes, para no tener dos iconos que se confundan.
- `hoja [png]`: el juego completo en una imagen, por familia (por omisión `Design/Icons/tools/revision/hoja.png`).
- `muestra <png> --tanda N`: la imagen para enseñar una tanda en el teléfono. Mide 720 px de ancho a 2× y pone cada icono nuevo junto a sus parientes.

Lo que queda marcado hoy en la topología no cae en ningún uso real:

- `basura` cierra el hueco del asa a 18 px con trazo 2 (en el panel va a 17 con 2.25, y ahí no lo cierra).
- `sin-conexion` gana un hueco a 15 px con 2.25.
- `tarjeta` junta el renglón con el marco a 15 px con 2.25 (en las apps va a 19–21 con 1.75).
- El corazón de `caja` se cierra a 17 px (en la app va a 19).
- `video` gana un hueco a 18–20 px con trazo grueso.

## 5. Cómo se hace un icono nuevo

1. **Decide el concepto, su nombre, su familia y su tanda.**
   - Un concepto es una sola cosa que el icono dice, como «guardar un mensaje», no «marcador».
   - Antes de dibujar, busca en `Design/Icons/icons.json` si ya hay uno que lo diga. Así quedó la casa del mapa con `inicio`. Si lo hay, se usa ese.
   - Si es una marca sobre otro icono, usa la regla de insignia.
   - El nombre va en español, en minúsculas y con guion (`pantalla-completa`), y no puede chocar con los que ya existen. Su caso en el código de las apps va en inglés, en camelCase (`fullScreen`).
   - La familia es una de cuatro, con su nombre en el programa: `areas`, `senales`, `estado` u `objetos` (la lista `FAMILIAS` de `iconos.py`).
   - **La tanda.** Las tres que hay están cerradas: lo que se dibuje ahora va en una tanda nueva, la 4 (y después la 5…). Los iconos que se dibujan y se aprueban juntos comparten tanda. El número va igual en el programa (`@icon`) y en la tabla (`batch`).
   - Decide también si de verdad necesita relleno. Solo lo lleva si va a decir «elegido» o «hecho».
2. **Explora variantes.**
   - Si el concepto no es obvio, prueba al menos tres. Escríbelas en un archivo aparte, con las mismas funciones del programa, y míralas a 8× y a tamaño real junto a sus parientes del juego.
   - Pregúntate: ¿se lee a 20 px?, ¿se confunde con algún vecino?, ¿pesa lo que los demás? En la tanda 3, por ejemplo, una terminal con la tarjeta metida arriba se leía como candado, y una caja con un corazón encima se leía como una persona.
3. **Escribe su geometría** en `Design/Icons/tools/iconos.py`.
   - Va en la sección de su tanda. La primera vez que se dibuja en una tanda nueva, abre su sección como la de la tanda 3 (un encabezado `# Tanda 4 (…)`, con sus subsecciones por familia), después de la tanda 3 y antes de «Salida: SVG».
   - Es una función con el decorador `@icon(nombre, familia, tanda)`, por ejemplo `@icon("pantalla-completa", "senales", 3)`, que devuelve `stroke` y, si hace falta, `fills_solid` y `fill`.
   - Usa las funciones de `geo.py`, que se listan abajo.
   - **Agrega el nombre a `ORDEN`**, dentro del bloque de su familia: los bloques van en el orden de `FAMILIAS` (áreas, señales, estado, objetos) y cada uno lleva su comentario. Dentro del bloque, junto a su pareja si la tiene (`mas` y `menos`, `salir` y `entrar`). Ese orden es el de `--lista`, de la tabla de `--comprobar` y de las hojas.
   - Si el nombre queda en el bloque de otra familia, `--check` se detiene con un `AssertionError` sin mensaje (en `orden()`); si la familia está mal escrita, con `ValueError: '…' is not in list`; si falta en `ORDEN`, con «ORDEN debe nombrar cada icono una vez». Con `--solo` ninguno de los tres se nota: no des el paso por bueno hasta que pase `--check` (paso 9).
4. **Genéralo** con `python3 Design/Icons/tools/iconos.py --solo nombre`. Escribe solo sus archivos en `Design/Icons/` (sin `--solo`, vuelve a escribir todos).
5. **Revísalo a 8× y a tamaño real junto a sus vecinos** con `node Design/Icons/tools/revisar.js hojas Design/Icons/tools/revision nombre pariente1 pariente2…`.
   - `revisar.js` necesita Node 18 o más nuevo y Playwright con Chromium (ver «Requisitos»); no se instala con el repositorio y la compilación automática no lo corre. Sin él no hay hojas ni pruebas por píxel (este paso y la segunda mitad del siguiente): hazlo donde lo tengas, porque un icono se juzga a tamaño real y ninguna otra comprobación lo sustituye.
   - Míralo sobre claro y sobre oscuro.
   - Míralo a 16, 20, 24 y 32 px, y en píxeles reales ampliados.
   - Corrige y vuelve a generar. Haz al menos tres pasadas completas: un icono se juzga a tamaño real, junto a sus vecinos, no solo a 8×.
6. **Pasa las comprobaciones.**
   - `python3 Design/Icons/tools/iconos.py --comprobar --solo nombre vecino1 vecino2…`: su caja, su centro, su aire con 1.75 y 2.25 y su tinta junto a la de sus vecinos. Revisa en especial el aire con 2.25 si es señal o estado, y que su tinta no se aleje de la de ellos (ver el ejemplo de `guardar`, abajo).
   - Con Chromium, `node Design/Icons/tools/revisar.js pixeles`: la topología a tamaño chico y los parecidos a 20 px.
7. **Agrégalo a la tabla** `Design/Icons/icons.json`.
   - **Dónde:** al final de la lista `icons`. Su lugar decide el de su caso en `AmistadIcon` y el de su renglón en la tabla del README; no reordenes las filas que ya están, para que el tipo generado solo crezca.
   - **Con todos sus campos** (los explica la llave `fields` de la propia tabla): `name`, `code` (su caso en el código), `family` y `batch` (los mismos de `@icon`), `meaning`, `fill` y, si lo lleva, `fillWhen`, `uses`, `replacesDrawings` y una `note` si hace falta.
   - **El símbolo del sistema.** `replaces` lleva solo los que una pantalla de iPhone usaba y el icono reemplazó (`check_icons.py` no deja que vuelvan a escribirse). Si todavía ninguna pantalla lo usa, `replaces` queda vacío y la equivalencia que propones va en `wouldReplace`: es una propuesta para cuando se use, no un reemplazo hecho. Cuando una pantalla lo empiece a usar en lugar de un símbolo, ese símbolo pasa de `wouldReplace` a `replaces` en el mismo cambio. Los dos a la vez no se aceptan.
8. **Actualiza los números escritos a mano.** Ninguna revisión los lee, salvo la prueba; quedan viejos sin aviso:
   - `Packages/AmistadKit/Tests/AmistadCoreTests/IconTests.swift`: `theSetHasNinetyOneIconsAndThirtyFills` cuenta los iconos, los rellenos y los SVG (91, 30 y 121). Cambia los tres números y el nombre de la prueba (con un icono más sin relleno, `theSetHasNinetyTwoIconsAndThirtyFills`).
   - `Design/Icons/README.md`: el primer párrafo (iconos, rellenos y lo que trae cada tanda) y el de los iconos que todavía no usa ninguna pantalla.
   - Este documento: el bloque del principio (los SVG), la sección 1 (los totales y cada familia), las tandas de la sección 2 (y sus decisiones, en la sección 6), el párrafo de la tanda 3 al final de la sección 7 y el comentario de `--lista` en «Requisitos».
   - `docs/ARQUITECTURA.md`, sección «Iconos»: el primer párrafo (iconos, rellenos, SVG y tandas) y el punto de `--check` (los SVG que compara).
9. **Corre, en la raíz del repositorio:**

   ```sh
   python3 Design/Icons/tools/iconos.py --check   # los SVG, idénticos a su geometría; ORDEN; la tabla; las reglas: dice OK
   python3 scripts/generate_icons.py              # el catálogo de las apps, el tipo AmistadIcon y la tabla del README
   python3 scripts/check_icons.py                 # nada se aparta de Design/Icons/
   swift test --package-path Packages/AmistadKit  # entre ellas IconTests, con los números del paso 8
   ```

   Commitea los SVG, la tabla, el programa, lo que escribió `generate_icons.py` y los números del paso 8. La compilación automática corre lo mismo (salvo `revisar.js`).
10. **Úsalo** en las pantallas con su caso (`IconImage(.fullScreen)`) y pasa su símbolo a `replaces` (paso 7), y **actualiza las copias**, como dice la sección 7.

### Las funciones de geo.py que más se usan

Todas trabajan sobre la línea media del trazo y en coordenadas de pantalla (y crece hacia abajo).

| Función | Qué hace |
|---|---|
| `seg(x0, y0, x1, y1)` | Una recta abierta. |
| `rrect(x0, y0, x1, y1, radio)` | Un rectángulo con las cuatro esquinas redondeadas. `rrect4` da un radio por esquina. |
| `rpoly([(x, y, radio), …], closed=True)` | Un polígono con un radio por vértice: 0 deja la esquina viva. Con `closed=False` es una línea quebrada (una flecha, una L). |
| `circle(cx, cy, r)` y `arc_open(cx, cy, r, de°, a°)` | Un círculo y un arco abierto. |
| `forma([(x, y, radio, lado), …])` | Un contorno con lados rectos (`"L"`) o en arco (`("A", flecha)`) y esquinas redondeadas exactas (el libro, el globo). |
| `punto(cx, cy)` | Un punto: un disco lleno de 2.25. |
| `solid(c)` | La silueta llena de un contorno cerrado trazado: su borde exterior, que es lo que lleva el relleno. |
| `c.outline(medio)` | La silueta de un trazo abierto con sus remates redondos: un detalle que en el relleno se vuelve recorte. |
| `boolean(a, b, "diff" \| "union" \| "inter")`, `union_all` | Restas y uniones exactas entre contornos. |
| `clip_stroke(c, [región])` | Corta un trazo donde entra en una región (así se recorta la base de una insignia). |
| `rotate` y `translate` | Giran y mueven contornos sin usar `transform` en el SVG. |

### Un ejemplo real: `guardar`, línea por línea

```python
def marcador():
    """El listón: 12 de ancho, esquinas de abajo agudas (radio 2) y muesca de 5 con radio 1."""
    return rpoly([(6, 22, RA), (6, 4, R), (18, 4, R), (18, 22, RA), (12, 17, r)])


@icon("guardar", "objetos", 3)
def guardar():
    """Marcador (guardar un mensaje); el relleno es «guardado»."""
    m = marcador()
    return dict(stroke=[m], fill=[solid(m)])
```

- **`rpoly([...])`** describe el listón como un polígono de cinco vértices, recorrido así: abajo a la izquierda, arriba a la izquierda, arriba a la derecha, abajo a la derecha y la muesca. Cada vértice lleva su radio.
- **`(6, 4, R)` y `(18, 4, R)`** son las esquinas de arriba, con el radio de las formas de afuera, `R = 3`.
  - Los lados verticales caen en x = 6 y x = 18, y el de arriba en y = 4: rectas en coordenada entera.
  - Mide 12 de ancho, más angosto que el escudo de `protegido` (16), su pariente más cercano.
- **`(6, 22, RA)` y `(18, 22, RA)`** son las esquinas de abajo.
  - El lado va de la esquina a la muesca y forma con el lado vertical un ángulo de unos 50°: es una esquina aguda y lleva `RA = 2`. Con 3 se veía como un pie redondo.
  - El vértice está en y = 22, pero en una esquina tan aguda el redondeo de radio 2 sube mucho la orilla: con el trazo, el icono termina en y = 20.6. Por eso el listón empieza en y = 4 y no en 3: así queda centrado (−0.14) y no corrido hacia arriba.
- **`(12, 17, r)`** es la muesca, 5 arriba de las puntas, con el radio de detalle `r = 1`, porque es una esquina hacia adentro.
- **`dict(stroke=[m], ...)`** dice qué se traza con 1.75.
- **`fill=[solid(m)]`** es el relleno: la silueta exterior del mismo contorno, desplazada medio trazo hacia afuera, sin recortes. El listón lleno dice «guardado».
- **`@icon("guardar", "objetos", 3)`** registra el icono con su nombre, su familia y su tanda.
- **Después:** se agregó `"guardar"` a `ORDEN`, en el bloque de objetos, junto a `libro`. Se generó con `--solo guardar` y se miró junto a `protegido`, `compartir` y `series` (sus vecinos en la pantalla del mensaje). Se corrieron las comprobaciones (`--comprobar --solo guardar protegido compartir series`): área viva 5.125–18.875 × 3.125–20.6; tinta de 92 px² contra 109 de `protegido` y 105 de `compartir` (`series`, una tarjeta con dos orillas, pesa 136); relleno sin píxeles fuera e igual con las dos reglas. Al final se agregó su renglón a `Design/Icons/icons.json` (caso `save`, tanda 3; ninguna pantalla lo usa todavía, así que `bookmark` y `bookmark.fill` van en `wouldReplace`) y se corrieron `generate_icons.py` y `check_icons.py`.

## 6. Decisiones que conviene recordar

**Tanda 1**

- **Grupos es un techo sobre tres personas,** no una casa con gente adentro. Dentro de una casa no caben dos personas legibles a 24 px, y dos cabezas a la misma altura bajo un techo se leen como cara (se probaron unas 20 composiciones). El techo cubre solo a la persona de en medio, porque el techo de `inicio` chocaba con las cabezas de los lados.
- **Personas y familia son bustos cerrados que comparten pared.** Con cuerpos en arco abierto, dos personas juntas formaban cara. En el relleno, los tres cuerpos de `familia` se funden en uno: «juntos».
- **El megáfono de Avisos va inclinado 12°:** derecho, a 24 px el relleno se leía como un pulgar hacia abajo. Lleva asa; sin ella se leía como bocina de audio.
- **La mano de Soy nuevo** va inclinada 12° para que salude, sin rayitas de movimiento (serían adorno).
- **Dar** es una mano de lado con la palma arriba y el corazón encima. El pulgar es un dedo (un tubo de 3.5 con punta redonda) y la manga es una recta.
- **Boletos:**
  - las muescas van a los lados (arriba y abajo se leía como dos cajas);
  - mide 14 de alto para igualar su peso al de los demás.
- **Mensajes es la Biblia de pie con el canto de las hojas** y el triángulo de reproducir. Lo que dice «libro» es el lomo o el canto: sin él, el libro abierto se leía como bandera o globo de diálogo.

**Tanda 2**

- **La insignia va arriba a la derecha:** abajo rompía la campana. Como arriba se lleva media cabeza, «persona con más» lleva un más chico al lado y «sesión terminada» usa `salir`.
- **La linterna va a 45°;** derecha se leía como copa o embudo. La apagada y la encendida ocupan el mismo lugar (al prenderla solo aparecen los rayos), para que el botón no salte.
- **`billete` no admite el trazo grueso:** con 2.25, el aire entre el círculo y el marco baja a 1.25. Solo va con 1.75. Lo mismo pasa con `credencial`, `interruptor`, `sol` y las insignias.
- **Formas:**
  - el reloj de arena tiene lados rectos hasta el cuello (con tramos verticales parecía carrete);
  - el escudo de `protegido` tiene lados rectos (con radio 6 parecía púa de guitarra);
  - `series` es la tarjeta con dos orillas encima (con la de atrás unida se leía como maletín).
- **`enlace` es una cadena horizontal,** no la píldora con raya de antes, que chocaba con el interruptor.
- **`tres-puntos` va sin círculo** y `menu` no tiene relleno.

**Tanda 3**

- **La casa del marcador del mapa de un grupo usa `inicio`.** Es la misma casa, y en el marcador se entiende como «se reúnen en una casa». Una segunda casa casi igual obligaría a preguntarse cuál es cuál. `lugar` sobra: el marcador ya es el lugar, y diría «aquí exactamente» donde el texto dice «zona aproximada, no domicilio».
- **`libro` es un libro abierto con lomo,** la geometría de la variante del Mensajes que no se eligió, sin el triángulo. Cerrado se confundía con `mensajes`.
- **`caja` es la caja de ofrendas con el corazón de `dar` al frente.** Con una ranura en la tapa se leía como caja de archivo, y con el corazón encima de la caja, como una persona.
- **`terminal`:**
  - es el aparato de pie con una raya de pantalla y cuatro teclas;
  - la pantalla como rectángulo tenía un hueco que se cerraba a 20 px;
  - con la tarjeta metida arriba se leía como candado.
- **`lista`:** los puntos van en x = 4.5. En x = 4.25 se repartían entre dos columnas de píxeles y a 17 px se desvanecían. Los renglones empiezan en 9 para que a 20 px los puntos no se peguen.
- **`abrir-fuera`** es la flecha diagonal sola, con la punta del largo de la de las flechas. Con la caja se parecía a `compartir`.
- **`pantalla-completa`** son dos flechas a las esquinas. Cuatro esquinas eran el visor de `escanear`.
- **`celular` y `vibrar`** comparten el cuerpo de 10 × 18: el celular angosto deja lugar para las rayas.
- **`guardar` es el único nuevo con relleno.**

**Los más flojos, por si alguien los retoma**

- **`grupos`** es el más cargado (techo, tres cabezas y tres hombros). A 16 px se empasta, y sus cabezas quedan a 1.33 del techo.
- **`escanear`, relleno:** casi igual al contorno, porque solo se cierran los cuadros.
- **La mano de `soy-nuevo`, relleno:** a 1× las ranuras inclinadas se suavizan. En los teléfonos (2× y 3×) se ven bien.
- **`familia`:** la cabeza del niño queda a 0.90 del hombro de un adulto (medido al juntar el programa de las tres tandas).
- **La linterna apagada** se ve chica y corrida para quedar en el mismo lugar que la encendida.
- **`eventos-hecho` y `vencido`:** la insignia se lleva parte del dibujo, y la equis de `vencido` se lee desde 24 px a 1×.
- **`sin-conexion`** es asimétrico, y el arco chico desaparece. **`mantenimiento`** pesa menos que el resto.
- **`billete`** podría leerse como cámara fuera de contexto. **`informacion` y `error`** solo se distinguen por la marca (es lo normal).
- **`terminal`** se lee como calculadora y comparte el marco de `formularios`: es uno de los dos pares más parecidos de los nuevos a 20 px (0.96; el otro es `cancelar` con `reproducir-circulo`). Nunca van juntos.
- **`idioma`** es el nuevo más pesado (183 px² contra 105–120 de sus vecinos): un globo necesita aro, meridiano y ecuador.
- **`caja`** pesa también de más (162), y a 17 px el corazón se empasta.

## 7. Dónde vive cada copia y qué hay que actualizar

**La fuente es `Design/Icons/`, en el repositorio de las apps de iPhone:** la geometría (`tools/`), los SVG y la tabla (`icons.json`). Aquí se cambia un icono, nunca en las copias. Las demás copias llevan los mismos SVG, sin cambios.

- **Las apps de iPhone**, en este mismo repositorio:
  - `scripts/generate_icons.py` escribe a partir de `Design/Icons/` el catálogo de imágenes de `AmistadDesign`, el tipo `AmistadIcon` y la tabla del README de `Design/Icons/`;
  - `scripts/check_icons.py` corre en la compilación automática y falla si el código nombra un símbolo del sistema o si catálogo y SVG no coinciden;
  - `Design/Icons/tools/iconos.py --check` corre también ahí y falla si un SVG no es lo que dibuja su geometría.
- **El sistema de diseño.** Lleva los SVG en `assets/Icons/` y la ficha de iconos en su README: reglas, tabla de significados y equivalencias con los símbolos del sistema. Sus componentes (barra de pestañas, filas, botones de icono) los usan en línea.
- **Android** importa los mismos SVG como Vector Drawable. El relleno da lo mismo con `nonZero` que con `evenOdd`.
- **El panel** lleva los SVG en línea en sus pantallas. `panel.css` define el trazo por contexto (la tabla de la sección 3) y la regla para los rellenos: `svg.ico-relleno { fill: currentColor; stroke: none; }`.

**Cuando el juego cambia:**

1. Cambia la geometría en `Design/Icons/tools/iconos.py`, vuelve a generar y actualiza `Design/Icons/icons.json` y los números escritos a mano (sección 5, pasos 7 y 8).
2. Corre `iconos.py --check`, `scripts/generate_icons.py`, `scripts/check_icons.py` y `swift test`, y commitea. Después cambia en las pantallas lo que use el icono nuevo.
3. Copia los SVG nuevos o cambiados a `assets/Icons/` del sistema de diseño y actualiza su ficha: el número de iconos, la tabla de significados y la lista de lo que todavía no tiene icono.
4. En el panel, pega el SVG en línea donde se use, sin `width` ni `height`, porque el tamaño lo pone la hoja de estilo.
5. Si cambia una regla (el trazo, un radio, la insignia), cámbiala aquí y en las fichas del sistema de diseño y de las apps.

**Los 16 iconos de la tanda 3** ya están en `Design/Icons/`, en el catálogo y en `AmistadIcon`, pero todavía no los usa ninguna pantalla de iPhone, ni el sistema de diseño ni el panel. Dónde va cada uno lo dice su `uses` en `icons.json` y su significado; la casa del marcador del mapa de un grupo usa `inicio`.

## Requisitos

- **Para dibujar y comprobar:** Python 3.9 o más nuevo, solo con la biblioteca estándar. La compilación automática del repositorio corre `--self-test` y `--check` con 3.9; también se probó con 3.11, 3.12 y 3.13.
- **Para las hojas y las pruebas por píxel:** Node 18 o más nuevo y Playwright con Chromium, con la letra Inter instalada para los textos de las hojas.

```sh
python3 Design/Icons/tools/iconos.py            # vuelve a escribir los SVG de Design/Icons/
python3 Design/Icons/tools/iconos.py --check    # compara byte por byte y comprueba; debe decir OK
python3 Design/Icons/tools/iconos.py --self-test  # que --check detecte lo que debe, en una carpeta temporal
python3 Design/Icons/tools/iconos.py --help     # las opciones; una que no conoce es un error (sale con 2, no escribe)
python3 Design/Icons/tools/iconos.py --lista    # los 91, con su familia, su tanda y si tienen relleno
node Design/Icons/tools/revisar.js hojas        # tools/revision/rejilla-8x.png y tools/revision/tamano-real.png
node Design/Icons/tools/revisar.js pixeles      # pruebas con el suavizado de Chromium
node Design/Icons/tools/revisar.js hoja         # tools/revision/hoja.png
```
