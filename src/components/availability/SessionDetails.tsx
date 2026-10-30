'use client';

import { useEffect, useState } from 'react';
import { CalendarClock, MapPin, Pencil, X } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { dateLabel, rsvpSummary, sessionTime } from '@/features/availability/calendar';
import type { RsvpResponse, ScheduledSession, SchedulePayload } from '@/features/availability/data';

export function SessionDetails({ data, session, isDm, save, onEdit, onCancel }: {
  data: SchedulePayload; session: ScheduledSession; isDm: boolean; save: (body: Record<string, unknown>) => Promise<void>;
  onEdit: () => void; onCancel: () => void;
}) {
  const [busy, setBusy] = useState(false); const [error, setError] = useState('');
  const [now, setNow] = useState(Date.now);
  useEffect(() => { const timer = window.setInterval(() => setNow(Date.now()), 10_000); return () => window.clearInterval(timer); }, []);
  const summary = rsvpSummary(session, data.members);
  const response = session.rsvps.find((entry) => entry.userId === data.viewerId)?.response;
  const future = Date.parse(session.startsAt) > now;
  const open = session.status === 'scheduled' && future;
  const groups: { label: string; answer?: RsvpResponse; count: number }[] = [
    { label: 'Attending', answer: 'attending', count: summary.attending }, { label: 'Maybe', answer: 'maybe', count: summary.maybe },
    { label: 'Cannot Attend', answer: 'declined', count: summary.declined }, { label: 'No RSVP', count: summary.unknown }
  ];
  return <section className="schedule-session-detail">
    <div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0"><p className="schedule-section-label">{session.status === 'cancelled' ? 'Cancelled session' : 'Official session'}</p><h4 className="mt-1 text-xl font-bold">{session.title}</h4></div>
      {isDm && open && <div className="flex gap-1"><Button onClick={onEdit} aria-label="Edit session" title="Edit session" className="!p-2"><Pencil size={16} /></Button><Button variant="danger" onClick={onCancel} aria-label="Cancel session" title="Cancel session" className="!p-2"><X size={16} /></Button></div>}</div>
    <p className="mt-3 flex items-center gap-2 text-sm"><CalendarClock size={16} />{dateLabel(session.date, { month: 'short', day: 'numeric' })}, {sessionTime(session)}</p>
    {session.endsAt && <p className="mt-1 text-xs text-[var(--muted)]">Ends {new Intl.DateTimeFormat('en-US', { timeZone: session.timeZone, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' }).format(new Date(session.endsAt))}</p>}
    {session.location && <p className="mt-3 flex items-start gap-2 text-sm"><MapPin size={15} className="mt-0.5 shrink-0" />{(/^https?:\/\//i.test(session.location)) ? <a href={session.location} target="_blank" rel="noopener noreferrer" className="underline underline-offset-4">{session.location}</a> : <span>{session.location}</span>}</p>}
    {session.description && <p className="mt-3 whitespace-pre-wrap text-sm leading-6 text-[var(--muted)]">{session.description}</p>}
    {!isDm && open && <fieldset className="mt-5"><legend className="mb-2 text-sm font-bold">Your RSVP</legend><div className="schedule-rsvp-choices">{groups.filter((group) => group.answer).map((group) => <button key={group.answer} type="button" disabled={busy} aria-pressed={response === group.answer} className={response === group.answer ? 'is-selected' : ''} onClick={async () => {
      setBusy(true); setError('');
      try { await save({ action: 'rsvp', id: session.id, version: session.version, response: group.answer }); } catch (failure) { setError(failure instanceof Error ? failure.message : 'RSVP could not be saved.'); } finally { setBusy(false); }
    }}>{group.label}</button>)}</div></fieldset>}
    {error && <p className="schedule-error mt-3" role="alert">{error}</p>}
    <div className="schedule-rsvp-groups">{groups.map((group) => <div key={group.label}><h5>{group.label}<span>{group.count}</span></h5><p>{data.members.filter((member) => session.rsvps.find((entry) => entry.userId === member.id)?.response === group.answer).map((member) => member.name).join(', ') || 'None'}</p></div>)}</div>
  </section>;
}
