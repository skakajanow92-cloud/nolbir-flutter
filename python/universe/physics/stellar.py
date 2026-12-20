"""Yıldız fiziği ve yıldız üretimi.

Kapsam (v1, ana kol yıldızları):
  * Kroupa (2001) başlangıç kütle fonksiyonu (IMF) ile kütle örnekleme
  * Kütle -> (Teff, ışınım, yarıçap): Mamajek tablosundan log-log enterpolasyon
  * Spektral tip, ana kol ömrü
  * Çokluluk: tekli / ikili / üçlü / dörtlü sistemler

Kaynaklar
---------
* Mamajek, "A Modern Mean Dwarf Stellar Color and Effective Temperature
  Sequence" (sürüm 2022.04.16; Pecaut & Mamajek 2013, ApJS 208, 9).
  Tablodaki kütleler yazarın kendi notuna göre "tentative" (ön) değerlerdir.
  Aşağıdaki tablo, kütlesi monoton azalan alt kümedir (kütle ile enterpolasyon
  için gerekli); satırlar O3V-M9V ana kol ortalamasıdır.
* Kroupa (2001, MNRAS 322, 231): IMF eğimleri 1.3 (0.08-0.5) ve 2.3 (>0.5).
* Çokluluk oranları Raghavan+ (2010) ve Duchêne & Kraus (2013) sonuçlarından
  YAKLAŞIK olarak alınmıştır (değerler bu dosyada elle girilmiş, kaynaktan
  satır satır doğrulanmamıştır): bkz. ``_MULTIPLICITY_POINTS``.

Bilinen sınırlar (bilerek basit tutuldu)
-----------------------------------------
* Ana kol ömrü ``10 Gyr * M/L`` kaba formülüdür; çok kütleli yıldızlarda
  gerçek ömrü 2-3 kat az verir. İleride evrim izleri (MIST/PARSEC) ile değişecek.
* Yaş > ömür olan yıldızlar ``phase="evolved"`` olarak işaretlenir ama özellikleri
  ana kol değerlerinde kalır (dev/beyaz cüce/nötron yıldızı modeli henüz yok).
* Metalisite etkisi yok (tablo Güneş benzeri bileşim içindir).
* Ana kol boyunca ışınım artışı (genç Güneş %70 parlaktı) modellenmiyor.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

from ..address import Address, Level
from ..rng import GEN_VERSION, rng_for
from .. import units as u

# --------------------------------------------------------------- Mamajek tablosu
# (spektral tip, Teff [K], log10(L/Lsun), R/Rsun, M/Msun)

_MS_TABLE: tuple[tuple[str, float, float, float, float], ...] = (
    ("O3V", 44900, 5.82, 13.43, 59.0),
    ("O5V", 41400, 5.54, 11.45, 43.0),
    ("O7V", 37100, 5.18, 9.42, 28.0),
    ("O9V", 33300, 4.82, 7.72, 20.2),
    ("B0V", 31400, 4.65, 7.16, 17.7),
    ("B1V", 26000, 4.13, 5.71, 11.8),
    ("B2V", 20600, 3.43, 4.06, 7.3),
    ("B3V", 17000, 2.99, 3.61, 5.4),
    ("B5V", 15700, 2.77, 3.36, 4.7),
    ("B6V", 14500, 2.57, 3.27, 4.3),
    ("B7V", 14000, 2.48, 2.94, 3.92),
    ("B8V", 12300, 2.19, 2.86, 3.38),
    ("B9V", 10700, 1.86, 2.49, 2.75),
    ("A0V", 9700, 1.58, 2.193, 2.18),
    ("A2V", 8800, 1.38, 2.117, 1.98),
    ("A6V", 7910, 1.05, 1.775, 1.83),
    ("A7V", 7760, 1.00, 1.750, 1.77),
    ("A9V", 7400, 0.92, 1.747, 1.75),
    ("F0V", 7220, 0.86, 1.728, 1.61),
    ("F1V", 7020, 0.79, 1.679, 1.50),
    ("F2V", 6820, 0.71, 1.622, 1.46),
    ("F3V", 6750, 0.67, 1.578, 1.44),
    ("F4V", 6670, 0.62, 1.533, 1.38),
    ("F5V", 6550, 0.56, 1.473, 1.33),
    ("F6V", 6350, 0.43, 1.359, 1.25),
    ("F7V", 6280, 0.39, 1.324, 1.21),
    ("F8V", 6180, 0.29, 1.221, 1.18),
    ("F9V", 6050, 0.22, 1.167, 1.13),
    ("G0V", 5930, 0.13, 1.100, 1.06),
    ("G1V", 5860, 0.08, 1.060, 1.03),
    ("G2V", 5770, 0.01, 1.012, 1.00),
    ("G3V", 5720, -0.01, 1.002, 0.99),
    ("G5V", 5660, -0.05, 0.977, 0.98),
    ("G6V", 5600, -0.10, 0.949, 0.97),
    ("G7V", 5550, -0.13, 0.927, 0.95),
    ("G8V", 5480, -0.17, 0.914, 0.94),
    ("G9V", 5380, -0.26, 0.853, 0.90),
    ("K0V", 5270, -0.34, 0.813, 0.88),
    ("K1V", 5170, -0.39, 0.797, 0.86),
    ("K2V", 5100, -0.43, 0.783, 0.82),
    ("K3V", 4830, -0.55, 0.755, 0.78),
    ("K4V", 4600, -0.69, 0.713, 0.73),
    ("K5V", 4440, -0.76, 0.701, 0.70),
    ("K6V", 4300, -0.86, 0.669, 0.69),
    ("K7V", 4100, -1.00, 0.630, 0.64),
    ("K8V", 3990, -1.06, 0.615, 0.62),
    ("K9V", 3930, -1.10, 0.608, 0.59),
    ("M0V", 3850, -1.16, 0.588, 0.57),
    ("M0.5V", 3770, -1.27, 0.544, 0.54),
    ("M1V", 3660, -1.39, 0.501, 0.50),
    ("M1.5V", 3620, -1.44, 0.482, 0.47),
    ("M2V", 3560, -1.54, 0.446, 0.44),
    ("M2.5V", 3470, -1.64, 0.421, 0.40),
    ("M3V", 3430, -1.79, 0.361, 0.37),
    ("M3.5V", 3270, -2.03, 0.300, 0.27),
    ("M4V", 3210, -2.14, 0.274, 0.23),
    ("M4.5V", 3110, -2.40, 0.217, 0.184),
    ("M5V", 3060, -2.52, 0.196, 0.162),
    ("M5.5V", 2930, -2.79, 0.156, 0.123),
    ("M6V", 2810, -2.98, 0.137, 0.102),
    ("M6.5V", 2740, -3.10, 0.126, 0.093),
    ("M7V", 2680, -3.19, 0.120, 0.090),
    ("M7.5V", 2630, -3.24, 0.116, 0.088),
    ("M8V", 2570, -3.28, 0.114, 0.085),
    ("M8.5V", 2420, -3.47, 0.104, 0.080),
    ("M9V", 2380, -3.52, 0.102, 0.079),
)

# Enterpolasyon dizileri: log10(kütle) artan sırada.
_T_SPT = [r[0] for r in reversed(_MS_TABLE)]
_T_LOGM = np.log10([r[4] for r in reversed(_MS_TABLE)])
_T_LOGTEFF = np.log10([r[1] for r in reversed(_MS_TABLE)])
_T_LOGL = np.array([r[2] for r in reversed(_MS_TABLE)])
_T_LOGR = np.log10([r[3] for r in reversed(_MS_TABLE)])

M_MIN_STAR = 0.08   # Msun, hidrojen yakma sınırına yakın alt sınır
M_MAX_STAR = 59.0   # Msun, tablonun üst sınırı (O3V)

# ----------------------------------------------------- ana kol özellikleri


def main_sequence_properties(mass_msun: float) -> tuple[float, float, float]:
    """Ana kol yıldızı için ``(Teff [K], L/Lsun, R/Rsun)``.

    Mamajek ortalama dizisinden log-log doğrusal enterpolasyon. Bir yıldızın
    kendine özgü sapmaları (aktivite, metalisite) hesaba katılmaz.
    """
    if not (_T_LOGM[0] - 1e-9 <= math.log10(mass_msun) <= _T_LOGM[-1] + 1e-9):
        raise ValueError(
            f"kütle tablo aralığı dışında: {mass_msun} Msun "
            f"({10**_T_LOGM[0]:.3f}-{10**_T_LOGM[-1]:.0f})"
        )
    lm = math.log10(mass_msun)
    teff = 10 ** float(np.interp(lm, _T_LOGM, _T_LOGTEFF))
    lum = 10 ** float(np.interp(lm, _T_LOGM, _T_LOGL))
    rad = 10 ** float(np.interp(lm, _T_LOGM, _T_LOGR))
    return teff, lum, rad


def spectral_type(teff_k: float) -> str:
    """Tabloda ``Teff``'e en yakın (log ölçekte) spektral tip, ör. ``"G2V"``."""
    i = int(np.argmin(np.abs(_T_LOGTEFF - math.log10(teff_k))))
    return _T_SPT[i]


