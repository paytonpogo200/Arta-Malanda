'use client';

import { useState } from 'react';
import { Button } from '@/components/ui/Button';
import { TextField } from '@/components/ui/Field';
import { Modal } from '@/components/ui/Modal';
import { characterSheetStats } from '@/features/characters/stats';
import type { Character, Combatant } from '@/lib/types';

export type ResourceEdit = { mode: 'reset' } | {
  mode: 'set' | 'adjust'; characterIds: string[]; health: number | null; mana: number | null;
};
type Participant = Combatant & { character: Character | undefined };

export function BattleAdjustments({ participants, reset, busy, error, onClose, onApply }: {
  participants: Participant[]; reset: boolean; busy: boolean; error: string;
  onClose: () => void; onApply: (edit: ResourceEdit) => void;
}) {
  const [selected, setSelected] = useState<string[]>([]);
  const [step, setStep] = useState(1);
  const [mode, setMode] = useState<'increase' | 'decrease' | 'set'>('increase');
  const [health, setHealth] = useState('');
  const [mana, setMana] = useState('');
  const targets = participants.filter(entry => selected.includes(entry.characterId));
  const value = (text: string) => text.trim() ? Number(text) : null;
  const hp = value(health), mp = value(mana);
  const valid = (n: number | null) => n === null || (Number.isInteger(n) && n >= 0 && n <= 1_000_000);
  const canApply = targets.length > 0 && (hp !== null || mp !== null) && valid(hp) && valid(mp);
  const signed = (n: number | null) => n !== null && mode === 'decrease' ? -n : n;
  const preview = (current: number, change: number | null, maximum: number) =>
    change === null || !valid(change) ? current : Math.min(maximum, Math.max(0, mode === 'set' ? change : current + (signed(change) ?? 0)));

  return <Modal title={reset ? 'Reset Health & Mana' : 'Mass Adjustments'} onClose={onClose} footer={
    <div className="flex flex-wrap justify-end gap-2">
      <Button variant="secondary" disabled={busy} onClick={!reset && step === 2 ? () => setStep(1) : onClose}>{!reset && step === 2 ? 'Back' : 'Cancel'}</Button>
      {reset ? <Button variant="primary" disabled={busy || !participants.length} onClick={() => onApply({ mode: 'reset' })}>Reset everyone</Button>
        : step === 1 ? <Button variant="primary" disabled={!targets.length} onClick={() => setStep(2)}>Next</Button>
          : <Button variant="primary" disabled={busy || !canApply} onClick={() => onApply({ mode: mode === 'set' ? 'set' : 'adjust', characterIds: targets.map(entry => entry.characterId), health: signed(hp), mana: signed(mp) })}>Apply to {targets.length}</Button>}
    </div>
  }>
    {reset ? <p className="text-sm leading-relaxed">Restore all {participants.length} participants, including enemies and downed characters, to full HP and mana. Effects, positions, and initiative stay unchanged.</p>
      : step === 1 ? <div className="grid gap-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="text-sm font-bold">{targets.length} of {participants.length} selected</p>
          <div className="flex gap-2">
            <Button variant="secondary" onClick={() => setSelected(participants.map(entry => entry.characterId))}>Select all</Button>
            <Button variant="secondary" onClick={() => setSelected([])}>Deselect all</Button>
          </div>
        </div>
        {participants.map(entry => <label key={entry.characterId} className="flex items-center gap-3 rounded-md border border-[var(--line)] p-3">
          <input type="checkbox" checked={selected.includes(entry.characterId)} onChange={event => {
            const checked = event.target.checked;
            setSelected(current => checked ? [...current, entry.characterId] : current.filter(id => id !== entry.characterId));
          }} />
          <span className="min-w-0 flex-1 break-words font-bold">{entry.character?.name ?? 'Combatant'}</span>
          <span className="shrink-0 text-xs text-[var(--muted)]">{entry.currentHp} HP · {entry.currentMana} Mana</span>
        </label>)}
      </div> : <div className="grid gap-3">
        <div className="flex flex-wrap gap-2">
          {(['increase','decrease','set'] as const).map(value => <Button key={value} variant={mode === value ? 'primary' : 'secondary'}
            aria-pressed={mode === value} disabled={busy} onClick={() => setMode(value)}>{value === 'increase' ? 'Increase' : value === 'decrease' ? 'Decrease' : 'Set To'}</Button>)}
        </div>
        <div className="grid grid-cols-2 gap-2">
          <label className="grid gap-1 text-sm font-bold">Health<TextField type="number" min={0} step={1} placeholder="No change" value={health} disabled={busy} onChange={event => setHealth(event.target.value)} /></label>
          <label className="grid gap-1 text-sm font-bold">Mana<TextField type="number" min={0} step={1} placeholder="No change" value={mana} disabled={busy} onChange={event => setMana(event.target.value)} /></label>
        </div>
        <div className="grid gap-1 border-t border-[var(--line)] pt-2">
          {targets.map(entry => {
            if (!entry.character) return null;
            const stats = characterSheetStats(entry.character);
            const nextHp = preview(entry.currentHp, hp, stats.maxHp);
            const blocked = nextHp > entry.currentHp && entry.statuses.some(effect => (effect.key === 'burning' || effect.key === 'bleeding') && (effect.duration ?? 0) > 0);
            return <div key={entry.characterId} className="flex flex-wrap justify-between gap-x-3 gap-y-1 text-sm">
              <span className="font-bold">{entry.character.name}</span>
              <span className="text-[var(--muted)]">{entry.currentHp} → {blocked ? entry.currentHp : nextHp} HP · {entry.currentMana} → {preview(entry.currentMana, mp, stats.maxMana)} Mana{blocked ? ' · Healing blocked' : ''}</span>
            </div>;
          })}
        </div>
      </div>}
    {error && <p role="alert" className="mt-3 text-sm text-[var(--red)]">{error}</p>}
  </Modal>;
}
