/**
 * ==============================================================================
 * ENUM DEFINITIONS - Nolbir Platform (Node.js tarafı)
 * ------------------------------------------------------------------------------
 * Veri, Node.js VE Python FastAPI'nin ORTAK okuduğu registry dosyalarından
 * yüklenir. Tek doğruluk kaynağı enum_maps.json'dur:
 *
 *   {
 *     "version": 1,
 *     "enums":   { "<enum_adı>": { "<kod>": "<LABEL>", ... }, ... },
 *     "columns": { "<tablo>.<kolon>": "<enum_adı>", ... }
 *   }
 *
 * ÖNEMLİ DEĞİŞİKLİKLER (eski mimariye göre):
 *  - Enum formatı artık { kod: LABEL } (eskiden { LABEL: kod }). Forward map
 *    (LABEL -> kod) bu dosyada türetilir; ENUM_DEFINITIONS dışarıya eski
 *    şekliyle ({ LABEL: kod }) verilmeye devam eder.
 *  - app_id kavramı kalktı: license_type ve business_category (eski
 *    category_code) artık TEK, global ve düz enum'lardır.
 *  - columnMap artık enum_maps.json içinde ("columns"); ayrı dosya yok.
 *
 * Aşağıdaki dosyalar enum_maps.json'un KAYNAĞIDIR (enum'lar bunlardan üretilir)
 * ve Node tarafında yalnızca üst-veri (grup, izin, kısıt) için okunur:
 *   license_map.json, business_category_map.json, permit_type_map.json,
 *   permission_screen_map.json
 *
 * Gerekli ortam değişkenleri (_env):
 *   ENUM_MAPS_PATH            -> $REGISTRY_ROOT/enums/enum_maps.json
 *   LICENSE_MAP_PATH          -> $REGISTRY_ROOT/.../license_map.json
 *   BUSINESS_CATEGORY_MAP_PATH-> $REGISTRY_ROOT/.../business_category_map.json
 *   PERMIT_TYPE_MAP_PATH      -> $REGISTRY_ROOT/.../permit_type_map.json
 * ==============================================================================
 */

const fs = require('fs');
const path = require('path');

//const SUPPORTED_VERSIONS = new Set([1, 2]);

const SUPPORTED_VERSION = 2;

function loadJsonRegistry(envVarName) {
  const configuredPath = process.env[envVarName];
  if (!configuredPath) {
    throw new Error(
      `[enums] "${envVarName}" ortam değişkeni tanımlı değil. _env dosyasını kontrol et ` +
      `(REGISTRY_ROOT ve ${envVarName} satırları eklenmiş olmalı).`
    );
  }

  const resolvedPath = path.resolve(configuredPath);
  let raw;
  try {
    raw = fs.readFileSync(resolvedPath, 'utf-8');
  } catch (err) {
    throw new Error(
      `[enums] Registry dosyası okunamadı: "${resolvedPath}" (env: ${envVarName}). ` +
      `REGISTRY_ROOT doğru mu ve dosya orada mı kontrol et. Orijinal hata: ${err.message}`
    );
  }

  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch (err) {
    throw new Error(`[enums] "${resolvedPath}" geçerli bir JSON değil: ${err.message}`);
  }

  if (parsed && parsed.version !== undefined && parsed.version !== SUPPORTED_VERSION) {
    throw new Error(
      `[enums] "${resolvedPath}" version=${parsed.version}; bu kod yalnızca version=${SUPPORTED_VERSION} destekliyor.`
    );
  }

  // Format 2: parçalı — { parts: [...] } veya { parts: { ... } }
  if (parsed && parsed.parts) {
    return loadParts(parsed, path.dirname(resolvedPath), envVarName);
  }

  // Format 1: tek dosya (eski format)
  return parsed;
}

function loadParts(main, dir, envVarName) {
  // Ana dosyadaki tüm alanları kopyala (rules, disambiguation, version, database vb.)
  const merged = { ...main };
  delete merged.parts;

  if (Array.isArray(main.parts)) {
    // Dizi formatı: her parça bir obje, içindeki tüm anahtarlar birleştirilir
    for (const part of main.parts) {
      const partPath = path.join(dir, part);
      let partData;
      try {
        partData = JSON.parse(fs.readFileSync(partPath, 'utf-8'));
      } catch (err) {
        throw new Error(
          `[enums] "${envVarName}" — parça okunamadı: "${partPath}". Hata: ${err.message}`
        );
      }
      mergePart(merged, partData, part, envVarName);
    }
  } else if (typeof main.parts === 'object') {
    // Obje formatı: { groups: [...], categories: [...] }
    for (const [key, partList] of Object.entries(main.parts)) {
      if (!Array.isArray(partList)) continue;
      if (!merged[key]) merged[key] = [];
      for (const part of partList) {
        const partPath = path.join(dir, part);
        let partData;
        try {
          partData = JSON.parse(fs.readFileSync(partPath, 'utf-8'));
        } catch (err) {
          throw new Error(
            `[enums] "${envVarName}" — parça okunamadı: "${partPath}". Hata: ${err.message}`
          );
        }
        const value = partData[key];
        if (Array.isArray(value)) {
          merged[key].push(...value);
        } else if (value && typeof value === 'object') {
          if (!merged[key] || Array.isArray(merged[key])) merged[key] = {};
          mergeObject(merged[key], value, part, envVarName);
        }
      }
    }
  }

  return merged;
}

function mergePart(target, source, partName, envVarName) {
  for (const [key, value] of Object.entries(source)) {
    if (Array.isArray(value)) {
      if (!target[key]) target[key] = [];
      target[key].push(...value);
    } else if (value && typeof value === 'object') {
      if (!target[key]) target[key] = {};
      mergeObject(target[key], value, partName, envVarName);
    } else {
      // Skaler değer (ör. version) — ana dosyadaki değeri koru
    }
  }
}

function mergeObject(target, source, partName, envVarName) {
  for (const [k, v] of Object.entries(source)) {
    if (target[k]) {
      throw new Error(
        `[enums] "${envVarName}" — "${k}" birden fazla parçada: ${partName}`
      );
    }
    target[k] = v;
  }
}

const ENUM_MAPS = loadJsonRegistry('ENUM_MAPS_PATH');

if (!ENUM_MAPS.enums || !ENUM_MAPS.columns) {
  throw new Error('[enums] enum_maps.json "enums" ve "columns" alanlarını içermeli.');
}

/** { enumName: { code(string): LABEL } } — JSON'daki ham hali. */
const ENUM_LABELS = ENUM_MAPS.enums;

/**
 * { enumName: { LABEL: code(number) } } — forward map (eski şekil, geriye
 * uyumlu). Yükleme sırasında doğrulanır: kodlar tamsayı, label'lar benzersiz.
 */
const ENUM_DEFINITIONS = {};
for (const [enumName, codes] of Object.entries(ENUM_LABELS)) {
  const forward = {};
  for (const [code, label] of Object.entries(codes)) {
    const n = Number(code);
    if (!Number.isInteger(n)) {
      throw new Error(`[enums] "${enumName}" enum'unda tamsayı olmayan kod: "${code}".`);
    }
    if (Object.prototype.hasOwnProperty.call(forward, label)) {
      throw new Error(`[enums] "${enumName}" enum'unda tekrar eden label: "${label}".`);
    }
    forward[label] = n;
  }
  ENUM_DEFINITIONS[enumName] = forward;
}

module.exports = { ENUM_MAPS, ENUM_LABELS, ENUM_DEFINITIONS, loadJsonRegistry };
