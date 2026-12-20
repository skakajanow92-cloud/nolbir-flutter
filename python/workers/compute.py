"""Ağır matematiksel hesaplar. Bu modül ProcessPoolExecutor alt süreçlerinde çalışır:
fonksiyonlar en üst seviyede tanımlı, argümanları ve sonuçları JSON uyumlu olmalı."""
import numpy as np


def _values(payload: dict) -> np.ndarray:
    arr = np.asarray(payload.get("values", []), dtype=float)
    if arr.ndim != 1 or arr.size == 0:
        raise ValueError("'values' boş olmayan tek boyutlu bir liste olmalı")
    return arr


def describe(payload: dict) -> dict:
    v = _values(payload)
    return {
        "count": int(v.size),
        "mean": float(v.mean()),
        "std": float(v.std(ddof=1)) if v.size > 1 else 0.0,
        "min": float(v.min()),
        "max": float(v.max()),
        "median": float(np.median(v)),
        "p95": float(np.percentile(v, 95)),
    }


def moving_average(payload: dict) -> dict:
    v = _values(payload)
    window = int(payload.get("window", 5))
    if window < 1 or window > v.size:
        raise ValueError("'window' 1 ile veri uzunluğu arasında olmalı")
    result = np.convolve(v, np.ones(window) / window, mode="valid")
    return {"window": window, "values": result.tolist()}


# Yeni analiz eklemek için fonksiyonu yazıp buraya kaydet
TASKS = {
    "stats.describe": describe,
    "timeseries.moving_average": moving_average,
}


def run_task(name: str, payload: dict):
    fn = TASKS.get(name)
    if fn is None:
        raise ValueError(f"Bilinmeyen görev: {name}")
    return fn(payload)