def main_sequence_lifetime_s(mass_msun: float, lum_lsun: float) -> float:
    """Kaba ana kol ömrü: ``10 Gyr * (M/Msun) / (L/Lsun)`` (saniye).

    Güneş için ~10 Gyr verir; çok kütleli yıldızlarda gerçeğin 2-3 kat altında.
    """
    return 1.0e10 * u.JULIAN_YEAR * mass_msun / lum_lsun


# ------------------------------------------------------- Kroupa IMF (örnekleme)

_IMF_BREAK = 0.5
_IMF_ALPHA_LOW = 1.3
_IMF_ALPHA_HIGH = 2.3
# Süreklilik: 1.0 * 0.5^-1.3 = k_high * 0.5^-2.3  =>  k_high = 0.5
_IMF_K_LOW = 1.0
_IMF_K_HIGH = _IMF_K_LOW * _IMF_BREAK ** (_IMF_ALPHA_HIGH - _IMF_ALPHA_LOW)


def _imf_segments(m_min: float, m_max: float):
    if not (M_MIN_STAR - 1e-12 <= m_min < m_max <= M_MAX_STAR + 1e-12):
        raise ValueError("IMF aralığı geçersiz")
    edges = [m_min]
    if m_min < _IMF_BREAK < m_max:
        edges.append(_IMF_BREAK)
    edges.append(m_max)
    segs = []
    for a, b in zip(edges[:-1], edges[1:]):
        if b <= _IMF_BREAK + 1e-12:
            alpha, k = _IMF_ALPHA_LOW, _IMF_K_LOW
        else:
            alpha, k = _IMF_ALPHA_HIGH, _IMF_K_HIGH
        p = 1.0 - alpha
        weight = k * (b**p - a**p) / p
        segs.append((a, b, alpha, weight))
    return segs


