"""Iconografía de Amistad SLW: un solo programa dibuja el juego completo desde la geometría.

Cada icono es geometría exacta (rectas y arcos de círculo) calculada con geo.py. Nada se traza a ojo.

Vive en Design/Icons/tools/ y escribe en Design/Icons/ (la carpeta de arriba), donde están los SVG y la tabla
del juego, icons.json. Uso (Python 3.9 o más nuevo, solo la biblioteca estándar; desde cualquier carpeta):

  python3 iconos.py                  escribe en Design/Icons/ todos los iconos (borra antes los .svg que haya)
  python3 iconos.py --check          dibuja todo en memoria y lo compara byte por byte con los SVG de Design/Icons/;
                                     revisa que Design/Icons/icons.json describa exactamente el juego (familia, tanda,
                                     relleno, significado, usos); corre las comprobaciones. Sale con 1 si algo falla.
                                     La compilación automática del repositorio lo corre con Python 3.9.
  python3 iconos.py --comprobar      solo las comprobaciones, con la tabla por icono
  python3 iconos.py --solo n1 n2     con cualquiera de los anteriores: solo esos iconos (al escribir no borra)
  python3 iconos.py --tanda 3        igual, solo los de una tanda (1, 2, 3…)
  python3 iconos.py --svg CARPETA    escribe o compara contra otra carpeta
  python3 iconos.py --lista          nombre, familia, tanda y si lleva relleno
  python3 iconos.py --manifiesto     JSON con los SVG y los datos que usa revisar.js (las hojas con navegador)
  python3 iconos.py --self-test      prueba que --check detecta lo que debe, en una carpeta temporal (no toca
                                     Design/Icons/); también la corre la compilación automática
  python3 iconos.py --help           esta ayuda

Solo acepta esos argumentos: uno que no conoce (un `--chek` mal escrito) es un error, sale con 2 y no escribe nada.

Reglas (con números en README.md, en esta carpeta): lienzo 24, área viva 20 (de 2 a 22); trazo W = 1.75 con remates y
uniones redondos; rectas horizontales y verticales en coordenada entera; radio R = 3 en las formas de
afuera, r = 1 en los detalles y RA = 2 en esquinas agudas (60° o menos); al menos G = 1.5 de aire entre
piezas sueltas (3.75 de línea media a línea media en señales y estados, para aguantar el trazo de 2.25).
Contorno: `fill="none" stroke="currentColor"`. Relleno: un solo `<path fill-rule="evenodd">` cuyos huecos
van en sentido contrario a la forma que los contiene (así `evenodd` y `nonzero` dan lo mismo).

Cada icono es una función que devuelve un dict:
  stroke       contornos (línea media) que se trazan con W
  fills_solid  piezas llenas dentro del contorno (un punto, el día marcado de eventos)
  badge        la insignia: disco lleno con su marca recortada (ver `insignia`)
  fill         las piezas del relleno; si falta, el icono no tiene versión rellena
  silueta      solo para comprobar el relleno: contornos que cierran un aro abierto (bitacora)
"""

import json
import math
import os
import sys
import xml.etree.ElementTree as ET

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
sys.dont_write_bytecode = True  # sin __pycache__ junto a las herramientas
from geo import *  # noqa: E402,F401,F403

W = 1.75  # trazo
H = W / 2  # medio trazo
R = 3  # radio de las formas de afuera (en la línea media)
r = 1  # radio de los detalles
G = 1.5  # aire mínimo entre piezas sueltas (de borde a borde)
RA = 2  # radio en esquinas agudas (60° o menos): con 3 el triángulo se vuelve redondo
WMAX = 2.25  # el trazo más grueso que usa el panel (botones, regreso, error, cerrar sesión)
DOT = 1.125  # un punto es un disco lleno de radio 1.125 (mide 2.25, el trazo más grueso del panel)
DOT3 = 1.25  # los tres puntos, solos, un poco más grandes

ICONS = {}  # nombre -> función
FAMILIA = {}  # nombre -> "areas" | "senales" | "estado" | "objetos"
TANDA = {}  # nombre -> 1, 2, 3… (Mensajes es de la tanda 1, rehecho: la variante C); un icono nuevo va en una tanda nueva

FAMILIAS = [("areas", "Áreas y destinos"), ("senales", "Señales de interfaz"), ("estado", "Estado"),
            ("objetos", "Objetos y acciones")]


def icon(name, familia, tanda):
    def deco(fn):
        assert name not in ICONS, name
        ICONS[name] = fn
        FAMILIA[name] = familia
        TANDA[name] = tanda
        return fn

    return deco


def bbox(c):
    """Caja del trazo (línea media más medio grosor)."""
    p = sample(c, 0.02) + ([c.segs[-1].end()] if not c.closed else [])
    xs, ys = [q[0] for q in p], [q[1] for q in p]
    return min(xs) - H, min(ys) - H, max(xs) + H, max(ys) + H


def solid(c):
    """Silueta llena de un contorno cerrado trazado: su borde exterior."""
    return c.cw().offset(H)


def punto(cx, cy, k=DOT):
    """Un punto: disco lleno. En el relleno, el mismo disco se vuelve hueco."""
    return circle(cx, cy, k)


def centrar(contours, eje="xy"):
    """Desplazamiento que centra la caja de trazo de unos contornos en 12 (redondeado a 0.25)."""
    bb = [bbox(c) for c in contours]
    x0, y0 = min(b[0] for b in bb), min(b[1] for b in bb)
    x1, y1 = max(b[2] for b in bb), max(b[3] for b in bb)
    dx = round((12 - (x0 + x1) / 2) * 4) / 4 if "x" in eje else 0
    dy = round((12 - (y0 + y1) / 2) * 4) / 4 if "y" in eje else 0
    return dx, dy


def mover(cs, dx, dy):
    return [translate(c, dx, dy) for c in cs]


# =====================================================================================================
# Tanda 1 (16 iconos): áreas y destinos. Mensajes es la versión rehecha (variante C).
# =====================================================================================================


@icon("inicio", "areas", 1)
def inicio():
    casa = rpoly([(4, 20, R), (4, 10, R), (12, 3, r), (20, 10, R), (20, 20, R), (15, 20, r), (15, 13, 3), (9, 13, 3), (9, 20, r)])
    return dict(stroke=[casa], fill=[solid(casa)])


@icon("eventos", "areas", 1)
def eventos():
    hoja = rrect(4, 5, 20, 20, R)
    tope = seg(4, 10, 20, 10)
    a1, a2 = seg(8, 3, 8, 7), seg(16, 3, 16, 7)
    marca = rrect(13, 13, 17, 17, r)
    out = solid(hoja)
    banda = boolean(out, rrect(1, 10 - H, 23, 23, 0), "diff")[0]
    cuerpo = boolean(out, rrect(1, 1, 23, 10 + H, 0), "diff")[0]
    banda = union_all(banda, a1.outline(H), a2.outline(H))[0]
    return dict(stroke=[hoja, tope, a1, a2], fills_solid=[marca], fill=[banda, cuerpo, marca.cw()])


@icon("boletos", "areas", 1)
def boletos():
    b = rpoly([(3, 5, R), (21, 5, R), (21, 10, 0), (19, 10, 2), (19, 14, 2), (21, 14, 0), (21, 19, R),
               (3, 19, R), (3, 14, 0), (5, 14, 2), (5, 10, 2), (3, 10, 0)])
    corte = [seg(15, 8.5, 15, 10), seg(15, 14, 15, 15.5)]
    return dict(stroke=[b] + corte, fill=[solid(b)] + [c.outline(H) for c in corte])


@icon("avisos", "areas", 1)
def avisos():
    """Megáfono inclinado 12° hacia arriba (así el relleno no se lee como un pulgar abajo)."""
    cuerpo = rpoly([(3, 8, r), (8, 8, 0), (20, 4, R), (20, 18, R), (8, 14, 0), (3, 14, r)])
    junta = seg(8, 8, 8, 14)
    asa = seg(10.5, 14 + 2.5 / 3, 9.5, 19)
    parts = [rotate(p, -12, (12, 12)) for p in (cuerpo, junta, asa)]
    bb = [bbox(p) for p in parts]
    dx = 12 - (min(b[0] for b in bb) + max(b[2] for b in bb)) / 2
    dy = 12 - (min(b[1] for b in bb) + max(b[3] for b in bb)) / 2
    cuerpo, junta, asa = [translate(p, round(dx, 2), round(dy, 2)) for p in parts]
    j = junta.segs[0]
    dv = norm(sub(j.p1, j.p0))
    corte = seg(j.p0[0] - dv[0] * 4, j.p0[1] - dv[1] * 4, j.p1[0] + dv[0] * 4, j.p1[1] + dv[1] * 4).outline(H)
    piezas = sorted(boolean(solid(cuerpo), corte, "diff"), key=lambda c: -abs(c.area()))
    bocina = union_all(piezas[0], asa.outline(H))[0]
    return dict(stroke=[cuerpo, junta, asa], fill=[bocina] + piezas[1:])


@icon("formularios", "areas", 1)
def formularios():
    hoja = rrect(5, 3, 19, 21, R)
    l1, l2 = seg(9, 7, 15, 7), seg(9, 11, 13, 11)
    pal = rpoly([(9, 15.5, 0), (11, 17.5, 0), (15, 13.5, 0)], closed=False)
    return dict(stroke=[hoja, l1, l2, pal], fill=[solid(hoja), l1.outline(H), l2.outline(H), pal.outline(H)])


def bustos(partes, base):
    """Silueta de varios bustos hombro con hombro. partes: [(x0, x1, top, rt), ...] contiguas.

    Entre dos bustos la silueta baja por la pared común hasta donde arranca el hombro del más bajo.
    """
    pts = [(partes[0][0], base, r)]
    for i, (x0, x1, top, rt) in enumerate(partes):
        pts += [(x0, top, rt), (x1, top, rt)]
        if i < len(partes) - 1:
            _, _, ntop, nrt = partes[i + 1]
            pts += [(x1, max(top + rt, ntop + nrt), 0)]
    pts += [(partes[-1][1], base, r)]
    return rpoly(pts)


def bustos_solid(partes, base):
    """Silueta llena de los bustos: unión exacta de cada busto relleno (sin cúspides que desplazar)."""
    return union_all(*[solid(rrect4(x0, top, x1, base, rt, rt, r, r)) for x0, x1, top, rt in partes])


@icon("grupos", "areas", 1)
def grupos():
    """Un techo sobre tres personas (no una casa con gente adentro: a 24 px no caben, y dos cabezas
    a la misma altura bajo un techo se leen como cara)."""
    techo = rpoly([(6, 7.375, 0), (12, 3, r), (18, 7.375, 0)], closed=False)
    cs = [circle(5.75, 13, 1.75), circle(12, 10.25, 2), circle(18.25, 13, 1.75)]
    partes = [(3, 9, 18, 2), (9, 15, 15.5, 2.75), (15, 21, 18, 2)]
    sil = bustos(partes, 21)
    return dict(stroke=[techo] + cs + [sil], fill=[techo.outline(H)] + [solid(c) for c in cs] + bustos_solid(partes, 21))


@icon("contenido", "areas", 1)
def contenido():
    marco = rrect(4, 4, 20, 20, R)
    blq = rrect(7, 7, 17, 11, r)
    l1, l2 = seg(7, 14, 17, 14), seg(7, 17, 12, 17)
    return dict(stroke=[marco, blq, l1, l2], fill=[solid(marco), solid(blq), l1.outline(H), l2.outline(H)])


def triangulo_play(x, y0, y1, punta, rr=r):
    """Triángulo de reproducir: lado vertical en x (de y0 a y1), punta a la derecha en x = punta."""
    return rpoly([(x, y0, rr), (punta, (y0 + y1) / 2, rr), (x, y1, rr)])


