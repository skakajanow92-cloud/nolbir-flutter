import numpy as np
from universe.address import Address
from universe.rng import derive_seed, rng_for

A = Address.parse("7/42/3/981")


def test_deterministic():
    a = rng_for(1234, A).random(8)
    b = rng_for(1234, A).random(8)
    assert np.array_equal(a, b)


def test_golden_seed_is_stable():
    # Algoritma/bayt düzeni değişirse bu test kırılır: bilinçli olarak gen_version artırılmalı.
    assert derive_seed(1234, A) == 0x2733c0b80976c383a1484606e9a772733380a1d2c27eed2b9dd39d554b5f8d68
    assert rng_for(1234, A).random(2).tolist() == [0.7357571975223312, 0.1470895992234199]


def test_inputs_all_matter():
    base = derive_seed(1, A, "main", 1)
    assert base != derive_seed(2, A, "main", 1)
    assert base != derive_seed(1, Address.parse("7/42/3/982"), "main", 1)
    assert base != derive_seed(1, A, "orbits", 1)
    assert base != derive_seed(1, A, "main", 2)


def test_streams_independent():
    x = rng_for(5, A, "mass").random(4)
    y = rng_for(5, A, "orbits").random(4)
    assert not np.array_equal(x, y)
    # yeni akış eklemek mevcut akışı etkilemez
    _ = rng_for(5, A, "surface").random(100)
    assert np.array_equal(x, rng_for(5, A, "mass").random(4))


def test_statistics_sane():
    r = rng_for(99, A).random(100_000)
    assert abs(r.mean() - 0.5) < 0.01
    assert 0.0 <= r.min() and r.max() < 1.0


def test_no_collisions_neighbors():
    seeds = {derive_seed(7, Address.parse(f"1/2/3/{i}")) for i in range(5000)}
    assert len(seeds) == 5000
