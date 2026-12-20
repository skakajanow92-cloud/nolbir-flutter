import math

import numpy as np
import pytest

from universe import units as u
from universe.address import Address
from universe.physics import orbits as ob
from universe.physics import stellar as st

SYS = Address.parse("7/42/3/981")


def rel(a, b):
    return abs(a - b) / abs(b)


# ------------------------------------------------------------ Kepler çözücü

@pytest.mark.parametrize("e", [0.0, 0.1, 0.5, 0.9, 0.99, 0.999])
def test_solve_kepler_residual(e):
    rng = np.random.default_rng(1)
    for m in rng.uniform(-10, 10, 500):
        ea = ob.solve_kepler(m, e)
        mw = (m + math.pi) % (2 * math.pi) - math.pi
        assert abs(ea - e * math.sin(ea) - mw) < 1e-12


def test_solve_kepler_bad_e():
    with pytest.raises(ValueError):
        ob.solve_kepler(1.0, 1.0)


# ------------------------------------------------------------- KeplerOrbit

def earth_like(**kw):
    p = dict(a=u.AU, e=0.0167, inc=0.0, lan=0.0, argp=0.0, m0=0.0, gm=u.GM_SUN)
    p.update(kw)
    return ob.KeplerOrbit(**p)


def test_earth_period_and_apsides():
    o = earth_like()
    assert rel(o.period / u.DAY, 365.2569) < 1e-4
    assert o.periapsis == pytest.approx(0.9833 * u.AU, rel=1e-4)
    assert o.apoapsis == pytest.approx(1.0167 * u.AU, rel=1e-4)


def test_periapsis_at_t0():
    o = earth_like(m0=0.0)
    p, v = o.state(0.0)
    assert np.allclose(p, [o.periapsis, 0, 0], rtol=1e-12)
    assert v[0] == pytest.approx(0.0, abs=1e-6)
    assert v[1] > 0


def test_circular_orbit():
    o = earth_like(e=0.0)
    for t in np.linspace(0, o.period, 13):
        p, v = o.state(t)
        assert np.linalg.norm(p) == pytest.approx(u.AU, rel=1e-12)
        assert np.linalg.norm(v) == pytest.approx(math.sqrt(u.GM_SUN / u.AU), rel=1e-12)


@pytest.mark.parametrize("e", [0.0, 0.3, 0.8, 0.95])
def test_conservation_laws(e):
    o = ob.KeplerOrbit(a=2.5 * u.AU, e=e, inc=0.7, lan=1.1, argp=2.0, m0=0.4, gm=u.GM_SUN)
    h_expected = math.sqrt(o.gm * o.a * (1 - e**2))
    n_hat = o.angular_momentum_direction()
    for t in np.linspace(0, 1.3 * o.period, 40):
        p, v = o.state(t)
        r, v2 = np.linalg.norm(p), float(v @ v)
        assert v2 == pytest.approx(o.gm * (2 / r - 1 / o.a), rel=1e-9)  # vis-viva
        h = np.cross(p, v)
        assert np.linalg.norm(h) == pytest.approx(h_expected, rel=1e-9)
        assert np.allclose(h / np.linalg.norm(h), n_hat, atol=1e-9)    # düzlem sabit


def test_periodicity():
    o = ob.KeplerOrbit(a=1.7 * u.AU, e=0.4, inc=0.3, lan=0.5, argp=1.2, m0=2.0, gm=u.GM_SUN)
    for t in (0.0, 1e7, 5e7):
        p1, v1 = o.state(t)
        p2, v2 = o.state(t + o.period)
        assert np.allclose(p1, p2, rtol=1e-8, atol=1e-3)
        assert np.allclose(v1, v2, rtol=1e-8, atol=1e-9)


def test_velocity_is_position_derivative():
    o = ob.KeplerOrbit(a=1.0 * u.AU, e=0.6, inc=0.5, lan=0.3, argp=0.9, m0=1.0, gm=u.GM_SUN)
    for t in (1e6, 8e6, 2e7):
        dt = 10.0
        num = (o.position(t + dt) - o.position(t - dt)) / (2 * dt)
        assert np.allclose(num, o.velocity(t), rtol=1e-6)


def test_true_anomaly_range_and_periapsis():
    o = earth_like(e=0.5)
    assert o.true_anomaly(0.0) == pytest.approx(0.0, abs=1e-12)
    assert abs(o.true_anomaly(o.period / 2)) == pytest.approx(math.pi, abs=1e-9)


def test_invalid_orbit():
    with pytest.raises(ValueError):
        ob.KeplerOrbit(a=-1, e=0, inc=0, lan=0, argp=0, m0=0, gm=1)
    with pytest.raises(ValueError):
        ob.KeplerOrbit(a=1, e=1.0, inc=0, lan=0, argp=0, m0=0, gm=1)


