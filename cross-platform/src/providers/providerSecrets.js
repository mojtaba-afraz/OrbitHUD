"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");

function getSecretsPath() {
  return path.join(
    os.homedir(),
    ".gemini",
    "antigravity-usage-widget",
    "provider_secrets.json"
  );
}

function getSafeStorage() {
  try {
    const electron = require("electron");
    if (electron && electron.safeStorage && electron.safeStorage.isEncryptionAvailable()) {
      return electron.safeStorage;
    }
  } catch {
    // Running outside Electron (e.g. unit tests) or keyring unavailable
  }
  return null;
}

function readRawStore(filePath = getSecretsPath()) {
  try {
    const raw = fs.readFileSync(filePath, "utf8");
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

function writeRawStore(store, filePath = getSecretsPath()) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, JSON.stringify(store, null, 2), { encoding: "utf8", mode: 0o600 });
  try {
    fs.chmodSync(filePath, 0o600);
  } catch {
    // ignore chmod failure on Windows
  }
}

function saveProviderSecret(providerId, rawSecret, filePath = getSecretsPath()) {
  const store = readRawStore(filePath);
  const cleaned = typeof rawSecret === "string" ? rawSecret.trim() : "";
  if (!cleaned) {
    delete store[providerId];
    writeRawStore(store, filePath);
    return true;
  }
  const safeStorage = getSafeStorage();
  if (safeStorage) {
    const enc = safeStorage.encryptString(cleaned).toString("base64");
    store[providerId] = { encrypted: true, value: enc };
  } else {
    store[providerId] = { encrypted: false, value: cleaned };
  }
  writeRawStore(store, filePath);
  return true;
}

function loadProviderSecret(providerId, filePath = getSecretsPath()) {
  const store = readRawStore(filePath);
  const entry = store[providerId];
  if (!entry || typeof entry.value !== "string" || !entry.value) return null;
  if (entry.encrypted) {
    const safeStorage = getSafeStorage();
    if (!safeStorage) return null;
    try {
      const dec = safeStorage.decryptString(Buffer.from(entry.value, "base64")).trim();
      return dec || null;
    } catch {
      return null;
    }
  }
  return entry.value.trim() || null;
}

function hasProviderSecret(providerId, filePath = getSecretsPath()) {
  return Boolean(loadProviderSecret(providerId, filePath));
}

function listConfiguredSecretStatus(providerIds = [], filePath = getSecretsPath()) {
  const result = {};
  for (const id of providerIds) {
    result[id] = hasProviderSecret(id, filePath);
  }
  return result;
}

module.exports = {
  getSecretsPath,
  saveProviderSecret,
  loadProviderSecret,
  hasProviderSecret,
  listConfiguredSecretStatus,
};
