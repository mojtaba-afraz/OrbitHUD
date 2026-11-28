"use strict";

const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("orbitCredentials", {
  getStatus: () => ipcRenderer.invoke("credentials:get-status"),
  saveKey: (providerId, key) =>
    ipcRenderer.invoke("credentials:save-key", { providerId, key }),
  close: () => ipcRenderer.send("credentials:close"),
});