def test_mutual_inclination():
    assert ob.mutual_inclination_angles(0.3, 1.0, 0.3, 1.0) == pytest.approx(0.0, abs=1e-7)
    assert ob.mutual_inclination_angles(0.0, 0.0, math.radians(30), 1.0) == pytest.approx(math.radians(30))
    assert ob.mutual_inclination_angles(math.radians(30), 0.0, math.radians(30), math.pi) == pytest.approx(math.radians(60))


def test_hill_radius_earth():
    # Dünya'nın Hill yarıçapı ~1.47e9 m (0.0098 AU, ~1.5 milyon km)
    rh = ob.hill_radius(u.AU, 0.0167, u.M_EARTH, u.M_SUN)
    assert rh == pytest.approx(1.471e9, rel=2e-3)


# --------------------------------------------------- Holman-Wiegert (HW99)

AU = u.AU


def test_hw_s_type_published_table4():
    # HW99 Tablo 4 (yayımlanmış değerler)
    # ADS 520: a=9.57, e=0.22, m1=m2=0.7 -> ac=1.93 AU
    assert ob.holman_wiegert_s_type(9.57 * AU, 0.22, 0.5) / AU == pytest.approx(1.93, rel=0.01)
    # alpha Cen: a=23.57, e=0.516, m1=1.12, m2=0.95
    mu_a = 0.95 / (1.12 + 0.95)
    mu_b = 1.12 / (1.12 + 0.95)
    assert ob.holman_wiegert_s_type(23.57 * AU, 0.516, mu_a) / AU == pytest.approx(2.79, rel=0.015)
    assert ob.holman_wiegert_s_type(23.57 * AU, 0.516, mu_b) / AU == pytest.approx(2.54, rel=0.015)


def test_hw_p_type_published_table4():
    mu = 0.95 / 2.07
    assert ob.holman_wiegert_p_type(23.57 * AU, 0.516, mu) / AU == pytest.approx(87, rel=0.01)
    # epsilon Cet: a=1.57, e=0.27, m1=m2=1.3 -> 4.9 AU
    assert ob.holman_wiegert_p_type(1.57 * AU, 0.27, 0.5) / AU == pytest.approx(4.9, rel=0.02)


def test_hw_equal_mass_circular_values():
    # Denklem 1, e=0, mu=0.5 -> 0.464 - 0.190 = 0.274 a_b (makale §3.2 ile aynı).
    assert ob.holman_wiegert_s_type(1.0, 0.0, 0.5) == pytest.approx(0.274, rel=1e-9)
    # Denklem 3 (P-tipi) makalenin kendi Tablo 7 verisinden (e=0, mu=0.5 -> 2.3)
    # "tipik %3, en kötü %6" sapar; formül 2.3875 verir (%3.8), bu sınır içinde.
    p = ob.holman_wiegert_p_type(1.0, 0.0, 0.5)
    assert p == pytest.approx(2.3875, rel=1e-9)
    assert abs(p - 2.3) / 2.3 < 0.06


def test_hw_trends_and_extensions():
    # S-tipi: e arttıkça ve mu arttıkça küçülür, hiçbir zaman negatif olmaz
    es = [0.0, 0.2, 0.5, 0.8, 0.9, 0.99]
    s = [ob.holman_wiegert_s_type(1.0, e, 0.4) for e in es]
    assert s == sorted(s, reverse=True) and min(s) >= 0
    mus = [0.1, 0.3, 0.5, 0.7, 0.9, 0.97, 0.999]
    sm = [ob.holman_wiegert_s_type(1.0, 0.3, m) for m in mus]
    assert sm == sorted(sm, reverse=True) and sm[-1] > 0
    # P-tipi: e arttıkça büyür
    p = [ob.holman_wiegert_p_type(1.0, e, 0.3) for e in (0.0, 0.3, 0.7, 0.9)]
    assert p == sorted(p)
    # mu <-> 1-mu simetrisi (P-tipi)
    assert ob.holman_wiegert_p_type(1.0, 0.3, 0.2) == pytest.approx(ob.holman_wiegert_p_type(1.0, 0.3, 0.8))
    # süreklilik sınırlarda
    assert ob.holman_wiegert_s_type(1.0, 0.8, 0.5) == pytest.approx(ob.holman_wiegert_s_type(1.0, 0.8000001, 0.5), rel=1e-4)
    assert ob.holman_wiegert_s_type(1.0, 0.3, 0.9) == pytest.approx(ob.holman_wiegert_s_type(1.0, 0.3, 0.9000001), rel=1e-4)