def sample_imf_mass(
    u_seg: float, u_in: float, m_min: float = M_MIN_STAR, m_max: float = M_MAX_STAR
) -> float:
    """İki düzgün rastgele sayıdan (segment, segment içi) IMF kütlesi (Msun).

    Ters CDF dönüşümü saf matematikle yapılır (numpy dağılım yöntemlerine
    bağımlı değil), böylece sonuçlar numpy sürümleri arasında kararlıdır.
    """
    segs = _imf_segments(m_min, m_max)
    total = sum(s[3] for s in segs)
    target = u_seg * total
    acc = 0.0
    last = len(segs) - 1
    for i, (a, b, alpha, w) in enumerate(segs):
        if target <= acc + w or i == last:
            p = 1.0 - alpha
            return (a**p + u_in * (b**p - a**p)) ** (1.0 / p)
        acc += w
    raise AssertionError("ulaşılamaz")


def imf_cdf(m: float, m_min: float = M_MIN_STAR, m_max: float = M_MAX_STAR) -> float:
    """Kütle ``m``'den küçük yıldızların oranı (analitik CDF)."""
    segs = _imf_segments(m_min, m_max)
    total = sum(s[3] for s in segs)
    acc = 0.0
    for a, b, alpha, w in segs:
        if m >= b:
            acc += w
        elif m > a:
            p = 1.0 - alpha
            k = w * p / (b**p - a**p)
            acc += k * (m**p - a**p) / p
    return acc / total


# ------------------------------------------------------------- çokluluk

# (kütle Msun, çoklu sistem oranı) - log kütlede doğrusal enterpolasyon.
# YAKLAŞIK: Duchêne & Kraus 2013 / Raghavan+ 2010 genel eğilimi (M cüceleri ~%26,
# Güneş benzeri ~%44, A ~%50, B ~%65-80, O ~%90).
_MULTIPLICITY_POINTS = (
    (0.08, 0.20),
    (0.30, 0.26),
    (1.00, 0.44),
    (2.00, 0.50),
    (5.00, 0.65),
    (16.0, 0.80),
    (59.0, 0.90),
)
# Çoklu sistemler içinde 2/3/4 yıldız payı (Raghavan+ 2010 güneş benzerleri:
# tekli %56, ikili %33, üçlü %8, dörtlü+ %3 => 33:8:3).
_MULT_SPLIT = (0.75, 0.18, 0.07)
MAX_STARS_PER_SYSTEM = 4


