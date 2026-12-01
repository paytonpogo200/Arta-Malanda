import { equipmentModifierDocument, supportsEquipmentEffects } from '@/features/inventory/equipmentEffects';
import { normalizeInventoryItem } from '@/features/inventory/data';
import { hasLegendaryWeaponEligibility } from '@/lib/utils/rarity';
import type { InventoryItem, ItemCatalogEntry, ItemType, LoadoutSlot, Spell } from '@/lib/types';
import type { BookData } from '@/features/books/content';

export type Persistence = 'permanent' | 'one-off';
export type ItemDestination = {
  characterId?: string; homeId?: string; homeSource?: 'static' | 'mobile';
  ownerUserId?: string; actorCharacterId?: string;
  parentItemId?: string | null; slotIndex?: number; quantity?: number; label?: string;
};

export type ItemDesign = ItemCatalogEntry & {
  persistence: Persistence; isAccessory?: boolean; bookData?: BookData | null;
};


const INDIVIDUAL = ['pet','storage','book','spell book'];
const DEFAULT_UNSTACKABLE = [...INDIVIDUAL,'weapon','armor','shield','accessory','tool'];
export const defaultStackability = (type: ItemType) => !DEFAULT_UNSTACKABLE.includes(type);
export const stackChoiceAllowed = (type: ItemType) => !INDIVIDUAL.includes(type);
export const halfUnitsAllowed = (type: ItemType) => type === 'material' || type === 'ore';
export const materialRelevant = (type: ItemType) => ['weapon','armor','shield','tool','material','ore','accessory'].includes(type);
export const enhancementType = (type: ItemType) => ['weapon','armor','shield','tool'].includes(type);
export const enchantmentType = (type: ItemType) => ['weapon','shield','tool'].includes(type);

export function startItemDesign(mode: 'create' | 'edit' | 'duplicate', source?: ItemCatalogEntry, instance?: InventoryItem, defaultPersistence: Persistence = 'permanent'): ItemDesign {
  const blank: ItemDesign = {
    id:'', key:'', name:'', type:'misc', rarity:'Common', active:true,
    category:'', properties:[], quantityStep:1, stackable:true, defaultModifiers:{}, material:'',
    isTwoHanded:false, storageCapacity:0, notes:'', canBeEnhanced:false, canBeEnchanted:false, order:0,
    legendaryWeapon:false, persistence: defaultPersistence
  };
  if (instance) return {
    ...blank, persistence:'one-off', id:instance.id, name:instance.name, type:instance.type, rarity:instance.rarity,
    category:instance.category ?? '', notes:instance.itemDescription ?? '', material:instance.material ?? '',
    properties:instance.properties ?? [], quantityStep:instance.quantityStep ?? 1, stackable:instance.stackable,
    defaultModifiers:instance.modifiers, effects:instance.effects, abilities:instance.abilities,
    legendaryWeapon:instance.legendaryWeapon ?? hasLegendaryWeaponEligibility(instance.type,instance.rarity),
    visualIcon:instance.visualIcon, storageCapacity:instance.storageCapacity, isTwoHanded:instance.isTwoHanded,
    isAccessory:instance.isAccessory, bookData:instance.bookData,
    grantDefaults: instance.potionStrength && instance.potionProperty ? {
      potionStrength:instance.potionStrength,potionProperty:instance.potionProperty,potionQuality:instance.potionQuality
    } : undefined
  };
  if (!source) return blank;
  return {
    ...blank, ...source, persistence:'permanent',
    name:mode==='duplicate' ? `${source.name.slice(0,113)} (copy)` : source.name,
    legendaryWeapon:source.legendaryWeapon ?? hasLegendaryWeaponEligibility(source.type,source.rarity)
  };
}

export function itemDesignPayload(draft: ItemDesign) {
  const { name,type,rarity,category,quantityStep,stackable,defaultModifiers,material,isTwoHanded,storageCapacity,
    notes,visualIcon,canBeEnhanced,canBeEnchanted,properties,persistence,isAccessory,bookData,grantDefaults } = draft;
  return {
    name:name.trim(),type,rarity,category,quantityStep,stackable,material,isTwoHanded,storageCapacity,notes,
    visualIcon:visualIcon ?? '',canBeEnhanced,canBeEnchanted,properties:properties.map(line => line.trim()).filter(Boolean),persistence,
    ...(persistence==='one-off' ? {isAccessory, ...(type==='book' && bookData ? {bookData} : {})} : {}),
    defaultModifiers: {
      ...equipmentModifierDocument(defaultModifiers,draft.effects),
      abilities:(draft.abilities ?? []).map(ability => ({ ...ability, name:ability.name.trim(), description:ability.description.trim() })),
      legendaryWeapon:Boolean(draft.legendaryWeapon),
      ...(grantDefaults && Object.values(grantDefaults).some(value => value != null) ? {grantDefaults} : {})
    }
  };
}