def partir(sil, recorte):
    """Silueta llena partida por un recorte que la atraviesa de lado a lado."""
    return [c for c in boolean(sil, recorte, "diff") if abs(c.area()) > 0.05]


@icon("mensajes", "areas", 1)
def mensajes():
    """La Biblia con el canto de las hojas (variante C del pulido, la que eligió el dueño): la esquina de
    abajo a la izquierda es medio círculo de radio 2 (el canto enrollado) y una recta en y = 17 separa
    hojas y tapa. Triángulo de reproducir trazado en la tapa. Relleno: la recta de las hojas es un recorte
    que sale por la derecha."""
    sil = forma([(5, 19, 0, "L"), (5, 3, R, "L"), (19, 3, R, "L"), (19, 21, R, "L"), (7, 21, 0, ("A", 2 - math.sqrt(2)))])
    hojas = Contour([Arc((7, 19), 2, math.pi, 1.5 * math.pi, 1), Line((7, 17), (19, 17))], False)
    t = triangulo_play(10, 7, 13, 15.5)
    return dict(stroke=[sil, hojas, t], fill=partir(solid(sil), seg(7, 17, 21, 17).outline(H)) + [solid(t)])


@icon("personas", "areas", 1)
def personas():
    cab = circle(12, 7.25, 3.5)
    cpo = rrect4(5, 14, 19, 20, 5, 5, r, r)
    return dict(stroke=[cab, cpo], fill=[solid(cab), solid(cpo)])


@icon("familia", "areas", 1)
def familia():
    """Dos adultos y un niño hombro con hombro: bustos cerrados que comparten pared."""
    ca, cb, cn = circle(6, 6.75, 2.25), circle(18, 6.75, 2.25), circle(12, 10.75, 1.75)
    partes = [(3, 9, 12.25, 2.75), (9, 15, 15.75, 2.75), (15, 21, 12.25, 2.75)]
    sil = bustos(partes, 20)
    paredes = [seg(9, 18.5, 9, 20), seg(15, 18.5, 15, 20)]
    return dict(stroke=[ca, cb, cn, sil] + paredes, fill=[solid(ca), solid(cb), solid(cn)] + bustos_solid(partes, 20))


@icon("bitacora", "areas", 1)
def bitacora():
    c = (13, 12)
    aro = arc_open(c[0], c[1], 7.5, 180, 140, 1)
    punta = rpoly([(3, 9.5, 0), (5.5, 12, 0), (8, 9.5, 0)], closed=False)
    ag = rpoly([(13, 9, 0), (13, 12, 0), (15, 13.25, 0)], closed=False)
    borde = union_all(aro.outline(H), punta.outline(H))[0]
    # la carátula se aparta 1.5 del aro y también del brazo de la flecha que entra al círculo
    cara = boolean(circle(c[0], c[1], 7.5 - H - G), punta.outline(H + G), "diff")
    cara = max(cara, key=lambda x: abs(x.area()))
    # silueta: para comprobar el relleno, el aro abierto se toma cerrado (la carátula queda adentro)
    return dict(stroke=[aro, punta, ag], fill=[borde, cara, ag.outline(H)], silueta=[circle(c[0], c[1], 7.5)])


@icon("ajustes", "areas", 1)
def ajustes():
    k = 2.5
    trazo = [seg(3, 8, 15 - k, 8), circle(15, 8, k), seg(15 + k, 8, 21, 8),
             seg(3, 16, 9 - k, 16), circle(9, 16, k), seg(9 + k, 16, 21, 16)]
    f1 = union_all(capsule(3, 8, 21, 8, H), circle(15, 8, k + H))[0]
    f2 = union_all(capsule(3, 16, 21, 16, H), circle(9, 16, k + H))[0]
    return dict(stroke=trazo, fill=[f1, f2])


def heart(cx, top, s, tip=r):
    """Corazón geométrico: cuadrado de lado s girado 45° con dos semicírculos. top = y de la muesca."""
    q = s / 2
    k = s / math.sqrt(2)
    u = 1 / math.sqrt(2)
    T, L, Rt, B = (cx, top), (cx - k, top + k), (cx + k, top + k), (cx, top + 2 * k)
    Lp, Tp = (L[0] - u * q, L[1] - u * q), (T[0] - u * q, T[1] - u * q)
    Tpp, Rp = (T[0] + u * q, T[1] - u * q), (Rt[0] + u * q, Rt[1] - u * q)
    return rpoly([(B[0], B[1], tip), (Lp[0], Lp[1], q), (Tp[0], Tp[1], q), (T[0], T[1], 0), (Tpp[0], Tpp[1], q), (Rp[0], Rp[1], q)])


def mano_dar(tw=3.5, ang=50, base=(9.75, 15), L=4.75):
    """Mano con la palma hacia arriba. El pulgar es un dedo: tubo de ancho tw con punta de medio círculo."""
    k = tw / 2
    a = math.radians(ang)
    u = (math.cos(a), -math.sin(a))  # eje del pulgar, hacia arriba a la derecha
    lf = (u[1], -u[0])  # izquierda de la marcha
    Tp = (base[0] + L * u[0], base[1] + L * u[1])
    o0 = (base[0] + k * lf[0], base[1] + k * lf[1])
    c1 = (Tp[0] + k * lf[0], Tp[1] + k * lf[1])
    c2 = (Tp[0] - k * lf[0], Tp[1] - k * lf[1])
    t = (15 - c2[1]) / (-u[1])
    muesca = (c2[0] - u[0] * t, 15)  # la pared interior del pulgar llega al borde de los dedos
    t2 = (14 - o0[1]) / (-u[1])
    xb = o0[0] - u[0] * t2  # la pared exterior llega al borde de la palma
    return rpoly([(6, 14, r), (xb, 14, 0), (c1[0], c1[1], k), (c2[0], c2[1], k), (muesca[0], muesca[1], 0),
                  (19.25, 15, 1.75), (19.25, 18.5, 1.75), (6, 20.5, r)])


@icon("dar", "areas", 1)
def dar():
    cor = heart(16, 3.75, 4.6)
    mano = mano_dar(3.5, 50, (9.75, 15), 4.25)
    puno = seg(3, 13, 3, 21)
    return dict(stroke=[cor, mano, puno], fill=[solid(cor), solid(mano), puno.outline(H)])


DEDOS_X = [7, 10.5, 14, 17.5, 21]  # paredes: dedos de 3.5
DEDOS_TOP = [6.5, 4.5, 5.5, 8]
RANURA = 12.5  # donde terminan las ranuras entre dedos


def _pulgar():
    u = 1 / math.sqrt(2)
    b = (3, 16)
    c = (b[0] + 3.5 * u, b[1] - 3.5 * u)
    return b, c, (7, c[1] + (7 - c[0]))


def mano_abierta():
    """Línea media de la mano abierta (palma al frente): cuatro dedos de 3.5 y el pulgar a 45°."""
    k = 1.75
    b, c, notch = _pulgar()
    pts = [(8, 21, 0), (b[0], b[1], k), (c[0], c[1], k), (notch[0], notch[1], 0)]
    for i in range(4):
        x0, x1, yt = DEDOS_X[i], DEDOS_X[i + 1], DEDOS_TOP[i]
        pts += [(x0, yt, k), (x1, yt, k)]
        if i < 3:
            pts += [(x1, RANURA, 0)]
    pts += [(21, 16, 5), (16, 21, 0)]
    return rpoly(pts)


RANURA_LLENA = 1.0  # en el relleno los dedos se separan con una ranura más fina que el trazo


def mano_abierta_llena():
    """Silueta llena exacta: palma y pulgar, más cuatro dedos iguales con punta redonda propia.

    Los dedos ocupan lo mismo que en el contorno (de borde exterior a borde exterior) y se separan con
    ranuras de RANURA_LLENA; la ranura baja hasta el borde de la palma.
    """
    k = 1.75
    b, c, notch = _pulgar()
    g = RANURA_LLENA
    e = 0.002  # el lado derecho de la palma queda 0.002 adentro del meñique: la unión no tiene bordes encimados
    palma = rpoly([(8, 21, 0), (b[0], b[1], k), (c[0], c[1], k), (notch[0], notch[1], 0), (21 - e, RANURA + H, 0),
                   (21 - e, 16, 5), (16, 21, 0)])
    piezas = [solid(palma)]
    ko = k + H  # radio exterior de la punta en el contorno
    q = (k * 2 - g) / 2  # radio de la punta de un dedo del medio
    for i in range(4):
        x0, x1, top = DEDOS_X[i], DEDOS_X[i + 1], DEDOS_TOP[i] - H
        a = x0 - H if i == 0 else x0 + g / 2
        bx = x1 + H if i == 3 else x1 - g / 2
        rl = ko if i == 0 else q  # el lado libre conserva el arco del contorno
        rr = ko if i == 3 else q
        fondo = 13.9 if i == 3 else 16  # el meñique no pasa de donde la palma empieza a curvarse
        piezas.append(rrect4(a, top, bx, fondo, rl, rr, 0, 0))
    sil = union_all(*piezas)
    return [p for p in sil if abs(p.area()) > 0.05]  # sin astillas


@icon("soy-nuevo", "areas", 1)
def soy_nuevo():
    """La mano abierta inclinada 12° para que salude (sin rayitas de movimiento)."""
    h = rotate(mano_abierta(), -12, (14, 21))
    x0, y0, x1, y1 = bbox(h)
    dx, dy = round(12 - (x0 + x1) / 2, 2), round(12 - (y0 + y1) / 2, 2)
    h = translate(h, dx, dy)
    llena = [translate(rotate(p, -12, (14, 21)), dx, dy) for p in mano_abierta_llena()]
    return dict(stroke=[h], fill=llena)


@icon("en-vivo", "areas", 1)
def en_vivo():
    ondas = [arc_open(12, 12, 5.5, -40, 40), arc_open(12, 12, 5.5, 140, 220), arc_open(12, 12, 9, -40, 40), arc_open(12, 12, 9, 140, 220)]
    return dict(stroke=[circle(12, 12, 2)] + ondas, fill=[circle(12, 12, 2 + H)] + [o.outline(H) for o in ondas])


@icon("escanear", "areas", 1)
def escanear():
    esq = [rpoly([(4, 9, 0), (4, 4, R), (9, 4, 0)], False), rpoly([(15, 4, 0), (20, 4, R), (20, 9, 0)], False),
           rpoly([(20, 15, 0), (20, 20, R), (15, 20, 0)], False), rpoly([(9, 20, 0), (4, 20, R), (4, 15, 0)], False)]
    cod = [rrect(8, 8, 11, 11, r), rrect(13, 8, 16, 11, r), rrect(8, 13, 11, 16, r)]
    mod = rrect(13, 13, 16, 16, r)
    return dict(stroke=esq + cod, fills_solid=[solid(mod)],
                fill=[e.outline(H) for e in esq] + [solid(c) for c in cod] + [solid(mod)])


# =====================================================================================================
# Tanda 2 (59 iconos): señales de interfaz, estado y objetos para el panel y las dos apps.
# =====================================================================================================

# ---- señales de interfaz (solo contorno)


@icon("mas", "senales", 2)
def mas():
    return dict(stroke=[seg(12, 5, 12, 19), seg(5, 12, 19, 12)])


@icon("cerrar", "senales", 2)
def cerrar():
    return dict(stroke=[seg(6, 6, 18, 18), seg(18, 6, 6, 18)])


@icon("palomita", "senales", 2)
def palomita():
    return dict(stroke=[rpoly([(5, 12.5, 0), (9.5, 17, 0), (19, 7.5, 0)], closed=False)])


