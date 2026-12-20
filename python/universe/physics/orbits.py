"""Yörünge mekaniği, kararlılık kriterleri ve çoklu yıldız hiyerarşisi.

İçerik
------
1. ``KeplerOrbit``: Kepler elemanlarından analitik konum/hız. Yörüngeler
   *simüle edilmez*; ``t`` anındaki durum doğrudan formülle hesaplanır.
2. Kararlılık kriterleri:
   * Holman & Wiegert (1999): çift yıldızda gezegen kararlılığı
     (S-tipi: tek yıldız çevresi, P-tipi: çiftin çevresi).
   * Mardling & Aarseth (2001): hiyerarşik üçlü/dörtlü sistemlerin kararlılığı.
3. ``generate_stellar_hierarchy``: bir sistemdeki yıldızları ikili ağaç olarak
   yörüngelere bağlar (ikili, üçlü, 2+2 ve 3+1 dörtlü).

Kaynaklar (formül ve katsayılar kaynaktan doğrulandı)
-----------------------------------------------------
* Holman & Wiegert 1999, AJ 117, 621, denklem 1 (S-tipi) ve 3 (P-tipi).
  Geçerlilik: S-tipi 0.1<=mu<=0.9, e<=0.8; P-tipi 0.1<=mu<=0.5, e<=0.7. Dışına
  çıkışlar bu dosyada belgelenmiş basit ölçeklemelerle genişletilmiştir.
* Mardling & Aarseth 2001: ``a_out(1-e_out) > 2.8 [(1+q_out)(1+e_out)/sqrt(1-e_out)]^(2/5)
  (1 - 0.3 i/180) a_in``, ``q_out = m3/(m1+m2)``.
* Raghavan+ 2010, ApJS 190, 1: çift yıldız periyodu log-normal,
  ``log10 P[gün] ~ N(5.03, 2.28)``; P < 12 gün için dairesel, üstünde eksantriklik
  yaklaşık düz dağılım.

Modelleme tercihleri (veri değil, tasarım kararı)
-------------------------------------------------
* Periyot dağılımı kütleden bağımsız uygulanır (Raghavan güneş benzerleri içindir).
* Eksantriklik P>12 günde ``U(0, 0.9)``.
* Sistem düzlemi kök yörüngenin düzlemidir; alt yörüngelerin eğimi ``|N(0, 15 derece)|``
  (yaklaşık eş düzlemli).
* Dörtlülerde 2+2 ve 3+1 yapıları eşit olasılıklı.
* Üst sınır: kök yörünge ``a <= 5e4 AU``; her alt seviye için 20 kat küçülür.
* Alt yörüngesi olan (iç içe) düğümlerde dış yörünge, MA01 kararlılığına koşullu
  olarak kesilmiş log-normal dağılımdan çekilir (sınıra yapay yığılma olmaz).
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from statistics import NormalDist
from typing import Iterator

import numpy as np

from .. import units as u
from ..address import Address
from ..rng import GEN_VERSION, rng_for
from .stellar import Star

TWO_PI = 2.0 * math.pi

# ----------------------------------------------------------------- Kepler


def solve_kepler(mean_anomaly: float, e: float) -> float:
    """Kepler denklemi ``E - e sin E = M`` çözümü (0 <= e < 1), E in [-pi, pi].

    Danby başlangıç tahmini + Newton; 0.999 gibi yüksek e için de yakınsar.
    """
    if not 0.0 <= e < 1.0:
        raise ValueError("eksantriklik 0 <= e < 1 olmalı")
    m = (mean_anomaly + math.pi) % TWO_PI - math.pi
    if e == 0.0:
        return m
    sign = 1.0 if math.sin(m) >= 0 else -1.0
    ecc_anom = m + 0.85 * e * sign
    for _ in range(100):
        f = ecc_anom - e * math.sin(ecc_anom) - m
        fp = 1.0 - e * math.cos(ecc_anom)
        step = f / fp
        ecc_anom -= step
        if abs(step) < 1e-15:
            break
    return ecc_anom


def _rotation_matrix(inc: float, lan: float, argp: float) -> np.ndarray:
    """Yörünge düzleminden referans çerçevesine: Rz(lan) Rx(inc) Rz(argp)."""
    cO, sO = math.cos(lan), math.sin(lan)
    ci, si = math.cos(inc), math.sin(inc)
    cw, sw = math.cos(argp), math.sin(argp)
    return np.array(
        [
            [cO * cw - sO * sw * ci, -cO * sw - sO * cw * ci, sO * si],
            [sO * cw + cO * sw * ci, -sO * sw + cO * cw * ci, -cO * si],
            [sw * si, cw * si, ci],
        ]
    )


@dataclass(frozen=True, slots=True)
class KeplerOrbit:
    """Göreli Kepler yörüngesi (ikincil cismin birincile göre yörüngesi).

    a    yarı büyük eksen [m]
    e    eksantriklik (0 <= e < 1)
    inc  eğim [rad], lan çıkış düğümü boylamı [rad], argp enberi argümanı [rad]
    m0   t=0 anındaki ortalama anomali [rad]
    gm   G * (m_birincil + m_ikincil) [m^3/s^2]
    """

    a: float
    e: float
    inc: float
    lan: float
    argp: float
    m0: float
    gm: float

    def __post_init__(self) -> None:
        if not self.a > 0:
            raise ValueError("a > 0 olmalı")
        if not 0.0 <= self.e < 1.0:
            raise ValueError("0 <= e < 1 olmalı")
        if not self.gm > 0:
            raise ValueError("gm > 0 olmalı")

    # -- türetilmiş büyüklükler
    @property
    def mean_motion(self) -> float:
        return math.sqrt(self.gm / self.a**3)

    @property
    def period(self) -> float:
        return TWO_PI / self.mean_motion

    @property
    def periapsis(self) -> float:
        return self.a * (1.0 - self.e)

    @property
    def apoapsis(self) -> float:
        return self.a * (1.0 + self.e)

    # -- zamana bağlı büyüklükler
    def mean_anomaly(self, t: float) -> float:
        return self.m0 + self.mean_motion * t

    def eccentric_anomaly(self, t: float) -> float:
        return solve_kepler(self.mean_anomaly(t), self.e)

    def true_anomaly(self, t: float) -> float:
        ea = self.eccentric_anomaly(t)
        return 2.0 * math.atan2(
            math.sqrt(1.0 + self.e) * math.sin(ea / 2.0),
            math.sqrt(1.0 - self.e) * math.cos(ea / 2.0),
        )

    def state(self, t: float) -> tuple[np.ndarray, np.ndarray]:
        """``t`` anında göreli (konum [m], hız [m/s]) vektörleri."""
        ea = self.eccentric_anomaly(t)
        cE, sE = math.cos(ea), math.sin(ea)
        e = self.e
        b = self.a * math.sqrt(1.0 - e * e)
        n = self.mean_motion
        denom = 1.0 - e * cE
        pos = np.array([self.a * (cE - e), b * sE, 0.0])
        vel = np.array([-self.a * n * sE / denom, b * n * cE / denom, 0.0])
        rot = _rotation_matrix(self.inc, self.lan, self.argp)
        return rot @ pos, rot @ vel

    def position(self, t: float) -> np.ndarray:
        return self.state(t)[0]

    def velocity(self, t: float) -> np.ndarray:
        return self.state(t)[1]

    def angular_momentum_direction(self) -> np.ndarray:
        """Yörünge düzleminin birim normali."""
        si, ci = math.sin(self.inc), math.cos(self.inc)
        return np.array(
            [si * math.sin(self.lan), -si * math.cos(self.lan), ci]
        )


def mutual_inclination_angles(inc1: float, lan1: float, inc2: float, lan2: float) -> float:
    """İki yörünge düzlemi arasındaki açı [rad]."""
    c = math.cos(inc1) * math.cos(inc2) + math.sin(inc1) * math.sin(inc2) * math.cos(
        lan1 - lan2
    )
    return math.acos(max(-1.0, min(1.0, c)))


def mutual_inclination(o1: KeplerOrbit, o2: KeplerOrbit) -> float:
    return mutual_inclination_angles(o1.inc, o1.lan, o2.inc, o2.lan)


def hill_radius(a: float, e: float, m: float, m_central: float) -> float:
    """Hill yarıçapı: ``a (1-e) (m / 3 M)^(1/3)`` [m]."""
    return a * (1.0 - e) * (m / (3.0 * m_central)) ** (1.0 / 3.0)


# ------------------------------------------------------ kararlılık kriterleri

_MA_C = 2.8


def mardling_aarseth_periapsis_factor(q_out: float, e_out: float, inc_mut: float) -> float:
    """MA01: dış yörüngenin enberisi ``a_out(1-e_out)`` en az bu çarpan kere ``a_in`` olmalı.

    ``q_out = m3 / (m1 + m2)``; ``inc_mut`` iki yörünge arası açı [rad].
    """
    return (
        _MA_C
        * ((1.0 + q_out) * (1.0 + e_out) / math.sqrt(1.0 - e_out)) ** 0.4
        * (1.0 - 0.3 * inc_mut / math.pi)
    )


def mardling_aarseth_critical_ratio(q_out: float, e_out: float, inc_mut: float = 0.0) -> float:
    """MA01 kritik ``a_out / a_in`` oranı (üstü kararlı)."""
    return mardling_aarseth_periapsis_factor(q_out, e_out, inc_mut) / (1.0 - e_out)


def is_hierarchically_stable(
    a_in: float, a_out: float, e_out: float, q_out: float, inc_mut: float = 0.0
) -> bool:
    return a_out * (1.0 - e_out) >= mardling_aarseth_periapsis_factor(
        q_out, e_out, inc_mut
    ) * a_in


def holman_wiegert_s_type(a_b: float, e_b: float, mu: float) -> float:
    """S-tipi (tek yıldız çevresi) en büyük kararlı gezegen yarı büyük ekseni [m].

    HW99 denklem 1. ``mu = m_pertürbe / (m_merkez + m_pertürbe)``, ``a_b`` ve
    ``e_b`` çift yıldız yörüngesi. Geçerlilik: 0.1<=mu<=0.9, e<=0.8.
    Genişletmeler: mu<0.1 için mu=0.1 değeri (muhafazakar), mu>0.9 için Hill
    ölçeği ``(1-mu)^(1/3)`` (HW99 §3.1), e>0.8 için enberiyle ölçekleme.
    """
    e_eff = min(e_b, 0.8)
    mu_eff = min(max(mu, 0.1), 0.9)
    ratio = (
        0.464
        - 0.380 * mu_eff
        - 0.631 * e_eff
        + 0.586 * mu_eff * e_eff
        + 0.150 * e_eff**2
        - 0.198 * mu_eff * e_eff**2
    )
    if mu > 0.9:
        ratio *= ((1.0 - min(mu, 1.0 - 1e-9)) / 0.1) ** (1.0 / 3.0)
    if e_b > 0.8:
        ratio *= (1.0 - e_b) / (1.0 - 0.8)
    return max(ratio, 0.0) * a_b


def holman_wiegert_p_type(a_b: float, e_b: float, mu: float) -> float:
    """P-tipi (çiftin çevresi) en küçük kararlı gezegen yarı büyük ekseni [m].

    HW99 denklem 3. Geçerlilik: 0.1<=mu<=0.5 (mu ile 1-mu eşdeğer, bu yüzden
    ``min(mu, 1-mu)`` kullanılır), e<=0.7. e>0.7 için ``(1+e)`` ile ölçekleme
    (a_c(e=0)=2.3 -> a_c(e=0.7)=4.1 oranı ~1+e ile uyumlu).
    """
    mu_eff = min(mu, 1.0 - mu)
    mu_eff = min(max(mu_eff, 0.1), 0.5)
    e_eff = min(e_b, 0.7)
    ratio = (
        1.60
        + 5.10 * e_eff
        - 2.22 * e_eff**2
        + 4.12 * mu_eff
        - 4.27 * e_eff * mu_eff
        - 5.09 * mu_eff**2
        + 4.61 * e_eff**2 * mu_eff**2
    )
    if e_b > 0.7:
        ratio *= (1.0 + e_b) / 1.7
    return ratio * a_b


# ------------------------------------------------------------- hiyerarşi


@dataclass(frozen=True, slots=True)
class HierarchyNode:
    """İkili ağaç düğümü: yaprak = yıldız, iç düğüm = iki alt ağacın yörüngesi.

    İç düğümde ``orbit``, ikinci çocuğun birinci çocuğa göre göreli yörüngesidir
    (``gm`` iki alt ağacın toplam kütlesi ile hesaplanır).
    """

    mass: float                                      # kg (alt ağacın toplam kütlesi)
    star_index: int | None = None                    # yaprak ise yıldız sırası (s0, s1, ...)
    radius: float = 0.0                              # yaprak ise yıldız yarıçapı [m]
    children: tuple["HierarchyNode", "HierarchyNode"] | None = None
    orbit: KeplerOrbit | None = None

    @property
    def is_leaf(self) -> bool:
        return self.children is None

    def star_indices(self) -> list[int]:
        if self.is_leaf:
            return [self.star_index]  # type: ignore[list-item]
        return [i for c in self.children for i in c.star_indices()]  # type: ignore[union-attr]

    def orbits(self) -> list[KeplerOrbit]:
        if self.is_leaf:
            return []
        return [self.orbit] + [o for c in self.children for o in c.orbits()]  # type: ignore[list-item, union-attr]

    def states(self, t: float) -> dict[int, tuple[np.ndarray, np.ndarray]]:
        """Her yıldızın bu düğümün kütle merkezine göre (konum, hız) durumu."""
        if self.is_leaf:
            return {self.star_index: (np.zeros(3), np.zeros(3))}  # type: ignore[dict-item]
        c1, c2 = self.children  # type: ignore[misc]
        rel_pos, rel_vel = self.orbit.state(t)  # type: ignore[union-attr]
        f1 = -c2.mass / self.mass   # birinci çocuğun payı
        f2 = c1.mass / self.mass    # ikinci çocuğun payı
        out: dict[int, tuple[np.ndarray, np.ndarray]] = {}
        for child, f in ((c1, f1), (c2, f2)):
            off_p, off_v = f * rel_pos, f * rel_vel
            for idx, (p, v) in child.states(t).items():
                out[idx] = (p + off_p, v + off_v)
        return out


def walk(
    node: HierarchyNode, parent: HierarchyNode | None = None
) -> Iterator[tuple[HierarchyNode, HierarchyNode | None]]:
    """(düğüm, ebeveyn) çiftlerini önce-derinlik gezer."""
    yield node, parent
    if node.children:
        for c in node.children:
            yield from walk(c, node)


def find_leaf(root: HierarchyNode, star_index: int) -> HierarchyNode:
    for node, _ in walk(root):
        if node.is_leaf and node.star_index == star_index:
            return node
    raise KeyError(star_index)


def circumstellar_stability_limit(root: HierarchyNode, star_index: int) -> float | None:
    """Tek bir yıldızın etrafındaki en büyük kararlı gezegen yarı büyük ekseni [m].

    Yıldızdan köke giden her atadaki (yıldız tarafı | kardeş alt ağaç) çiftine
    HW99 S-tipi uygulanır, en küçüğü alınır. Kardeş alt ağaç tek bir nokta
    kütle gibi ele alınır (gezegen yörüngesi kardeşin iç yapısından çok küçükken
    geçerli). Tekli yıldız için ``None`` (sınır yok).
    """
    leaf = find_leaf(root, star_index)
    if root is leaf:
        return None
    parents: dict[int, HierarchyNode] = {}
    for node, parent in walk(root):
        if parent is not None:
            parents[id(node)] = parent
    limits = []
    cur = leaf
    while id(cur) in parents:
        par = parents[id(cur)]
        sibling = par.children[1] if par.children[0] is cur else par.children[0]  # type: ignore[index]
        mu = sibling.mass / (cur.mass + sibling.mass)
        orb = par.orbit
        limits.append(holman_wiegert_s_type(orb.a, orb.e, mu))  # type: ignore[union-attr]
        cur = par
    return min(limits)


def circumbinary_stability_limits(
    root: HierarchyNode, node: HierarchyNode
) -> tuple[float, float | None]:
    """İç düğüm (çift) için ``(iç sınır, dış sınır)`` [m].

    İç sınır: HW99 P-tipi. Dış sınır: bu çiftin ebeveynine göre S-tipi sınırı
    (kök ise ``None``).
    """
    if node.is_leaf:
        raise ValueError("circumbinary sınır bir yaprak için tanımsız")
    c1, c2 = node.children  # type: ignore[misc]
    mu = c2.mass / node.mass
    orb = node.orbit  # type: ignore[assignment]
    inner = holman_wiegert_p_type(orb.a, orb.e, mu)
    parent = None
    for n, p in walk(root):
        if n is node:
            parent = p
            break
    outer = None
    if parent is not None:
        sib = parent.children[1] if parent.children[0] is node else parent.children[0]  # type: ignore[index]
        mu_p = sib.mass / (node.mass + sib.mass)
        outer = holman_wiegert_s_type(parent.orbit.a, parent.orbit.e, mu_p)  # type: ignore[union-attr]
    return inner, outer


# ------------------------------------------------------ hiyerarşi üretimi

LOGP_MEAN = 5.03          # log10(gün), Raghavan+ 2010
LOGP_SIGMA = 2.28
CIRCULARIZATION_DAYS = 12.0
E_MAX = 0.9
MUTUAL_INC_SIGMA = math.radians(15.0)
A_MAX_ROOT = 5.0e4 * u.AU
A_DEPTH_FACTOR = 20.0
CONTACT_FACTOR = 4.0      # a (1-e) >= 4 * (R1 + R2) yaprak yıldızlar için


def _clip01(x: float) -> float:
    return min(max(float(x), 1e-12), 1.0 - 1e-12)


def _period_days(a: float, gm: float) -> float:
    return TWO_PI * math.sqrt(a**3 / gm) / u.DAY


def _a_from_period_days(p_days: float, gm: float) -> float:
    return (gm * (p_days * u.DAY / TWO_PI) ** 2) ** (1.0 / 3.0)


def _structure(n: int, u_struct: float):
    """Yıldız sırası ``0..n-1`` için ikili ağaç şeması (iç içe demetler)."""
    if n == 1:
        return 0
    if n == 2:
        return (0, 1)
    if n == 3:
        return ((0, 1), 2)
    if n == 4:
        return ((0, 1), (2, 3)) if u_struct < 0.5 else (((0, 1), 2), 3)
    raise ValueError("en çok 4 yıldız desteklenir")


def generate_stellar_hierarchy(
    universe_seed: int,
    system: Address,
    stars: list[Star],
    gen_version: int = GEN_VERSION,
) -> HierarchyNode:
    """Sistemin yıldızlarını kararlı bir yörünge hiyerarşisine bağlar.

    ``stars`` kütleye göre azalan sırada olmalı (``sample_system_stars`` çıktısı).
    Tekli yıldız için tek yapraklı düğüm döner. Aynı girdi aynı sonucu verir.
    """
    if not stars:
        raise ValueError("en az bir yıldız gerekli")
    rng = rng_for(universe_seed, system, "orbits.stars", gen_version)
    u_struct = float(rng.random())
    spec = _structure(len(stars), u_struct)
    inc_dist = NormalDist(0.0, MUTUAL_INC_SIGMA)
    logp_dist = NormalDist(LOGP_MEAN, LOGP_SIGMA)

    def build(sp, depth: int) -> HierarchyNode:
        if isinstance(sp, int):
            s = stars[sp]
            return HierarchyNode(mass=s.mass, star_index=sp, radius=s.radius)
        c1 = build(sp[0], depth + 1)
        c2 = build(sp[1], depth + 1)
        draws = [float(x) for x in rng.random(7)]
        u_p, u_e, u_inc, u_lan, u_argp, u_m0, u_jit = draws

        total_mass = c1.mass + c2.mass
        gm = u.G * total_mass
        a_max = A_MAX_ROOT / (A_DEPTH_FACTOR**depth)
        r_leaf_sum = sum(c.radius for c in (c1, c2) if c.is_leaf)
        a_floor = CONTACT_FACTOR * r_leaf_sum

        inc = 0.0 if depth == 0 else min(abs(inc_dist.inv_cdf(_clip01(u_inc))), math.pi / 2)
        lan = TWO_PI * u_lan
        argp = TWO_PI * u_argp
        m0 = TWO_PI * u_m0

        def needed_a(ecc: float) -> float:
            """Temas + hiyerarşik kararlılık için gereken en küçük yarı büyük eksen."""
            amin = a_floor / (1.0 - ecc)
            for child, sib in ((c1, c2), (c2, c1)):
                if child.is_leaf:
                    continue
                q_out = sib.mass / child.mass
                imut = mutual_inclination_angles(child.orbit.inc, child.orbit.lan, inc, lan)  # type: ignore[union-attr]
                peri = mardling_aarseth_periapsis_factor(q_out, ecc, imut) * child.orbit.a  # type: ignore[union-attr]
                amin = max(amin, peri / (1.0 - ecc))
            return amin

        has_inner_orbit = not (c1.is_leaf and c2.is_leaf)
        a_lo = max(a_floor, 1e-6 * u.AU)
        e = 0.0
        if has_inner_orbit:
            # Dış yörünge: eksantriklik önce çekilir, kararlılık alt sınırı bu e'ye göre
            # hesaplanır ve periyot bu sınırın üstündeki kesilmiş dağılımdan çekilir.
            e = u_e * E_MAX
            amin = needed_a(e)
            if amin > a_max:
                e = 0.0
                amin = needed_a(0.0)
            a_lo = max(a_lo, amin)
        a_hi = max(a_max, a_lo * 1.0001)

        lp_lo = math.log10(_period_days(a_lo, gm))
        lp_hi = math.log10(_period_days(a_hi, gm))
        cdf_lo, cdf_hi = logp_dist.cdf(lp_lo), logp_dist.cdf(lp_hi)
        x = logp_dist.inv_cdf(_clip01(cdf_lo + u_p * (cdf_hi - cdf_lo)))
        p_days = 10.0**x
        a = _a_from_period_days(p_days, gm)

        if not has_inner_orbit:
            # İkili: Raghavan'a göre P < 12 gün dairesel, üstü düz eksantriklik
            e = 0.0 if p_days < CIRCULARIZATION_DAYS else u_e * E_MAX
            amin = needed_a(e)
            if a < amin:  # yüksek e ile enberi temasa giriyorsa a'yı yükselt
                a = amin * (1.0 + 0.25 * u_jit)
        elif p_days < CIRCULARIZATION_DAYS:
            e = 0.0       # dairesel yapmak MA01 koşulunu gevşetir, kararlılık korunur
        a = max(a, a_lo)

        orbit = KeplerOrbit(a=a, e=e, inc=inc, lan=lan, argp=argp, m0=m0, gm=gm)
        return HierarchyNode(mass=total_mass, children=(c1, c2), orbit=orbit)

    return build(spec, 0)


def describe_hierarchy(root: HierarchyNode, indent: str = "") -> str:
    """İnsan okunur kısa özet (hata ayıklama / sunum için)."""
    if root.is_leaf:
        return f"{indent}s{root.star_index}  {root.mass / u.M_SUN:.3f} Msun"
    o = root.orbit
    assert o is not None
    lines = [
        f"{indent}orbit a={o.a / u.AU:.4g} AU  P={o.period / u.JULIAN_YEAR:.4g} yr  "
        f"e={o.e:.2f}  i={math.degrees(o.inc):.1f} deg  M={root.mass / u.M_SUN:.3f} Msun"
    ]
    for c in root.children:  # type: ignore[union-attr]
        lines.append(describe_hierarchy(c, indent + "  "))
    return "\n".join(lines)
