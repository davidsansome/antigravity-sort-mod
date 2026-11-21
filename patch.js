// Antigravity Sidebar Sort Mod
// Goals:
//   1. Conversations: newest created at top, never reordered on update.
//   2. Projects: sorted alphabetically, never reordered on update.
//
// This initial harness verifies CDP injection and hot-reloading.
// Once Antigravity is launched via "Antigravity Sorted.app", we'll wire in
// the exact Hub API / DOM sort rules here and they will hot-reload automatically.
(() => {
  const VERSION = '0.1.0-harness';
  if (window.__agySortMod?.cleanup) {
    try {
      window.__agySortMod.cleanup();
    } catch {}
  }

  window.__agySortMod = {
    version: VERSION,
    loadedAt: new Date().toISOString(),
    url: location.href,
    cleanup() {},
  };

  console.log('[agy-sort-mod] Loaded harness', VERSION, 'on', location.href);
})();