def flecha(rot):
    """Flecha hacia arriba (rot=0) girada en múltiplos de 90°: asta de 14 y punta de 6 + 6."""
    asta = seg(12, 19, 12, 5)
    punta = rpoly([(6, 11, 0), (12, 5, 0), (18, 11, 0)], closed=False)
    return dict(stroke=[rotate(asta, rot), rotate(punta, rot)])


@icon("flecha-arriba", "senales", 2)
def flecha_arriba():
    return flecha(0)


@icon("flecha-abajo", "senales", 2)
def flecha_abajo():
    return flecha(180)


@icon("flecha-izquierda", "senales", 2)
def flecha_izquierda():
    return flecha(-90)


@icon("flecha-derecha", "senales", 2)
def flecha_derecha():
    return flecha(90)


def galon(rot):
    return dict(stroke=[rotate(rpoly([(6, 9, 0), (12, 15, 0), (18, 9, 0)], closed=False), rot)])


@icon("galon-abajo", "senales", 2)
def galon_abajo():
    return galon(0)


@icon("galon-izquierda", "senales", 2)
def galon_izquierda():
    return galon(90)


@icon("galon-derecha", "senales", 2)
def galon_derecha():
    return galon(-90)


@icon("tres-puntos", "senales", 2)
def tres_puntos():
    return dict(stroke=[], fills_solid=[punto(5, 12, DOT3), punto(12, 12, DOT3), punto(19, 12, DOT3)])


@icon("menu", "senales", 2)
def menu():
    return dict(stroke=[seg(4, 7, 20, 7), seg(4, 12, 20, 12), seg(4, 17, 20, 17)])


@icon("buscar", "senales", 2)
def buscar():
    c, k = (10.5, 10.5), 6.5
    a = math.radians(45)
    p = (c[0] + k * math.cos(a), c[1] + k * math.sin(a))
    return dict(stroke=[circle(c[0], c[1], k), seg(p[0], p[1], 20, 20)])


@icon("filtrar", "senales", 2)
def filtrar():
    return dict(stroke=[seg(4, 7, 20, 7), seg(7, 12, 17, 12), seg(10, 17, 14, 17)])


BANDEJA = rpoly([(5, 14, 0), (5, 20, R), (19, 20, R), (19, 14, 0)], closed=False)


@icon("subir", "senales", 2)
def subir():
    return dict(stroke=[seg(12, 16, 12, 4), rpoly([(8, 8, 0), (12, 4, 0), (16, 8, 0)], closed=False), BANDEJA])


@icon("descargar", "senales", 2)
def descargar():
    return dict(stroke=[seg(12, 4, 12, 15), rpoly([(8, 11, 0), (12, 15, 0), (16, 11, 0)], closed=False), BANDEJA])


@icon("compartir", "senales", 2)
def compartir():
    caja = rpoly([(8, 10, 0), (5, 10, R), (5, 21, R), (19, 21, R), (19, 10, R), (16, 10, 0)], closed=False)
    return dict(stroke=[caja, seg(12, 15, 12, 3), rpoly([(8.5, 6.5, 0), (12, 3, 0), (15.5, 6.5, 0)], closed=False)])


@icon("recargar", "senales", 2)
def recargar():
    """Flecha en círculo, sentido del reloj. La punta es una escuadra recta (brazos en píxel entero)."""
    k = 11 / math.sqrt(2)  # el arco termina en (17.5, 6.5) y sigue recto hasta la punta (20, 9)
    c = (12, 12)
    arco = Contour([Arc(c, k, math.radians(25), math.radians(315), 1), Line((17.5, 6.5), (20, 9))], False)
    punta = rpoly([(20, 4.5, 0), (20, 9, 0), (15.5, 9, 0)], closed=False)
    return dict(stroke=[arco, punta])


@icon("intercambiar", "senales", 2)
def intercambiar():
    return dict(stroke=[seg(5, 7, 20, 7), rpoly([(16, 3, 0), (20, 7, 0), (16, 11, 0)], closed=False),
                        seg(19, 17, 4, 17), rpoly([(8, 13, 0), (4, 17, 0), (8, 21, 0)], closed=False)])


@icon("enviar", "senales", 2)
def enviar():
    avion = rpoly([(20.5, 3.5, 0), (14, 20.5, r), (10.5, 13.5, 0), (3.5, 10, r)])
    pliegue = seg(20.5, 3.5, 10.5, 13.5)
    dx, dy = centrar([avion])
    return dict(stroke=mover([avion, pliegue], dx, dy))


@icon("salir", "senales", 2)
def salir():
    puerta = rpoly([(14, 4, 0), (20, 4, R), (20, 20, R), (14, 20, 0)], closed=False)
    return dict(stroke=[puerta, seg(16, 12, 5, 12), rpoly([(9, 8, 0), (5, 12, 0), (9, 16, 0)], closed=False)])


# ---- estado

CHECK_CIRCULO = rpoly([(8, 12, 0), (11, 15, 0), (16.25, 9.75, 0)], closed=False)


@icon("hecho", "estado", 2)
def hecho():
    aro = circle(12, 12, 9)
    return dict(stroke=[aro, CHECK_CIRCULO], fill=[solid(aro), CHECK_CIRCULO.outline(H)])


@icon("elegir", "estado", 2)
def elegir():
    return dict(stroke=[circle(12, 12, 9)])


def triangulo_alerta():
    return rpoly([(12, 1.5, RA), (22, 20, RA), (2, 20, RA)])


@icon("alerta", "estado", 2)
def alerta():
    tri = triangulo_alerta()
    asta, pt = seg(12, 9.5, 12, 12.5), (12, 16.25)
    return dict(stroke=[tri, asta], fills_solid=[punto(*pt)], fill=[solid(tri), asta.outline(H), punto(*pt)])


@icon("informacion", "estado", 2)
def informacion():
    aro = circle(12, 12, 9)
    asta, pt = seg(12, 11.5, 12, 16.5), (12, 7.5)
    return dict(stroke=[aro, asta], fills_solid=[punto(*pt)], fill=[solid(aro), asta.outline(H), punto(*pt)])


@icon("error", "estado", 2)
def error():
    aro = circle(12, 12, 9)
    asta, pt = seg(12, 7.5, 12, 12.5), (12, 16.5)
    return dict(stroke=[aro, asta], fills_solid=[punto(*pt)], fill=[solid(aro), asta.outline(H), punto(*pt)])


def escudo():
    return rpoly([(4, 4, R), (20, 4, R), (20, 12, R), (12, 21, R), (4, 12, R)])


@icon("protegido", "estado", 2)
def protegido():
    e = escudo()
    pal = rpoly([(8.5, 10.5, 0), (11, 13, 0), (15.5, 8.5, 0)], closed=False)
    return dict(stroke=[e, pal], fill=[solid(e), pal.outline(H)])


@icon("candado", "estado", 2)
def candado():
    cuerpo = rrect(5, 10, 19, 20, R)
    arco = rpoly([(8, 10, 0), (8, 4, 4), (16, 4, 4), (16, 10, 0)], closed=False)
    return dict(stroke=[arco, cuerpo, seg(12, 14, 12, 16)])


MANECILLAS = rpoly([(12, 7, 0), (12, 12, 0), (15.5, 12, 0)], closed=False)


@icon("reloj", "estado", 2)
def reloj():
    return dict(stroke=[circle(12, 12, 9), MANECILLAS])


def ampolleta(e=0.0):
    """El vidrio. e mete las orillas de arriba y abajo bajo las tapas, sobre las mismas rectas de los lados (solo
    para el relleno: así no hay bordes encimados con las tapas)."""
    k = 1.625  # medio cuello: el cuello abierto mide 3.25 en la línea media (1.5 de aire)
    x = 5.5 - (5.5 - k) * e / 9  # medio ancho del vidrio a la altura 3 + e
    return rpoly([(12 - x, 3 + e, 0), (12 + x, 3 + e, 0), (12 + k, 12, r), (12 + x, 21 - e, 0), (12 - x, 21 - e, 0),
                  (12 - k, 12, r)])


@icon("reloj-de-arena", "estado", 2)
def reloj_de_arena():
    a = ampolleta()
    tapas = [seg(5, 3, 19, 3), seg(5, 21, 19, 21)]
    return dict(stroke=[a] + tapas, fill=union_all(solid(ampolleta(0.5)), *[t.outline(H) for t in tapas]))


def banda_de_un_lado(raya, lado, ancho, e=20):
    """Franja entre la línea media de una raya y una paralela a `ancho` de un lado (lado = +1 o -1)."""
    (x0, y0), (x1, y1) = raya.segs[0].p0, raya.segs[0].p1
    L = math.hypot(x1 - x0, y1 - y0)
    ux, uy = (x1 - x0) / L, (y1 - y0) / L
    nx, ny = -uy * lado * ancho, ux * lado * ancho
    a, b = (x0 - ux * e, y0 - uy * e), (x1 + ux * e, y1 + uy * e)
    return rpoly([(a[0], a[1], 0), (b[0], b[1], 0), (b[0] + nx, b[1] + ny, 0), (a[0] + nx, a[1] + ny, 0)])


@icon("sin-conexion", "estado", 2)
def sin_conexion():
    """Wifi tachado. La raya deja 1.5 de aire de un solo lado (abajo a la izquierda, donde queda el punto); del
    otro lado los arcos llegan hasta la raya y se unen a ella. Con aire de los dos lados, la franja se comía el wifi."""
    c = (12, 18)
    arcos = [arc_open(c[0], c[1], k, 225, 315) for k in (4, 8, 12)]
    raya = seg(4, 4, 20, 20)
    banda = banda_de_un_lado(raya, 1, W + G)
    cortes = []
    for a in arcos:
        cortes += [t for t in clip_stroke(a, [banda], keep="outside") if sum(sg.length() for sg in t.segs) >= W]
    return dict(stroke=cortes + [raya], fills_solid=[punto(*c)])


def estrella_poly(cx, cy, ro, ri):
    pts = []
    for i in range(10):
        a = math.radians(-90 + 36 * i)
        k = ro if i % 2 == 0 else ri
        pts.append((cx + k * math.cos(a), cy + k * math.sin(a), r))
    return rpoly(pts)


@icon("estrella", "estado", 2)
def estrella():
    s = estrella_poly(12, 12, 10.5, 5)
    dx, dy = centrar([s])
    s = translate(s, dx, dy)
    return dict(stroke=[s], fill=[solid(s)])


@icon("no-disponible", "estado", 2)
def no_disponible():
    k = 9 / math.sqrt(2)
    return dict(stroke=[circle(12, 12, 9), seg(12 - k, 12 - k, 12 + k, 12 + k)])


def llave():
    """Llave española vertical (la cabeza arriba) para girarla 45°."""
    pts = [(6, 2.5, R), (10, 2.5, r), (10, 6.5, r), (14, 6.5, r), (14, 2.5, r), (18, 2.5, R),
           (18, 8.5, R), (14, 11.5, r), (14, 21.5, 2), (10, 21.5, 2), (10, 11.5, r), (6, 8.5, R)]
    return rpoly(pts)


@icon("mantenimiento", "estado", 2)
def mantenimiento():
    k = rotate(llave(), 45)
    dx, dy = centrar([k])
    return dict(stroke=[translate(k, dx, dy)])


# ---- la insignia: una sola regla
# Un disco lleno de radio 4 arriba a la derecha (centro en 18, 6), tocando las orillas del área viva. La base
# se corta con remate redondo donde su línea media llega a 6.375 del centro (4 + 1.5 de aire + medio trazo);
# lo que pierde más de la mitad se quita entero. La marca (palomita o equis) se recorta del disco.

BADGE_C = (18, 6)
BADGE_R = 4
CORTE_R = BADGE_R + G + H  # la línea media del icono de base termina aquí (el remate llega a 1.5 del disco)

