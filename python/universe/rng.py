"""Deterministik rastgelelik: (evren tohumu, adres, akış adı, üretim sürümü) -> RNG.

Aynı girdi her zaman, her makinede aynı sayı dizisini verir. Bu, "sonsuz evren"in
temelidir: hiçbir şey saklanmadan, adresten aynı yıldız/gezegen yeniden üretilir.

Önemli kavramlar
----------------
* ``universe_seed``: tüm evreni belirleyen tek sayı (0 .. 2**128-1).
* ``gen_version``: üretim algoritmasının sürümü. Algoritmayı değiştirdiğinde sürümü
  artır; eski sürümle üretilmiş ve keşfedilmiş nesneler DB'de dondurulmuş
  tutulduğu için bozulmaz.
* ``stream``: aynı nesne içinde bağımsız rastgele akışlar ("mass", "orbits",
  "surface" gibi). Yeni bir özellik eklemek, mevcut akışların ürettiği sayıları
  KAYDIRMAZ; her akış kendi tohumundan başlar.

Not (kararlılık): tohumdan PCG64 bit üreticisine kadar zincir tamamen sabittir.
Ancak ``numpy.random.Generator``'ın dağılım yöntemleri (``lognormal``, ``normal``
vb.) numpy sürümleri arasında değişebilir. Bu yüzden keşfedilen nesneler her
zaman ``gen_version`` ile birlikte dondurulup saklanır; üretim kodu yalnızca
yeni (keşfedilmemiş) nesneler için çalışır.
"""

from __future__ import annotations

import hashlib
import struct

import numpy as np

from .address import Address

GEN_VERSION = 1

_MAX_SEED = (1 << 128) - 1
_DOMAIN = b"galactic-universe/v1"


def derive_seed(
    universe_seed: int,
    address: Address,
    stream: str = "main",
    gen_version: int = GEN_VERSION,
) -> int:
    """256 bitlik tohum üretir (BLAKE2b)."""
    if not 0 <= universe_seed <= _MAX_SEED:
        raise ValueError("universe_seed 0..2**128-1 aralığında olmalı")
    if not 0 <= gen_version <= 0xFFFF:
        raise ValueError("gen_version 0..65535 aralığında olmalı")
    stream_b = stream.encode("utf-8")
    if len(stream_b) > 255:
        raise ValueError("stream adı en çok 255 bayt")
    h = hashlib.blake2b(digest_size=32, person=b"gu-seed")
    h.update(_DOMAIN)
    h.update(universe_seed.to_bytes(16, "big"))
    h.update(struct.pack(">H", gen_version))
    h.update(address.to_bytes())
    h.update(struct.pack(">B", len(stream_b)))
    h.update(stream_b)
    return int.from_bytes(h.digest(), "big")


def rng_for(
    universe_seed: int,
    address: Address,
    stream: str = "main",
    gen_version: int = GEN_VERSION,
) -> np.random.Generator:
    """Adres + akış için bağımsız, tekrarlanabilir ``Generator``."""
    seed = derive_seed(universe_seed, address, stream, gen_version)
    return np.random.Generator(np.random.PCG64(np.random.SeedSequence(seed)))
