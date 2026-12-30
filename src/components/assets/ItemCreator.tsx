'use client';

import { itemDisplayName } from '@/features/catalog/exaltedWeapon';
import dynamic from 'next/dynamic';
import { useCallback, useEffect, useRef, useState } from 'react';
import { ArrowLeft, ArrowRight, Check, Save, Sparkles } from 'lucide-react';
import { ItemCharacterTest } from '@/components/assets/ItemCharacterTest';
import { ItemDesignEffects } from '@/components/assets/ItemDesignEffects';
import { ItemInspection } from '@/components/inventory/ItemInspection';
import { InventorySlot } from '@/components/inventory/InventorySlot';
import { POTION_PROPERTIES, POTION_QUALITIES, POTION_STRENGTHS } from '@/lib/utils/potions';
import { Button } from '@/components/ui/Button';
import { SelectField, TextAreaField, TextField } from '@/components/ui/Field';
import { Modal } from '@/components/ui/Modal';
import { normalizeLedgerPayload } from '@/features/characters/data';
import { resolveBook, pagesFromBookContent } from '@/features/books/content';
import { changeDesignType, eligibleDesignSlots, enhancementType, enchantmentType, halfUnitsAllowed, incompatibleDesignFields, itemDesignPayload,
  itemDesignView, stackChoiceAllowed, startItemDesign, type ItemDesign, type ItemDestination, type Persistence } from '@/features/catalog/itemDesign';
import { ITEM_TYPES } from '@/features/inventory/data';
import { itemTypeLabel } from '@/features/inventory/itemDetails';
import { rarityOptions } from '@/lib/utils/rarity';
import type { Character, ClassTemplate, InventoryItem, ItemCatalogEntry, ItemRarity, ItemType, Spell } from '@/lib/types';

const BookEditor = dynamic(() => import('@/components/books/BookEditor').then(module => module.BookEditor), {ssr:false});
const steps = { basic:'Basics',properties:'Properties',effects:'Effects & Abilities',appearance:'Appearance',review:'Review' } as const;
type Step = keyof typeof steps;
type Result = { definition?: ItemCatalogEntry; item?: InventoryItem };
type Change = { type:ItemType; rarity:ItemRarity; fields:string[] };