_X, _Y = BADGE_C
GLIFOS = {
    "palomita": lambda: [rpoly([(_X - 2.25, _Y, 0), (_X - 0.75, _Y + 1.5, 0), (_X + 2.25, _Y - 1.5, 0)], closed=False)],
    "equis": lambda: [seg(_X - 1.375, _Y - 1.375, _X + 1.375, _Y + 1.375), seg(_X + 1.375, _Y - 1.375, _X - 1.375, _Y + 1.375)],
    None: lambda: [],
}


def glifo_hueco(c):
    if c.closed:  # un punto: ya es el disco
        return c
    return c.outline(H)


def _morder(f, mordida):
    """Resta la mordida a una pieza llena. Si la pieza pierde más de la mitad, se quita entera."""
    f = f.cw()
    a0 = abs(f.area())
    if not any(on_seg(s, p) is not None and on_seg(t, p) is not None for s in f.segs for t in mordida.segs for p in intersect(s, t)):
        return [] if f.segs[0].start() in Region(mordida) else [f]
    piezas = [p for p in boolean(f, mordida, "diff") if abs(p.area()) > 0.05]
    if sum(abs(p.area()) for p in piezas if p.area() > 0) < 0.5 * a0:
        return []
    return piezas


def _largo(c):
    return sum(s.length() for s in c.segs)


def insignia(base, glifo=None, relleno=False):
    """Aplica la regla de insignia a un icono base (dict con stroke y, si tiene, fill)."""
    corte = circle(BADGE_C[0], BADGE_C[1], CORTE_R)
    trazos = []
    for c in base["stroke"]:
        l0 = _largo(c)
        trozos = clip_stroke(c, [corte], keep="outside")
        if sum(_largo(t) for t in trozos) < 0.5 * l0:  # lo que pierde más de la mitad se quita entero
            continue
        trazos += [t for t in trozos if _largo(t) >= W]
    disco = circle(BADGE_C[0], BADGE_C[1], BADGE_R)
    huecos = [glifo_hueco(g) for g in GLIFOS[glifo]()]
    if len(huecos) > 1:  # los trazos de la marca que se cruzan (la equis) se unen antes de recortar: un solo hueco
        huecos = union_all(*huecos)
    out = dict(stroke=trazos, badge=[disco] + huecos, base=base)  # base: solo para la comprobación del relleno
    solidos_base = []
    for sb in base.get("fills_solid", []):
        solidos_base += _morder(sb, circle(BADGE_C[0], BADGE_C[1], BADGE_R + G))
    if solidos_base:
        out["fills_solid"] = solidos_base
    if relleno and base.get("fill"):
        piezas = []
        for f in base["fill"]:
            piezas += _morder(f, circle(BADGE_C[0], BADGE_C[1], BADGE_R + G))
        # los detalles recortados del relleno (manecillas) se cortan como trazos, con su remate redondo
        for c in base.get("fill_trazos", []):
            piezas += [t.outline(H) for t in clip_stroke(c, [corte], keep="outside") if _largo(t) >= W]
        out["fill"] = piezas + [disco] + huecos
    return out


@icon("vencido", "estado", 2)
def vencido():
    aro = circle(12, 12, 9)
    base = dict(stroke=[aro, MANECILLAS], fill=[solid(aro)], fill_trazos=[MANECILLAS])
    return insignia(base, "equis", relleno=True)


# ---- objetos y acciones


@icon("eventos-hecho", "objetos", 2)
def eventos_hecho():
    return insignia(ICONS["eventos"](), "palomita")


@icon("persona-mas", "objetos", 2)
def persona_mas():
    """La persona de Personas, más angosta y a la izquierda; el más, chico, a media altura a la derecha."""
    cab = circle(9, 7.25, 3.5)
    cpo = rrect4(3, 14, 15, 20, 5, 5, r, r)
    return dict(stroke=[cab, cpo, seg(19, 8, 19, 12), seg(17, 10, 21, 10)])


@icon("basura", "objetos", 2)
def basura():
    bote = rpoly([(6, 7, 0), (6, 21, R), (18, 21, R), (18, 7, 0)], closed=False)
    asa = rpoly([(9, 7, 0), (9, 3, r), (15, 3, r), (15, 7, 0)], closed=False)
    return dict(stroke=[seg(4, 7, 20, 7), asa, bote, seg(10, 11, 10, 17), seg(14, 11, 14, 17)])


@icon("documento", "objetos", 2)
def documento():
    hoja = rpoly([(5, 3, R), (14, 3, 0), (19, 8, 0), (19, 21, R), (5, 21, R)])
    doblez = rpoly([(14, 3, 0), (14, 8, r), (19, 8, 0)], closed=False)
    return dict(stroke=[hoja, doblez, seg(9, 13, 15, 13), seg(9, 17, 13, 17)])


@icon("imagen", "objetos", 2)
def imagen():
    marco = rrect(3, 4, 21, 20, R)
    monte = rpoly([(3, 16, 0), (8, 11, r), (13.5, 16.5, r), (17, 13, r), (21, 17, 0)], closed=False)
    return dict(stroke=[marco, monte], fills_solid=[punto(14, 9, 1.5)])


@icon("enlace", "objetos", 2)
def enlace():
    a = rpoly([(10, 7, 0), (3, 7, 5), (3, 17, 5), (10, 17, 0)], closed=False)
    b = rpoly([(14, 7, 0), (21, 7, 5), (21, 17, 5), (14, 17, 0)], closed=False)
    return dict(stroke=[a, b, seg(8, 12, 16, 12)])


@icon("titulo", "objetos", 2)
def titulo():
    return dict(stroke=[seg(5, 5, 19, 5), seg(12, 5, 12, 19)])


@icon("texto", "objetos", 2)
def texto():
    return dict(stroke=[seg(4, 7, 20, 7), seg(4, 12, 17, 12), seg(4, 17, 13, 17)])


def gota(cx, cy, k, tip_y, f=r):
    """Silueta del pin: círculo de radio k (centro cx, cy) con dos tangentes a una punta redondeada (radio f)."""
    d = tip_y - cy
    beta = math.asin(k / d)  # medio ángulo de la punta
    TR = polar((cx, cy), k, beta)
    TL = polar((cx, cy), k, math.pi - beta)
    P = (cx, tip_y)
    F = (cx, tip_y - f / math.sin(beta))
    t = f / math.tan(beta)
    uR = norm(sub(TR, P))
    uL = norm(sub(TL, P))
    A = add(P, mul(uR, t))
    B = add(P, mul(uL, t))
    segs = [Arc((cx, cy), k, math.pi - beta, 2 * math.pi + beta, 1), Line(TR, A),
            Arc(F, f, ang(F, A), ang(F, B), 1), Line(B, TL)]
    return Contour(segs, True)


@icon("lugar", "objetos", 2)
def lugar():
    g = gota(12, 9.5, 6.75, 21.25)
    cs = [g, circle(12, 9.5, 2.5)]
    dx, dy = centrar(cs, "y")
    return dict(stroke=mover(cs, dx, dy))


def auricular():
    """Auricular de lado, vertical (el oído arriba): se gira 45°."""
    return rpoly([(6, 2, R), (13, 2, R), (13, 8, r), (10, 8, r), (10, 16, r), (13, 16, r), (13, 22, R), (6, 22, R)])


@icon("telefono", "objetos", 2)
def telefono():
    a = rotate(auricular(), -45)
    dx, dy = centrar([a])
    return dict(stroke=[translate(a, dx, dy)])


def sobre_base():
    marco = rrect(3, 5, 21, 19, R)
    solapa = rpoly([(3, 8, 0), (12, 13.5, r), (21, 8, 0)], closed=False)
    return dict(stroke=[marco, solapa])


@icon("sobre", "objetos", 2)
def sobre():
    return sobre_base()


@icon("sobre-insignia", "objetos", 2)
def sobre_insignia():
    return insignia(sobre_base())


def campana_base():
    cuerpo = rpoly([(3.5, 16, r), (6, 13.5, r), (6, 3, 6), (18, 3, 6), (18, 13.5, r), (20.5, 16, r)])
    badajo = arc_open(12, 18.25, 2.5, 143.13, 36.87, -1)
    return dict(stroke=[cuerpo, badajo])


@icon("campana", "objetos", 2)
def campana():
    return campana_base()


@icon("campana-insignia", "objetos", 2)
def campana_insignia():
    return insignia(campana_base())


@icon("billete", "objetos", 2)
def billete():
    return dict(stroke=[rrect(3, 6, 21, 18, R), circle(12, 12, 2.5)])


@icon("credencial", "objetos", 2)
def credencial():
    tarjeta = rrect(3, 4, 21, 20, R)
    cuerpo = rpoly([(7, 20, 0), (7, 15, 2.5), (12, 15, 2.5), (12, 20, 0)], closed=False)
    return dict(stroke=[tarjeta, circle(9.5, 9.5, 2), cuerpo, seg(15, 10, 17.5, 10), seg(15, 14, 17, 14)])


def linterna_piezas(rayos):
    """Linterna de lado a 45° (la cabeza arriba a la derecha), como el teléfono y la llave: así cabe entera y
    con los rayos. Se dibuja vertical (cabeza de 10 × 2.5 con su orilla, cuello de 2, cuerpo de 7 × 8 y botón
    corto) y se gira. Encendida y apagada comparten la linterna en el mismo lugar: la encendida solo suma rayos."""
    y = 7
    cuerpo = rpoly([(7, y, r), (17, y, r), (17, y + 2.5, 0), (15.5, y + 4.5, r), (15.5, y + 12.5, R), (8.5, y + 12.5, R),
                    (8.5, y + 4.5, r), (7, y + 2.5, 0)])
    orilla, boton = seg(7, y + 2.5, 17, y + 2.5), seg(12, y + 7, 12, y + 8.5)
    ray = [seg(12, y - 3.25, 12, y - 5), seg(8.5, y - 3.25, 7.75, y - 4.75), seg(15.5, y - 3.25, 16.25, y - 4.75)]
    gir = lambda cs: [rotate(c, 45, (12, 12)) for c in cs]  # noqa: E731
    base, ray = gir([cuerpo, orilla, boton]), gir(ray)
    # un solo lugar para las dos: a medio camino entre centrar la apagada y centrar la encendida
    d1, d2 = centrar(base), centrar(base + ray)
    dx, dy = round((d1[0] + d2[0]) * 4) / 8, round((d1[1] + d2[1]) * 4) / 8
    base, ray = mover(base, dx, dy), mover(ray, dx, dy)
    return base + (ray if rayos else [])


def linterna_dict(rayos):
    pz = linterna_piezas(rayos)
    cuerpo, orilla, boton = pz[:3]
    return dict(stroke=pz, fill=[solid(cuerpo), orilla.outline(H), boton.outline(H)] + [x.outline(H) for x in pz[3:]])


@icon("linterna", "objetos", 2)
def linterna():
    return linterna_dict(False)


@icon("linterna-encendida", "objetos", 2)
def linterna_encendida():
    return linterna_dict(True)


@icon("sol", "objetos", 2)
def sol():
    c = circle(12, 12, 4)
    rayos = []
    for i in range(8):
        a = math.radians(-90 + 45 * i)
        p0, p1 = polar((12, 12), 7.25, a), polar((12, 12), 9.125, a)
        rayos.append(seg(p0[0], p0[1], p1[0], p1[1]))
    return dict(stroke=[c] + rayos, fill=[solid(c)] + [x.outline(H) for x in rayos])


@icon("series", "objetos", 2)
def series():
    """Pila: la tarjeta de enfrente y las orillas de las dos que siguen, cada una más angosta."""
    return dict(stroke=[seg(7, 3, 17, 3), seg(5, 7, 19, 7), rrect(3, 11, 21, 21, R)])


