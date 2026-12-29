'use client';

import { useState } from 'react';
import { Button } from '@/components/ui/Button';
import { TextField } from '@/components/ui/Field';
import { Modal } from '@/components/ui/Modal';
import { characterSheetStats } from '@/features/characters/stats';
import type { Character, Combatant } from '@/lib/types';

export const BATTLE_EFFECT_OPTIONS: Array<{ key: string; name: string; kind: 'buff' | 'debuff'; description: string }> = [
  { key: 'better-dice', name: 'Better Dice', kind: 'buff', description: 'Marks improved dice rolls.' },
  { key: 'bleeding', name: 'Bleeding', kind: 'debuff', description: 'Prevents every form of healing while active.' },
  { key: 'burning', name: 'Burning', kind: 'debuff', description: 'Deals 10 damage on Start Turn and prevents every form of healing.' },
  { key: 'counterattack', name: 'Counterattack', kind: 'buff', description: 'Marks the target as ready to counterattack.' },
  { key: 'invisible', name: 'Invisible', kind: 'buff', description: 'Marks the target as invisible.' },
  { key: 'ironskin', name: 'Ironskin', kind: 'buff', description: 'Marks the target with hardened defenses.' },
  { key: 'poison', name: 'Poison', kind: 'debuff', description: 'Adds a separate stack that deals 5 damage on Start Turn.' },
  { key: 'slowness', name: 'Slowness', kind: 'debuff', description: 'Marks reduced movement or speed.' },
  { key: 'stoke-the-flames', name: 'Stoke the Flames', kind: 'buff', description: 'Each copy added here lasts for the chosen number of turns.' },
  { key: 'strength', name: 'Strength', kind: 'buff', description: 'Marks increased physical strength.' },
  { key: 'stunned', name: 'Stunned', kind: 'debuff', description: 'Marks the target as stunned.' },
  { key: 'swiftness', name: 'Swiftness', kind: 'buff', description: 'Marks increased movement or speed.' },
  { key: 'weakness', name: 'Weakness', kind: 'debuff', description: 'Marks reduced physical power.' }
];

type EffectDraft = { key: string; count: string; duration: string };
type EffectRequest = { key: string; count: number; duration: number };

export type ResourceEdit = { mode: 'reset' } | {
  mode: 'set' | 'adjust'; characterIds: string[]; health: number | null; mana: number | null; effects: EffectRequest[];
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
  const [effects, setEffects] = useState<EffectDraft[]>([]);
  function changeEffect(key: string, field: 'count' | 'duration', value: string) {
    setEffects(current => current.map(effect => effect.key === key ? { ...effect, [field]: value } : effect));
  }
  const requests = effects.map(({ key, count, duration }) => ({ key, count: Number(count), duration: Number(duration) }));
  const validEffects = requests.every(effect => [effect.count, effect.duration].every(n => Number.isInteger(n) && n >= 1 && n <= 99));
  const targets = participants.filter(entry => selected.includes(entry.characterId));
  const value = (text: string) => text.trim() ? Number(text) : null;
  const hp = value(health), mp = value(mana);
  const valid = (n: number | null) => n === null || (Number.isInteger(n) && n >= 0 && n <= 1_000_000);
  const canApply = validEffects && targets.length > 0 && (hp !== null || mp !== null || effects.length > 0) && valid(hp) && valid(mp);
  const signed = (n: number | null) => n !== null && mode === 'decrease' ? -n : n;
  const preview = (current: number, change: number | null, maximum: number) =>
    change === null || !valid(change) ? current : Math.min(maximum, Math.max(0, mode === 'set' ? change : current + (signed(change) ?? 0)));

  return <Modal title={reset ? 'Reset Health & Mana' : 'Mass Adjustments'} onClose={onClose} footer={
    <div className="flex flex-wrap justify-end gap-2">
      <Button variant="secondary" disabled={busy} onClick={!reset && step === 2 ? () => setStep(1) : onClose}>{!reset && step === 2 ? 'Back' : 'Cancel'}</Button>
      {reset ? <Button variant="primary" disabled={busy || !participants.length} onClick={() => onApply({ mode: 'reset' })}>Reset everyone</Button>
        : step === 1 ? <Button variant="primary" disabled={!targets.length} onClick={() => setStep(2)}>Next</Button>
          : <Button variant="primary" disabled={busy || !canApply} onClick={() => onApply({ mode: mode === 'set' ? 'set' : 'adjust', characterIds: targets.map(entry => entry.characterId), health: signed(hp), mana: signed(mp), effects: requests })}>Apply to {targets.length}</Button>}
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
        <fieldset disabled={busy} className="grid gap-2 border-t border-[var(--line)] pt-2">
          <legend className="font-bold">Battle effects · {effects.length} selected</legend>
          <p className="text-xs text-[var(--muted)]">Choose copies and turns per character (1–99 each). Copies count down together. Leave health and mana blank for effects only.</p>
          <div className="grid gap-3 sm:grid-cols-2">
            {(['buff', 'debuff'] as const).map(kind => (
              <div key={kind} className="grid content-start gap-1">
                <h4 className={kind === 'buff' ? 'font-bold text-[#9fdcff]' : 'font-bold text-[#ffafa7]'}>{kind === 'buff' ? 'Buffs' : 'Debuffs'}</h4>
                {BATTLE_EFFECT_OPTIONS.filter(option => option.kind === kind).map(option => {
                  const draft = effects.find(effect => effect.key === option.key);
                  return (
                    <div key={option.key} className={`rounded-lg border p-2 text-sm ${draft ? 'border-[var(--brass)] bg-black/20' : 'border-[var(--line)]'}`}>
                      <label title={option.description} className="flex cursor-pointer items-center gap-2 font-bold">
                        <input type="checkbox" checked={!!draft} onChange={event => {
                          const checked = event.target.checked;
                          setEffects(current => checked
                            ? [...current, { key: option.key, count: '1', duration: '1' }]
                            : current.filter(effect => effect.key !== option.key));
                        }} />
                        {option.name}
                      </label>
                      {draft && <div className="mt-2 grid grid-cols-2 gap-2">
                        {(['count', 'duration'] as const).map(field => (
                          <label key={field} className="grid min-w-0 gap-1 text-xs font-bold">
                            {field === 'count' ? 'Copies' : 'Turns per copy'}
                            <TextField type="number" min={1} max={99} step={1} required
                              aria-label={option.name + (field === 'count' ? ' copies' : ' turns per copy')}
                              value={draft[field]} onChange={event => changeEffect(option.key, field, event.target.value)} />
                          </label>
                        ))}
                      </div>}
                    </div>
                  );
                })}
              </div>
            ))}
          </div>
          {!validEffects && <p role="alert" className="text-sm text-[var(--red)]">Enter whole numbers from 1 to 99 for every checked effect.</p>}
        </fieldset>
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