# ------------------------------------------------ Mardling-Aarseth (MA01)

def test_ma01_published_example():
    # Kaynak: dairesel, eşit kütle (q_out=0.5), eş düzlemli -> kritik oran 3.3
    assert ob.mardling_aarseth_critical_ratio(0.5, 0.0, 0.0) == pytest.approx(3.3, abs=0.05)


def test_ma01_trends():
    base = ob.mardling_aarseth_critical_ratio(0.5, 0.2, 0.0)
    assert ob.mardling_aarseth_critical_ratio(0.5, 0.6, 0.0) > base     # eksantrik dış -> daha geniş gerekir
    assert ob.mardling_aarseth_critical_ratio(1.0, 0.2, 0.0) > base     # ağır dış cisim
    assert ob.mardling_aarseth_critical_ratio(0.5, 0.2, math.pi) < base # retrograd daha kararlı (ampirik faktör)
    assert ob.is_hierarchically_stable(1.0, 10.0, 0.1, 0.5)
    assert not ob.is_hierarchically_stable(1.0, 2.0, 0.1, 0.5)


# ------------------------------------------------------------ hiyerarşi

def stars_for(n, seed=5, start=0):
    """n yıldızlı bir sistem bul."""
    i = start
    while True:
        sy = Address.parse(f"1/2/3/{i}")
        s = st.sample_system_stars(seed, sy, 1e17)
        if len(s) == n:
            return sy, s
        i += 1


def test_single_star_leaf():
    sy, s = stars_for(1)
    root = ob.generate_stellar_hierarchy(5, sy, s)
    assert root.is_leaf and root.star_index == 0 and root.orbits() == []
    assert ob.circumstellar_stability_limit(root, 0) is None


