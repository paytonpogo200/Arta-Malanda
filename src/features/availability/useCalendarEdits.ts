'use client';

import { useEffect, useMemo, useRef, useState } from 'react';
import { isCalendarDate } from './calendar';
import { scheduleRequest, type CalendarAction, type CalendarChange } from './data';

type Edit = { action: CalendarAction; change: CalendarChange; sequence: number };
type Commit = (action: CalendarAction, changes: CalendarChange[]) => void;
type Snapshot = { drafts: Edit[]; error: string; saving: boolean };

// Account-scoped drafts survive tab changes; no session credentials are stored.
function createStore(userId: string) {
  const key = `arta:availability-edits:${userId}`;
  const queue = new Map<string, Edit>();
  const subscribers = new Map<() => void, Commit>();
  let sequence = 0, hydrated = false;
  let timer: ReturnType<typeof setTimeout> | null = null;
  let running: Promise<boolean> | null = null;
  let snapshot: Snapshot = { drafts: [], error: '', saving: false };
  function persist() {
    try {
      if (queue.size) localStorage.setItem(key, JSON.stringify([...queue.values()]));
      else localStorage.removeItem(key);
    } catch { /* Server saving still works when browser storage is unavailable. */ }
  }
  function publish(update: Partial<Snapshot> = {}) {
    snapshot = { ...snapshot, ...update, drafts: [...queue.values()] };
    for (const listener of subscribers.keys()) listener();
  }
  function restore() {
    if (hydrated) return;
    hydrated = true;
    try {
      const saved = JSON.parse(localStorage.getItem(key) ?? '[]');
      if (!Array.isArray(saved)) return;
      for (const entry of saved.slice(-1462)) {
        if (!entry || !entry.change || !isCalendarDate(entry.change.date)) continue;
        if (entry.action === 'availability' && !['inherit', 'available', 'unavailable'].includes(entry.change.status)) continue;
        if (entry.action === 'blocks' && (typeof entry.change.blocked !== 'boolean' || typeof entry.change.reason !== 'string' || entry.change.reason.length > 500)) continue;
        if (entry.action !== 'availability' && entry.action !== 'blocks') continue;
        queue.set(`${entry.action}:${entry.change.date}`, { ...entry, sequence: ++sequence });
      }
      publish();
    } catch { /* Invalid local drafts never affect authenticated server data. */ }
  }
  function flush(): Promise<boolean> {
    if (timer) { clearTimeout(timer); timer = null; }
    if (running) return running;
    if (!queue.size) return Promise.resolve(true);
    // Assign the promise before beginning work, including synchronous failure paths.
    running = Promise.resolve().then(async () => {
      publish({ saving: true, error: '' });
      try {
        while (queue.size) {
          const action = queue.values().next().value!.action;
          const batch = [...queue.values()].filter((edit) => edit.action === action).slice(0, 100);
          await scheduleRequest('/api/availability', { action, changes: batch.map((edit) => edit.change) }, true);
          for (const committed of subscribers.values()) committed(action, batch.map((edit) => edit.change));
          for (const edit of batch) {
            const editKey = `${edit.action}:${edit.change.date}`;
            if (queue.get(editKey)?.sequence === edit.sequence) queue.delete(editKey);
          }
          persist(); publish();
        }
        return true;
      } catch (failure) {
        publish({ error: failure instanceof Error ? failure.message : 'Availability could not be saved.' });
        return false;
      } finally {
        running = null; publish({ saving: false });
      }
    });
    return running;
  }
  return {
    getSnapshot: () => snapshot,
    subscribe(listener: () => void, committed: Commit) {
      restore(); subscribers.set(listener, committed); listener();
      return () => { subscribers.delete(listener); };
    },
    flush,
    enqueue(action: CalendarAction, change: CalendarChange) {
      queue.set(`${action}:${change.date}`, { action, change, sequence: ++sequence });
      persist(); publish();
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => { void flush(); }, 400);
    },
    discard() {
      if (running) return;
      queue.clear(); persist(); publish({ error: '' });
    },
  };
}
const stores = new Map<string, ReturnType<typeof createStore>>();

export function useCalendarEdits(userId: string, onCommitted: Commit) {
  const store = useMemo(() => {
    if (!stores.has(userId)) stores.set(userId, createStore(userId));
    return stores.get(userId)!;
  }, [userId]);
  const callback = useRef(onCommitted);
  const [snapshot, setSnapshot] = useState(store.getSnapshot);
  useEffect(() => { callback.current = onCommitted; }, [onCommitted]);
  useEffect(() => {
    const unsubscribe = store.subscribe(() => setSnapshot(store.getSnapshot()), (action, changes) => callback.current(action, changes));
    void store.flush();
    const onLeave = (event: BeforeUnloadEvent) => {
      if (!store.getSnapshot().drafts.length) return;
      void store.flush(); event.preventDefault();
    };
    const onHidden = () => { if (document.visibilityState === 'hidden') void store.flush(); };
    const onOnline = () => { void store.flush(); };
    window.addEventListener('beforeunload', onLeave);
    window.addEventListener('online', onOnline);
    document.addEventListener('visibilitychange', onHidden);
    return () => {
      unsubscribe();
      window.removeEventListener('beforeunload', onLeave); window.removeEventListener('online', onOnline);
      document.removeEventListener('visibilitychange', onHidden);
      void store.flush();
    };
  }, [store]);
  return { ...snapshot, enqueue: store.enqueue, flush: store.flush, discard: store.discard };
}
