'use client';

import { useRef, useState } from 'react';
import { FlaskConical } from 'lucide-react';
import { EquipmentEffectList } from '@/components/inventory/EquipmentEffects';
import { Button } from '@/components/ui/Button';
import { SelectField } from '@/components/ui/Field';
import { eligibleDesignSlots, itemDesignPayload, type ItemDesign } from '@/features/catalog/itemDesign';
import { EQUIPMENT_STATS } from '@/features/inventory/equipmentEffects';
import { modifierLabel, modifierText, modifierToneClass } from '@/features/inventory/itemDetails';
import type { Character, ClassTemplate, EffectiveStats, LoadoutSlot } from '@/lib/types';

type Outcome = {
  current: EffectiveStats; projected?: EffectiveStats; conflict?: string; replaced?: string;
  hp?: number; mana?: number; projectedHp?: number; projectedMana?: number;
};

export function ItemCharacterTest({ draft, characters, classes, instanceId }: {
  draft: ItemDesign; characters: Character[]; classes: ClassTemplate[]; instanceId?: string;
}) {
  const slots = eligibleDesignSlots(draft);
  const [slot,setSlot] = useState<LoadoutSlot | ''>(slots[0] ?? '');
  const [characterId,setCharacterId] = useState('');
  const [outcome,setOutcome] = useState<Outcome | null>(null);
  const [error,setError] = useState('');
  const [busy,setBusy] = useState(false);
  const [all,setAll] = useState(false);
  const request = useRef(0);
  const subject = characters.find(entry => entry.id===characterId);
  if (!slots.length) return null;

  async function simulate() {
    const version = ++request.current;
    setBusy(true); setError(''); setOutcome(null);
    try {
      const response = await fetch('/api/assets/items/preview', {
        method:'POST', headers:{'Content-Type':'application/json'},
        body:JSON.stringify({characterId,slot,instanceId,draft:itemDesignPayload(draft)})
      });
      const value = await response.json();
      if (!response.ok) throw new Error(value.error ?? 'The item could not be tested.');
      if (version===request.current) setOutcome(value);
    } catch (cause) {
      if (version===request.current) setError(cause instanceof Error ? cause.message : 'The item could not be tested.');
    } finally { if (version===request.current) setBusy(false); }
  }

  function clearResult() {
    request.current += 1; setOutcome(null); setError(''); setBusy(false);
  }
  const rows = outcome?.projected ? EQUIPMENT_STATS.filter(stat => all || outcome.current[stat]!==outcome.projected?.[stat]) : [];
  return <details className="rounded-lg border border-[var(--line)] bg-black/15 p-3">
    <summary className="cursor-pointer font-bold">Test on Character</summary>
    <div className="mt-3 grid gap-3">
      <div className="grid gap-2 sm:grid-cols-2">
        <label>Character<SelectField aria-label="Test character" value={characterId} onChange={event => { clearResult(); setCharacterId(event.target.value); }}>
          <option value="">Choose character</option>{characters.map(entry => <option key={entry.id} value={entry.id}>{entry.name} ({entry.className})</option>)}
        </SelectField></label>
        <label>Equipment slot<SelectField aria-label="Test equipment slot" value={slot} onChange={event => { clearResult(); setSlot(event.target.value as LoadoutSlot); }}>
          {slots.map(entry => <option key={entry} value={entry}>{entry.startsWith('accessory-') ? `Accessory ${entry.slice(-1)}` : modifierLabel(entry)}</option>)}
        </SelectField></label>
      </div>
      <Button type="button" disabled={!subject || !slot || busy} className="inline-flex items-center gap-2 justify-self-start" onClick={() => void simulate()}>
        <FlaskConical size={16} /> {busy ? 'Testing...' : 'Test loadout'}
      </Button>
      {error && <p role="alert" className="text-sm text-[var(--red)]">{error}</p>}
      {outcome?.conflict && <p role="status" className="text-sm text-[var(--brass)]">{outcome.conflict}</p>}
      {outcome?.projected && <div aria-live="polite" className="grid gap-2">
        <p className="text-sm">{outcome.replaced ? `Would replace ${outcome.replaced}` : 'Slot is empty'}</p>
        {rows.length ? <table aria-label="Projected statistics" className="w-full text-sm">
          <thead><tr className="text-right text-[var(--muted)]"><th scope="col" className="py-1 text-left">Stat</th><th scope="col">Now</th><th scope="col">With item</th><th scope="col">Change</th></tr></thead>
          <tbody>{rows.map(stat => {
            const before=outcome.current[stat], after=outcome.projected![stat];
            return <tr key={stat} className="border-t border-[var(--line)] text-right"><th scope="row" className="py-1 text-left font-normal">{modifierLabel(stat)}</th><td>{before}</td><td>{after}</td><td className={modifierToneClass(after-before)}>{modifierText(after-before)}</td></tr>;
          })}</tbody>
        </table> : <p className="text-sm text-[var(--muted)]">No stat changes.</p>}
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={all} onChange={event => setAll(event.target.checked)} /> Show unchanged stats</label>
        <dl className="grid grid-cols-2 gap-2 text-sm">
          <div><dt className="font-bold">Current HP</dt><dd>{outcome.hp} → {outcome.projectedHp}</dd></div>
          <div><dt className="font-bold">Current Mana</dt><dd>{outcome.mana} → {outcome.projectedMana}</dd></div>
        </dl>
        <EquipmentEffectList flat={draft.defaultModifiers} effects={draft.effects} classes={classes} character={subject} equipped />
      </div>}
    </div>
  </details>;
}
