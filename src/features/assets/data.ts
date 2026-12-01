import { normalizeBestiaryEntity } from '@/features/bestiary/data';
import { normalizeEquipmentEffects, normalizeFlatModifiers } from '@/features/inventory/equipmentEffects';
import { normalizeAbilities, normalizeGrantDefaults } from '@/features/catalog/itemMetadata';
import { normalizeClassTemplate } from '@/features/characters/data';
import { normalizeCity, normalizeVendor } from '@/features/cities/data';
import { normalizeLootItem, normalizeLootPool } from '@/features/exploration/data';
import { ITEM_TYPES } from '@/features/inventory/data';
import { normalizeSpell } from '@/features/spells/data';
import type { BestiaryEntity, City, ClassTemplate, ItemCatalogEntry, ItemType, LootItem, LootPool, ShopVendor, Spell } from '@/lib/types';
import { normalizeItemRarity } from '@/lib/utils/rarity';

export type UpdateAssetsPayload = {
  classes: ClassTemplate[];
  cities: City[];
  vendors: ShopVendor[];
  spells: Spell[];
  itemCatalog: ItemCatalogEntry[];
  lootPools: LootPool[];
  lootItems: LootItem[];
  bestiary: BestiaryEntity[];
};


function numberFrom(value: unknown, fallback = 0) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function normalizeItemType(value: unknown): ItemType {
  return ITEM_TYPES.includes(value as ItemType) ? value as ItemType : 'misc';
}



export function normalizeItemCatalogEntry(value: unknown): ItemCatalogEntry {
  const source = value && typeof value === 'object' ? value as Record<string, unknown> : {};
  const metadata = source.defaultModifiers as Record<string, unknown> | undefined;
  return {
    id: String(source.id ?? ''),
    key: String(source.key ?? ''),
    name: String(source.name ?? 'Unknown Item'),
    type: normalizeItemType(source.type),
    rarity: normalizeItemRarity(source.rarity),
    revision: Math.max(0, numberFrom(source.revision)),
    visualIcon: ITEM_TYPES.includes(source.visualIcon as ItemType) ? source.visualIcon as ItemType : undefined,
    category: String(source.category ?? ''),
    properties: Array.isArray(source.properties) ? source.properties.map(String).filter(Boolean) : [],
    quantityStep: Math.max(0.1, numberFrom(source.quantityStep, 1)),
    stackable: source.stackable === undefined ? true : Boolean(source.stackable),
    defaultModifiers: normalizeFlatModifiers(source.defaultModifiers),
    effects: normalizeEquipmentEffects(source.effects ?? (source.defaultModifiers as Record<string, unknown> | undefined)?.effects),
    abilities: normalizeAbilities(source.abilities ?? metadata?.abilities),
    legendaryWeapon: typeof (source.legendaryWeapon ?? metadata?.legendaryWeapon) === 'boolean' ? Boolean(source.legendaryWeapon ?? metadata?.legendaryWeapon) : undefined,
    grantDefaults: normalizeGrantDefaults(source.grantDefaults ?? metadata?.grantDefaults),
    material: String(source.material ?? ''),
    isTwoHanded: Boolean(source.isTwoHanded),
    storageCapacity: Math.max(0, numberFrom(source.storageCapacity, 0)),
    notes: String(source.notes ?? ''),
    canBeEnhanced: Boolean(source.canBeEnhanced),
    canBeEnchanted: Boolean(source.canBeEnchanted),
    active: source.active === undefined ? true : Boolean(source.active),
    order: numberFrom(source.order, 0)
  };
}

export function normalizeUpdateAssetsPayload(value: unknown): UpdateAssetsPayload {
  const source = value && typeof value === 'object' ? value as Record<string, unknown> : {};
  return {
    classes: Array.isArray(source.classes) ? source.classes.map(normalizeClassTemplate).filter((entry) => entry.id) : [],
    cities: Array.isArray(source.cities) ? source.cities.map(normalizeCity).filter((entry) => entry.id) : [],
    vendors: Array.isArray(source.vendors) ? source.vendors.map(normalizeVendor).filter((entry) => entry.id) : [],
    spells: Array.isArray(source.spells) ? source.spells.map(normalizeSpell).filter((entry) => entry.id) : [],
    itemCatalog: Array.isArray(source.itemCatalog) ? source.itemCatalog.map(normalizeItemCatalogEntry).filter((entry) => entry.id) : [],
    lootPools: Array.isArray(source.lootPools) ? source.lootPools.map(normalizeLootPool).filter((entry) => entry.id) : [],
    lootItems: Array.isArray(source.lootItems) ? source.lootItems.map(normalizeLootItem).filter((entry) => entry.id) : [],
    bestiary: Array.isArray(source.bestiary) ? source.bestiary.map(normalizeBestiaryEntity).filter((entry) => entry.id) : []
  };
}
