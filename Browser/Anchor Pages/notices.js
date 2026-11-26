// Only a failed top-level tunnel can become a pause page. Never redirect a subresource,
// a certificate error, a different tab, or a newer navigation. Nothing goes into storage.
const origin = 'http://127.0.0.1:48231';
const pending = new Map();
chrome.webNavigation.onBeforeNavigate.addListener(({frameId, tabId}) => { if (!frameId) pending.delete(tabId); });
chrome.tabs.onRemoved.addListener(id => pending.delete(id));
chrome.webNavigation.onErrorOccurred.addListener(async ({frameId, tabId, url, error}) => {
  if (frameId !== 0 || tabId < 0 || !url.startsWith('https://') || error !== 'net::ERR_TUNNEL_CONNECTION_FAILED') return;
  const marker = Symbol(); pending.set(tabId, marker);
  try {
    const host = new URL(url).hostname.toLowerCase().replace(/\.$/, '');
    const answer = await fetch(`${origin}/notice/${encodeURIComponent(host)}`, {
      method: 'HEAD', headers: {'X-Anchor-Notice': '1'}, credentials: 'omit', cache: 'no-store',
      redirect: 'error', referrerPolicy: 'no-referrer', signal: AbortSignal.timeout(1500)
    });
    if (answer.status !== 204 || answer.headers.get('X-Anchor-Notice') !== '1') return;
    const tab = await chrome.tabs.get(tabId);
    if (pending.get(tabId) === marker && (tab.pendingUrl || tab.url) === url) {
      await chrome.tabs.update(tabId, {url: `${origin}/blocked`});
    }
  } catch { /* No running session or the tab was closed. */ }
  finally { if (pending.get(tabId) === marker) pending.delete(tabId); }
});
