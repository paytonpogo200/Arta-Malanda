import { readExaltedWeapon } from '@/features/catalog/exaltedWeapon';
import type { Character, CurrencyUnit, EffectiveStats, InventoryItem, ItemType, LoadoutSlot, WalletBalance } from '@/lib/types';
import { normalizeEffectiveStats, normalizeEquipmentEffects, normalizeFlatModifiers } from '@/features/inventory/equipmentEffects';
import { normalizeAbilities } from '@/features/catalog/itemMetadata';
import { normalizeItemRarity } from '@/lib/utils/rarity';
import { readBookData } from '@/features/books/content';

export type CharacterInventoryPayload = {
  equipmentState?: InventoryEquipmentState;
  items: InventoryItem[];
  wallet: WalletBalance[];
};

export type InventoryEquipmentState = Pick<Character, 'currentHp' | 'currentMana'> & { effectiveStats: EffectiveStats };

export const ITEM_TYPES: ItemType[] = ['weapon', 'armor', 'shield', 'pet', 'accessory', 'storage', 'material', 'catalyst', 'rune', 'ore', 'potion', 'food', 'plant', 'fabric', 'tool', 'book', 'quest', 'spell book', 'currency', 'misc'];
export const LOADOUT_SLOTS: LoadoutSlot[] = ['weapon', 'armor', 'shield', 'active-pet', 'accessory-1', 'accessory-2', 'accessory-3', 'accessory-4'];

export function acceptsLoadoutItem(slot: LoadoutSlot, type: ItemType, isAccessory = false) {
  if (slot === 'weapon') return type === 'weapon';
  if (slot === 'armor') return type === 'armor';
  if (slot === 'shield') return type === 'shield';
  if (slot === 'active-pet') return type === 'pet';
  return type === 'accessory' || isAccessory;
}

function numberFrom(value: unknown, fallback = 0) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function normalizeItemType(value: unknown): ItemType {
  return ITEM_TYPES.includes(value as ItemType) ? value as ItemType : 'misc';
}

function normalizeLoadoutSlot(value: unknown): LoadoutSlot | null {
  return LOADOUT_SLOTS.includes(value as LoadoutSlot) ? value as LoadoutSlot : null;
}

function normalizeCurrencyUnit(value: unknown): CurrencyUnit {
  const source = value && typeof value === 'object' ? value as Record<string, unknown> : {};
  return {
    id: String(source.id ?? ''),
    systemKey: String(source.systemKey ?? source.currencySystemKey ?? 'calostrynn'),
    key: String(source.key ?? ''),
    name: String(source.name ?? 'Currency'),
    symbol: String(source.symbol ?? ''),
    order: numberFrom(source.order, 0)
  };
}


export function normalizeInventoryItem(value: unknown): InventoryItem {
  const source = value && typeof value === 'object' ? value as Record<string, unknown> : {};
  return {
    id: String(source.id ?? ''),
    characterId: String(source.characterId ?? ''),
    propertyId: source.propertyId ? String(source.propertyId) : null,
    catalogItemId: source.catalogItemId ? String(source.catalogItemId) : undefined,
    independent: source.independent === true,
    visualIcon: ITEM_TYPES.includes(source.visualIcon as ItemType) ? source.visualIcon as ItemType : undefined,
    properties: Array.isArray(source.properties) ? source.properties.map(String) : undefined,
    quantityStep: source.quantityStep === 0.5 || source.quantityStep === 1 ? source.quantityStep : undefined,
    parentItemId: source.parentItemId ? String(source.parentItemId) : null,
    name: String(source.name ?? 'Unknown item'),
    displayName: source.displayName ? String(source.displayName) : undefined,
    itemDescription: source.itemDescription ? String(source.itemDescription) : undefined,
    bookData: readBookData(source.bookData),
    bookRevision: numberFrom(source.bookRevision),
    type: normalizeItemType(source.type),
    rarity: normalizeItemRarity(source.rarity),
    quantity: Math.max(0.5, numberFrom(source.quantity, 1)),
    slotIndex: Math.max(0, numberFrom(source.slotIndex, 0)),
    loadoutSlot: normalizeLoadoutSlot(source.loadoutSlot),
    stackable: source.stackable === undefined ? true : Boolean(source.stackable),
    isAccessory: Boolean(source.isAccessory),
    isStorage: Boolean(source.isStorage),
    storageActive: source.storageActive === true,
    storageRecovery: source.storageRecovery === true,
    storageCapacity: Math.max(0, numberFrom(source.storageCapacity, 0)),
    modifiers: normalizeFlatModifiers(source.modifiers),
    effects: normalizeEquipmentEffects(source.effects ?? (source.modifiers as Record<string, unknown> | undefined)?.effects),
    abilities: normalizeAbilities(source.abilities),
    exaltedWeapon: readExaltedWeapon(source),
    category: source.category ? String(source.category) : undefined,
    enchantment: source.enchantment ? String(source.enchantment) : undefined,
    runeName: source.runeName ? String(source.runeName) : undefined,
    material: source.material ? String(source.material) : undefined,
    enhancementCount: Math.max(0, numberFrom(source.enhancementCount, 0)),
    isTwoHanded: Boolean(source.isTwoHanded),
    potionStrength: source.potionStrength ? String(source.potionStrength) : undefined,
    potionProperty: source.potionProperty ? String(source.potionProperty) : undefined,
    potionQuality: source.potionQuality ? String(source.potionQuality) : undefined,
    spellBookForm: source.spellBookForm === 2 ? 2 : source.spellBookForm === 1 ? 1 : undefined,
    canBeEnhanced: Boolean(source.canBeEnhanced),
    canBeEnchanted: Boolean(source.canBeEnchanted)
  };
}

