import math
from universe import units as u


def rel(a, b):
    return abs(a - b) / abs(b)


def test_length_units():
    assert rel(u.LIGHT_YEAR / u.AU, 63_241.077) < 1e-6
    assert rel(u.PARSEC / u.LIGHT_YEAR, 3.261_563_8) < 1e-6
    assert rel(u.PARSEC / u.AU, 206_264.806) < 1e-6


def test_solar_mass_and_luminosity():
    assert rel(u.M_SUN, 1.98841e30) < 1e-4
    assert rel(u.blackbody_luminosity(u.R_SUN, u.T_EFF_SUN), u.L_SUN) < 2e-3


def test_earth_year_from_kepler():
    t = u.orbital_period(u.AU, u.GM_SUN) / u.DAY
    assert rel(t, 365.2569) < 1e-4


def test_earth_mass():
    assert rel(u.M_EARTH, 5.9722e24) < 1e-4


def test_escape_velocity_earth():
    v = u.escape_velocity(u.M_EARTH, u.R_EARTH_MEAN)
    assert rel(v, 11_186) < 2e-3


def test_schwarzschild_sun():
    assert rel(u.schwarzschild_radius(u.M_SUN), 2953.25) < 1e-3


def test_roundtrips():
    assert math.isclose(u.m_to_ly(u.ly_to_m(4.37)), 4.37)
    assert math.isclose(u.kg_to_msun(u.msun_to_kg(0.5)), 0.5)
