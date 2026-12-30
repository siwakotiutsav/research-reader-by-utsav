/**
 * Manifest V3 Service Worker for Research Reader Side Panel Extension.
 * - Opens persistent right-hand side panel on toolbar icon click.
 * - Registers right-click context menu: "Read with Research Reader".
 */

chrome.runtime.onInstalled.addListener(() => {
  if (chrome.sidePanel?.setPanelBehavior) {
    chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => {});
  }
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: 'rr-read-selection',
      title: 'Read with Research Reader',
      contexts: ['selection', 'page', 'link'],
    });
  });
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId !== 'rr-read-selection') return;
  const payload = {
    type: 'rr-context-read',
    selectionText: info.selectionText || '',
    linkUrl: info.linkUrl || '',
    pageUrl: info.pageUrl || tab?.url || '',
    pageTitle: tab?.title || '',
    timestamp: Date.now(),
  };
  try {
    await chrome.storage.session.set({ pendingRead: payload });
  } catch {
    // ignore
  }
  if (tab?.windowId && chrome.sidePanel?.open) {
    chrome.sidePanel.open({ windowId: tab.windowId }).catch(() => {});
  }
  chrome.runtime.sendMessage(payload).catch(() => {});
});
