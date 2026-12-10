'use client';

import { useCallback, useEffect, useMemo, useState, type ComponentType, type ReactNode } from 'react';
import { BookOpen, CalendarDays, Compass, Landmark, LogOut, Map, PawPrint, ScrollText, Settings2, Shield, Swords } from 'lucide-react';
import { DailyRewardsHub } from '@/components/app-shell/DailyRewardsHub';
import { DmInventoriesHub } from '@/components/app-shell/DmInventoriesHub';
import { NotificationHub } from '@/components/app-shell/NotificationHub';
import { PlotHub } from '@/components/app-shell/PlotHub';
import type { DashboardStatePayload } from '@/features/dashboard/state';
import { normalizeDashboardState } from '@/features/dashboard/state';
import { useLiveRefresh } from '@/hooks/useLiveRefresh';
import type { Profile } from '@/lib/types';

export type DashboardTabId = 'battle' | 'characters' | 'cities' | 'bestiary' | 'world-map' | 'exploration' | 'availability' | 'scroll' | 'assets';

type DashboardTab = {
  id: DashboardTabId;
  label: string;
  icon: ComponentType<{ size?: number; className?: string }>;
  dmOnly?: boolean;
};

type DashboardShellProps = {
  profile: Profile;
  activeTab: DashboardTabId;
  onTabChange: (tab: DashboardTabId) => void;
  onSessionOpen: (id: string) => void;
  children: ReactNode;
};

const PLAYER_TABS: DashboardTab[] = [
  { id: 'battle', label: 'Battlefield', icon: Swords },
  { id: 'characters', label: 'Characters', icon: BookOpen },
  { id: 'cities', label: 'Discovered Cities', icon: Landmark },
  { id: 'bestiary', label: 'Bestiary', icon: PawPrint },
  { id: 'world-map', label: 'World Map', icon: Map },
  { id: 'availability', label: 'Availability', icon: CalendarDays },
  { id: 'scroll', label: 'Personal Scroll', icon: ScrollText }
];

const DM_TABS: DashboardTab[] = [
  { id: 'battle', label: 'Battlefield', icon: Swords },
  { id: 'characters', label: 'Characters', icon: BookOpen },
  { id: 'cities', label: 'Discovered Cities', icon: Landmark },
  { id: 'bestiary', label: 'Bestiary', icon: PawPrint },
  { id: 'world-map', label: 'World Map', icon: Map },
  { id: 'availability', label: 'Availability', icon: CalendarDays },
  { id: 'exploration', label: 'Exploration', icon: Compass, dmOnly: true },
  { id: 'scroll', label: 'Personal Scroll', icon: ScrollText },
  { id: 'assets', label: 'Update Assets', icon: Settings2, dmOnly: true }
];

function useDashboardState() {
  const [state, setState] = useState<DashboardStatePayload>({
    activeBattle: false,
    activeBattleId: null,
    notifications: [],
    dailyRewards: {
      available: false,
      today: ''
    }
  });

  const refresh = useCallback(async () => {
    try {
      const response = await fetch('/api/dashboard/state', { cache: 'no-store' });
      if (!response.ok) return;
      const payload = normalizeDashboardState(await response.json().catch(() => ({})));
      setState((current) => {
        if (
          current.activeBattle === payload.activeBattle &&
          current.activeBattleId === payload.activeBattleId &&
          JSON.stringify(current.notifications) === JSON.stringify(payload.notifications) &&
          current.dailyRewards.available === payload.dailyRewards.available &&
          current.dailyRewards.today === payload.dailyRewards.today
        ) {
          return current;
        }
        return payload;
      });
    } catch {
      // The shell should not crash if the background refresh blips.
    }
  }, []);

  useEffect(() => {
    void refresh();

    const interval = window.setInterval(refresh, 15000);
    const onVisibilityChange = () => {
      if (document.visibilityState === 'visible') void refresh();
    };

    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      window.clearInterval(interval);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, [refresh]);

  useLiveRefresh(['dashboard', 'battle', 'notifications', 'trades'], refresh);

  return { state, refresh };
}

export function DashboardShell({ profile, activeTab, onTabChange, onSessionOpen, children }: DashboardShellProps) {
  const isDm = profile.role === 'dm';
  const tabs = isDm ? DM_TABS : PLAYER_TABS;
  const { state, refresh } = useDashboardState();

  const contentPadding = isDm ? 'pb-28 sm:pb-32' : 'pb-32';

  const headerLabel = useMemo(() => {
    if (state.activeBattle && !isDm) return 'Active Encounter';
    return isDm ? 'Dungeon Master' : 'Party Member';
  }, [isDm, state.activeBattle]);

  async function logout() {
    await fetch('/api/auth/logout', { method: 'POST' }).catch(() => undefined);
    window.location.href = '/login';
  }

  return (
    <main className="app-shell min-h-screen text-[var(--paper)]">
      <header className="campaign-header sticky top-0 z-40 border-b px-4 py-3">
        <div className="mx-auto flex max-w-6xl items-center justify-between gap-3">
          <div className="min-w-0">
            <div className="flex items-center gap-2">
              <span className="eyebrow">{headerLabel}</span>
              {isDm && <Shield size={13} className="text-[var(--brass)]" />}
            </div>
            <h1 className="truncate text-lg font-black tracking-tight">{profile.displayName}</h1>
          </div>

          <div className="flex gap-2">
            {isDm && <DmInventoriesHub />}
            <DailyRewardsHub profile={profile} available={state.dailyRewards.available} onRefresh={refresh} />
            <NotificationHub profile={profile} notices={state.notifications} onRefresh={refresh} onSessionOpen={onSessionOpen} />
            <button
              type="button"
              onClick={logout}
              className="rounded-xl border border-[var(--line)] bg-black/20 p-3 text-[var(--muted)] transition active:scale-95"
              aria-label="Log out"
            >
              <LogOut size={18} />
            </button>
          </div>
        </div>
      </header>

      <section className={`mx-auto max-w-6xl px-4 py-4 ${contentPadding}`}>
        {children}
        <PlotHub isDm={isDm} />
      </section>

      <nav className="campaign-nav fixed bottom-0 left-0 right-0 z-50 border-t px-2 pb-[max(0.5rem,env(safe-area-inset-bottom))] pt-2 sm:px-4 sm:pb-[max(0.75rem,env(safe-area-inset-bottom))] sm:pt-3">
        <div className={`thin-scrollbar mx-auto flex max-w-6xl gap-1 overflow-x-auto md:grid ${isDm ? 'md:grid-cols-9' : 'md:grid-cols-7'}`}>
          {tabs.map(({ id, label, icon: Icon }) => (
            <button
              key={id}
              type="button"
              onClick={() => onTabChange(id)}
              className={`flex min-w-[4.75rem] flex-col items-center justify-center gap-1 rounded-xl px-1 py-1.5 text-[10px] font-black leading-tight transition active:scale-95 md:min-w-0 md:px-2 md:py-3 md:text-xs lg:flex-row lg:text-sm ${
                activeTab === id ? 'bg-[var(--paper)] text-[#141915]' : 'text-[var(--muted)]'
              }`}
            >
              <Icon size={17} className="shrink-0" /> <span className="break-words">{label}</span>
            </button>
          ))}
        </div>
      </nav>
    </main>
  );
}
