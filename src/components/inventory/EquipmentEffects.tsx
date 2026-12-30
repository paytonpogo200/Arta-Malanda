'use client';

import { Plus, Trash2 } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { SelectField, TextField } from '@/components/ui/Field';
import { EDITABLE_MODIFIER_FIELDS, modifierEntries, modifierLabel, modifierText, modifierToneClass } from '@/features/inventory/itemDetails';
import type { Character, ClassTemplate, EquipmentEffect, LoadoutModifiers } from '@/lib/types';

type EffectClass = Pick<ClassTemplate, 'key' | 'name'>;

export function EquipmentEffectsEditor({
  effects, classes, onChange, expanded = false
}: { effects: EquipmentEffect[]; classes: EffectClass[]; onChange: (effects: EquipmentEffect[]) => void; expanded?: boolean }) {
  function update(index: number, next: Partial<EquipmentEffect>) {
    onChange(effects.map((effect, at) => at === index ? { ...effect, ...next } : effect));
  }

  return <details open={expanded || undefined} className="border-t border-[var(--line)] pt-3">
    <summary className="cursor-pointer font-bold">Effects &amp; Modifiers {effects.length > 0 && <span className="text-sm text-[var(--muted)]">({effects.length})</span>}</summary>
    <div className="mt-3 grid gap-3">
      {effects.map((effect, index) => <fieldset key={index} className="grid min-w-0 grid-cols-2 gap-2 rounded-lg border border-[var(--line)] p-2 text-sm sm:grid-cols-[minmax(0,1.25fr)_minmax(0,.85fr)_minmax(0,.7fr)_minmax(0,1fr)_auto] sm:items-end">
        <legend className="sr-only">Effect {index + 1}</legend>
        <label>Statistic<SelectField aria-label="Statistic" value={effect.stat} onChange={event => update(index, { stat: event.target.value as EquipmentEffect['stat'], customLabel: event.target.value === 'other' ? '' : undefined })}>
          {EDITABLE_MODIFIER_FIELDS.map(field => <option key={field.key} value={field.key}>{field.label}</option>)}
          <option value="other">Other</option>
        </SelectField></label>
        {effect.stat === 'other' && <label className="col-span-full sm:row-start-2">Custom statistic
          <TextField required maxLength={60} placeholder="Crit Chance" value={effect.customLabel ?? ''}
            onChange={event => update(index, { customLabel: event.target.value })} />
          <span className="block text-xs text-[var(--muted)]">Display only</span>
        </label>}
        <label>Adjustment<SelectField aria-label="Adjustment" value={effect.mode} onChange={event => update(index, { mode: event.target.value === 'percent' ? 'percent' : 'flat' })}>
          <option value="flat">Flat</option><option value="percent">Percent</option>
        </SelectField></label>
        <label>Value<TextField type="number" aria-label="Value" min={-10000} max={10000} step="0.01" value={effect.value} onChange={event => update(index, { value: Number(event.target.value) })} /></label>
        <label>Class<SelectField aria-label="Class" value={effect.classKey ?? ''} onChange={event => update(index, { classKey: event.target.value || undefined })}>
          <option value="">Any class</option>
          {effect.classKey && !classes.some(entry => entry.key === effect.classKey) && <option value={effect.classKey}>{effect.classKey}</option>}
          {classes.map(entry => <option key={entry.key} value={entry.key}>{entry.name}</option>)}
        </SelectField></label>
        <Button type="button" variant="ghost" className="justify-self-start p-2" title="Remove effect" aria-label={`Remove effect ${index + 1}`} onClick={() => onChange(effects.filter((_, at) => at !== index))}><Trash2 size={16} /></Button>
      </fieldset>)}
      <Button type="button" className="inline-flex items-center gap-2 justify-self-start" disabled={effects.length >= 128} onClick={() => onChange([...effects, { stat: 'strength', mode: 'flat', value: 1 }])}><Plus size={16} /> Add modifier</Button>
    </div>
  </details>;
}

export function EquipmentEffectList({ flat, effects = [], classes = [], character, equipped = false }: {
  flat?: LoadoutModifiers;
  effects?: EquipmentEffect[];
  classes?: EffectClass[];
  character?: Pick<Character, 'classKey' | 'className'>;
  equipped?: boolean;
}) {
  const groups = new Map<string, { label: string; value: number; percent?: boolean }[]>();
  const legacy = modifierEntries(flat);
  if (legacy.length) groups.set('', legacy);
  for (const effect of effects) {
    const key = effect.classKey ?? '';
    const line = { label: effect.stat === 'other' ? effect.customLabel?.trim() || 'Other' : modifierLabel(effect.stat), value: effect.value, percent: effect.mode === 'percent' };
    const group = groups.get(key);
    if (group) group.push(line); else groups.set(key, [line]);
  }
  if (groups.size === 0) return null;
  return <div className="mt-2 grid gap-2 text-sm">
    {[...groups].sort(([a], [b]) => a.localeCompare(b)).map(([classKey, entries]) => {
      const label = classKey ? classes.find(entry => entry.key === classKey)?.name
        ?? (character?.classKey === classKey ? character.className : modifierLabel(classKey.replace(/-/g, '_'))) : 'Universal';
      const allowed = !classKey || character?.classKey === classKey;
      const status = !character ? null : !allowed ? `Inactive for ${character.className}` : equipped ? 'Active' : 'Not equipped';
      return <section key={classKey} className="grid gap-1 rounded-lg border border-[var(--line)] bg-black/15 px-3 py-2">
        <header className="flex flex-wrap items-baseline justify-between gap-x-2"><strong>{label}</strong>{status && <span className={allowed && equipped ? 'text-xs text-[var(--teal)]' : 'text-xs text-[var(--muted)]'}>{status}</span>}</header>
        <ul className="flex flex-wrap gap-x-4 gap-y-1">
          {entries.map((entry, index) => <li className={character && !allowed ? 'text-[var(--muted)]' : modifierToneClass(entry.value)} key={index}>
            {modifierText(entry.value)}{entry.percent ? '%' : ''} {entry.label}
          </li>)}
        </ul>
      </section>;
    })}
  </div>;
}