export function normalizeInventoryItemName(name: string) {
  const clean = name.trim().toLowerCase();
  if (clean === 'glass flask' || clean === 'glass flasks' || clean === 'empty flasks') return 'empty flask';
  if (clean === 'mana recovery potion') return 'mana potion';
  return clean;
}

export function inventoryItemsCanStack(a: InventoryItem, b: InventoryItem) {
  if (!a.stackable || !b.stackable || a.type === 'pet' || b.type === 'pet' || a.isStorage || b.isStorage) return false;
  return a.catalogItemId === b.catalogItemId && Boolean(a.independent) === Boolean(b.independent)
    && (Boolean(a.catalogItemId) || normalizeInventoryItemName(a.name) === normalizeInventoryItemName(b.name))
    && (!(a.catalogItemId || a.independent) || (
      a.displayName === b.displayName && (a.itemDescription ?? '') === (b.itemDescription ?? '')))
    && a.type === b.type
    && a.rarity === b.rarity
    && (a.enchantment ?? '') === (b.enchantment ?? '')
    && (a.runeName ?? '') === (b.runeName ?? '')
    && (a.material ?? '') === (b.material ?? '')
    && (a.potionStrength ?? '') === (b.potionStrength ?? '')
    && (a.potionProperty ?? '') === (b.potionProperty ?? '')
    && (a.potionQuality ?? '') === (b.potionQuality ?? '')
    && a.enhancementCount === b.enhancementCount
    && a.isTwoHanded === b.isTwoHanded
    && a.isAccessory === b.isAccessory
    && JSON.stringify(a.modifiers) === JSON.stringify(b.modifiers)
    && JSON.stringify(a.effects ?? []) === JSON.stringify(b.effects ?? [])
    && JSON.stringify(a.abilities ?? []) === JSON.stringify(b.abilities ?? [])
    && a.exaltedWeapon === b.exaltedWeapon && a.visualIcon === b.visualIcon
    && a.category === b.category && a.quantityStep === b.quantityStep
    && JSON.stringify(a.properties ?? []) === JSON.stringify(b.properties ?? []);
}

export function itemAllowsDecimalQuantity(item: Pick<InventoryItem, 'type' | 'name'> | { type: ItemType; name: string }) {
  const name = item.name.toLowerCase();
  return (item.type === 'material' || item.type === 'ore') && (
    name === 'bronze scale'
    || name === 'iron scale'
    || name === 'steel scale'
    || name === 'mythril scale'
    || name === 'vaylium scale'
    || name === 'dragonscale scale'
    || name === 'dragon scale'
  );
}

export function quantityStepForItem(item: Pick<InventoryItem, 'type' | 'name' | 'quantityStep'>) {
  return item.quantityStep ?? (itemAllowsDecimalQuantity(item) ? 0.5 : 1);
}

export function normalizeWalletBalance(value: unknown): WalletBalance | null {
  if (!value || typeof value !== 'object') return null;
  const source = value as Record<string, unknown>;
  const unit = normalizeCurrencyUnit(source.unit);
  if (!unit.id) return null;
  return {
    unit,
    amount: Math.max(0, numberFrom(source.amount, 0))
  };
}

export function normalizeCharacterInventoryPayload(value: unknown): CharacterInventoryPayload {
  const source = value && typeof value === 'object' ? value as Record<string, unknown> : {};
  const equipment = source.equipmentState as Record<string, unknown> | undefined;
  const effectiveStats = normalizeEffectiveStats(equipment?.effectiveStats);
  return {
    equipmentState: effectiveStats ? { effectiveStats, currentHp: numberFrom(equipment?.currentHp), currentMana: numberFrom(equipment?.currentMana) } : undefined,
    items: Array.isArray(source.items) ? source.items.map(normalizeInventoryItem).filter((item) => item.id) : [],
    wallet: Array.isArray(source.wallet) ? source.wallet.map(normalizeWalletBalance).filter((entry): entry is WalletBalance => Boolean(entry)) : []
  };
}
