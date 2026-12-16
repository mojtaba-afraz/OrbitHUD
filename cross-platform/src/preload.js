"use strict";

const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("antigravityWidget", {
  onStateUpdate: (callback) => {
    ipcRenderer.on("widget:state", (_event, data) => callback(data));
  },
  toggleMode: () => ipcRenderer.invoke("widget:toggle-mode"),
  toggleCompact: () => ipcRenderer.invoke("widget:toggle-compact"),
  toggleAnalytics: () => ipcRenderer.invoke("widget:toggle-analytics"),
  toggleProvider: (providerId) =>
    ipcRenderer.invoke("widget:toggle-provider", providerId),
  setProviderFilter: (filterId) =>
    ipcRenderer.invoke("widget:set-provider-filter", filterId),
  toggleGroupVisibility: (groupId) =>
    ipcRenderer.invoke("widget:toggle-group-visibility", groupId),
  showAllGroups: () => ipcRenderer.invoke("widget:show-all-groups"),
  syncHeight: (cardHeight) => ipcRenderer.send("widget:sync-height", cardHeight),
  refresh: () => ipcRenderer.invoke("widget:refresh"),
  showMenu: (context) => ipcRenderer.send("widget:show-menu", context || null),
  setArranging: (on) => ipcRenderer.invoke("widget:set-arranging", Boolean(on)),
  applySectionOrder: (order) => ipcRenderer.invoke("widget:apply-section-order", order),
  applyGroupOrder: (order) => ipcRenderer.invoke("widget:apply-group-order", order),
  openSettings: (tab) => ipcRenderer.send("widget:open-settings", tab),
  quit: () => ipcRenderer.send("widget:quit"),
  checkUpdate: () => ipcRenderer.invoke("widget:check-update"),
  startUpdate: () => ipcRenderer.send("widget:start-update"),
  dismissUpdate: () => ipcRenderer.send("widget:dismiss-update"),
  switchAccount: (id) => ipcRenderer.invoke("accounts:switch", id),
  restartAntigravity: () => ipcRenderer.invoke("accounts:restart-antigravity"),
  dismissSwitchSuggestion: () => ipcRenderer.invoke("accounts:dismiss-suggestion"),
  clearAccountBanner: () => ipcRenderer.invoke("accounts:clear-banner"),
});