@icon("reproducir", "objetos", 2)
def reproducir():
    t = rpoly([(7, 3.5, RA), (20.5, 12, RA), (7, 20.5, RA)])
    dx, _ = centrar([t], "x")
    t = translate(t, dx, 0)
    return dict(stroke=[t], fill=[solid(t)])


TRI_CIRCULO = rpoly([(10, 8.75, r), (16, 12, r), (10, 15.25, r)])


@icon("reproducir-circulo", "objetos", 2)
def reproducir_circulo():
    aro = circle(12, 12, 9)
    return dict(stroke=[aro, TRI_CIRCULO], fill=[solid(aro), solid(TRI_CIRCULO)])


@icon("video", "objetos", 2)
def video():
    return dict(stroke=[rrect(3, 5, 21, 19, R), TRI_CIRCULO])


@icon("interruptor", "objetos", 2)
def interruptor():
    return dict(stroke=[rrect(3, 6, 21, 18, 6), circle(15, 12, 2.5)])


# =====================================================================================================
# Tanda 3 (16 iconos): los conceptos que faltaban en las pantallas de las apps y del sitio.
# La casa del marcador del mapa de un grupo no es icono nuevo: le toca `inicio` (ver README.md, en esta carpeta).
# =====================================================================================================

# ---- señales de interfaz (solo contorno)


@icon("menos", "senales", 3)
def menos():
    """La pareja de `mas`: la misma raya horizontal de 14."""
    return dict(stroke=[seg(5, 12, 19, 12)])


@icon("cancelar", "senales", 3)
def cancelar():
    """Equis en el aro, la pareja de `hecho`. Se distingue de `cerrar` (sin aro), de `no-disponible` (una sola
    raya) y de `error` (el signo). La equis mide 7 de lado (de 8.5 a 15.5): pesa lo que la palomita de hecho."""
    return dict(stroke=[circle(12, 12, 9), seg(8.5, 8.5, 15.5, 15.5), seg(15.5, 8.5, 8.5, 15.5)])


@icon("abrir-fuera", "senales", 3)
def abrir_fuera():
    """Flecha en diagonal: abre otra app o el navegador. Asta de 12 × 12 (mide lo que el asta de las flechas) y
    punta con brazos de 8.5, lo mismo que miden los de las flechas a 45°. Sin caja: con ella se parecía a
    `compartir` y pesaba el doble junto al texto."""
    return dict(stroke=[seg(6, 18, 18, 6), rpoly([(9.5, 6, 0), (18, 6, 0), (18, 14.5, 0)], closed=False)])


@icon("copiar", "senales", 3)
def copiar():
    """Dos hojas cuadradas: la de enfrente entera y de la de atrás solo la orilla en L, a 4 de la de enfrente."""
    return dict(stroke=[rrect(8, 8, 20, 20, R), rpoly([(4, 16, 0), (4, 4, R), (16, 4, 0)], closed=False)])


@icon("pantalla-completa", "senales", 3)
def pantalla_completa():
    """Dos flechas que salen del centro hacia las esquinas (arriba a la derecha y abajo a la izquierda), con 2.5 de
    aire entre las astas. No van cuatro esquinas: así es el visor de `escanear`."""
    return dict(stroke=[seg(13.5, 10.5, 20, 4), rpoly([(14, 4, 0), (20, 4, 0), (20, 10, 0)], closed=False),
                        seg(10.5, 13.5, 4, 20), rpoly([(10, 20, 0), (4, 20, 0), (4, 14, 0)], closed=False)])


@icon("entrar", "senales", 3)
def entrar():
    """La pareja de `salir`: la misma puerta a la derecha y la misma flecha de 11, que ahora entra."""
    puerta = rpoly([(14, 4, 0), (20, 4, R), (20, 20, R), (14, 20, 0)], closed=False)
    return dict(stroke=[puerta, seg(4, 12, 15, 12), rpoly([(11, 8, 0), (15, 12, 0), (11, 16, 0)], closed=False)])


# ---- objetos y acciones


@icon("lista", "objetos", 3)
def lista():
    """Tres puntos y tres renglones iguales, a la altura de los de `menu` y `texto` (7, 12 y 17). Los puntos la
    separan de los dos (con 2.5 de aire, para que a 20 px no se peguen a los renglones), y los renglones iguales,
    de `texto`. Los puntos van en x = 4.5: a 24 px caen en el centro de un píxel y a 17–22 px no se reparten
    entre dos columnas (en x = 4.25 se desvanecían a 17 px)."""
    return dict(stroke=[seg(9, y, 20, y) for y in (7, 12, 17)], fills_solid=[punto(4.5, y) for y in (7, 12, 17)])


CELULAR = rrect(7, 3, 17, 21, R)  # el aparato: 10 × 18, con la barra de inicio abajo


@icon("celular", "objetos", 3)
def celular():
    """El aparato («este teléfono», «¿tienes la app?»); `telefono` es llamar. Angosto (10 × 18) para que quepan
    las rayas de `vibrar` con el mismo cuerpo."""
    return dict(stroke=[CELULAR, seg(11, 17, 13, 17)])


@icon("vibrar", "objetos", 3)
def vibrar():
    """El celular con una raya a cada lado, a 4 de su orilla."""
    return dict(stroke=[CELULAR, seg(11, 17, 13, 17), seg(3, 9, 3, 15), seg(21, 9, 21, 15)])


@icon("tarjeta", "objetos", 3)
def tarjeta():
    """Tarjeta de crédito o débito: 18 × 12 (la proporción de una tarjeta, la misma caja que `billete`), banda en
    y = 10 que toca los lados y un renglón corto abajo a la izquierda."""
    return dict(stroke=[rrect(3, 6, 21, 18, R), seg(3, 10, 21, 10), seg(7, 14, 10, 14)])


@icon("terminal", "objetos", 3)
def terminal():
    """Terminal de cobro: el aparato de pie con la pantalla (una raya, que también se lee como la ranura de la
    tarjeta) y cuatro teclas (puntos de 2.25). Vertical, para que no se confunda con `tarjeta` ni con `billete`, y
    más ancho que `celular`. Con la pantalla como rectángulo, su hueco se cerraba a 20 px."""
    return dict(stroke=[rrect(5, 3, 19, 21, R), seg(9, 8, 15, 8)],
                fills_solid=[punto(x, y) for y in (12.5, 16.25) for x in (10, 14)])


@icon("caja", "objetos", 3)
def caja():
    """Caja de ofrendas: tapa ancha y el cuerpo con el corazón de `dar` al frente (dar en persona, en las cajas)."""
    tapa = rrect(3, 3, 21, 9, R)
    cuerpo = rpoly([(5, 9, 0), (5, 21, R), (19, 21, R), (19, 9, 0)], closed=False)
    return dict(stroke=[tapa, cuerpo, heart(12, 13, 3.2)])


def marcador():
    """El listón: 12 de ancho, esquinas de abajo agudas (radio 2) y muesca de 5 con radio 1."""
    return rpoly([(6, 22, RA), (6, 4, R), (18, 4, R), (18, 22, RA), (12, 17, r)])


@icon("guardar", "objetos", 3)
def guardar():
    """Marcador (guardar un mensaje); el relleno es «guardado»."""
    m = marcador()
    return dict(stroke=[m], fill=[solid(m)])


@icon("libro", "objetos", 3)
def libro():
    """Libro abierto con lomo (la geometría de la variante A del Mensajes rehecho, sin el triángulo). Abierto y
    sin reproducir, para que no se confunda con `mensajes`, que es la Biblia cerrada con el triángulo."""
    hojas = forma([(3, 6, R, ("A", 1.5)), (12, 7, 0, ("A", 1.5)), (21, 6, R, "L"),
                   (21, 18.5, R, ("A", -1.25)), (12, 19.5, 0, ("A", -1.25)), (3, 18.5, R, "L")])
    return dict(stroke=[hojas, seg(12, 7, 12, 19.5)])


@icon("idioma", "objetos", 3)
def idioma():
    """Globo: el aro, un meridiano en lente (dos arcos de flecha 4) y el ecuador."""
    meridiano = forma([(12, 3, 0, ("A", 4)), (12, 21, 0, ("A", 4))])
    return dict(stroke=[circle(12, 12, 9), meridiano, seg(3, 12, 21, 12)])


@icon("grafica", "objetos", 3)
def grafica():
    """Totales: ejes en L y tres barras que no tocan el eje (2 de aire). Con ejes no se lee como `filtrar`
    girado ni como las rayitas de la señal del teléfono."""
    eje = rpoly([(4, 4, 0), (4, 20, R), (20, 20, 0)], closed=False)
    return dict(stroke=[eje, seg(9, 16.25, 9, 12), seg(13, 16.25, 13, 7), seg(17, 16.25, 17, 10)])


# =====================================================================================================
# Salida: SVG
# =====================================================================================================


def _orientar(cs):
    """Cada hueco en sentido contrario a la forma que lo contiene: evenodd y nonzero dan lo mismo."""
    cs = [c.cw() for c in cs]
    regiones = [Region(c) for c in cs]
    out = []
    for i, c in enumerate(cs):
        p = c.segs[0].start()
        prof = sum(1 for j, rg in enumerate(regiones) if j != i and p in rg)
        out.append(c if prof % 2 == 0 else c.reversed())
    return out


def _es_circulo(c):
    return len(c.segs) == 1 and isinstance(c.segs[0], Arc) and c.segs[0].full


def svg_outline(d):
    parts = []
    for c in d["stroke"]:
        if _es_circulo(c):
            a = c.segs[0]
            parts.append(f'<circle cx="{fmt(a.c[0])}" cy="{fmt(a.c[1])}" r="{fmt(a.r)}"/>')
        else:
            parts.append(f'<path d="{c.svg()}"/>')
    for c in d.get("fills_solid", []):
        if _es_circulo(c):
            a = c.segs[0]
            parts.append(f'<circle cx="{fmt(a.c[0])}" cy="{fmt(a.c[1])}" r="{fmt(a.r)}" fill="currentColor" stroke="none"/>')
        else:
            parts.append(f'<path fill="currentColor" stroke="none" d="{c.svg()}"/>')
    if d.get("badge"):
        parts.append(f'<path fill="currentColor" stroke="none" fill-rule="evenodd" d="{path(*_orientar(d["badge"]))}"/>')
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" '
            'stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">'
            + "".join(parts) + "</svg>")


def svg_fill(d):
    if not d.get("fill"):
        return None
    dd = path(*_orientar(d["fill"]))
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="currentColor">'
            f'<path fill-rule="evenodd" d="{dd}"/></svg>')


ORDEN = [
    # áreas y destinos
    "inicio", "eventos", "boletos", "avisos", "formularios", "grupos", "contenido", "mensajes", "personas", "familia",
    "bitacora", "ajustes", "dar", "soy-nuevo", "en-vivo", "escanear",
    # señales de interfaz
    "mas", "menos", "cerrar", "cancelar", "palomita", "flecha-arriba", "flecha-abajo", "flecha-izquierda",
    "flecha-derecha", "abrir-fuera", "galon-abajo", "galon-izquierda", "galon-derecha", "tres-puntos", "menu", "buscar",
    "filtrar", "subir", "descargar", "compartir", "copiar", "recargar", "intercambiar", "pantalla-completa", "enviar",
    "salir", "entrar",
    # estado
    "hecho", "elegir", "alerta", "informacion", "error", "protegido", "candado", "reloj", "reloj-de-arena", "vencido",
    "sin-conexion", "estrella", "no-disponible", "mantenimiento",
    # objetos y acciones
    "basura", "documento", "imagen", "enlace", "titulo", "texto", "lista", "lugar", "telefono", "celular", "vibrar",
    "sobre", "sobre-insignia", "campana", "campana-insignia", "billete", "tarjeta", "terminal", "caja", "credencial",
    "linterna", "linterna-encendida", "sol", "series", "reproducir", "reproducir-circulo", "video", "libro", "guardar",
    "idioma", "grafica", "persona-mas", "eventos-hecho", "interruptor",
]


