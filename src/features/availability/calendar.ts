import type { OverrideStatus, SchedulePayload, ScheduledSession } from './data';

export const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const DAY = 86_400_000;
export function isCalendarDate(day: string) {
  return /^\d{4}-\d{2}-\d{2}$/.test(day) && Number.isFinite(Date.parse(`${day}T12:00:00Z`))
    && new Date(`${day}T12:00:00Z`).toISOString().slice(0, 10) === day;
}
export function addDays(day: string, amount: number) {
  return new Date(Date.parse(`${day}T12:00:00Z`) + amount * DAY).toISOString().slice(0, 10);
}
export function moveMonth(month: string, amount: number) {
  const date = new Date(`${month.slice(0, 7)}-01T12:00:00Z`);
  date.setUTCMonth(date.getUTCMonth() + amount);
  return date.toISOString().slice(0, 10);
}
export function calendarDays(month: string) {
  const first = `${month.slice(0, 7)}-01`;
  const start = addDays(first, -new Date(`${first}T12:00:00Z`).getUTCDay());
  return Array.from({ length: 42 }, (_, index) => addDays(start, index));
}
export function dateLabel(day: string, options: Intl.DateTimeFormatOptions = { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' }) {
  return new Intl.DateTimeFormat('en-US', { ...options, timeZone: 'UTC' }).format(new Date(`${day}T12:00:00Z`));
}
const formatters = new Map<string, Intl.DateTimeFormat>();
export function zonedParts(instant: string | number, timeZone: string) {
  let formatter = formatters.get(timeZone);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' });
    formatters.set(timeZone, formatter);
  }
  const parts = Object.fromEntries(formatter.formatToParts(new Date(instant)).map(({ type, value }) => [type, value]));
  return { date: `${parts.year}-${parts.month}-${parts.day}`, time: `${parts.hour}:${parts.minute}`,
    wallTime: Date.UTC(Number(parts.year), Number(parts.month) - 1, Number(parts.day), Number(parts.hour), Number(parts.minute), Number(parts.second)) };
}
export function sessionTime(session: ScheduledSession, compact = false) {
  return new Intl.DateTimeFormat('en-US', { timeZone: session.timeZone, hour: 'numeric', minute: '2-digit', ...(compact ? {} : { timeZoneName: 'short' as const }) }).format(new Date(session.startsAt));
}
// Intl supplies real zone offsets; this enumerates valid instants, not hand-written DST rules.
export function localTimeCandidates(day: string, time: string, timeZone: string) {
  if (!isCalendarDate(day) || !/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) return [];
  const target = Date.parse(`${day}T${time}:00Z`);
  const offsets = new Set<number>();
  for (let hour = -36; hour <= 36; hour += 6) {
    const probe = target + hour * 3_600_000;
    offsets.add(zonedParts(probe, timeZone).wallTime - probe);
  }
  return [...offsets].map((offset) => target - offset).filter((candidate) => {
    const parts = zonedParts(candidate, timeZone);
    return parts.date === day && parts.time === time;
  }).sort((a, b) => a - b);
}
export function availabilityFor(data: SchedulePayload, userId: string, day: string) {
  const override = data.overrides.find((entry) => entry.userId === userId && entry.date === day);
  if (override) return { status: override.status, source: 'Date override' } as const;
  const rule = data.rules.filter((entry) => entry.userId === userId && entry.effectiveFrom <= day)
    .sort((a, b) => b.effectiveFrom.localeCompare(a.effectiveFrom))[0];
  if (!rule) return { status: 'unknown', source: 'Not responded' } as const;
  return { status: rule.weekdays.includes(new Date(`${day}T12:00:00Z`).getUTCDay()) ? 'available' : 'unavailable', source: 'Weekly rule' } as const;
}
export function toggleOverride(data: SchedulePayload, userId: string, day: string, wanted?: boolean): OverrideStatus {
  const next = wanted ?? availabilityFor(data, userId, day).status !== 'available';
  const baseline = availabilityFor({ ...data, overrides: [] }, userId, day).status;
  if ((baseline === 'available') === next || !next && baseline === 'unknown') return 'inherit';
  return next ? 'available' : 'unavailable';
}
export function daySummary(data: SchedulePayload, day: string) {
  const people = data.members.map((member) => ({ ...member, ...availabilityFor(data, member.id, day) }));
  return { people, available: people.filter((p) => p.status === 'available').length,
    unavailable: people.filter((p) => p.status === 'unavailable').length, unknown: people.filter((p) => p.status === 'unknown').length, total: people.length };
}
export function sessionOnDate(session: ScheduledSession, day: string, zone: string) {
  if (session.status !== 'scheduled') return false;
  const startDay = zonedParts(session.startsAt, zone).date;
  const endDay = session.endsAt ? zonedParts(Date.parse(session.endsAt) - 1, zone).date : startDay;
  return day >= startDay && day <= endDay;
}
export function bestDates(data: SchedulePayload, length = 30) {
  if (!data.members.length) return [];
  return Array.from({ length }, (_, index) => addDays(data.today, index)).filter((day) =>
    !data.blocks.some((block) => block.date === day) && !data.sessions.some((session) => sessionOnDate(session, day, data.timeZone)))
    .map((date) => ({ date, ...daySummary(data, date) })).sort((a, b) => b.available - a.available || a.date.localeCompare(b.date));
}
export function rsvpSummary(session: ScheduledSession, members: { id: string }[]) {
  const answers = session.rsvps.filter((answer) => members.some((member) => member.id === answer.userId));
  return { attending: answers.filter((a) => a.response === 'attending').length, maybe: answers.filter((a) => a.response === 'maybe').length,
    declined: answers.filter((a) => a.response === 'declined').length, unknown: members.length - answers.length };
}