export function eligibleDesignSlots(draft: ItemDesign): LoadoutSlot[] {
  const slots: LoadoutSlot[] = [];
  if (draft.type === 'weapon' || draft.type === 'armor' || draft.type === 'shield') slots.push(draft.type);
  if (draft.type === 'accessory' || (draft.persistence === 'one-off' && draft.isAccessory)) {
    slots.push('accessory-1','accessory-2','accessory-3','accessory-4');
  }
  return slots;
}

export function itemDesignView(draft: ItemDesign, quantity: number, spells: Spell[], instance?: InventoryItem): InventoryItem {
  const defaults = draft.grantDefaults;
  const modifiers = { ...draft.defaultModifiers };
  for (const key of defaults?.enhancements ?? []) modifiers[key] = (modifiers[key] ?? 0) + 1;
  return normalizeInventoryItem({
    ...instance, ...draft, id:draft.id || 'draft', name:draft.name.trim() || 'Untitled item', quantity,
    itemDescription:draft.notes, modifiers, isStorage:draft.type === 'storage',
    isAccessory:draft.type === 'accessory' || draft.isAccessory,
    enhancementCount:instance?.enhancementCount ?? defaults?.enhancements?.length ?? 0,
    enchantment:instance?.enchantment ?? spells.find(spell => spell.id === defaults?.spellId)?.name,
    potionStrength:defaults?.potionStrength, potionProperty:defaults?.potionProperty, potionQuality:defaults?.potionQuality
  });
}

export function incompatibleDesignFields(draft: ItemDesign, type: ItemType, rarity = draft.rarity): string[] {
  return [
    !supportsEquipmentEffects(type,draft.isAccessory) && draft.effects?.length ? 'equipment modifiers' : '',
    type !== 'weapon' && draft.isTwoHanded ? 'two-handed setting' : '',
    type !== 'storage' && draft.type === 'storage' && draft.storageCapacity ? 'storage capacity' : '',
    !halfUnitsAllowed(type) && draft.quantityStep !== 1 ? 'half-unit quantities' : '',
    !enhancementType(type) && (draft.canBeEnhanced || draft.grantDefaults?.enhancements?.length) ? 'enhancement settings' : '',
    !enchantmentType(type) && (draft.canBeEnchanted || draft.grantDefaults?.spellId) ? 'enchantment settings' : '',
    type !== 'potion' && draft.grantDefaults?.potionProperty ? 'potion effect' : '',
    !hasLegendaryWeaponEligibility(type,rarity) && draft.legendaryWeapon ? 'Legendary Weapon controls' : '',
    type !== 'book' && draft.bookData ? 'book pages' : ''
  ].filter(Boolean);
}

export function changeDesignType(draft: ItemDesign, type: ItemType, rarity = draft.rarity): ItemDesign {
  const current = draft.grantDefaults;
  return {
    ...draft, type, rarity,
    stackable:type === draft.type ? draft.stackable : defaultStackability(type),
    effects:supportsEquipmentEffects(type,draft.isAccessory) ? draft.effects : [],
    isTwoHanded:type==='weapon' && draft.isTwoHanded,
    storageCapacity:type==='storage' ? draft.storageCapacity || 6 : 0,
    quantityStep:halfUnitsAllowed(type) ? draft.quantityStep : 1,
    canBeEnhanced:enhancementType(type) && draft.canBeEnhanced,
    canBeEnchanted:enchantmentType(type) && draft.canBeEnchanted,
    legendaryWeapon:hasLegendaryWeaponEligibility(type,rarity) && draft.legendaryWeapon,
    bookData:type==='book' ? draft.bookData : undefined,
    grantDefaults:current && {
      spellId:enchantmentType(type) ? current.spellId : undefined,
      enhancements:enhancementType(type) ? current.enhancements : undefined,
      potionProperty:type==='potion' ? current.potionProperty : undefined,
      potionStrength:type==='potion' ? current.potionStrength : undefined,
      potionQuality:type==='potion' ? current.potionQuality : undefined
    }
  };
}