def orden():
    """Los iconos por familia, con las parejas juntas (mas y menos, salir y entrar...)."""
    assert sorted(ORDEN) == sorted(ICONS), "ORDEN debe nombrar cada icono una vez"
    assert [FAMILIA[n] for n in ORDEN] == sorted((FAMILIA[n] for n in ORDEN), key=[f for f, _ in FAMILIAS].index)
    return list(ORDEN)


def build(nombres=None):
    """{nombre: (svg contorno, svg relleno o None)}"""
    out = {}
    for n in nombres or orden():
        d = ICONS[n]()
        out[n] = (svg_outline(d), svg_fill(d))
    return out


def archivos(res):
    """{archivo: texto} tal como se escriben (con salto de línea al final)."""
    out = {}
    for n, (o, f) in res.items():
        out[f"{n}.svg"] = o + "\n"
        if f:
            out[f"{n}-relleno.svg"] = f + "\n"
    return out


# =====================================================================================================
# Comprobaciones sin navegador
# =====================================================================================================
# Todas salen de la misma geometría que dibuja los SVG. Las que miran píxeles usan un rasterizador propio a
# 8× (192 px) sin suavizado: un píxel es tinta si su centro cae a medio trazo o menos de una línea media, o
# dentro de una pieza llena. Las hojas con suavizado real (y la topología a 15–24 px) van aparte, en
# revisar.js, con Chromium.

# Lo que el panel usa con trazo engrosado (botones a 17 px, regreso a 15, avisos a 20, errores a 15): ahí el
# aire se mide también con 2.25. Las señales y los estados de la tanda 3 se exigen igual, por si llegan al panel.
PANEL_GRUESO = ["mas", "cerrar", "palomita", "flecha-arriba", "flecha-abajo", "flecha-izquierda", "galon-abajo",
                "tres-puntos", "buscar", "filtrar", "subir", "descargar", "recargar", "intercambiar", "enviar", "salir",
                "alerta", "informacion", "error", "hecho", "reloj", "basura", "telefono", "imagen", "titulo", "texto",
                "enlace", "video", "campana"]

# Rectas horizontales o verticales fuera de coordenada entera, declaradas: los hombros de los bustos son un
# tramo de 0.5 entre dos arcos de construcción, a la altura que pide la cabeza.
RECTAS_DECLARADAS = {"familia": "hombros de los bustos (y = 12.25 y 15.75)", "grupos": "hombro del busto de en medio (y = 15.5)",
                     "dar": "punta de los dedos (x = 19.25)", "reproducir": "lado recto del triángulo, centrado a lo ancho (x = 6.25)"}

# Aire por debajo de 1.5 en iconos aprobados de la tanda 1 (se midió aquí; no se cambian). La comprobación
# solo exige que no bajen más.
AIRE_DECLARADO = {"escanear": (0.25, "módulos del código, juntos como en un QR"),
                  "familia": (0.90, "cabeza del niño y hombro de un adulto"),
                  "contenido": (1.25, "marco, bloque y renglones a 3 de distancia"),
                  "dar": (1.25, "mano y puño de la manga"),
                  "grupos": (1.33, "cabezas de los lados y techo"),
                  "formularios": (1.45, "segundo renglón y palomita")}

K8 = 8  # escala de las pruebas por píxel: 8 px por unidad (192 px el lienzo)


def _grueso(n):
    return n in PANEL_GRUESO or (TANDA[n] == 3 and FAMILIA[n] in ("senales", "estado"))


def _dist_seg(s, p):
    """Distancia exacta de un punto a un segmento (recta o arco)."""
    if isinstance(s, Line):
        d = sub(s.p1, s.p0)
        L2 = d[0] * d[0] + d[1] * d[1]
        t = 0.0 if L2 < 1e-18 else max(0.0, min(1.0, ((p[0] - s.p0[0]) * d[0] + (p[1] - s.p0[1]) * d[1]) / L2))
        return math.hypot(p[0] - s.p0[0] - d[0] * t, p[1] - s.p0[1] - d[1] * t)
    if s.full or sweep_len(s.a0, ang(s.c, p), s.dir) <= s.sweep() + 1e-12:
        return abs(dist(s.c, p) - s.r)
    return min(dist(s.start(), p), dist(s.end(), p))


def _muestras(c, paso=0.02):
    """Puntos a lo largo de un contorno, extremos incluidos."""
    pts = []
    for sg in c.segs:
        n = max(2, int(sg.length() / paso) + 1)
        for i in range(n + 1):
            t = i / n
            if isinstance(sg, Arc):
                pts.append(polar(sg.c, sg.r, sg.a0 + sg.dir * sg.sweep() * t))
            else:
                pts.append((sg.p0[0] + (sg.p1[0] - sg.p0[0]) * t, sg.p0[1] + (sg.p1[1] - sg.p0[1]) * t))
    return pts


def _caja_pts(pts):
    xs, ys = [q[0] for q in pts], [q[1] for q in pts]
    return min(xs), min(ys), max(xs), max(ys)


def _piezas(d):
    """(tipo, contorno) por pieza suelta: 't' se traza (con su medio trazo), 's' es llena (sin trazo)."""
    out = [("t", c) for c in d["stroke"]]
    out += [("s", c) for c in d.get("fills_solid", [])]
    if d.get("badge"):
        out.append(("s", d["badge"][0]))
    return out


def aire(d):
    """Aire mínimo de borde a borde entre piezas sueltas, con trazo 1.75 y con 2.25. Las piezas que se tocan a
    propósito (asta y punta, lados y tapa) forman un grupo y no se miden entre sí."""
    pz = _piezas(d)
    mu = [_muestras(c) for _, c in pz]
    cj = [_caja_pts(m) for m in mu]
    A = {}
    for i in range(len(pz)):
        for j in range(i + 1, len(pz)):
            a0, b0 = cj[i], cj[j]
            gx = max(a0[0] - b0[2], b0[0] - a0[2], 0)
            gy = max(a0[1] - b0[3], b0[1] - a0[3], 0)
            if math.hypot(gx, gy) > 8:  # lejos: no puede ser el mínimo
                continue
            best = min(min(_dist_seg(s, p) for s in pz[j][1].segs) for p in mu[i])
            ra = H if pz[i][0] == "t" else 0
            rb = H if pz[j][0] == "t" else 0
            A[(i, j)] = best - ra - rb
    grupo = list(range(len(pz)))

    def raiz(k):
        while grupo[k] != k:
            k = grupo[k]
        return k

    for (i, j), a in A.items():
        if a < -0.2:
            grupo[raiz(i)] = raiz(j)
    m175 = m225 = None
    for (i, j), a in A.items():
        if raiz(i) == raiz(j):
            continue
        b = a - (WMAX - W) * ((pz[i][0] == "t") + (pz[j][0] == "t")) / 2
        m175 = a if m175 is None else min(m175, a)
        m225 = b if m225 is None else min(m225, b)
    return m175, m225


def caja(d):
    """Caja de lo que se ve (trazo incluido)."""
    xs, ys = [], []
    for c in d["stroke"]:
        x0, y0, x1, y1 = bbox(c)
        xs += [x0, x1]
        ys += [y0, y1]
    for c in d.get("fills_solid", []) + (d.get("badge") or [])[:1]:
        p = sample(c, 0.02)
        xs += [min(q[0] for q in p), max(q[0] for q in p)]
        ys += [min(q[1] for q in p), max(q[1] for q in p)]
    return min(xs), min(ys), max(xs), max(ys)


def rectas_fuera(d):
    """Rectas horizontales o verticales del trazo cuya coordenada no es entera."""
    malas = []
    for c in d["stroke"]:
        for s in c.segs:
            if not isinstance(s, Line) or s.length() < 1e-6:
                continue
            for k in (0, 1):
                if abs(s.p0[k] - s.p1[k]) < 1e-9 and abs(s.p0[k] - round(s.p0[k])) > 1e-6:
                    malas.append(f"{'xy'[k]} = {fmt(s.p0[k])}")
    return sorted(set(malas))


def xml_ok(svg, relleno):
    try:
        root = ET.fromstring(svg)
    except ET.ParseError as e:
        return f"XML inválido: {e}"
    malos = []
    if root.tag != "{http://www.w3.org/2000/svg}svg" or root.get("viewBox") != "0 0 24 24":
        malos.append("lienzo")
    for el in root.iter():
        tag = el.tag.split("}")[-1]
        if tag == "g":
            malos.append("grupo")
        for k in ("transform", "style", "id", "class"):
            if k in el.attrib:
                malos.append(k)
    hijos = list(root)
    if relleno:
        if root.get("fill") != "currentColor" or len(hijos) != 1 or hijos[0].get("fill-rule") != "evenodd":
            malos.append("el relleno no es un solo path evenodd")
    elif root.get("stroke") != "currentColor" or root.get("stroke-width") != "1.75" or root.get("fill") != "none":
        malos.append("atributos del contorno")
    return ", ".join(sorted(set(malos))) or "ok"


# ---- rasterizador mínimo (sin suavizado)


def _poligono(c, paso=0.01):
    return sample(c, paso)


def _barrer(polis, N, regla):
    """Píxeles cuyo centro cae dentro de unos polígonos (con su sentido), por renglones. regla: evenodd | nonzero."""
    k = N / 24
    out = bytearray(N * N)
    aristas = []
    for P in polis:
        n = len(P)
        for i in range(n):
            (x0, y0), (x1, y1) = P[i], P[(i + 1) % n]
            if y0 != y1:
                aristas.append((x0, y0, x1, y1))
    for j in range(N):
        y = (j + 0.5) / k
        cruces = []
        for x0, y0, x1, y1 in aristas:
            if (y0 <= y < y1) or (y1 <= y < y0):
                cruces.append((x0 + (y - y0) * (x1 - x0) / (y1 - y0), 1 if y1 > y0 else -1))
        if not cruces:
            continue
        cruces.sort()
        cuenta = 0
        for t in range(len(cruces) - 1):
            cuenta += cruces[t][1] if regla == "nonzero" else 1
            dentro = (cuenta != 0) if regla == "nonzero" else (cuenta % 2 == 1)
            if not dentro:
                continue
            a = max(0, math.ceil(cruces[t][0] * k - 0.5))
            b = min(N, math.ceil(cruces[t + 1][0] * k - 0.5))
            for i in range(a, b):
                out[j * N + i] = 1
    return out


def _tinta_trazo(out, contornos, N, medio, tol=0.0):
    """Marca los píxeles a `medio` o menos (más tol) de la línea media: el trazo con remates y uniones redondos."""
    k = N / 24
    lim = medio + tol
    for c in contornos:
        for s in c.segs:
            pts = _muestras(Contour([s], False), 0.25)
            x0, y0, x1, y1 = _caja_pts(pts)
            ia, ib = max(0, int((x0 - lim) * k - 1)), min(N, int((x1 + lim) * k + 2))
            ja, jb = max(0, int((y0 - lim) * k - 1)), min(N, int((y1 + lim) * k + 2))
            for j in range(ja, jb):
                y = (j + 0.5) / k
                for i in range(ia, ib):
                    q = j * N + i
                    if out[q]:
                        continue
                    if _dist_seg(s, ((i + 0.5) / k, y)) <= lim:
                        out[q] = 1
    return out