@pytest.mark.parametrize("n", [2, 3, 4])
def test_hierarchy_structure(n):
    for start in range(0, 40, 8):
        sy, s = stars_for(n, start=start * 1000 // 8)
        root = ob.generate_stellar_hierarchy(5, sy, s)
        assert sorted(root.star_indices()) == list(range(n))
        assert len(root.orbits()) == n - 1
        assert root.mass == pytest.approx(sum(x.mass for x in s), rel=1e-12)


def test_hierarchy_deterministic():
    sy, s = stars_for(4)
    a = ob.generate_stellar_hierarchy(5, sy, s)
    b = ob.generate_stellar_hierarchy(5, sy, s)
    assert a == b
    c = ob.generate_stellar_hierarchy(6, sy, s)
    assert a != c


def _all_systems(n, count, seed=11):
    out, i = [], 0
    while len(out) < count:
        sy = Address.parse(f"4/5/6/{i}")
        i += 1
        s = st.sample_system_stars(seed, sy, 1e17)
        if len(s) == n:
            out.append((sy, s))
    return out


def test_all_orbits_valid_stable_and_not_in_contact():
    for n in (2, 3, 4):
        for sy, s in _all_systems(n, 150):
            root = ob.generate_stellar_hierarchy(11, sy, s)
            for node, parent in ob.walk(root):
                if node.is_leaf:
                    continue
                o = node.orbit
                assert 0 <= o.e < 1 and o.a > 0 and 0 <= o.inc <= math.pi / 2
                c1, c2 = node.children
                # temas yok
                rsum = sum(c.radius for c in (c1, c2) if c.is_leaf)
                assert o.periapsis >= ob.CONTACT_FACTOR * rsum * (1 - 1e-9)
                # hiyerarşik kararlılık (MA01)
                for child, sib in ((c1, c2), (c2, c1)):
                    if child.is_leaf:
                        continue
                    imut = ob.mutual_inclination(child.orbit, o)
                    assert ob.is_hierarchically_stable(
                        child.orbit.a, o.a, o.e, sib.mass / child.mass, imut
                    ), (n, sy)
            assert root.orbit.inc == 0.0


def test_period_distribution_matches_raghavan():
    logps = []
    for sy, s in _all_systems(2, 3000, seed=21):
        root = ob.generate_stellar_hierarchy(21, sy, s)
        logps.append(math.log10(root.orbit.period / u.DAY))
    logps = np.array(logps)
    assert abs(np.median(logps) - ob.LOGP_MEAN) < 0.35
    assert 1.9 < logps.std() < 2.5   # kesilmiş log-normal, sigma 2.28'e yakın
    # P < 12 gün => dairesel, P > 12 gün => yaklaşık düz e dağılımı
    es, ps = [], []
    for sy, s in _all_systems(2, 1500, seed=22):
        o = ob.generate_stellar_hierarchy(22, sy, s).orbit
        es.append(o.e); ps.append(o.period / u.DAY)
    es, ps = np.array(es), np.array(ps)
    assert np.all(es[ps < ob.CIRCULARIZATION_DAYS] == 0.0)
    long_e = es[ps > 100]
    assert abs(long_e.mean() - 0.45) < 0.04    # U(0, 0.9)
    assert long_e.max() <= ob.E_MAX + 1e-9


def test_barycenter_and_momentum_quad():
    for sy, s in _all_systems(4, 20):
        root = ob.generate_stellar_hierarchy(11, sy, s)
        masses = {i: s[i].mass for i in range(4)}
        for t in (0.0, 3.3e8, 9.9e9):
            st_ = root.states(t)
            ptot = sum(masses[i] * p for i, (p, _) in st_.items()) / root.mass
            vtot = sum(masses[i] * v for i, (_, v) in st_.items()) / root.mass
            scale = max(np.linalg.norm(p) for p, _ in st_.values())
            assert np.linalg.norm(ptot) < 1e-9 * scale
            assert np.linalg.norm(vtot) < 1e-9 * max(np.linalg.norm(v) for _, v in st_.values())


def test_binary_separation_matches_orbit():
    sy, s = stars_for(2)
    root = ob.generate_stellar_hierarchy(5, sy, s)
    t = 1.234e9
    st_ = root.states(t)
    sep = np.linalg.norm(st_[1][0] - st_[0][0])
    assert sep == pytest.approx(np.linalg.norm(root.orbit.position(t)), rel=1e-12)


# ---------------------------------- gezegen kararlılığı: gerçek α Cen benzeri

def make_binary(m1, m2, a_au, e):
    gm = u.G * (m1 + m2) * u.M_SUN
    o = ob.KeplerOrbit(a=a_au * u.AU, e=e, inc=0, lan=0, argp=0, m0=0, gm=gm)
    l1 = ob.HierarchyNode(mass=m1 * u.M_SUN, star_index=0, radius=u.R_SUN)
    l2 = ob.HierarchyNode(mass=m2 * u.M_SUN, star_index=1, radius=u.R_SUN)
    return ob.HierarchyNode(mass=(m1 + m2) * u.M_SUN, children=(l1, l2), orbit=o)


def test_alpha_cen_planet_limits():
    # Gerçek: a=23.57 AU, e=0.516, m1=1.12, m2=0.95 (HW99 Tablo 4)
    root = make_binary(1.12, 0.95, 23.57, 0.516)
    a_lim = ob.circumstellar_stability_limit(root, 0) / u.AU
    b_lim = ob.circumstellar_stability_limit(root, 1) / u.AU
    assert a_lim == pytest.approx(2.79, rel=0.015)
    assert b_lim == pytest.approx(2.54, rel=0.015)
    inner, outer = ob.circumbinary_stability_limits(root, root)
    assert inner / u.AU == pytest.approx(87, rel=0.01)
    assert outer is None
    # Dünya (1 AU) ve Mars (1.5 AU) benzeri yörüngeler A etrafında kararlı bölgede
    assert a_lim > 1.5


def test_nested_limits_use_tightest_ancestor():
    sy, s = stars_for(3)
    root = ob.generate_stellar_hierarchy(5, sy, s)
    inner_pair = root.children[0]
    leaf = inner_pair.children[0]
    lim = ob.circumstellar_stability_limit(root, leaf.star_index)
    direct = ob.holman_wiegert_s_type(
        inner_pair.orbit.a, inner_pair.orbit.e,
        inner_pair.children[1].mass / inner_pair.mass,
    )
    assert lim <= direct * (1 + 1e-12)
    assert lim >= 0.05 * direct   # üst atalar çok daha gevşek olmalı
    inner, outer = ob.circumbinary_stability_limits(root, inner_pair)
    assert inner > inner_pair.orbit.a
    assert outer is not None and outer > 0   # dar hiyerarşide outer < inner olabilir (bölge yok); fizik doğru


def test_triple_outer_orbits_not_piled_on_stability_limit():
    near, n = 0, 0
    for sy, s in _all_systems(3, 400, seed=31):
        root = ob.generate_stellar_hierarchy(31, sy, s)
        inner = root.children[0]
        q = root.children[1].mass / inner.mass
        need = ob.mardling_aarseth_periapsis_factor(
            q, root.orbit.e, ob.mutual_inclination(inner.orbit, root.orbit)
        ) * inner.orbit.a
        margin = root.orbit.periapsis / need
        assert margin >= 1.0 - 1e-9          # her zaman kararlı
        near += margin < 1.25
        n += 1
    assert near / n < 0.2                    # koşullu örnekleme: sınıra yapay yığılma yok
