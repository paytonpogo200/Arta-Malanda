export type AvailabilityStatus = 'available' | 'unavailable' | 'unknown';
export type OverrideStatus = Exclude<AvailabilityStatus, 'unknown'> | 'inherit';
export type RsvpResponse = 'attending' | 'maybe' | 'declined';
export type ScheduleMember = { id: string; name: string };
export type WeeklyRule = { userId: string; effectiveFrom: string; weekdays: number[] };
export type DateOverride = { userId: string; date: string; status: Exclude<AvailabilityStatus, 'unknown'> };
export type BlockedDate = { date: string; reason: string };
export type ScheduledSession = {
  id: string; title: string; date: string; startsAt: string; endsAt: string | null; timeZone: string;
  description: string; location: string; status: 'scheduled' | 'cancelled'; version: number;
  rsvps: { userId: string; response: RsvpResponse }[];
};
export type SchedulePayload = {
  viewerId: string; today: string; timeZone: string; members: ScheduleMember[]; eligiblePlayers: ScheduleMember[];
  rules: WeeklyRule[]; overrides: DateOverride[]; blocks: BlockedDate[]; sessions: ScheduledSession[];
  upcoming: ScheduledSession[]; history: ScheduledSession[]; requestedSession: ScheduledSession | null;
};
export type CalendarChange = { date: string; status?: OverrideStatus; blocked?: boolean; reason?: string };
export type CalendarAction = 'availability' | 'blocks';

export function applyCalendarChanges(data: SchedulePayload, action: CalendarAction, changes: CalendarChange[]): SchedulePayload {
  const dates = new Set(changes.map((change) => change.date));
  if (action === 'blocks') return { ...data, blocks: [
    ...data.blocks.filter((block) => !dates.has(block.date)),
    ...changes.filter((change) => change.blocked).map((change) => ({ date: change.date, reason: change.reason ?? '' }))
  ] };
  return { ...data, overrides: [
    ...data.overrides.filter((override) => override.userId !== data.viewerId || !dates.has(override.date)),
    ...changes.filter((change) => change.status && change.status !== 'inherit').map((change) => ({
      userId: data.viewerId, date: change.date, status: change.status as DateOverride['status']
    }))
  ] };
}

export async function scheduleRequest<T>(url: string, body?: Record<string, unknown>, keepalive = false): Promise<T> {
  const response = await fetch(url, body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), keepalive } : { cache: 'no-store' });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw Object.assign(new Error(payload.error ?? 'The campaign schedule could not be saved.'), { status: response.status, code: payload.code });
  return payload as T;
}
