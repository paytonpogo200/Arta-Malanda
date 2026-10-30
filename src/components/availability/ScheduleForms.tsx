'use client';

import { useMemo, useState, type FormEvent } from 'react';
import { ArrowRight, Check, Loader2 } from 'lucide-react';
import { ScheduleDialog as Modal } from './ScheduleDialog';
import { Button } from '@/components/ui/Button';
import { SelectField, TextAreaField, TextField } from '@/components/ui/Field';
import { dateLabel, localTimeCandidates, sessionTime, WEEKDAYS, zonedParts } from '@/features/availability/calendar';
import type { ScheduledSession, SchedulePayload } from '@/features/availability/data';

type Save = (body: Record<string, unknown>) => Promise<void>;
export function SessionForm({ data, date, session, onClose, save }: { data: SchedulePayload; date: string; session?: ScheduledSession; onClose: () => void; save: Save }) {
  const parts = session ? zonedParts(session.startsAt, data.timeZone) : null;
  const [form, setForm] = useState({ title: session?.title ?? 'D&D Session', date: parts?.date ?? date, time: parts?.time ?? '19:00',
    duration: session?.endsAt ? String(Math.round((Date.parse(session.endsAt) - Date.parse(session.startsAt)) / 60_000)) : '',
    description: session?.description ?? '', location: session?.location ?? '',
    fold: session && localTimeCandidates(parts!.date, parts!.time, data.timeZone).at(-1) === Date.parse(session.startsAt) ? 'later' : 'earlier' });
  const [busy, setBusy] = useState(false); const [error, setError] = useState(''); const [review, setReview] = useState(false);
  const candidates = useMemo(() => localTimeCandidates(form.date, form.time, data.timeZone), [data.timeZone, form.date, form.time]);
  const target = candidates[form.fold === 'later' ? candidates.length - 1 : 0];
  const moved = session && target !== Date.parse(session.startsAt);
  async function submit(event?: FormEvent, confirmed = false) {
    event?.preventDefault();
    if (!candidates.length) { setError('That local time does not exist because the clocks change. Choose another time.'); return; }
    if (moved && !confirmed) { setReview(true); return; }
    setBusy(true); setError('');
    try { await save({ action: 'session', id: session?.id, version: session?.version, details: { ...form, duration: form.duration ? Number(form.duration) : null } }); onClose(); }
    catch (failure) { setError(failure instanceof Error ? failure.message : 'Session could not be saved.'); }
    finally { setBusy(false); }
  }
  return <Modal title={review ? 'Confirm Reschedule' : session ? 'Edit Session' : 'Schedule Session'} onClose={() => { if (!busy) onClose(); }}>
    {error && <p className="schedule-error" role="alert">{error}</p>}
    {review && session ? <div className="grid gap-5">
      <h4 className="text-xl font-bold">{form.title}</h4>
      <div className="schedule-reschedule"><div><span className="text-xs text-[var(--muted)]">Current time</span><p>{dateLabel(session.date)}</p><strong>{sessionTime(session)}</strong></div><ArrowRight size={22} /><div><span className="text-xs text-[var(--muted)]">New time</span><p>{dateLabel(form.date)}</p><strong>{new Intl.DateTimeFormat('en-US', { timeZone: data.timeZone, hour: 'numeric', minute: '2-digit', timeZoneName: 'short' }).format(target)}</strong></div></div>
      <p className="text-sm text-[var(--muted)]">Players will be notified and asked to RSVP again.</p>
      <div className="schedule-form-actions"><Button type="button" disabled={busy} onClick={() => setReview(false)}>Back</Button><Button variant="primary" disabled={busy} onClick={() => void submit(undefined, true)}>{busy && <Loader2 size={16} className="animate-spin" />} Confirm Reschedule</Button></div>
    </div> : <form onSubmit={(event) => void submit(event)} className="grid gap-4">
      <label className="schedule-field">Session title<TextField required maxLength={120} value={form.title} onChange={(event) => setForm({ ...form, title: event.target.value })} /></label>
      <div className="grid grid-cols-2 gap-3"><label className="schedule-field">Date<TextField type="date" min={data.today} required value={form.date} onChange={(event) => setForm({ ...form, date: event.target.value })} /></label><label className="schedule-field">Start time<TextField type="time" required value={form.time} onChange={(event) => setForm({ ...form, time: event.target.value })} /></label></div>
      <p className="text-xs text-[var(--muted)]">{data.timeZone}</p>
      {candidates.length > 1 && <label className="schedule-field">Repeated clock hour<SelectField value={form.fold} onChange={(event) => setForm({ ...form, fold: event.target.value })}><option value="earlier">First occurrence</option><option value="later">Second occurrence</option></SelectField></label>}
      <label className="schedule-field">Duration in minutes <span className="schedule-optional">Optional</span><TextField type="number" min={1} max={1440} step={1} placeholder="No end time" value={form.duration} onChange={(event) => setForm({ ...form, duration: event.target.value })} /></label>
      <label className="schedule-field">Location or meeting link <span className="schedule-optional">Optional</span><TextField maxLength={1000} value={form.location} onChange={(event) => setForm({ ...form, location: event.target.value })} /></label>
      <label className="schedule-field">Description <span className="schedule-optional">Optional</span><TextAreaField rows={5} maxLength={8000} value={form.description} onChange={(event) => setForm({ ...form, description: event.target.value })} /></label>
      <div className="schedule-form-actions"><Button type="button" disabled={busy} onClick={onClose}>Cancel</Button><Button variant="primary" disabled={busy}>{busy && <Loader2 size={16} className="animate-spin" />}{session ? 'Save Session' : 'Schedule Session'}</Button></div>
    </form>}
  </Modal>;
}

