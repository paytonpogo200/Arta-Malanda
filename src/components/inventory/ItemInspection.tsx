'use client';

import { exaltedWeaponText, itemDisplayName } from '@/features/catalog/exaltedWeapon';
import { useState } from 'react';
import { BookReader, pagesFromBookContent } from '@/components/books/BookReader';
import { ItemIcon } from '@/components/inventory/ItemIcon';
import { EquipmentEffectList } from '@/components/inventory/EquipmentEffects';
import { isPeacefulRestorationBook, itemHasEnhancementVisual, itemTypeLabel, peacefulRestorationForm, spellBookVisualClass, spellForEnchantment } from '@/features/inventory/itemDetails';
import { rarityClass } from '@/lib/utils/rarity';
import { potionEffectText } from '@/lib/utils/potions';
import { spellManaText } from '@/lib/utils/spells';
import type { Character, ClassTemplate, InventoryItem, ItemAbility, Spell } from '@/lib/types';

export function ItemAbilityList({ abilities = [] }: { abilities?: ItemAbility[] }) {
  if (!abilities.length) return null;
  return <section aria-label="Abilities" className="mt-3 grid gap-2">
    {abilities.map((ability,index) => <div key={index} className="rounded-lg border border-[var(--line)] bg-black/20 px-3 py-2">
      <div className="flex flex-wrap items-baseline justify-between gap-x-2">
        <strong className="break-words text-sm">{ability.name}</strong>
        <span className="text-xs font-bold text-[var(--brass)]">{ability.kind==='active' ? 'Active ability' : 'Passive ability'}</span>
      </div>
      <p className="mt-1 whitespace-pre-wrap break-words text-sm leading-5">{exaltedWeaponText(ability.description)}</p>
      {(ability.cost || ability.charges || ability.cooldown || ability.conditions) && <dl className="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-[var(--muted)]">
        {ability.cost && <div><dt className="inline font-bold">Cost: </dt><dd className="inline">{ability.cost}</dd></div>}
        {ability.charges && <div><dt className="inline font-bold">Charges: </dt><dd className="inline">{ability.charges}</dd></div>}
        {ability.cooldown && <div><dt className="inline font-bold">Cooldown: </dt><dd className="inline">{ability.cooldown}</dd></div>}
        {ability.conditions && <div><dt className="inline font-bold">Conditions: </dt><dd className="inline">{ability.conditions}</dd></div>}
      </dl>}
    </div>)}
  </section>;
}

