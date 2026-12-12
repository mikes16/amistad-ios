"""Geometría exacta para los iconos: contornos hechos solo de rectas y arcos de círculo.

Coordenadas de pantalla (y hacia abajo). Un ángulo crece en el sentido de las agujas del reloj
(visual). Un arco con dir=+1 avanza en ese sentido (sweep-flag 1 de SVG).

- Seg: Line(p0, p1) o Arc(c, r, a0, a1, dir).
- Contour: lista de segmentos encadenados; cerrado o abierto.
- offset(d): desplaza a la izquierda de la marcha (afuera, si el contorno va en el sentido del reloj).
  Esquinas convexas: unión redonda de radio |d|. Cóncavas: se recortan en la intersección.
- outline(d): silueta de un trazo de ancho 2d (remates y uniones redondos) de un contorno abierto.
- forma(verts): contornos con lados rectos o en arco y esquinas redondeadas exactas (al final del archivo).

Es el motor de todos los iconos: el mismo de las tres tandas, sin cambios en sus cuentas. La parte de
`forma` se escribió para el Mensajes rehecho y aquí se agrega al final, sin cambios.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, replace

EPS = 1e-9
TAU = math.tau


def fmt(v: float) -> str:
    v = round(v, 3)
    if abs(v) < 5e-4:
        v = 0.0
    s = f"{v:.3f}".rstrip("0").rstrip(".")
    return s if s not in ("-0", "") else "0"


def pt(p) -> str:
    return f"{fmt(p[0])} {fmt(p[1])}"


def add(a, b):
    return (a[0] + b[0], a[1] + b[1])


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1])


def mul(a, k):
    return (a[0] * k, a[1] * k)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1]


def cross(a, b):
    return a[0] * b[1] - a[1] * b[0]


def norm(a):
    l = math.hypot(*a)
    return (a[0] / l, a[1] / l)


def dist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


def left(t):
    # normal izquierda en coordenadas de pantalla: (1,0) -> (0,-1)
    return (t[1], -t[0])


def ang(c, p):
    return math.atan2(p[1] - c[1], p[0] - c[0])


def polar(c, r, a):
    return (c[0] + r * math.cos(a), c[1] + r * math.sin(a))


def sweep_len(a0, a1, d):
    """Ángulo recorrido (>=0) de a0 a a1 en dirección d."""
    x = (a1 - a0) * d
    x %= TAU
    return x


@dataclass
class Line:
    p0: tuple
    p1: tuple

    def start(self):
        return self.p0

    def end(self):
        return self.p1

    def t0(self):
        return norm(sub(self.p1, self.p0))

    def t1(self):
        return self.t0()

    def offset(self, d):
        n = mul(left(self.t0()), d)
        return Line(add(self.p0, n), add(self.p1, n))

    def reversed(self):
        return Line(self.p1, self.p0)

    def with_start(self, p):
        return Line(p, self.p1)

    def with_end(self, p):
        return Line(self.p0, p)

    def svg(self):
        return f"L{pt(self.p1)}"

    def length(self):
        return dist(self.p0, self.p1)


@dataclass
class Arc:
    c: tuple
    r: float
    a0: float
    a1: float
    dir: int = 1  # +1 sentido del reloj (visual), -1 contrario
    full: bool = False

    def start(self):
        return polar(self.c, self.r, self.a0)

    def end(self):
        return polar(self.c, self.r, self.a1)

    def tan(self, a):
        return (-math.sin(a) * self.dir, math.cos(a) * self.dir)

    def t0(self):
        return self.tan(self.a0)

    def t1(self):
        return self.tan(self.a1)

    def sweep(self):
        if self.full:
            return TAU
        return sweep_len(self.a0, self.a1, self.dir)

    def offset(self, d):
        r = self.r + d * self.dir
        if r <= EPS:
            raise ValueError(f"arco degenerado al desplazar: r={self.r} d={d}")
        return replace(self, r=r)

    def reversed(self):
        return Arc(self.c, self.r, self.a1, self.a0, -self.dir, self.full)

    def with_start(self, p):
        return replace(self, a0=ang(self.c, p), full=False)

    def with_end(self, p):
        return replace(self, a1=ang(self.c, p), full=False)

    def svg(self):
        sw = self.sweep()
        sf = 1 if self.dir > 0 else 0
        if sw >= TAU - 1e-6 or self.full:
            mid = polar(self.c, self.r, self.a0 + math.pi * self.dir)
            e = self.end()
            return f"A{fmt(self.r)} {fmt(self.r)} 0 0 {sf} {pt(mid)}A{fmt(self.r)} {fmt(self.r)} 0 0 {sf} {pt(e)}"
        large = 1 if sw > math.pi + 1e-9 else 0
        return f"A{fmt(self.r)} {fmt(self.r)} 0 {large} {sf} {pt(self.end())}"

    def length(self):
        return self.r * self.sweep()


def arc_pts(c, r, p0, p1, d):
    """Arco de centro c que va de p0 a p1 (deben estar sobre el círculo) en dirección d."""
    return Arc(c, r, ang(c, p0), ang(c, p1), d)


# ---------- intersecciones ----------


def inter_line_line(a: Line, b: Line):
    d1 = sub(a.p1, a.p0)
    d2 = sub(b.p1, b.p0)
    den = cross(d1, d2)
    if abs(den) < EPS:
        return []
    t = cross(sub(b.p0, a.p0), d2) / den
    return [add(a.p0, mul(d1, t))]


def inter_line_circle(l: Line, c, r):
    d = norm(sub(l.p1, l.p0))
    f = sub(l.p0, c)
    b = dot(f, d)
    cc = dot(f, f) - r * r
    disc = b * b - cc
    if disc < -1e-9:
        return []
    disc = max(disc, 0)
    s = math.sqrt(disc)
    return [add(l.p0, mul(d, -b - s)), add(l.p0, mul(d, -b + s))]


def inter_circle_circle(c1, r1, c2, r2):
    dd = dist(c1, c2)
    if dd < EPS or dd > r1 + r2 + 1e-9 or dd < abs(r1 - r2) - 1e-9:
        return []
    a = (r1 * r1 - r2 * r2 + dd * dd) / (2 * dd)
    h = math.sqrt(max(r1 * r1 - a * a, 0))
    u = norm(sub(c2, c1))
    m = add(c1, mul(u, a))
    n = left(u)
    return [add(m, mul(n, h)), add(m, mul(n, -h))]


def intersect(s1, s2):
    if isinstance(s1, Line) and isinstance(s2, Line):
        return inter_line_line(s1, s2)
    if isinstance(s1, Line) and isinstance(s2, Arc):
        return inter_line_circle(s1, s2.c, s2.r)
    if isinstance(s1, Arc) and isinstance(s2, Line):
        return inter_line_circle(s2, s1.c, s1.r)
    return inter_circle_circle(s1.c, s1.r, s2.c, s2.r)


# ---------- contornos ----------


class Contour:
    def __init__(self, segs, closed=True):
        self.segs = list(segs)
        self.closed = closed

    def svg(self):
        out = [f"M{pt(self.segs[0].start())}"]
        for s in self.segs:
            out.append(s.svg())
        if self.closed:
            out.append("Z")
        return "".join(out)

    def reversed(self):
        return Contour([s.reversed() for s in reversed(self.segs)], self.closed)

    def area(self):
        """Área con signo (positiva = sentido del reloj visual). Muestreo fino de los arcos."""
        pts = []
        for s in self.segs:
            if isinstance(s, Line):
                pts.append(s.p0)
            else:
                n = max(8, int(s.sweep() / 0.05))
                for i in range(n):
                    a = s.a0 + s.dir * s.sweep() * i / n
                    pts.append(polar(s.c, s.r, a))
        a = 0.0
        for i in range(len(pts)):
            x0, y0 = pts[i]
            x1, y1 = pts[(i + 1) % len(pts)]
            a += x0 * y1 - x1 * y0
        return a / 2

    def cw(self):
        return self if self.area() > 0 else self.reversed()

    def offset(self, d):
        """Desplaza a la izquierda de la marcha. Uniones convexas redondas; cóncavas recortadas."""
        segs = [s.offset(d) for s in self.segs]
        n = len(self.segs)
        joints = range(n) if self.closed else range(n - 1)
        out = [[s] for s in segs]  # cada segmento puede llevar una unión detrás
        for i in joints:
            j = (i + 1) % n
            a, b = self.segs[i], self.segs[j]
            v = a.end()
            t1, t2 = a.t1(), b.t0()
            cr = cross(t1, t2)
            same = dot(t1, t2) > 0 and abs(cr) < 1e-7
            sa, sb = out[i][0], out[j][0]
            if same:
                continue
            reversal = abs(cr) < 1e-7 and dot(t1, t2) < 0
            cands = intersect(sa, sb) if (reversal or cr * d <= 0) else []
            ok = [q for q in cands if on_seg(sa, q, 1e-6) is not None and on_seg(sb, q, 1e-6) is not None]
            if reversal:
                cands = ok
            elif ok:
                cands = ok
            if (not reversal and cr * d > 0) or (reversal and not cands):
                # se abre: unión redonda
                p0, p1 = sa.end(), sb.start()
                dr = (1 if cr > 0 else -1) if not reversal else (1 if d > 0 else -1)
                out[i].append(Arc(v, abs(d), ang(v, p0), ang(v, p1), dr))
            else:
                if not cands:
                    raise ValueError(f"sin intersección en la unión {i}")
                p = min(cands, key=lambda q: dist(q, v))
                out[i][0] = sa.with_end(p)
                out[j][0] = out[j][0].with_start(p)
        flat = []
        for grp in out:
            flat.extend(grp)
        return Contour(flat, self.closed)

    def outline(self, d):
        """Silueta del trazo (ancho 2d) de un contorno abierto: remates redondos."""
        assert not self.closed
        lft = self.offset(d)
        rgt = self.offset(-d).reversed()
        e = self.segs[-1].end()
        s = self.segs[0].start()
        cap_end = Arc(e, d, ang(e, lft.segs[-1].end()), ang(e, rgt.segs[0].start()), 1)
        cap_start = Arc(s, d, ang(s, rgt.segs[-1].end()), ang(s, lft.segs[0].start()), 1)
        segs = lft.segs + [cap_end] + rgt.segs + [cap_start]
        return Contour(segs, True)

    def ring(self, d):
        """Silueta del trazo de un contorno cerrado: dos contornos (afuera y adentro)."""
        assert self.closed
        c = self.cw()
        return [c.offset(d), c.offset(-d)]


def path(*contours):
    return "".join(c.svg() for c in contours)


# ---------- constructores ----------


def _tdist(P, R, i, closed):
    """Distancia de tangencia del redondeo del vértice i (0 si no tiene)."""
    n = len(P)
    i %= n
    if R[i] <= 0 or (not closed and (i == 0 or i == n - 1)):
        return 0
    a, v, b = P[i - 1], P[i], P[(i + 1) % n]
    d1 = norm(sub(v, a))
    d2 = norm(sub(b, v))
    if abs(cross(d1, d2)) < 1e-12:
        return 0
    theta = math.acos(max(-1, min(1, dot(mul(d1, -1), d2))))
    return R[i] / math.tan(theta / 2)


def rpoly(points, closed=True):
    """Polígono con esquinas redondeadas: points = [(x, y, r), ...]. r=0 deja la esquina viva.

    Devuelve el contorno de la línea media (para trazar) hecho de rectas y arcos.
    """
    P = [(p[0], p[1]) for p in points]
    R = [p[2] if len(p) > 2 else 0 for p in points]
    n = len(P)
    tang = []  # (t_in, t_out, arc or None) por vértice
    for i in range(n):
        if not closed and (i == 0 or i == n - 1):
            tang.append((P[i], P[i], None))
            continue
        a, v, b = P[i - 1], P[i], P[(i + 1) % n]
        d1 = norm(sub(v, a))
        d2 = norm(sub(b, v))
        r = R[i]
        cr = cross(d1, d2)
        if r <= 0 or abs(cr) < 1e-12:
            tang.append((v, v, None))
            continue
        theta = math.acos(max(-1, min(1, dot(mul(d1, -1), d2))))  # ángulo interior
        t = r / math.tan(theta / 2)
        p_in = sub(v, mul(d1, t))
        p_out = add(v, mul(d2, t))
        need_in = t + (_tdist(P, R, i - 1, closed) if (closed or i - 1 > 0) else 0)
        need_out = t + (_tdist(P, R, (i + 1) % n, closed) if (closed or i + 1 < n - 1) else 0)
        if need_in > dist(a, v) + 1e-6 or need_out > dist(v, b) + 1e-6:
            raise ValueError(f"radios demasiado grandes en el vértice {i} {v}: {need_in:.3f}/{dist(a, v):.3f} {need_out:.3f}/{dist(v, b):.3f}")
        dr = 1 if cr > 0 else -1
        # centro: desde p_in hacia el lado del giro
        nrm = left(d1)
        c = add(p_in, mul(nrm, -r * dr))
        tang.append((p_in, p_out, Arc(c, r, ang(c, p_in), ang(c, p_out), dr)))
    segs = []
    rng = range(n) if closed else range(n - 1)
    for i in rng:
        j = (i + 1) % n
        if tang[i][2] is not None:
            segs.append(tang[i][2])
        p0 = tang[i][1]
        p1 = tang[j][0]
        if dist(p0, p1) > 1e-7:
            segs.append(Line(p0, p1))
    if closed:
        # el primer arco quedó al principio; rotamos para empezar en una recta si hay
        pass
    return Contour(segs, closed)


def rrect(x0, y0, x1, y1, r):
    return rpoly([(x0, y0, r), (x1, y0, r), (x1, y1, r), (x0, y1, r)])


def rrect4(x0, y0, x1, y1, r_tl, r_tr, r_br, r_bl):
    return rpoly([(x0, y0, r_tl), (x1, y0, r_tr), (x1, y1, r_br), (x0, y1, r_bl)])


def circle(cx, cy, r):
    return Contour([Arc((cx, cy), r, -math.pi / 2, -math.pi / 2 + TAU, 1, True)], True)


def seg(x0, y0, x1, y1):
    return Contour([Line((x0, y0), (x1, y1))], False)


def arc_open(cx, cy, r, deg0, deg1, d=1):
    return Contour([Arc((cx, cy), r, math.radians(deg0), math.radians(deg1), d)], False)


def capsule(x0, y0, x1, y1, h):
    return seg(x0, y0, x1, y1).outline(h)


# ---------- cortes y booleanas ----------


def sample(contour, step=0.02):
    pts = []
    for s in contour.segs:
        if isinstance(s, Line):
            pts.append(s.p0)
        else:
            n = max(16, int(s.length() / step))
            for i in range(n):
                a = s.a0 + s.dir * s.sweep() * i / n
                pts.append(polar(s.c, s.r, a))
    return pts


def inside_pts(pts, p):
    x, y = p
    c = False
    n = len(pts)
    for i in range(n):
        x0, y0 = pts[i]
        x1, y1 = pts[(i + 1) % n]
        if (y0 > y) != (y1 > y):
            xi = x0 + (y - y0) * (x1 - x0) / (y1 - y0)
            if xi > x:
                c = not c
    return c


class Region:
    """Unión de contornos cerrados (para preguntar si un punto cae adentro)."""

    def __init__(self, *contours):
        self.contours = contours
        self.polys = [sample(c, 0.01) for c in contours]

    def __contains__(self, p):
        return any(inside_pts(poly, p) for poly in self.polys)


def on_seg(s, p, tol=1e-6):
    if isinstance(s, Line):
        d = sub(s.p1, s.p0)
        L = math.hypot(*d)
        t = dot(sub(p, s.p0), d) / (L * L)
        if t < -tol or t > 1 + tol:
            return None
        q = add(s.p0, mul(d, t))
        return t if dist(q, p) < 1e-5 else None
    a = ang(s.c, p)
    if abs(dist(s.c, p) - s.r) > 1e-5:
        return None
    sw = s.sweep()
    x = sweep_len(s.a0, a, s.dir)
    if x > sw + 1e-7:
        if TAU - x < 1e-7:
            x = 0.0
        else:
            return None
    return x / sw if sw > 0 else 0


def split_seg(s, ts):
    """Parte un segmento en los parámetros ts (0..1)."""
    ts = sorted(t for t in ts if 1e-7 < t < 1 - 1e-7)
    out = []
    prev = 0.0
    for t in ts + [1.0]:
        if isinstance(s, Line):
            p0 = add(s.p0, mul(sub(s.p1, s.p0), prev))
            p1 = add(s.p0, mul(sub(s.p1, s.p0), t))
            out.append(Line(p0, p1))
        else:
            sw = s.sweep()
            a0 = s.a0 + s.dir * sw * prev
            a1 = s.a0 + s.dir * sw * t
            out.append(Arc(s.c, s.r, a0, a1, s.dir))
        prev = t
    return out


def mid(s):
    if isinstance(s, Line):
        return mul(add(s.p0, s.p1), 0.5)
    return polar(s.c, s.r, s.a0 + s.dir * s.sweep() / 2)


def cut_pieces(contour, others):
    """Segmentos del contorno partidos en todas sus intersecciones con los contornos de others."""
    pieces = []
    for s in contour.segs:
        ts = []
        for o in others:
            for t in o.segs:
                for p in intersect(s, t):
                    u = on_seg(s, p)
                    v = on_seg(t, p)
                    if u is not None and v is not None:
                        ts.append(u)
        pieces.extend(split_seg(s, ts))
    return pieces


def chain(pieces, closed):
    """Encadena piezas en contornos (por coincidencia de extremos)."""
    pieces = list(pieces)
    out = []
    while pieces:
        cur = [pieces.pop(0)]
        while True:
            e = cur[-1].end()
            k = next((i for i, p in enumerate(pieces) if dist(p.start(), e) < 1e-4), None)
            if k is None:
                break
            cur.append(pieces.pop(k))
        # fusiona arcos consecutivos del mismo círculo
        merged = [cur[0]]
        for s in cur[1:]:
            m = merged[-1]
            if isinstance(m, Arc) and isinstance(s, Arc) and dist(m.c, s.c) < 1e-6 and abs(m.r - s.r) < 1e-6 and m.dir == s.dir:
                merged[-1] = Arc(m.c, m.r, m.a0, s.a1, m.dir) if m.sweep() + s.sweep() < TAU - 1e-6 else replace(m, a1=s.a1, full=True)
            elif isinstance(m, Line) and isinstance(s, Line) and abs(cross(norm(sub(m.p1, m.p0)), norm(sub(s.p1, s.p0)))) < 1e-9 and dot(sub(m.p1, m.p0), sub(s.p1, s.p0)) > 0:
                merged[-1] = Line(m.p0, s.p1)
            else:
                merged.append(s)
        cl = dist(merged[-1].end(), merged[0].start()) < 1e-4
        out.append(Contour(merged, closed and cl))
    return out


def clip_stroke(contour, region_contours, keep="outside"):
    """Corta un contorno (línea media) donde entra en una región; devuelve trozos abiertos."""
    reg = Region(*region_contours)
    pieces = cut_pieces(contour, region_contours)
    kept = [p for p in pieces if ((mid(p) in reg) == (keep == "inside"))]
    if not kept:
        return []
    # rota para que el encadenado empiece después de un corte (contornos cerrados)
    chains = chain(kept, False)
    # une el último con el primero si se tocan (contorno cerrado sin cortes al inicio)
    if contour.closed and len(chains) > 1 and dist(chains[-1].segs[-1].end(), chains[0].segs[0].start()) < 1e-4:
        chains[0] = Contour(chains[-1].segs + chains[0].segs, False)
        chains.pop()
    if contour.closed and len(chains) == 1 and len(kept) == len(pieces):
        return [contour]
    return chains


def boolean(A, B, op):
    """A y B contornos cerrados en el sentido del reloj. op: 'union', 'diff' (A-B), 'inter'."""
    A = A.cw()
    B = B.cw()
    ra, rb = Region(A), Region(B)
    pa = cut_pieces(A, [B])
    pb = cut_pieces(B, [A])
    if op == "union":
        keep = [p for p in pa if mid(p) not in rb] + [p for p in pb if mid(p) not in ra]
    elif op == "diff":
        keep = [p for p in pa if mid(p) not in rb] + [p.reversed() for p in pb if mid(p) in ra]
    else:
        keep = [p for p in pa if mid(p) in rb] + [p for p in pb if mid(p) in ra]
    return chain(keep, True)


def union_all(*cs):
    acc = [cs[0].cw()]
    for c in cs[1:]:
        nxt = []
        c = c.cw()
        merged = False
        for a in acc:
            if not merged and (any(intersect(s, t) for s in a.segs for t in c.segs)):
                r = boolean(a, c, "union")
                c = max(r, key=lambda x: abs(x.area()))
                nxt.extend([x for x in r if x is not c and x.area() < 0])
                merged = True
            else:
                nxt.append(a)
        nxt.append(c)
        acc = nxt
    return acc


def rot_pt(p, a, c):
    s, co = math.sin(a), math.cos(a)
    x, y = p[0] - c[0], p[1] - c[1]
    return (c[0] + x * co - y * s, c[1] + x * s + y * co)


def rotate(contour, deg, c=(12, 12)):
    a = math.radians(deg)
    segs = []
    for s in contour.segs:
        if isinstance(s, Line):
            segs.append(Line(rot_pt(s.p0, a, c), rot_pt(s.p1, a, c)))
        else:
            segs.append(Arc(rot_pt(s.c, a, c), s.r, s.a0 + a, s.a1 + a, s.dir, s.full))
    return Contour(segs, contour.closed)


def translate(contour, dx, dy):
    segs = []
    for s in contour.segs:
        if isinstance(s, Line):
            segs.append(Line((s.p0[0] + dx, s.p0[1] + dy), (s.p1[0] + dx, s.p1[1] + dy)))
        else:
            segs.append(Arc((s.c[0] + dx, s.c[1] + dy), s.r, s.a0, s.a1, s.dir, s.full))
    return Contour(segs, contour.closed)


# ---------- lados en arco: forma() ----------
# Contornos con lados rectos o en arco y esquinas redondeadas exactas (filetes entre rectas y arcos).
#
# forma([(x, y, radio, lado), ...]): cada vértice con su radio de esquina; `lado` es el lado que sale de
# ese vértice hacia el siguiente: "L" (recta) o ("A", s) (arco que se abomba s a la izquierda de la marcha;
# s < 0 se abomba a la derecha). Devuelve un Contour (línea media).


def arco_flecha(p, q, s):
    """Arco de p a q con flecha s (positiva: abombado a la izquierda de la marcha)."""
    c = dist(p, q)
    R = (c * c / 4 + s * s) / (2 * abs(s))
    m = mul(add(p, q), 0.5)
    n = left(norm(sub(q, p)))
    sg = 1 if s > 0 else -1
    centro = add(m, mul(n, -sg * (R - abs(s))))
    return Arc(centro, R, ang(centro, p), ang(centro, q), 1 if s > 0 else -1)


def _pie(seg, C):
    if isinstance(seg, Line):
        d = norm(sub(seg.p1, seg.p0))
        t = (C[0] - seg.p0[0]) * d[0] + (C[1] - seg.p0[1]) * d[1]
        return add(seg.p0, mul(d, t))
    u = norm(sub(C, seg.c))
    return add(seg.c, mul(u, seg.r))


def filete(a, b, rf):
    """Esquina redondeada de radio rf entre a (que termina en V) y b (que empieza en V)."""
    V = a.end()
    t1, t2 = a.t1(), b.t0()
    cr = cross(t1, t2)
    if abs(cr) < 1e-9:
        return a, None, b
    d = -rf if cr > 0 else rf
    oa, ob = a.offset(d), b.offset(d)
    cands = intersect(oa, ob)
    if not cands:
        raise ValueError(f"sin filete posible en {V}")
    C = min(cands, key=lambda q: dist(q, V))
    T1, T2 = _pie(a, C), _pie(b, C)
    arc = Arc(C, rf, ang(C, T1), ang(C, T2), 1 if cr > 0 else -1)
    if arc.sweep() > math.pi:
        raise ValueError(f"filete al revés en {V}")
    return a.with_end(T1), arc, b.with_start(T2)


def forma(verts, cerrado=True):
    n = len(verts)
    lados = []
    rng = range(n) if cerrado else range(n - 1)
    for i in rng:
        x, y, _, lado = verts[i]
        x2, y2 = verts[(i + 1) % n][:2]
        p, q = (x, y), (x2, y2)
        lados.append(Line(p, q) if lado == "L" else arco_flecha(p, q, lado[1]))
    m = len(lados)
    orig = list(lados)
    filetes = [None] * m  # filete al final del lado i
    juntas = range(m) if cerrado else range(m - 1)
    for i in juntas:
        j = (i + 1) % m
        rf = verts[j][2]
        if rf > 0:
            lados[i], filetes[i], lados[j] = filete(lados[i], lados[j], rf)
    segs = []
    for i in range(m):
        L, O = lados[i], orig[i]
        if isinstance(L, Line):
            if L.length() > 1e-6 and (L.p1[0] - L.p0[0]) * (O.p1[0] - O.p0[0]) + (L.p1[1] - L.p0[1]) * (O.p1[1] - O.p0[1]) < 0:
                raise ValueError(f"lado recto invertido en {O.p0}->{O.p1}")
        elif L.sweep() > O.sweep() + 1e-6:
            raise ValueError(f"arco invertido en {O.start()}->{O.end()}")
        segs.append(L)
        if filetes[i] is not None:
            segs.append(filetes[i])
    return Contour([s for s in segs if not (isinstance(s, Line) and s.length() < 1e-9)], cerrado)
