'use client';

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { CalendarCheck, CalendarDays, CalendarPlus, Check, ChevronLeft, ChevronRight, ListChecks, Loader2, LockKeyhole, RefreshCw, Settings2, Sparkles } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { ScheduleDialog as Modal } from './ScheduleDialog';
import { SelectField, TextField } from '@/components/ui/Field';
import { CalendarGrid, type CalendarMode } from './CalendarGrid';
import { ScheduleSettings, SessionForm, WeeklyForm } from './ScheduleForms';
import { SessionDetails } from './SessionDetails';
import { addDays, availabilityFor, bestDates, calendarDays, dateLabel, daySummary, moveMonth, rsvpSummary, sessionOnDate, sessionTime, toggleOverride } from '@/features/availability/calendar';
import { applyCalendarChanges, scheduleRequest, type CalendarAction, type CalendarChange, type SchedulePayload, type ScheduledSession } from '@/features/availability/data';
import { useCalendarEdits } from '@/features/availability/useCalendarEdits';
import { useLiveRefresh } from '@/hooks/useLiveRefresh';
import type { Profile } from '@/lib/types';

export type SessionRequest = { id: string; nonce: number };
type View = 'calendar' | 'best' | 'sessions';
const VIEWS = [{ id: 'calendar', label: 'Calendar', icon: CalendarDays }, { id: 'best', label: 'Best Dates', icon: Sparkles }, { id: 'sessions', label: 'Session Management', icon: ListChecks }] as const;

function SessionRow({ session, data, open }: { session: ScheduledSession; data: SchedulePayload; open: () => void }) {
  const summary = rsvpSummary(session, data.members);
  return <button className="schedule-session-row" type="button" onClick={open}>
    <span className="schedule-date-emblem"><span>{dateLabel(session.date, { month: 'short' })}</span><strong>{Number(session.date.slice(-2))}</strong></span>
    <span className="min-w-0"><strong className="block">{session.title}</strong><span className="mt-1 block text-xs text-[var(--muted)]">{sessionTime(session)}{session.status === 'cancelled' ? ' · Cancelled' : ''}</span>{session.location && <span className="mt-1 block truncate text-xs text-[var(--muted)]">{session.location}</span>}<span className="mt-2 block text-xs text-[var(--teal)]">{summary.attending}/{data.members.length} attending{summary.maybe ? ` · ${summary.maybe} maybe` : ''}</span></span>
    <ChevronRight size={17} className="shrink-0 text-[var(--muted)]" />
  </button>;
}

