// Antigravity Sidebar Sort Mod
// 1. Conversations: newest created at top, never reordered on update.
// 2. Projects: sorted alphabetically (case-insensitive), never reordered on update.
//
// Designed to be resilient across Antigravity updates (no minified symbol names):
// - Wraps Array.prototype.sort for trajectory summary arrays ({ cascadeId, summary })
//   so Antigravity's own React/virtualized list receives conversations in creation order.
// - Locates core.storageService and the live projects/summaries arrays via duck-typed
//   React fiber inspection, keeping `projectsFolderSortBy = "custom"` and `projectsOrder`
//   sorted alphabetically by project name.
(() => {
  const VERSION = '1.0.0';

  // Clean up any previous hot-reloaded instance
  if (window.__agySortMod?.cleanup) {
    try {
      window.__agySortMod.cleanup();
    } catch {}
  }

  // Keep a single reference to the true native Array.prototype.sort across hot-reloads
  const NATIVE_SORT_KEY = '__agyNativeArraySort';
  if (!Array.prototype[NATIVE_SORT_KEY]) {
    Object.defineProperty(Array.prototype, NATIVE_SORT_KEY, {
      value: Array.prototype.sort,
      writable: false,
      enumerable: false,
      configurable: false,
    });
  }
  const nativeSort = Array.prototype[NATIVE_SORT_KEY];

  function tsToMs(ts) {
    if (!ts) return 0;
    if (typeof ts === 'number') return ts;
    if (typeof ts === 'string') {
      const parsed = Date.parse(ts);
      return Number.isNaN(parsed) ? 0 : parsed;
    }
    if (typeof ts === 'object' && ts.seconds !== undefined) {
      return Number(ts.seconds) * 1000 + Math.floor(Number(ts.nanos || 0) / 1e6);
    }
    return 0;
  }

  function getCreatedMs(item) {
    const s = item?.summary;
    if (!s) return 0;
    return (
      tsToMs(s.createdTime) ||
      tsToMs(s.trajectoryMetadata?.createdAt) ||
      tsToMs(s.lastModifiedTime) ||
      0
    );
  }

  function isSummaryWrapper(el) {
    return (
      el !== null &&
      typeof el === 'object' &&
      typeof el.cascadeId === 'string' &&
      el.summary !== null &&
      typeof el.summary === 'object' &&
      ('createdTime' in el.summary ||
        'lastModifiedTime' in el.summary ||
        'trajectoryMetadata' in el.summary)
    );
  }

  function compareSummariesNewestCreatedFirst(a, b) {
    const diff = getCreatedMs(b) - getCreatedMs(a);
    if (diff !== 0) return diff;
    return String(a.cascadeId).localeCompare(String(b.cascadeId));
  }

  // 1. Hook Array.prototype.sort so any sort of conversation summary wrappers
  //    orders strictly by creation time descending (newest created at top).
  Array.prototype.sort = function agyPatchedSort(compareFn) {
    if (this.length > 1 && isSummaryWrapper(this[0]) && isSummaryWrapper(this[this.length - 1])) {
      return nativeSort.call(this, compareSummariesNewestCreatedFirst);
    }
    return nativeSort.call(this, compareFn);
  };

  // 2. Duck-typed React fiber inspection to keep projects sorted alphabetically
  //    and sync projectsConversationOrder (also triggers immediate React re-render).
  function getReactFiber(el) {
    if (!el) return null;
    const key = Object.keys(el).find((k) => k.startsWith('__reactFiber'));
    return key ? el[key] : null;
  }

  function findSidebarContext() {
    const nav =
      document.querySelector('[data-testid="conversation-list-sidebar"]') ||
      document.querySelector('[role="navigation"]');
    let cur = getReactFiber(nav);
    if (!cur) return null;

    let storageService = null;
    let projects = null;
    let summaries = null;

    while (cur) {
      const val = cur.memoizedProps?.value;
      if (!storageService && val && typeof val === 'object') {
        if (val.core?.storageService && typeof val.core.storageService.get === 'function') {
          storageService = val.core.storageService;
        } else if (val.storageService && typeof val.storageService.get === 'function') {
          storageService = val.storageService;
        }
      }

      if (!projects || !summaries) {
        let st = cur.memoizedState;
        let steps = 0;
        while (st && steps < 140) {
          const m = st.memoizedState;
          const candidate =
            Array.isArray(m) && m.length === 2 && Array.isArray(m[1]) ? m[0] : m;
          if (Array.isArray(candidate) && candidate.length > 0 && candidate[0] && typeof candidate[0] === 'object') {
            if (!projects && candidate[0].project && typeof candidate[0].project.id === 'string') {
              projects = candidate;
            } else if (!summaries && isSummaryWrapper(candidate[0])) {
              summaries = candidate;
            }
          }
          st = st.next;
          steps++;
        }
      }

      if (storageService && projects && summaries) break;
      cur = cur.return;
    }

    return { storageService, projects, summaries };
  }

  let syncScheduled = false;
  let lastProjectsJson = null;
  let lastConvsJson = null;

  function syncSidebarOrder(forceConvNudge = false) {
    const ctx = findSidebarContext();
    if (!ctx?.storageService) return false;
    const { storageService, projects, summaries } = ctx;

    // Enforce alphabetical project order (never auto-reordered)
    if (projects && projects.length > 0) {
      const realProjects = projects.filter(
        (p) => p?.project?.id && p.project.id !== 'outside-of-project' && !p.project.coordinator
      );
      const sortedIds = [...realProjects]
        .sort((a, b) =>
          String(a.project.name || a.project.id).localeCompare(
            String(b.project.name || b.project.id),
            undefined,
            { sensitivity: 'base', numeric: true }
          )
        )
        .map((p) => p.project.id);

      const desiredJson = JSON.stringify(sortedIds);
      const currentFolderSort = storageService.get('projectsFolderSortBy');
      const currentProjectsOrder = storageService.get('projectsOrder');

      if (currentFolderSort !== 'custom') {
        storageService.store('projectsFolderSortBy', 'custom');
      }
      if (currentProjectsOrder !== desiredJson) {
        storageService.store('projectsOrder', desiredJson);
        lastProjectsJson = desiredJson;
      }
    }

    // Keep projectsConversationOrder aligned with newest-created-first as well
    // (also invalidates sidebar useMemo on hot-reload so changes appear immediately)
    if (summaries && summaries.length > 0) {
      const sortedConvIds = [...summaries]
        .sort(compareSummariesNewestCreatedFirst)
        .map((s) => s.cascadeId);
      const desiredConvJson = JSON.stringify(sortedConvIds);
      const currentConvOrder = storageService.get('projectsConversationOrder');
      if (currentConvOrder !== desiredConvJson || forceConvNudge) {
        storageService.store('projectsConversationOrder', desiredConvJson);
        lastConvsJson = desiredConvJson;
      }
    }

    return true;
  }

  function scheduleSync() {
    if (syncScheduled) return;
    syncScheduled = true;
    setTimeout(() => {
      syncScheduled = false;
      try {
        syncSidebarOrder(false);
      } catch (err) {
        console.warn('[agy-sort-mod] sync error:', err);
      }
    }, 150);
  }

  // Observe DOM changes so newly added projects/conversations are immediately sorted
  const observer = new MutationObserver(() => scheduleSync());
  const startObserving = () => {
    const target = document.body || document.documentElement;
    if (target) {
      observer.observe(target, { childList: true, subtree: true });
    }
  };
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => {
      startObserving();
      syncSidebarOrder(true);
    }, { once: true });
  } else {
    startObserving();
    syncSidebarOrder(true);
  }

  // Periodic lightweight fallback (handles async hydration on startup)
  const intervalId = setInterval(() => {
    try {
      syncSidebarOrder(false);
    } catch {}
  }, 2000);

  window.__agySortMod = {
    version: VERSION,
    loadedAt: new Date().toISOString(),
    syncNow: () => syncSidebarOrder(true),
    getLastState: () => ({ lastProjectsJson, lastConvsJson }),
    cleanup() {
      clearInterval(intervalId);
      observer.disconnect();
      Array.prototype.sort = nativeSort;
    },
  };

  console.log('[agy-sort-mod] Active v' + VERSION + ' (conversations: newest created first, projects: alphabetical)');
})();