export function WeeklyForm({ data, onClose, save }: { data: SchedulePayload; onClose: () => void; save: Save }) {
  const rule = data.rules.filter((item) => item.userId === data.viewerId && item.effectiveFrom <= data.today).sort((a, b) => b.effectiveFrom.localeCompare(a.effectiveFrom))[0];
  const [days, setDays] = useState(rule?.weekdays ?? []); const [busy, setBusy] = useState(false); const [error, setError] = useState('');
  return <Modal title="Set Recurring Availability" onClose={() => { if (!busy) onClose(); }}>
    <form className="grid gap-5" onSubmit={async (event) => {
      event.preventDefault(); setBusy(true); setError('');
      try { await save({ action: 'weekly', weekdays: days }); onClose(); } catch (failure) { setError(failure instanceof Error ? failure.message : 'Schedule could not be saved.'); } finally { setBusy(false); }
    }}>
      <fieldset><legend className="mb-3 text-sm text-[var(--muted)]">Weekly availability from {dateLabel(data.today, { month: 'long', day: 'numeric' })}</legend><div className="schedule-weekday-choices">{WEEKDAYS.map((day, index) => <button type="button" role="checkbox" aria-checked={days.includes(index)} aria-label={day} title={day} className={days.includes(index) ? 'is-checked' : ''} key={day} onClick={() => setDays(days.includes(index) ? days.filter((value) => value !== index) : [...days, index])}><Check size={15} className={days.includes(index) ? '' : 'invisible'} /><span>{day.slice(0, 3)}</span></button>)}</div></fieldset>
      {error && <p className="schedule-error" role="alert">{error}</p>}
      <div className="schedule-form-actions"><Button type="button" onClick={onClose} disabled={busy}>Cancel</Button><Button variant="primary" disabled={busy}>{busy && <Loader2 size={16} className="animate-spin" />} Save Weekly Availability</Button></div>
    </form>
  </Modal>;
}

export function ScheduleSettings({ data, onClose, save }: { data: SchedulePayload; onClose: () => void; save: Save }) {
  const [zone, setZone] = useState(data.timeZone); const [members, setMembers] = useState(data.members.map((member) => member.id));
  const [busy, setBusy] = useState(false); const [error, setError] = useState('');
  const zones = useMemo(() => [...new Set([data.timeZone, 'UTC', ...Intl.supportedValuesOf('timeZone')])], [data.timeZone]);
  return <Modal title="Scheduling Settings" onClose={() => { if (!busy) onClose(); }}>
    <form className="grid gap-5" onSubmit={async (event) => {
      event.preventDefault(); setBusy(true); setError('');
      try { await save({ action: 'settings', timeZone: zone, members }); onClose(); } catch (failure) { setError(failure instanceof Error ? failure.message : 'Settings could not be saved.'); } finally { setBusy(false); }
    }}>
      <label className="schedule-field">Campaign time zone<TextField list="schedule-time-zones" required value={zone} onChange={(event) => setZone(event.target.value)} /><datalist id="schedule-time-zones">{zones.map((timeZone) => <option key={timeZone} value={timeZone} />)}</datalist></label>
      <fieldset><legend className="mb-3 font-bold">Campaign players <span className="text-[var(--muted)]">({members.length})</span></legend><div className="schedule-roster">{data.eligiblePlayers.map((player) => <label key={player.id}><input type="checkbox" checked={members.includes(player.id)} onChange={(event) => setMembers(event.target.checked ? [...members, player.id] : members.filter((id) => id !== player.id))} /><span>{player.name}</span></label>)}{!data.eligiblePlayers.length && <p className="text-sm text-[var(--muted)]">No player accounts.</p>}</div></fieldset>
      {error && <p className="schedule-error" role="alert">{error}</p>}
      <div className="schedule-form-actions"><Button type="button" onClick={onClose} disabled={busy}>Cancel</Button><Button variant="primary" disabled={busy}>{busy && <Loader2 size={16} className="animate-spin" />} Save Settings</Button></div>
    </form>
  </Modal>;
}
