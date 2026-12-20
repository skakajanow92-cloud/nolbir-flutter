"""Sabit 128 bit evren adresi.

Bit düzeni (MSB -> LSB):

    küme:28 | galaksi:24 | yıldız kümesi:16 | sistem:24 | gövde:16 | alt gövde:8 | seviye:4 | ayrılmış:8
    = 128 bit

Seviye alanı bilerek EN SONA konuldu: tam sayı sıralaması
(küme, galaksi, yıldız kümesi, sistem, gövde, alt gövde, seviye) sırasıyla yapılır,
yani hiyerarşik sıralamadır ve bir nesnenin alt ağacı ardışık bir tam sayı
aralığıdır (``subtree_range``). Postgres ``uuid`` olarak saklanırsa bayt sırası da
aynıdır, dolayısıyla alt ağaç sorguları ``BETWEEN lo AND hi`` ile indeks kullanır.

Seviyeler ve dolu alanlar:

    CLUSTER       küme
    GALAXY        + galaksi
    STAR_CLUSTER  + yıldız kümesi
    SYSTEM        + sistem
    STAR          + gövde = yıldızın sistem içindeki sırası (ikili/üçlü/dörtlü)
    PLANET        + gövde = gezegen/kuşak/cüce gezegen sırası
    MOON          + gövde = ana gezegenin sırası, alt gövde = uydu sırası

Kurallar:
  * Seviyenin altındaki tüm alanlar 0 olmalıdır (kanonik form).
  * Ayrılmış 8 bit şimdilik 0 (format sürümü / bayraklar için).
  * Aynı gövde indeksli yıldız ve gezegen (s4, p4) farklı seviyeye sahiptir;
    STAR < PLANET sıralandığı için gezegenin alt ağaç aralığı yıldızı içermez.

Yol (okunabilir) biçimi:  ``7/42/3/981``  (küme/galaksi/kümecik/sistem)
                          ``7/42/3/981/s1``       yıldız
                          ``7/42/3/981/p4``       gezegen
                          ``7/42/3/981/p4/m2``    uydu
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from enum import IntEnum
from typing import Iterator

# ---------------------------------------------------------------- bit düzeni

LEVEL_BITS = 4
CLUSTER_BITS = 28
GALAXY_BITS = 24
STAR_CLUSTER_BITS = 16
SYSTEM_BITS = 24
BODY_BITS = 16
SUB_BITS = 8
RESERVED_BITS = 8

TOTAL_BITS = (
    LEVEL_BITS + CLUSTER_BITS + GALAXY_BITS + STAR_CLUSTER_BITS
    + SYSTEM_BITS + BODY_BITS + SUB_BITS + RESERVED_BITS
)
assert TOTAL_BITS == 128

# Alan adları, MSB'den LSB'ye sırayla.
_FIELDS = (
    ("cluster", CLUSTER_BITS),
    ("galaxy", GALAXY_BITS),
    ("star_cluster", STAR_CLUSTER_BITS),
    ("system", SYSTEM_BITS),
    ("body", BODY_BITS),
    ("sub", SUB_BITS),
    ("level", LEVEL_BITS),
    ("reserved", RESERVED_BITS),
)

# Her alanın LSB konumu (kaydırma miktarı).
_SHIFTS: dict[str, int] = {}
_pos = TOTAL_BITS
for _name, _bits in _FIELDS:
    _pos -= _bits
    _SHIFTS[_name] = _pos
_WIDTHS: dict[str, int] = dict(_FIELDS)

MAX_INDEX = {name: (1 << bits) - 1 for name, bits in _FIELDS}


class Level(IntEnum):
    CLUSTER = 1
    GALAXY = 2
    STAR_CLUSTER = 3
    SYSTEM = 4
    STAR = 5
    PLANET = 6
    MOON = 7


# Her seviyede dolu olması gereken alanlar (kümülatif).
_LEVEL_FIELDS: dict[Level, tuple[str, ...]] = {
    Level.CLUSTER: ("cluster",),
    Level.GALAXY: ("cluster", "galaxy"),
    Level.STAR_CLUSTER: ("cluster", "galaxy", "star_cluster"),
    Level.SYSTEM: ("cluster", "galaxy", "star_cluster", "system"),
    Level.STAR: ("cluster", "galaxy", "star_cluster", "system", "body"),
    Level.PLANET: ("cluster", "galaxy", "star_cluster", "system", "body"),
    Level.MOON: ("cluster", "galaxy", "star_cluster", "system", "body", "sub"),
}

_ALL_PAYLOAD = ("cluster", "galaxy", "star_cluster", "system", "body", "sub")


def _get(value: int, name: str) -> int:
    return (value >> _SHIFTS[name]) & MAX_INDEX[name]


def _field_mask(name: str) -> int:
    return MAX_INDEX[name] << _SHIFTS[name]


class AddressError(ValueError):
    """Geçersiz adres."""


@dataclass(frozen=True, slots=True, order=True)
class Address:
    """Değişmez, sıralanabilir, hash'lenebilir 128 bit evren adresi."""

    value: int

    # ------------------------------------------------------------ doğrulama

    def __post_init__(self) -> None:
        v = self.value
        if not isinstance(v, int) or isinstance(v, bool):
            raise AddressError("adres tam sayı olmalı")
        if not 0 <= v < (1 << TOTAL_BITS):
            raise AddressError("adres 128 bit aralığının dışında")
        raw_level = _get(v, "level")
        try:
            level = Level(raw_level)
        except ValueError:
            raise AddressError(f"geçersiz seviye: {raw_level}") from None
        if _get(v, "reserved") != 0:
            raise AddressError("ayrılmış bitler 0 olmalı")
        used = _LEVEL_FIELDS[level]
        for name in _ALL_PAYLOAD:
            if name not in used and _get(v, name) != 0:
                raise AddressError(
                    f"{level.name} seviyesinde '{name}' alanı 0 olmalı (kanonik form)"
                )
        # Gövde alanı olmayan seviyelerde (STAR/PLANET dışı) zaten yukarıda yakalandı.

    # ------------------------------------------------------------ erişimciler

    @property
    def level(self) -> Level:
        return Level(_get(self.value, "level"))

    @property
    def cluster(self) -> int:
        return _get(self.value, "cluster")

    @property
    def galaxy(self) -> int:
        return _get(self.value, "galaxy")

    @property
    def star_cluster(self) -> int:
        return _get(self.value, "star_cluster")

    @property
    def system(self) -> int:
        return _get(self.value, "system")

    @property
    def body(self) -> int:
        return _get(self.value, "body")

    @property
    def sub(self) -> int:
        return _get(self.value, "sub")

    # ------------------------------------------------------------ kurucular

    @classmethod
    def build(
        cls,
        level: Level,
        *,
        cluster: int = 0,
        galaxy: int = 0,
        star_cluster: int = 0,
        system: int = 0,
        body: int = 0,
        sub: int = 0,
    ) -> "Address":
        level = Level(level)
        given = {
            "cluster": cluster, "galaxy": galaxy, "star_cluster": star_cluster,
            "system": system, "body": body, "sub": sub,
        }
        used = _LEVEL_FIELDS[level]
        v = int(level) << _SHIFTS["level"]
        for name, idx in given.items():
            if idx < 0 or idx > MAX_INDEX[name]:
                raise AddressError(f"'{name}' aralık dışı: {idx} (en çok {MAX_INDEX[name]})")
            if name not in used:
                if idx != 0:
                    raise AddressError(f"{level.name} seviyesinde '{name}' verilemez")
                continue
            v |= idx << _SHIFTS[name]
        return cls(v)

    @classmethod
    def from_bytes(cls, data: bytes) -> "Address":
        if len(data) != 16:
            raise AddressError("adres 16 bayt olmalı")
        return cls(int.from_bytes(data, "big"))

    @classmethod
    def from_uuid(cls, u: uuid.UUID) -> "Address":
        return cls(u.int)

    @classmethod
    def from_hex(cls, s: str) -> "Address":
        return cls(int(s, 16))

    @classmethod
    def parse(cls, path: str) -> "Address":
        """``"7/42/3/981/p4/m2"`` biçimindeki yolu çözer."""
        parts = [p for p in path.strip().split("/") if p != ""]
        if not 1 <= len(parts) <= 7:
            raise AddressError(f"geçersiz yol: {path!r}")
        nums: list[int] = []
        i = 0
        while i < len(parts) and i < 4 and parts[i].isdigit():
            nums.append(int(parts[i]))
            i += 1
        if not nums:
            raise AddressError(f"yol sayıyla başlamalı: {path!r}")
        rest = parts[i:]
        names = ("cluster", "galaxy", "star_cluster", "system")
        kw = dict(zip(names, nums))
        levels = (Level.CLUSTER, Level.GALAXY, Level.STAR_CLUSTER, Level.SYSTEM)
        level = levels[len(nums) - 1]
        if rest:
            if len(nums) != 4:
                raise AddressError(f"gövde için önce sistem gerekir: {path!r}")
            tag, num = rest[0][:1], rest[0][1:]
            if not num.isdigit():
                raise AddressError(f"geçersiz gövde parçası: {rest[0]!r}")
            kw["body"] = int(num)
            if tag == "s" and len(rest) == 1:
                level = Level.STAR
            elif tag == "p" and len(rest) == 1:
                level = Level.PLANET
            elif tag == "p" and len(rest) == 2:
                m_tag, m_num = rest[1][:1], rest[1][1:]
                if m_tag != "m" or not m_num.isdigit():
                    raise AddressError(f"geçersiz uydu parçası: {rest[1]!r}")
                kw["sub"] = int(m_num)
                level = Level.MOON
            else:
                raise AddressError(f"geçersiz yol: {path!r}")
        return cls.build(level, **kw)

    # ------------------------------------------------------------ dönüşümler

    def to_bytes(self) -> bytes:
        return self.value.to_bytes(16, "big")

    def to_uuid(self) -> uuid.UUID:
        return uuid.UUID(int=self.value)

    def hex(self) -> str:
        return f"{self.value:032x}"

    def hi_lo(self) -> tuple[int, int]:
        """İki 64 bit parça (ör. iki ``bigint`` sütunu için)."""
        return self.value >> 64, self.value & ((1 << 64) - 1)

    @property
    def path(self) -> str:
        lv = self.level
        segs = [str(self.cluster)]
        if lv >= Level.GALAXY:
            segs.append(str(self.galaxy))
        if lv >= Level.STAR_CLUSTER:
            segs.append(str(self.star_cluster))
        if lv >= Level.SYSTEM:
            segs.append(str(self.system))
        if lv == Level.STAR:
            segs.append(f"s{self.body}")
        elif lv in (Level.PLANET, Level.MOON):
            segs.append(f"p{self.body}")
        if lv == Level.MOON:
            segs.append(f"m{self.sub}")
        return "/".join(segs)

    def __str__(self) -> str:
        return self.path

    def __repr__(self) -> str:
        return f"Address({self.path!r})"

    # ------------------------------------------------------------ hiyerarşi

    def parent(self) -> "Address | None":
        """Bir üst seviye; küme için ``None``.

        STAR ve PLANET'in ebeveyni SYSTEM, MOON'un ebeveyni PLANET'tir.
        """
        lv = self.level
        if lv == Level.CLUSTER:
            return None
        if lv == Level.MOON:
            return Address.build(
                Level.PLANET, cluster=self.cluster, galaxy=self.galaxy,
                star_cluster=self.star_cluster, system=self.system, body=self.body,
            )
        if lv in (Level.STAR, Level.PLANET):
            return Address.build(
                Level.SYSTEM, cluster=self.cluster, galaxy=self.galaxy,
                star_cluster=self.star_cluster, system=self.system,
            )
        parent_level = Level(lv - 1)
        used = _LEVEL_FIELDS[parent_level]
        return Address.build(parent_level, **{n: getattr(self, n) for n in used})

    def ancestors(self) -> Iterator["Address"]:
        """Kendinden hariç, yakından uzağa doğru atalar."""
        a = self.parent()
        while a is not None:
            yield a
            a = a.parent()

    def child(self, level: Level, index: int) -> "Address":
        """Bu adresin ``index``'inci çocuğu.

        SYSTEM -> STAR / PLANET, PLANET -> MOON, diğerleri bir alt seviye.
        """
        lv = self.level
        base = {n: getattr(self, n) for n in _LEVEL_FIELDS[lv]}
        if lv == Level.SYSTEM and level in (Level.STAR, Level.PLANET):
            base["body"] = index
            return Address.build(level, **base)
        if lv == Level.PLANET and level == Level.MOON:
            base["sub"] = index
            return Address.build(level, **base)
        if lv in (Level.CLUSTER, Level.GALAXY, Level.STAR_CLUSTER) and level == Level(lv + 1):
            base[_LEVEL_FIELDS[level][-1]] = index
            return Address.build(level, **base)
        raise AddressError(f"{lv.name} adresinin {Level(level).name} çocuğu olmaz")

    def subtree_range(self) -> tuple[int, int]:
        """Bu nesneyi ve tüm alt ağacını kapsayan ``[lo, hi]`` (kapalı) tam sayı aralığı.

        ``lo`` adresin kendisidir (altındaki alanlar 0, kendi seviyesi);
        ``hi`` altındaki tüm alanların ve seviyenin maksimum olduğu değerdir.
        Aralık kesindir: içindeki her adres bu nesne ya da torunudur.
        STAR ve MOON yapraktır, aralıkları tek değerdir.
        """
        lv = self.level
        if lv in (Level.STAR, Level.MOON):
            return self.value, self.value
        used = _LEVEL_FIELDS[lv]
        hi = self.value
        for name in _ALL_PAYLOAD:
            if name not in used:
                hi |= _field_mask(name)
        hi |= _field_mask("level")
        return self.value, hi

    def is_ancestor_of(self, other: "Address") -> bool:
        """``other`` bu adresin kendisi olmayan bir torunu mu?"""
        lo, hi = self.subtree_range()
        return other != self and lo <= other.value <= hi