export function ItemInspection({ item, classes = [], spells = [], character, equipped }: {
  item: InventoryItem; classes?: ClassTemplate[]; spells?: Spell[];
  character?: Pick<Character, 'classKey' | 'className'>; equipped?: boolean;
}) {
  const [bookSpread,setBookSpread] = useState(0);
  const enchantment = spellForEnchantment(spells,item.enchantment);
  const potionEffect = potionEffectText(item);
  return (
  <div className={`rarity-card rounded-2xl border p-3 ${rarityClass(item.rarity)} ${spellBookVisualClass(item)} ${item.enchantment ? 'inventory-enchanted' : ''} ${itemHasEnhancementVisual(item) ? 'inventory-enhanced' : ''}`}>
    <div className="relative z-10 flex items-start gap-3">
      <span className="ascendant-accent grid h-11 w-11 shrink-0 place-items-center rounded-xl bg-black/25 text-[var(--brass)]"><ItemIcon type={item.visualIcon ?? item.type} size={22} /></span>
      <div className="min-w-0 flex-1">
         <p className="item-rarity-name text-lg font-black leading-5">{itemDisplayName(item)}</p>
         <p className="item-rarity-label mt-1 text-xs font-black uppercase tracking-wider text-[var(--muted)]">{itemTypeLabel(item.type)} · {item.rarity} · Quantity {item.quantity}</p>
        {isPeacefulRestorationBook(item) && (
          <div className="mt-3 grid gap-3">
            <p className={`rounded-xl border border-black/25 bg-black/20 p-3 text-xs font-black uppercase tracking-wider ${peacefulRestorationForm(item) === 1 ? 'text-[#78d878]' : 'text-[#56e2c2]'}`}>
              Current form: Form {peacefulRestorationForm(item)} - 40 Mana - inventory item
            </p>
            <div className={`${peacefulRestorationForm(item) === 1 ? 'spell-book-form-one' : 'spell-book-form-two'} rounded-xl border p-3 text-sm leading-6`}>
              <p className="font-black">Form {peacefulRestorationForm(item)}</p>
              <p>
                {peacefulRestorationForm(item) === 1
                  ? 'Heals an ally for 75 HP and restores 25 Mana. If the caster is on fire, it instead heals 20 HP and restores 10 Mana.'
                  : 'Restores 75 Mana and heals 25 HP. This form cannot be used while the caster is on fire.'}
              </p>
            </div>
          </div>
        )}
        {item.type === 'book' && (
          <div className="mt-3">
            <BookReader
              title={itemDisplayName(item)}
              pages={pagesFromBookContent(item.itemDescription ?? '')}
              bookData={item.bookData}
              author={item.bookData?.author}
              label={`${item.rarity} Book`}
              spreadIndex={bookSpread}
              onSpreadChange={setBookSpread}
            />
          </div>
        )}
        {item.itemDescription && item.type !== 'book' && !isPeacefulRestorationBook(item) && <p className="mt-3 whitespace-pre-line text-sm leading-6 text-[var(--paper)]">{exaltedWeaponText(item.itemDescription)}</p>}
        {!!item.properties?.length && <ul className="mt-2 list-disc break-words pl-5 text-sm">{item.properties.map((property,index) => <li key={index}>{exaltedWeaponText(property)}</li>)}</ul>}
        {potionEffect && (
          <div className="mt-3 rounded-xl border border-[#56e2c2]/30 bg-[#56e2c2]/10 p-3 text-sm leading-6 text-[var(--paper)]">
            <p className="text-xs font-black uppercase tracking-wider text-[#56e2c2]">Potion effect</p>
            <p className="mt-1">{potionEffect}</p>
          </div>
        )}
        {item.type === 'pet' && (
          <p className="mt-1 text-xs font-black uppercase tracking-wider text-[var(--brass)]">Animal: {item.name}</p>
        )}
        {item.isAccessory && (
          <p className="mt-1 text-xs font-black uppercase tracking-wider text-[var(--brass)]">Accessory</p>
        )}
        {item.enhancementCount > 0 && <p className="mt-1 text-xs font-black text-[var(--brass)]">{item.enhancementCount}/3 enhancements</p>}
        {item.runeName && <p className="mt-1 text-xs font-black uppercase tracking-wider text-[#56e2c2]">Rune: {item.runeName}</p>}
        {item.enchantment && (
          <div className="mt-3 rounded-xl border border-[#56e2c2]/30 bg-[#56e2c2]/10 p-3">
            <p className="text-xs font-black uppercase tracking-wider text-[#56e2c2]">Enchantment: {enchantment?.name ?? item.enchantment}</p>
            {enchantment ? (
              <div className="mt-1 space-y-1 text-xs leading-5 text-[var(--paper)]">
                <p><span className="font-black">Mana:</span> {spellManaText(enchantment)}</p>
                <p>{enchantment.details || enchantment.summary || 'No spell description entered yet.'}</p>
              </div>
            ) : (
              <p className="mt-1 text-xs leading-5 text-[var(--muted)]">Spell details were not found in the global spell list.</p>
            )}
          </div>
        )}
        <EquipmentEffectList flat={item.modifiers} effects={item.effects} classes={classes} character={character} equipped={equipped ?? Boolean(item.loadoutSlot)} />
        <ItemAbilityList abilities={item.abilities} />
      </div>
    </div>
  </div>
  );
}
