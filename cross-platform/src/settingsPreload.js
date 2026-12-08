"use strict";

const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("orbitSettings", {
  getSnapshot: () => ipcRenderer.invoke("settings:get-snapshot"),
  onStateUpdate: (callback) => {
    ipcRenderer.on("settings:state", (_event, data) => callback(data));
  },
  updateSetting: (key, value, persist = true) =>
    ipcRenderer.invoke("settings:update", { key, value, persist }),
  toggleProvider: (providerId) =>
    ipcRenderer.invoke("widget:toggle-provider", providerId),
  saveProviderKey: (providerId, key) =>
    ipcRenderer.invoke("credentials:save-key", { providerId, key }),
  toggleGroupVisibility: (groupId) =>
    ipcRenderer.invoke("widget:toggle-group-visibility", groupId),
  showAllGroups: () => ipcRenderer.invoke("widget:show-all-groups"),
  checkUpdate: () => ipcRenderer.invoke("widget:check-update"),
  installUpdate: () => ipcRenderer.send("widget:start-update"),
  snapshotAccount: (label) => ipcRenderer.invoke("accounts:snapshot", label),
  switchAccount: (id) => ipcRenderer.invoke("accounts:switch", id),
  beginAddAccount: () => ipcRenderer.invoke("accounts:add"),
  cancelAddAccount: () => ipcRenderer.invoke("accounts:cancel-add"),
  restartAntigravity: () => ipcRenderer.invoke("accounts:restart-antigravity"),
  renameAccount: (id, label) => ipcRenderer.invoke("accounts:rename", { id, label }),
  updateAccountAppearance: (id, appearance) =>
    ipcRenderer.invoke("accounts:update-appearance", { id, ...(appearance || {}) }),
  deleteAccount: (id) => ipcRenderer.invoke("accounts:delete", id),
  clearAccountBanner: () => ipcRenderer.invoke("accounts:clear-banner"),
  close: () => ipcRenderer.send("settings:close"),
});