def raster_contorno(d, N=24 * K8, tol=0.0, ancho=W, silueta=False):
    out = bytearray(N * N)
    _tinta_trazo(out, d["stroke"] + (d.get("silueta", []) if silueta else []), N, ancho / 2, tol)
    llenos = [c.cw() for c in d.get("fills_solid", [])]
    if llenos:
        m = _barrer([_poligono(c) for c in llenos], N, "nonzero")
        out = bytearray(a | b for a, b in zip(out, m))
    if d.get("badge"):
        m = _barrer([_poligono(c) for c in _orientar(d["badge"])], N, "evenodd")
        out = bytearray(a | b for a, b in zip(out, m))
    return out


def _exterior(m, N):
    """Fondo exterior: lo que se alcanza desde la orilla sin cruzar tinta (vecindad de 4)."""
    ext = bytearray(N * N)
    pila = []
    for i in range(N):
        for q in (i, (N - 1) * N + i, i * N, i * N + N - 1):
            if not m[q] and not ext[q]:
                ext[q] = 1
                pila.append(q)
    while pila:
        q = pila.pop()
        x, y = q % N, q // N
        for X, Y in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= X < N and 0 <= Y < N:
                t = Y * N + X
                if not ext[t] and not m[t]:
                    ext[t] = 1
                    pila.append(t)
    return ext


