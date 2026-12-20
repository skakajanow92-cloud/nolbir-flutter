import pytest
from universe.address import Address, AddressError, Level, TOTAL_BITS


def test_bit_total():
    assert TOTAL_BITS == 128


def test_roundtrip_all_levels():
    paths = ["7", "7/42", "7/42/3", "7/42/3/981", "7/42/3/981/s1",
             "7/42/3/981/p4", "7/42/3/981/p4/m2"]
    levels = [Level.CLUSTER, Level.GALAXY, Level.STAR_CLUSTER, Level.SYSTEM,
              Level.STAR, Level.PLANET, Level.MOON]
    for p, lv in zip(paths, levels):
        a = Address.parse(p)
        assert a.level == lv
        assert a.path == p
        assert Address.from_bytes(a.to_bytes()) == a
        assert Address.from_uuid(a.to_uuid()) == a
        assert Address.from_hex(a.hex()) == a
        assert Address(a.value) == a


def test_zero_index_valid():
    a = Address.parse("0/0/0/0/p0/m0")
    assert a.level == Level.MOON and a.value != 0
    assert Address.parse("0").level == Level.CLUSTER


def test_fields_and_limits():
    a = Address.build(Level.MOON, cluster=2**28 - 1, galaxy=2**24 - 1,
                      star_cluster=2**16 - 1, system=2**24 - 1,
                      body=2**16 - 1, sub=2**8 - 1)
    assert a.cluster == 2**28 - 1 and a.sub == 255
    assert a.value < 1 << 128
    with pytest.raises(AddressError):
        Address.build(Level.CLUSTER, cluster=2**28)
    with pytest.raises(AddressError):
        Address.build(Level.PLANET, cluster=1, galaxy=1, star_cluster=1, system=1, body=2**16)


def test_noncanonical_rejected():
    with pytest.raises(AddressError):
        Address.build(Level.CLUSTER, cluster=1, galaxy=5)
    # elle bozulmuş ham değer: küme seviyesi ama galaksi alanı dolu
    good = Address.parse("1/2")
    with pytest.raises(AddressError):
        Address(good.value & ~(0xF << 8))  # seviye 0 = geçersiz
    with pytest.raises(AddressError):
        Address(-1)
    with pytest.raises(AddressError):
        Address(1 << 128)


@pytest.mark.parametrize("bad", ["", "a/b", "1/2/3/4/5", "1/2/p3", "1/2/3/4/x1",
                                 "1/2/3/4/p1/s2", "1/2/3/4/s1/m1"])
def test_bad_paths(bad):
    with pytest.raises(AddressError):
        Address.parse(bad)


def test_parent_chain():
    moon = Address.parse("7/42/3/981/p4/m2")
    assert [str(x) for x in moon.ancestors()] == [
        "7/42/3/981/p4", "7/42/3/981", "7/42/3", "7/42", "7"]
    assert Address.parse("7/42/3/981/s1").parent() == Address.parse("7/42/3/981")
    assert Address.parse("7").parent() is None


def test_child():
    sysm = Address.parse("1/2/3/4")
    assert sysm.child(Level.PLANET, 5) == Address.parse("1/2/3/4/p5")
    assert sysm.child(Level.STAR, 1) == Address.parse("1/2/3/4/s1")
    assert Address.parse("1/2/3/4/p5").child(Level.MOON, 3) == Address.parse("1/2/3/4/p5/m3")
    assert Address.parse("1").child(Level.GALAXY, 9) == Address.parse("1/9")
    with pytest.raises(AddressError):
        sysm.child(Level.MOON, 1)


def test_ordering_is_hierarchical():
    # Sıra: (küme, galaksi, ..., gövde, alt gövde, seviye)
    seq = ["1", "1/0", "1/0/0", "1/0/0/0", "1/0/0/0/s0", "1/0/0/0/p0",
           "1/0/0/0/p0/m0", "1/0/0/0/p0/m1", "1/0/0/0/s1", "1/0/0/0/p1",
           "1/0/0/1", "1/0/1", "1/1", "2"]
    vals = [Address.parse(p).value for p in seq]
    assert vals == sorted(vals)


def _all_addresses():
    out = ["3", "4"]
    for g in range(3):
        out.append(f"3/{g}")
        for k in range(2):
            out.append(f"3/{g}/{k}")
            for s in range(3):
                sy = f"3/{g}/{k}/{s}"
                out.append(sy)
                for b in range(3):
                    out += [f"{sy}/s{b}", f"{sy}/p{b}"]
                    for m in range(3):
                        out.append(f"{sy}/p{b}/m{m}")
    return [Address.parse(p) for p in out]


def test_subtree_range_exact():
    addrs = _all_addresses()
    for a in addrs:
        lo, hi = a.subtree_range()
        in_range = {b for b in addrs if lo <= b.value <= hi}
        expected = {b for b in addrs if b == a or a in set(b.ancestors())}
        assert in_range == expected, a


def test_is_ancestor_of():
    sysm = Address.parse("1/2/3/4")
    assert sysm.is_ancestor_of(Address.parse("1/2/3/4/p4/m1"))
    assert sysm.is_ancestor_of(Address.parse("1/2/3/4/s0"))
    assert not sysm.is_ancestor_of(sysm)
    assert not Address.parse("1/2/3/4/p4").is_ancestor_of(Address.parse("1/2/3/4/s4"))
    assert not Address.parse("1/2/3/5").is_ancestor_of(Address.parse("1/2/3/4/p4"))


def test_hi_lo():
    a = Address.parse("7/42/3/981/p4/m2")
    hi, lo = a.hi_lo()
    assert (hi << 64) | lo == a.value
