'use client';

import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import { CalendarClock, Check, LockKeyhole } from 'lucide-react';
import { addDays, availabilityFor, calendarDays, dateLabel, daySummary, moveMonth, sessionOnDate, sessionTime, WEEKDAYS } from '@/features/availability/calendar';
import type { SchedulePayload } from '@/features/availability/data';

export type CalendarMode = 'availability' | 'blocks' | null;
export function CalendarGrid({ data, month, mode, onChoose, onPaint, onMonthChange }: {
  data: SchedulePayload; month: string; mode: CalendarMode;
  onChoose: (day: string) => void; onPaint: (day: string, wanted: boolean) => void; onMonthChange: (month: string) => void;
}) {
  const days = calendarDays(month);
  const [focused, setFocused] = useState(data.today);
  const nodes = useRef(new Map<string, HTMLButtonElement>());
  const drag = useRef<{ wanted: boolean; seen: Set<string> } | null>(null);
  const suppressClick = useRef(false);
  const pendingFocus = useRef<string | null>(null);
  const tabStop = days.includes(focused) ? focused : days.find((day) => day.startsWith(month.slice(0, 7)))!;
  useEffect(() => {
    const stop = () => { drag.current = null; };
    window.addEventListener('pointerup', stop); window.addEventListener('pointercancel', stop); window.addEventListener('blur', stop);
    return () => { window.removeEventListener('pointerup', stop); window.removeEventListener('pointercancel', stop); window.removeEventListener('blur', stop); };
  }, []);
  useEffect(() => {
    if (pendingFocus.current && nodes.current.has(pendingFocus.current)) {
      nodes.current.get(pendingFocus.current)?.focus(); pendingFocus.current = null;
    }
  }, [month]);
  function canEdit(day: string) {
    return day >= data.today && day <= addDays(data.today, 730)
      && (mode === 'blocks' ? !data.sessions.some((session) => sessionOnDate(session, day, data.timeZone)) : !data.blocks.some((block) => block.date === day));
  }
  function keyboard(event: KeyboardEvent<HTMLButtonElement>, day: string) {
    let next: string | null = null;
    if (event.key === 'ArrowRight') next = addDays(day, 1);
    if (event.key === 'ArrowLeft') next = addDays(day, -1);
    if (event.key === 'ArrowDown') next = addDays(day, 7);
    if (event.key === 'ArrowUp') next = addDays(day, -7);
    if (event.key === 'Home') next = addDays(day, -new Date(`${day}T12:00:00Z`).getUTCDay());
    if (event.key === 'End') next = addDays(day, 6 - new Date(`${day}T12:00:00Z`).getUTCDay());
    if (event.key === 'PageUp' || event.key === 'PageDown') next = moveMonth(day, event.key === 'PageUp' ? -1 : 1);
    if (next) {
      event.preventDefault(); setFocused(next);
      if (days.includes(next)) nodes.current.get(next)?.focus();
      else { pendingFocus.current = next; onMonthChange(`${next.slice(0, 7)}-01`); }
    } else if (event.key === ' ' || event.key === 'Enter') {
      event.preventDefault();
      if (!event.repeat && (!mode || canEdit(day))) onChoose(day);
    }
  }
  return (
    <div role="grid" aria-label={dateLabel(month, { month: 'long', year: 'numeric' })} className="availability-grid" aria-multiselectable={mode === 'availability'}>
      <div role="row" className="availability-week">
        {WEEKDAYS.map((day) => <div role="columnheader" key={day} className="availability-weekday"><abbr title={day}>{day.slice(0, 3)}</abbr></div>)}
      </div>
      {Array.from({ length: 6 }, (_, week) => (
        <div role="row" className="availability-week" key={days[week * 7]}>
          {days.slice(week * 7, week * 7 + 7).map((day) => {
            const summary = daySummary(data, day);
            const mine = availabilityFor(data, data.viewerId, day).status === 'available';
            const blocked = data.blocks.some((block) => block.date === day);
            const session = data.sessions.find((entry) => sessionOnDate(entry, day, data.timeZone));
            const state = session ? 'session' : blocked ? 'blocked' : mine ? 'available' : 'neutral';
            const all = summary.total > 0 && summary.available === summary.total;
            const readonly = Boolean(mode && !canEdit(day));
            const label = `${dateLabel(day)}. ${session ? `Session: ${session.title}. ` : blocked ? 'Blocked by the DM. ' : ''}${mine ? 'You are available. ' : ''}${summary.available} of ${summary.total} players available.${readonly ? ' Selection unavailable.' : ''}`;
            return <button type="button" role="gridcell" key={day} ref={(node) => { if (node) nodes.current.set(day, node); else nodes.current.delete(day); }}
              className={`availability-day availability-day--${state} ${day.startsWith(month.slice(0, 7)) ? '' : 'availability-day--adjacent'} ${all ? 'availability-day--full' : ''}`}
              data-date={day} data-state={state} tabIndex={tabStop === day ? 0 : -1} aria-label={label}
              aria-selected={mine} aria-disabled={readonly} aria-current={day === data.today ? 'date' : undefined}
              onFocus={() => setFocused(day)} onKeyDown={(event) => keyboard(event, day)}
              onPointerDown={(event) => {
                suppressClick.current = false;
                if (!mode || event.pointerType !== 'mouse' || event.button !== 0 || readonly) return;
                event.preventDefault(); event.currentTarget.focus();
                const wanted = mode === 'blocks' ? !blocked : !mine;
                drag.current = { wanted, seen: new Set([day]) }; suppressClick.current = true; onPaint(day, wanted);
              }}
              onPointerEnter={() => {
                if (!drag.current || !mode || !canEdit(day) || drag.current.seen.has(day)) return;
                drag.current.seen.add(day); onPaint(day, drag.current.wanted);
              }}
              onClick={() => {
                if (suppressClick.current) { suppressClick.current = false; return; }
                if (!readonly) onChoose(day);
              }}>
              <span className="availability-day-top"><span className="availability-day-number">{Number(day.slice(-2))}</span>
                {session ? <CalendarClock size={14} /> : blocked ? <LockKeyhole size={13} /> : all ? <Check size={13} /> : null}</span>
              <span className="availability-day-event">{session ? <><span className="availability-session-name">{session.title}</span><span>{sessionTime(session, true)}</span></> : blocked ? <span>Blocked</span> : <span aria-hidden="true">&nbsp;</span>}</span>
              <span className="availability-day-count"><span>{summary.available}/{summary.total}<span className="availability-count-word"> available</span></span>
                {session && mine && <span className="availability-own-dot" title="You are available" />}</span>
            </button>;
          })}
        </div>
      ))}
    </div>
  );
}