def multiplicity_fraction(primary_mass_msun: float) -> float:
    """Birincil yıldız kütlesine göre çoklu sistem olma olasılığı."""
    xs = [math.log10(p[0]) for p in _MULTIPLICITY_POINTS]
    ys = [p[1] for p in _MULTIPLICITY_POINTS]
    return float(np.interp(math.log10(primary_mass_msun), xs, ys))


# ---------------------------------------------------------------- Star

@dataclass(frozen=True, slots=True)
class Star:
    address: Address
    mass: float            # kg
    age: float             # s
    luminosity: float      # W
    radius: float          # m
    teff: float            # K
    spectral_type: str
    ms_lifetime: float     # s
    phase: str             # "main_sequence" | "evolved"

    @property
    def mass_msun(self) -> float:
        return self.mass / u.M_SUN

    @property
    def luminosity_lsun(self) -> float:
        return self.luminosity / u.L_SUN

    @property
    def radius_rsun(self) -> float:
        return self.radius / u.R_SUN

    @property
    def age_gyr(self) -> float:
        return self.age / (1e9 * u.JULIAN_YEAR)

    def __str__(self) -> str:
        return (
            f"{self.address} {self.spectral_type} "
            f"M={self.mass_msun:.3f} Msun L={self.luminosity_lsun:.4g} Lsun "
            f"R={self.radius_rsun:.3f} Rsun T={self.teff:.0f} K [{self.phase}]"
        )


def make_star(address: Address, mass_msun: float, age_s: float) -> Star:
    """Kütle ve yaştan ``Star`` oluşturur (ana kol özellikleri)."""
    teff, lum, rad = main_sequence_properties(mass_msun)
    life = main_sequence_lifetime_s(mass_msun, lum)
    return Star(
        address=address,
        mass=mass_msun * u.M_SUN,
        age=age_s,
        luminosity=lum * u.L_SUN,
        radius=rad * u.R_SUN,
        teff=teff,
        spectral_type=spectral_type(teff),
        ms_lifetime=life,
        phase="main_sequence" if age_s < life else "evolved",
    )


# ------------------------------------------------------- sistem üretimi


def sample_system_stars(
    universe_seed: int,
    system: Address,
    age_s: float,
    gen_version: int = GEN_VERSION,
) -> list[Star]:
    """Bir yıldız sisteminin yıldızlarını üretir (kütleye göre azalan sırada).

    ``system`` bir SYSTEM adresi olmalıdır; yıldız adresleri ``system.s0, s1, ...``
    olur (s0 en kütleli). Aynı girdiler her zaman aynı sonucu verir.

    Not: birincil kütle IMF'ten çekilir, eşler kütle oranı ``q ~ U(q_min, 1)``
    ile eklenir (Raghavan+ 2010: güneş benzerlerinde yaklaşık düzgün).
    Hiyerarşik yörünge yapısı (hangi yıldız kiminle çift) yörünge modülünde
    belirlenecek.
    """
    if system.level != Level.SYSTEM:
        raise ValueError("sample_system_stars bir SYSTEM adresi ister")
    rng = rng_for(universe_seed, system, "stellar", gen_version)

    u_seg, u_in, u_mult, u_split = rng.random(4)
    m1 = sample_imf_mass(float(u_seg), float(u_in))

    n = 1
    if float(u_mult) < multiplicity_fraction(m1):
        c0, c1 = _MULT_SPLIT[0], _MULT_SPLIT[0] + _MULT_SPLIT[1]
        n = 2 if float(u_split) < c0 else (3 if float(u_split) < c1 else 4)

    masses = [m1]
    q_min = max(0.1, M_MIN_STAR / m1)
    q_min = min(q_min, 1.0)
    for _ in range(n - 1):
        q = q_min + float(rng.random()) * (1.0 - q_min)
        masses.append(max(M_MIN_STAR, m1 * q))

    masses.sort(reverse=True)
    return [
        make_star(system.child(Level.STAR, i), m, age_s) for i, m in enumerate(masses)
    ]
