'use client';

import { Plus, Trash2 } from 'lucide-react';
import { EquipmentEffectsEditor } from '@/components/inventory/EquipmentEffects';
import { Button } from '@/components/ui/Button';
import { SelectField, TextAreaField, TextField } from '@/components/ui/Field';
import { enhancementType, enchantmentType, type ItemDesign } from '@/features/catalog/itemDesign';
import { supportsEquipmentEffects } from '@/features/inventory/equipmentEffects';
import { EDITABLE_MODIFIER_FIELDS } from '@/features/inventory/itemDetails';
import { hasLegendaryWeaponEligibility } from '@/lib/utils/rarity';
import { ATTRIBUTE_KEYS, ATTRIBUTE_LABELS, type AttributeKey, type ClassTemplate, type InventoryItem, type ItemAbility, type Spell } from '@/lib/types';

export function ItemDesignEffects({ draft, onChange, classes, spells, instance }: {
  draft: ItemDesign; onChange: (patch: Partial<ItemDesign>) => void;
  classes: ClassTemplate[]; spells: Spell[]; instance?: InventoryItem;
}) {
  const abilities = draft.abilities ?? [];
  const defaults = draft.grantDefaults ?? {};
  const enhancements = defaults.enhancements ?? [];
  const permanent = draft.persistence==='permanent';
  const mythril = draft.material.trim().toLowerCase()==='mythril';
  const mayEnhance = enhancementType(draft.type) && (permanent ? draft.canBeEnhanced : mythril);
  const mayEnchant = enchantmentType(draft.type) && (permanent ? draft.canBeEnchanted : mythril);
  const eligibleLegendary = hasLegendaryWeaponEligibility(draft.type,draft.rarity);
  function updateAbility(index: number, patch: Partial<ItemAbility>) {
    onChange({ abilities:abilities.map((ability,at) => at===index ? { ...ability,...patch } : ability) });
  }
  return <div className="grid gap-4">
    {(supportsEquipmentEffects(draft.type,draft.isAccessory) || Boolean(draft.effects?.length)) && <EquipmentEffectsEditor expanded effects={draft.effects ?? []} classes={classes} onChange={effects => onChange({effects})} />}
    {eligibleLegendary && <label className="flex items-center gap-2 rounded-lg border border-[var(--line)] p-3">
      <input type="checkbox" checked={Boolean(draft.legendaryWeapon)} onChange={event => onChange({legendaryWeapon:event.target.checked})} />
      Legendary Weapon controls
    </label>}
    {((eligibleLegendary && draft.legendaryWeapon) || Object.keys(draft.defaultModifiers).length>0) && <details className="border-t border-[var(--line)] pt-3">
      <summary className="cursor-pointer font-bold">Flat stat bonuses</summary>
      <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-3">
        {EDITABLE_MODIFIER_FIELDS.map(field => <label className="min-w-0 text-sm" key={field.key}>{field.label}
          <TextField type="number" step="1" min="-10000" max="10000" value={draft.defaultModifiers[field.key] ?? ''} onChange={event => {
            const next = {...draft.defaultModifiers};
            if (event.target.value==='') delete next[field.key]; else next[field.key]=Number(event.target.value);
            onChange({ defaultModifiers:next });
          }} />
        </label>)}
      </div>
    </details>}
    {!instance && (mayEnhance || mayEnchant || enhancements.length>0 || Boolean(defaults.spellId)) && <details className="border-t border-[var(--line)] pt-3">
      <summary className="cursor-pointer font-bold">{permanent ? 'Forge defaults for new copies' : 'Starting forge effects'}</summary>
      <div className="mt-3 grid gap-2">
        {(!mayEnhance && enhancements.length>0 || !mayEnchant && defaults.spellId) && <p role="status" className="text-sm text-[var(--brass)]">Restore eligibility or remove the starting forge effects.</p>}
        {(mayEnchant || defaults.spellId) && <label>Enchantment<SelectField aria-label="Enchantment" disabled={enhancements.length>0} value={defaults.spellId ?? ''} onChange={event => onChange({grantDefaults:{...defaults,spellId:event.target.value || undefined}})}>
          <option value="">None</option>
          {spells.filter(spell => mayEnchant || defaults.spellId===spell.id).map(spell => <option key={spell.id} value={spell.id}>{spell.name}</option>)}
        </SelectField></label>}
        {enhancements.map((key,index) => <div className="flex items-end gap-2" key={index}>
          <label className="min-w-0 flex-1">Enhancement {index+1}<SelectField aria-label={`Enhancement ${index+1}`} value={key}
            onChange={event => onChange({grantDefaults:{...defaults,enhancements:enhancements.map((value,at) => at===index ? event.target.value as AttributeKey : value)}})}>
            {ATTRIBUTE_KEYS.map(attribute => <option key={attribute} value={attribute}>+1 {ATTRIBUTE_LABELS[attribute]}</option>)}
          </SelectField></label>
          <Button type="button" variant="ghost" title="Remove enhancement" aria-label={`Remove enhancement ${index+1}`} onClick={() => onChange({grantDefaults:{...defaults,enhancements:enhancements.filter((_,at) => at!==index)}})}><Trash2 size={16} /></Button>
        </div>)}
        {mayEnhance && <Button type="button" disabled={enhancements.length>=3 || Boolean(defaults.spellId)}
          className="inline-flex items-center gap-2 justify-self-start" onClick={() => onChange({grantDefaults:{...defaults,enhancements:[...enhancements,'strength']}})}>
          <Plus size={16} /> Add enhancement
        </Button>}
      </div>
    </details>}
    <section className="grid gap-3 border-t border-[var(--line)] pt-3">
      <div className="flex flex-wrap items-baseline justify-between gap-2"><h4 className="font-bold">Abilities</h4><span className="text-xs text-[var(--muted)]">Descriptive</span></div>
      {abilities.map((ability,index) => <fieldset key={index} className="grid min-w-0 gap-2 rounded-lg border border-[var(--line)] p-3 text-sm">
        <legend className="sr-only">Ability {index+1}</legend>
        <div className="flex items-end gap-2">
          <label className="min-w-0 flex-1">Ability type<SelectField aria-label="Ability type" value={ability.kind}
            onChange={event => updateAbility(index,event.target.value==='active' ? {kind:'active'} : {kind:'passive',cost:undefined,charges:undefined,cooldown:undefined})}>
            <option value="passive">Passive</option><option value="active">Active</option>
          </SelectField></label>
          <Button type="button" variant="ghost" aria-label={`Remove ability ${index+1}`} title="Remove ability" onClick={() => onChange({abilities:abilities.filter((_,at) => at!==index)})}><Trash2 size={16} /></Button>
        </div>
        <label>Name<TextField aria-label="Ability name" maxLength={80} value={ability.name} onChange={event => updateAbility(index,{name:event.target.value})} /></label>
        <label>Description<TextAreaField aria-label="Ability description" rows={3} maxLength={1500} value={ability.description} onChange={event => updateAbility(index,{description:event.target.value})} /></label>
        {ability.kind==='active' && <div className="grid grid-cols-2 gap-2">
          <label>Cost<TextField maxLength={160} value={ability.cost ?? ''} onChange={event => updateAbility(index,{cost:event.target.value})} /></label>
          <label>Charges<TextField type="number" min={1} max={9999} value={ability.charges ?? ''} onChange={event => updateAbility(index,{charges:event.target.value ? Number(event.target.value) : undefined})} /></label>
          <label className="col-span-2">Cooldown<TextField maxLength={160} value={ability.cooldown ?? ''} onChange={event => updateAbility(index,{cooldown:event.target.value})} /></label>
        </div>}
        <label>Conditions<TextField maxLength={160} value={ability.conditions ?? ''} onChange={event => updateAbility(index,{conditions:event.target.value})} /></label>
      </fieldset>)}
      <Button type="button" disabled={abilities.length>=32} className="inline-flex items-center gap-2 justify-self-start" onClick={() => onChange({abilities:[...abilities,{kind:'passive',name:'',description:''}]})}>
        <Plus size={16} /> Add ability
      </Button>
    </section>
  </div>;
}
