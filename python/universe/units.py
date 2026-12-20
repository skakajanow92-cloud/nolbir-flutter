"""Fiziksel sabitler ve birimler. Dahili birim sistemi SI: metre, kilogram, saniye, kelvin.

Değerler CODATA 2018 / IAU 2015 nominal değerleridir. Kütleler, IAU'nun
nominal GM değerlerinin G'ye bölünmesiyle türetilir (GM, kütleden çok daha
kesin bilinir).
"""

from __future__ import annotations

import math

# ----------------------------------------------------------- temel sabitler

C = 299_792_458.0                      # m/s, ışık hızı (tam)
G = 6.674_30e-11                       # m^3 kg^-1 s^-2
SIGMA_SB = 5.670_374_419e-8            # W m^-2 K^-4, Stefan-Boltzmann
K_B = 1.380_649e-23                    # J/K, Boltzmann (tam)
H_PLANCK = 6.626_070_15e-34            # J s (tam)
M_PROTON = 1.672_621_923_69e-27        # kg

# ----------------------------------------------------------------- zaman

DAY = 86_400.0                         # s
JULIAN_YEAR = 365.25 * DAY             # s = 31_557_600

# ------------------------------------------------------------- uzunluklar

AU = 149_597_870_700.0                 # m (tam, IAU 2012)
LIGHT_YEAR = C * JULIAN_YEAR           # m = 9.4607304725808e15
PARSEC = AU * 648_000.0 / math.pi      # m = 3.0856775814913673e16
KPC = 1e3 * PARSEC
MPC = 1e6 * PARSEC
KM = 1e3

# ------------------------------------------------------------------ Güneş

GM_SUN = 1.327_124_4e20                # m^3/s^2 (IAU nominal)
M_SUN = GM_SUN / G                     # kg ~ 1.98841e30
R_SUN = 6.957e8                        # m (IAU nominal)
L_SUN = 3.828e26                       # W (IAU nominal)
T_EFF_SUN = 5772.0                     # K (IAU nominal)

# ------------------------------------------------------------------ Dünya

GM_EARTH = 3.986_004e14                # m^3/s^2 (IAU nominal)
M_EARTH = GM_EARTH / G                 # kg ~ 5.9722e24
R_EARTH = 6.3781e6                     # m, ekvator yarıçapı (IAU nominal)
R_EARTH_MEAN = 6.371e6                 # m, ortalama yarıçap

# ---------------------------------------------------------------- Jüpiter

GM_JUPITER = 1.266_865_3e17            # m^3/s^2 (IAU nominal)
M_JUPITER = GM_JUPITER / G             # kg ~ 1.8982e27
R_JUPITER = 7.1492e7                   # m, ekvator yarıçapı (IAU nominal)

# ------------------------------------------------------ yardımcı dönüşümler


def m_to_au(x: float) -> float:
    return x / AU


def au_to_m(x: float) -> float:
    return x * AU


def m_to_ly(x: float) -> float:
    return x / LIGHT_YEAR


def ly_to_m(x: float) -> float:
    return x * LIGHT_YEAR


def m_to_pc(x: float) -> float:
    return x / PARSEC


def pc_to_m(x: float) -> float:
    return x * PARSEC


def kg_to_msun(x: float) -> float:
    return x / M_SUN


def msun_to_kg(x: float) -> float:
    return x * M_SUN


def kg_to_mearth(x: float) -> float:
    return x / M_EARTH


def mearth_to_kg(x: float) -> float:
    return x * M_EARTH


# --------------------------------------------------- sık kullanılan formüller


def blackbody_luminosity(radius_m: float, t_eff_k: float) -> float:
    """L = 4 pi R^2 sigma T^4 (W)."""
    return 4.0 * math.pi * radius_m**2 * SIGMA_SB * t_eff_k**4


def orbital_period(semi_major_axis_m: float, central_gm: float) -> float:
    """Kepler 3. yasa: T = 2 pi sqrt(a^3 / GM) (s)."""
    return 2.0 * math.pi * math.sqrt(semi_major_axis_m**3 / central_gm)


def schwarzschild_radius(mass_kg: float) -> float:
    """r_s = 2 G M / c^2 (m)."""
    return 2.0 * G * mass_kg / C**2


def escape_velocity(mass_kg: float, radius_m: float) -> float:
    """v_esc = sqrt(2 G M / r) (m/s)."""
    return math.sqrt(2.0 * G * mass_kg / radius_m)