export function AvailabilityPanel({ profile, sessionRequest, onSessionClose }: { profile: Profile; sessionRequest?: SessionRequest | null; onSessionClose?: () => void }) {
  const isDm = profile.role === 'dm';
  const [month, setMonth] = useState(() => `${new Date().toISOString().slice(0, 7)}-01`);
  const [data, setData] = useState<SchedulePayload | null>(null);
  const [view, setView] = useState<View>('calendar'); const [mode, setMode] = useState<CalendarMode>(null);
  const [loadError, setLoadError] = useState(''); const [loading, setLoading] = useState(true);
  const [selectedDay, setSelectedDay] = useState<string | null>(null); const [selectedSessionId, setSelectedSessionId] = useState<string | null>(null);
  const [editor, setEditor] = useState<{ date: string; session?: ScheduledSession } | null>(null);
  const [weekly, setWeekly] = useState(false); const [settings, setSettings] = useState(false);
  const [cancelSession, setCancelSession] = useState<ScheduledSession | null>(null); const [cancelling, setCancelling] = useState(false); const [actionError, setActionError] = useState('');
  const [blockReason, setBlockReason] = useState(''); const [bestRange, setBestRange] = useState(30); const [bestCount, setBestCount] = useState(10);
  const [olderHistory, setOlderHistory] = useState<ScheduledSession[]>([]); const [historyMore, setHistoryMore] = useState<boolean | null>(null); const [historyBusy, setHistoryBusy] = useState(false);
  const mounted = useRef(true); const readSequence = useRef(0); const initialMonth = useRef(false); const openedRequest = useRef<number | null>(null);
  const days = useMemo(() => calendarDays(month), [month]);
  const requestedId = sessionRequest?.id;
  const query = useMemo(() => {
    const params = new URLSearchParams({ start: days[0], end: days.at(-1)! });
    if (requestedId) params.set('session', requestedId);
    return params;
  }, [days, requestedId]);
  const refresh = useCallback(async () => {
    const sequence = ++readSequence.current;
    try {
      const payload = await scheduleRequest<SchedulePayload>(`/api/availability?${query}`);
      if (!mounted.current || sequence !== readSequence.current) return;
      setData(payload); setLoadError('');
      if (!initialMonth.current) { initialMonth.current = true; setMonth(`${payload.today.slice(0, 7)}-01`); }
    } catch (failure) {
      if (!mounted.current || sequence !== readSequence.current) return;
      setLoadError(failure instanceof Error ? failure.message : 'The schedule could not be loaded.');
      if (failure && typeof failure === 'object' && 'status' in failure && (failure.status === 401 || failure.status === 403)) setData(null);
    } finally { if (mounted.current && sequence === readSequence.current) setLoading(false); }
  }, [query]);
  const onCommitted = useCallback((action: CalendarAction, changes: CalendarChange[]) => {
    readSequence.current += 1;
    setData((current) => current ? applyCalendarChanges(current, action, changes) : current);
  }, []);
  const edits = useCalendarEdits(profile.id, onCommitted);
  const visible = useMemo(() => {
    if (!data) return null;
    return (['availability', 'blocks'] as const).reduce((current, action) => applyCalendarChanges(current, action, edits.drafts.filter((edit) => edit.action === action).map((edit) => edit.change)), data);
  }, [data, edits.drafts]);
  useEffect(() => {
    mounted.current = true; void refresh();
    const interval = window.setInterval(() => { if (document.visibilityState === 'visible') void refresh(); }, 30_000);
    const resume = () => { if (document.visibilityState === 'visible') void refresh(); };
    document.addEventListener('visibilitychange', resume);
    return () => { mounted.current = false; window.clearInterval(interval); document.removeEventListener('visibilitychange', resume); };
  }, [refresh]);
  useLiveRefresh(['availability'], refresh);
  useEffect(() => {
    if (!data?.requestedSession || !sessionRequest || data.requestedSession.id !== sessionRequest.id || openedRequest.current === sessionRequest.nonce) return;
    openedRequest.current = sessionRequest.nonce;
    setSelectedSessionId(data.requestedSession.id); setSelectedDay(data.requestedSession.date); setMonth(`${data.requestedSession.date.slice(0, 7)}-01`); setView('calendar');
  }, [data?.requestedSession, sessionRequest]);

  const allSessions = useMemo(() => {
    const byId = new Map<string, ScheduledSession>();
    if (visible) for (const session of [...visible.sessions, ...visible.upcoming, ...visible.history, ...olderHistory, ...(visible.requestedSession ? [visible.requestedSession] : [])]) {
      if (!byId.has(session.id) || byId.get(session.id)!.version <= session.version) byId.set(session.id, session);
    }
    return [...byId.values()];
  }, [visible, olderHistory]);
  const recommendations = useMemo(() => visible ? bestDates(visible, bestRange) : [], [visible, bestRange]);
  const history = useMemo(() => {
    const ids = new Set([...(visible?.history.slice(0, 20).map((session) => session.id) ?? []), ...olderHistory.map((session) => session.id)]);
    return allSessions.filter((session) => ids.has(session.id)).sort((a, b) => b.startsAt.localeCompare(a.startsAt) || b.id.localeCompare(a.id));
  }, [allSessions, olderHistory, visible?.history]);
  function openSession(session: ScheduledSession) {
    setSelectedSessionId(session.id); setSelectedDay(session.date); setView('calendar'); setMonth(`${session.date.slice(0, 7)}-01`);
  }
  async function save(body: Record<string, unknown>) {
    if (body.action !== 'rsvp' && !await edits.flush()) throw new Error('Save or discard your pending calendar changes first.');
    const reply = await scheduleRequest<{ session: ScheduledSession | null }>('/api/availability', body);
    if (body.action === 'session' && reply.session) {
      const session = reply.session;
      setData((current) => current ? { ...current, sessions: [...current.sessions.filter((entry) => entry.id !== session.id), session],
        upcoming: [...current.upcoming.filter((entry) => entry.id !== session.id), session].sort((a, b) => a.startsAt.localeCompare(b.startsAt)).slice(0, 12) } : current);
      setSelectedDay(session.date); setSelectedSessionId(session.id); setMonth(`${session.date.slice(0, 7)}-01`);
    }
    await refresh();
  }
  async function changeMode(next: CalendarMode) {
    if (await edits.flush()) { setMode(next); setActionError(''); }
  }
  function paint(day: string, wanted: boolean) {
    if (!visible || day < visible.today || day > addDays(visible.today, 730)) return;
    if (mode === 'blocks' && isDm) {
      if (visible.sessions.some((session) => sessionOnDate(session, day, visible.timeZone))) return;
      edits.enqueue('blocks', { date: day, blocked: wanted, reason: blockReason });
    } else if (mode === 'availability' && !isDm && !visible.blocks.some((block) => block.date === day)) {
      edits.enqueue('availability', { date: day, status: toggleOverride(visible, visible.viewerId, day, wanted) });
    }
  }
  function choose(day: string) {
    if (!visible) return;
    if (mode) paint(day, mode === 'blocks' ? !visible.blocks.some((block) => block.date === day) : availabilityFor(visible, visible.viewerId, day).status !== 'available');
    else { setSelectedDay(day); setSelectedSessionId(null); }
  }
  async function loadHistory() {
    if (!history.length) return;
    setHistoryBusy(true); setActionError('');
    try {
      const nextQuery = new URLSearchParams(query); nextQuery.set('before', history.at(-1)!.id);
      const payload = await scheduleRequest<SchedulePayload>(`/api/availability?${nextQuery}`);
      if (mounted.current) { setOlderHistory((current) => [...current, ...payload.history.slice(0, 20)]); setHistoryMore(payload.history.length > 20); }
    } catch (failure) { setActionError(failure instanceof Error ? failure.message : 'Past sessions could not be loaded.'); }
    finally { if (mounted.current) setHistoryBusy(false); }
  }

  if (!visible) return <section className="availability-panel" aria-busy={loading}><h2 className="text-3xl font-bold">Availability</h2>{loading ? <p className="mt-5 flex items-center gap-2 text-[var(--muted)]"><Loader2 size={18} className="animate-spin" /> Loading calendar</p> : <div className="mt-5"><p className="schedule-error" role="alert">{loadError}</p><Button className="mt-3" onClick={() => { setLoading(true); void refresh(); }}>Retry</Button></div>}</section>;

  const inspected = selectedSessionId ? allSessions.find((session) => session.id === selectedSessionId) : visible.sessions.find((session) => selectedDay && sessionOnDate(session, selectedDay, visible.timeZone));
  const summary = selectedDay ? daySummary(visible, selectedDay) : null;
  const selectedBlock = visible.blocks.find((block) => block.date === selectedDay);
  const override = visible.overrides.find((entry) => entry.userId === visible.viewerId && entry.date === selectedDay);
  const detailOpen = selectedDay && !editor && !weekly && !settings && !cancelSession;
  const canChangeSelected = selectedDay && selectedDay >= visible.today && selectedDay <= addDays(visible.today, 730);

  return <section className="availability-panel">
    <header className="schedule-header"><div><p className="eyebrow">Around the Table</p><h2 className="mt-1 text-3xl font-bold">Availability</h2><p className="mt-2 text-xs text-[var(--muted)]">{visible.timeZone} <span aria-hidden="true">·</span> {visible.members.length} campaign players</p></div><div className="flex items-center gap-2"><span className="schedule-save-state" role="status" aria-live="polite">{edits.saving ? <><Loader2 size={13} className="animate-spin" /> Saving</> : edits.drafts.length ? 'Unsaved changes' : <><Check size={13} /> Saved</>}</span><Button onClick={() => void refresh()} aria-label="Refresh availability" title="Refresh availability" className="!p-2"><RefreshCw size={17} /></Button>{isDm && <Button onClick={() => setSettings(true)} aria-label="Scheduling settings" title="Scheduling settings" className="!p-2"><Settings2 size={18} /></Button>}</div></header>
    {(loadError || actionError) && <p role="alert" className="schedule-error mb-3">{loadError || actionError}</p>}
    {edits.error && <div role="alert" className="schedule-error mb-3"><p>{edits.error}</p><div className="mt-2 flex flex-wrap gap-2"><Button onClick={() => void edits.flush()} disabled={edits.saving}>Retry Save</Button><Button onClick={edits.discard} disabled={edits.saving}>Discard Unsaved Changes</Button></div></div>}
    {!visible.members.length && <div className="schedule-empty mb-4"><p>No campaign players selected.</p>{isDm && <Button className="mt-3" onClick={() => setSettings(true)}>Set Campaign Roster</Button>}</div>}
    <div className="schedule-view-tabs" role="tablist" aria-label="Scheduling views">
      {VIEWS.filter((entry) => isDm || entry.id !== 'best').map(({ id, label, icon: Icon }) => <button key={id} role="tab" aria-selected={view === id} aria-controls={`schedule-view-${id}`} id={`schedule-tab-${id}`} type="button" onClick={() => setView(id)} className={view === id ? 'is-active' : ''}><Icon size={16} /><span>{id === 'sessions' && !isDm ? 'Sessions' : label}</span></button>)}
    </div>
    {view === 'calendar' && <div id="schedule-view-calendar" role="tabpanel" aria-labelledby="schedule-tab-calendar" className="schedule-calendar-layout">
      <div className="min-w-0">
        <div className="schedule-calendar-tools"><div className="flex min-w-0 items-center gap-2"><Button onClick={() => setMonth(moveMonth(month, -1))} aria-label="Previous month" title="Previous month" className="!p-2"><ChevronLeft size={20} /></Button><h3 aria-live="polite" className="schedule-month">{dateLabel(month, { month: 'long', year: 'numeric' })}</h3><Button onClick={() => setMonth(moveMonth(month, 1))} aria-label="Next month" title="Next month" className="!p-2"><ChevronRight size={20} /></Button></div><Button onClick={() => setMonth(`${visible.today.slice(0, 7)}-01`)} className="!px-3 !py-2">Today</Button></div>
        <div className="schedule-selection-tools">{mode ? <><span className="flex items-center gap-2 text-sm font-bold">{mode === 'blocks' ? <LockKeyhole size={16} /> : <CalendarCheck size={16} />}{mode === 'blocks' ? 'Block Dates' : 'Choose Availability'}</span><Button variant="primary" disabled={edits.saving} onClick={() => void changeMode(null)} className="!py-2">Done</Button></> : <>{!isDm && <Button variant="teal" onClick={() => void changeMode('availability')} className="inline-flex items-center gap-2"><CalendarCheck size={16} /> Choose Availability</Button>}{!isDm && <Button onClick={() => setWeekly(true)} className="!py-2">Recurring Availability</Button>}{isDm && <Button onClick={() => void changeMode('blocks')} className="inline-flex items-center gap-2"><LockKeyhole size={15} /> Block Dates</Button>}{isDm && <Button variant="primary" onClick={() => setEditor({ date: visible.today })} className="inline-flex items-center gap-2"><CalendarPlus size={16} /> Schedule Session</Button>}</> }</div>
        {mode === 'blocks' && <label className="schedule-field mb-3">Block reason <span className="schedule-optional">Optional</span><TextField maxLength={500} value={blockReason} onChange={(event) => setBlockReason(event.target.value)} /></label>}
        <CalendarGrid data={visible} month={month} mode={mode} onChoose={choose} onPaint={paint} onMonthChange={setMonth} />
        <div className="schedule-legend" aria-label="Calendar legend"><span><i className="legend-available" /> Available</span><span><i className="legend-blocked" /> Blocked</span><span><i className="legend-session" /> Session</span><span><i className="legend-today" /> Today</span></div>
      </div>
      <aside className="schedule-upcoming"><div className="flex items-center justify-between gap-2"><h3 className="text-lg font-bold">Upcoming Sessions</h3><CalendarDays size={17} className="text-[var(--brass)]" /></div><div className="mt-3">{visible.upcoming.slice(0, 6).map((session) => <SessionRow key={session.id} session={session} data={visible} open={() => openSession(session)} />)}{!visible.upcoming.length && <p className="schedule-empty">No upcoming sessions.</p>}</div>{visible.upcoming.length > 6 && <Button className="mt-3 w-full" onClick={() => setView('sessions')}>View Sessions</Button>}</aside>
    </div>}
    {view === 'best' && isDm && <div id="schedule-view-best" role="tabpanel" aria-labelledby="schedule-tab-best"><div className="mb-4 flex flex-wrap items-center justify-between gap-3"><h3 className="text-xl font-bold">Best Dates</h3><label className="flex items-center gap-2 text-sm text-[var(--muted)]">Next<SelectField className="!w-auto !py-2" value={bestRange} onChange={(event) => { setBestRange(Number(event.target.value)); setBestCount(10); }}><option value={30}>30 days</option><option value={90}>90 days</option></SelectField></label></div>
      <div className="schedule-best-list">{recommendations.slice(0, bestCount).map((entry, index) => <article key={entry.date} className="schedule-best-row"><span className="schedule-rank">{index + 1}</span><div className="min-w-0"><h4 className="font-bold">{dateLabel(entry.date, { weekday: 'short', month: 'long', day: 'numeric' })}</h4><p className={`mt-1 text-sm ${entry.available === entry.total ? 'text-[var(--teal)]' : 'text-[var(--muted)]'}`}>{entry.available}/{entry.total} available</p><p className="mt-1 text-xs text-[var(--muted)]">{entry.unavailable} unavailable <span aria-hidden="true">·</span> {entry.unknown} not responded</p></div><Button onClick={() => setEditor({ date: entry.date })} aria-label={`Schedule ${dateLabel(entry.date)}`} title="Schedule session" className="!p-3"><CalendarPlus size={18} /></Button></article>)}{!recommendations.length && <p className="schedule-empty">No eligible dates in this range.</p>}</div>{recommendations.length > bestCount && <Button className="mt-4" onClick={() => setBestCount((count) => count + 10)}>More Dates</Button>}</div>}
    {view === 'sessions' && <div id="schedule-view-sessions" role="tabpanel" aria-labelledby="schedule-tab-sessions" className="schedule-management"><section><h3 className="rule-title mb-3 text-xl font-bold">Upcoming Sessions</h3>{visible.upcoming.map((session) => <SessionRow key={session.id} session={session} data={visible} open={() => openSession(session)} />)}{!visible.upcoming.length && <p className="schedule-empty">No upcoming sessions.</p>}</section><section><h3 className="rule-title mb-3 text-xl font-bold">Previous &amp; Cancelled</h3>{history.map((session) => <SessionRow key={session.id} session={session} data={visible} open={() => openSession(session)} />)}{!history.length && <p className="schedule-empty">No previous sessions.</p>}{(historyMore ?? visible.history.length > 20) && <Button className="mt-4" disabled={historyBusy} onClick={() => void loadHistory()}>{historyBusy && <Loader2 size={15} className="animate-spin" />} Load Earlier Sessions</Button>}</section></div>}
    {detailOpen && <Modal title={dateLabel(selectedDay)} onClose={() => { setSelectedDay(null); setSelectedSessionId(null); onSessionClose?.(); }}>
      {selectedBlock && <div className="schedule-block-notice"><LockKeyhole size={17} /><div><strong>Blocked by the DM</strong>{selectedBlock.reason && <p className="mt-1 whitespace-pre-wrap">{selectedBlock.reason}</p>}</div></div>}
      {inspected && <SessionDetails key={inspected.id} data={visible} session={inspected} isDm={isDm} save={save} onEdit={() => setEditor({ date: inspected.date, session: inspected })} onCancel={() => { setCancelSession(inspected); setActionError(''); }} />}
      {!isDm && canChangeSelected && !selectedBlock && <label className="schedule-field my-4">Your availability<SelectField value={override?.status ?? 'inherit'} onChange={(event) => edits.enqueue('availability', { date: selectedDay, status: event.target.value as 'available' | 'unavailable' | 'inherit' })}><option value="inherit">Use weekly rule ({availabilityFor({ ...visible, overrides: [] }, visible.viewerId, selectedDay).status === 'unknown' ? 'not set' : availabilityFor({ ...visible, overrides: [] }, visible.viewerId, selectedDay).status})</option><option value="available">Available for this date</option><option value="unavailable">Unavailable for this date</option></SelectField></label>}
      {summary && <div className="schedule-attendance">{([{ status: 'available', label: 'Available' }, { status: 'unavailable', label: 'Unavailable' }, { status: 'unknown', label: 'Not Responded' }] as const).map((group) => <section key={group.status}><h4>{group.label}<span>{summary.people.filter((person) => person.status === group.status).length}</span></h4>{summary.people.filter((person) => person.status === group.status).map((person) => <p key={person.id}><span>{person.name}</span><small>{person.source}</small></p>)}{!summary.people.some((person) => person.status === group.status) && <p className="text-[var(--muted)]">None</p>}</section>)}</div>}
      {isDm && canChangeSelected && <div className="schedule-form-actions">{!inspected && <Button onClick={async () => {
        try { await save({ action: 'blocks', changes: [{ date: selectedDay, blocked: !selectedBlock, reason: blockReason }] }); } catch (failure) { setActionError(failure instanceof Error ? failure.message : 'Date could not be updated.'); }
      }}>{selectedBlock ? 'Unblock Date' : 'Block Date'}</Button>}{!inspected && !selectedBlock && <Button variant="primary" onClick={() => setEditor({ date: selectedDay })}>Schedule Session</Button>}</div>}
      {actionError && <p className="schedule-error mt-3" role="alert">{actionError}</p>}
    </Modal>}
    {editor && <SessionForm key={editor.session?.id ?? editor.date} data={visible} date={editor.date} session={editor.session} onClose={() => setEditor(null)} save={save} />}
    {weekly && <WeeklyForm data={visible} onClose={() => setWeekly(false)} save={save} />}
    {settings && isDm && <ScheduleSettings data={visible} onClose={() => setSettings(false)} save={save} />}
    {cancelSession && <Modal title="Cancel Session?" onClose={() => { if (!cancelling) setCancelSession(null); }}><h4 className="text-xl font-bold">{cancelSession.title}</h4><p className="mt-2 text-sm text-[var(--muted)]">{dateLabel(cancelSession.date)} · {sessionTime(cancelSession)}</p><p className="mt-4 text-sm">All campaign players will be notified.</p>{actionError && <p className="schedule-error mt-3" role="alert">{actionError}</p>}<div className="schedule-form-actions"><Button disabled={cancelling} onClick={() => setCancelSession(null)}>Keep Session</Button><Button variant="danger" disabled={cancelling} onClick={async () => {
      setCancelling(true); setActionError('');
      try { await save({ action: 'cancel', id: cancelSession.id, version: cancelSession.version }); setCancelSession(null); setSelectedSessionId(null); } catch (failure) { setActionError(failure instanceof Error ? failure.message : 'Session could not be cancelled.'); } finally { setCancelling(false); }
    }}>{cancelling && <Loader2 size={16} className="animate-spin" />} Confirm Cancellation</Button></div></Modal>}
  </section>;
}