def comprobar_relleno(d, N=24 * K8):
    """(píxeles del relleno fuera de la silueta del contorno, píxeles distintos entre evenodd y nonzero)."""
    polis = [_poligono(c) for c in _orientar(d["fill"])]
    eo = _barrer(polis, N, "evenodd")
    nz = _barrer(polis, N, "nonzero")
    distintos = sum(1 for a, b in zip(eo, nz) if a != b)
    if d.get("badge") and d.get("base"):
        # con insignia: la silueta es la de la base entera, mordida a 1.5 del disco, más el disco
        ext = _exterior(raster_contorno(d["base"], N, tol=0.02, silueta=True), N)
        k = N / 24
        cx, cy = BADGE_C
        for q in range(N * N):
            x, y = (q % N + 0.5) / k, (q // N + 0.5) / k
            dd = math.hypot(x - cx, y - cy)
            if dd <= BADGE_R + 0.02:
                ext[q] = 0
            elif dd <= BADGE_R + G - 0.02:
                ext[q] = 1
    else:
        ext = _exterior(raster_contorno(d, N, tol=0.02, silueta=True), N)
    fuera = sum(1 for a, b in zip(eo, ext) if a and b)
    return fuera, distintos


def peso(d, N=24 * K8):
    """Tinta del contorno a 24 px, en px² (el área que pinta)."""
    return sum(raster_contorno(d, N)) / (N / 24) ** 2


def comprobar(nombres=None, detalle=True, con_peso=True):
    """Corre las comprobaciones; devuelve la lista de fallas e imprime la tabla."""
    filas, fallas = [], []
    for n in nombres or orden():
        d = ICONS[n]()
        o, f = svg_outline(d), svg_fill(d)
        x0, y0, x1, y1 = caja(d)
        dentro = x0 >= 2 - 1e-6 and y0 >= 2 - 1e-6 and x1 <= 22 + 1e-6 and y1 <= 22 + 1e-6
        cx, cy = (x0 + x1) / 2 - 12, (y0 + y1) / 2 - 12
        a175, a225 = aire(d)
        xo, xf = xml_ok(o, False), (xml_ok(f, True) if f else "—")
        rf = rectas_fuera(d)
        fu = di = None
        if f:
            fu, di = comprobar_relleno(d)
        pw = peso(d) if con_peso else None
        filas.append((n, (x0, y0, x1, y1), (cx, cy), a175, a225, xo, xf, fu, di, rf, pw))
        if not dentro:
            fallas.append(f"{n}: sale del área viva ({x0:.2f} {y0:.2f} {x1:.2f} {y1:.2f})")
        minimo = AIRE_DECLARADO[n][0] if n in AIRE_DECLARADO else G
        if a175 is not None and a175 < minimo - 5e-3:
            fallas.append(f"{n}: aire {a175:.2f} con 1.75")
        if _grueso(n) and a225 is not None and a225 < G - 1e-3:
            fallas.append(f"{n}: aire {a225:.2f} con 2.25 (va engrosado en el panel)")
        if xo != "ok" or xf not in ("ok", "—"):
            fallas.append(f"{n}: SVG {xo} / {xf}")
        if rf and n not in RECTAS_DECLARADAS:
            fallas.append(f"{n}: rectas fuera de píxel entero: {', '.join(rf)}")
        if fu:
            fallas.append(f"{n}: {fu} píxeles del relleno fuera del contorno (a 8×)")
        if di:
            fallas.append(f"{n}: evenodd y nonzero difieren en {di} píxeles (a 8×)")
    if detalle:
        print(f"{'icono':20} {'caja (trazo incluido)':25} {'centro':12} {'aire':>5} {'a 2.25':>6} {'tinta':>6}  relleno   svg")
        for n, bb, (cx, cy), a, b, xo, xf, fu, di, rf, pw in filas:
            sa = f"{a:5.2f}" if a is not None else "    —"
            sb = f"{b:6.2f}" if b is not None else "     —"
            sp = f"{pw:6.1f}" if pw is not None else "     —"
            sr = f"{fu}/{di}" if fu is not None else "—"
            nota = f"  rectas: {RECTAS_DECLARADAS[n]}" if n in RECTAS_DECLARADAS else ""
            nota += f"  aire: {AIRE_DECLARADO[n][1]}" if n in AIRE_DECLARADO else ""
            print(f"{n:20} {bb[0]:5.2f} {bb[1]:5.2f} {bb[2]:5.2f} {bb[3]:5.2f}   {cx:+5.2f} {cy:+5.2f} {sa} {sb} {sp}  {sr:8}  "
                  f"{xo}/{xf}{nota}")
        print("(relleno: píxeles fuera del contorno / píxeles distintos entre evenodd y nonzero, a 8×)")
        if con_peso:
            print("\nTinta media a 24 px por familia (px²):")
            for f_, t_ in FAMILIAS:
                ps = [x[-1] for x in filas if FAMILIA[x[0]] == f_]
                if ps:
                    print(f"  {t_:20} {sum(ps) / len(ps):6.1f}  ({min(ps):.1f} a {max(ps):.1f}, {len(ps)} iconos)")
    return fallas


def revisar_tabla(ruta):
    """Que la tabla del juego (Design/Icons/icons.json) describa exactamente los iconos que se dibujan.

    Es la misma tabla que lee scripts/generate_icons.py (el catálogo y el tipo de las apps de iPhone); aquí se revisa
    lo que sabe el dibujo: familia, tanda, relleno, significado y usos."""
    fallas = []
    try:
        tabla = json.load(open(ruta, encoding="utf-8"))
    except (OSError, ValueError) as e:
        return [f"icons.json: {e}"]
    if not isinstance(tabla, dict) or not isinstance(tabla.get("icons"), list):
        return ["icons.json: tiene que ser un objeto con la lista «icons»"]
    filas = {x["name"]: x for x in tabla["icons"] if isinstance(x, dict) and isinstance(x.get("name"), str)}
    res = build()
    for n in orden():
        x = filas.get(n)
        if not x:
            fallas.append(f"icons.json: falta {n}")
            continue
        if x.get("family") != FAMILIA[n]:
            fallas.append(f"icons.json: {n} dice familia {x.get('family')}, el programa {FAMILIA[n]}")
        if x.get("batch") != TANDA[n]:
            fallas.append(f"icons.json: {n} dice tanda {x.get('batch')}, el programa {TANDA[n]}")
        if x.get("fill") is not (res[n][1] is not None):
            fallas.append(f"icons.json: {n} dice fill {x.get('fill')}")
        if not x.get("meaning"):
            fallas.append(f"icons.json: {n} sin significado (meaning)")
        usos = x.get("uses")
        if not isinstance(usos, list) or any(u not in ("panel", "Amistad", "Servidores", "sitio") for u in usos):
            fallas.append(f"icons.json: {n}: uses debe ser una lista de panel, Amistad, Servidores y sitio")
        elif not usos and not x.get("note"):
            fallas.append(f"icons.json: {n} no se usa en ningún lado y no lo explica una nota (note)")
    for n in filas:
        if n not in ICONS:
            fallas.append(f"icons.json: {n} no lo dibuja el programa")
    return fallas


def manifiesto():
    """Lo que necesita revisar.js: los SVG, la familia, la tanda y las referencias de las pruebas por píxel."""
    res = build()
    out = {"familias": [{"clave": f, "titulo": t, "iconos": [n for n in orden() if FAMILIA[n] == f]} for f, t in FAMILIAS],
           "iconos": {}}
    for n in orden():
        o, f = res[n]
        d = ICONS[n]()
        ref = None
        if d.get("badge") and f:
            ref = dict(base=svg_outline(d["base"]), c=list(BADGE_C), mordida=BADGE_R + G, disco=BADGE_R)
        if d.get("silueta") and f:  # el contorno con su aro abierto cerrado: la silueta de referencia del relleno
            ref = dict(base=svg_outline(dict(stroke=d["stroke"] + d["silueta"], fills_solid=d.get("fills_solid", []))))
        out["iconos"][n] = dict(o=o, f=f, familia=FAMILIA[n], tanda=TANDA[n], ref=ref,
                                chico=FAMILIA[n] in ("senales", "estado") or n in PANEL_GRUESO,
                                insignia=bool(d.get("badge")))
    return out


def _comparar(files, carpeta, completo):
    """Diferencias entre lo que dibuja el programa y lo que hay en la carpeta, byte por byte."""
    fallas = []
    for f, t in files.items():
        ruta = os.path.join(carpeta, f)
        if not os.path.exists(ruta):
            fallas.append(f"falta {f}")
        elif open(ruta, "rb").read() != t.encode("utf-8"):
            fallas.append(f"{f} no es idéntico al que dibuja el programa")
    if completo and os.path.isdir(carpeta):
        for f in sorted(os.listdir(carpeta)):
            if f.endswith(".svg") and f not in files:
                fallas.append(f"sobra {f} (el programa no lo dibuja)")
    return fallas


USO = ("uso: python3 iconos.py [--check | --comprobar | --lista | --manifiesto | --self-test] "
       "[--solo nombre…] [--tanda N] [--svg CARPETA]   (--help: la ayuda)")
MODOS = {"--check": "check", "--comprobar": "comprobar", "--lista": "lista", "--manifiesto": "manifiesto",
         "--self-test": "autoprueba"}


class Uso(Exception):
    """Un argumento que el programa no conoce o al que le falta su valor."""


def leer_args(args):
    """Los argumentos que conoce el programa. Cualquier otro es un error, antes de dibujar o escribir nada."""
    op = {"modo": "escribir", "carpeta": None, "solo": None, "tanda": None}
    i = 0
    while i < len(args):
        a = args[i]
        if a in MODOS:
            if op["modo"] != "escribir":
                raise Uso(f"un solo modo a la vez ({a})")
            op["modo"] = MODOS[a]
            i += 1
        elif a == "--svg":
            if i + 1 >= len(args) or args[i + 1].startswith("-"):
                raise Uso("--svg pide una carpeta")
            op["carpeta"] = os.path.abspath(args[i + 1])
            i += 2
        elif a == "--tanda":
            if i + 1 >= len(args) or not args[i + 1].isdigit():
                raise Uso("--tanda pide el número de una tanda (1, 2, 3…)")
            op["tanda"] = int(args[i + 1])
            i += 2
        elif a == "--solo":
            i += 1
            nombres = []
            while i < len(args) and not args[i].startswith("-"):
                nombres.append(args[i])
                i += 1
            if not nombres:
                raise Uso("--solo pide uno o más nombres de iconos")
            op["solo"] = (op["solo"] or []) + nombres
        else:
            raise Uso(f"no se conoce «{a}»")
    if op["modo"] == "autoprueba" and (op["carpeta"] or op["solo"] or op["tanda"] is not None):
        raise Uso("--self-test va solo")
    return op


def main(args):
    if "--help" in args or "-h" in args:
        print(__doc__.strip())
        return 0
    try:
        op = leer_args(args)
    except Uso as e:
        print(f"iconos.py: {e}\n{USO}", file=sys.stderr)
        return 2
    if op["modo"] == "autoprueba":
        return autoprueba()
    carpeta = op["carpeta"] or os.path.normpath(os.path.join(AQUI, ".."))
    tabla = os.path.normpath(os.path.join(AQUI, "..", "icons.json"))
    sel = op["solo"]
    if sel:
        malos = [n for n in sel if n not in ICONS]
        if malos:
            print("no existen:", ", ".join(malos), file=sys.stderr)
            return 2
    if op["tanda"] is not None:
        sel = [n for n in orden() if TANDA[n] == op["tanda"] and (sel is None or n in sel)]
        if not sel:
            print(f"no hay iconos de la tanda {op['tanda']}", file=sys.stderr)
            return 2
    if op["modo"] == "lista":
        res = build(sel)
        for n, (o, f) in res.items():
            print(f"{n:20} {FAMILIA[n]:8} tanda {TANDA[n]}  {'con relleno' if f else ''}")
        print(f"{len(res)} iconos, {sum(2 if f else 1 for o, f in res.values())} archivos")
        return 0
    if op["modo"] == "manifiesto":
        json.dump(manifiesto(), sys.stdout, ensure_ascii=False)
        return 0
    if op["modo"] == "comprobar":
        fallas = comprobar(sel)
        print("\nFALLAS:" if fallas else "\nsin fallas")
        for x in fallas:
            print(" -", x)
        return 1 if fallas else 0
    if op["modo"] == "check":
        files = archivos(build(sel))
        fallas = _comparar(files, carpeta, completo=not sel)
        print(f"1. SVG: {len(files)} archivos comparados byte por byte con los de {_nombre(carpeta)}: "
              + ("idénticos" if not fallas else f"{len(fallas)} diferencias"))
        if not sel:
            ft = revisar_tabla(tabla)
            print("2. icons.json: " + ("describe exactamente el juego" if not ft else f"{len(ft)} problemas"))
            fallas += ft
        fc = comprobar(sel, detalle=False, con_peso=False)
        print("3. Comprobaciones (área viva, aire, rectas, SVG, relleno dentro del contorno, evenodd = nonzero): "
              + ("sin fallas" if not fc else f"{len(fc)} fallas"))
        fallas += fc
        for x in fallas:
            print(" -", x)
        print("OK" if not fallas else "FALLA")
        return 1 if fallas else 0
    res = build(sel)
    files = archivos(res)
    os.makedirs(carpeta, exist_ok=True)
    if not sel:
        for f in os.listdir(carpeta):
            if f.endswith(".svg"):
                os.remove(os.path.join(carpeta, f))
    for f, t in files.items():
        with open(os.path.join(carpeta, f), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(t)
    print(f"{len(res)} iconos, {len(files)} archivos")
    return 0


def _nombre(carpeta):
    """Cómo se nombra la carpeta en los mensajes: Design/Icons si es la del repositorio."""
    return "Design/Icons" if carpeta == os.path.normpath(os.path.join(AQUI, "..")) else carpeta


# =====================================================================================================
# Autoprueba de --check: en una carpeta temporal, con la tabla armada desde el programa (no lee ni toca
# Design/Icons/). Cada caso rompe una cosa y espera que --check la vea; el de base no debe ver nada.
# =====================================================================================================

def autoprueba():
    import contextlib
    import io
    import shutil
    import tempfile

    files = archivos(build())
    base_tabla = {"icons": [{"name": n, "family": FAMILIA[n], "batch": TANDA[n], "fill": f"{n}-relleno.svg" in files,
                             "meaning": f"El icono {n}.", "uses": ["Amistad"]} for n in orden()]}
    fallas, casos = [], 0

    def armar(carpeta, tabla=None):
        os.makedirs(carpeta)
        for f, t in files.items():
            with open(os.path.join(carpeta, f), "w", encoding="utf-8", newline="\n") as fh:
                fh.write(t)
        with open(os.path.join(carpeta, "icons.json"), "w", encoding="utf-8") as fh:
            json.dump(tabla if tabla is not None else base_tabla, fh, ensure_ascii=False)

    def revisar(carpeta):
        return _comparar(files, carpeta, completo=True) + revisar_tabla(os.path.join(carpeta, "icons.json"))

    def fila(n, **cambios):
        t = json.loads(json.dumps(base_tabla))
        for x in t["icons"]:
            if x["name"] == n:
                x.update(cambios)
        return t

    def sin(n):
        t = json.loads(json.dumps(base_tabla))
        t["icons"] = [x for x in t["icons"] if x["name"] != n]
        return t

    def con_otra():
        t = json.loads(json.dumps(base_tabla))
        t["icons"].append({"name": "borrador", "family": "objetos", "batch": 9, "fill": False, "meaning": "x",
                           "uses": ["Amistad"]})
        return t

    def tocar(nombre, cambio):
        def hacer(carpeta):
            ruta = os.path.join(carpeta, nombre)
            if cambio is None:
                os.remove(ruta)
            else:
                texto = open(ruta, encoding="utf-8").read()
                with open(ruta, "w", encoding="utf-8", newline="") as fh:
                    fh.write(cambio(texto))
        return hacer

    casos_archivos = [
        ("los SVG que dibuja el programa y su tabla", None, None),
        ("un SVG cambiado a mano", tocar("mas.svg", lambda t: t.replace("M12 5", "M12 6")), "mas.svg no es idéntico"),
        ("un SVG sin el salto de línea final", tocar("mas.svg", lambda t: t.rstrip("\n")), "mas.svg no es idéntico"),
        ("un SVG con CRLF", tocar("menu.svg", lambda t: t.replace("\n", "\r\n")), "menu.svg no es idéntico"),
        ("un SVG que falta", tocar("inicio-relleno.svg", None), "falta inicio-relleno.svg"),
        ("un SVG que sobra", lambda c: open(os.path.join(c, "borrador.svg"), "w").write(files["mas.svg"]),
         "sobra borrador.svg"),
    ]
    casos_tabla = [
        ("una fila con otra familia", fila("mas", family="objetos"), "mas dice familia objetos, el programa senales"),
        ("una fila con otra tanda", fila("guardar", batch=1), "guardar dice tanda 1, el programa 3"),
        ("una fila que niega el relleno que hay", fila("inicio", fill=False), "inicio dice fill False"),
        ("una fila que dice un relleno que no hay", fila("mas", fill=True), "mas dice fill True"),
        ("una fila sin significado", fila("mas", meaning=""), "mas sin significado"),
        ("una fila con un uso que no existe", fila("mas", uses=["Android"]), "mas: uses debe ser una lista"),
        ("una fila de un icono que no se dibuja", con_otra(), "borrador no lo dibuja el programa"),
        ("un icono sin su fila", sin("guardar"), "falta guardar"),
        ("una tabla que no es JSON", "{", "icons.json:"),
        ("una tabla sin la lista de iconos", {"iconos": []}, "tiene que ser un objeto con la lista «icons»"),
    ]
    with tempfile.TemporaryDirectory() as tmp:
        for i, (titulo, cambio, esperado) in enumerate(casos_archivos):
            casos += 1
            carpeta = os.path.join(tmp, f"a{i}")
            armar(carpeta)
            if cambio:
                cambio(carpeta)
            vistos = revisar(carpeta)
            if esperado is None and vistos:
                fallas.append(f"«{titulo}»: no debía ver nada y vio: {vistos}")
            elif esperado is not None and not any(esperado in v for v in vistos):
                fallas.append(f"«{titulo}»: se esperaba «{esperado}» y vio: {vistos or '(nada)'}")
        for i, (titulo, tabla, esperado) in enumerate(casos_tabla):
            casos += 1
            carpeta = os.path.join(tmp, f"t{i}")
            armar(carpeta)
            ruta = os.path.join(carpeta, "icons.json")
            with open(ruta, "w", encoding="utf-8") as fh:
                fh.write(tabla if isinstance(tabla, str) else json.dumps(tabla, ensure_ascii=False))
            vistos = revisar(carpeta)
            if not any(esperado in v for v in vistos):
                fallas.append(f"«{titulo}»: se esperaba «{esperado}» y vio: {vistos or '(nada)'}")

        # La línea de órdenes: --check por la misma puerta que el CI (con --solo, sin las comprobaciones largas), y
        # que un argumento desconocido o --help no escriban nada.
        carpeta = os.path.join(tmp, "cli")
        armar(carpeta)
        foto = {f: open(os.path.join(carpeta, f), "rb").read() for f in os.listdir(carpeta)}
        silencio = io.StringIO()
        with contextlib.redirect_stdout(silencio), contextlib.redirect_stderr(silencio):
            ordenes = [
                ("--check en orden sale con 0", ["--svg", carpeta, "--check", "--solo", "mas", "menu"], 0),
                ("un argumento desconocido sale con 2", ["--svg", carpeta, "--chek"], 2),
                ("una opción desconocida junto a --check sale con 2", ["--svg", carpeta, "--check", "--rapido"], 2),
                ("--svg sin carpeta sale con 2", ["--svg"], 2),
                ("--tanda sin número sale con 2", ["--svg", carpeta, "--tanda", "x"], 2),
                ("--solo sin nombres sale con 2", ["--svg", carpeta, "--solo"], 2),
                ("--solo con un icono que no existe sale con 2", ["--svg", carpeta, "--solo", "nada"], 2),
                ("dos modos a la vez salen con 2", ["--svg", carpeta, "--check", "--lista"], 2),
                ("--help sale con 0", ["--svg", carpeta, "--help"], 0),
                ("-h junto a un argumento desconocido sale con 0", ["--chek", "-h"], 0),
            ]
            resultados = [(t, main(list(a)), e) for t, a, e in ordenes]
        for titulo, obtenido, esperado in resultados:
            casos += 1
            if obtenido != esperado:
                fallas.append(f"«{titulo}»: salió con {obtenido}")
        casos += 1
        if foto != {f: open(os.path.join(carpeta, f), "rb").read() for f in os.listdir(carpeta)}:
            fallas.append("«un argumento desconocido, --help o --check no escriben nada»: la carpeta cambió")
        casos += 1
        tocar("mas.svg", lambda t: t.replace("M12 5", "M12 6"))(carpeta)
        with contextlib.redirect_stdout(io.StringIO()):
            if main(["--svg", carpeta, "--check", "--solo", "mas"]) != 1:
                fallas.append("«--check con un SVG cambiado sale con 1»: no salió con 1")

        # Escribir: en una carpeta nueva quedan exactamente los SVG del juego.
        casos += 1
        nueva = os.path.join(tmp, "nueva")
        with contextlib.redirect_stdout(io.StringIO()):
            main(["--svg", nueva])
        escritos = {f: open(os.path.join(nueva, f), encoding="utf-8", newline="").read() for f in os.listdir(nueva)}
        if escritos != files:
            fallas.append("«escribir deja los SVG que dibuja el programa»: no son los mismos")
        shutil.rmtree(nueva)
    if fallas:
        for x in fallas:
            print(x, file=sys.stderr)
        print(f"autoprueba: {len(fallas)} de {casos} casos fallaron", file=sys.stderr)
        return 1
    print(f"autoprueba en orden: {casos} casos")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
