import { ATTRIBUTE_KEYS, type EffectiveStats, type EquipmentEffect, type EquipmentStat, type ItemType, type LoadoutModifiers } from '@/lib/types';

export const EQUIPMENT_STATS = [...ATTRIBUTE_KEYS, 'defense', 'magic_resist', 'health', 'mana'] as const;

export function supportsEquipmentEffects(type: ItemType, accessory = false) {
  return accessory || type === 'weapon' || type === 'armor' || type === 'shield' || type === 'accessory';
}

export function normalizeEquipmentEffects(value: unknown): EquipmentEffect[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((raw: unknown) => {
    if (!raw || typeof raw !== 'object') return [];
    const { stat, mode, value, classKey, customLabel } = raw as Record<string, unknown>;
    if (stat === 'other' && (typeof customLabel !== 'string' || !customLabel.trim() || customLabel.trim().length > 60)) return [];
    if ((stat !== 'other' && !EQUIPMENT_STATS.includes(stat as EquipmentStat)) || (mode !== 'flat' && mode !== 'percent') || typeof value !== 'number' || !Number.isFinite(value)) return [];
    return [{ stat: stat as EquipmentEffect['stat'], mode, value, ...(stat === 'other' ? { customLabel: String(customLabel).trim() } : {}), ...(typeof classKey === 'string' && classKey ? { classKey } : {}) }];
  });
}

export function normalizeFlatModifiers(value: unknown): LoadoutModifiers {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return {};
  return Object.fromEntries(Object.entries(value as Record<string, unknown>)
    .filter(([key, raw]) => key !== 'effects' && (typeof raw === 'number' || typeof raw === 'string'))
    .map(([key, raw]) => [key, Number(raw)] as const)
    .filter(([, value]) => Number.isFinite(value)));
}

export function normalizeEffectiveStats(value: unknown): EffectiveStats | undefined {
  if (!value || typeof value !== 'object') return undefined;
  const source = value as Record<string, unknown>;
  if (!EQUIPMENT_STATS.every((stat) => typeof source[stat] === 'number' && Number.isFinite(source[stat]))) return undefined;
  return Object.fromEntries(EQUIPMENT_STATS.map((stat) => [stat, source[stat]])) as EffectiveStats;
}

export function equipmentModifierDocument(flat: LoadoutModifiers, effects: EquipmentEffect[] = []) {
  return effects.length ? { ...flat, effects } : flat;
}