export function ItemCreator({
  mode, source, instance, initialPersistence = 'permanent', destination, propertyKind, characters: providedCharacters,
  classes, spells, onClose, onSaved
}: {
  mode:'create' | 'edit' | 'duplicate'; source?:ItemCatalogEntry; instance?:InventoryItem;
  initialPersistence?:Persistence; destination?:ItemDestination; characters?:Character[];
  propertyKind?: 'house' | 'stable';
  classes:ClassTemplate[]; spells:Spell[]; onClose:() => void; onSaved:(result:Result) => void;
}) {
  const [draft,setDraft] = useState(() => {
    const value = startItemDesign(mode,source,instance,initialPersistence);
    return !instance && propertyKind==='stable' ? changeDesignType(value,'pet') : value;
  });
  const [recipient,setRecipient] = useState(destination?.characterId ?? '');
  const [quantity,setQuantity] = useState(() => String(instance?.quantity ?? 1));
  const [step,setStep] = useState<Step>('basic');
  const [extraAbilities,setExtraAbilities] = useState(false);
  const [loadedCharacters,setLoadedCharacters] = useState<Character[]>([]);
  const [characterError,setCharacterError] = useState('');
  const [error,setError] = useState('');
  const [busy,setBusy] = useState(false);
  const [discard,setDiscard] = useState(false);
  const [pending,setPending] = useState<Change | null>(null);
  const [openInspection,setOpenInspection] = useState(false);
  const busyRef = useRef(false);
  const contentRef = useRef<HTMLDivElement>(null);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const stateKey = JSON.stringify([draft,recipient,quantity]);
  const [original] = useState(stateKey);
  const hasChanges = original!==stateKey;
  const permanent = draft.persistence==='permanent';
  const fixedProperty = Boolean(destination?.homeId || destination?.dmInventoryId);
  const editablePersistence = mode==='create' && !fixedProperty;
  const characters = (providedCharacters ?? loadedCharacters).filter(entry => entry.kind === 'player');
  const showEffects = eligibleDesignSlots(draft).length>0 || enhancementType(draft.type) || draft.type==='potion'
    || extraAbilities || Boolean(draft.abilities?.length || draft.effects?.length || Object.keys(draft.defaultModifiers).length);
  const path: Step[] = showEffects ? ['basic','properties','effects','appearance','review'] : ['basic','properties','appearance','review'];
  const stepIndex = path.indexOf(step);
  const stepQuantity = draft.quantityStep;
  const individual = !stackChoiceAllowed(draft.type) || !draft.stackable;
  const enteredQuantity = instance ? Number(quantity) : individual ? 1 : Number(quantity);
  const view = itemDesignView(draft, enteredQuantity || 1,spells,instance);
  const title = mode==='edit' ? (instance ? 'Edit individual item' : 'Edit catalog definition') : mode==='duplicate' ? 'Duplicate item' : 'Create item';

  useEffect(() => {
    if (providedCharacters) return;
    const controller = new AbortController();
    void fetch('/api/characters/ledger',{cache:'no-store',signal:controller.signal}).then(async response => {
      const payload = await response.json();
      if (!response.ok) throw new Error(payload.error ?? 'Characters could not be loaded.');
      setLoadedCharacters(normalizeLedgerPayload(payload).characters);
    }).catch(cause => { if (!controller.signal.aborted) setCharacterError(cause instanceof Error ? cause.message : 'Characters could not be loaded.'); });
    return () => controller.abort();
  }, [providedCharacters]);

  const requestClose = useCallback(() => {
    if (busyRef.current) return;
    if (hasChanges) setDiscard(true); else onClose();
  }, [hasChanges,onClose]);

  useEffect(() => {
    headingRef.current?.focus();
    headingRef.current?.scrollIntoView({block:'nearest'});
  },[step]);

  useEffect(() => {
    const focus = (event: KeyboardEvent) => {
      const dialog = contentRef.current?.closest('[role="dialog"]');
      if (!dialog) return;
      if (event.key==='Escape') { event.preventDefault(); requestClose(); return; }
      if (event.key!=='Tab') return;
      const targets = Array.from(dialog.querySelectorAll<HTMLElement>('button:not([disabled]),input:not([disabled]),textarea:not([disabled]),select:not([disabled]),summary,[contenteditable="true"]')).filter(el => el.getClientRects().length);
      const first=targets[0], last=targets.at(-1);
      if (event.shiftKey && document.activeElement===first) { event.preventDefault();last?.focus(); }
      else if (!event.shiftKey && document.activeElement===last) { event.preventDefault();first?.focus(); }
    };
    document.addEventListener('keydown',focus);
    return () => document.removeEventListener('keydown',focus);
  }, [requestClose]);

  function update(patch: Partial<ItemDesign>) {
    setError(''); setDraft(value => ({...value,...patch}));
  }

  function changeType(type:ItemType,rarity=draft.rarity) {
    const fields = incompatibleDesignFields(draft,type,rarity);
    if (fields.length) setPending({type,rarity,fields});
    else setDraft(value => changeDesignType(value,type,rarity));
  }

  function go(next:Step) {
    if (busyRef.current || pending) return;
    if (next!=='basic' && !draft.name.trim()) {setStep('basic');setError('Enter an item name.');return;}
    setError('');setStep(next);
  }

  function validate() {
    if (!draft.name.trim()) return 'Enter an item name.';
    if (draft.type==='storage' && (draft.storageCapacity<1 || draft.storageCapacity>500)) return 'Enter a storage capacity from 1 to 500.';
    if (draft.properties.filter(line => line.trim()).length>24 || draft.properties.some(line => line.trim().length>160)) return 'Use up to 24 properties of 160 characters each.';
    if (draft.abilities?.some(ability => !ability.name.trim() || !ability.description.trim())) return 'Give every ability a name and description.';
    if (draft.effects?.some(effect => effect.stat === 'other' && !effect.customLabel?.trim())) return 'Enter a name for each custom statistic.';
    if (draft.effects?.some(effect => !Number.isFinite(effect.value) || Math.abs(effect.value)>10000 || Math.abs(effect.value*100-Math.round(effect.value*100))>1e-7)) return 'Use modifier values with up to two decimals between -10000 and 10000.';
    if (mode==='edit') {
      if (instance && (!Number.isFinite(enteredQuantity) || enteredQuantity < stepQuantity || enteredQuantity > instance.quantity
          || enteredQuantity % stepQuantity !== 0)) return 'Choose a valid quantity to edit.';
      if (instance && individual && enteredQuantity > 1) return 'Choose one item when changing a stack into individual items.';
      return '';
    }
    if (!permanent && !recipient && !fixedProperty) return 'Choose a destination for this one-off item.';
    if ((recipient || fixedProperty) && (!Number.isFinite(enteredQuantity) || enteredQuantity<stepQuantity || enteredQuantity%stepQuantity!==0)) return `Enter a quantity in increments of ${stepQuantity}.`;
    return '';
  }

  async function save() {
    if (busyRef.current) return;
    if (instance && !hasChanges) { onClose(); return; }
    const invalid = validate();if (invalid) {setError(invalid);return;}
    const bound = mode==='edit' || fixedProperty || (recipient && recipient===destination?.characterId);
    const target = (recipient || fixedProperty || (mode==='edit' && instance))
      ? { ...(bound ? destination : {}), characterId:recipient || undefined, quantity:enteredQuantity,
        ...(instance ? { editQuantity: enteredQuantity } : {}) } : null;
    busyRef.current=true;setBusy(true);setError('');
    try {
      const response = await fetch('/api/assets/items/guided',{
        method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify({
          draft:{...itemDesignPayload(draft),...(source ? {expectedRevision:source.revision ?? 0} : {}),
            ...(instance ? { expectedBookRevision: instance.bookRevision ?? 0 } : {}),
            ...(draft.type==='book' && !permanent && mode!=='edit' ? {bookData:resolveBook(draft.bookData,pagesFromBookContent(draft.notes))} : {})},
          destination:mode==='edit' && !instance ? null : target,
          catalogId:mode==='edit' ? source?.id : undefined,
          sourceId:mode==='duplicate' ? source?.id : undefined,
          instanceId:instance?.id
        })
      });
      const value=await response.json();
      if (!response.ok || (!value.item && !value.definition)) throw new Error(value.error ?? 'The item could not be saved.');
      onSaved(value);
    } catch (cause) {setError(cause instanceof Error ? cause.message : 'The item could not be saved.');}
    finally {busyRef.current=false;setBusy(false);}
  }

  const defaults = draft.grantDefaults ?? {};
  return <Modal size="wide" title={title} onClose={requestClose} footer={
    discard ? <div className="flex flex-wrap items-center justify-end gap-2">
      <p role="alert" className="mr-auto text-sm">Discard the unsaved changes?</p>
      <Button type="button" onClick={() => setDiscard(false)}>Keep editing</Button>
      <Button type="button" variant="danger" onClick={onClose}>Discard changes</Button>
    </div> : <div className="flex flex-wrap items-center gap-2">
      {stepIndex>0 && <Button type="button" className="inline-flex items-center gap-2" disabled={busy} onClick={() => go(path[stepIndex-1])}><ArrowLeft size={16} /> Back</Button>}
      <div className="ml-auto flex flex-wrap items-center gap-2">
        {step==='properties' && <Button type="button" disabled={Boolean(pending)} onClick={() => go('review')}>Skip to review</Button>}
        {step==='review'
          ? <Button type="button" variant="primary" className="inline-flex items-center gap-2" disabled={busy} onClick={() => void save()}><Save size={16} /> {busy ? 'Saving...' : mode==='edit' ? 'Save changes' : 'Confirm creation'}</Button>
          : <Button type="button" variant="primary" className="inline-flex items-center gap-2" disabled={Boolean(pending)} onClick={() => go(path[stepIndex+1])}>Continue <ArrowRight size={16} /></Button>}
      </div>
    </div>
  }>
    <div className="grid min-w-0 gap-4" ref={contentRef}>
      <ol aria-label="Item creation progress" className="flex flex-wrap gap-1.5 border-b border-[var(--line)] pb-3">
        {path.map((entry,index) => <li key={entry}><button type="button" aria-current={entry===step ? 'step' : undefined} disabled={busy || Boolean(pending)}
          className={`flex items-center gap-1.5 rounded-md px-2 py-1.5 text-xs font-bold ${entry===step ? 'bg-[var(--brass)]/20 text-[var(--brass)]' : 'text-[var(--muted)] hover:text-[var(--paper)]'}`}
          onClick={() => go(entry)}>{index<stepIndex ? <Check size={13} /> : `${index+1}.`} {steps[entry]}</button></li>)}
      </ol>
      <div className="grid min-w-0 gap-5 lg:grid-cols-[minmax(0,1.35fr)_minmax(18rem,1fr)]">
        <div className="grid min-w-0 content-start gap-3">
          <h4 ref={headingRef} tabIndex={-1} className="text-lg font-black outline-none">{steps[step]}</h4>
          {error && <p role="alert" className="rounded-lg border border-[var(--red)]/40 bg-black/20 p-2 text-sm text-[var(--red)]">{error}</p>}
          {pending && <div role="alert" className="rounded-lg border border-[var(--brass)]/40 p-3 text-sm">
            <p>This change removes: {pending.fields.join(', ')}.</p>
            <div className="mt-2 flex flex-wrap gap-2"><Button type="button" onClick={() => setPending(null)}>Keep current</Button>
              <Button type="button" variant="danger" onClick={() => {setDraft(value => changeDesignType(value,pending.type,pending.rarity));setPending(null);}}>Change and remove</Button></div>
          </div>}
          {step==='basic' && <>
            <label>Name<TextField aria-label="Name" maxLength={120} value={itemDisplayName(draft)} onChange={event => update({name:event.target.value})} /></label>
            <div className="grid grid-cols-2 gap-2">
              <label>Type<SelectField aria-label="Type" value={draft.type} onChange={event => changeType(event.target.value as ItemType)}>
                {ITEM_TYPES.filter(type => (type!=='currency' || source?.type==='currency')
                  && (!propertyKind || (propertyKind==='stable' ? type==='pet' : type!=='pet'))).map(type => <option key={type} value={type}>{itemTypeLabel(type)}</option>)}
              </SelectField></label>
              <label>Rarity<SelectField aria-label="Rarity" value={draft.rarity} onChange={event => changeType(draft.type,event.target.value as ItemRarity)}>
                {rarityOptions.map(rarity => <option key={rarity}>{rarity}</option>)}
              </SelectField></label>
            </div>
            {editablePersistence ? <fieldset className="grid grid-cols-2 gap-2"><legend className="mb-1 font-bold">Item ownership</legend>
              {(['permanent','one-off'] as const).map(value => <label key={value} className="flex min-w-0 items-center gap-2 rounded-lg border border-[var(--line)] px-2 py-2 text-sm">
                <input name="persistence" type="radio" checked={draft.persistence===value} onChange={() => update({persistence:value})} />
                {value==='permanent' ? 'Permanent catalog item' : 'Independent one-off'}
              </label>)}
            </fieldset> : <p className="text-sm text-[var(--muted)]">{permanent ? 'Permanent catalog item' : 'Independent one-off'}</p>}
          </>}
          {step==='properties' && <>
            <label>Description<TextAreaField aria-label="Description" rows={4} maxLength={1500} value={draft.notes} onChange={event => update({notes:event.target.value})} /></label>
            <div className="grid gap-2 sm:grid-cols-2">
              {halfUnitsAllowed(draft.type) && <label>Quantity units<SelectField value={draft.quantityStep} onChange={event => update({quantityStep:Number(event.target.value)})}><option value="1">Whole</option><option value="0.5">Half</option></SelectField></label>}
              {draft.type==='storage' && <label>Capacity<TextField type="number" min={1} max={500} value={draft.storageCapacity} onChange={event => update({storageCapacity:Number(event.target.value)})} /></label>}
            </div>
            {stackChoiceAllowed(draft.type) && <label className="flex items-center gap-2"><input type="checkbox" checked={draft.stackable} onChange={event => update({stackable:event.target.checked})} /> Stackable</label>}
            {draft.type==='weapon' && <label className="flex items-center gap-2"><input type="checkbox" checked={draft.isTwoHanded} onChange={event => update({isTwoHanded:event.target.checked})} /> Two-handed weapon</label>}
            {!permanent && stackChoiceAllowed(draft.type) && draft.type!=='accessory' && <label className="flex items-center gap-2">
              <input type="checkbox" checked={Boolean(draft.isAccessory)} onChange={event => update({isAccessory:event.target.checked})} /> Fits accessory slots
            </label>}
            {permanent && enhancementType(draft.type) && <label className="flex items-center gap-2"><input type="checkbox" checked={draft.canBeEnhanced} onChange={event => update({canBeEnhanced:event.target.checked})} /> Enhanceable</label>}
            {permanent && enchantmentType(draft.type) && <label className="flex items-center gap-2"><input type="checkbox" checked={draft.canBeEnchanted} onChange={event => update({canBeEnchanted:event.target.checked})} /> Enchantable</label>}
            {draft.type==='potion' && <div className="grid gap-2 sm:grid-cols-2">
              <label>Potion effect<SelectField value={defaults.potionProperty ?? ''} onChange={event => update({grantDefaults:{...defaults,potionProperty:event.target.value || undefined,
                potionStrength:event.target.value ? defaults.potionStrength || 'Lesser' : undefined, potionQuality:undefined}})}>
                <option value="">No automated effect selected</option>{POTION_PROPERTIES.map(property => <option key={property.key} value={property.key}>{property.label}</option>)}
              </SelectField></label>
              {defaults.potionProperty && <label>Strength<SelectField value={defaults.potionStrength ?? 'Lesser'} onChange={event => update({grantDefaults:{...defaults,potionStrength:event.target.value}})}>
                {POTION_STRENGTHS.map(value => <option key={value}>{value}</option>)}
              </SelectField></label>}
              {defaults.potionProperty && !['Healing','Mana Regen'].includes(defaults.potionProperty) && <label>Quality<SelectField value={defaults.potionQuality ?? ''} onChange={event => update({grantDefaults:{...defaults,potionQuality:event.target.value || undefined}})}>
                <option value="">None</option>{POTION_QUALITIES.map(value => <option key={value}>{value}</option>)}
              </SelectField></label>}
            </div>}
            <details open={draft.properties.some(Boolean) || undefined} className="border-t border-[var(--line)] pt-3">
              <summary className="cursor-pointer font-bold">Additional properties</summary>
              <label className="mt-2 block">One property per line<TextAreaField aria-label="Properties, one per line" placeholder={draft.type==='weapon' ? 'Damage: 2d6' : undefined} rows={3} value={draft.properties.join('\n')}
                onChange={event => update({properties:event.target.value.split(/\r?\n/)})} /></label>
            </details>
            {!showEffects && <Button type="button" className="inline-flex items-center gap-2 justify-self-start" onClick={() => {setExtraAbilities(true);go('effects');}}><Sparkles size={16} /> Add abilities</Button>}
          </>}
          {step==='effects' && <ItemDesignEffects draft={draft} onChange={update} classes={classes} spells={spells} instance={instance} />}
          {step==='appearance' && <>
            <label>Icon<SelectField aria-label="Icon" value={draft.visualIcon ?? ''} onChange={event => update({visualIcon:(event.target.value || undefined) as ItemType | undefined})}>
              <option value="">By item type</option>{ITEM_TYPES.map(type => <option key={type} value={type}>{itemTypeLabel(type)}</option>)}
            </SelectField></label>
            {draft.type==='book' && !permanent && <BookEditor value={resolveBook(draft.bookData,pagesFromBookContent(draft.notes))} onChange={bookData => update({bookData})} />}
          </>}
          {step==='review' && <>
            {characterError && <p role="alert" className="text-sm text-[var(--red)]">{characterError}</p>}
            {mode!=='edit' && <section className="grid gap-2 rounded-lg border border-[var(--line)] p-3">
              <h5 className="font-bold">{permanent ? 'Grant a linked copy (optional)' : 'Inventory destination'}</h5>
              {fixedProperty ? <p>{destination?.label ?? 'Selected property slot'}</p> : <label>Recipient<SelectField aria-label="Recipient" value={recipient} onChange={event => setRecipient(event.target.value)}>
                <option value="">{permanent ? 'Catalog only' : 'Choose a character'}</option>
                {characters.map(character => <option key={character.id} value={character.id}>{character.name}</option>)}
              </SelectField></label>}
              {(fixedProperty || recipient) && !individual && <label>Quantity<TextField aria-label="Quantity" type="number" min={stepQuantity} step={stepQuantity} value={quantity} onChange={event => setQuantity(event.target.value)} /></label>}
              {draft.type==='pet' && recipient && <p className="text-sm text-[var(--muted)]">Goes to the recipient’s local stable.</p>}
            </section>}
            {mode==='edit' && instance && instance.quantity>1 && <label className="grid gap-1 text-sm">Quantity to edit
              <TextField aria-label="Quantity to edit" type="number" min={stepQuantity} max={instance.quantity} step={stepQuantity} value={quantity} onChange={event => setQuantity(event.target.value)} />
              <span className="text-[var(--muted)]">{enteredQuantity < instance.quantity ? 'The edited quantity needs an empty slot. The rest of the stack is unchanged.' : `This change applies to all ${instance.quantity} in this stack.`}</span>
            </label>}
            {mode==='edit' && <p className="text-sm text-[var(--muted)]">{instance
              ? instance.catalogItemId ? 'Changes affect only the selected quantity. The catalog definition stays shared and unchanged.' : 'Changes affect only this item.'
              : 'Existing linked copies keep their individual enhancements and enchantments.'}</p>}
            <ItemCharacterTest draft={draft} characters={characters} classes={classes} instanceId={instance?.id} />
          </>}
        </div>
        <aside aria-label="Live item preview" className="min-w-0 border-t border-[var(--line)] pt-3 lg:border-l lg:border-t-0 lg:pl-4 lg:pt-0">
          <div className="mb-2 flex items-center justify-between gap-2"><h4 className="font-bold">Item preview</h4>
            <Button type="button" variant="ghost" className="px-2 py-1 text-xs" aria-expanded={openInspection || step==='review'} onClick={() => setOpenInspection(value => !value)} disabled={step==='review'}>Inspection</Button>
          </div>
          <div className="grid max-w-36"><InventorySlot slot={destination?.slotIndex ?? 0} item={view} canEdit={false} canAdd={false} onOpen={() => setOpenInspection(value => !value)} onDropItem={() => {}} /></div>
          {(openInspection || step==='review' || step==='appearance') && <div className="mt-3"><ItemInspection item={view} classes={classes} spells={spells} /></div>}
        </aside>
      </div>
    </div>
  </Modal>;
}
