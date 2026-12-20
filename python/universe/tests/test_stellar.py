import math

import numpy as np
import pytest

from universe import units as u
from universe.address import Address, Level
from universe.physics import stellar as st

SYS = Address.parse("7/42/3/981")


def rel(a, b):
    return abs(a - b) / abs(b)


# ------------------------------------------------------------ tablo bütünlüğü

def test_table_monotonic():
    assert np.all(np.diff(st._T_LOGM) > 0)
    # kütle arttıkça Teff, L, R de artmalı (ana kol)
    assert np.all(np.diff(st._T_LOGTEFF) > 0)
    assert np.all(np.diff(st._T_LOGL) > 0)
    assert np.all(np.diff(st._T_LOGR) > 0)


def test_table_node_reproduced():
    teff, lum, rad = st.main_sequence_properties(1.00)  # G2V
    assert teff == pytest.approx(5770, rel=1e-6)
    assert lum == pytest.approx(10**0.01, rel=1e-6)
    assert rad == pytest.approx(1.012, rel=1e-6)


def test_out_of_range():
    with pytest.raises(ValueError):
        st.main_sequence_properties(0.05)
    with pytest.raises(ValueError):
        st.main_sequence_properties(100)


# ------------------------------------------------ gerçek yıldızlarla karşılaştırma

def test_sun_like():
    teff, lum, rad = st.main_sequence_properties(1.0)
    assert rel(teff, u.T_EFF_SUN) < 0.01
    assert rel(lum, 1.0) < 0.05
    assert rel(rad, 1.0) < 0.02


def test_alpha_centauri_a():
    # gerçek: 1.1 Msun, 1.52 Lsun, 1.22 Rsun, 5790 K (ortalama dizi, bireysel sapma payı var)
    teff, lum, rad = st.main_sequence_properties(1.1)
    assert rel(lum, 1.52) < 0.15
    assert rel(rad, 1.22) < 0.12
    assert rel(teff, 5790) < 0.05


def test_alpha_centauri_b():
    # gerçek: 0.907 Msun, 0.50 Lsun, 0.86 Rsun, 5260 K
    teff, lum, rad = st.main_sequence_properties(0.907)
    assert rel(lum, 0.50) < 0.20
    assert rel(rad, 0.86) < 0.05
    assert rel(teff, 5260) < 0.05


def test_proxima():
    # gerçek: 0.122 Msun, 0.0015 Lsun, 0.154 Rsun, 3042 K
    teff, lum, rad = st.main_sequence_properties(0.122)
    assert rel(lum, 0.0015) < 0.15
    assert rel(rad, 0.154) < 0.05
    assert rel(teff, 3042) < 0.06


def test_spectral_type():
    assert st.spectral_type(5772) == "G2V"
    assert st.spectral_type(3850) == "M0V"
    assert st.spectral_type(9700) == "A0V"
    assert st.spectral_type(2400).startswith("M")


def test_lifetime_sun():
    _, lum, _ = st.main_sequence_properties(1.0)
    t = st.main_sequence_lifetime_s(1.0, lum) / (1e9 * u.JULIAN_YEAR)
    assert 8.5 < t < 11.5


def test_lifetime_decreases_with_mass():
    def life(m):
        return st.main_sequence_lifetime_s(m, st.main_sequence_properties(m)[1])
    ms = [0.1, 0.5, 1, 2, 5, 20, 50]
    assert all(life(a) > life(b) for a, b in zip(ms, ms[1:]))


# ----------------------------------------------------------------- IMF

def test_imf_cdf_bounds():
    assert st.imf_cdf(st.M_MIN_STAR) == pytest.approx(0.0, abs=1e-12)
    assert st.imf_cdf(st.M_MAX_STAR) == pytest.approx(1.0, abs=1e-12)
    xs = [0.1, 0.3, 0.5, 1, 3, 10, 30]
    cs = [st.imf_cdf(x) for x in xs]
    assert cs == sorted(cs)


def test_imf_sampling_matches_cdf():
    rng = np.random.default_rng(123)
    n = 200_000
    u1 = rng.random(n)
    u2 = rng.random(n)
    m = np.array([st.sample_imf_mass(a, b) for a, b in zip(u1, u2)])
    assert m.min() >= st.M_MIN_STAR and m.max() <= st.M_MAX_STAR
    for q in (0.2, 0.5, 1.0, 3.0, 10.0):
        assert abs((m < q).mean() - st.imf_cdf(q)) < 0.005, q


def test_imf_known_shape():
    # Kroupa: yıldızların büyük çoğunluğu M cücesi (< 0.5 Msun) ve Güneş'ten küçük
    assert st.imf_cdf(0.5) > 0.6
    assert st.imf_cdf(1.0) > 0.8
    assert 1 - st.imf_cdf(8.0) < 0.01   # kütleli (>8 Msun) yıldızlar çok nadir


# ------------------------------------------------------------ çokluluk

def test_multiplicity_fraction_values():
    assert st.multiplicity_fraction(1.0) == pytest.approx(0.44, abs=1e-9)
    assert st.multiplicity_fraction(0.3) == pytest.approx(0.26, abs=1e-9)
    ms = [0.1, 0.3, 1, 2, 5, 16, 50]
    fr = [st.multiplicity_fraction(m) for m in ms]
    assert fr == sorted(fr)


# --------------------------------------------------------- sistem üretimi

def test_deterministic():
    a = st.sample_system_stars(99, SYS, 3e17)
    b = st.sample_system_stars(99, SYS, 3e17)
    assert a == b


def test_system_structure():
    for i in range(300):
        sy = Address.parse(f"1/2/3/{i}")
        stars = st.sample_system_stars(5, sy, 1e17)
        assert 1 <= len(stars) <= st.MAX_STARS_PER_SYSTEM
        masses = [s.mass_msun for s in stars]
        assert masses == sorted(masses, reverse=True)
        assert all(st.M_MIN_STAR - 1e-9 <= m <= st.M_MAX_STAR + 1e-9 for m in masses)
        for j, s in enumerate(stars):
            assert s.address == sy.child(Level.STAR, j)
            assert s.address.parent() == sy


def test_wrong_level():
    with pytest.raises(ValueError):
        st.sample_system_stars(1, Address.parse("1/2/3"), 1e17)


def test_multiplicity_statistics_solar_type():
    # Birincil kütlesi 0.9-1.1 olan sistemlerde tekli/ikili/üçlü/dörtlü oranları
    counts = {1: 0, 2: 0, 3: 0, 4: 0}
    total = 0
    i = 0
    while total < 3000:
        sy = Address.parse(f"2/0/0/{i}")
        i += 1
        stars = st.sample_system_stars(11, sy, 1e17)
        if 0.9 <= stars[0].mass_msun <= 1.1:
            counts[len(stars)] += 1
            total += 1
    frac = {k: v / total for k, v in counts.items()}
    assert abs(frac[1] - 0.56) < 0.04
    assert abs(frac[2] - 0.33) < 0.04
    assert abs(frac[3] - 0.08) < 0.03
    assert abs(frac[4] - 0.03) < 0.02


def test_evolved_flag():
    # 20 Msun yıldız için 1 Gyr yaş ömrünü aşar
    s = st.make_star(SYS.child(Level.STAR, 0), 20.0, 1e9 * u.JULIAN_YEAR)
    assert s.phase == "evolved"
    # Güneş benzeri 1 Gyr'de ana kolda
    s2 = st.make_star(SYS.child(Level.STAR, 0), 1.0, 1e9 * u.JULIAN_YEAR)
    assert s2.phase == "main_sequence"
    assert math.isclose(s2.age_gyr, 1.0)
